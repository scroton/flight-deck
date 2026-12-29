// core/deck/agy.cpp — see agy.hpp. lib/agy.js and lib/agyusage.js, function for function.
#include "agy.hpp"
#include "util.hpp"
#include "../session/jsutil.hpp"
#include "../session/transcript.hpp"
#include "viewer.hpp"

#include <algorithm>
#include <stdexcept>
#include <cctype>
#include <cmath>

namespace deck { namespace core { namespace agy {

namespace js = deck::session::js;

const std::vector<std::string>& secretEnv() {
  static const std::vector<std::string> v = { "SLACK_MCP_TOKEN", "FLOOR_DB_URL", "SSOT_DB_URL", "GV_SHARED_SECRET", "PLAN_PROD_WEBAPP_TOKEN", "PLAN_PROD_WEBAPP_URL" };
  return v;
}
json defaults() {
  return { { "enabled", true }, { "label", "gm" }, { "remoteControl", false }, { "fullScreen", true }, { "cwd", "" }, { "stripEnv", secretEnv() }, { "accounts", json::array() }, { "listed", false } };
}

// UTF-16 units of a UTF-8 string (String.prototype.length)
static size_t units(const std::string& s) {
  size_t n = 0;
  for (size_t i = 0; i < s.size();) { const uint32_t cp = js::nextCodePoint(s, i); n += cp >= 0x10000 ? 2 : 1; }
  return n;
}
// s.slice(-n) in UTF-16 units
static std::string lastUnits(const std::string& s, size_t n) {
  size_t total = units(s);
  if (total <= n) return s;
  size_t i = 0;
  while (i < s.size() && total > n) { const uint32_t cp = js::nextCodePoint(s, i); total -= cp >= 0x10000 ? 2 : 1; }
  return s.substr(i);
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
  std::vector<std::string> out; std::string cur; bool inSep = false;
  for (size_t i = 0; i < s.size();) {
    size_t j = i; const uint32_t cp = js::nextCodePoint(s, j);
    const bool sep = cp == ',' || js::isSpace(cp);
    if (sep) { if (!inSep) { out.push_back(cur); cur.clear(); } inSep = true; }
    else { cur.append(s, i, j - i); inSep = false; }
    i = j;
  }
  out.push_back(cur);
  return out;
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
  return { { "enabled", a["enabled"] != json(false) }, { "label", label.empty() ? std::string("gm") : label },
    { "remoteControl", a["remoteControl"] == json(true) }, { "fullScreen", a["fullScreen"] != json(false) }, { "cwd", js::trim(js::truthy(a["cwd"]) ? js::toString(a["cwd"]) : std::string()) }, { "stripEnv", clean },
    { "accounts", accountsOf(a["accounts"]) },     // the Gemini accounts (at the end)
    { "listed", a["listed"] == json(true) } };
}

std::string startFolder(const json& s, const std::string& home, Files& files) {
  const std::string set = js::str(settingsOf(s)["cwd"]);
  if (!set.empty() && files.isDir(set)) return set;
  const std::string ws = joinPath(home, "gemini");
  return files.isDir(ws) ? ws : home;
}

std::string conversationsDir(Env& env, const std::string& home) {
  const std::string o = env.get("CLAUDE_DECK_AGY_CONVERSATIONS");
  return !o.empty() ? o : joinPath(joinPath(joinPath(home, ".gemini"), "antigravity-cli"), "conversations");
}
std::string statusDir(Env& env, const std::string& home) {
  const std::string o = env.get("CLAUDE_DECK_AGY_STATUS");
  return !o.empty() ? o : joinPath(joinPath(joinPath(home, ".gemini"), "antigravity-cli"), "deck-status");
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

static bool hexRun(const std::string& s, size_t at, size_t n) {
  if (at + n > s.size()) return false;
  for (size_t i = at; i < at + n; i++) { const char c = s[i]; if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'))) return false; }
  return true;
}
bool isConversationId(const std::string& id) {           // /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
  return id.size() == 36 && hexRun(id, 0, 8) && id[8] == '-' && hexRun(id, 9, 4) && id[13] == '-' && hexRun(id, 14, 4) && id[18] == '-' && hexRun(id, 19, 4) && id[23] == '-' && hexRun(id, 24, 12);
}
static std::string lower(std::string s) { for (char& c : s) c = (char)std::tolower((unsigned char)c); return s; }
static bool isUuidDb(const std::string& n) { return n.size() == 39 && isConversationId(n.substr(0, 36)) && lower(n.substr(36)) == ".db"; }

// ---- a Gemini tile's own model
const std::vector<Model>& models() {
  static const std::vector<Model> m = {
    { "gemini-4-neon-low", "Gemini 4 Neon (Low)" }, { "gemini-4-neon-medium", "Gemini 4 Neon (Medium)" },
    { "gemini-4-neon-high", "Gemini 4 Neon (High)" }, { "gemini-4-neon-xhigh", "Gemini 4 Neon (XHigh)" },
    { "gemini-4-carbon-low", "Gemini 4 Carbon (Low)" }, { "gemini-4-carbon-medium", "Gemini 4 Carbon (Medium)" },
    { "gemini-4-carbon-high", "Gemini 4 Carbon (High)" },
    { "gemini-4-hydrogen-low", "Gemini 4 Hydrogen (Low)" }, { "gemini-4-hydrogen-medium", "Gemini 4 Hydrogen (Medium)" },
    { "gemini-4-hydrogen-high", "Gemini 4 Hydrogen (High)" }, { "gemini-4-hydrogen-xhigh", "Gemini 4 Hydrogen (XHigh)" },
    { "gemini-pro-orchestrator-neon", "Orchestrator (Neon)" }, { "gemini-pro-orchestrator", "Orchestrator (Carbon)" },
    { "gemini-pro-orchestrator-argon", "Orchestrator (Argon)" },
    { "claude-opus-5-5-low", "Claude Opus 5.5 (Low)" }, { "claude-opus-5-5-medium", "Claude Opus 5.5 (Medium)" },
    { "claude-opus-5-5-high", "Claude Opus 5.5 (High)" },
    { "claude-sonnet-5-5-low", "Claude Sonnet 5.5 (Low)" }, { "claude-sonnet-5-5-medium", "Claude Sonnet 5.5 (Medium)" },
    { "claude-sonnet-5-5-high", "Claude Sonnet 5.5 (High)" },
  };
  return m;
}
static bool modelIdOk(const std::string& s) {                // /^[a-z0-9][a-z0-9.-]{2,63}$/
  if (s.size() < 3 || s.size() > 64) return false;
  auto an = [](char c) { return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9'); };
  if (!an(s[0])) return false;
  for (size_t i = 1; i < s.size(); i++) if (!an(s[i]) && s[i] != '.' && s[i] != '-') return false;
  return true;
}
int cleanModel(const json& v, std::string& out) {
  out.clear();
  if (v.is_null()) return 1;
  std::string s = v.is_string() ? v.get<std::string>() : js::toString(v);
  size_t a = 0, b = s.size();
  while (a < b && (s[a] == ' ' || s[a] == '\t' || s[a] == '\r' || s[a] == '\n')) a++;
  while (b > a && (s[b - 1] == ' ' || s[b - 1] == '\t' || s[b - 1] == '\r' || s[b - 1] == '\n')) b--;
  s = s.substr(a, b - a);
  for (char& c : s) if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a');
  if (s.empty()) return 0;
  for (const char* w : { "default", "account", "account-default", "none", "clear" }) if (s == w) return 1;
  if (!modelIdOk(s)) return 0;
  out = s; return 2;
}
std::string storedModel(const json& v) { std::string m; return cleanModel(v, m) == 2 ? m : std::string(); }
std::string modelName(const std::string& id) { for (const Model& m : models()) if (id == m.id) return m.name; return id; }
json planModel(const std::string& curModel, const json& change) {
  const json c = change.is_object() ? change : json::object();
  std::string model = storedModel(json(curModel));
  const std::string had = model;
  if (c.contains("effort") && !c["effort"].is_null())
    return { { "ok", false }, { "error", "a Gemini tile has no separate effort: it is part of the model's id (pick the model's Low / Medium / High row)" } };
  if (c.contains("default") && c["default"] == json(true)) model.clear();
  if (c.contains("model")) {
    std::string m; const int k = cleanModel(c["model"], m);
    if (k == 0) return { { "ok", false }, { "error", "not a model id: " + c["model"].dump() + " (one of `agy models`, or default)" } };
    model = k == 2 ? m : std::string();
  }
  return { { "ok", true }, { "model", model.empty() ? json() : json(model) }, { "effort", json() }, { "changed", model != had } };
}

Launch launch(const std::string& exe, const std::string& conversationId, const EnvList& env, const json& settings, bool isWin, const std::string& tileId,
              const std::vector<std::string>& addDirs, const std::string& model) {
  const json s = settingsOf(settings);
  Launch l; l.file = exe;
  if (isConversationId(conversationId)) { l.args.push_back("--conversation"); l.args.push_back(conversationId); }
  if (s["remoteControl"] == json(true)) l.args.push_back("--remote-control");
  // agy's full-screen rendering, for this session only (lib/agy.js FULL_SCREEN_SETTINGS): the prompt bar stays at the
  // bottom of the pane, as in a Claude pane (2026-12-08)
  if (s["fullScreen"] == json(true)) { l.args.push_back("--settings"); l.args.push_back("{\"altScreenMode\":\"always\"}"); }
  for (const std::string& d : addDirs) if (!d.empty()) { l.args.push_back("--add-dir"); l.args.push_back(d); }
  { const std::string m = storedModel(json(model)); if (!m.empty()) { l.args.push_back("--model"); l.args.push_back(m); } }
  l.env = stripEnv(env, s["stripEnv"], isWin);
  if (!tileId.empty()) {
    bool put = false;
    for (auto& kv : l.env) if (kv.first == "DECK_TILE_ID") { kv.second = tileId; put = true; }
    if (!put) l.env.emplace_back("DECK_TILE_ID", tileId);
  }
  return l;
}

RemotePlan planRemote(const std::optional<bool>& own, const json& value) {
  RemotePlan p;
  if (value.is_boolean()) p.own = value.get<bool>();
  else if (!value.is_null()) { p.error = "remote control is on, off, or as Settings (true, false or null)"; return p; }
  p.ok = true; p.changed = p.own != own;
  return p;
}
bool remoteOf(const std::optional<bool>& own, const json& settings) {
  return own ? *own : settingsOf(settings)["remoteControl"] == json(true);
}

std::string stderrTail(const std::string& text) {
  std::string s = text;
  if (s.size() > 2000) {
    s.erase(0, s.size() - 2000);
    const size_t nl = s.find('\n');
    if (nl != std::string::npos) s.erase(0, nl + 1);
  }
  std::vector<std::string> lines;
  for (size_t i = 0;;) {
    const size_t nl = s.find('\n', i);
    std::string line = s.substr(i, nl == std::string::npos ? std::string::npos : nl - i);
    if (!line.empty() && line.back() == '\r') line.pop_back();
    lines.push_back(line);
    if (nl == std::string::npos) break;
    i = nl + 1;
  }
  while (!lines.empty() && lines.back().empty()) lines.pop_back();
  std::string out;
  for (size_t i = lines.size() > 15 ? lines.size() - 15 : 0; i < lines.size(); i++) { if (!out.empty()) out += "\r\n"; out += lines[i]; }
  return out;
}
bool stderrShowsRemoteControlRefused(const std::string& text) {
  return text.find("RESOURCE_EXHAUSTED") != std::string::npos && text.find("\"code\":429") != std::string::npos;
}

FileTimes listConversations(const std::string& dir, const FileTimes& known, Files& files) {
  FileTimes out;
  if (!files.isDir(dir)) return out;
  for (const std::string& n : files.list(dir)) {
    if (!isUuidDb(n)) continue;
    auto k = known.find(n);
    if (k != known.end()) { out[n] = k->second; continue; }
    const FileStat st = files.stat(joinPath(dir, n));
    if (!st.exists) continue;
    out[n] = st.birthMs != 0 ? st.birthMs : st.mtimeMs;
  }
  return out;
}
std::set<std::string> seenNames(const FileTimes& files) { std::set<std::string> s; for (const auto& kv : files) s.insert(lower(kv.first)); return s; }

std::vector<Claim> claimConversations(const std::vector<ClaimTile>& tiles, const FileTimes& files) {
  std::set<std::string> held;
  for (const ClaimTile& t : tiles) if (isConversationId(t.conversationId)) held.insert(lower(t.conversationId));
  std::vector<const ClaimTile*> open;
  for (const ClaimTile& t : tiles) if (!isConversationId(t.conversationId) && (t.submitAt > 0 || (t.rc && t.startedAt > 0))) open.push_back(&t);
  auto anchor = [](const ClaimTile& t) { return t.rc ? t.startedAt : t.submitAt; };
  struct F { std::string id; double born; };
  std::vector<F> fresh;
  for (const auto& kv : files) { const std::string id = lower(kv.first.substr(0, kv.first.size() - 3)); if (!held.count(id)) fresh.push_back({ id, kv.second }); }
  std::stable_sort(fresh.begin(), fresh.end(), [](const F& a, const F& b) { return a.born < b.born; });
  std::vector<Claim> out;
  for (const F& f : fresh) {
    const ClaimTile* best = nullptr; double bestGap = 0;
    for (const ClaimTile* t : open) {
      if (t->hasSeen && t->seen.count(f.id + ".db")) continue;
      if (f.born < t->startedAt - CLAIM_BEFORE_MS) continue;
      const double a = anchor(*t);
      if (f.born < a - CLAIM_BEFORE_MS || f.born > a + (t->rc ? CLAIM_RC_MS : CLAIM_AFTER_MS)) continue;
      const double gap = std::fabs(f.born - a);
      if (!best || gap < bestGap) { best = t; bestGap = gap; }
    }
    if (!best) continue;
    out.push_back({ best->id, f.id });
    open.erase(std::find(open.begin(), open.end(), best));
    held.insert(f.id);
  }
  return out;
}

// ---------------------------------------------------------------- the transcript
static constexpr uint64_t TRANSCRIPT_HEAD = 64 * 1024, TRANSCRIPT_TAIL = 128 * 1024;
static constexpr size_t TITLE_MAX = 80, LAST_MAX = 4000;
std::string transcriptPath(const std::string& convDir, const std::string& id) {
  std::string p = joinPath(joinPath(dirName(convDir), "brain"), id);
  return joinPath(joinPath(joinPath(p, ".system_generated"), "logs"), "transcript.jsonl");
}
static std::string jsString(const json& v) {             // String(v || '')
  if (!js::truthy(v)) return std::string();
  if (v.is_string()) return v.get<std::string>();
  if (v.is_object()) return "[object Object]";
  return js::toString(v);
}
std::string promptText(const json& content) {
  const std::string s = jsString(content);
  static const std::string open = "<USER_REQUEST>", close = "</USER_REQUEST>";
  const size_t a = s.find(open);
  if (a != std::string::npos) {
    const size_t b = s.find(close, a + open.size());
    if (b != std::string::npos) return js::trim(s.substr(a + open.size(), b - a - open.size()));
  }
  return js::trim(s);
}
static std::string firstLine(const std::string& s, size_t max) {
  std::string line;
  size_t i = 0;
  while (i <= s.size()) {
    size_t j = s.find('\n', i); if (j == std::string::npos) j = s.size();
    std::string piece = s.substr(i, j - i);
    if (!piece.empty() && piece.back() == '\r' && j < s.size()) piece.pop_back();   // /\r?\n/
    piece = js::trim(piece);
    if (!piece.empty()) { line = piece; break; }
    i = j + 1;
  }
  return units(line) > max ? js::sliceUnits(line, max - 1) + "\xE2\x80\xA6" : line;
}
static std::vector<json> jsonLines(const std::string& text, bool dropFirst) {
  std::vector<json> out; size_t i = 0; bool first = true;
  while (i <= text.size()) {
    size_t j = text.find('\n', i); if (j == std::string::npos) j = text.size();
    const std::string l = text.substr(i, j - i);
    i = j + 1;
    if (first) { first = false; if (dropFirst) continue; }
    if (js::trim(l).empty()) continue;
    const json o = json::parse(l, nullptr, false);
    if (!o.is_discarded() && (o.is_object() || o.is_array())) out.push_back(o);
  }
  return out;
}
static constexpr uint64_t TRANSCRIPT_STEP_MAX = 8 * 1024 * 1024;
static constexpr size_t TASKS_MAX = 50;
static bool rowSpace(char c) { return c == ' ' || c == '\t' || c == '\r' || c == '\n'; }
static double rowAt(const json& r) {
  const json& c = js::get(r, "created_at");
  if (!c.is_string()) return 0;
  const double t = js::dateParse(c.get<std::string>());
  return std::isfinite(t) ? t : 0;
}
// TASK_RUN_RE: /background task with task id:[ \t\r\n]*([^ \t\r\n]+)/
static bool taskRun(const std::string& c, std::string& id) {
  static const std::string k = "background task with task id:";
  for (size_t a = c.find(k); a != std::string::npos; a = c.find(k, a + 1)) {
    size_t i = a + k.size(); while (i < c.size() && rowSpace(c[i])) i++;
    size_t j = i; while (j < c.size() && !rowSpace(c[j])) j++;
    if (j > i) { id = c.substr(i, j - i); return true; }
  }
  return false;
}
// TASK_END_RE: /Task id "([^"\r\n]+)" (?:finished|failed|completed|cancelled|canceled|stopped|exited|killed|terminated|timed out|was )/g
static std::vector<std::string> tasksEnded(const std::string& c) {
  static const std::string k = "Task id \"";
  std::vector<std::string> out;
  for (size_t a = c.find(k); a != std::string::npos; a = c.find(k, a + 1)) {
    const size_t i = a + k.size();
    size_t j = i; while (j < c.size() && c[j] != '"' && c[j] != '\r' && c[j] != '\n') j++;
    if (j == i || j >= c.size() || c[j] != '"' || j + 1 >= c.size() || c[j + 1] != ' ') continue;
    for (const char* w : { "finished", "failed", "completed", "cancelled", "canceled", "stopped", "exited", "killed", "terminated", "timed out", "was " })
      if (c.compare(j + 2, std::char_traits<char>::length(w), w) == 0) { out.push_back(c.substr(i, j - i)); break; }
  }
  return out;
}
// TASK_TIMER_RE + timerMs: /Task Description:[ \t]*Timer:[ \t]*((?:\d+[ \t]*[dhms][ \t]*)+)/ -> the length in ms, 0 = no timer
static double timerLength(const std::string& c) {
  static const std::string k = "Task Description:";
  const auto blank = [](char ch) { return ch == ' ' || ch == '\t'; };
  for (size_t a = c.find(k); a != std::string::npos; a = c.find(k, a + 1)) {
    size_t i = a + k.size(); while (i < c.size() && blank(c[i])) i++;
    if (c.compare(i, 6, "Timer:") != 0) continue;
    i += 6; while (i < c.size() && blank(c[i])) i++;
    double ms = 0; bool any = false;
    for (;;) {
      size_t j = i; double n = 0; while (j < c.size() && c[j] >= '0' && c[j] <= '9') { n = n * 10 + (c[j] - '0'); j++; }
      if (j == i) break;
      size_t u = j; while (u < c.size() && blank(c[u])) u++;
      if (u >= c.size()) break;
      const char unit = c[u];
      if (unit != 'd' && unit != 'h' && unit != 'm' && unit != 's') break;
      ms += n * (unit == 'd' ? 86400000.0 : unit == 'h' ? 3600000.0 : unit == 'm' ? 60000.0 : 1000.0); any = true;
      i = u + 1; while (i < c.size() && blank(c[i])) i++;
    }
    if (any) return ms;
  }
  return 0;
}
// TASK_SENDER_RE: /sender=([^ \t\r\n]+)/g
static std::vector<std::string> senders(const std::string& c) {
  static const std::string k = "sender=";
  std::vector<std::string> out;
  for (size_t a = c.find(k); a != std::string::npos; a = c.find(k, a + k.size())) {
    const size_t i = a + k.size(); size_t j = i; while (j < c.size() && !rowSpace(c[j])) j++;
    if (j > i) out.push_back(c.substr(i, j - i));
  }
  return out;
}
std::string titlePath(const std::string& convDir, const std::string& id) {
  return joinPath(joinPath(joinPath(joinPath(dirName(convDir), "brain"), id), "scratch"), "tile-title.txt");
}
// a line break ends the line; every other control character is a space (a title is one line of plain text)
static std::string titleLine(const std::string& text) {
  std::string clean; clean.reserve(text.size());
  for (size_t i = 0; i < text.size(); i++) {
    const unsigned char c = (unsigned char)text[i];
    if (c == '\r' && i + 1 < text.size() && text[i + 1] == '\n') continue;
    clean += (c == '\n') ? '\n' : (c < 0x20 || c == 0x7f) ? ' ' : (char)c;
  }
  return firstLine(clean, TITLE_MAX);
}
OwnTitle ownTitle(const std::string& file, const OwnTitle* prev, Files& files) {
  static constexpr uint64_t OWN_TITLE_BYTES = 512;
  const FileStat st = files.stat(file);
  if (!st.exists || st.isDir) return OwnTitle();
  if (prev && prev->mtimeMs == st.mtimeMs && prev->size == (double)st.size) return *prev;
  std::string raw;
  if (st.size > 0 && !files.readRange(file, 0, std::min<uint64_t>(OWN_TITLE_BYTES, st.size), raw)) return prev ? *prev : OwnTitle();
  std::string text = viewerUtf8(raw);                     // buf.toString('utf8'): a character cut at the 512th byte is one U+FFFD
  if (text.compare(0, 3, "\xEF\xBB\xBF") == 0) text.erase(0, 3);
  OwnTitle o; o.mtimeMs = st.mtimeMs; o.size = (double)st.size; o.title = titleLine(text);
  return o;
}
std::string renamePath(const std::string& convDir, const std::string& id) {
  return joinPath(joinPath(dirName(convDir), "annotations"), id + ".pbtxt");
}
namespace {
// one code point as UTF-8 (for the u and U escapes); a number that is no code point is U+FFFD
void pbUtf8(std::string& out, unsigned long cp) {
  if (cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) cp = 0xFFFD;
  if (cp < 0x80) out += (char)cp;
  else if (cp < 0x800) { out += (char)(0xC0 | (cp >> 6)); out += (char)(0x80 | (cp & 0x3F)); }
  else if (cp < 0x10000) { out += (char)(0xE0 | (cp >> 12)); out += (char)(0x80 | ((cp >> 6) & 0x3F)); out += (char)(0x80 | (cp & 0x3F)); }
  else { out += (char)(0xF0 | (cp >> 18)); out += (char)(0x80 | ((cp >> 12) & 0x3F)); out += (char)(0x80 | ((cp >> 6) & 0x3F)); out += (char)(0x80 | (cp & 0x3F)); }
}
int pbHex(char c) { return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1; }
// a quoted string of a protobuf text file, from its opening quote at s[i]: its bytes into `out`, i past the closing
// quote. false = the text ends inside it. After a backslash: n, r, t and the like; one to three octal digits (a
// byte); x and one or two hex digits (a byte); u and 4, or U and 8, hex digits (a code point); any other
// character is itself
bool pbString(const std::string& s, size_t& i, std::string& out) {
  const char q = s[i++];
  while (i < s.size()) {
    const char c = s[i++];
    if (c == q) return true;
    if (c != '\\') { out += c; continue; }
    if (i >= s.size()) return false;
    const char e = s[i++];
    if (e >= '0' && e <= '7') {
      unsigned v = (unsigned)(e - '0');
      for (int k = 0; k < 2 && i < s.size() && s[i] >= '0' && s[i] <= '7'; k++) v = v * 8 + (unsigned)(s[i++] - '0');
      out += (char)(v & 0xFF);
    } else if (e == 'x' || e == 'X') {
      unsigned v = 0; int k = 0;
      for (; k < 2 && i < s.size() && pbHex(s[i]) >= 0; k++) v = v * 16 + (unsigned)pbHex(s[i++]);
      if (k) out += (char)v; else out += e;
    } else if (e == 'u' || e == 'U') {
      const int want = e == 'u' ? 4 : 8;
      unsigned long v = 0; int k = 0;
      for (; k < want && i + (size_t)k < s.size() && pbHex(s[i + (size_t)k]) >= 0; k++) v = v * 16 + (unsigned long)pbHex(s[i + (size_t)k]);
      if (k == want) { i += (size_t)want; pbUtf8(out, v); } else out += e;
    } else {
      out += e == 'n' ? '\n' : e == 'r' ? '\r' : e == 't' ? '\t' : e == 'a' || e == 'b' || e == 'f' || e == 'v' ? ' ' : e;
    }
  }
  return false;
}
// the first `title` field at the top level of a protobuf text file (not one inside a { } group, nor the word inside
// another field's string). 1 = found (`out` holds it; strings side by side are one string), 0 = the file has none,
// -1 = the text ends inside a string, so it cannot be told yet
int pbTitle(const std::string& s, std::string& out) {
  int depth = 0;
  size_t i = 0;
  const auto blank = [&] { while (i < s.size() && (s[i] == ' ' || s[i] == '\t' || s[i] == '\r' || s[i] == '\n')) i++; };
  while (i < s.size()) {
    const char c = s[i];
    if (c == '#') { while (i < s.size() && s[i] != '\n') i++; continue; }
    if (c == '{' || c == '<') { depth++; i++; continue; }
    if (c == '}' || c == '>') { if (depth > 0) depth--; i++; continue; }
    if (c == '"' || c == '\'') { std::string skip; if (!pbString(s, i, skip)) return -1; continue; }
    const bool word = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
    if (!word) { i++; continue; }
    const size_t a = i;
    while (i < s.size() && ((s[i] >= 'a' && s[i] <= 'z') || (s[i] >= 'A' && s[i] <= 'Z') || (s[i] >= '0' && s[i] <= '9') || s[i] == '_')) i++;
    if (depth != 0 || s.compare(a, i - a, "title") != 0) continue;
    blank();
    if (i >= s.size() || s[i] != ':') continue;
    i++; blank();
    if (i >= s.size()) return -1;                           // `title:` and the text ends: agy is writing it
    if (s[i] != '"' && s[i] != '\'') continue;              // a `title` that is no string is not this field
    out.clear();
    while (i < s.size() && (s[i] == '"' || s[i] == '\'')) { if (!pbString(s, i, out)) return -1; blank(); }
    return 1;
  }
  return 0;
}
}  // namespace
OwnTitle renamedTitle(const std::string& file, const OwnTitle* prev, Files& files) {
  static constexpr uint64_t RENAMED_BYTES = 2048;
  const FileStat st = files.stat(file);
  if (!st.exists || st.isDir) return OwnTitle();
  if (prev && prev->mtimeMs == st.mtimeMs && prev->size == (double)st.size) return *prev;
  std::string raw, title;
  if (st.size == 0 || !files.readRange(file, 0, std::min<uint64_t>(RENAMED_BYTES, st.size), raw)) return prev ? *prev : OwnTitle();
  const int found = pbTitle(raw, title);
  if (found < 0) return prev ? *prev : OwnTitle();          // half written (or longer than what is read): the next tick
  OwnTitle o; o.mtimeMs = st.mtimeMs; o.size = (double)st.size;
  if (found > 0) o.title = titleLine(viewerUtf8(title));
  return o;
}
std::string historyPath(const std::string& convDir) { return joinPath(dirName(convDir), "history.jsonl"); }
RenameBy renameBy(const std::string& file, const std::string& conv, const std::string& title, const RenameBy* prev, Files& files) {
  static constexpr uint64_t HISTORY_MAX = 8u * 1024 * 1024;
  RenameBy o; o.title = title;
  if (title.empty() || conv.empty()) return o;
  const bool same = prev && prev->title == title;
  if (same && prev->person) return *prev;                  // (a name once known as the person's stays so while it is the name)
  const FileStat st = files.stat(file);
  if (!st.exists || st.isDir) return o;
  if (same && prev->size == (double)st.size) return *prev;
  uint64_t from = same && prev->size >= 0 && (double)st.size > prev->size ? (uint64_t)prev->size : 0;
  if (st.size - from > HISTORY_MAX) from = st.size - HISTORY_MAX;
  std::string raw;
  if (st.size > from && !files.readRange(file, from, st.size - from, raw)) return same ? *prev : o;   // not readable now: the next tick
  o.size = (double)st.size;
  bool seen = false, last = false;
  size_t i = 0;
  while (i < raw.size()) {
    size_t j = raw.find('\n', i);
    const bool whole = j != std::string::npos;
    if (!whole) j = raw.size();
    const std::string l = raw.substr(i, j - i);
    const size_t lineAt = i;
    i = j + 1;
    if (l.find("/rename") == std::string::npos || l.find(conv) == std::string::npos) continue;
    const json r = json::parse(l, nullptr, false);
    if (r.is_discarded() || !r.is_object()) { if (!whole) o.size = (double)(from + lineAt); continue; }   // (half written: from here next time)
    if (js::str(js::get(r, "conversationId")) != conv) continue;
    const std::string d = js::str(js::get(r, "display"));
    if (d.compare(0, 7, "/rename") != 0 || d.size() < 9 || (d[7] != ' ' && d[7] != '\t')) continue;
    const std::string name = titleLine(js::trim(d.substr(8)));
    if (name.empty()) continue;
    seen = true; last = name == title;
  }
  if (seen) o.person = last;
  return o;
}
View transcriptView(const std::string& file, const View* prev, Files& files) {
  const FileStat st = files.stat(file);
  if (!st.exists || st.isDir) return prev ? *prev : View();
  if (prev && prev->size == (double)st.size) return *prev;
  const bool grew = prev && prev->size >= 0 && (double)st.size > prev->size;   // else a first read, or a file written anew
  std::string title = prev ? prev->title : std::string(), lastText = prev ? prev->lastText : std::string();
  double textAt = prev ? prev->textAt : 0;
  std::string last = grew ? prev->last : std::string(); double lastAt = grew ? prev->lastAt : 0;
  bool hasPrompt = grew && prev->hasPrompt; std::string pKind = grew ? prev->promptKind : std::string(); double pAt = grew ? prev->promptAt : 0;
  std::vector<Task> tasks; if (grew) tasks = prev->tasks;
  double compactedAt = grew ? prev->compactedAt : 0; bool checkpoint = grew && prev->checkpoint;
  if (title.empty()) {
    std::string head;
    if (!files.readRange(file, 0, std::min<uint64_t>(TRANSCRIPT_HEAD, st.size), head)) return prev ? *prev : View();
    for (const json& r : jsonLines(head, false)) if (js::get(r, "type") == "USER_INPUT") { title = firstLine(promptText(js::get(r, "content")), TITLE_MAX); break; }
  }
  uint64_t start = st.size > TRANSCRIPT_TAIL ? st.size - TRANSCRIPT_TAIL : 0;
  if (grew && prev->size < (double)start) {
    const uint64_t was = (uint64_t)prev->size;
    if (st.size - was > TRANSCRIPT_STEP_MAX) tasks.clear();   // too much to read: what was open is not known any more
    else start = was > 4096 ? was - 4096 : 0;
  }
  std::string tailText;
  if (!files.readRange(file, start, st.size - start, tailText)) return prev ? *prev : View();
  const std::vector<json> tail = jsonLines(tailText, start > 0);
  for (const json& r : tail) {
    const double at = rowAt(r);
    const json& cj = js::get(r, "content");
    const std::string c = cj.is_string() ? cj.get<std::string>() : std::string();
    const json& type = js::get(r, "type");
    if (type == "CHECKPOINT") checkpoint = true;                                   // agy's answer to /compact; the MODEL goes on after it
    else if (js::get(r, "source") == "MODEL" && checkpoint) { checkpoint = false; if (at > compactedAt) compactedAt = at; }
    if (type == "USER_INPUT") { hasPrompt = true; pKind = session::promptKind(promptText(cj)); pAt = at; last = "user"; lastAt = at; }
    else if (js::get(r, "source") == "MODEL" && type == "PLANNER_RESPONSE") {
      const json& tc = js::get(r, "tool_calls");
      last = tc.is_array() && !tc.empty() ? "work" : "answer"; lastAt = at;
    } else if (type == "GENERIC") {
      last = "work"; lastAt = at;
      std::string id;
      if (js::get(r, "status") == "RUNNING" && taskRun(c, id)) {
        const double len = timerLength(c), due = len > 0 && at > 0 ? at + len : 0;
        bool known = false; for (Task& t : tasks) if (t.id == id) { t.at = at; t.due = due; known = true; }
        if (!known) tasks.push_back({ id, at, due });
      }
    } else if (type == "SYSTEM_MESSAGE") {
      last = "work"; lastAt = at;
      if (c.find("background tasks have been stopped") != std::string::npos) tasks.clear();
      for (const std::string& id : tasksEnded(c)) tasks.erase(std::remove_if(tasks.begin(), tasks.end(), [&](const Task& t) { return t.id == id; }), tasks.end());
      for (const std::string& id : senders(c)) tasks.erase(std::remove_if(tasks.begin(), tasks.end(), [&](const Task& t) { return t.due > 0 && t.id == id; }), tasks.end());   // a timer fired
    }
  }
  for (size_t k = tail.size(); k-- > 0;) {
    const json& r = tail[k];
    const json& c = js::get(r, "content");
    if (js::get(r, "source") == "MODEL" && js::get(r, "type") == "PLANNER_RESPONSE" && c.is_string() && !js::trim(c.get<std::string>()).empty()) {
      lastText = js::sliceUnits(js::trim(c.get<std::string>()), LAST_MAX); textAt = rowAt(r); break;
    }
  }
  if (tasks.size() > TASKS_MAX) tasks.erase(tasks.begin(), tasks.end() - TASKS_MAX);
  View v; v.size = (double)st.size; v.title = title; v.lastText = lastText; v.textAt = textAt; v.last = last; v.lastAt = lastAt;
  v.hasPrompt = hasPrompt; v.promptKind = pKind; v.promptAt = pAt; v.tasks = tasks; v.compactedAt = compactedAt; v.checkpoint = checkpoint;
  return v;
}
std::string taskName(const std::string& id) {
  const size_t s = id.rfind('/');
  std::string n = s == std::string::npos ? id : id.substr(s + 1);
  if (n.compare(0, 5, "task-") == 0) n = n.substr(5);
  return n;
}
Quiet quiet(const std::string& turn, const View* view, double startedAt, double now, bool screenBusy) {
  const double since = startedAt - 1000;
  Quiet q; q.status = turn;
  if (view) for (const Task& t : view->tasks) if (t.at >= since && !(t.due > 0 && now > t.due)) q.tasks.push_back(taskName(t.id));
  if (turn == "nostatus") {
    const bool mid = view && (view->last == "work" || view->last == "user") && view->lastAt >= since && now - view->lastAt < 120000;
    q.status = screenBusy || mid ? "busy" : "idle";
  }
  return q;
}
bool busyVisible(const std::string& recent) {
  const std::string t = plainText(lastUnits(recent, 65536));
  const size_t b = t.rfind("esc to cancel"), p = t.rfind("? for shortcuts");
  return b != std::string::npos && (p == std::string::npos || b > p);
}

// ---------------------------------------------------------------- agy's statusLine bridge
std::string statusFileFor(const std::string& dir, const std::string& tileId, const std::string& conversationId) {
  return joinPath(dir, isConversationId(conversationId) ? conversationId + ".json" : "tile-" + tileId + ".json");
}
static std::optional<double> numIn(const json& v, double lo, double hi) {
  if (!v.is_number()) return std::nullopt;
  const double d = v.get<double>();
  if (!std::isfinite(d)) return std::nullopt;
  return std::max(lo, std::min(hi, d));
}
static std::optional<std::string> strCut(const json& v, size_t n) { if (!v.is_string()) return std::nullopt; return js::sliceUnits(v.get<std::string>(), n); }
Status statusOf(const json& o) {
  Status s;
  const json& tile = js::get(o, "tile"); if (tile.is_string()) s.tile = tile.get<std::string>();
  const json& cid = js::get(o, "conversationId"); if (cid.is_string() && isConversationId(cid.get<std::string>())) s.conversationId = cid.get<std::string>();
  const json& st = js::get(o, "state");
  if (st == "busy" || st == "idle" || st == "starting" || st == "waiting") s.state = st.get<std::string>();
  s.agentState = strCut(js::get(o, "agentState"), 20);
  s.model = strCut(js::get(o, "model"), 60);
  const json& ef = js::get(o, "effort");
  if (ef.is_string()) {
    const std::string e = ef.get<std::string>();
    bool ok = !e.empty() && e.size() <= 10; for (char c : e) if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'))) ok = false;
    if (ok) s.effort = lower(e);
  }
  s.contextPct = numIn(js::get(o, "contextPct"), 0, 100);
  s.contextTokens = numIn(js::get(o, "contextTokens"), 0, 1e9);
  const json& q = js::get(o, "quota"); if (q.is_object() || q.is_array()) s.quota = q;
  const json& at = js::get(o, "at");
  const std::optional<double> a = at.is_string() ? numIn(json(js::dateParse(at.get<std::string>())), 0, 8.64e15) : numIn(at, 0, 8.64e15);
  s.at = a && *a != 0 ? *a : 0;
  return s;
}
std::optional<Status> readStatus(const std::string& file, const std::optional<Status>& prev, Files& files) {
  const std::optional<Status> keep = prev && prev->file == file ? prev : std::nullopt;
  const FileStat st = files.stat(file);
  if (!st.exists) return std::nullopt;
  if (keep && keep->mtimeMs == st.mtimeMs) return keep;
  std::string text;
  if (!files.read(file, text)) return keep;
  const json o = json::parse(text, nullptr, false);
  if (o.is_discarded() || !o.is_object() || !(js::get(o, "v").is_number() && js::get(o, "v").get<double>() == 1)) return keep;
  Status s = statusOf(o); s.file = file; s.mtimeMs = st.mtimeMs;
  return s;
}
json statusUsage(const Status* s) {
  if (!s || s->quota.is_null()) return json();
  auto b = [s](const json& q) -> json {
    const json& r = js::get(q, "remaining");
    if (!q.is_object() || !r.is_number()) return json();
    const std::optional<double> secs = numIn(js::get(q, "resetInSec"), 0, 1e9);
    const double used = std::max(0.0, std::min(100.0, js::round((1 - r.get<double>()) * 1000) / 10));
    return { { "used", used }, { "resetsAt", secs && s->at != 0 ? json(isoTime(s->at + *secs * 1000)) : json() } };
  };
  const json session = b(js::get(s->quota, "gemini-5h")), week = b(js::get(s->quota, "gemini-weekly"));
  if (session.is_null() && week.is_null()) return json();
  const json at = s->at == std::floor(s->at) && std::fabs(s->at) < 9e15 ? json((int64_t)s->at) : json(s->at);   // a JS number: integers print as integers
  return { { "session", session }, { "week", week }, { "group", "Gemini Models" }, { "at", at } };
}
static bool statusJsonName(const std::string& n) {          // /^[0-9a-f-]{36}\.json$/i
  if (n.size() != 41 || lower(n.substr(36)) != ".json") return false;
  for (size_t i = 0; i < 36; i++) { const char c = n[i]; if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F') || c == '-')) return false; }
  return true;
}
std::vector<Claim> claimByStatus(const std::string& dir, const std::vector<ClaimTile>& tiles, Files& files) {
  std::vector<const ClaimTile*> want;
  for (const ClaimTile& t : tiles) if (t.conversationId.empty()) want.push_back(&t);
  if (want.empty()) return {};
  double since = 0; bool firstT = true;
  for (const ClaimTile* t : want) { if (firstT || t->startedAt < since) since = t->startedAt; firstT = false; }
  since -= CLAIM_BEFORE_MS;
  std::set<std::string> held;
  for (const ClaimTile& t : tiles) if (!t.conversationId.empty()) held.insert(t.conversationId);
  std::vector<Claim> out;
  if (!files.isDir(dir)) return out;
  for (const std::string& n : files.list(dir)) {
    if (!statusJsonName(n)) continue;
    const std::string f = joinPath(dir, n);
    const FileStat st = files.stat(f);
    if (!st.exists || st.mtimeMs < since) continue;
    std::string text; if (!files.read(f, text)) continue;
    const json o = json::parse(text, nullptr, false);
    if (o.is_discarded() || o.is_null()) continue;
    const Status s = statusOf(o);
    if (!s.conversationId || held.count(*s.conversationId)) continue;
    const ClaimTile* t = nullptr;
    for (const ClaimTile* x : want) {
      if (x->id != s.tile) continue;
      bool taken = false; for (const Claim& c : out) if (c.id == x->id) taken = true;
      if (!taken) { t = x; break; }
    }
    if (t && s.at >= t->startedAt - CLAIM_BEFORE_MS) { out.push_back({ t->id, *s.conversationId }); held.insert(*s.conversationId); }
  }
  return out;
}

// ---------------------------------------------------------------- agy's permission prompt, read off the tile's output
std::string plainText(const std::string& in) {
  // 1. CSI: /\x1b\[[0-9;?<=>]*[ -\/]*[@-~]/g -> ' '
  std::string a; a.reserve(in.size());
  for (size_t i = 0; i < in.size();) {
    if (in[i] == '\x1b' && i + 1 < in.size() && in[i + 1] == '[') {
      size_t j = i + 2;
      while (j < in.size() && ((in[j] >= '0' && in[j] <= '9') || in[j] == ';' || in[j] == '?' || in[j] == '<' || in[j] == '=' || in[j] == '>')) j++;
      while (j < in.size() && in[j] >= ' ' && in[j] <= '/') j++;
      if (j < in.size() && in[j] >= '@' && in[j] <= '~') { a += ' '; i = j + 1; continue; }
    }
    a += in[i++];
  }
  // 2. OSC: /\x1b\][^\x07\x1b]*(\x07|\x1b\\)/g -> ''
  std::string b; b.reserve(a.size());
  for (size_t i = 0; i < a.size();) {
    if (a[i] == '\x1b' && i + 1 < a.size() && a[i + 1] == ']') {
      size_t j = i + 2;
      while (j < a.size() && a[j] != '\x07' && a[j] != '\x1b') j++;
      if (j < a.size() && a[j] == '\x07') { i = j + 1; continue; }
      if (j + 1 < a.size() && a[j] == '\x1b' && a[j + 1] == '\\') { i = j + 2; continue; }
    }
    b += a[i++];
  }
  // 3. /\x1b[()][0-9A-Za-z]/g -> ''
  std::string c; c.reserve(b.size());
  for (size_t i = 0; i < b.size();) {
    if (b[i] == '\x1b' && i + 2 < b.size() + 0 && (b[i + 1] == '(' || b[i + 1] == ')')) {
      const char x = b[i + 2];
      if ((x >= '0' && x <= '9') || (x >= 'A' && x <= 'Z') || (x >= 'a' && x <= 'z')) { i += 3; continue; }
    }
    c += b[i++];
  }
  // 4. /[ \t]+/g -> ' '
  std::string d; d.reserve(c.size()); bool sp = false;
  for (char ch : c) { if (ch == ' ' || ch == '\t') { if (!sp) d += ' '; sp = true; } else { d += ch; sp = false; } }
  return d;
}
Watch watchPermission(const std::string& tail, const std::string& chunk) {
  const std::string t = lastUnits(tail + plainText(chunk), 400);
  // PERMISSION_RE: every permission question of agy 1.5.23 (lib/agy.js)
  for (const char* q : { "Requesting permission for", "Requesting permission to", "Run this command?", "Allow creation of this file?", "Allow access to this file?",
         "Allow access to this URL?", "Allow calling this tool?", "Allow sandbox bypass for command execution?", "Allow administrator elevation?", "Allow remote debugging?",
         "Accept this file edit?" })
    if (t.find(q) != std::string::npos) return { true, std::string() };
  return { false, t };
}
bool promptVisible(const std::string& recentIn) {
  const std::string recent = recentIn.size() > 262144 * 3 ? recentIn.substr(recentIn.size() - 262144 * 3) : recentIn;
  std::string s;                                      // a CSI sequence -> "\n"; OSC ... BEL dropped
  for (size_t i = 0; i < recent.size();) {
    if (recent[i] == '\x1b' && i + 1 < recent.size() && recent[i + 1] == '[') {
      size_t j = i + 2;
      while (j < recent.size() && ((recent[j] >= '0' && recent[j] <= '9') || recent[j] == ';' || recent[j] == '?' || recent[j] == '<' || recent[j] == '=' || recent[j] == '>')) j++;
      if (j < recent.size() && ((recent[j] >= 'A' && recent[j] <= 'Z') || (recent[j] >= 'a' && recent[j] <= 'z'))) { s += '\n'; i = j + 1; continue; }
    } else if (recent[i] == '\x1b' && i + 1 < recent.size() && recent[i + 1] == ']') {
      const size_t j = recent.find('\x07', i + 2);
      if (j != std::string::npos) { i = j + 1; continue; }
    }
    s += recent[i++];
  }
  if (s.find("? for shortcuts") != std::string::npos) return true;
  auto markerAt = [&](size_t i) {                     // [ \t]*>(?:[ \t\u00a0]|\r?\n|$)
    while (i < s.size() && (s[i] == ' ' || s[i] == '\t')) i++;
    if (i >= s.size() || s[i] != '>') return false;
    i++;
    if (i >= s.size()) return true;
    if (s[i] == ' ' || s[i] == '\t' || s[i] == '\n' || s.compare(i, 2, "\xC2\xA0") == 0) return true;
    return s[i] == '\r' && i + 1 < s.size() && s[i + 1] == '\n';
  };
  if (markerAt(0)) return true;
  for (size_t i = 0; i < s.size(); i++) {
    if (s[i] == '\n') { if (markerAt(i + 1)) return true; }
    else if (s.compare(i, 3, "\xE2\x94\x80") == 0) { if (markerAt(i + 3)) return true; }
  }
  return false;
}
std::string turnOf(bool running, bool waiting, const Status* live) {
  if (!running) return "off";
  if (waiting) return "waiting";
  if (!live) return "nostatus";
  const std::string st = live->state ? *live->state : std::string();
  return st == "idle" ? "idle" : st == "busy" ? "busy" : "starting";
}

// ---------------------------------------------------------------- `agy usage --json` (lib/agyusage.js)
static json bucketView(const json& b) {
  if (!b.is_object() || !js::get(b, "remaining_fraction").is_number()) return json();
  const json& rt = js::get(b, "reset_time");
  const double t = js::dateParse(js::truthy(rt) ? js::toString(rt) : std::string());
  const double used = std::max(0.0, std::min(100.0, js::round((1 - js::get(b, "remaining_fraction").get<double>()) * 1000) / 10));
  return { { "used", used }, { "resetsAt", t > 86400000 ? json(isoTime(t)) : json() } };
}
json parseUsage(const std::string& text) {
  const json j = json::parse(js::trim(text), nullptr, false);
  if (j.is_discarded()) return json();
  const json& groups = js::get(js::get(js::get(j, "command"), "data"), "groups");
  if (!groups.is_array() || groups.empty()) return json();
  json all = json::array();
  for (const json& g : groups) {
    const json& bsv = js::get(g, "buckets");
    json session, week;
    bool hs = false, hw = false;
    if (bsv.is_array()) for (const json& b : bsv) {
      if (!js::truthy(b)) continue;
      if (!hs && js::get(b, "window") == "5h") { session = bucketView(b); hs = true; }
      if (!hw && js::get(b, "window") == "weekly") { week = bucketView(b); hw = true; }
    }
    all.push_back({ { "name", jsString(js::get(g, "name")) }, { "session", session }, { "week", week } });
  }
  const json* main = &all[0];
  for (const json& g : all) { if (lower(js::str(g["name"])).find("gemini") != std::string::npos) { main = &g; break; } }
  if ((*main)["session"].is_null() && (*main)["week"].is_null()) return json();
  return { { "session", (*main)["session"] }, { "week", (*main)["week"] }, { "group", (*main)["name"] }, { "groups", all } };
}

// ---------------------------------------------------------------- Gemini accounts (lib/agy.js "Gemini accounts")
static bool accountIdOk(const std::string& id) {          // /^[a-z0-9][a-z0-9-]{0,23}$/
  if (id.empty() || id.size() > 24) return false;
  for (size_t i = 0; i < id.size(); i++) { const char c = id[i]; const bool an = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9'); if (!an && !(i > 0 && c == '-')) return false; }
  return true;
}
json accountsOf(const json& list) {
  json out = json::array();
  std::set<std::string> seen, where;
  if (!list.is_array()) return out;
  for (const json& a : list) {
    if (!a.is_object()) continue;
    const std::string id = lower(js::trim(js::truthy(js::get(a, "id")) ? js::toString(js::get(a, "id")) : std::string()));
    if (!accountIdOk(id) || seen.count(id)) continue;
    const std::string home = js::trim(js::truthy(js::get(a, "home")) ? js::toString(js::get(a, "home")) : std::string());
    const std::string exe = js::trim(js::truthy(js::get(a, "exe")) ? js::toString(js::get(a, "exe")) : std::string());
    const std::string at = lower(exe + "\n" + home);
    if (where.count(at)) continue;                       // the same install twice: one row
    seen.insert(id); where.insert(at);
    std::string label = js::sliceUnits(js::trim(js::truthy(js::get(a, "label")) ? js::toString(js::get(a, "label")) : std::string()), 8);
    if (label.empty()) label = id.substr(0, 8);
    out.push_back({ { "id", id }, { "label", label }, { "exe", exe }, { "home", home } });
  }
  return out;
}
// String(s || '').toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 24).replace(/-+$/, '')
std::string idFrom(const std::string& label) {
  std::string out; bool dash = false;
  for (unsigned char c : lower(label)) {
    if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) { if (dash && !out.empty()) out += '-'; dash = false; out += (char)c; }
    else dash = true;
  }
  if (out.size() > 24) out.resize(24);
  while (!out.empty() && out.back() == '-') out.pop_back();
  return out;
}
static bool isStandard(const json& a) { return js::str(js::get(a, "exe")).empty() && js::str(js::get(a, "home")).empty(); }
json standardOf(const json& settings) {
  const json st = settingsOf(settings);
  for (const json& a : st["accounts"]) if (isStandard(a)) return a;
  return json();
}
json accountOf(const json& settings, const std::string& id) {
  const json st = settingsOf(settings);
  if (!id.empty()) for (const json& a : st["accounts"]) if (a["id"] == id) return a;
  return json();
}
json onlyAccount(const json& settings) {
  const json st = settingsOf(settings);
  return st["accounts"].size() == 1 ? st["accounts"][0] : json();
}
json accountsView(const json& settings) {
  const json st = settingsOf(settings);
  json out = json::array();
  for (const json& a : st["accounts"]) out.push_back({ { "id", a["id"] }, { "label", a["label"] } });
  return out;
}
json listAll(const json& settings) {
  json st = settingsOf(settings);
  if (st["listed"] == json(true)) return { { "agy", st }, { "added", nullptr } };
  json added;
  bool has = false; for (const json& a : st["accounts"]) if (isStandard(a)) has = true;
  if (!has) {
    std::string base = idFrom(js::str(st["label"])); if (base.empty()) base = "gm";
    std::string id = base;
    auto taken = [&](const std::string& x) { for (const json& a : st["accounts"]) if (a["id"] == x) return true; return false; };
    for (int n = 2; taken(id); n++) id = base.substr(0, 21) + "-" + std::to_string(n);
    added = { { "id", id }, { "label", st["label"] }, { "exe", "" }, { "home", "" } };
    json list = json::array({ added });
    for (const json& a : st["accounts"]) list.push_back(a);
    st["accounts"] = list;
  }
  st["listed"] = true;
  return { { "agy", st }, { "added", added } };
}
json mergeSaved(const json& cur, const json& inc) {
  const json was = settingsOf(cur);
  json a = was;
  if (inc.is_object()) for (auto it = inc.begin(); it != inc.end(); ++it) a[it.key()] = it.value();
  if (!a["accounts"].is_array()) a["accounts"] = was["accounts"];   // (a list that is not one changes nothing)
  if (inc.is_object() && js::get(inc, "listed") != json(true)) {
    const json& lj = js::get(inc, "label");
    const std::string lab = lj.is_string() ? js::sliceUnits(js::trim(lj.get<std::string>()), 8) : std::string();
    auto named = [&](const json& r) { json k = r; if (isStandard(r) && !lab.empty()) k["label"] = lab; return k; };
    json list = json::array();
    if (js::get(inc, "accounts").is_array()) {
      for (const json& r : was["accounts"]) if (isStandard(r)) list.push_back(named(r));
      for (const json& r : accountsOf(inc["accounts"])) if (!isStandard(r)) list.push_back(r);
    } else for (const json& r : was["accounts"]) list.push_back(named(r));
    a["accounts"] = list; a["listed"] = was["listed"];
  }
  return settingsOf(a);
}
Dirs accountDirs(const json& acct, Env& env, const std::string& home) {
  const std::string h = acct.is_object() ? js::str(js::get(acct, "home")) : std::string();
  if (!h.empty()) { const std::string base = joinPath(joinPath(h, ".gemini"), "antigravity-cli"); return { joinPath(base, "conversations"), joinPath(base, "deck-status") }; }
  return { conversationsDir(env, home), statusDir(env, home) };
}
EnvList accountEnv(const EnvList& env, const json& acct, bool isWin) {
  const std::string h = acct.is_object() ? js::str(js::get(acct, "home")) : std::string();
  if (h.empty()) return env;
  EnvList out;
  if (!isWin) {   // HOME keeps its place (JS: an assignment to a key already there does not move it)
    bool had = false;
    for (const auto& kv : env) { if (kv.first == "HOME") { out.push_back({ kv.first, h }); had = true; } else out.push_back(kv); }
    if (!had) out.push_back({ "HOME", h });
    return out;
  }
  for (const auto& kv : env) {
    std::string k = kv.first; for (char& c : k) c = (char)std::toupper((unsigned char)c);
    if (k == "USERPROFILE" || k == "HOME" || k == "HOMEDRIVE" || k == "HOMEPATH") continue;
    out.push_back(kv);
  }
  {
    out.push_back({ "USERPROFILE", h }); out.push_back({ "HOME", h });
    if (h.size() >= 2 && std::isalpha((unsigned char)h[0]) && h[1] == ':') { out.push_back({ "HOMEDRIVE", h.substr(0, 2) }); out.push_back({ "HOMEPATH", h.size() > 2 ? h.substr(2) : std::string("\\") }); }
  }
  return out;
}
std::vector<std::string> conversationFiles(const std::string& dir, const std::string& id, Files& files) {
  std::vector<std::string> out;
  if (!isConversationId(id)) return out;
  for (const char* ext : { ".db", ".db-wal", ".db-shm" }) { const std::string n = id + ext; if (files.isFile(joinPath(dir, n))) out.push_back(n); }
  return out;
}
static bool copyTree(const std::string& from, const std::string& to, Files& files) {
  if (files.isFile(from)) return files.copy(from, to);
  if (!files.makeDirs(to)) return false;
  bool ok = true;
  for (const std::string& n : files.list(from)) ok = copyTree(joinPath(from, n), joinPath(to, n), files) && ok;
  return ok;
}
json copyConversation(const std::string& fromDir, const std::string& toDir, const std::string& id, double nowMs, Files& files) {
  const std::vector<std::string> names = conversationFiles(fromDir, id, files);
  if (std::find(names.begin(), names.end(), id + ".db") == names.end()) throw std::runtime_error("conversation " + id + " is not in " + fromDir);
  files.makeDirs(toDir);
  json setAside = json::array(), copied = json::array();
  const std::string brainFrom = joinPath(joinPath(dirName(fromDir), "brain"), id), brainTo = joinPath(joinPath(dirName(toDir), "brain"), id);
  const std::string tag = ".before-move-" + js::toString(json(nowMs));
  for (const char* ext : { ".db", ".db-wal", ".db-shm" }) {
    const std::string t = joinPath(toDir, id + ext);
    if (files.isFile(t)) { if (!files.rename(t, t + tag)) throw std::runtime_error("could not set aside " + t); setAside.push_back(id + ext); }
  }
  if (files.isDir(brainTo)) {   // a folder: renamed where the host can (Windows: MoveFileEx), else copied aside
    if (!files.rename(brainTo, brainTo + tag) && !copyTree(brainTo, brainTo + tag, files)) throw std::runtime_error("could not set aside " + brainTo);
    setAside.push_back(id);
  }
  for (const std::string& n : names) { if (!files.copy(joinPath(fromDir, n), joinPath(toDir, n))) throw std::runtime_error("could not copy " + n); copied.push_back(n); }
  if (files.isDir(brainFrom)) { files.makeDirs(dirName(brainTo)); if (copyTree(brainFrom, brainTo, files)) copied.push_back("brain/" + id); }
  return { { "copied", copied }, { "setAside", setAside } };
}

}}}  // namespace deck::core::agy
