// windows/src/agystatus.hpp - `FlightDeck.exe --agy-status`: the deck's own Gemini status bridge (release 41; the rules
// are core/deck/agybridge.hpp). agy runs it at each status refresh of a deck tile's session, with the session's JSON on
// stdin and its own environment (DECK_TILE_ID, DECK_AGY_STATUS_DIR, DECK_AGY_STATUS_NEXT: the deck put them there).
// It writes the status file the tile reads (atomically: a temp file, then a rename over it), removes the tile's own file
// once the conversation's exists, now and then prunes files untouched for 7 days, then runs the person's own statusLine
// command - hidden, the same stdin, at most 5 seconds - and prints what that printed. With none it prints nothing.
//
// It runs before anything else in wWinMain: no window, no COM, no DPI, nothing of the deck's. This exe is a GUI program,
// so it never opens a console; agy's pipes are its standard handles. Nothing it does can fail agy: any error = no file
// this time, and an empty line.
#pragma once
#include <windows.h>
#include <string>
#include <vector>
#include "../../core/deck/agybridge.hpp"

namespace agystatus {

inline std::wstring wide(const std::string& s) { if (s.empty()) return std::wstring(); const int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), nullptr, 0); std::wstring w(n, 0); MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), &w[0], n); return w; }
inline std::string utf8(const std::wstring& w) { if (w.empty()) return std::string(); const int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), nullptr, 0, nullptr, nullptr); std::string s(n, 0); WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), &s[0], n, nullptr, nullptr); return s; }
inline std::string envU(const wchar_t* name) { wchar_t buf[32768]; const DWORD n = GetEnvironmentVariableW(name, buf, 32768); return n && n < 32768 ? utf8(std::wstring(buf, n)) : std::string(); }

inline std::string readAll(HANDLE h) {
  std::string out; if (!h || h == INVALID_HANDLE_VALUE) return out;
  char buf[16384]; DWORD got = 0;
  while (out.size() < (8u << 20) && ReadFile(h, buf, sizeof buf, &got, nullptr) && got) out.append(buf, got);
  return out;
}
inline void writeAll(HANDLE h, const std::string& s) {
  if (!h || h == INVALID_HANDLE_VALUE) return;
  size_t at = 0; DWORD put = 0;
  while (at < s.size() && WriteFile(h, s.data() + at, (DWORD)std::min<size_t>(s.size() - at, 1u << 20), &put, nullptr) && put) at += put;
}
inline std::string isoNow() {
  SYSTEMTIME t; GetSystemTime(&t);
  char b[40]; snprintf(b, sizeof b, "%04u-%02u-%02uT%02u:%02u:%02u.%03uZ", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond, t.wMilliseconds);
  return b;
}
inline void makeDirs(const std::wstring& dir) {
  if (dir.empty() || GetFileAttributesW(dir.c_str()) != INVALID_FILE_ATTRIBUTES) return;
  const size_t cut = dir.find_last_of(L"\\/");
  if (cut != std::wstring::npos && cut > 2) makeDirs(dir.substr(0, cut));
  CreateDirectoryW(dir.c_str(), nullptr);
}
inline bool writeAtomic(const std::wstring& file, const std::string& text) {
  const std::wstring tmp = file + L"." + std::to_wstring(GetCurrentProcessId()) + L".tmp";
  HANDLE h = CreateFileW(tmp.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  DWORD put = 0; const bool ok = WriteFile(h, text.data(), (DWORD)text.size(), &put, nullptr) && put == text.size();
  CloseHandle(h);
  if (ok) for (int i = 0; i < 2; i++) { if (MoveFileExW(tmp.c_str(), file.c_str(), MOVEFILE_REPLACE_EXISTING)) return true; Sleep(15); }   // the deck may hold the old file a moment: one retry
  DeleteFileW(tmp.c_str());
  return false;
}
// files untouched for 7 days, now and then (one start in fifty, as the owner's script did)
inline void prune(const std::wstring& dir) {
  if ((GetTickCount64() ^ GetCurrentProcessId()) % 50) return;
  WIN32_FIND_DATAW fd; HANDLE f = FindFirstFileW((dir + L"\\*.json").c_str(), &fd);
  if (f == INVALID_HANDLE_VALUE) return;
  FILETIME nowFt; GetSystemTimeAsFileTime(&nowFt);
  const ULONGLONG now = ((ULONGLONG)nowFt.dwHighDateTime << 32) | nowFt.dwLowDateTime, week = 7ull * 24 * 3600 * 10000000ull;
  do {
    if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) continue;
    const ULONGLONG w = ((ULONGLONG)fd.ftLastWriteTime.dwHighDateTime << 32) | fd.ftLastWriteTime.dwLowDateTime;
    if (now > w && now - w > week) DeleteFileW((dir + L"\\" + fd.cFileName).c_str());
  } while (FindNextFileW(f, &fd));
  FindClose(f);
}
// one argument as CreateProcess's command line takes it (the Windows rules: quotes, and backslashes before them)
inline std::wstring quoteArg(const std::wstring& a) {
  if (!a.empty() && a.find_first_of(L" \t\"") == std::wstring::npos) return a;
  std::wstring o = L"\""; size_t bs = 0;
  for (wchar_t c : a) {
    if (c == L'\\') { bs++; continue; }
    if (c == L'"') { o.append(bs * 2 + 1, L'\\'); o += c; bs = 0; continue; }
    o.append(bs, L'\\'); bs = 0; o += c;
  }
  o.append(bs * 2, L'\\'); o += L"\"";
  return o;
}
// the person's own statusLine command: started as agy starts one (split on blanks, no shell), hidden (CREATE_NO_WINDOW),
// `input` on its stdin, its stdout returned; ended after `ms`
inline std::string runNext(const std::string& cmd, const std::string& input, DWORD ms) {
  const std::vector<std::string> parts = deck::core::agy::splitCommand(cmd);
  if (parts.empty()) return std::string();
  std::wstring line; for (const std::string& p : parts) { if (!line.empty()) line += L' '; line += quoteArg(wide(p)); }
  SECURITY_ATTRIBUTES sa = { sizeof sa, nullptr, TRUE };
  HANDLE inR = nullptr, inW = nullptr, outR = nullptr, outW = nullptr;
  if (!CreatePipe(&inR, &inW, &sa, 1u << 20)) return std::string();
  if (!CreatePipe(&outR, &outW, &sa, 1u << 20)) { CloseHandle(inR); CloseHandle(inW); return std::string(); }
  SetHandleInformation(inW, HANDLE_FLAG_INHERIT, 0); SetHandleInformation(outR, HANDLE_FLAG_INHERIT, 0);
  HANDLE nul = CreateFileW(L"NUL", GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, &sa, OPEN_EXISTING, 0, nullptr);
  STARTUPINFOW si = {}; si.cb = sizeof si; si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW; si.wShowWindow = SW_HIDE;
  si.hStdInput = inR; si.hStdOutput = outW; si.hStdError = nul != INVALID_HANDLE_VALUE ? nul : outW;
  PROCESS_INFORMATION pi = {};
  std::vector<wchar_t> buf(line.begin(), line.end()); buf.push_back(0);
  const BOOL ok = CreateProcessW(nullptr, buf.data(), nullptr, nullptr, TRUE, CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi);
  CloseHandle(inR); CloseHandle(outW); if (nul != INVALID_HANDLE_VALUE) CloseHandle(nul);
  std::string out;
  if (!ok) { CloseHandle(inW); CloseHandle(outR); return out; }
  writeAll(inW, input); CloseHandle(inW);
  const ULONGLONG end = GetTickCount64() + ms;
  for (;;) {
    DWORD avail = 0;
    if (PeekNamedPipe(outR, nullptr, 0, nullptr, &avail, nullptr) && avail) {
      std::string b(avail, 0); DWORD got = 0;
      if (ReadFile(outR, &b[0], avail, &got, nullptr) && got) out.append(b.data(), got);
      continue;
    }
    if (WaitForSingleObject(pi.hProcess, 10) == WAIT_OBJECT_0) { out += readAll(outR); break; }
    if (GetTickCount64() > end) { TerminateProcess(pi.hProcess, 1); break; }
  }
  CloseHandle(outR); CloseHandle(pi.hProcess); CloseHandle(pi.hThread);
  return out;
}

inline int main() {
  const std::string input = readAll(GetStdHandle(STD_INPUT_HANDLE));
  const nlohmann::json payload = nlohmann::json::parse(input, nullptr, false);
  const std::string tile = envU(L"DECK_TILE_ID");
  std::string dir = envU(L"DECK_AGY_STATUS_DIR");
  if (dir.empty()) { const std::string up = envU(L"USERPROFILE"); if (!up.empty()) dir = up + "\\.gemini\\antigravity-cli\\deck-status"; }
  if (!dir.empty()) {
    const nlohmann::json status = deck::core::agy::bridgeStatus(payload.is_discarded() ? nlohmann::json::object() : payload, tile, isoNow());
    const std::string file = deck::core::agy::bridgeFile(dir, status, '\\');
    if (!file.empty()) {
      makeDirs(wide(dir));
      if (writeAtomic(wide(file), status.dump())) {
        const std::string tf = deck::core::agy::bridgeTileFile(dir, tile, '\\');
        if (!tf.empty() && tf != file) DeleteFileW(wide(tf).c_str());
      }
      prune(wide(dir));
    }
  }
  const std::string next = envU(L"DECK_AGY_STATUS_NEXT");
  if (!next.empty()) writeAll(GetStdHandle(STD_OUTPUT_HANDLE), runNext(next, input, 5000));
  return 0;
}

}  // namespace agystatus
