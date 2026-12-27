// core/deck/owntiles.cpp — see owntiles.hpp.
#include "owntiles.hpp"
#include "platform.hpp"
#include "seams.hpp"
#include "util.hpp"
#include "../session/jsutil.hpp"

#include <algorithm>
#include <set>

namespace deck { namespace core { namespace owntiles {

namespace js = deck::session::js;

// ---------------------------------------------------------------- small things
static bool controlChar(uint32_t cp) { return cp < 0x20 || (cp >= 0x7F && cp < 0xA0); }
static std::string withoutControls(const std::string& s) {
  std::string out;
  for (size_t i = 0; i < s.size();) { size_t j = i; if (!controlChar(js::nextCodePoint(s, j))) out.append(s, i, j - i); i = j; }
  return out;
}
static bool hasControls(const std::string& s) {
  for (size_t i = 0; i < s.size();) if (controlChar(js::nextCodePoint(s, i))) return true;
  return false;
}
// a path as a person pastes it: the blanks and one pair of quotes round it are not part of it
static std::string unquoted(const std::string& s) {
  std::string t = js::trim(s);
  if (t.size() >= 2 && t.front() == '"' && t.back() == '"') t = js::trim(t.substr(1, t.size() - 2));
  return t;
}
static std::string cleanName(const json& v) { return js::trim(js::sliceUnits(js::trim(withoutControls(js::str(v))), MAX_NAME)); }
static bool homePath(const std::string& p) { return p == "~" || p.compare(0, 2, "~/") == 0 || p.compare(0, 2, "~\\") == 0; }
static bool fullPath(const std::string& p, bool win) {
  if (!win) return !p.empty() && p[0] == '/';
  if (p.size() >= 3 && ((p[0] >= 'A' && p[0] <= 'Z') || (p[0] >= 'a' && p[0] <= 'z')) && p[1] == ':' && (p[2] == '\\' || p[2] == '/')) return true;
  return p.size() > 2 && (p[0] == '\\' || p[0] == '/') && p[1] == p[0];        // \\server\share
}
static bool idOk(const std::string& id) {
  if (id.empty() || id.size() > 32) return false;
  for (char c : id) if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9'))) return false;
  return true;
}

std::string programName(const std::string& command) {
  const std::string c = unquoted(command), b = baseName(c);
  return b.empty() ? c : b;
}
// ...without ".exe": the name a row gets that has none
static std::string programTitle(const std::string& command) {
  std::string b = programName(command);
  const std::string e = extName(b);
  if ((e == ".exe" || e == ".com") && b.size() > 4) b.resize(b.size() - 4);
  return b;
}

// ---------------------------------------------------------------- one row: "" or what is wrong with it
static std::string webProblem(const json& r) {
  if (!r.is_object()) return "this is not a web page";
  if (!js::get(r, "name").is_null() && !js::get(r, "name").is_string()) return "the name must be text";
  const std::string url = js::trim(js::str(js::get(r, "url")));
  bool https = url.size() >= 8;
  static const char kScheme[] = "https://";
  for (size_t i = 0; https && i < 8; i++) if (lowerChar(url[i]) != kScheme[i]) https = false;
  if (!https) return "the address must start with https://";
  if (url.size() > MAX_URL) return "the address is too long (" + std::to_string(MAX_URL) + " characters at most)";
  if (!webUrlOk(url)) return "that address cannot be used: https://, the site's name, then the page; no blanks, no user name in it";
  return std::string();
}
static std::string programProblem(const json& r) {
  if (!r.is_object()) return "this is not a program";
  if (!js::get(r, "name").is_null() && !js::get(r, "name").is_string()) return "the name must be text";
  const std::string cmd = unquoted(js::str(js::get(r, "command")));
  if (cmd.empty()) return "name the program to run";
  if (js::str(js::get(r, "command")).size() > MAX_COMMAND) return "the program's path is too long (" + std::to_string(MAX_COMMAND) + " characters at most)";
  if (hasControls(cmd)) return "the program's path has a character that cannot be used";
  const json& args = js::get(r, "args");
  if (!args.is_null() && !args.is_array()) return "the arguments must be a list, one text each";
  if (args.is_array()) {
    if (args.size() > MAX_ARGS) return "at most " + std::to_string(MAX_ARGS) + " arguments";
    for (const json& a : args) {
      if (!a.is_string()) return "the arguments must be a list, one text each";
      const std::string& s = js::str(a);
      if (s.size() > MAX_ARG) return "an argument is too long (" + std::to_string(MAX_ARG) + " characters at most)";
      if (s.find('\0') != std::string::npos) return "an argument has a character that cannot be used";
    }
  }
  const json& cwd = js::get(r, "cwd");
  if (!cwd.is_null() && !cwd.is_string()) return "the folder must be text";
  const std::string dir = unquoted(js::str(cwd));
  if (dir.size() > MAX_COMMAND || hasControls(dir)) return "that folder cannot be used";
  if (!dir.empty() && !homePath(dir) && !fullPath(dir, true) && !fullPath(dir, false)) return "the folder must be a full path (or empty)";
  return std::string();
}
static std::string problemOf(const std::string& kind, const json& r) { return kind == "web" ? webProblem(r) : programProblem(r); }
static std::string rowWords(const std::string& kind, const json& r, size_t i) {
  const std::string name = r.is_object() ? cleanName(js::get(r, "name")) : std::string();
  return !name.empty() ? "\"" + name + "\"" : (kind == "web" ? "web page " : "program ") + std::to_string(i + 1);
}

static std::string checkList(const std::string& kind, const json& list) {
  const std::string what = kind == "web" ? "web pages" : "programs";
  if (!list.is_array()) return "the " + what + " did not come as a list";
  if (list.size() > MAX_ROWS) return "at most " + std::to_string(MAX_ROWS) + " " + what;
  for (size_t i = 0; i < list.size(); i++) { const std::string no = problemOf(kind, list[i]); if (!no.empty()) return rowWords(kind, list[i], i) + ": " + no; }
  return std::string();
}
std::string checkWeb(const json& list) { return checkList("web", list); }
std::string checkPrograms(const json& list) { return checkList("program", list); }

json cleanList(const std::string& kind, const json& list, const std::function<std::string()>& newId, std::vector<std::string>* dropped) {
  json out = json::array();
  if (!list.is_array()) { if (dropped && !list.is_null()) dropped->push_back("it is not a list"); return out; }
  // every id a row brings: a new one is never one of them, wherever its row stands
  std::set<std::string> taken, used;
  for (const json& r : list) { const std::string id = js::str(js::get(r, "id")); if (idOk(id)) taken.insert(id); }
  for (size_t i = 0; i < list.size(); i++) {
    const json& r = list[i];
    const std::string no = out.size() >= MAX_ROWS ? "at most " + std::to_string(MAX_ROWS) + " rows" : problemOf(kind, r);
    if (!no.empty()) { if (dropped) dropped->push_back(rowWords(kind, r, i) + ": " + no); continue; }
    std::string id = js::str(js::get(r, "id"));
    if (!idOk(id) || used.count(id)) {
      const std::string made = newId ? newId() : std::string();
      const std::string base = idOk(made) && made.size() <= 24 ? made : std::string("row");
      id = base;
      for (int n = 2; taken.count(id) || used.count(id); n++) id = base + std::to_string(n);
    }
    used.insert(id);
    json o = { { "id", id } };
    std::string name = cleanName(js::get(r, "name"));
    if (kind == "web") {
      const std::string url = js::trim(js::str(js::get(r, "url")));
      if (name.empty()) name = js::sliceUnits(webSite(url), MAX_NAME);
      o["name"] = name; o["url"] = url;
    } else {
      const std::string cmd = unquoted(js::str(js::get(r, "command")));
      if (name.empty()) name = js::trim(js::sliceUnits(programTitle(cmd), MAX_NAME));
      o["name"] = name.empty() ? std::string("Program") : name; o["command"] = cmd;
      o["args"] = json::array();
      if (js::get(r, "args").is_array()) for (const json& a : js::get(r, "args")) o["args"].push_back(a);
      o["cwd"] = unquoted(js::str(js::get(r, "cwd")));
      o["remote"] = js::get(r, "remote") == json(true);        // only a literal true
    }
    out.push_back(o);
  }
  return out;
}
json cleanWeb(const json& list, const std::function<std::string()>& newId, std::vector<std::string>* dropped) { return cleanList("web", list, newId, dropped); }
json cleanPrograms(const json& list, const std::function<std::string()>& newId, std::vector<std::string>* dropped) { return cleanList("program", list, newId, dropped); }

// ---------------------------------------------------------------- finding a program
std::string expandHome(const std::string& p, const std::string& home) {
  if (!homePath(p)) return p;
  return p.size() <= 2 ? home : joinPath(home, p.substr(2));
}
static std::string quoted(const std::string& s) { return "\"" + s + "\""; }
// a script's own program, for the words: "" = no script (Windows: a file the system starts through another program)
static std::string scriptProgram(const std::string& path) {
  const std::string e = extName(path);
  if (e == ".js" || e == ".mjs" || e == ".cjs") return "node";
  if (e == ".py") return "python";
  if (e == ".ps1") return "powershell.exe";
  if (e == ".cmd" || e == ".bat") return "cmd.exe, with /c";
  return std::string();
}
static std::string scriptWords(const std::string& path, const std::string& runs) {
  return quoted(baseName(path)) + " is a script. Put its program in \"Program\" (" + runs + ") and the file in \"Arguments\".";
}
Program findProgram(const std::string& command, Env& env, Files& files) {
  Program p;
  const bool win = env.os() == "win32";
  const std::string typed = unquoted(command), c = expandHome(typed, env.home());
  if (c.empty()) { p.why = "no program is named. Settings > Programs on this computer."; return p; }
  const std::string script = win ? scriptProgram(c) : std::string();
  const bool path = c.find('/') != std::string::npos || (win && c.find('\\') != std::string::npos);
  if (path) {
    if (!fullPath(c, win)) { p.why = quoted(typed) + " is not a full path."; return p; }
    if (!script.empty()) { p.why = scriptWords(c, script); return p; }
    if (platform::realProgram(env, files, c)) { p.path = c; return p; }
    if (win) for (const char* e : { ".exe", ".com" }) if (platform::realProgram(env, files, c + e)) { p.path = c + e; return p; }
    p.why = quoted(typed) + " was not found on this computer. Settings > Programs on this computer.";
    return p;
  }
  if (!script.empty()) { p.why = scriptWords(c, script); return p; }
  const std::string ext = extName(c);
  if (!win || ext == ".exe" || ext == ".com") p.path = platform::onPath(env, files, c);
  else for (const char* e : { ".exe", ".com" }) if (p.path.empty()) p.path = platform::onPath(env, files, c + e);
  if (!p.path.empty()) return p;
  // Windows: a name that is only a script on the PATH ("npm" is npm.cmd)
  if (win) for (const char* e : { ".cmd", ".bat", ".ps1" }) { const std::string hit = platform::onPath(env, files, c + e); if (!hit.empty()) { p.why = scriptWords(hit, scriptProgram(hit)); return p; } }
  p.why = quoted(typed) + " was not found on this computer (looked through the PATH). Settings > Programs on this computer.";
  return p;
}

// ---------------------------------------------------------------- the deck's own words in a program tile
const char* const kProgramGone = "this program was removed in Settings. Close the tile.";
const char* const kTryAgain = " Press Enter to try again.";
const char* const kStraighten = "\x1b[0m\x1b[?1049l\x1b[?25h\x1b[?1000l\x1b[?1002l\x1b[?1003l\x1b[?1006l\x1b[?1004l\x1b[?2004l\x1b[?2026l\x1b[?1l\x1b>";
std::string deckLine(const std::string& text) { return "\r\n[claude-deck] " + text + "\r\n"; }
// (998 invalid access, 193 not a valid program, 216 wrong kind of program: the file is damaged or half written - an
// update of the program replaces it, and two updates at once leave a mix of both; 32 in use, 5 access denied: it is
// being written or scanned right now; 2 and 3: it is gone)
std::string startHint(const std::string& why) {
  static const std::string mark = "error code: ";
  const size_t at = why.rfind(mark);
  if (at == std::string::npos) return std::string();
  int code = 0; size_t i = at + mark.size(), digits = 0;
  for (; i < why.size() && why[i] >= '0' && why[i] <= '9' && digits < 6; i++, digits++) code = code * 10 + (why[i] - '0');
  if (!digits) return std::string();
  if (code == 998 || code == 193 || code == 216) return " The program file is damaged or half written: an update of it may be running, or two ran at once. Let the update finish, or install the program again, then restart this tile.";
  if (code == 32 || code == 5) return " The program file is in use or locked: an update of it may be running. Restart this tile in a minute.";
  if (code == 2 || code == 3) return " The program file is not there. Install the program again, or set its path in Settings, Providers, then restart this tile.";
  return std::string();
}
std::string endedText(int exitCode) { return deckLine("the program has ended (exit code " + std::to_string(exitCode) + "). Press Enter to start it again."); }

// ---------------------------------------------------------------- the title and the bell
// "0;<title>" and "2;<title>" set the window's title; any other OSC is not one
static std::optional<std::string> titleOf(const std::string& osc) {
  if (osc.size() < 2 || (osc[0] != '0' && osc[0] != '2') || osc[1] != ';') return std::nullopt;
  return js::trim(js::sliceUnits(js::trim(withoutControls(osc.substr(2))), MAX_TITLE));
}
StreamWatch::Seen StreamWatch::feed(const std::string& text) {
  constexpr size_t KEEP = 4096;                     // of one OSC string: far more than a title that is cut at 200 units
  Seen seen;
  auto ended = [&] { if (const std::optional<std::string> t = titleOf(osc_)) seen.title = t; osc_.clear(); at_ = At::Text; };
  for (size_t i = 0; i < text.size();) {
    size_t j = i; js::nextCodePoint(text, j);       // a whole character at a time: a cut never leaves half of one
    const char c = text[i];
    switch (at_) {
      case At::Text:
        if (c == '\x07') seen.bell = true;
        else if (c == '\x1b') at_ = At::Esc;
        break;
      case At::Esc:
        if (c == ']') { osc_.clear(); at_ = At::Osc; }
        else if (c == 'P' || c == 'X' || c == '^' || c == '_') at_ = At::String;    // DCS, SOS, PM, APC
        else if (c == '\x1b') at_ = At::Esc;
        else { if (c == '\x07') seen.bell = true; at_ = At::Text; }
        break;
      case At::Osc:
        if (c == '\x07') ended();
        else if (c == '\x1b') at_ = At::OscEsc;
        else if (c == '\x18' || c == '\x1a') { osc_.clear(); at_ = At::Text; }      // CAN, SUB: given up
        else if (osc_.size() < KEEP) osc_.append(text, i, j - i);
        break;
      case At::OscEsc:                              // ESC \ ends it; ESC and anything else gives it up and begins anew
        if (c == '\\') { ended(); break; }
        osc_.clear(); at_ = At::Esc;
        continue;                                   // (this character again, as what follows an ESC)
      case At::String:
        if (c == '\x1b') at_ = At::StringEsc;
        else if (c == '\x18' || c == '\x1a') at_ = At::Text;
        break;
      case At::StringEsc:
        if (c == '\\') { at_ = At::Text; break; }
        at_ = At::Esc;
        continue;
    }
    i = j;
  }
  return seen;
}

}}}  // namespace deck::core::owntiles
