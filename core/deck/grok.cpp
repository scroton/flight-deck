// core/deck/grok.cpp - see grok.hpp.
#include "grok.hpp"
#include "util.hpp"
#include "../session/jsutil.hpp"
#include "../session/transcript.hpp"   // promptKind: a prompt's kind (pause / resume / other)

#include <cstring>
#include <map>
#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdlib>

namespace deck { namespace core { namespace grok {

namespace js = deck::session::js;

json defaults() {
  return { { "enabled", true }, { "label", "gk" }, { "cwd", "" }, { "model", "" }, { "stripEnv", codex::secretEnv() } };
}
bool modelOk(const std::string& name) {
  if (name.empty() || name.size() > 80 || name[0] == '-' || name[0] == '.') return false;
  for (const char c : name) if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-' || c == ':' || c == '/')) return false;
  return true;
}
bool isSessionId(const std::string& id) { return codex::isSessionId(id); }

json settingsOf(const json& sIn) {
  json a = defaults();
  if (sIn.is_object()) for (auto it = sIn.begin(); it != sIn.end(); ++it) a[it.key()] = it.value();
  // the strip list is cleaned as Codex's is (the same names by default)
  const json strip = codex::settingsOf(json{ { "stripEnv", a["stripEnv"] } })["stripEnv"];
  const std::string label = js::sliceUnits(js::trim(js::truthy(a["label"]) ? js::toString(a["label"]) : std::string()), 8);
  const std::string model = js::trim(js::truthy(a["model"]) ? js::toString(a["model"]) : std::string());
  return { { "enabled", a["enabled"] != json(false) }, { "label", label.empty() ? std::string("gk") : label },
    { "cwd", js::trim(js::truthy(a["cwd"]) ? js::toString(a["cwd"]) : std::string()) },
    { "model", modelOk(model) ? model : std::string() }, { "stripEnv", strip } };
}

// ---------------------------------------------------------------- the folders
std::string homeDir(Env& env, const std::string& home) {
  const std::string o = env.get("GROK_HOME");
  return !o.empty() ? o : joinPath(home, ".grok");
}
std::string sessionsDir(Env& env, const std::string& home) { return joinPath(homeDir(env, home), "sessions"); }
std::string activeFile(Env& env, const std::string& home) { return joinPath(homeDir(env, home), "active_sessions.json"); }
std::string configFile(Env& env, const std::string& home) { return joinPath(homeDir(env, home), "config.toml"); }

static std::string normDir(std::string p, bool isWin) {
  for (char& c : p) if (c == '\\') c = '/';
  if (p.compare(0, 4, "//?/") == 0) p.erase(0, 4);
  while (p.size() > 1 && p.back() == '/' && !(p.size() == 3 && p[1] == ':')) p.pop_back();
  return isWin ? lowerAscii(p) : p;
}
bool homeOrAbove(const std::string& dir, const std::string& home, bool isWin) {
  if (dir.empty() || home.empty()) return false;
  const std::string d = normDir(dir, isWin), h = normDir(home, isWin);
  if (d == h) return true;
  const std::string withSep = d.back() == '/' ? d : d + "/";
  return h.compare(0, withSep.size(), withSep) == 0;
}
std::string startFolder(const json& s, const std::string& home, Files& files, bool isWin, std::string& note) {
  note.clear();
  const std::string set = js::str(settingsOf(s)["cwd"]);
  if (!set.empty()) {
    if (homeOrAbove(set, home, isWin)) note = "Settings' Grok folder (" + set + ") is the home folder or holds it: never a Grok tile's folder (Grok would read the instruction files there)";
    else if (files.isDir(set)) return set;
    else note = "Settings' Grok folder (" + set + ") does not exist";
  }
  return joinPath(home, "grok");
}
std::string pauseFolder(const std::string& startFolder) { return codex::pauseFolder(startFolder); }

// the folders Grok walks from `dir`: up to its git root, or `dir` alone when there is none (a git root that is the
// home folder does not count: claude_settings.rs:360-366)
static std::vector<std::string> upToRoot(const std::string& dir, Files& files, const std::string& home, bool isWin) {
  std::vector<std::string> chain;
  for (std::string cur = dir; !cur.empty();) {
    chain.push_back(cur);
    if (files.stat(joinPath(cur, ".git")).exists) {
      if (!home.empty() && normDir(cur, isWin) == normDir(home, isWin)) break;   // (the first root found is the home folder: none)
      return chain;
    }
    const std::string up = dirName(cur);
    if (up.empty() || normDir(up, isWin) == normDir(cur, isWin) || chain.size() > 64) break;
    cur = up;
  }
  return { dir };
}
std::string instructionFile(const std::string& dir, Files& files) {
  if (dir.empty()) return std::string();
  const bool isWin = dir.find('\\') != std::string::npos || (dir.size() > 1 && dir[1] == ':');
  for (const std::string& d : upToRoot(dir, files, std::string(), isWin))
    for (const char* n : { "CLAUDE.md", "CLAUDE.local.md", "AGENTS.md", "AGENT.md" }) { const std::string p = joinPath(d, n); if (files.isFile(p)) return p; }
  return std::string();
}

// ---------------------------------------------------------------- the fence
static std::string trimmed(const std::string& s) { return js::trim(s); }
static std::string dottedKey(const std::string& raw) {          // `a . "b"` -> a.b
  std::string out, part; bool q = false; char qc = 0;
  for (const char c : raw) {
    if (q) { if (c == qc) q = false; else part += c; continue; }
    if (c == '"' || c == '\'') { q = true; qc = c; continue; }
    if (c == '.') { out += (out.empty() ? "" : ".") + trimmed(part); part.clear(); continue; }
    part += c;
  }
  return out + (out.empty() ? "" : ".") + trimmed(part);
}
// a comment cut off a line (a '#' outside quotes)
static std::string uncomment(const std::string& line) {
  bool q = false; char qc = 0;
  for (size_t i = 0; i < line.size(); i++) {
    const char c = line[i];
    if (q) { if (c == '\\' && qc == '"') { i++; continue; } if (c == qc) q = false; continue; }
    if (c == '"' || c == '\'') { q = true; qc = c; continue; }
    if (c == '#') return line.substr(0, i);
  }
  return line;
}
static int depthOf(const std::string& v) { int d = 0; bool q = false; char qc = 0; for (const char c : v) { if (q) { if (c == qc) q = false; continue; } if (c == '"' || c == '\'') { q = true; qc = c; } else if (c == '[' || c == '{') d++; else if (c == ']' || c == '}') d--; } return d; }
// The keys of a config.toml and their values as written (a dotted key under its table, an inline table's keys under its
// own; the last assignment of a key wins): false when a line is not understood, or a value never ends - Grok itself
// takes a file it cannot parse as having none of them.
static bool tomlKeys(const std::string& t, std::map<std::string, std::string>& out) {
  std::string section; int open = 0; std::string multi;
  std::vector<std::string> lines;
  for (size_t at = 0; at <= t.size();) { size_t nl = t.find('\n', at); if (nl == std::string::npos) nl = t.size(); lines.push_back(t.substr(at, nl - at)); at = nl + 1; }
  for (std::string line : lines) {
    if (!line.empty() && line.back() == '\r') line.pop_back();
    if (!multi.empty()) { if (line.find(multi) != std::string::npos) multi.clear(); continue; }   // inside a """ or ''' string
    if (open > 0) { open += depthOf(uncomment(line)); continue; }                                // inside a value over several lines
    const std::string l = trimmed(uncomment(line));
    if (l.empty()) continue;
    if (l[0] == '[') {
      if (l.compare(0, 2, "[[") == 0) { section = "[[array]]"; }
      else { if (l.back() != ']') return false; section = dottedKey(l.substr(1, l.size() - 2)); }
      continue;
    }
    const size_t eq = l.find('=');
    if (eq == std::string::npos || eq == 0) return false;
    const std::string key = dottedKey(l.substr(0, eq)), val = trimmed(l.substr(eq + 1));
    const std::string full = section.empty() ? key : section + "." + key;
    for (const char* m : { "\"\"\"", "'''" }) { const size_t p = val.find(m); if (p != std::string::npos && val.find(m, p + 3) == std::string::npos) multi = m; }
    open = depthOf(val);
    out[full] = val;
    if (!val.empty() && val[0] == '{') {
      // an inline table: { imported = true, ... }
      const std::string inner = val.substr(1, val.find_last_of('}') == std::string::npos ? std::string::npos : val.find_last_of('}') - 1);
      size_t p = 0;
      while (p <= inner.size()) {
        size_t c = inner.find(',', p); if (c == std::string::npos) c = inner.size();
        const std::string kv = inner.substr(p, c - p); p = c + 1;
        const size_t e = kv.find('=');
        if (e != std::string::npos) out[full + "." + dottedKey(kv.substr(0, e))] = trimmed(kv.substr(e + 1));
      }
    }
  }
  return open == 0 && multi.empty();
}
bool claudeImported(const std::string& t) {
  // the TOML Grok reads (claude_import.rs:26-37): [claude_compat] imported = true, also as a dotted key or an inline
  // table. A line this reading does not understand makes the answer no: Grok itself takes a file it cannot parse as
  // "not imported".
  std::map<std::string, std::string> keys;
  if (!tomlKeys(t, keys)) return false;
  const auto it = keys.find("claude_compat.imported");
  return it != keys.end() && it->second == "true";
}
const std::vector<std::string>& compatClaudeCells() {
  static const std::vector<std::string> v = { "skills", "rules", "agents", "mcps", "hooks", "sessions" };
  return v;
}
bool compatClaudeOff(const std::string& t) {
  std::map<std::string, std::string> keys;
  if (!tomlKeys(t, keys)) return false;
  for (const std::string& c : compatClaudeCells()) { const auto it = keys.find("compat.claude." + c); if (it == keys.end() || it->second != "false") return false; }
  return true;
}
std::string fence(Env& env, const std::string& home, const std::string& startFolder, Files& files, const std::string& ownHome) {
  std::vector<std::string> found;
  const std::string claude = joinPath(home, ".claude");
  for (const char* n : { "settings.json", "settings.local.json" }) { const std::string p = joinPath(claude, n); if (files.stat(p).exists) found.push_back(p); }
  // ...and the project's own, from the start folder up to its git root, when the folder is trusted (claude_settings.rs:360-390)
  if (!startFolder.empty()) {
    const bool isWin = env.os() == "win32";
    for (const std::string& d : upToRoot(startFolder, files, home, isWin))
      for (const char* n : { "settings.json", "settings.local.json" }) { const std::string p = joinPath(joinPath(d, ".claude"), n); if (files.stat(p).exists && std::find(found.begin(), found.end(), p) == found.end()) found.push_back(p); }
  }
  if (found.empty()) return std::string();
  const std::string cfg = ownHome.empty() ? configFile(env, home) : joinPath(ownHome, "config.toml");
  std::string text;
  const bool read = files.read(cfg, text);
  const bool imported = read && claudeImported(text);
  // an account folder of its own (2026-12-17): its config.toml has both blocks, the second keeping Claude's skills,
  // rules, agents, MCP servers, hooks and sessions out (Grok's guide, 05-configuration "Harness compatibility")
  const bool cells = ownHome.empty() || (read && compatClaudeOff(text));
  if (imported && cells) return std::string();
  if (ownHome.empty())
    return "Grok would apply Claude's own settings (" + found[0] + ": its permission rules and the environment it gives every command), and no variable turns that off. "
      "Add the line `imported = true` under a `[claude_compat]` heading in " + cfg + " (Grok's own configuration: the deck never writes it), then start the Grok tile again.";
  std::string add;
  if (!imported) add += "`imported = true` under a `[claude_compat]` heading";
  if (!cells) { if (!add.empty()) add += ", and "; add += "`skills = false`, `rules = false`, `agents = false`, `mcps = false`, `hooks = false` and `sessions = false` under a `[compat.claude]` heading"; }
  return "Grok would apply Claude's own settings (" + found[0] + ": its permission rules and the environment it gives every command) in this Grok account's folder (" + ownHome + "), and no variable turns that off. "
    "Add " + add + " to " + cfg + " (this account's own configuration: the deck never writes it), then start the Grok tile again.";
}

// ---------------------------------------------------------------- the launch
const std::vector<std::string>& offEnv() {
  static const std::vector<std::string> v = {
    // what of Claude's, Cursor's and Codex's it reads (compat.rs:84-156; json_config.rs; discovery.rs:343)
    "GROK_CLAUDE_SKILLS_ENABLED", "GROK_CLAUDE_RULES_ENABLED", "GROK_CLAUDE_AGENTS_ENABLED", "GROK_CLAUDE_MCPS_ENABLED", "GROK_CLAUDE_HOOKS_ENABLED", "GROK_CLAUDE_SESSIONS_ENABLED",
    "GROK_CURSOR_SKILLS_ENABLED", "GROK_CURSOR_RULES_ENABLED", "GROK_CURSOR_AGENTS_ENABLED", "GROK_CURSOR_MCPS_ENABLED", "GROK_CURSOR_HOOKS_ENABLED", "GROK_CURSOR_SESSIONS_ENABLED",
    "GROK_CODEX_SESSIONS_ENABLED",
    // its telemetry, the upload of session traces, and its feedback asks (docs/05-configuration.md:565-583, 820-830)
    "GROK_TELEMETRY_ENABLED", "GROK_TELEMETRY_TRACE_UPLOAD", "GROK_TELEMETRY_MIXPANEL_ENABLED", "GROK_FEEDBACK_ENABLED" };
  return v;
}
static void envSet(EnvList& env, const std::string& k, const std::string& v, bool isWin) {
  const std::string want = isWin ? lowerAscii(k) : k;
  env.erase(std::remove_if(env.begin(), env.end(), [&](const std::pair<std::string, std::string>& kv) { return (isWin ? lowerAscii(kv.first) : kv.first) == want; }), env.end());
  env.emplace_back(k, v);
}
Launch launch(const std::string& exe, const std::string& newId, const std::string& resumeId, const EnvList& env, const json& settings, bool isWin, const std::string& cwd) {
  const json a = settingsOf(settings);
  Launch l; l.file = exe;
  if (!cwd.empty()) { l.args.push_back("--cwd"); l.args.push_back(cwd); }
  if (isSessionId(resumeId)) { l.args.push_back("--resume"); l.args.push_back(resumeId); }
  else if (isSessionId(newId)) { l.args.push_back("-s"); l.args.push_back(newId); }
  for (const char* x : { "--permission-mode", "default", "--no-leader", "--no-auto-update" }) l.args.push_back(x);
  const std::string model = js::str(a["model"]);
  if (!model.empty()) { l.args.push_back("-m"); l.args.push_back(model); }
  // (a resumed session keeps the profile it was started with, and Grok refuses any other: one started in a terminal has "off")
  if (!isWin && !isSessionId(resumeId)) { l.args.push_back("--sandbox"); l.args.push_back("workspace"); }
  l.env = codex::stripEnv(env, a["stripEnv"], isWin);
  for (const std::string& k : offEnv()) envSet(l.env, k, "false", isWin);
  return l;
}

// ---------------------------------------------------------------- which folder is a session's
std::string encodeCwd(const std::string& cwd) {
  static const char* hex = "0123456789ABCDEF";
  std::string out;
  for (const unsigned char c : cwd) {
    if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.' || c == '~') out += (char)c;
    else { out += '%'; out += hex[c >> 4]; out += hex[c & 15]; }
  }
  return out;
}
std::string sessionFolder(const std::string& sessionsDir, const std::string& id, const std::string& cwd, Files& files) {
  if (!isSessionId(id)) return std::string();
  if (!cwd.empty()) { const std::string d = joinPath(joinPath(sessionsDir, encodeCwd(cwd)), id); if (files.isDir(d)) return d; }
  for (const std::string& n : files.list(sessionsDir)) { const std::string d = joinPath(joinPath(sessionsDir, n), id); if (files.isDir(d)) return d; }
  return std::string();
}

// ---------------------------------------------------------------- active_sessions.json
// an RFC 3339 time as chrono writes it (up to nine digits of a second: more than Date.parse is sure to take) -> ms, 0 = none
static double isoMs(std::string s) {
  double t = js::dateParse(s);
  if (std::isnan(t)) {
    const size_t dot = s.find('.', 19);
    if (dot != std::string::npos) { size_t e = dot + 1; while (e < s.size() && s[e] >= '0' && s[e] <= '9') e++; if (e - dot > 4) s.erase(dot + 4, e - dot - 4); t = js::dateParse(s); }
  }
  return std::isnan(t) ? 0 : t;
}
static double whenOf(const json& ts) { return ts.is_string() ? isoMs(ts.get<std::string>()) : 0; }
std::vector<Active> activeOf(const std::string& text) {
  std::vector<Active> out;
  const json j = json::parse(text, nullptr, false);
  if (!j.is_array()) return out;
  for (const json& e : j) {
    if (!e.is_object() || !js::get(e, "session_id").is_string() || !js::get(e, "pid").is_number_integer()) continue;
    Active a; a.id = lowerAscii(e["session_id"].get<std::string>()); a.pid = (uint32_t)e["pid"].get<int64_t>(); a.cwd = js::str(js::get(e, "cwd"));
    a.openedAt = whenOf(js::get(e, "opened_at"));
    if (isSessionId(a.id)) out.push_back(a);
  }
  return out;
}
std::string followOf(const std::vector<Active>& list, uint32_t pid, const std::string& current, double since) {
  if (!pid) return std::string();
  const Active* best = nullptr;
  for (const Active& a : list) if (a.pid == pid && a.openedAt >= since - 5000 && (!best || a.openedAt > best->openedAt)) best = &a;
  return best && best->id != lowerAscii(current) ? best->id : std::string();
}

// ---------------------------------------------------------------- what a session's files say
static std::string firstLine(const std::string& text) {
  const std::string t = js::trim(text);
  const size_t nl = t.find_first_of("\r\n");
  return js::sliceUnits(nl == std::string::npos ? t : js::trim(t.substr(0, nl)), 200);
}
static void keepTail(std::string& s) {                    // its last TEXT_MAX bytes, from a character's first byte
  if (s.size() <= TEXT_MAX) return;
  size_t from = s.size() - TEXT_MAX;
  while (from < s.size() && ((unsigned char)s[from] & 0xC0) == 0x80) from++;
  s.erase(0, from);
}
static std::string chunkText(const json& u) {
  const json& c = js::get(u, "content");
  if (js::get(c, "text").is_string()) return c["text"].get<std::string>();
  return std::string();
}
// the newest prompt and the newest answer, after a change of the list
static void settle(View& v) {
  v.hasPrompt = !v.prompts.empty();
  v.promptAt = v.hasPrompt ? v.prompts.back().at : 0;
  v.promptKind = v.hasPrompt ? session::promptKind(v.prompts.back().text) : std::string();
  v.lastText.clear(); v.textAt = 0;
  for (auto p = v.prompts.rbegin(); p != v.prompts.rend(); ++p) if (!js::trim(p->answer).empty()) { v.lastText = p->answer; v.textAt = p->answerAt; break; }
}
void applyEvent(View& v, const std::string& line) {
  if (line.size() < 2) return;
  const json r = json::parse(line, nullptr, false);
  if (!r.is_object()) return;
  const double at = whenOf(js::get(r, "ts"));
  if (at > v.lastAt) v.lastAt = at;
  const std::string type = js::str(js::get(r, "type"));
  if (type == "turn_started") { v.busy = true; v.turnAt = at; v.perms = 0; v.tools.clear(); }
  else if (type == "turn_ended") { v.busy = false; v.doneAt = at; v.perms = 0; v.tools.clear(); }
  else if (type == "permission_requested") { if (v.perms < 64) v.perms++; }
  else if (type == "permission_resolved") { if (v.perms > 0) v.perms--; }
  else if (type == "tool_started") { const std::string n = js::str(js::get(r, "tool_name")); if (!n.empty() && v.tools.size() < 256) v.tools[n]++; }
  else if (type == "tool_completed") { const auto it = v.tools.find(js::str(js::get(r, "tool_name"))); if (it != v.tools.end() && --it->second <= 0) v.tools.erase(it); }
}
void applyUpdate(View& v, const std::string& line) {
  if (line.size() < 2) return;
  const json r = json::parse(line, nullptr, false);
  if (!r.is_object()) return;
  const json& ts = js::get(r, "timestamp");
  const double at = ts.is_number() ? ts.get<double>() * 1000 : 0;   // (whole seconds)
  if (at > v.lastAt) v.lastAt = at;
  const bool xai = js::str(js::get(r, "method")) == "_x.ai/session/update";
  const json& u = js::get(js::get(r, "params"), "update");
  const std::string tag = js::str(js::get(u, "sessionUpdate"));
  if (!xai && tag == "user_message_chunk") {
    const json& meta = js::get(u, "_meta");
    if (js::get(meta, "hostTurn") == json(true)) { v.inUser = false; v.runIndex = -1; v.textBreak = true; return; }   // a turn the session began by itself: no person's prompt
    // a person's prompt: a new one when it opens a counted run (storage/mod.rs:1008-1050, UserRunTurnTracker)
    const json& pi = js::get(meta, "promptIndex");
    const bool given = pi.is_number_integer();
    const int64_t index = given ? pi.get<int64_t>() : -1;
    if (given) v.seenIndex = true;
    const bool counts = v.seenIndex ? given : true;
    const bool fresh = !v.inUser ? true : (v.seenIndex || given) ? index != v.runIndex : false;
    const std::string text = chunkText(u);
    if (fresh) {
      v.runIndex = index; v.inUser = true;
      if (counts) {
        if (v.prompts.empty() && v.promptBase == 0 && given && index > 0) v.promptBase = (size_t)index;   // (a long file read from its end)
        Prompt p; p.at = at; p.text = text; v.prompts.push_back(p);
        if (v.prompts.size() > 64) { v.prompts.erase(v.prompts.begin()); v.promptBase++; }
        if (v.firstPrompt.empty()) v.firstPrompt = firstLine(text);
      }
    } else if (!v.prompts.empty() && counts) { v.prompts.back().text += text; if (v.firstPrompt.empty()) v.firstPrompt = firstLine(v.prompts.back().text); }
    v.textBreak = false;
    settle(v);
    return;
  }
  v.inUser = false; v.runIndex = -1;
  if (xai && tag == "rewind_marker" && js::get(u, "target_prompt_index").is_number_integer()) {
    // every prompt from that one on is gone, with its answers (filter_rewind_by: storage/mod.rs:1572-1594)
    const int64_t target = std::max<int64_t>(0, js::get(u, "target_prompt_index").get<int64_t>());
    const int64_t keep = target - (int64_t)v.promptBase;
    if (keep <= 0) { v.prompts.clear(); v.promptBase = (size_t)target; }
    else if ((size_t)keep < v.prompts.size()) v.prompts.resize((size_t)keep);
    v.textBreak = false;
    settle(v);
    return;
  }
  if (!xai && tag == "agent_message_chunk") {
    const std::string text = chunkText(u);
    if (text.empty() || v.prompts.empty()) return;
    Prompt& p = v.prompts.back();
    if (v.textBreak && !p.answer.empty()) p.answer += "\n\n";
    p.answer += text; keepTail(p.answer);
    p.answerAt = at + 999;                                  // (its second's end: a prompt of the same second came before it)
    v.textBreak = false;
    settle(v);
    return;
  }
  if (tag == "agent_thought_chunk") return;
  v.textBreak = true;
  if (!xai) return;
  if (tag == "task_backgrounded") { const std::string id = js::str(js::get(u, "task_id")); if (!id.empty() && v.jobs.size() < 256) v.jobs[id] = at; }
  else if (tag == "task_completed") v.jobs.erase(js::str(js::get(js::get(u, "task_snapshot"), "task_id")));
  else if (tag == "auto_compact_completed" || tag == "auto_compact_failed" || tag == "auto_compact_cancelled") {
    v.compactedAt = at + 999;
    const json& after = js::get(u, "tokens_after");
    if (tag == "auto_compact_completed" && after.is_number()) v.ctxTokens = std::max(0.0, after.get<double>());   // (signals.json says it at the next turn's end)
  }
  else if (tag == "turn_completed" && !v.evStarted) { v.busy = false; v.doneAt = std::max(v.doneAt, at + 999); }   // (no events.jsonl: the durable turn end)
}
void applySummary(View& v, const std::string& text) {
  const json s = json::parse(text, nullptr, false);
  if (!s.is_object()) return;
  const std::string gen = js::str(js::get(s, "generated_title")), sum = js::str(js::get(s, "session_summary"));
  v.title = !firstLine(gen).empty() ? firstLine(gen) : firstLine(sum);
  v.cwd = js::str(js::get(js::get(s, "info"), "cwd"));
  v.model = js::str(js::get(s, "current_model_id"));
  v.effort = js::str(js::get(s, "reasoning_effort"));
  v.kind = js::str(js::get(s, "session_kind"));
  const json& h = js::get(s, "hidden");
  v.hidden = h.is_boolean() ? h.get<bool>() : v.kind.compare(0, 8, "subagent") == 0;   // (persistence.rs:1383-1389)
  const double t = whenOf(js::get(s, "last_active_at"));
  v.lastActive = t > 0 ? t : whenOf(js::get(s, "updated_at"));
  const json& w = js::get(s, "context_window");
  if (w.is_number() && v.ctxWindow <= 0) v.ctxWindow = w.get<double>();
}
void applySignals(View& v, const std::string& text) {
  const json s = json::parse(text, nullptr, false);
  if (!s.is_object()) return;
  const json& t = js::get(s, "contextTokensUsed"); const json& w = js::get(s, "contextWindowTokens");
  if (t.is_number() && w.is_number() && w.get<double>() > 0) { v.ctxTokens = std::max(0.0, t.get<double>()); v.ctxWindow = w.get<double>(); }
}

// what is new in one of its .jsonl files (a half-written last line waits for the next look)
template <class Apply, class Reset>
static void readLines(Files& files, const std::string& file, uint64_t& offset, bool& started, View& v, Apply apply, Reset reset) {
  if (!started) {
    const FileStat st = files.stat(file);
    if (!st.exists) return;
    started = true;
    if (st.size > FIRST_READ_MAX) {
      uint64_t from = st.size - FIRST_READ_MAX; offset = st.size;
      std::string skip;
      while (from < st.size && files.readRange(file, from, 262144, skip) && !skip.empty()) {
        const size_t nl = skip.find('\n');
        if (nl != std::string::npos) { offset = from + nl + 1; break; }
        from += skip.size();
      }
    }
  }
  std::string text; uint64_t sizeNow = 0;
  if (!files.readFrom(file, offset, text, &sizeNow)) return;
  if (sizeNow < offset) { reset(v); offset = 0; if (!files.readFrom(file, 0, text, &sizeNow)) return; }   // the file was replaced
  size_t at = 0;
  for (;;) {
    const size_t nl = text.find('\n', at);
    if (nl == std::string::npos) break;
    size_t end = nl; if (end > at && text[end - 1] == '\r') end--;
    apply(v, text.substr(at, end - at));
    at = nl + 1;
  }
  offset += at;
}
View readView(const std::string& dir, const View* prev, Files& files) {
  View v = prev ? *prev : View();
  if (dir.empty()) return v;
  v.started = true;
  const double doneBefore = v.doneAt;
  readLines(files, joinPath(dir, "events.jsonl"), v.evOffset, v.evStarted, v, applyEvent,
    [](View& x) { x.busy = false; x.perms = 0; x.tools.clear(); });
  readLines(files, joinPath(dir, "updates.jsonl"), v.upOffset, v.upStarted, v, applyUpdate,
    [](View& x) { x.prompts.clear(); x.promptBase = 0; x.inUser = false; x.seenIndex = false; x.runIndex = -1; x.jobs.clear(); settle(x); });
  // summary.json and signals.json are small: read again when they changed, and after every turn's end
  const bool turnEnded = v.doneAt != doneBefore;
  for (int which = 0; which < 2; which++) {
    const std::string f = joinPath(dir, which ? "signals.json" : "summary.json");
    const FileStat st = files.stat(f);
    if (!st.exists) continue;
    uint64_t& size = which ? v.sigSize : v.sumSize; double& mtime = which ? v.sigMtime : v.sumMtime;
    if (st.size == size && st.mtimeMs == mtime && !turnEnded) continue;
    std::string text;
    if (!files.read(f, text)) continue;
    size = st.size; mtime = st.mtimeMs;
    if (which) applySignals(v, text); else applySummary(v, text);
  }
  return v;
}

std::string waitingFor(const View* v) {
  if (!v || !v->busy) return std::string();
  if (v->perms > 0) return "permission";
  auto open = [&](const char* n) { const auto it = v->tools.find(n); return it != v->tools.end() && it->second > 0; };
  if (open("ask_user_question")) return "question";
  if (open("exit_plan_mode")) return "plan";
  return std::string();
}
json contextOf(const View* v) { return v ? codex::contextFor(v->ctxTokens, v->ctxWindow) : json(); }
std::vector<std::string> jobsOf(const View* v, double startedAt) {
  std::vector<std::string> out;
  if (v) for (const auto& j : v->jobs) if (j.second >= startedAt - 1000) out.push_back(j.first);
  return out;
}
codex::Checkpoint checkpointOf(const View* v, double askedAt, std::string& why) {
  if (!v) { why.clear(); return codex::Checkpoint::Waiting; }
  // (its rows carry whole seconds: a prompt typed at askedAt is written at askedAt - 999 at the earliest)
  return codex::checkpointFrom(v->hasPrompt, v->promptAt, v->busy, v->doneAt, v->lastText, v->textAt, askedAt - 1000, why);
}

// ---------------------------------------------------------------- its screen
static const std::string kActionRequired = "\xE2\x9A\xA0 Action Required";   // U+26A0, title.rs:187-194
int actionRequired(const std::string& drawn) {
  // the newest title that is whole: ESC ] 0 ; text BEL (or ESC \\), and 2 for 0 (crossterm SetTitle writes OSC 0 + BEL)
  int said = -1;
  for (size_t i = 0; (i = drawn.find("\x1b]", i)) != std::string::npos; i += 2) {
    if (i + 3 >= drawn.size() || (drawn[i + 2] != '0' && drawn[i + 2] != '2') || drawn[i + 3] != ';') continue;
    const size_t end = drawn.find_first_of("\x07\x1b", i + 4);
    if (end == std::string::npos) break;                                                      // the rest of it is still to come
    said = drawn.compare(i + 4, kActionRequired.size(), kActionRequired) == 0 ? 1 : 0;
  }
  return said;
}
std::string plainTitle(const std::string& title) {
  std::string t = title;
  if (t.compare(0, kActionRequired.size(), kActionRequired) == 0) { t = t.substr(kActionRequired.size()); if (t.compare(0, 3, " - ") == 0) t = t.substr(3); }
  // a working title starts with one braille sign (U+2800..28FF: E2 A0..A3 xx), then the activity: not a name
  if (t.size() >= 3 && (unsigned char)t[0] == 0xE2 && (unsigned char)t[1] >= 0xA0 && (unsigned char)t[1] <= 0xA3) return std::string();
  const std::string tail = " - grok";
  if (t.size() > tail.size() && t.compare(t.size() - tail.size(), tail.size(), tail) == 0) t.resize(t.size() - tail.size());
  else return std::string();
  return js::trim(t);
}
bool composerVisible(const std::string& recent) {
  for (const char* s : { "Build anything", "Shift+Tab" }) { const size_t at = recent.rfind(s); if (at != std::string::npos && !gateVisible(recent.substr(at))) return true; }
  return false;
}
bool gateVisible(const std::string& recent, bool open) {
  const std::string tail = recent.size() > 16384 ? recent.substr(recent.size() - 16384) : recent;
  size_t gate = std::string::npos;
  for (const char* s : { "Do you trust the contents of this directory?", "Login with ", "A browser window will open for authentication.", "Approve in your browser to finish signing in.",
                          "Waiting for login to complete", "is not yet available for this account", "Enlarge the window to read this notice", "Window too small" }) {
    // an open session shows none of the welcome screens: only a sign-in that ran out, or no room to draw. The other words
    // may stand in an answer ("Login with ..."), and would hold the tile at "setup"
    if (open && strcmp(s, "Approve in your browser to finish signing in.") && strcmp(s, "A browser window will open for authentication.") && strcmp(s, "Window too small")) continue;
    const size_t p = tail.rfind(s); if (p != std::string::npos && (gate == std::string::npos || p > gate)) gate = p;
  }
  if (gate == std::string::npos) return false;
  size_t ready = std::string::npos;
  for (const char* s : { "Build anything", "Type a message...", "Shift+Tab" }) { const size_t p = tail.rfind(s); if (p != std::string::npos && (ready == std::string::npos || p > ready)) ready = p; }
  return ready == std::string::npos || gate > ready;
}
bool limitVisible(const std::string& recent) {
  const std::string tail = recent.size() > 16384 ? recent.substr(recent.size() - 16384) : recent;
  size_t card = std::string::npos;
  for (const char* s : { "You hit your weekly limit.", "You hit your free usage limit.", "hit your spending cap.", "hit the credit limit for your plan.", "Unlock all features with SuperGrok." }) {
    const size_t p = tail.rfind(s); if (p != std::string::npos && (card == std::string::npos || p > card)) card = p;
  }
  if (card == std::string::npos) return false;
  const size_t ready = tail.rfind("Shift+Tab");
  return ready == std::string::npos || card > ready;
}
bool weeklyLeft(const std::string& recent, double& left) {
  const std::string tail = recent.size() > 65536 ? recent.substr(recent.size() - 65536) : recent;
  static const std::string mark = "eekly limit left";        // ("Weekly limit left: 5%"; the W in any case)
  for (size_t at = tail.rfind(mark); at != std::string::npos; at = at == 0 ? std::string::npos : tail.rfind(mark, at - 1)) {
    size_t i = at + mark.size();
    auto skip = [&] {                                       // blanks, the colon, and any escape between the words and the number
      for (;;) {
        if (i < tail.size() && (tail[i] == ' ' || tail[i] == ':')) { i++; continue; }
        if (i + 1 < tail.size() && tail[i] == '\x1b' && tail[i + 1] == '[') { size_t j = i + 2; while (j < tail.size() && !(tail[j] >= 0x40 && tail[j] <= 0x7e)) j++; if (j >= tail.size()) { i = tail.size(); return; } i = j + 1; continue; }
        break;
      }
    };
    skip();
    size_t j = i; while (j < tail.size() && ((tail[j] >= '0' && tail[j] <= '9') || tail[j] == '.')) j++;
    if (j == i || j - i > 6) continue;
    const std::string num = tail.substr(i, j - i);
    i = j; skip();
    if (i >= tail.size() || tail[i] != '%') continue;
    char* end = nullptr; const double v = std::strtod(num.c_str(), &end);
    if (!end || *end || !std::isfinite(v) || v < 0 || v > 100) continue;
    left = v;
    return true;
  }
  return false;
}
json weeklyUsage(double left, double seenAt) {
  const double used = std::round((100 - left) * 10) / 10;
  return { { "session", nullptr }, { "week", { { "used", used }, { "left", left }, { "resetsAt", nullptr } } }, { "at", seenAt }, { "seen", true } };
}
std::string turnOf(bool running, double startedAt, double now, const View* view, bool gate, bool approval, bool open, bool compacting) {
  if (!running) return "off";
  if (gate) return "setup";
  if (!open) return now - startedAt < UP_MS ? "starting" : "setup";
  if (approval) return "waiting";                                     // (its title says a permission waits)
  // a turn this process runs (one the last process left unfinished is over: that process is gone)
  if (view && view->busy && view->turnAt >= startedAt - 1000) return waitingFor(view).empty() ? "busy" : "waiting";
  if (compacting) return "busy";
  if (now - startedAt < UP_MS) return "starting";
  return "idle";
}
std::string typed(const std::string& text, bool isWin) {
  std::string out;
  for (size_t i = 0; i < text.size(); i++) {
    const unsigned char c = (unsigned char)text[i];
    if (c == '\r' || c == '\n' || c == '\t') { if (!isWin) { out += (char)c; continue; } if (c == '\r' && i + 1 < text.size() && text[i + 1] == '\n') i++; out += ' '; continue; }
    if (c < 0x20 || c == 0x7f) continue;                    // no escape, no control key, ever
    out += (char)c;
  }
  if (isWin) while (!out.empty() && out.back() == ' ') out.pop_back();
  if (!out.empty() && out.back() == '\\') out += ' ';       // (a line ending in \ makes Enter a new line: prompt.rs try_send)
  // a last word that starts with @ leaves its file list open, and Enter would take a file from it instead of sending
  // (agent_view/prompt.rs:130-135): a blank after it closes the list
  { const size_t sp = out.find_last_of(" \n\t"); const size_t w = sp == std::string::npos ? 0 : sp + 1; if (w < out.size() && out[w] == '@') out += ' '; }
  return isWin ? out : "\x1b[200~" + out + "\x1b[201~";
}

}}}  // namespace deck::core::grok
