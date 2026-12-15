// windows/src/rename.hpp - an INSTALLED deck that still carries the older file name is renamed in place, once, at its
// first start of this code (2026-12-09, "Groups A and B": ClaudeDeckNative.exe -> FlightDeck.exe; core/deck/edition.hpp
// DECK_EDITION_EXE and DECK_EDITION_LEGACY_*; RENAME-MAP.md row 8, section 3).
//
// WHEN: the running file is named DECK_EDITION_LEGACY_EXE, an install-manifest.json is beside it (a deck install.ps1 made, or
// the self-update kept: an unzipped bare exe is never renamed), and this is the owner's edition (the public one has no older
// name). Never for a --state-dir deck / a test / --probe / --bench (a test sets CLAUDE_DECK_TEST_RENAME=1 AND names a
// --state-dir to try it on a scratch install: the one test hook; CLAUDE_DECK_TEST_RUNKEY then names the scratch HKCU key the
// Run-entry step works on, CLAUDE_DECK_TEST_LNKDIRS (folders separated by ;) the scratch folders searched for shortcuts, and the
// real Start menu / Startup / Desktop / taskbar folders are not looked at). Never while another process of the
// same install runs (its image would be renamed under it; the next start tries again). Once: after a failure the exe's size
// and time are recorded (<state>\rename-tried.json) and it is not tried again until the exe changes (the next release).
//
// WHAT, in this order (all-or-nothing as far as the file system allows; every step is one `[rename] ...` line in
// <state>\local\deck.log; any failure puts back what was changed, logs ONE `[rename] FAILED ...` line, and the deck goes on
// running under the old name - a deck that fails to migrate is still a working deck):
//   1 plan    the files and shortcuts to change are read (and kept, for the undo)
//   2 shortcuts   each shortcut the manifest lists, and - in a real run - every shortcut that points at this exe in the Start
//             menu (Programs, one folder deep), Startup, the Desktop and the taskbar's pinned folder (a "Claude Deck Native
//             Remote.lnk" somebody made, a pin): written pointing at the new exe, under the new name when it carried the old
//             shortcut name ("Claude Deck Native" -> "Flight Deck", "Claude Deck Remote" -> "Flight Deck Remote"; a shortcut
//             already there under the new name that points somewhere else - the Electron deck's "Flight Deck" - is never
//             overwritten: the old name is kept and only retargeted), any other name kept. The older-named file BECOMES the
//             new-named one at the end (step 7): until then both are there.
//   3 run     HKCU Run values that name the old exe path
//   4 json    install-manifest.json (exe, shortcuts, files, product), the one-deck marker active.json (exe), relaunch.json
//   5 exe     the exe renamed (Windows lets a running image be renamed, as update.hpp's swap does) - last but one
//   6 relaunch the same exe under its new name, with the same arguments plus --wait-pid <this pid> - last; this process then
//             exits, and the new one waits for it exactly as after "Restart to finish the update"
//   7 tidy    (after the relaunch started, so nothing can fail it) each older-named shortcut is RENAMED to the new name - the
//             same file, and the shell is told, so a taskbar pin of it keeps its place (Explorer keeps a pin by its file's
//             name; release 33 deleted the file and the pin was drawn blank) -, ClaudeDeckNative.exe.old* removed; the
//             install holds nothing named like the old exe any more
// The window classes, the single-instance lock and the registered window message keep their old names (RENAME-MAP row 29):
// the old process and the new one overlap for a moment and must see each other's lock.
#pragma once
#include <windows.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <propvarutil.h>
#include <tlhelp32.h>
#include <functional>
#include <string>
#include <vector>
#include "update.hpp"
#include "lifecycle.hpp"

namespace deck { namespace rename {

struct Ctx {
  std::wstring stateDir;        // config.json / relaunch.json / local\deck.log live here (--state-dir, else the default folder)
  std::wstring sharedDir;       // where active.json (the one-deck marker) lives
  bool stateDirGiven = false;   // --state-dir named
  bool otherMode = false;       // --shot / --window-shot / --probe / --bench: a test or a look, not the deck
  DWORD waitPid = 0;            // --wait-pid: wait for it before anything
};

inline std::wstring lowerSlash(std::wstring w) { for (auto& c : w) { c = (wchar_t)towlower(c); if (c == L'/') c = L'\\'; } return w; }
inline bool samePath(const std::wstring& a, const std::wstring& b) { return !a.empty() && !b.empty() && lowerSlash(a) == lowerSlash(b); }
inline std::wstring dirOf(const std::wstring& p) { const size_t c = p.find_last_of(L"\\/"); return c == std::wstring::npos ? std::wstring() : p.substr(0, c); }
inline std::wstring leafOf(const std::wstring& p) { const size_t c = p.find_last_of(L"\\/"); return c == std::wstring::npos ? p : p.substr(c + 1); }
inline std::wstring envOf(const wchar_t* n) { wchar_t b[2048] = {}; const DWORD k = GetEnvironmentVariableW(n, b, 2048); return k && k < 2048 ? std::wstring(b, k) : std::wstring(); }

// <state>\local\deck.log, one line, as the rest of the exe's own log (app.cpp appLog) writes it
inline void note(const Ctx& c, const std::string& line) {
  const std::wstring f = c.stateDir + L"\\local\\deck.log";
  SHCreateDirectoryExW(nullptr, dirOf(f).c_str(), nullptr);
  SYSTEMTIME t; GetLocalTime(&t); char ts[32]; snprintf(ts, sizeof ts, "%04d-%02d-%02d %02d:%02d:%02d ", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond);
  std::ofstream o(f.c_str(), std::ios::binary | std::ios::app);
  if (o) o << ts << "[rename] " << line << "\n";
}

// ---- shortcuts (the same COM calls notify.hpp ensureShortcut makes)
struct Lnk { std::wstring target, args, dir, desc, icon, appId; int iconIndex = 0; };
inline const PROPERTYKEY& appIdKey() { static const PROPERTYKEY k = { { 0x9F4C2855, 0x9F79, 0x4B39, { 0xA8, 0xD0, 0xE1, 0xD4, 0x2D, 0xE1, 0xD5, 0xF3 } }, 5 }; return k; }
inline bool readLnk(const std::wstring& path, Lnk& l) {
  IShellLinkW* sl = nullptr; IPersistFile* pf = nullptr; bool ok = false;
  if (SUCCEEDED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, IID_IShellLinkW, (void**)&sl)) && sl && SUCCEEDED(sl->QueryInterface(IID_IPersistFile, (void**)&pf)) && pf && SUCCEEDED(pf->Load(path.c_str(), STGM_READ))) {
    static wchar_t b[32768];
    b[0] = 0; sl->GetPath(b, 32768, nullptr, SLGP_RAWPATH); l.target = b;
    b[0] = 0; sl->GetArguments(b, 32768); l.args = b;
    b[0] = 0; sl->GetWorkingDirectory(b, 32768); l.dir = b;
    b[0] = 0; sl->GetDescription(b, 32768); l.desc = b;
    b[0] = 0; l.iconIndex = 0; sl->GetIconLocation(b, 32768, &l.iconIndex); l.icon = b;
    IPropertyStore* ps = nullptr;
    if (SUCCEEDED(sl->QueryInterface(IID_IPropertyStore, (void**)&ps)) && ps) {
      PROPVARIANT pv; PropVariantInit(&pv);
      if (SUCCEEDED(ps->GetValue(appIdKey(), &pv)) && pv.vt == VT_LPWSTR && pv.pwszVal) l.appId = pv.pwszVal;
      PropVariantClear(&pv); ps->Release();
    }
    ok = true;
  }
  if (pf) pf->Release();
  if (sl) sl->Release();
  return ok;
}
inline bool writeLnk(const std::wstring& path, const Lnk& l) {
  IShellLinkW* sl = nullptr; IPersistFile* pf = nullptr; IPropertyStore* ps = nullptr; bool ok = false;
  if (SUCCEEDED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, IID_IShellLinkW, (void**)&sl)) && sl && SUCCEEDED(sl->QueryInterface(IID_IPersistFile, (void**)&pf)) && pf) {
    sl->SetPath(l.target.c_str()); sl->SetArguments(l.args.c_str()); sl->SetWorkingDirectory(l.dir.c_str()); sl->SetDescription(l.desc.c_str());
    if (!l.icon.empty()) sl->SetIconLocation(l.icon.c_str(), l.iconIndex);
    bool idOk = true;
    if (!l.appId.empty()) {
      idOk = false;
      if (SUCCEEDED(sl->QueryInterface(IID_IPropertyStore, (void**)&ps)) && ps) {
        PROPVARIANT pv; PropVariantInit(&pv); pv.vt = VT_LPWSTR; pv.pwszVal = (LPWSTR)CoTaskMemAlloc((l.appId.size() + 1) * sizeof(wchar_t));
        if (pv.pwszVal) { wcscpy(pv.pwszVal, l.appId.c_str()); idOk = SUCCEEDED(ps->SetValue(appIdKey(), pv)) && SUCCEEDED(ps->Commit()); PropVariantClear(&pv); }
      }
    }
    ok = idOk && SUCCEEDED(pf->Save(path.c_str(), TRUE));
  }
  if (ps) ps->Release();
  if (pf) pf->Release();
  if (sl) sl->Release();
  return ok;
}

// every process other than this one whose image is one of `paths` (the install's exe under either name)
inline std::vector<DWORD> othersRunning(const std::vector<std::wstring>& paths) {
  std::vector<DWORD> out; const DWORD self = GetCurrentProcessId();
  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0); if (snap == INVALID_HANDLE_VALUE) return out;
  PROCESSENTRY32W pe; pe.dwSize = sizeof pe;
  if (Process32FirstW(snap, &pe)) do {
    if (pe.th32ProcessID == self) continue;
    HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pe.th32ProcessID); if (!h) continue;
    wchar_t b[32768]; DWORD n = 32768;
    if (QueryFullProcessImageNameW(h, 0, b, &n)) { for (const auto& p : paths) if (samePath(b, p)) { out.push_back(pe.th32ProcessID); break; } }
    CloseHandle(h);
  } while (Process32NextW(snap, &pe));
  CloseHandle(snap);
  return out;
}

inline std::string fingerprintOf(const std::wstring& exe) {
  WIN32_FILE_ATTRIBUTE_DATA d; if (!GetFileAttributesExW(exe.c_str(), GetFileExInfoStandard, &d)) return "";
  return std::to_string(((unsigned long long)d.nFileSizeHigh << 32) | d.nFileSizeLow) + ":" + std::to_string(((unsigned long long)d.ftLastWriteTime.dwHighDateTime << 32) | d.ftLastWriteTime.dwLowDateTime);
}
// a file replaced whole: written beside, then moved over
inline bool putFile(const std::wstring& path, const std::string& data) {
  if (!update::writeFile(path + L".new", data)) { DeleteFileW((path + L".new").c_str()); return false; }
  if (!MoveFileExW((path + L".new").c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING)) { DeleteFileW((path + L".new").c_str()); return false; }
  return true;
}
// case-insensitive replace of `from` by `to` in `s`
inline std::wstring replaceNoCase(const std::wstring& s, const std::wstring& from, const std::wstring& to, bool& hit) {
  hit = false; if (from.empty()) return s;
  const std::wstring ls = update::lowerW(s), lf = update::lowerW(from);
  std::wstring out; size_t i = 0;
  for (;;) { const size_t j = ls.find(lf, i); if (j == std::wstring::npos) { out += s.substr(i); break; } out += s.substr(i, j - i) + to; i = j + from.size(); hit = true; }
  return out;
}

// The shell is told that a file took another name (and to look at it again). Explorer's taskbar follows a pinned
// shortcut through this; FLUSHNOWAIT, because the process that says it is about to exit and must not wait on a hung shell.
inline void tellShellRenamed(const std::wstring& from, const std::wstring& to) {
  SHChangeNotify(SHCNE_RENAMEITEM, SHCNF_PATHW | SHCNF_FLUSHNOWAIT, from.c_str(), to.c_str());
  SHChangeNotify(SHCNE_UPDATEITEM, SHCNF_PATHW | SHCNF_FLUSHNOWAIT, to.c_str(), nullptr);
}

// true when `hay` holds `word` as UTF-16 (the form Explorer's pin list keeps file names in)
inline bool holdsName(const std::string& hay, const std::wstring& word) {
  if (word.empty()) return false;
  const std::string n((const char*)word.data(), word.size() * sizeof(wchar_t));
  return hay.find(n) != std::string::npos;
}

// THE PIN RELEASE 33 LEFT BEHIND. Its rename step wrote "Flight Deck.lnk" into the taskbar's pinned folder as a new file
// and deleted "Claude Deck Native.lnk"; Explorer's own list of pins (HKCU ...\Explorer\Taskband, value Favorites: each
// pin by its file's name) went on naming the deleted file, so the pin is drawn blank. Seen and measured on the office PC
// 2026-12-15: a rename of the file the shell is told of IS followed by that list, also from this state - the new file
// takes the name the list holds, then is renamed back to its own.
// Runs at a start of the real deck under its new name; does something only when ALL of this holds: the pinned folder
// has the new-named shortcut and it starts this exe, the older-named one is not there, and the list names the older
// file and not the new one. At most 3 tries (<state>\pin-repair.json): with no Explorer to follow, it stops asking.
// A test (the CLAUDE_DECK_TEST_RENAME hook, with a --state-dir) names a scratch pinned folder in CLAUDE_DECK_TEST_PINDIR
// and a FILE holding a copy of the list in CLAUDE_DECK_TEST_TASKBAND; the real folder and the real key are not read then.
inline void repairPin(const Ctx& c) {
  using nlohmann::json;
  if (!DECK_EDITION_LEGACY_EXE[0] || !DECK_EDITION_LEGACY_SHORTCUT[0]) return;
  const std::wstring P = ownExePath();
  if (lowerSlash(leafOf(P)) != lowerSlash(update::wide(DECK_EDITION_EXE))) return;
  const bool hook = envOf(L"CLAUDE_DECK_TEST_RENAME") == L"1" && c.stateDirGiven;
  if ((c.otherMode || c.stateDirGiven) && !hook) return;
  std::wstring dir;
  if (hook) dir = envOf(L"CLAUDE_DECK_TEST_PINDIR");
  else { const std::wstring ad = envOf(L"APPDATA"); if (!ad.empty()) dir = ad + L"\\Microsoft\\Internet Explorer\\Quick Launch\\User Pinned\\TaskBar"; }
  if (dir.empty()) return;
  const std::wstring freshLeaf = update::wide(DECK_EDITION_SHORTCUT) + L".lnk", legacyLeaf = update::wide(DECK_EDITION_LEGACY_SHORTCUT) + L".lnk";
  const std::wstring F = dir + L"\\" + freshLeaf, Old = dir + L"\\" + legacyLeaf;
  if (GetFileAttributesW(F.c_str()) == INVALID_FILE_ATTRIBUTES || GetFileAttributesW(Old.c_str()) != INVALID_FILE_ATTRIBUTES) return;
  auto listIsBehind = [&]() -> bool {                  // Explorer's list names the older file and not the new one
    std::string list;
    if (hook) { const std::wstring f = envOf(L"CLAUDE_DECK_TEST_TASKBAND"); if (f.empty() || !update::readFile(f, list)) return false; }
    else {
      DWORD sz = 0;
      if (RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Taskband", L"Favorites", RRF_RT_REG_BINARY, nullptr, nullptr, &sz) != ERROR_SUCCESS || !sz || sz > (64u << 20)) return false;
      list.resize(sz);
      if (RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Taskband", L"Favorites", RRF_RT_REG_BINARY, nullptr, &list[0], &sz) != ERROR_SUCCESS) return false;
      list.resize(sz);
    }
    return holdsName(list, legacyLeaf) && !holdsName(list, freshLeaf);
  };
  if (!listIsBehind()) return;
  // started by a deck that is on its way out (a restart; the rename step of THIS release, whose last act is the rename
  // Explorer is about to follow): wait for it, give Explorer a moment, and look again
  if (c.waitPid) { waitForPid(c.waitPid, 20000); Sleep(700); if (GetFileAttributesW(F.c_str()) == INVALID_FILE_ATTRIBUTES || GetFileAttributesW(Old.c_str()) != INVALID_FILE_ATTRIBUTES || !listIsBehind()) return; }
  CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  Lnk cur; const bool ours = readLnk(F, cur) && samePath(cur.target, P);
  CoUninitialize();
  if (!ours) return;
  const std::wstring triedFile = c.stateDir + L"\\pin-repair.json"; int tries = 0;
  { std::string t; if (update::readFile(triedFile, t)) { const json j = json::parse(t, nullptr, false); if (j.is_object()) tries = j.value("tries", 0); } }
  if (tries >= 3) return;
  update::writeFile(triedFile, json{ { "tries", tries + 1 } }.dump(2) + "\n");
  if (!MoveFileExW(F.c_str(), Old.c_str(), 0)) { note(c, "taskbar pin: Windows' list of pins still names " + update::utf8(legacyLeaf) + ", and " + update::utf8(freshLeaf) + " could not be renamed (error " + std::to_string(GetLastError()) + "): left as it is"); return; }
  Sleep(250);
  if (!MoveFileExW(Old.c_str(), F.c_str(), 0)) { note(c, "taskbar pin: the shortcut now carries the name Windows' list of pins holds (" + update::utf8(legacyLeaf) + "); it could not be renamed back (error " + std::to_string(GetLastError()) + ")"); return; }
  tellShellRenamed(Old, F);
  note(c, "taskbar pin: Windows' list of pins still named " + update::utf8(legacyLeaf) + " (release 33 wrote " + update::utf8(freshLeaf) + " as a new file); the shortcut was renamed to that name and back so the list follows it (its icon is drawn again once Explorer starts anew)");
}

enum class Result { NotApplicable, Migrated, Failed };

// The migration. Returns Migrated = the new exe has been started: the caller exits at once, doing nothing else.
inline Result migrate(const Ctx& c) {
  using nlohmann::json;
  if (!DECK_EDITION_LEGACY_EXE[0]) return Result::NotApplicable;
  const std::wstring P = ownExePath(), D = dirOf(P);
  const std::wstring legacy = update::wide(DECK_EDITION_LEGACY_EXE), fresh = update::wide(DECK_EDITION_EXE);
  if (lowerSlash(leafOf(P)) != lowerSlash(legacy)) return Result::NotApplicable;        // already the new name (or a test build under another)
  const bool hook = envOf(L"CLAUDE_DECK_TEST_RENAME") == L"1" && c.stateDirGiven;      // the one test hook
  if (c.otherMode && !hook) return Result::NotApplicable;
  if (c.stateDirGiven && !hook) return Result::NotApplicable;                          // a test / scratch deck is never renamed
  const std::wstring N = D + L"\\" + fresh, manifestFile = D + L"\\install-manifest.json";
  json manifest; if (!update::readManifest(manifestFile, manifest)) return Result::NotApplicable;   // a bare exe: nothing to rewrite, nothing to rename
  const std::wstring triedFile = c.stateDir + L"\\rename-tried.json";
  { std::string t; if (update::readFile(triedFile, t)) { const json j = json::parse(t, nullptr, false); if (j.is_object() && j.value("exe", std::string()) == fingerprintOf(P)) return Result::NotApplicable; } }
  // the deck that started this one (a restart) is on its way out; then nothing else of this install may be running
  if (c.waitPid) waitForPid(c.waitPid, 20000);
  { const auto others = othersRunning({ P, N });
    if (!others.empty()) { note(c, "not now: another process of this install is running (pid " + std::to_string(others[0]) + "); " + update::utf8(leafOf(P)) + " is renamed at a start when none is"); return Result::NotApplicable; } }

  CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  std::vector<std::function<void()>> undo;            // run in reverse on a failure
  struct Renamed { std::wstring from, to; Lnk lnk; };
  std::vector<Renamed> afterRename;                   // the older-named shortcuts: each BECOMES the new-named one once the new exe is started
  std::string failed;                                 // set = stop and undo
  auto fail = [&](const std::string& w) { if (failed.empty()) failed = w; };
  note(c, std::string("plan: ") + update::utf8(P) + " -> " + update::utf8(N) + " (an installed deck: " + update::utf8(manifestFile) + " is beside it)");

  // ---- 2 shortcuts
  std::vector<std::wstring> lnks;
  if (manifest.contains("shortcuts") && manifest["shortcuts"].is_array()) for (const auto& s : manifest["shortcuts"]) if (s.is_string()) lnks.push_back(update::wide(s.get<std::string>()));
  const std::wstring legacyLnk = update::wide(DECK_EDITION_LEGACY_SHORTCUT) + L".lnk", freshLnk = update::wide(DECK_EDITION_SHORTCUT) + L".lnk";
  const size_t nManifest = lnks.size();                // the first nManifest are the manifest's: only those are written back to it
  {                                                    // and every other shortcut that starts this exe (the user's own, a taskbar pin)
    std::vector<std::wstring> dirs;
    if (hook) { const std::wstring d = envOf(L"CLAUDE_DECK_TEST_LNKDIRS"); size_t i = 0; while (i <= d.size()) { size_t j = d.find(L';', i); if (j == std::wstring::npos) j = d.size(); if (j > i) dirs.push_back(d.substr(i, j - i)); i = j + 1; } }
    else {
      const KNOWNFOLDERID ids[] = { FOLDERID_Programs, FOLDERID_Startup, FOLDERID_Desktop };
      for (const auto& id : ids) { wchar_t* pth = nullptr; if (SUCCEEDED(SHGetKnownFolderPath(id, 0, nullptr, &pth)) && pth) { dirs.push_back(pth); CoTaskMemFree(pth); } }
      const std::wstring ad = envOf(L"APPDATA"); if (!ad.empty()) dirs.push_back(ad + L"\\Microsoft\\Internet Explorer\\Quick Launch\\User Pinned\\TaskBar");
    }
    for (const auto& d : dirs) {
      std::vector<std::wstring> sub = { d };
      WIN32_FIND_DATAW fd; HANDLE h = FindFirstFileW((d + L"\\*").c_str(), &fd);              // one folder deep (the Start menu's "Programs\<folder>")
      if (h != INVALID_HANDLE_VALUE) { do { const std::wstring n = fd.cFileName; if (n != L"." && n != L".." && (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) sub.push_back(d + L"\\" + n); } while (FindNextFileW(h, &fd)); FindClose(h); }
      for (const auto& s : sub) {
        HANDLE h2 = FindFirstFileW((s + L"\\*.lnk").c_str(), &fd); if (h2 == INVALID_HANDLE_VALUE) continue;
        do {
          if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) continue;
          const std::wstring l = s + L"\\" + fd.cFileName; bool have = false; for (const auto& x : lnks) if (samePath(x, l)) have = true;
          if (have) continue;
          Lnk probe; if (readLnk(l, probe) && samePath(probe.target, P)) lnks.push_back(l);
        } while (FindNextFileW(h2, &fd));
        FindClose(h2);
      }
    }
  }
  const std::wstring legacyRemoteLnk = update::wide(DECK_EDITION_LEGACY_REMOTE_NAME) + L".lnk", freshRemoteLnk = update::wide(DECK_EDITION_REMOTE_NAME) + L".lnk";
  json newLnks = json::array();
  size_t idx = 0;
  for (const auto& l : lnks) {
    const bool inManifest = idx++ < nManifest;
    if (!failed.empty()) break;
    Lnk cur; if (GetFileAttributesW(l.c_str()) == INVALID_FILE_ATTRIBUTES || !readLnk(l, cur)) { note(c, "shortcut " + update::utf8(l) + ": not there, skipped"); continue; }
    if (!samePath(cur.target, P)) { note(c, "shortcut " + update::utf8(l) + ": points at " + update::utf8(cur.target) + ", not at this exe: left as it is"); if (inManifest) newLnks.push_back(update::utf8(l)); continue; }
    std::wstring to = l;
    const std::wstring leaf = lowerSlash(leafOf(l));
    const std::wstring freshName = leaf == lowerSlash(legacyLnk) ? freshLnk : (legacyRemoteLnk.size() > 4 && leaf == lowerSlash(legacyRemoteLnk)) ? freshRemoteLnk : std::wstring();
    if (!freshName.empty()) {
      const std::wstring cand = dirOf(l) + L"\\" + freshName; Lnk there;
      if (GetFileAttributesW(cand.c_str()) == INVALID_FILE_ATTRIBUTES) to = cand;
      else if (readLnk(cand, there) && (samePath(there.target, P) || samePath(there.target, N))) to = cand;
      else note(c, "shortcut name " + update::utf8(freshName) + " is taken in " + update::utf8(dirOf(l)) + " by one that points at " + update::utf8(there.target) + ": it is left alone and the older name is kept");
    }
    std::string before, toBefore; const bool hadTo = !samePath(to, l) && update::readFile(to, toBefore);
    if (!update::readFile(l, before)) { fail("shortcut " + update::utf8(l) + " could not be read"); break; }
    Lnk nl = cur; nl.target = N; if (samePath(cur.icon, P)) nl.icon = N; if (cur.dir.empty() || samePath(cur.dir, D)) nl.dir = D;
    if (!writeLnk(to, nl)) { fail("shortcut " + update::utf8(to) + " could not be written"); break; }
    const std::wstring lCopy = l, toCopy = to;
    undo.push_back([=] { if (!samePath(toCopy, lCopy)) { if (hadTo) putFile(toCopy, toBefore); else DeleteFileW(toCopy.c_str()); } putFile(lCopy, before); });
    if (!samePath(to, l)) afterRename.push_back({ l, to, nl });
    if (inManifest) newLnks.push_back(update::utf8(to));
    note(c, "shortcut " + update::utf8(l) + " -> " + update::utf8(to) + " (target " + update::utf8(N) + ")");
  }

  // ---- 3 HKCU Run
  if (failed.empty()) {
    const std::wstring sub = hook ? envOf(L"CLAUDE_DECK_TEST_RUNKEY") : std::wstring(L"Software\\Microsoft\\Windows\\CurrentVersion\\Run");
    HKEY k = nullptr;
    if (!sub.empty() && RegOpenKeyExW(HKEY_CURRENT_USER, sub.c_str(), 0, KEY_QUERY_VALUE | KEY_SET_VALUE, &k) == ERROR_SUCCESS) {
      for (DWORD i = 0;; i++) {
        wchar_t name[16384]; DWORD nn = 16384, type = 0, sz = 0;
        if (RegEnumValueW(k, i, name, &nn, nullptr, &type, nullptr, &sz) != ERROR_SUCCESS) break;
        if (type != REG_SZ && type != REG_EXPAND_SZ) continue;
        std::wstring data(sz / sizeof(wchar_t) + 1, L'\0'); DWORD sz2 = sz + (DWORD)sizeof(wchar_t);
        if (RegQueryValueExW(k, name, nullptr, &type, (LPBYTE)&data[0], &sz2) != ERROR_SUCCESS) continue;
        data.resize(wcsnlen(data.c_str(), data.size()));
        bool hit = false; const std::wstring nd = replaceNoCase(data, P, N, hit); if (!hit) continue;
        const std::wstring nm = name, oldData = data; const DWORD ty = type;
        if (RegSetValueExW(k, name, 0, type, (const BYTE*)nd.c_str(), (DWORD)((nd.size() + 1) * sizeof(wchar_t))) != ERROR_SUCCESS) { fail("the Run value " + update::utf8(nm) + " could not be rewritten"); break; }
        undo.push_back([=] { HKEY k2 = nullptr; if (RegOpenKeyExW(HKEY_CURRENT_USER, sub.c_str(), 0, KEY_SET_VALUE, &k2) == ERROR_SUCCESS) { RegSetValueExW(k2, nm.c_str(), 0, ty, (const BYTE*)oldData.c_str(), (DWORD)((oldData.size() + 1) * sizeof(wchar_t))); RegCloseKey(k2); } });
        note(c, "Run value " + update::utf8(nm) + " now starts " + update::utf8(N));
      }
      RegCloseKey(k);
    }
  }

  // ---- 4 json: manifest, marker, relaunch.json
  auto rewriteJson = [&](const std::wstring& file, const char* what, const std::function<bool(json&)>& edit) {
    if (!failed.empty()) return;
    std::string raw; if (!update::readFile(file, raw)) return;                       // not there: nothing to rewrite
    std::string body = raw; if (body.size() >= 3 && (unsigned char)body[0] == 0xEF && (unsigned char)body[1] == 0xBB && (unsigned char)body[2] == 0xBF) body.erase(0, 3);
    json j = json::parse(body, nullptr, false); if (!j.is_object()) { note(c, std::string(what) + ": not a JSON object, left as it is"); return; }
    if (!edit(j)) { note(c, std::string(what) + ": does not name this exe, left as it is"); return; }
    if (!putFile(file, j.dump(2, ' ', true) + "\n")) { fail(std::string(what) + " could not be rewritten"); return; }
    undo.push_back([=] { putFile(file, raw); });
    note(c, std::string(what) + " rewritten (" + update::utf8(file) + ")");
  };
  rewriteJson(manifestFile, "install-manifest.json", [&](json& m) {
    m["exe"] = update::utf8(N); m["product"] = DECK_EDITION_SHORTCUT; m["shortcuts"] = newLnks;
    json files = json::array(); bool has = false;
    if (m.contains("files") && m["files"].is_array()) for (const auto& f : m["files"]) {
      if (!f.is_string()) continue;
      const std::wstring w = update::wide(f.get<std::string>());
      if (lowerSlash(w) == lowerSlash(legacy) || lowerSlash(w) == lowerSlash(fresh)) { if (!has) { files.push_back(DECK_EDITION_EXE); has = true; } continue; }
      files.push_back(f);
    }
    if (!has) files.push_back(DECK_EDITION_EXE);
    m["files"] = files; m["renamedFrom"] = DECK_EDITION_LEGACY_EXE;
    SYSTEMTIME t; GetLocalTime(&t); char ts[40]; snprintf(ts, sizeof ts, "%04d-%02d-%02dT%02d:%02d:%02d", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond); m["renamedAt"] = ts;
    return true; });
  rewriteJson(c.sharedDir + L"\\active.json", "active.json", [&](json& j) {
    if (j.contains("exe") && j["exe"].is_string() && samePath(update::wide(j["exe"].get<std::string>()), P)) { j["exe"] = update::utf8(N); return true; } return false; });
  rewriteJson(c.stateDir + L"\\relaunch.json", "relaunch.json", [&](json& j) {
    if (j.contains("command") && j["command"].is_string() && samePath(update::wide(j["command"].get<std::string>()), P)) { j["command"] = update::utf8(N); return true; } return false; });

  // ---- 5 the exe: renamed (a stale copy under the new name - an older updater copied the zip's one beside the old exe - is set aside first)
  const std::wstring bak = N + L".rename-bak"; bool movedStale = false;
  if (failed.empty() && GetFileAttributesW(N.c_str()) != INVALID_FILE_ATTRIBUTES) {
    DeleteFileW(bak.c_str());
    if (!MoveFileExW(N.c_str(), bak.c_str(), MOVEFILE_REPLACE_EXISTING)) fail(update::utf8(N) + " is there and could not be set aside");
    else { movedStale = true; note(c, "a stale " + update::utf8(fresh) + " (an older updater's copy of the package's) set aside"); }
  }
  bool renamed = false;
  if (failed.empty()) {
    if (!MoveFileExW(P.c_str(), N.c_str(), 0)) fail("the exe could not be renamed (error " + std::to_string(GetLastError()) + ")");
    else { renamed = true; note(c, "exe renamed " + update::utf8(leafOf(P)) + " -> " + update::utf8(leafOf(N))); }
  }
  // ---- 6 relaunch
  if (failed.empty()) {
    std::wstring cl = quoteArg(N);
    for (const auto& a : ownArgs()) cl += L" " + quoteArg(a);
    cl += L" --wait-pid " + std::to_wstring(GetCurrentProcessId());
    std::vector<wchar_t> buf(cl.begin(), cl.end()); buf.push_back(L'\0');
    STARTUPINFOW si = { sizeof(si) }; PROCESS_INFORMATION pi = {};
    if (!CreateProcessW(nullptr, buf.data(), nullptr, nullptr, FALSE, CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP, nullptr, nullptr, &si, &pi)) fail("the renamed exe could not be started (error " + std::to_string(GetLastError()) + ")");
    else { CloseHandle(pi.hThread); CloseHandle(pi.hProcess); note(c, "relaunched " + update::utf8(N) + " (pid " + std::to_string(pi.dwProcessId) + ", waits for " + std::to_string(GetCurrentProcessId()) + ")"); }
  }
  if (!failed.empty()) {
    if (renamed) MoveFileExW(N.c_str(), P.c_str(), MOVEFILE_REPLACE_EXISTING);
    if (movedStale) MoveFileExW(bak.c_str(), N.c_str(), MOVEFILE_REPLACE_EXISTING);
    for (auto it = undo.rbegin(); it != undo.rend(); ++it) (*it)();
    update::writeFile(triedFile, json{ { "exe", fingerprintOf(P) }, { "why", failed } }.dump(2) + "\n");
    note(c, "FAILED: " + failed + "; everything put back, running on as " + update::utf8(leafOf(P)) + " (not tried again until the exe changes)");
    CoUninitialize();
    return Result::Failed;
  }
  // ---- 7 tidy
  if (movedStale) DeleteFileW(bak.c_str());
  // A shortcut that changes its name is RENAMED - the same file, under the name the copy of step 2 held until now. Explorer
  // keeps a taskbar pin by its file's NAME and follows a rename it is told of; release 33 wrote the new file and deleted
  // the old one, and the pin was left pointing at a file that was gone (drawn blank; 2026-12-15).
  // The older-named file takes the new content first (in place), so no name the shell follows ever starts an exe that
  // is gone; then the copy goes and the file takes its name. Where that cannot be done the older-named file is removed,
  // as before - the copy under the new name is the shortcut then.
  for (const auto& r : afterRename) {
    std::string body; bool done = false;
    if (update::readFile(r.to, body) && (writeLnk(r.from, r.lnk) || putFile(r.from, body)) && DeleteFileW(r.to.c_str())) {
      if (MoveFileExW(r.from.c_str(), r.to.c_str(), 0)) { done = true; tellShellRenamed(r.from, r.to); note(c, "renamed " + update::utf8(r.from) + " -> " + update::utf8(leafOf(r.to)) + " (the same file: a pin of it keeps its place)"); }
      else putFile(r.to, body);
    }
    if (!done && GetFileAttributesW(r.to.c_str()) != INVALID_FILE_ATTRIBUTES && DeleteFileW(r.from.c_str())) note(c, "removed " + update::utf8(r.from));
  }
  for (int i = 1; i <= 9; i++) { const std::wstring o = P + L".old" + (i == 1 ? std::wstring() : std::to_wstring(i)); if (GetFileAttributesW(o.c_str()) != INVALID_FILE_ATTRIBUTES && DeleteFileW(o.c_str())) note(c, "removed " + update::utf8(o)); }
  note(c, "done: this process exits, the new one takes over");
  CoUninitialize();
  return Result::Migrated;
}

}}  // namespace deck::rename
