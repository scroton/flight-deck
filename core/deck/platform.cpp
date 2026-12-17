// core/deck/platform.cpp — see platform.hpp. lib/platform.js, function for function.
#include "platform.hpp"
#include "util.hpp"
#include "../session/jsutil.hpp"

namespace deck { namespace core { namespace platform {

namespace js = deck::session::js;

static std::string join3(const std::string& a, const std::string& b, const std::string& c, const std::string& d = "") {
  std::string p = joinPath(joinPath(a, b), c);
  return d.empty() ? p : joinPath(p, d);
}

std::string claudeExe(Env& env, Files& files, const std::string& override_) {
  if (!override_.empty()) return override_;
  const bool win = env.os() == "win32";
  const std::string home = env.home();
  const std::string local = join3(home, ".local", "bin", win ? "claude.exe" : "claude");
  if (files.isFile(local)) return local;
  if (!win) for (const std::string& p : { std::string("/opt/homebrew/bin/claude"), std::string("/usr/local/bin/claude"), join3(home, ".npm-global", "bin", "claude") }) if (files.isFile(p)) return p;
  return win ? "claude.exe" : "claude";     // a Path lookup
}

std::string agyExe(Env& env, Files& files, const std::string& override_) {
  if (!override_.empty()) return files.isFile(override_) ? override_ : std::string();
  const bool win = env.os() == "win32";
  const std::string la = env.get("LOCALAPPDATA");
  const std::string want = win ? (la.empty() ? std::string() : join3(la, "agy", "bin", "agy.exe")) : join3(env.home(), ".local", "bin", "agy");
  return !want.empty() && files.isFile(want) ? want : std::string();
}

std::string codexExe(Env& env, Files& files, const std::string& override_) {
  if (!override_.empty()) return files.isFile(override_) ? override_ : std::string();
  if (env.os() == "win32") {
    const std::string ad = env.get("APPDATA");
    if (ad.empty()) return std::string();
    const std::string mods = joinPath(joinPath(join3(ad, "npm", "node_modules", "@openai"), "codex"), "node_modules");
    for (const auto& pt : { std::make_pair("codex-win32-x64", "x86_64-pc-windows-msvc"), std::make_pair("codex-win32-arm64", "aarch64-pc-windows-msvc") }) {
      const std::string p = joinPath(joinPath(join3(joinPath(mods, "@openai"), pt.first, "vendor", pt.second), "bin"), "codex.exe");
      if (files.isFile(p)) return p;
    }
    return std::string();
  }
  for (const std::string& p : { join3(env.home(), ".local", "bin", "codex"), std::string("/opt/homebrew/bin/codex"), std::string("/usr/local/bin/codex") }) if (files.isFile(p)) return p;
  return std::string();
}

std::string grokExe(Env& env, Files& files, const std::string& override_) {
  if (!override_.empty()) return files.isFile(override_) ? override_ : std::string();
  const std::string gh = env.get("GROK_HOME");
  const std::string p = join3(gh.empty() ? joinPath(env.home(), ".grok") : gh, "bin", env.os() == "win32" ? "grok.exe" : "grok");
  return files.isFile(p) ? p : std::string();
}

// ---------------------------------------------------------------- finding the four programs (platform.hpp)
bool realProgram(Env& env, Files& files, const std::string& path) {
  if (path.empty()) return false;
  const FileStat st = files.stat(path);
  if (!st.exists || st.isDir) return false;
  return env.os() != "win32" || st.size > 0;          // a 0-byte App Execution Alias opens the Store, never the program
}

static std::vector<std::string> pathFolders(Env& env) {
  const bool win = env.os() == "win32";
  std::string p = env.get("PATH");
  if (p.empty() && win) p = env.get("Path");
  std::vector<std::string> out; std::string cur;
  const char sep = win ? ';' : ':';
  for (size_t i = 0; i <= p.size(); i++) {
    if (i == p.size() || p[i] == sep) {
      std::string d = cur; cur.clear();
      if (d.size() >= 2 && d.front() == '"' && d.back() == '"') d = d.substr(1, d.size() - 2);   // a quoted folder (Windows allows it)
      while (!d.empty() && (d.back() == ' ')) d.pop_back();
      if (!d.empty()) out.push_back(d);
    } else cur += p[i];
  }
  return out;
}

std::string onPath(Env& env, Files& files, const std::string& name, int* folders) {
  const std::vector<std::string> dirs = pathFolders(env);
  if (folders) *folders = (int)dirs.size();
  for (const std::string& d : dirs) { const std::string f = joinPath(d, name); if (realProgram(env, files, f)) return f; }
  return std::string();
}

static bool hasSep(const std::string& s) { return s.find('/') != std::string::npos || s.find('\\') != std::string::npos; }
static std::string pathWords(Env& env) { const int n = (int)pathFolders(env).size(); return "the PATH (" + std::to_string(n) + (n == 1 ? " folder)" : " folders)"); }

// the shared frame of the four: the override, the typed path, the program's own places, the PATH
static Found findWith(Env& env, Files& files, const std::string& override_, const std::string& typed, const std::vector<std::string>& places,
                      const std::string& pathName, const std::function<std::string(const std::string&)>& fromPathHit = nullptr) {
  Found f;
  if (!override_.empty()) {
    if (!hasSep(override_)) { f.looked.push_back(pathWords(env)); f.path = onPath(env, files, override_); return f; }
    f.looked.push_back(override_);
    if (files.isFile(override_)) f.path = override_;     // (as it is: a test's fake may be an empty file)
    return f;
  }
  const std::string t = js::trim(typed);
  if (!t.empty()) {
    f.looked.push_back(t);
    if (realProgram(env, files, t)) { f.path = t; return f; }
    f.typedMissing = true;
  }
  for (const std::string& p : places) { f.looked.push_back(p); if (realProgram(env, files, p)) { f.path = p; return f; } }
  f.looked.push_back(pathWords(env));
  const std::string hit = onPath(env, files, pathName);
  if (!hit.empty()) { f.path = hit; return f; }
  if (fromPathHit) for (const std::string& d : pathFolders(env)) { const std::string p = fromPathHit(d); if (!p.empty()) { f.path = p; return f; } }
  return f;
}

Found findClaude(Env& env, Files& files, const std::string& override_, const std::string& typed) {
  const bool win = env.os() == "win32";
  const std::string home = env.home();
  std::vector<std::string> places = { join3(home, ".local", "bin", win ? "claude.exe" : "claude") };
  if (!win) for (const std::string& p : { std::string("/opt/homebrew/bin/claude"), std::string("/usr/local/bin/claude"), join3(home, ".npm-global", "bin", "claude"), join3(home, ".claude", "local", "claude") }) places.push_back(p);
  return findWith(env, files, override_, typed, places, win ? "claude.exe" : "claude");
}
Found findAgy(Env& env, Files& files, const std::string& override_, const std::string& typed) {
  const bool win = env.os() == "win32";
  const std::string la = env.get("LOCALAPPDATA");
  std::vector<std::string> places;
  if (win) { if (!la.empty()) places.push_back(join3(la, "agy", "bin", "agy.exe")); }
  else places.push_back(join3(env.home(), ".local", "bin", "agy"));
  return findWith(env, files, override_, typed, places, win ? "agy.exe" : "agy");
}
// the npm install's own program under <prefix>\node_modules (Windows): x64, then arm64
static std::string codexInNpm(Env& env, Files& files, const std::string& prefix) {
  const std::string mods = joinPath(joinPath(join3(prefix, "node_modules", "@openai", "codex"), "node_modules"), "@openai");
  for (const auto& pt : { std::make_pair("codex-win32-x64", "x86_64-pc-windows-msvc"), std::make_pair("codex-win32-arm64", "aarch64-pc-windows-msvc") }) {
    const std::string p = joinPath(joinPath(join3(mods, pt.first, "vendor", pt.second), "bin"), "codex.exe");
    if (realProgram(env, files, p)) return p;
  }
  return std::string();
}
Found findCodex(Env& env, Files& files, const std::string& override_, const std::string& typed) {
  const bool win = env.os() == "win32";
  std::vector<std::string> places;
  if (win) {
    const std::string ad = env.get("APPDATA");
    if (!ad.empty()) {
      const std::string prefix = joinPath(ad, "npm");
      const std::string mods = joinPath(joinPath(join3(prefix, "node_modules", "@openai", "codex"), "node_modules"), "@openai");
      for (const auto& pt : { std::make_pair("codex-win32-x64", "x86_64-pc-windows-msvc"), std::make_pair("codex-win32-arm64", "aarch64-pc-windows-msvc") })
        places.push_back(joinPath(joinPath(join3(mods, pt.first, "vendor", pt.second), "bin"), "codex.exe"));
    }
    // OpenAI's own Windows install script: %LOCALAPPDATA%\Programs\OpenAI\Codex\bin
    const std::string la = env.get("LOCALAPPDATA");
    if (!la.empty()) places.push_back(joinPath(joinPath(join3(la, "Programs", "OpenAI", "Codex"), "bin"), "codex.exe"));
  } else for (const std::string& p : { join3(env.home(), ".local", "bin", "codex"), std::string("/opt/homebrew/bin/codex"), std::string("/usr/local/bin/codex") }) places.push_back(p);
  // a codex.cmd on the PATH is an npm launcher: its program is in that npm's own layout
  std::function<std::string(const std::string&)> npm;
  if (win) npm = [&env, &files](const std::string& dir) { return files.isFile(joinPath(dir, "codex.cmd")) ? codexInNpm(env, files, dir) : std::string(); };
  return findWith(env, files, override_, typed, places, win ? "codex.exe" : "codex", npm);
}
Found findGrok(Env& env, Files& files, const std::string& override_, const std::string& typed) {
  const bool win = env.os() == "win32";
  const std::string gh = env.get("GROK_HOME");
  return findWith(env, files, override_, typed, { join3(gh.empty() ? joinPath(env.home(), ".grok") : gh, "bin", win ? "grok.exe" : "grok") }, win ? "grok.exe" : "grok");
}
Found findProgram(const std::string& kind, Env& env, Files& files, const std::string& override_, const std::string& typed) {
  if (kind == "claude") return findClaude(env, files, override_, typed);
  if (kind == "agy") return findAgy(env, files, override_, typed);
  if (kind == "codex") return findCodex(env, files, override_, typed);
  if (kind == "grok") return findGrok(env, files, override_, typed);
  return Found();
}

Shell shellCommand(Env& env) {
  if (env.os() == "win32") return { "powershell.exe", { "-NoLogo" }, "PowerShell" };
  const std::string sh = !env.get("SHELL").empty() ? env.get("SHELL") : std::string("/bin/zsh");
  return { sh, { "-l" }, baseName(sh) };
}

std::string bashPath(Env& env, Files& files, const std::string& override_) {
  if (!override_.empty()) return override_;
  if (env.os() != "win32") return files.isFile("/bin/bash") ? "/bin/bash" : "bash";
  const std::string pf = !env.get("ProgramFiles").empty() ? env.get("ProgramFiles") : std::string("C:\\Program Files");
  const std::string pf86 = !env.get("ProgramFiles(x86)").empty() ? env.get("ProgramFiles(x86)") : std::string("C:\\Program Files (x86)");
  for (const std::string& p : { join3(pf, "Git", "bin", "bash.exe"), join3(pf86, "Git", "bin", "bash.exe"), joinPath(join3(env.get("LOCALAPPDATA"), "Programs", "Git", "bin"), "bash.exe") })
    if (files.isFile(p)) return p;
  return "bash.exe";
}

std::string userswitchPath(Env& env, Files& files, const std::string& appDir, const std::string& resourcesDir) {
  std::vector<std::string> c = { join3(env.home(), ".local", "bin", "userswitch") };
  if (!resourcesDir.empty()) c.push_back(join3(resourcesDir, "bin", "userswitch"));
  c.push_back(join3(appDir, "bin", "userswitch"));
  for (const std::string& p : c) if (files.isFile(p)) return p;
  return join3(appDir, "bin", "userswitch");
}

AliasFiles aliasFiles(Env& env, Files& files) {
  AliasFiles out;
  out.primary = !env.get("USERSWITCH_ZSHRC").empty() ? env.get("USERSWITCH_ZSHRC") : joinPath(env.home(), ".claude-code-account-aliases");
  if (env.os() != "win32") for (const std::string& f : { joinPath(env.home(), ".zshrc"), joinPath(env.home(), ".bashrc") }) if (f != out.primary && files.isFile(f)) out.extra.push_back(f);
  return out;
}

json keyHelp(const std::string& os) {
  if (os == "darwin") return { { "sidebar", "Cmd+B" }, { "fullscreen", "Cmd+Ctrl+F" }, { "prev", "Cmd+Shift+[" }, { "next", "Cmd+Shift+]" }, { "palette", "Cmd+Shift+P" },
    { "settings", "Cmd+," }, { "redraw", "Cmd+R" }, { "zoom", "Cmd+Shift+Enter" }, { "asks", "Cmd+Shift+A" } };
  return { { "sidebar", "F9 / Ctrl+`" }, { "fullscreen", "F10" }, { "prev", "F11" }, { "next", "F12" }, { "palette", "Ctrl+Shift+P" }, { "redraw", "F5" }, { "zoom", "F6" }, { "asks", "F7" } };
}
std::string defaultFontStack(const std::string& os) {
  return os == "darwin" ? "\"Cascadia Mono\", \"SF Mono\", Menlo, Monaco, monospace" : "\"Cascadia Mono\", \"Cascadia Code\", Consolas, monospace";
}

std::string keyAction(const std::string& os, const json& input) {
  const std::string key = js::str(js::get(input, "key")), k = lowerAscii(key), code = js::str(js::get(input, "code"));
  const bool meta = js::truthy(js::get(input, "meta")), shift = js::truthy(js::get(input, "shift")), alt = js::truthy(js::get(input, "alt")), control = js::truthy(js::get(input, "control"));
  if (os == "darwin") {
    if (meta && shift && !alt && k == "p") return "palette";
    if (meta && !shift && !alt && !control && k == "b") return "sidebar";
    if (meta && control && k == "f") return "fullscreen";
    if (meta && shift && (k == "[" || k == "{")) return "prev";
    if (meta && shift && (k == "]" || k == "}")) return "next";
    if (meta && alt && k == "i") return "devtools";
    if (meta && !shift && !alt && !control && k == ",") return "settings";
    if (meta && !shift && !alt && !control && k == "r") return "redraw";
    if (meta && shift && !alt && !control && k == "enter") return "zoom";
    if (meta && shift && !alt && !control && k == "a") return "asks";
    return "";
  }
  if (key == "F5") return "redraw";
  if (key == "F7" && !control && !alt && !meta) return "asks";
  if (key == "F6") return "zoom";
  if (key == "F9" || (control && !shift && !alt && code == "Backquote")) return "sidebar";
  if (key == "F10" && !shift) return "fullscreen";   // Shift+F10: the tile menu (lib/platform.js)
  if (key == "F11") return "prev";
  if (key == "F12") return "next";
  if (control && shift && !alt && k == "p") return "palette";
  if (control && shift && k == "i") return "devtools";
  return "";
}

}}}  // namespace deck::core::platform
