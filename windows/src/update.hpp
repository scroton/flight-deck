// windows/src/update.hpp - the exe updates itself from the PUBLIC releases repo (2026-11-19, an ask page:
// "a separate PUBLIC repo only for releases"; the code repo stays private). Off the window thread:
//   1. the latest release of the edition's releases repo (DECK_EDITION_RELEASES_REPO, core/deck/edition.hpp; GitHub's API; or, for a test, the folder named by
//      CLAUDE_DECK_UPDATE_FROM holding the same files);
//   2. SHA256SUMS and SHA256SUMS.asc, and the signature checked with gpg (Git for Windows ships it) in a throwaway
//      keyring holding ONLY the edition's release key (KEYS, inside the exe as RCDATA 2100): it must say VALIDSIG with the
//      key's fingerprint, or nothing more happens;
//   3. this exe's own SHA-256 in that list = up to date; else the release's exe is downloaded, its SHA-256 must be the
//      list's, and it is swapped in: the running exe is renamed to <the exe>.old (Windows lets a running
//      image be renamed; the next start deletes it) and the new one takes its name. It runs from the next start.
//   4. THE WHOLE PACKAGE (2026-12-06; the user: "finish the deck so we can move it over"). An INSTALLED deck
//      (install-manifest.json beside the exe: windows/package/install.ps1 wrote it) has more than the exe beside it:
//      the pages the phone and the browser desk are served (renderer\, lib\, assets\, node_modules\), bin\deck-link,
//      the skills. Until this step an update swapped the exe alone and those stayed at the version first installed
//      (the office PC, 2026-12-03: an exe of that day beside pages of November 25). So an installed deck takes the
//      release's ZIP instead (the signed list names it and its SHA-256; it holds the exe too and is smaller than the exe):
//      unpacked with Windows' own tar.exe, hidden, into a temp folder; the exe inside must be the one the signed list
//      names; every other file is copied over the install folder (a file in use that is the same already is left),
//      files the older package installed and this one no longer has are removed (the manifest's `files`, as
//      install.ps1 does), the exe is swapped as in 3, and the manifest then says `packageSha256` = that zip. An exe that
//      is current beside a package that is not (or not recorded: a deck installed by install.ps1 records none) gets the
//      files alone, and needs no restart; when every file turns out the same already, that is "up to date" (recorded). No manifest, no zip in the release, or no tar.exe = step 3 as before.
//   THE TWO NAMES (2026-12-09, the rename to Flight Deck): the exe was ClaudeDeckNative.exe until release 32 and is FlightDeck.exe
//   since (core/deck/edition.hpp DECK_EDITION_EXE / DECK_EDITION_LEGACY_EXE). A deck on release 32 or older asks the release
//   for ClaudeDeckNative.exe by that name and swaps the file at ITS OWN path, so every release ships the exe under BOTH names
//   (two assets, two lines in SHA256SUMS with the one hash, both files in the zip's root). This code asks for its own edition's
//   name, may itself still be running as the old file name (until rename.hpp renames it at its first start), swaps the file at
//   its own path whatever it is called, and never copies the OTHER name's exe into the install folder (a migrated install must
//   not get a stale second exe back). A release that lacks the edition's name is refused with a note, nothing swapped.
// gpg and tar run hidden (CREATE_NO_WINDOW). No gpg on the machine = no update, and the check says so.
#pragma once
#include <windows.h>
#include <winhttp.h>
#include <string>
#include <vector>
#include <functional>
#include <fstream>
#include <sstream>
#include "../../core/deck/hash.hpp"
#include "../../core/deck/edition.hpp"
#include "../../core/third_party/nlohmann/json.hpp"

namespace update {

// the edition's (core/deck/edition.hpp; 2026-11-24 ask r4 Q4): each build reads its own releases repo and trusts
// only its own release key (the owner's copy and the public one have different ones)
static const char* const kLatestApi = "https://api.github.com/repos/" DECK_EDITION_RELEASES_REPO "/releases/latest";
static const char* const kFingerprint = DECK_EDITION_RELEASE_KEY;
// The edition's published list of Claude model ids (core/deck/tilemodel.hpp buildModels; 2026-12-24): one small
// file, `models.json`, on the release tagged `models` of the releases repo: { "claude": ["claude-opus-5-7", ...] }.
// Replaced there without a deck release. The deck takes only ids of the shape claude-<family>-<n>-<n> from it and names
// them itself, and a row from it does not take its family's word until a session here ran it.
static const char* const kModelsUrl = "https://github.com/" DECK_EDITION_RELEASES_REPO "/releases/download/models/models.json";
static const char* const kExeName = DECK_EDITION_EXE;
static const char* const kLegacyExeName = DECK_EDITION_LEGACY_EXE;       // "" = the edition never had another name

// 1 up to date, 2 updated (restart to use it), 3 the files beside the exe updated (the exe was current: no restart),
// -1 not done (why). `files` / `removed`: what step 4 copied over and took away.
struct Result { int state = 0; std::string why, version; int files = 0, removed = 0; };

inline std::wstring wide(const std::string& s) { if (s.empty()) return L""; int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), nullptr, 0); std::wstring w(n, L'\0'); MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), &w[0], n); return w; }
inline std::string utf8(const std::wstring& w) { if (w.empty()) return ""; int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), nullptr, 0, nullptr, nullptr); std::string s(n, '\0'); WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), &s[0], n, nullptr, nullptr); return s; }

// an https GET, redirects followed (a release file redirects to GitHub's storage), at most `cap` bytes
inline bool httpGet(const std::string& url, std::string& body, std::string& err, size_t cap) {
  body.clear();
  const std::wstring w = wide(url);
  URL_COMPONENTS uc; ZeroMemory(&uc, sizeof uc); uc.dwStructSize = sizeof uc;
  wchar_t host[256] = {}, path[2048] = {}; uc.lpszHostName = host; uc.dwHostNameLength = 255; uc.lpszUrlPath = path; uc.dwUrlPathLength = 2047;
  if (!WinHttpCrackUrl(w.c_str(), 0, 0, &uc)) { err = "bad address"; return false; }
  HINTERNET s = WinHttpOpen(L"ClaudeDeckNative-updater", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
  if (!s) { err = "no network"; return false; }
  WinHttpSetTimeouts(s, 15000, 15000, 30000, 60000);
  HINTERNET c = WinHttpConnect(s, host, uc.nPort, 0);
  HINTERNET r = c ? WinHttpOpenRequest(c, L"GET", path[0] ? path : L"/", nullptr, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, uc.nScheme == INTERNET_SCHEME_HTTPS ? WINHTTP_FLAG_SECURE : 0) : nullptr;
  bool ok = false;
  if (r && WinHttpSendRequest(r, L"Accept: application/vnd.github+json, application/octet-stream\r\n", (DWORD)-1, WINHTTP_NO_REQUEST_DATA, 0, 0, 0) && WinHttpReceiveResponse(r, nullptr)) {
    DWORD status = 0, sz = sizeof status;
    WinHttpQueryHeaders(r, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, WINHTTP_HEADER_NAME_BY_INDEX, &status, &sz, WINHTTP_NO_HEADER_INDEX);
    for (;;) {
      DWORD avail = 0; if (!WinHttpQueryDataAvailable(r, &avail) || !avail) break;
      std::string chunk(avail, '\0'); DWORD got = 0;
      if (!WinHttpReadData(r, &chunk[0], avail, &got) || !got) break;
      body.append(chunk, 0, got);
      if (body.size() > cap) { err = "too large"; break; }
    }
    ok = status == 200 && err.empty();
    if (!ok && err.empty()) err = "HTTP " + std::to_string(status);
  } else err = "no answer";
  if (r) WinHttpCloseHandle(r); if (c) WinHttpCloseHandle(c); WinHttpCloseHandle(s);
  return ok;
}
inline bool readFile(const std::wstring& p, std::string& out) { std::ifstream f(p.c_str(), std::ios::binary); if (!f) return false; std::stringstream ss; ss << f.rdbuf(); out = ss.str(); return true; }
inline bool writeFile(const std::wstring& p, const std::string& data) { std::ofstream f(p.c_str(), std::ios::binary | std::ios::trunc); if (!f) return false; f.write(data.data(), (std::streamsize)data.size()); return (bool)f; }

inline std::wstring findGpg() {
  wchar_t buf[MAX_PATH] = {};
  if (SearchPathW(nullptr, L"gpg.exe", nullptr, MAX_PATH, buf, nullptr)) return buf;
  for (const wchar_t* p : { L"C:\\Program Files\\Git\\usr\\bin\\gpg.exe", L"C:\\Program Files (x86)\\Git\\usr\\bin\\gpg.exe", L"C:\\Program Files\\GnuPG\\bin\\gpg.exe" })
    if (GetFileAttributesW(p) != INVALID_FILE_ATTRIBUTES) return p;
  return L"";
}
// a program run hidden, its stdout + stderr captured; the exit code (-1 = could not start)
inline int runHidden(const std::wstring& cmd, std::string& out) {
  SECURITY_ATTRIBUTES sa = { sizeof sa, nullptr, TRUE }; HANDLE rd = nullptr, wr = nullptr;
  if (!CreatePipe(&rd, &wr, &sa, 0)) return -1;
  SetHandleInformation(rd, HANDLE_FLAG_INHERIT, 0);
  STARTUPINFOW si = { sizeof si }; si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW; si.wShowWindow = SW_HIDE; si.hStdOutput = wr; si.hStdError = wr; si.hStdInput = nullptr;
  PROCESS_INFORMATION pi = {}; std::wstring c = cmd;
  if (!CreateProcessW(nullptr, &c[0], nullptr, nullptr, TRUE, CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) { CloseHandle(rd); CloseHandle(wr); return -1; }
  CloseHandle(wr);
  char b[4096]; DWORD n = 0; while (ReadFile(rd, b, sizeof b, &n, nullptr) && n) out.append(b, n);
  CloseHandle(rd);
  WaitForSingleObject(pi.hProcess, 60000); DWORD code = 1; GetExitCodeProcess(pi.hProcess, &code);
  CloseHandle(pi.hProcess); CloseHandle(pi.hThread);
  return (int)code;
}
// SHA256SUMS.asc must be a good signature by the project's release key, checked in a keyring that holds nothing else
inline bool verifySums(const std::string& keys, const std::string& sums, const std::string& sig, std::string& why) {
  const std::wstring gpg = findGpg();
  if (gpg.empty()) { why = "no gpg on this machine (Git for Windows has it): updates need it to check the signature"; return false; }
  wchar_t tmp[MAX_PATH] = {}; GetTempPathW(MAX_PATH, tmp);
  const std::wstring dir = std::wstring(tmp) + L"claude-deck-update-" + std::to_wstring(GetCurrentProcessId()) + L"-" + std::to_wstring(GetTickCount64());
  CreateDirectoryW(dir.c_str(), nullptr);
  const std::wstring home = dir + L"\\gnupg"; CreateDirectoryW(home.c_str(), nullptr);
  bool ok = writeFile(dir + L"\\KEYS", keys) && writeFile(dir + L"\\SHA256SUMS", sums) && writeFile(dir + L"\\SHA256SUMS.asc", sig);
  std::string out;
  if (ok) {
    // Git for Windows' gpg is an MSYS program: it takes /c/... paths, not C:\... (a Gpg4win gpg takes either)
    std::wstring gl = gpg; for (auto& ch : gl) ch = (wchar_t)towlower(ch);
    const bool msys = gl.find(L"\\usr\\bin\\") != std::wstring::npos;
    auto P = [msys](std::wstring w) {
      if (!msys) return w;
      for (auto& ch : w) if (ch == L'\\') ch = L'/';
      if (w.size() > 1 && w[1] == L':') w = L"/" + std::wstring(1, (wchar_t)towlower(w[0])) + w.substr(2);
      return w;
    };
    runHidden(L"\"" + gpg + L"\" --homedir \"" + P(home) + L"\" --batch --quiet --import \"" + P(dir + L"\\KEYS") + L"\"", out);
    out.clear();
    runHidden(L"\"" + gpg + L"\" --homedir \"" + P(home) + L"\" --batch --status-fd 1 --verify \"" + P(dir + L"\\SHA256SUMS.asc") + L"\" \"" + P(dir + L"\\SHA256SUMS") + L"\"", out);
    ok = out.find(std::string("[GNUPG:] VALIDSIG ") + kFingerprint) != std::string::npos;
    if (!ok) why = "the release's signature is not by its release key: not installed";
  } else why = "could not write a temp folder";
  // the throwaway keyring goes (gpg's agent may hold a lock a moment: best effort)
  runHidden(L"cmd.exe /c rmdir /s /q \"" + dir + L"\"", out);
  return ok;
}
// SHA256SUMS: "<hex>  <name>" lines
inline std::string sumFor(const std::string& sums, const std::string& name) {
  std::istringstream in(sums); std::string line;
  while (std::getline(in, line)) {
    if (!line.empty() && line.back() == '\r') line.pop_back();
    const size_t sp = line.find(' '); if (sp == std::string::npos || sp != 64) continue;
    std::string n = line.substr(sp); while (!n.empty() && (n[0] == ' ' || n[0] == '*')) n.erase(0, 1);
    if (n == name) return line.substr(0, 64);
  }
  return "";
}
inline std::string lower(std::string s) { for (char& c : s) c = (char)tolower((unsigned char)c); return s; }

// ---- step 4's parts (the whole package)
inline bool exists(const std::wstring& p) { return GetFileAttributesW(p.c_str()) != INVALID_FILE_ATTRIBUTES; }
// the package the signed list names (make-package.ps1: "<name>-<version>-win-x64.zip"), else the first zip that is not the
// Mac app's. Decks up to release 39 take the FIRST zip of the list whatever it is: sign-release.ps1 keeps the Windows one first
inline std::string zipNameIn(const std::string& sums) {
  std::istringstream in(sums); std::string line, other;
  while (std::getline(in, line)) {
    if (!line.empty() && line.back() == '\r') line.pop_back();
    const size_t sp = line.find(' '); if (sp == std::string::npos || sp != 64) continue;
    std::string n = line.substr(sp); while (!n.empty() && (n[0] == ' ' || n[0] == '*')) n.erase(0, 1);
    if (n.size() > 4 && lower(n.substr(n.size() - 4)) == ".zip" && n.find_first_of("/\\") == std::string::npos) {
      const std::string low = lower(n);
      if (low.size() > 12 && low.substr(low.size() - 12) == "-win-x64.zip") return n;
      if (other.empty() && low.find("-mac-") == std::string::npos) other = n;
    }
  }
  return other;
}
inline std::wstring tarExe() {
  wchar_t sys[MAX_PATH] = {}; if (!GetSystemDirectoryW(sys, MAX_PATH)) return L"";
  const std::wstring t = std::wstring(sys) + L"\\tar.exe";
  return exists(t) ? t : L"";
}
// every file under `root`, as paths relative to it with backslashes (the manifest's form)
inline void listFiles(const std::wstring& root, const std::wstring& rel, std::vector<std::wstring>& out) {
  WIN32_FIND_DATAW fd; HANDLE h = FindFirstFileW((root + (rel.empty() ? L"" : L"\\" + rel) + L"\\*").c_str(), &fd);
  if (h == INVALID_HANDLE_VALUE) return;
  do {
    const std::wstring n = fd.cFileName; if (n == L"." || n == L"..") continue;
    const std::wstring r = rel.empty() ? n : rel + L"\\" + n;
    if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) listFiles(root, r, out); else out.push_back(r);
  } while (FindNextFileW(h, &fd));
  FindClose(h);
}
inline void makeDirsFor(const std::wstring& file) {
  for (size_t i = 3; i < file.size(); i++) if (file[i] == L'\\' || file[i] == L'/') CreateDirectoryW(file.substr(0, i).c_str(), nullptr);
}
inline std::wstring lowerW(std::wstring w) { for (auto& ch : w) ch = (wchar_t)towlower(ch); return w; }
// install-manifest.json: PowerShell 5.1 wrote it with a byte-order mark
inline bool readManifest(const std::wstring& p, nlohmann::json& m) {
  std::string t; if (!readFile(p, t)) return false;
  if (t.size() >= 3 && (unsigned char)t[0] == 0xEF && (unsigned char)t[1] == 0xBB && (unsigned char)t[2] == 0xBF) t.erase(0, 3);
  m = nlohmann::json::parse(t, nullptr, false);
  return m.is_object();
}
// The package folder `pkg` (unpacked) over the install folder `dest`: every file but the exe and the manifest. A file
// that cannot be written and is the same already (a font the running deck holds open) is fine; any other one stops it,
// with nothing recorded, so the next check does it again (the copy can be repeated). Then the files only the OLDER
// package had (`oldFiles`, the manifest's list) go. -> false + why.
// (A file at the package's root named like either of the edition's exes is never copied here: the running one is swapped
// by swapExe, and the OTHER name's - the zip ships both - would be a stale second exe beside it.)
inline bool isExeName(const std::wstring& rel) {
  const std::wstring l = lowerW(rel);
  return l == lowerW(wide(kExeName)) || (kLegacyExeName[0] && l == lowerW(wide(kLegacyExeName)));
}
inline bool applyPackage(const std::wstring& pkg, const std::wstring& dest, const std::wstring& exeName, const std::vector<std::wstring>& files,
                         const std::vector<std::wstring>& oldFiles, int& copied, int& removed, std::string& why) {
  copied = 0; removed = 0;
  for (const auto& rel : files) {
    if (lowerW(rel) == lowerW(exeName) || isExeName(rel) || lowerW(rel) == L"install-manifest.json") continue;
    const std::wstring from = pkg + L"\\" + rel, to = dest + L"\\" + rel;
    std::string a, b; if (!readFile(from, a)) { why = "a file of the package could not be read (" + utf8(rel) + ")"; return false; }
    if (readFile(to, b) && a == b) continue;                       // the same already
    makeDirsFor(to);
    if (!writeFile(to + L".new", a) || !MoveFileExW((to + L".new").c_str(), to.c_str(), MOVEFILE_REPLACE_EXISTING)) {
      DeleteFileW((to + L".new").c_str());
      why = "a file beside the exe could not be replaced (" + utf8(rel) + "): close what holds it, then check again"; return false;
    }
    copied++;
  }
  std::vector<std::wstring> now; for (const auto& f : files) now.push_back(lowerW(f));
  for (const auto& rel : oldFiles) {
    const std::wstring l = lowerW(rel);
    if (l.empty() || l.find(L"..") != std::wstring::npos || l.find(L':') != std::wstring::npos || l[0] == L'\\' || l[0] == L'/') continue;   // only ever a file under the install folder
    if (l == lowerW(exeName) || isExeName(rel) || l == L"install-manifest.json") continue;
    bool still = false; for (const auto& n : now) if (n == l) { still = true; break; }
    if (!still && exists(dest + L"\\" + rel) && DeleteFileW((dest + L"\\" + rel).c_str())) removed++;
  }
  return true;
}
// the running exe moved aside (<exe>.old) and `fresh` put in its place; it runs from the next start.
// The aside name is <exe>.old, or <exe>.old2 .. .old9 when that one can be neither deleted nor replaced, because a
// process is still running the image an earlier update moved there. That process is usually THIS one: a deck left
// running staged release N+1 (its own image became .old), and when release N+2 came the exe to move aside was the
// staged one and the .old in the way was its own running image. Until 2026-12-07 there was only .old, and every update
// after the first of a run stopped at "could not move the running exe aside": the home PC's remote ran release 9 for
// eleven days (11-26 to 12-07) with release 10 staged and 11 and later refused (found by the home session in its
// ws.log). Another deck started from the same exe gives the same state. A start removes whichever of them it can
// (app.cpp removeStaleOld).
// stagedInThisRun: the signed hash of the exe this process has put in place and does not run yet ("" = none). The
// check compares the exe ON DISK with the signed list, so without it a deck that had staged an update said "up to
// date" from then on while it went on running the earlier one.
inline std::string& stagedInThisRun() { static std::string s; return s; }
inline bool swapExe(const std::wstring& exePath, const std::string& fresh, std::string& why) {
  const std::wstring next = exePath + L".new";
  if (!writeFile(next, fresh)) { why = "could not write beside the exe (" + utf8(next) + ")"; return false; }
  std::wstring old; bool aside = false;
  for (int i = 1; i <= 9 && !aside; i++) {
    old = exePath + L".old" + (i == 1 ? std::wstring() : std::to_wstring(i));
    DeleteFileW(old.c_str());
    aside = MoveFileExW(exePath.c_str(), old.c_str(), MOVEFILE_REPLACE_EXISTING) != 0;
  }
  if (!aside) { DeleteFileW(next.c_str()); why = "could not move the running exe aside"; return false; }
  if (!MoveFileExW(next.c_str(), exePath.c_str(), MOVEFILE_REPLACE_EXISTING)) { MoveFileExW(old.c_str(), exePath.c_str(), MOVEFILE_REPLACE_EXISTING); DeleteFileW(next.c_str()); why = "could not put the new exe in place"; return false; }
  return true;
}

// The published model list: `ids` = its "claude" array. `from` = "" for GitHub, else a folder (tests: its models.json).
// No such file there (HTTP 404, a folder without one) is not an error for the person: `why` says it for the log.
inline bool fetchModels(const std::wstring& from, nlohmann::json& ids, std::string& why) {
  std::string body, err;
  if (from.empty()) { if (!httpGet(kModelsUrl, body, err, 1u << 16)) { why = err; return false; } }
  else if (!readFile(from + L"\\models.json", body)) { why = "no models.json in that folder"; return false; }
  if (body.compare(0, 3, "\xEF\xBB\xBF") == 0) body.erase(0, 3);
  const nlohmann::json j = nlohmann::json::parse(body, nullptr, false);
  if (!j.is_object() || !j.contains("claude") || !j["claude"].is_array()) { why = "it is not a list of models"; return false; }
  ids = j["claude"];
  return true;
}

// The whole check, on a worker thread. `from` = "" for GitHub, else a folder (tests). `log` gets one line per step.
inline Result check(const std::wstring& exePath, const std::string& keys, const std::wstring& from, const std::function<void(const std::string&)>& log) {
  Result res; std::string err;
  auto fail = [&](const std::string& w) { res.state = -1; res.why = w; if (log) log("update: " + w); return res; };
  std::string sums, sig, exeUrl;
  std::vector<std::pair<std::string, std::string>> assets;      // every file of the release: name, address
  if (from.empty()) {
    std::string api;
    if (!httpGet(kLatestApi, api, err, 1u << 20)) return fail("the releases page did not answer (" + err + ")");
    const nlohmann::json j = nlohmann::json::parse(api, nullptr, false);
    if (!j.is_object()) return fail("the releases page's answer was not understood");
    res.version = j.value("tag_name", std::string());
    if (log) log("update: the latest release is " + (res.version.empty() ? std::string("(no tag)") : res.version));
    std::string sumsUrl, sigUrl;
    if (j.contains("assets") && j["assets"].is_array()) for (const auto& a : j["assets"]) {
      const std::string n = a.value("name", std::string()), u = a.value("browser_download_url", std::string());
      if (n == "SHA256SUMS") sumsUrl = u; else if (n == "SHA256SUMS.asc") sigUrl = u; else if (n == kExeName) exeUrl = u;
      assets.push_back({ n, u });
    }
    if (sumsUrl.empty() || sigUrl.empty()) return fail("the latest release has no signed exe");
    if (exeUrl.empty()) return fail(std::string("the latest release has no asset named ") + kExeName + (kLegacyExeName[0] ? std::string(" (a release that ships only the older name ") + kLegacyExeName + " is refused: nothing was changed)" : std::string()));
    if (!httpGet(sumsUrl, sums, err, 1u << 16) || !httpGet(sigUrl, sig, err, 1u << 16)) return fail("the release's hash list did not download (" + err + ")");
    if (log) log("update: downloaded SHA256SUMS and its signature");
  } else {
    res.version = "(test folder)";
    if (!readFile(from + L"\\SHA256SUMS", sums) || !readFile(from + L"\\SHA256SUMS.asc", sig)) return fail("the test folder has no SHA256SUMS / .asc");
  }
  std::string why;
  if (!verifySums(keys, sums, sig, why)) return fail("signature check FAILED: " + why);
  if (log) log("update: SHA256SUMS is signed by the release key (" + std::string(kFingerprint) + ")");
  const std::string want = lower(sumFor(sums, kExeName));
  if (want.size() != 64) return fail("the signed list has no line for " + std::string(kExeName) + (kLegacyExeName[0] && sumFor(sums, kLegacyExeName).size() == 64 ? std::string(" (it names only the older ") + kLegacyExeName + "; a release must ship both names: nothing was changed)" : std::string()));
  // the older name's line, when the release has one, is the same exe: two names, one hash (a release where they differ is broken)
  if (kLegacyExeName[0]) { const std::string lw = lower(sumFor(sums, kLegacyExeName)); if (lw.size() == 64 && lw != want) return fail(std::string("the signed list gives ") + kExeName + " and " + kLegacyExeName + " different hashes: nothing was changed"); }
  std::string mine; if (!readFile(exePath, mine)) return fail("could not read this exe");
  const bool exeCurrent = deck::core::hexOf(deck::core::sha256(mine)) == want;
  // ---- step 4: an installed deck takes the whole package
  const size_t cut = exePath.find_last_of(L"\\/");
  const std::wstring dir = cut == std::wstring::npos ? std::wstring(L".") : exePath.substr(0, cut);
  const std::wstring exeName = cut == std::wstring::npos ? exePath : exePath.substr(cut + 1);
  const std::wstring manifestFile = dir + L"\\install-manifest.json";
  nlohmann::json manifest; const bool installed = readManifest(manifestFile, manifest);
  const std::string zipName = zipNameIn(sums), zipWant = zipName.empty() ? std::string() : lower(sumFor(sums, zipName));
  std::string zipUrl; for (const auto& a : assets) if (a.first == zipName) zipUrl = a.second;
  const std::wstring tar = tarExe();
  const bool whole = installed && zipWant.size() == 64 && !tar.empty() && (from.empty() ? !zipUrl.empty() : exists(from + L"\\" + wide(zipName)));
  const std::string havePackage = installed && manifest.contains("packageSha256") && manifest["packageSha256"].is_string() ? lower(manifest["packageSha256"].get<std::string>()) : std::string();
  if (exeCurrent && (!whole || havePackage == zipWant) && stagedInThisRun() == want) {
    res.state = 2; if (log) log("update: the newest exe (" + want.substr(0, 12) + ") is in place, staged earlier in this run; this process still runs the one before it - restart to use it");
    return res;
  }
  if (exeCurrent && (!whole || havePackage == zipWant)) { res.state = 1; if (log) log("update: up to date (" + want.substr(0, 12) + (whole ? ", the package beside it too" : "") + ")"); return res; }
  if (whole) {
    std::string zip;
    if (log) log("update: downloading the package " + zipName + " (" + zipWant.substr(0, 12) + ")");
    if (from.empty()) { if (!httpGet(zipUrl, zip, err, 200u << 20)) return fail("the package did not download (" + err + ")"); }
    else if (!readFile(from + L"\\" + wide(zipName), zip)) return fail("the test folder's package could not be read");
    if (deck::core::hexOf(deck::core::sha256(zip)) != zipWant) return fail("the downloaded package is not the one the signed list names: not installed");
    if (log) log("update: downloaded, " + std::to_string(zip.size()) + " bytes, its hash is the signed one");
    wchar_t tmp[MAX_PATH] = {}; GetTempPathW(MAX_PATH, tmp);
    const std::wstring work = std::wstring(tmp) + L"claude-deck-package-" + std::to_wstring(GetCurrentProcessId()) + L"-" + std::to_wstring(GetTickCount64());
    const std::wstring out = work + L"\\x";
    CreateDirectoryW(work.c_str(), nullptr); CreateDirectoryW(out.c_str(), nullptr);
    std::string said;
    auto done = [&](const std::string& w) { std::string o; runHidden(L"cmd.exe /c rmdir /s /q \"" + work + L"\"", o); return w.empty() ? res : fail(w); };
    if (!writeFile(work + L"\\package.zip", zip)) return done("could not write a temp folder");
    if (runHidden(L"\"" + tar + L"\" -xf \"" + work + L"\\package.zip\" -C \"" + out + L"\"", said) != 0) return done("the package could not be unpacked (tar.exe)");
    // the package's own folder: the one that holds the exe - under ANY of its names (this file's own, the edition's, the older
    // one; the zip has one folder at its top, or none) - and which of them is read
    std::vector<std::wstring> names = { exeName, wide(kExeName) }; if (kLegacyExeName[0]) names.push_back(wide(kLegacyExeName));
    auto holdsExe = [&](const std::wstring& d) { for (const auto& n : names) if (exists(d + L"\\" + n)) return true; return false; };
    std::wstring pkg = out;
    if (!holdsExe(pkg)) {
      WIN32_FIND_DATAW fd; HANDLE h = FindFirstFileW((out + L"\\*").c_str(), &fd);
      if (h != INVALID_HANDLE_VALUE) {
        do { const std::wstring n = fd.cFileName; if (n != L"." && n != L".." && (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) && holdsExe(out + L"\\" + n)) { pkg = out + L"\\" + n; break; } } while (FindNextFileW(h, &fd));
        FindClose(h);
      }
    }
    std::string fresh; bool gotExe = false;
    for (const auto& n : names) if (!gotExe && exists(pkg + L"\\" + n)) gotExe = readFile(pkg + L"\\" + n, fresh);
    if (!gotExe) return done("the package holds no " + std::string(kExeName) + (kLegacyExeName[0] ? std::string(" (nor ") + kLegacyExeName + ")" : std::string()));
    if (deck::core::hexOf(deck::core::sha256(fresh)) != want) return done("the exe in the package is not the one the signed list names: not installed");
    std::vector<std::wstring> files; listFiles(pkg, L"", files);
    std::vector<std::wstring> oldFiles;
    if (manifest.contains("files") && manifest["files"].is_array()) for (const auto& f : manifest["files"]) if (f.is_string()) oldFiles.push_back(wide(f.get<std::string>()));
    std::string why2;
    if (!applyPackage(pkg, dir, exeName, files, oldFiles, res.files, res.removed, why2)) return done(why2);
    if (log) log("update: the files beside the exe are the package's (" + std::to_string(files.size()) + " in it, " + std::to_string(res.files) + " replaced or added, " + std::to_string(res.removed) + " no longer in it removed)");
    if (!exeCurrent && !swapExe(exePath, fresh, why2)) return done(why2);
    // the manifest: what is installed now (install.ps1 and uninstall.ps1 read `files`)
    nlohmann::json list = nlohmann::json::array();
    for (const auto& f : files) if (lowerW(f) != L"install-manifest.json" && (!isExeName(f) || lowerW(f) == lowerW(exeName))) list.push_back(utf8(f));   // the other name's exe was not copied: the list says what is there
    SYSTEMTIME t; GetLocalTime(&t); char ts[40]; snprintf(ts, sizeof ts, "%04d-%02d-%02dT%02d:%02d:%02d", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond);
    manifest["files"] = list; manifest["packageSha256"] = zipWant; manifest["updatedAt"] = ts; manifest["updatedBy"] = "self-update";
    if (!res.version.empty()) manifest["updatedTo"] = res.version;
    if (!writeFile(manifestFile + L".new", manifest.dump(2, ' ', true) + "\n") || !MoveFileExW((manifestFile + L".new").c_str(), manifestFile.c_str(), MOVEFILE_REPLACE_EXISTING))
      { DeleteFileW((manifestFile + L".new").c_str()); if (log) log("update: the manifest could not be rewritten (the next check copies the files again)"); }
    // the exe current and every file the same already (the first check after install.ps1, which records no package): nothing
    // was updated, so nothing is said - it is "up to date", and the manifest now says which package this is
    if (exeCurrent && res.files == 0 && res.removed == 0) { res.state = 1; if (log) log("update: up to date (" + want.substr(0, 12) + "; the package beside it checked file by file, every one the same: recorded as " + zipWant.substr(0, 12) + ")"); }
    else if (exeCurrent) { res.state = 3; if (log) log("update: done - the exe was current (" + want.substr(0, 12) + "); the package beside it is " + zipWant.substr(0, 12) + " now; no restart needed"); }
    else { res.state = 2; stagedInThisRun() = want; if (log) log("update: staged - the new exe (" + want.substr(0, 12) + ") and its package are in place; the exe runs from the next start"); }
    return done("");
  }
  // ---- step 3 alone: an exe by itself (no manifest beside it), a release without a zip, or no tar.exe
  std::string fresh;
  if (log) log("update: downloading the new exe (" + want.substr(0, 12) + ")");
  if (from.empty()) { if (!httpGet(exeUrl, fresh, err, 80u << 20)) return fail("the new exe did not download (" + err + ")"); }
  else if (!readFile(from + L"\\" + wide(kExeName), fresh)) return fail("the test folder has no exe");
  if (deck::core::hexOf(deck::core::sha256(fresh)) != want) return fail("the downloaded exe is not the one the signed list names: not installed");
  if (log) log("update: downloaded, " + std::to_string(fresh.size()) + " bytes, its hash is the signed one");
  std::string why3; if (!swapExe(exePath, fresh, why3)) return fail(why3);
  res.state = 2; stagedInThisRun() = want; if (log) log("update: staged - the new exe (" + want.substr(0, 12) + ") is in place; it runs from the next start");
  return res;
}

}  // namespace update
