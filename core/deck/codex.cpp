// core/deck/codex.cpp — see codex.hpp.
#include "codex.hpp"
#include "prompts.hpp"
#include "util.hpp"
#include "../session/jsutil.hpp"
#include "../session/transcript.hpp"   // promptKind: a prompt's kind (pause / resume / other)

#include <algorithm>
#include <cctype>
#include <cmath>

namespace deck { namespace core { namespace codex {

namespace js = deck::session::js;

const std::vector<std::string>& secretEnv() {
  static const std::vector<std::string> v = { "SLACK_MCP_TOKEN", "FLOOR_DB_URL", "SSOT_DB_URL", "GV_SHARED_SECRET", "PLAN_PROD_WEBAPP_TOKEN", "PLAN_PROD_WEBAPP_URL" };
  return v;
}
json defaults() {
  return { { "enabled", true }, { "label", "cx" }, { "cwd", "" }, { "profile", "" }, { "stripEnv", secretEnv() } };
}

static bool envNameOk(const std::string& n) {                // /^[A-Za-z_][A-Za-z0-9_]*$/
  if (n.empty()) return false;
  for (size_t i = 0; i < n.size(); i++) {
    const char c = n[i];
    const bool alpha = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_';
    if (!(alpha || (i > 0 && c >= '0' && c <= '9'))) return false;
  }
  return true;
}
static std::vector<std::string> splitNames(const std::string& s) {   // String.split(/[\s,]+/)
  std::vector<std::string> out; std::string cur;
  for (size_t i = 0; i < s.size();) {
    size_t j = i; const uint32_t cp = js::nextCodePoint(s, j);
    if (cp == ',' || js::isSpace(cp)) { if (!cur.empty()) out.push_back(cur); cur.clear(); }
    else cur.append(s, i, j - i);
    i = j;
  }
  if (!cur.empty()) out.push_back(cur);
  return out;
}
bool profileOk(const std::string& name) {
  if (name.empty() || name.size() > 64 || name[0] == '.' || name[0] == '-') return false;
  for (const char c : name) if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-')) return false;
  return true;
}

json settingsOf(const json& sIn) {
  json a = defaults();
  if (sIn.is_object()) for (auto it = sIn.begin(); it != sIn.end(); ++it) a[it.key()] = it.value();
  std::vector<std::string> names;
  const json& se = a["stripEnv"];
  if (se.is_string()) names = splitNames(se.get<std::string>());
  else if (se.is_array()) for (const json& n : se) names.push_back(js::toString(n));
  else names = secretEnv();
  std::vector<std::string> clean;
  for (const std::string& n0 : names) { const std::string n = js::trim(n0); if (envNameOk(n) && std::find(clean.begin(), clean.end(), n) == clean.end()) clean.push_back(n); }
  const std::string label = js::sliceUnits(js::trim(js::truthy(a["label"]) ? js::toString(a["label"]) : std::string()), 8);
  const std::string profile = js::trim(js::truthy(a["profile"]) ? js::toString(a["profile"]) : std::string());
  json out = { { "enabled", a["enabled"] != json(false) }, { "label", label.empty() ? std::string("cx") : label },
    { "cwd", js::trim(js::truthy(a["cwd"]) ? js::toString(a["cwd"]) : std::string()) },
    { "profile", profileOk(profile) ? profile : std::string() }, { "stripEnv", clean } };
  // a busy Codex tile takes Prepare for compaction, End session and a connection's message through Codex's own
  // `codex queue` (release 41, row 3.9): OFF unless said, and kept only when said (the defaults' shape is unchanged)
  if (a["queueWhenBusy"] == json(true)) out["queueWhenBusy"] = true;
  return out;
}

std::string startFolder(const json& s, const std::string& home, Files& files) {
  const std::string set = js::str(settingsOf(s)["cwd"]);
  if (!set.empty() && files.isDir(set)) return set;
  const std::string ws = joinPath(home, "codex");
  return files.isDir(ws) ? ws : home;
}

std::string pauseFolder(const std::string& startFolder) { return joinPath(joinPath(startFolder, ".flight-deck"), "pause"); }
std::string homeDir(Env& env, const std::string& home) {
  const std::string o = env.get("CODEX_HOME");
  return !o.empty() ? o : joinPath(home, ".codex");
}
std::string sessionsDir(Env& env, const std::string& home) {
  const std::string o = env.get("CLAUDE_DECK_CODEX_SESSIONS");
  return !o.empty() ? o : joinPath(homeDir(env, home), "sessions");
}
std::string indexFile(Env& env, const std::string& home) { return joinPath(dirName(sessionsDir(env, home)), "session_index.jsonl"); }

static bool hexRun(const std::string& s, size_t at, size_t n) {
  if (at + n > s.size()) return false;
  for (size_t i = at; i < at + n; i++) { const char c = s[i]; if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'))) return false; }
  return true;
}
bool isSessionId(const std::string& id) {
  return id.size() == 36 && hexRun(id, 0, 8) && id[8] == '-' && hexRun(id, 9, 4) && id[13] == '-' && hexRun(id, 14, 4) && id[18] == '-' && hexRun(id, 19, 4) && id[23] == '-' && hexRun(id, 24, 12);
}

EnvList stripEnv(const EnvList& env, const json& names, bool isWin) {
  std::set<std::string> drop;
  if (names.is_array()) for (const json& n : names) { std::string k = js::toString(n); if (isWin) for (char& c : k) c = (char)std::toupper((unsigned char)c); drop.insert(k); }
  EnvList out;
  for (const auto& kv : env) {
    std::string k = kv.first; if (isWin) for (char& c : k) c = (char)std::toupper((unsigned char)c);
    if (!drop.count(k)) out.push_back(kv);
  }
  return out;
}

std::string packageRoot(const std::string& exe) {
  std::string p = exe; for (char& c : p) if (c == '\\') c = '/';
  const std::string low = lowerAscii(p);
  // .../node_modules/@openai/codex/node_modules/@openai/codex-<platform>/vendor/<triple>/bin/codex[.exe]
  const std::string mark = "/node_modules/@openai/codex/node_modules/@openai/codex-";
  const size_t at = low.rfind(mark);
  if (at == std::string::npos || low.find("/vendor/", at) == std::string::npos) return std::string();
  const size_t end = at + std::string("/node_modules/@openai/codex").size();
  return exe.substr(0, end);                              // (the same bytes as given: only its separators were read)
}

static void envPut(EnvList& env, const std::string& k, const std::string& v) {
  for (auto& kv : env) if (kv.first == k) { kv.second = v; return; }
  env.emplace_back(k, v);
}
static void envDrop(EnvList& env, const std::string& k) {
  env.erase(std::remove_if(env.begin(), env.end(), [&](const std::pair<std::string, std::string>& kv) { return kv.first == k; }), env.end());
}

Launch launch(const std::string& exe, const std::string& sessionId, const EnvList& env, const json& settings, bool isWin, const std::string& cwd) {
  const json a = settingsOf(settings);
  Launch l; l.file = exe;
  if (isSessionId(sessionId)) { l.args.push_back("resume"); l.args.push_back(sessionId); }
  l.args.push_back("--no-daemon");
  const std::string profile = js::str(a["profile"]);
  if (!profile.empty()) { l.args.push_back("-p"); l.args.push_back(profile); }
  if (!cwd.empty()) { l.args.push_back("-C"); l.args.push_back(cwd); }
  l.env = stripEnv(env, a["stripEnv"], isWin);
  // what Codex's npm launcher sets before it starts this program (bin/codex.js): the package's folder and its manager
  const std::string root = packageRoot(exe);
  if (!root.empty()) {
    for (const char* k : { "CODEX_MANAGED_BY_NPM", "CODEX_MANAGED_BY_BUN", "CODEX_MANAGED_BY_PNPM", "CODEX_MANAGED_BY_VITE_PLUS" }) envDrop(l.env, k);
    envPut(l.env, "CODEX_MANAGED_PACKAGE_ROOT", root);
    envPut(l.env, "CODEX_MANAGED_BY_NPM", "1");
  }
  return l;
}

// ---------------------------------------------------------------- which session file is a tile's
std::string rolloutId(const std::string& name) {
  // rollout-<YYYY-MM-DDTHH-MM-SS>-<uuid>.jsonl
  const std::string low = lowerAscii(name);
  if (low.size() < 8 + 36 + 6 || low.compare(0, 8, "rollout-") != 0 || low.compare(low.size() - 6, 6, ".jsonl") != 0) return std::string();
  const std::string id = low.substr(low.size() - 6 - 36, 36);
  return isSessionId(id) && low[low.size() - 6 - 37] == '-' ? id : std::string();
}
static bool allDigits(const std::string& s, size_t n) { if (s.size() != n) return false; for (const char c : s) if (c < '0' || c > '9') return false; return true; }
// the day folders, newest first (at most `max`)
static std::vector<std::string> dayFolders(const std::string& root, Files& files, int max) {
  std::vector<std::string> out;
  std::vector<std::string> years = files.list(root);
  for (auto y = years.rbegin(); y != years.rend() && (int)out.size() < max; ++y) {
    if (!allDigits(*y, 4)) continue;
    const std::string yd = joinPath(root, *y);
    std::vector<std::string> months = files.list(yd);
    for (auto m = months.rbegin(); m != months.rend() && (int)out.size() < max; ++m) {
      if (!allDigits(*m, 2)) continue;
      const std::string md = joinPath(yd, *m);
      std::vector<std::string> days = files.list(md);
      for (auto d = days.rbegin(); d != days.rend() && (int)out.size() < max; ++d) if (allDigits(*d, 2)) out.push_back(joinPath(md, *d));
    }
  }
  return out;
}
FileTimes listRollouts(const std::string& sessionsDir, const FileTimes& known, Files& files, int days) {
  FileTimes out;
  for (const std::string& dir : dayFolders(sessionsDir, files, days)) {
    for (const std::string& name : files.list(dir)) {
      if (rolloutId(name).empty()) continue;
      const std::string path = joinPath(dir, name);
      const auto k = known.find(path);
      if (k != known.end()) { out[path] = k->second; continue; }
      const FileStat st = files.stat(path);
      if (!st.exists || st.isDir) continue;
      out[path] = st.birthMs != 0 ? st.birthMs : st.mtimeMs;
    }
  }
  return out;
}
std::set<std::string> seenIds(const FileTimes& files) {
  std::set<std::string> out;
  for (const auto& kv : files) { const std::string id = rolloutId(baseName(kv.first)); if (!id.empty()) out.insert(id); }
  return out;
}
std::string findRollout(const std::string& sessionsDir, const std::string& id, Files& files) {
  if (!isSessionId(id)) return std::string();
  const std::string want = lowerAscii(id);
  for (const std::string& dir : dayFolders(sessionsDir, files, 800))
    for (const std::string& name : files.list(dir)) if (rolloutId(name) == want) return joinPath(dir, name);
  return std::string();
}

// the JSON string that starts at s[at] ('"'): its value, or false
static bool jsonStringAt(const std::string& s, size_t at, std::string& out) {
  if (at >= s.size() || s[at] != '"') return false;
  size_t i = at + 1;
  for (; i < s.size(); i++) { if (s[i] == '\\') { i++; continue; } if (s[i] == '"') break; }
  if (i >= s.size()) return false;
  const json j = json::parse(s.substr(at, i - at + 1), nullptr, false);
  if (!j.is_string()) return false;
  out = j.get<std::string>();
  return true;
}
std::string rolloutCwd(const std::string& file, Files& files) {
  std::string head;
  if (!files.readRange(file, 0, 8192, head)) return std::string();
  if (head.find("\"session_meta\"") == std::string::npos) return std::string();
  size_t at = head.find("\"cwd\"");
  if (at == std::string::npos) return std::string();
  at += 5;
  while (at < head.size() && (head[at] == ' ' || head[at] == ':')) at++;
  std::string cwd;
  return jsonStringAt(head, at, cwd) ? cwd : std::string();
}
bool sameFolder(const std::string& a, const std::string& b, bool isWin) {
  auto norm = [isWin](std::string p) {
    for (char& c : p) if (c == '\\') c = '/';
    if (p.compare(0, 4, "//?/") == 0) p.erase(0, 4);
    while (p.size() > 1 && p.back() == '/' && !(p.size() == 3 && p[1] == ':')) p.pop_back();
    return isWin ? lowerAscii(p) : p;
  };
  return !a.empty() && norm(a) == norm(b);
}

std::vector<Claim> claimSessions(const std::vector<ClaimTile>& tiles, const FileTimes& files, double now, bool isWin, Files& fs) {
  std::vector<Claim> out;
  std::set<std::string> held, done;                       // session ids a tile holds; tiles claimed in this pass
  for (const ClaimTile& t : tiles) if (!t.session.empty()) held.insert(lowerAscii(t.session));
  // the files, oldest first
  std::vector<std::pair<double, std::string>> order;
  for (const auto& kv : files) order.emplace_back(kv.second, kv.first);
  std::sort(order.begin(), order.end());
  for (const auto& f : order) {
    const std::string id = rolloutId(baseName(f.second));
    if (id.empty() || held.count(id)) continue;
    std::vector<const ClaimTile*> cand;
    std::string cwd; bool cwdRead = false;
    for (const ClaimTile& t : tiles) {
      if (!t.session.empty() || done.count(t.id) || !t.hasSeen || t.seen.count(id)) continue;
      if (f.first < t.startedAt - CLAIM_BEFORE_MS) continue;
      if (!cwdRead) { cwd = rolloutCwd(f.second, fs); cwdRead = true; }
      if (cwd.empty()) break;                             // its first line is not written yet: the next look
      if (sameFolder(cwd, t.cwd, isWin)) cand.push_back(&t);
    }
    if (cand.empty()) continue;
    const ClaimTile* pick = nullptr;
    if (cand.size() == 1) pick = cand[0];
    else {
      // the one an Enter was typed into just before the file was born
      double best = 0;
      for (const ClaimTile* t : cand) for (const double e : t->enters) {
        const double gap = f.first - e;
        if (gap < -ENTER_BEFORE_MS || gap > ENTER_AFTER_MS) continue;
        const double d = std::fabs(gap);
        if (!pick || d < best) { pick = t; best = d; }
      }
      if (!pick && now - f.first > CLAIM_ANY_MS) { pick = cand[0]; for (const ClaimTile* t : cand) if (t->startedAt < pick->startedAt) pick = t; }
    }
    if (!pick) continue;
    out.push_back({ pick->id, id, f.second });
    held.insert(id); done.insert(pick->id);
  }
  return out;
}

// ---------------------------------------------------------------- what a session file says
static std::string firstLine(const std::string& text) {
  const std::string t = js::trim(text);
  const size_t nl = t.find_first_of("\r\n");
  return js::sliceUnits(nl == std::string::npos ? t : js::trim(t.substr(0, nl)), 200);
}
static std::string itemText(const json& item) {
  const json& c = js::get(item, "content");
  std::string out;
  if (c.is_array()) for (const json& part : c) { const json& t = js::get(part, "text"); if (t.is_string()) { if (!out.empty()) out += "\n"; out += t.get<std::string>(); } }
  else if (c.is_string()) out = c.get<std::string>();
  return out;
}
json usageOf(const json& rl, double at) {
  if (!rl.is_object()) return json();
  auto bucket = [](const json& b) -> json {
    if (!b.is_object() || !js::get(b, "used_percent").is_number()) return json();
    const double used = std::max(0.0, std::min(100.0, js::round(js::get(b, "used_percent").get<double>() * 10) / 10));
    const json& r = js::get(b, "resets_at");
    const double t = r.is_number() ? r.get<double>() * 1000 : 0;
    return { { "used", used }, { "resetsAt", t > 86400000 ? json(isoTime(t)) : json() } };
  };
  const json session = bucket(js::get(rl, "primary")), week = bucket(js::get(rl, "secondary"));
  if (session.is_null() && week.is_null()) return json();
  const json& plan = js::get(rl, "plan_type");
  return { { "session", session }, { "week", week }, { "plan", plan.is_string() ? plan : json() }, { "at", at } };
}
json contextOf(const View* v) { return v ? contextFor(v->ctxTokens, v->ctxWindow) : json(); }
json contextFor(double t, double w) {
  if (!(w > 0)) return json();
  const char* level = t > std::min(500000.0, 0.85 * w) ? "red" : t >= std::min(400000.0, 0.70 * w) ? "yellow" : "green";
  return { { "used", std::min(100.0, js::round(100 * t / w)) }, { "tokens", t }, { "window", w }, { "level", level } };
}
// a tool call's output as text parts: Codex writes one string, or a list of { type, text }
static std::vector<std::string> outputParts(const json& out) {
  std::vector<std::string> parts;
  if (out.is_string()) parts.push_back(out.get<std::string>());
  else if (out.is_array()) for (const json& p : out) if (js::get(p, "text").is_string()) parts.push_back(p["text"].get<std::string>());
  return parts;
}
// the cell of "Script running with cell ID 15" ("" = the output does not say a script runs on)
static std::string runningCell(const std::vector<std::string>& parts) {
  const std::string words = "Script running with cell ID ";
  if (parts.empty() || parts[0].compare(0, words.size(), words) != 0) return std::string();   // (its own first words: not a file it read)
  std::string n; for (size_t i = words.size(); i < parts[0].size() && parts[0][i] >= '0' && parts[0][i] <= '9' && n.size() < 12; i++) n += parts[0][i];
  return n;
}
// a command that runs on: { chunk_id, session_id, ... } without an exit code
static void openJobs(View& v, const json& r, double at) {
  if (r.is_array()) { for (const json& x : r) if (x.is_object()) openJobs(v, x, at); return; }
  if (!r.is_object() || js::get(r, "chunk_id").is_null() || !js::get(r, "session_id").is_number_integer() || js::get(r, "exit_code").is_number()) return;
  v.jobs[std::to_string(r["session_id"].get<int64_t>())] = at;       // (a number is used again by a later process: the newest time counts)
}
static void applyCall(View& v, const json& p, double at) {
  const std::string type = js::str(js::get(p, "type")), call = js::str(js::get(p, "call_id"));
  if (type == "function_call") {
    const std::string name = js::str(js::get(p, "name"));
    const json& raw = js::get(p, "arguments");
    const json args = raw.is_string() ? json::parse(raw.get<std::string>(), nullptr, false) : raw;
    if (name == "request_user_input") { v.waiting = true; v.waitCall = call; }
    else if (name == "request_user_input_async") {
      v.asked = true; v.askedAt = at; v.question.clear(); v.options.clear();
      const json& q = js::get(args, "questions");
      if (q.is_array() && !q.empty()) for (const char* k : { "title", "question" }) if (v.question.empty() && js::get(q[0], k).is_string()) v.question = firstLine(q[0][k].get<std::string>());
      // its options (seen in real calls: { questions: [{ title, options: [<string>, ...] }] }; Codex's protocol also has
      // { label, description } objects): one question = its options as buttons; several = no one-line answer, none
      if (q.is_array() && q.size() == 1) {
        const json& o = js::get(q[0], "options");
        if (o.is_array()) for (const json& x : o) {
          const json& l = x.is_string() ? x : js::get(x, "label");
          const std::string s = l.is_string() ? firstLine(l.get<std::string>()) : std::string();
          if (!s.empty() && v.options.size() < 12 && std::find(v.options.begin(), v.options.end(), s) == v.options.end()) v.options.push_back(s);
        }
      } else if (q.is_array() && q.size() > 1 && !v.question.empty()) v.question += " (and " + std::to_string(q.size() - 1) + (q.size() == 2 ? " more question)" : " more questions)");
    } else if (name == "wait" && !call.empty()) {
      const json& c = js::get(args, "cell_id");
      v.waitCells[call] = c.is_string() ? c.get<std::string>() : c.is_number_integer() ? std::to_string(c.get<int64_t>()) : std::string();
    }
    return;
  }
  if (type != "function_call_output" && type != "custom_tool_call_output") return;
  if (!v.waitCall.empty() && call == v.waitCall) { v.waiting = false; v.waitCall.clear(); }
  const std::vector<std::string> parts = outputParts(js::get(p, "output"));
  const std::string cell = runningCell(parts);
  const auto w = v.waitCells.find(call);
  if (w != v.waitCells.end()) { if (cell.empty()) v.jobs.erase("cell " + w->second); v.waitCells.erase(w); }
  if (!cell.empty()) v.jobs["cell " + cell] = at;
  for (const std::string& t : parts) if (t.find("\"session_id\"") != std::string::npos) openJobs(v, json::parse(t, nullptr, false), at);
}
bool deckPrompt(const std::string& text) {
  static const std::vector<std::string> starts = [] {
    std::vector<std::string> out;
    for (const char* id : { "codex.prep.continue", "codex.prep.park", "codex.prep.desk", "codex.prep.quick", "codex.compact", "codex.carry-on", "codex.end" }) { const std::string b = prompts::builtin(id).substr(0, 30); if (!b.empty()) out.push_back(b); }
    return out;
  }();
  for (const std::string& s : starts) if (text.compare(0, s.size(), s) == 0) return true;
  return false;
}
void applyLine(View& v, const std::string& line) {
  if (line.size() < 2) return;
  const json r = json::parse(line, nullptr, false);
  if (!r.is_object()) return;
  const json& ts = js::get(r, "timestamp");
  double at = ts.is_string() ? js::dateParse(ts.get<std::string>()) : 0;
  if (std::isnan(at)) at = 0;
  if (at > v.lastAt) v.lastAt = at;
  const std::string type = js::str(js::get(r, "type"));
  const json& p = js::get(r, "payload");
  if (type == "turn_context") {
    if (js::get(p, "model").is_string()) v.model = p["model"].get<std::string>();
    v.effort = js::get(p, "effort").is_string() ? p["effort"].get<std::string>() : std::string();
    return;
  }
  if (type == "compacted") { v.compactedAt = at; v.ctxTokens = v.ctxWindow = 0; return; }
  if (type != "event_msg") {
    if (type == "response_item") { if (v.waitCall.empty()) v.waiting = false; applyCall(v, p, at); }
    return;
  }
  const std::string k = js::str(js::get(p, "type"));
  if (k == "task_started") { v.busy = true; v.waiting = false; v.waitCall.clear(); v.turnAt = at; }
  else if (k == "task_complete" || k == "turn_complete" || k == "turn_aborted") {
    v.busy = false; v.waiting = false; v.waitCall.clear(); v.doneAt = at;
    const json& m = js::get(p, "last_agent_message");
    if (m.is_string() && !js::trim(m.get<std::string>()).empty()) { v.lastText = m.get<std::string>(); v.textAt = at; }
  }
  else if (k == "token_count") {
    const json u = usageOf(js::get(p, "rate_limits"), at); if (!u.is_null()) v.usage = u;
    const json& info = js::get(p, "info"); const json& held = js::get(js::get(info, "last_token_usage"), "total_tokens"); const json& win = js::get(info, "model_context_window");
    if (held.is_number() && win.is_number() && win.get<double>() > 0) { v.ctxTokens = std::max(0.0, held.get<double>()); v.ctxWindow = win.get<double>(); }
  }
  else if (k == "context_compacted") { v.compactedAt = at; v.ctxTokens = v.ctxWindow = 0; }
  else if (k == "exec_approval_request" || k == "apply_patch_approval_request" || k == "request_permissions" || k == "request_user_input" || k == "elicitation_request") v.waiting = true;
  else if (k == "item_completed") {
    if (v.waitCall.empty()) v.waiting = false;
    const json& item = js::get(p, "item");
    const std::string it = js::str(js::get(item, "type"));
    if (it == "UserMessage") {
      const std::string text = itemText(item);
      v.hasPrompt = true; v.promptAt = at; v.promptKind = session::promptKind(text);   // (a PAUSE / RESUME prompt, the deck's or a pasted one: pause.hpp)
      if (v.promptKind != "pause" && v.promptKind != "resume" && !deckPrompt(text)) { v.asked = false; v.question.clear(); v.options.clear(); v.answeredAt = at; }   // the person spoke: that is the answer
      if (v.title.empty()) v.title = firstLine(text);
    } else if (it == "CommandExecution") {
      const json& n = js::get(item, "process_id");                                        // a command ended, maybe long after its turn
      v.jobs.erase(n.is_string() ? n.get<std::string>() : n.is_number_integer() ? std::to_string(n.get<int64_t>()) : std::string());
    } else if (it == "AgentMessage") {
      const std::string text = itemText(item);
      if (!js::trim(text).empty()) { v.lastText = text; v.textAt = at; }
    }
  }
}
View rolloutView(const std::string& file, const View* prev, Files& files) {
  View v = prev ? *prev : View();
  if (file.empty()) return v;
  if (!v.started) {
    // a long session: its beginning is not read (its title is the thread name's job)
    const FileStat st = files.stat(file);
    if (!st.exists) return v;
    v.started = true;
    if (st.size > FIRST_READ_MAX) {
      // from the first line that starts in its last 4 MB (a line can be long: a tool's whole output)
      uint64_t from = st.size - FIRST_READ_MAX; v.offset = st.size;
      std::string skip;
      while (from < st.size && files.readRange(file, from, 262144, skip) && !skip.empty()) {
        const size_t nl = skip.find('\n');
        if (nl != std::string::npos) { v.offset = from + nl + 1; break; }
        from += skip.size();
      }
    }
  }
  std::string text; uint64_t sizeNow = 0;
  if (!files.readFrom(file, v.offset, text, &sizeNow)) return v;
  if (sizeNow < v.offset) { View fresh; fresh.started = true; v = fresh; if (!files.readFrom(file, 0, text, &sizeNow)) return v; }   // the file was replaced
  size_t at = 0;
  for (;;) {
    const size_t nl = text.find('\n', at);
    if (nl == std::string::npos) break;                   // a line still being written waits for the next look
    size_t end = nl; if (end > at && text[end - 1] == '\r') end--;
    applyLine(v, text.substr(at, end - at));
    at = nl + 1;
  }
  v.offset += at;
  return v;
}

// an answer's lines, without the marks around one (`**`, a code fence, a quote's `>`) and trimmed
static std::vector<std::string> plainLines(const std::string& text) {
  std::vector<std::string> out;
  for (size_t at = 0; at <= text.size();) {
    size_t end = text.find('\n', at); if (end == std::string::npos) end = text.size();
    std::string l; for (size_t i = at; i < end; i++) if (text[i] != '*' && text[i] != '`') l += text[i];
    l = js::trim(l);
    while (!l.empty() && l[0] == '>') l = js::trim(l.substr(1));
    out.push_back(l);
    at = end + 1;
  }
  return out;
}
bool checkpointReadyLine(const std::string& text) {
  const std::vector<std::string> lines = plainLines(text);
  for (auto l = lines.rbegin(); l != lines.rend(); ++l) if (!l->empty()) return *l == "CHECKPOINT READY";
  return false;
}
Checkpoint checkpointOf(const View* v, double askedAt, std::string& why) {
  if (!v) { why.clear(); return Checkpoint::Waiting; }
  return checkpointFrom(v->hasPrompt, v->promptAt, v->busy, v->doneAt, v->lastText, v->textAt, askedAt, why);
}
Checkpoint checkpointFrom(bool hasPrompt, double promptAt, bool busy, double doneAt, const std::string& lastText, double textAt, double askedAt, std::string& why) {
  why.clear();
  if (!hasPrompt || promptAt < askedAt) return Checkpoint::Waiting;                       // the prompt is not in the file yet
  if (!busy && doneAt < promptAt) return Checkpoint::Waiting;                             // its turn's end is not
  if (lastText.empty() || textAt < promptAt) { why = "its turn ended without an answer"; return Checkpoint::NotReady; }   // (an older answer is never read as this one's)
  if (checkpointReadyLine(lastText)) return Checkpoint::Ready;
  const std::string blocked = "CHECKPOINT BLOCKED";
  for (const std::string& l : plainLines(lastText)) if (l.compare(0, blocked.size(), blocked) == 0) { why = "the session answered \"" + js::sliceUnits(l, BLOCKED_WHY_MAX) + "\""; return Checkpoint::NotReady; }
  why = "its last answer does not end with the line CHECKPOINT READY";
  return Checkpoint::NotReady;
}

std::string threadName(const std::string& indexText, const std::string& id) {
  if (!isSessionId(id)) return std::string();
  const std::string want = lowerAscii(id);
  std::string name;
  size_t at = 0;
  while (at < indexText.size()) {
    size_t nl = indexText.find('\n', at); if (nl == std::string::npos) nl = indexText.size();
    const std::string line = indexText.substr(at, nl - at);
    at = nl + 1;
    if (lowerAscii(line).find(want) == std::string::npos) continue;
    const json r = json::parse(line, nullptr, false);
    if (!r.is_object() || lowerAscii(js::str(js::get(r, "id"))) != want) continue;
    const json& n = js::get(r, "thread_name");
    if (n.is_string()) name = firstLine(n.get<std::string>());
  }
  return name;
}

bool setupVisible(const std::string& recent) {
  // what it last drew: the newest of its setup screen's lines against the newest of its composer's
  const std::string tail = recent.size() > 16384 ? recent.substr(recent.size() - 16384) : recent;
  size_t setup = std::string::npos;
  for (const char* s : { "Input disabled until setup completes", "Set up the Codex agent sandbox", "Setting up sandbox" }) { const size_t p = tail.rfind(s); if (p != std::string::npos && (setup == std::string::npos || p > setup)) setup = p; }
  if (setup == std::string::npos) return false;
  size_t ready = std::string::npos;
  for (const char* s : { "Ask Codex to do anything", "Ask a follow-up question", "context left", "? for shortcuts" }) { const size_t p = tail.rfind(s); if (p != std::string::npos && (ready == std::string::npos || p > ready)) ready = p; }
  return ready == std::string::npos || setup > ready;
}
int actionRequired(const std::string& drawn) {
  // the newest title that is whole: ESC ] 0 ; text BEL (or ESC \\), and 2 for 0
  int said = -1;
  for (size_t i = 0; (i = drawn.find("\x1b]", i)) != std::string::npos; i += 2) {
    if (i + 3 >= drawn.size() || (drawn[i + 2] != '0' && drawn[i + 2] != '2') || drawn[i + 3] != ';') continue;
    const size_t end = drawn.find_first_of("\x07\x1b", i + 4);
    if (end == std::string::npos) break;                                                     // the rest of it is still to come
    const std::string t = drawn.substr(i + 4, end - i - 4);
    said = t.size() > 5 && t[0] == '[' && t.compare(4, 17, "] Action Required") == 0 ? 1 : 0;
  }
  return said;
}
std::string plainTitle(const std::string& title) {
  std::string t = title;
  if (t.size() > 5 && t[0] == '[' && t.compare(4, 17, "] Action Required") == 0) { t = t.substr(21); if (t.compare(0, 3, " | ") == 0) t = t.substr(3); }
  // one braille sign (U+2800..28FF: E2 A0..A3 xx) and the space behind it: it works
  if (t.size() >= 4 && (unsigned char)t[0] == 0xE2 && (unsigned char)t[1] >= 0xA0 && (unsigned char)t[1] <= 0xA3 && t[3] == ' ') t = t.substr(4);
  return js::trim(t);
}
std::vector<std::string> jobsOf(const View* v, double startedAt) {
  std::vector<std::string> out;
  if (v) for (const auto& j : v->jobs) if (j.second >= startedAt - 1000) out.push_back(j.first);
  return out;
}
std::string shownTurn(const std::string& turn, const View* v) { return turn == "idle" && v && v->asked ? std::string("waiting") : turn; }
std::string turnOf(bool running, double startedAt, double now, const View* view, bool setup, bool approval) {
  if (!running) return "off";
  if (setup) return "setup";
  if (approval) return "waiting";                            // (its session file says nothing while that prompt is up)
  // a turn this process runs (one the last process left unfinished is over: that process is gone)
  if (view && view->busy && view->turnAt >= startedAt - 1000) return view->waiting ? "waiting" : "busy";
  if (now - startedAt < UP_MS) return "starting";
  return "idle";
}

}}}  // namespace deck::core::codex
