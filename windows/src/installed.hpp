// windows/src/installed.hpp — what an installed deck has beside its exe that the exe itself looks after (release 41,
// parity rows A12 / A13):
//   - the GUIDES: docs\USER-GUIDE.md and docs\setup-guide.html in a package (make-package.ps1; Electron ships them in
//     resources\docs), docs\USER-GUIDE.md and build\guide\setup-guide.html in a checkout. The palette opens them.
//   - its "Apps & features" entry (install.ps1 step 4b: a key under HKCU that install-manifest.json names as
//     `appsEntry`): DisplayVersion is put right at each start, so a self-update (update.hpp, which swaps the exe and
//     rewrites the manifest but runs no installer) does not leave the old version showing in Settings > Apps.
// Nothing here writes anything but that one value of that one key, and only when the key names THIS exe's folder.
#pragma once
#include <windows.h>
#include <shellapi.h>
#include <fstream>
#include <sstream>
#include <string>
#include "../../core/third_party/nlohmann/json.hpp"

namespace deck { namespace installed {

inline bool isFile(const std::wstring& p) { const DWORD a = GetFileAttributesW(p.c_str()); return a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY); }
inline std::wstring folderOf(const std::wstring& p) { const size_t s = p.find_last_of(L"\\/"); return s == std::wstring::npos ? std::wstring() : p.substr(0, s); }
inline std::wstring lowerW(std::wstring s) { for (auto& c : s) c = (wchar_t)towlower(c); return s; }
inline std::wstring trimSlash(std::wstring s) { while (!s.empty() && (s.back() == L'\\' || s.back() == L'/')) s.pop_back(); return s; }
inline std::wstring wideOf(const std::string& s) { if (s.empty()) return std::wstring(); const int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), nullptr, 0); std::wstring w((size_t)n, L'\0'); MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), &w[0], n); return w; }

// ---- the guides. `root` = the exe's asset root (App::ownAssetRoot: the exe's folder, or the checkout when the exe is in
// windows\build). which: "user" | "setup". "" = not there.
inline std::wstring guidePath(const std::wstring& root, const std::string& which) {
  const std::wstring r = trimSlash(root);
  const wchar_t* const* tries;
  static const wchar_t* const user[] = { L"\\docs\\USER-GUIDE.md", nullptr };
  static const wchar_t* const setup[] = { L"\\docs\\setup-guide.html", L"\\build\\guide\\setup-guide.html", nullptr };
  tries = which == "setup" ? setup : user;
  for (int i = 0; tries[i]; i++) { const std::wstring p = r + tries[i]; if (isFile(p)) return p; }
  return std::wstring();
}
// Open it as Windows opens such a file (the person's own program for .md / .html); a .md with no program of its own
// goes to Notepad. false = it could not be opened. (A GUI program either way: no console window.)
inline bool openGuide(const std::wstring& path) {
  if (path.empty()) return false;
  const INT_PTR r = (INT_PTR)ShellExecuteW(nullptr, L"open", path.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
  if (r > 32) return true;
  const std::wstring q = L"\"" + path + L"\"";
  return (INT_PTR)ShellExecuteW(nullptr, L"open", L"notepad.exe", q.c_str(), nullptr, SW_SHOWNORMAL) > 32;
}

// ---- the Apps & features entry
inline bool readManifest(const std::wstring& file, nlohmann::json& out) {
  std::ifstream f(file.c_str(), std::ios::binary); if (!f) return false;
  std::stringstream ss; ss << f.rdbuf(); std::string t = ss.str();
  if (t.size() >= 3 && (unsigned char)t[0] == 0xEF && (unsigned char)t[1] == 0xBB && (unsigned char)t[2] == 0xBF) t = t.substr(3);   // PowerShell 5.1 writes a BOM
  out = nlohmann::json::parse(t, nullptr, false);
  return out.is_object();
}
inline std::wstring regString(HKEY k, const wchar_t* name) {
  wchar_t buf[2048] = {}; DWORD type = 0, size = sizeof(buf) - sizeof(wchar_t);
  if (RegQueryValueExW(k, name, nullptr, &type, (BYTE*)buf, &size) != ERROR_SUCCESS || (type != REG_SZ && type != REG_EXPAND_SZ)) return std::wstring();
  return std::wstring(buf, wcsnlen(buf, size / sizeof(wchar_t)));
}
// What DisplayVersion should say: the exe's version, and the release's tag when the manifest knows it (the self-update's
// `updatedTo`, else the installer's `releaseTag`) - as install.ps1 writes it.
inline std::wstring shownVersion(const std::string& version, const nlohmann::json& manifest) {
  std::string tag;
  for (const char* k : { "updatedTo", "releaseTag" }) { auto it = manifest.find(k); if (it != manifest.end() && it->is_string() && !it->get<std::string>().empty()) { tag = it->get<std::string>(); break; } }
  return wideOf(tag.empty() ? version : version + " (" + tag + ")");
}
// At a start: the entry the manifest beside `exePath` names, put right. -> what was done, for the log ("" = nothing to do).
inline std::string refreshAppsEntry(const std::wstring& exePath, const std::string& version) {
  const std::wstring dir = folderOf(exePath);
  nlohmann::json m;
  if (dir.empty() || !readManifest(dir + L"\\install-manifest.json", m)) return "";
  auto e = m.find("appsEntry");
  if (e == m.end() || !e->is_string()) return "";
  std::wstring key = wideOf(e->get<std::string>());
  if (lowerW(key.substr(0, 6)) != L"hkcu:\\") return "apps entry: not under HKCU, left alone";
  key = key.substr(6);
  HKEY k = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, key.c_str(), 0, KEY_QUERY_VALUE | KEY_SET_VALUE, &k) != ERROR_SUCCESS) return "apps entry: gone (uninstalled from Settings, or never made)";
  std::string said;
  const std::wstring loc = regString(k, L"InstallLocation");
  if (lowerW(trimSlash(loc)) != lowerW(trimSlash(dir))) said = "apps entry: it names another folder, left alone";
  else {
    const std::wstring want = shownVersion(version, m), have = regString(k, L"DisplayVersion");
    if (have == want) said = "apps entry: version right";
    else if (RegSetValueExW(k, L"DisplayVersion", 0, REG_SZ, (const BYTE*)want.c_str(), (DWORD)((want.size() + 1) * sizeof(wchar_t))) == ERROR_SUCCESS) {
      std::string a, b; for (wchar_t c : have) a += (char)(c < 128 ? c : '?'); for (wchar_t c : want) b += (char)(c < 128 ? c : '?');
      said = "apps entry: DisplayVersion '" + a + "' -> '" + b + "'";
    } else said = "apps entry: DisplayVersion could not be written";
  }
  RegCloseKey(k);
  return said;
}

} }  // namespace deck::installed
