// windows/host/statefile.cpp — see statefile.hpp.
#ifndef UNICODE
#define UNICODE
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include "statefile.hpp"
#include "stall.hpp"          // what the main thread is doing, for the stall logger
#include "conpty.hpp"      // widen / narrow

#include <windows.h>

#include <algorithm>
#include <chrono>
#include <cstdio>

namespace deck { namespace host {

static std::wstring W(const std::string& s) { return widen(s); }

bool readFile(const std::string& path, std::string& out) { return readFileFrom(path, 0, out); }

bool readFileFrom(const std::string& path, uint64_t offset, std::string& out, uint64_t* sizeNow) {
  stall::Scope doing("file read", path);
  out.clear();
  HANDLE h = CreateFileW(W(path).c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  LARGE_INTEGER size; size.QuadPart = 0;
  GetFileSizeEx(h, &size);
  if (sizeNow) *sizeNow = (uint64_t)size.QuadPart;
  if (offset < (uint64_t)size.QuadPart) {
    LARGE_INTEGER at; at.QuadPart = (LONGLONG)offset;
    SetFilePointerEx(h, at, nullptr, FILE_BEGIN);
    uint64_t left = (uint64_t)size.QuadPart - offset;
    out.resize((size_t)left);
    size_t got = 0;
    while (got < out.size()) {
      DWORD n = 0;
      if (!ReadFile(h, &out[got], (DWORD)std::min<uint64_t>(out.size() - got, 1 << 20), &n, nullptr) || n == 0) break;
      got += n;
    }
    out.resize(got);
  }
  CloseHandle(h);
  return true;
}

bool fileSize(const std::string& path, uint64_t& size) {
  stall::Scope doing("file size", path);
  WIN32_FILE_ATTRIBUTE_DATA d;
  if (!GetFileAttributesExW(W(path).c_str(), GetFileExInfoStandard, &d) || (d.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) return false;
  size = ((uint64_t)d.nFileSizeHigh << 32) | d.nFileSizeLow;
  return true;
}
bool isFile(const std::string& path) { stall::Scope doing("file stat", path); DWORD a = GetFileAttributesW(W(path).c_str()); return a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY); }
bool isDir(const std::string& path) { stall::Scope doing("folder stat", path); DWORD a = GetFileAttributesW(W(path).c_str()); return a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_DIRECTORY); }
bool makeDirs(const std::string& path) {
  if (path.empty() || isDir(path)) return true;
  const std::string parent = dirName(path);
  if (!parent.empty() && parent != path && !isDir(parent)) makeDirs(parent);
  return CreateDirectoryW(W(path).c_str(), nullptr) || GetLastError() == ERROR_ALREADY_EXISTS;
}
bool removeFile(const std::string& path) { stall::Scope doing("file delete", path); return DeleteFileW(W(path).c_str()) != 0; }
bool removeEmptyDir(const std::string& path) { stall::Scope doing("folder delete", path); return RemoveDirectoryW(W(path).c_str()) != 0; }
bool copyFile(const std::string& from, const std::string& to) { stall::Scope doing("file copy", from); return CopyFileW(W(from).c_str(), W(to).c_str(), FALSE) != 0; }

std::vector<std::string> listDir(const std::string& dir) {
  stall::Scope doing("folder list", dir);
  std::vector<std::string> out;
  WIN32_FIND_DATAW fd;
  HANDLE h = FindFirstFileW(W(joinPath(dir, "*")).c_str(), &fd);
  if (h == INVALID_HANDLE_VALUE) return out;
  do {
    const std::wstring n = fd.cFileName;
    if (n != L"." && n != L"..") out.push_back(narrow(n));
  } while (FindNextFileW(h, &fd));
  FindClose(h);
  std::sort(out.begin(), out.end());
  return out;
}

double nowMs() {
  return (double)std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::system_clock::now().time_since_epoch()).count();
}
bool writeAtomic(const std::string& path, const std::string& text) {
  stall::Scope doing("file write (atomic: temp, flush, rename)", path);
  makeDirs(dirName(path));
  const std::string tmp = path + ".tmp";
  auto writeTo = [&](const std::string& target, bool flush) {
    HANDLE h = CreateFileW(W(target).c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h == INVALID_HANDLE_VALUE) return false;
    bool ok = true; size_t off = 0;
    while (ok && off < text.size()) { DWORD n = 0; ok = WriteFile(h, text.data() + off, (DWORD)std::min<size_t>(text.size() - off, 1 << 20), &n, nullptr) != 0; off += n; }
    if (ok && flush) FlushFileBuffers(h);
    CloseHandle(h);
    return ok;
  };
  if (!writeTo(tmp, true)) return writeTo(path, false);
  for (int i = 0;; i++) {
    if (MoveFileExW(W(tmp).c_str(), W(path).c_str(), MOVEFILE_REPLACE_EXISTING)) return true;
    const DWORD e = GetLastError();
    // a virus scanner or the indexer can hold the target for a moment (EPERM / EBUSY / EACCES in Node's words)
    if (e != ERROR_ACCESS_DENIED && e != ERROR_SHARING_VIOLATION && e != ERROR_LOCK_VIOLATION) { removeFile(tmp); return false; }
    if (i >= 4) { const bool ok = writeTo(path, false); removeFile(tmp); return ok; }
    Sleep(25 * (i + 1));
  }
}

bool writeFile(const std::string& path, const std::string& bytes) {
  stall::Scope doing("file write", path);
  HANDLE h = CreateFileW(W(path).c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  bool ok = true; size_t off = 0;
  while (ok && off < bytes.size()) { DWORD n = 0; ok = WriteFile(h, bytes.data() + off, (DWORD)std::min<size_t>(bytes.size() - off, 1 << 20), &n, nullptr) != 0; off += n; }
  CloseHandle(h);
  return ok;
}

// ---------------------------------------------------------------- the core's Files and Clock seams, on Win32
bool WinFiles::read(const std::string& path, std::string& out) { return readFile(path, out); }
bool WinFiles::readFrom(const std::string& path, uint64_t offset, std::string& out, uint64_t* sizeNow) { return readFileFrom(path, offset, out, sizeNow); }
bool WinFiles::readRange(const std::string& path, uint64_t offset, uint64_t length, std::string& out) {
  stall::Scope doing("file read (a range)", path);
  out.clear();
  HANDLE h = CreateFileW(W(path).c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  LARGE_INTEGER at; at.QuadPart = (LONGLONG)offset;
  SetFilePointerEx(h, at, nullptr, FILE_BEGIN);
  out.resize((size_t)length);
  size_t got = 0;
  while (got < out.size()) { DWORD n = 0; if (!ReadFile(h, &out[got], (DWORD)std::min<uint64_t>(out.size() - got, 1 << 20), &n, nullptr) || n == 0) break; got += n; }
  out.resize(got);
  CloseHandle(h);
  return true;
}
// A long read, one open. Off the main thread it is a worker's (a transcript's history, winwork.hpp): asked of the disk at
// low priority, so the main thread's own short reads and saves go first.
bool WinFiles::readPieces(const std::string& path, uint64_t offset, uint64_t piece, const std::function<bool(const char*, size_t)>& sink) {
  stall::Scope doing("file read (in pieces)", path);
  const bool worker = !stall::onMainThread();
  HANDLE h = CreateFileW(W(path).c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  if (worker) { FILE_IO_PRIORITY_HINT_INFO hint; hint.PriorityHint = IoPriorityHintLow; SetFileInformationByHandle(h, FileIoPriorityHintInfo, &hint, sizeof hint); }
  LARGE_INTEGER at; at.QuadPart = (LONGLONG)offset;
  SetFilePointerEx(h, at, nullptr, FILE_BEGIN);
  std::string buf; buf.resize((size_t)std::max<uint64_t>(1, std::min<uint64_t>(piece, 64u << 20)));
  for (;;) {
    size_t got = 0;
    while (got < buf.size()) { DWORD n = 0; if (!ReadFile(h, &buf[got], (DWORD)std::min<size_t>(buf.size() - got, 1 << 20), &n, nullptr) || n == 0) break; got += n; }
    if (!got || !sink(buf.data(), got) || got < buf.size()) break;
  }
  CloseHandle(h);
  return true;
}
core::FileStat WinFiles::stat(const std::string& path) {
  // (labelled since 2026-12-17: 24 of the office deck's 86 stalls of 12-14 to 12-17 sat in this call with no path named)
  stall::Scope doing("file stat", path);
  core::FileStat st;
  WIN32_FILE_ATTRIBUTE_DATA d;
  if (!GetFileAttributesExW(W(path).c_str(), GetFileExInfoStandard, &d)) return st;
  st.exists = true; st.isDir = (d.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
  st.size = ((uint64_t)d.nFileSizeHigh << 32) | d.nFileSizeLow;
  const uint64_t ft = ((uint64_t)d.ftLastWriteTime.dwHighDateTime << 32) | d.ftLastWriteTime.dwLowDateTime;   // 100 ns since 1601
  st.mtimeMs = (double)ft / 10000.0 - 11644473600000.0;
  const uint64_t bt = ((uint64_t)d.ftCreationTime.dwHighDateTime << 32) | d.ftCreationTime.dwLowDateTime;   // fs.statSync's birthtimeMs
  st.birthMs = bt ? (double)bt / 10000.0 - 11644473600000.0 : 0;
  return st;
}
std::vector<std::string> WinFiles::list(const std::string& dir) { return listDir(dir); }
bool WinFiles::makeDirs(const std::string& path) { return host::makeDirs(path); }
bool WinFiles::remove(const std::string& path) { return removeFile(path); }
bool WinFiles::removeDir(const std::string& path) { return removeEmptyDir(path); }
bool WinFiles::copy(const std::string& from, const std::string& to) { return copyFile(from, to); }
bool WinFiles::writeAtomic(const std::string& path, const std::string& text) { return host::writeAtomic(path, text); }
bool WinFiles::write(const std::string& path, const std::string& bytes) { return writeFile(path, bytes); }
// bytes at the end of a file other programs may be reading (the board's record): opened for append with every kind of
// sharing, as the deck's own log is (winseams.cpp), where writeFile asks for the file alone and is refused by a reader
bool WinFiles::append(const std::string& path, const std::string& bytes) {
  stall::Scope doing("file append", path);
  HANDLE h = CreateFileW(W(path).c_str(), FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  bool ok = true; size_t off = 0;
  while (ok && off < bytes.size()) { DWORD n = 0; ok = WriteFile(h, bytes.data() + off, (DWORD)std::min<size_t>(bytes.size() - off, 1 << 20), &n, nullptr) != 0; off += n; }
  CloseHandle(h);
  return ok;
}
// emptied while another process holds it open for append (writeFile opens with no sharing and would be refused)
bool WinFiles::truncate(const std::string& path) {
  stall::Scope doing("file truncate", path);
  HANDLE h = CreateFileW(W(path).c_str(), GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  const bool ok = SetEndOfFile(h) != 0;      // a new handle's pointer is at 0
  CloseHandle(h);
  return ok;
}
bool WinFiles::rename(const std::string& from, const std::string& to) { stall::Scope doing("file rename", from); return MoveFileExW(W(from).c_str(), W(to).c_str(), MOVEFILE_REPLACE_EXISTING) != 0; }
// The reparse TAG decides, as Node's lstat has it: a OneDrive placeholder or a Store alias is a reparse point and no link.
bool WinFiles::isLink(const std::string& path) {
  stall::Scope doing("link check", path);
  std::wstring p = W(path); while (p.size() > 3 && (p.back() == L'\\' || p.back() == L'/')) p.pop_back();
  const DWORD a = GetFileAttributesW(p.c_str());
  if (a == INVALID_FILE_ATTRIBUTES || !(a & FILE_ATTRIBUTE_REPARSE_POINT)) return false;
  WIN32_FIND_DATAW fd;
  HANDLE h = FindFirstFileW(p.c_str(), &fd);                 // the link itself, not what it points to
  if (h == INVALID_HANDLE_VALUE) return true;                // a reparse point that cannot be looked at: not ours to write to
  FindClose(h);
  return fd.dwReserved0 == IO_REPARSE_TAG_SYMLINK || fd.dwReserved0 == IO_REPARSE_TAG_MOUNT_POINT;
}
std::string WinFiles::realPath(const std::string& path) {
  stall::Scope doing("real path", path);
  HANDLE h = CreateFileW(W(path).c_str(), 0, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nullptr);
  if (h == INVALID_HANDLE_VALUE) return std::string();
  std::wstring b(32768, L'\0');
  const DWORD n = GetFinalPathNameByHandleW(h, &b[0], (DWORD)b.size(), FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
  CloseHandle(h);
  if (!n || n >= b.size()) return path;                      // it is there; its other name cannot be had
  b.resize(n);
  if (b.compare(0, 8, L"\\\\?\\UNC\\") == 0) b = L"\\\\" + b.substr(8);
  else if (b.compare(0, 4, L"\\\\?\\") == 0) b.erase(0, 4);
  return narrow(b);
}
WinFiles& winFiles() { static WinFiles f; return f; }
double WinClock::nowMs() { return host::nowMs(); }
double WinClock::localOffsetMs(double utcMs) {
  // local wall clock minus UTC at that instant
  const int64_t ft = (int64_t)((utcMs + 11644473600000.0) * 10000.0);
  FILETIME f; f.dwLowDateTime = (DWORD)(ft & 0xFFFFFFFF); f.dwHighDateTime = (DWORD)(ft >> 32);
  SYSTEMTIME utc, local;
  if (!FileTimeToSystemTime(&f, &utc) || !SystemTimeToTzSpecificLocalTime(nullptr, &utc, &local)) return 0;
  FILETIME lf; if (!SystemTimeToFileTime(&local, &lf)) return 0;
  const int64_t l = ((int64_t)lf.dwHighDateTime << 32) | lf.dwLowDateTime;
  return (double)(l - ft) / 10000.0;
}
WinClock& winClock() { static WinClock c; return c; }

}}  // namespace deck::host
