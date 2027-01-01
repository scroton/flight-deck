// core/deck/rules.cpp — see rules.hpp. Ported from main.js, lib/accounts.js, lib/hibernate.js.
#include "rules.hpp"
#include "agy.hpp"
#include "codex.hpp"
#include "grok.hpp"
#include "providers.hpp"
#include "viewer.hpp"
#include "../session/jsutil.hpp"

#include <algorithm>
#include <stdexcept>

namespace deck { namespace core {

using namespace deck::session::js;

// ---------------------------------------------------------------- environment
static void envSet(EnvList& env, const std::string& k, const std::string& v) {
  for (auto& kv : env) if (kv.first == k) { kv.second = v; return; }
  env.emplace_back(k, v);
}
static void envDelete(EnvList& env, const std::string& k) {
  env.erase(std::remove_if(env.begin(), env.end(), [&](const std::pair<std::string, std::string>& kv) { return kv.first == k; }), env.end());
}
static std::string upper(std::string s) { for (char& c : s) if (c >= 'a' && c <= 'z') c = (char)(c - 'a' + 'A'); return s; }

EnvList baseEnv(const EnvList& parent) {
  EnvList env;
  for (const auto& kv : parent) {
    const std::string u = upper(kv.first);
    // /^CLAUDE(CODE|_)/i.test(k) || k === 'AI_AGENT'
    if (u.compare(0, 10, "CLAUDECODE") == 0 || u.compare(0, 7, "CLAUDE_") == 0 || kv.first == "AI_AGENT") continue;
    if (kv.first == "NO_COLOR") continue;
    env.push_back(kv);
  }
  envSet(env, "CLAUDE_CODE_FORCE_SESSION_PERSISTENCE", "1");
  // Claude Code 2.1.339 (2026-12-07): a session resumed under another login than the one that started it stops at
  // "This session belongs to another account", and its "Copy to <login> and continue" FORKS the session to a new id.
  // Every account move met it. With this set there is no dialog and the session continues in place, under its own id.
  envSet(env, "CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG", "1");
  envSet(env, "TERM_PROGRAM", "claude-deck");
  envSet(env, "COLORTERM", "truecolor");
  return env;
}

EnvList envFor(const EnvList& parent, const Account& acct) {
  EnvList env = baseEnv(parent);
  if (acct.standard) envDelete(env, "CLAUDE_CONFIG_DIR"); else envSet(env, "CLAUDE_CONFIG_DIR", acct.dir);
  return env;
}

// ---------------------------------------------------------------- accounts
std::string normalizeWinPath(const std::string& in) {
  if (in.empty()) return ".";
  std::string p = in;
  for (char& c : p) if (c == '/') c = '\\';
  std::string root; size_t i = 0;
  if (p.size() >= 2 && p[1] == ':') { root = p.substr(0, 2); i = 2; if (i < p.size() && p[i] == '\\') { root += '\\'; while (i < p.size() && p[i] == '\\') i++; } }
  else if (p.size() >= 2 && p[0] == '\\' && p[1] == '\\') { root = "\\\\"; while (i < p.size() && p[i] == '\\') i++; }
  else if (p[0] == '\\') { root = "\\"; while (i < p.size() && p[i] == '\\') i++; }
  const bool absolute = !root.empty() && root.back() == '\\';
  const bool trailing = p.size() > i && p.back() == '\\';
  std::vector<std::string> parts;
  while (i < p.size()) {
    size_t j = p.find('\\', i); if (j == std::string::npos) j = p.size();
    const std::string seg = p.substr(i, j - i);
    if (seg.empty() || seg == ".") { /* skip */ }
    else if (seg == "..") { if (!parts.empty() && parts.back() != "..") parts.pop_back(); else if (!absolute) parts.push_back(".."); }
    else parts.push_back(seg);
    i = j + 1;
  }
  std::string out = root;
  for (size_t k = 0; k < parts.size(); k++) { if (k) out += '\\'; out += parts[k]; }
  if (trailing && !parts.empty()) out += '\\';
  if (out.empty()) out = ".";
  return out;
}

static bool isAliasChar(char c) { return isWordChar((unsigned char)c); }
static bool isAsciiSpace(char c) { return c == ' ' || c == '\t' || c == '\v' || c == '\f' || c == '\r'; }

std::string normalizePath(const std::string& p, bool win) { return win ? normalizeWinPath(p) : viewerPathNormalize(p, false); }

// path.normalize(path.join(HOME, '.claude'))
std::string standardDirOf(const std::string& home, bool win) { return normalizePath(home + (win ? "\\" : "/") + ".claude", win); }
std::vector<std::string> accountStateFiles(const Account& a, const std::string& home, bool win) {
  const std::string sep = win ? "\\" : "/";
  const std::string own = normalizePath(a.dir + sep + ".claude.json", win), homeFile = normalizePath(home + sep + ".claude.json", win);
  if (a.standard) return { homeFile, own };
  auto lower = [](std::string x) { for (char& c : x) if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a'); return x; };
  if (win && lower(a.dir) == lower(standardDirOf(home, true))) return { own, homeFile };
  return { own };
}
// ---- a Claude session's auto-compact window (rules.hpp)
// "claude-Opus-5-6[1m]" / "claude-opus-4-5-20251101" -> its plain id, lower case; `big`: it had the [1m] suffix
static std::string compactModelId(const std::string& model, bool* big = nullptr) {
  std::string m;
  for (char c : model) m += (c >= 'A' && c <= 'Z') ? (char)(c - 'A' + 'a') : c;
  const size_t s = m.find("[1m]");
  if (big) *big = s != std::string::npos;
  if (s != std::string::npos) m.erase(s, 4);
  while (!m.empty() && (m.back() == ' ' || m.back() == '\t')) m.pop_back();
  if (m.size() > 9 && m[m.size() - 9] == '-') {            // a date at its end: -20251101
    bool digits = true;
    for (size_t i = m.size() - 8; i < m.size(); i++) if (m[i] < '0' || m[i] > '9') digits = false;
    if (digits) m.erase(m.size() - 9);
  }
  return m;
}
// a size as settings.json or the variable gives it: a count of tokens, or "500k" / "1M"; 0 = none ("auto", anything else)
static double compactSize(const json& v) {
  if (v.is_number()) { const double n = v.get<double>(); return n >= 100000 ? n : 0; }
  if (!v.is_string()) return 0;
  const std::string s = v.get<std::string>();
  double n = 0; size_t i = 0;
  while (i < s.size() && s[i] >= '0' && s[i] <= '9') { n = n * 10 + (s[i] - '0'); i++; }
  if (i == 0) return 0;
  if (i + 1 == s.size() && (s[i] == 'k' || s[i] == 'K')) n *= 1000;
  else if (i + 1 == s.size() && (s[i] == 'm' || s[i] == 'M')) n *= 1000000;
  else if (i != s.size()) return 0;
  return n >= 100000 ? n : 0;
}
// the models whose own context is 200,000 (the 4.6 pair reaches a million only with its suffix)
static bool compactOldModel(const std::string& m) {
  static const char* const k[] = { "claude-3", "opus-4-0", "opus-4-1", "opus-4-5", "opus-4-6", "sonnet-4-0", "sonnet-4-5", "sonnet-4-6", "haiku-3", "haiku-4-5" };
  for (const char* w : k) if (m.find(w) != std::string::npos) return true;
  return m == "claude-opus-4" || m == "claude-sonnet-4";
}
json claudeCompactConf(const json& settings) {
  json c = json::object();
  if (!settings.is_object()) return c;
  auto at = [](const json& o, const char* k) -> json { return o.is_object() && o.contains(k) ? o[k] : json(); };
  if (at(settings, "model").is_string()) c["model"] = at(settings, "model");
  if (const double n = compactSize(at(at(settings, "env"), "CLAUDE_CODE_AUTO_COMPACT_WINDOW"))) c["env"] = n;
  if (const double n = compactSize(at(settings, "autoCompactWindow"))) c["window"] = n;
  if (at(settings, "autoCompactEnabled") == json(false)) c["off"] = true;
  const json ms = at(settings, "modelSettings");
  if (ms.is_object()) {
    json models = json::object();
    for (auto it = ms.begin(); it != ms.end(); ++it)
      if (const double n = compactSize(at(it.value(), "autoCompactWindow"))) models[compactModelId(it.key())] = n;
    if (!models.empty()) c["models"] = models;
  }
  return c;
}
double claudeCompactWindow(const json& conf, const std::string& model) {
  auto at = [](const json& o, const char* k) -> json { return o.is_object() && o.contains(k) ? o[k] : json(); };
  bool big = false;
  std::string m = compactModelId(model, &big);
  if (m.empty() && at(conf, "model").is_string()) m = compactModelId(at(conf, "model").get<std::string>(), &big);
  const bool old = compactOldModel(m);
  const double whole = old && !big ? 200000 : 1000000;         // the model's own context
  if (at(conf, "off") == json(true)) return whole;
  double w = 0;
  if (at(conf, "env").is_number()) w = at(conf, "env").get<double>();
  if (w <= 0 && !m.empty() && at(at(conf, "models"), m.c_str()).is_number()) w = at(at(conf, "models"), m.c_str()).get<double>();
  if (w <= 0 && at(conf, "window").is_number()) w = at(conf, "window").get<double>();
  if (w <= 0) w = old ? whole : 400000;
  return std::max(100000.0, std::min(whole, w));
}

std::string aliasHeader(const std::string& product) {
  return "# Claude Code account aliases. Read by userswitch (session moves) and " + product + " (the sidebar).\n"
    "# Edited by " + product + " > Settings > Accounts; hand edits are fine too. One line per keyword:\n"
    "#   alias <keyword>='CLAUDE_CONFIG_DIR=\"$HOME/.claude-<name>\" claude'\n"
    "# Keywords are [A-Za-z0-9_]. The account in Claude Code's standard folder (~/.claude) is a line too, written with no\n"
    "# CLAUDE_CONFIG_DIR:   alias <keyword>='claude'\n"
    "\n";
}
std::string aliasLine(const std::string& kw, const std::string& rel, bool standard) {
  return standard ? "alias " + kw + "='claude'" : "alias " + kw + "='CLAUDE_CONFIG_DIR=\"" + rel + "\" claude'";
}
bool aliasKeywordOk(const std::string& kw, bool standard) {
  if (kw.empty()) return false;
  for (char c : kw) if (!isWordChar((unsigned char)c)) return false;
  return kw != "claude" || standard;
}
std::string aliasSeedLine() { return aliasLine("claude", "", true); }

std::vector<Account> parseAccounts(const std::string& text, const std::string& home, bool win) {
  const std::string defaultDir = standardDirOf(home, win);   // a line with no CLAUDE_CONFIG_DIR names the standard folder
  std::vector<Account> byDir;
  size_t at = 0;
  while (at <= text.size()) {
    size_t nl = text.find('\n', at); if (nl == std::string::npos) nl = text.size();
    std::string line = text.substr(at, nl - at);
    at = nl + 1;
    if (!line.empty() && line.back() == '\r') line.pop_back();
    // /^\s*alias\s+([A-Za-z0-9_]+)=(['"])(.*)\2\s*$/
    size_t i = 0;
    while (i < line.size() && isAsciiSpace(line[i])) i++;
    if (line.compare(i, 5, "alias") != 0) continue;
    i += 5;
    const size_t ws = i; while (i < line.size() && isAsciiSpace(line[i])) i++;
    if (i == ws) continue;
    const size_t n0 = i; while (i < line.size() && isAliasChar(line[i])) i++;
    if (i == n0 || i >= line.size() || line[i] != '=') continue;
    const std::string name = line.substr(n0, i - n0);
    i++;
    if (i >= line.size() || (line[i] != '\'' && line[i] != '"')) continue;
    const char q = line[i++];
    size_t end = line.size(); while (end > i && isAsciiSpace(line[end - 1])) end--;
    if (end <= i || line[end - 1] != q) continue;
    const std::string rhs = line.substr(i, end - 1 - i);
    std::string dir = defaultDir;
    // /CLAUDE_CONFIG_DIR=(?:"([^"]*)"|'([^']*)'|(\S+))/
    static const char kVar[] = "CLAUDE_CONFIG_DIR=";
    for (size_t p = rhs.find(kVar); p != std::string::npos; p = rhs.find(kVar, p + 1)) {
      const size_t v = p + sizeof(kVar) - 1;
      std::string found; bool ok = false;
      if (v < rhs.size() && (rhs[v] == '"' || rhs[v] == '\'')) {
        const size_t close = rhs.find(rhs[v], v + 1);
        if (close != std::string::npos) { found = rhs.substr(v + 1, close - v - 1); ok = true; }
      }
      if (!ok) { size_t e = v; while (e < rhs.size() && !isAsciiSpace(rhs[e]) && rhs[e] != '\n') e++; if (e > v) { found = rhs.substr(v, e - v); ok = true; } }
      if (!ok) continue;
      // .replace(/^\$HOME|^\$\{HOME\}|^~/, HOME)
      if (found.compare(0, 5, "$HOME") == 0) found = home + found.substr(5);
      else if (found.compare(0, 7, "${HOME}") == 0) found = home + found.substr(7);
      else if (found.compare(0, 1, "~") == 0) found = home + found.substr(1);
      dir = found;
      break;
    }
    dir = normalizePath(dir, win);
    Account* acct = nullptr;
    for (auto& a : byDir) if (a.dir == dir) acct = &a;
    if (!acct) { Account a; a.id = name; a.dir = dir; a.standard = dir == defaultDir; byDir.push_back(a); acct = &byDir.back(); }
    acct->aliases.push_back(name);
    if (name.size() < acct->id.size()) acct->id = name;     // the shortest alias is the display name
  }
  for (auto& a : byDir) { a.key = a.id; a.label = a.id; }
  return byDir;
}

const Account* accountById(const std::vector<Account>& accounts, const std::string& id) {
  for (const auto& a : accounts) {
    if (a.id == id) return &a;
    for (const auto& al : a.aliases) if (al == id) return &a;
  }
  return nullptr;
}

json publicAccounts(const std::vector<Account>& accounts) {
  json out = json::array();
  for (const auto& a : accounts) out.push_back({ { "id", a.id }, { "label", a.label }, { "abbr", a.abbr }, { "email", a.email }, { "key", a.key }, { "standard", a.standard } });
  return out;
}
json accountRows(const std::vector<Account>& accounts) {
  json out = json::array();
  for (const auto& a : accounts) {
    json kw = json::array();
    for (const auto& k : a.aliases) kw.push_back(k);
    out.push_back({ { "id", a.id }, { "keywords", kw }, { "dir", a.dir }, { "email", truthy(a.email) ? a.email : json() }, { "label", a.label }, { "standard", a.standard } });
  }
  return out;
}

// ---------------------------------------------------------------- newTileSpec
json TileSpec::toJson() const {
  json o = { { "kind", kind } };
  if (!account.is_null()) o["account"] = account;
  if (!sessionId.is_null()) o["sessionId"] = sessionId;
  if (!cwd.is_null()) o["cwd"] = cwd;
  if (hasBrowser) o["browser"] = browser;
  return o;
}
TileSpec newTileSpec(const json& spec) {
  static const json empty = json::object();
  const json& s = truthy(spec) ? spec : empty;
  if (get(s, "kind") == "cloud") throw std::runtime_error("not in the native local deck yet: cloud sessions");
  // an unknown kind is refused, never started as a Claude session (kinds 'agy', 'codex' and 'grok' are the deck's, before this: deck.cpp newTile)
  const json& k = get(s, "kind");
  if (!k.is_null() && k != "claude" && k != "shell") throw std::runtime_error("unknown tile kind: " + (k.is_string() ? k.get<std::string>() : k.is_number() ? toString(k) : k.is_boolean() ? std::string(k.get<bool>() ? "true" : "false") : std::string("[object Object]")));
  TileSpec t;
  t.kind = get(s, "kind") == "shell" ? "shell" : "claude";
  t.account = get(s, "account"); t.sessionId = get(s, "sessionId"); t.cwd = get(s, "cwd");
  // browserSpec: only true, false or an explicit null count as naming it
  if (s.is_object() && s.find("browser") != s.end()) {
    const json& b = s["browser"];
    if (b.is_boolean() || b.is_null()) { t.hasBrowser = true; t.browser = b; }
  }
  return t;
}

// ---------------------------------------------------------------- the Claude spawn
ClaudeLaunch claudeLaunch(const ClaudeLaunchInput& in) {
  ClaudeLaunch out;
  out.file = in.claudeExe;
  out.sessionId = in.sessionId;
  // A session that never got a message has no transcript, and `--resume` of it exits at once ("No
  // conversation found"): such a tile starts afresh under the same id instead.
  if (!out.sessionId.empty() && in.transcriptExists) out.args = { "--resume", out.sessionId };
  else { if (out.sessionId.empty()) out.sessionId = in.freshUuid; out.args = { "--session-id", out.sessionId }; }
  if (in.browser) out.args.push_back(*in.browser ? "--chrome" : "--no-chrome");
  if (!in.model.empty()) { out.args.push_back("--model"); out.args.push_back(in.model); }
  if (!in.effort.empty()) { out.args.push_back("--effort"); out.args.push_back(in.effort); }
  // claude --help: "-n, --name <name>  Set a display name for this session (shown in the prompt box, /resume picker, and
  // terminal title)". Only where the session is made: a resumed one has its name already.
  if (!in.name.empty() && out.args[0] == "--session-id") { out.args.push_back("--name"); out.args.push_back(in.name); }
  // remote control (code.claude.com/docs/en/remote-control: `--remote-control`; settings: `--settings` "applies above your
  // user, project, and local files ... for one session only", and a `false` from a higher source turns
  // remoteControlAtStartup off): never a file of the account's written
  if (in.remote) { if (*in.remote) out.args.push_back("--remote-control"); else { out.args.push_back("--settings"); out.args.push_back("{\"remoteControlAtStartup\":false}"); } }
  if (!in.prompt.empty()) out.args.push_back(in.prompt);
  out.env = envFor(in.parentEnv, in.account);
  if (in.stripEnv.is_array() && !in.stripEnv.empty()) out.env = agy::stripEnv(out.env, in.stripEnv, in.isWin);   // main.js envFor: the provider's strip list, right after the account's environment
  if (in.desk && !in.desk->empty()) envSet(out.env, "CLAUDE_ONCALL_KIND", *in.desk + "-desk");
  out.cwd = in.cwd;
  return out;
}

// ---------------------------------------------------------------- the renderer an account chose (lib/tuimode.js)
const char* const kTuiFullscreenEnv = "CLAUDE_CODE_NO_FLICKER";
bool tuiFullscreen(const std::string& settingsText) {
  if (settingsText.empty()) return false;
  const bool bom = settingsText.size() >= 3 && (unsigned char)settingsText[0] == 0xEF && (unsigned char)settingsText[1] == 0xBB && (unsigned char)settingsText[2] == 0xBF;
  const json s = json::parse(bom ? settingsText.substr(3) : settingsText, nullptr, false);
  if (s.is_discarded() || !s.is_object()) return false;
  const auto it = s.find("tui");
  return it != s.end() && it->is_string() && it->get<std::string>() == "fullscreen";
}

// ---------------------------------------------------------------- settings
json hibernateConfigJson(const json& v) {
  auto clampInt = [&](const char* k, double lo, double hi, int dflt) {
    double d = 0;
    if (!finiteNumber(v, k, &d)) return dflt;
    return (int)std::max(lo, std::min(hi, deck::session::js::round(d)));
  };
  return { { "enabled", get(v, "enabled").is_boolean() ? get(v, "enabled").get<bool>() : true }, { "idleMinutes", clampInt("idleMinutes", 1, 24 * 60, 30) },
    { "keepPinned", get(v, "keepPinned").is_boolean() ? get(v, "keepPinned").get<bool>() : true }, { "maxPerTick", clampInt("maxPerTick", 1, 50, 3) } };
}

json defaultSettings(const std::string& home, const std::string& cwdOverride) {
  auto mk = [](const char* name, const char* from, const char* to) { return json{ { "show", true }, { "name", name }, { "from", from }, { "to", to } }; };
  return {
    { "aliases", json::object() },
    { "fontSize", 14 },
    { "zoomFontSize", 0 },
    { "fontFamily", "" },
    { "cwd", cwdOverride.empty() ? home : cwdOverride },
    { "autoTrust", true },
    { "resumeChoice", "ask" },
    { "animations", true },
    { "stateLine", false },                // the line under each tile's name (core/session/stateline); off unless turned on
    { "effortStyle", "tag" },
    { "sidebarSide", "left" },
    { "pinSide", "edge" },
    { "bars", { { "session", mk("Session (5 h)", "#22c55e", "#ef4444") }, { "week", mk("Week", "#22c55e", "#ef4444") },
                { "fable", mk("Fable (if applicable)", "#22d3ee", "#d946ef") }, { "context", mk("Context", "#fbbf24", "#f97316") } } },
    { "barLabels", { { "time", true }, { "day", true } } },
    { "barLabelMode", "reset" },
    { "msgLines", { { "normal", 3 }, { "wide", 10 } } },
    { "tileButtons", defaultTileButtons() },
    { "notify", { { "waiting", true }, { "done", true }, { "asks", true }, { "minTurnSec", 20 }, { "sound", true } } },
    { "phone", { { "enabled", false }, { "port", 8788 }, { "bind", "tailscale" }, { "token", "" } } },
    { "pages", json::array() },
    { "hibernate", { { "enabled", true }, { "idleMinutes", 30 }, { "keepPinned", true }, { "maxPerTick", 3 } } },
    { "grid", { { "rows", 2 }, { "cols", 2 } } },
    { "oneWindow", true },
    { "stepEscape", true },
    { "shiftTapZoom", false },
    { "driver", "auto" },
    { "asks", { { "deckThreshold", nullptr }, { "picker", "alongside" }, { "usePages", true }, { "background", true }, { "showTile", true }, { "showMarks", true }, { "closeOnDone", true } } },
    { "deskOpen", true },
    // Gemini (agy) tiles (agy.hpp): on/off, the button's label, the start folder ('' = ~/gemini, else home), remote
    // control, and the environment variables agy never gets. Shown in Settings only when agy is installed.
    { "agy", agy::defaults() },
    // Codex tiles (codex.hpp): on/off, the button's label, the start folder ('' = ~/codex, else home), the profile
    // Codex starts with ('' = none), and the environment variables it never gets. Shown only when codex is installed.
    { "codex", codex::defaults() },
    // Grok tiles (grok.hpp): on/off, the button's label, the start folder ('' = ~/grok, never home), the model ('' =
    // its own), and the environment variables it never gets. Shown only when grok is installed.
    { "grok", grok::defaults() },
    // the path a person typed in Settings > Providers for each program ('' = the deck's own search: its install place,
    // then the PATH; platform.hpp findProgram). Looked at first; a path that is not a program is said, never started.
    { "programs", { { "claude", "" }, { "agy", "" }, { "codex", "" }, { "grok", "" } } },
  };
}

static bool isAbsoluteWin(const std::string& p) {
  if (p.empty()) return false;
  if (p[0] == '\\' || p[0] == '/') return true;
  return p.size() >= 3 && isWordChar((unsigned char)p[0]) && p[0] != '_' && !(p[0] >= '0' && p[0] <= '9') && p[1] == ':' && (p[2] == '\\' || p[2] == '/');
}
static bool endsHtml(const std::string& f, size_t* extLen = nullptr) {
  std::string l = f; for (char& c : l) if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a');
  if (l.size() >= 5 && l.compare(l.size() - 5, 5, ".html") == 0) { if (extLen) *extLen = 5; return true; }
  if (l.size() >= 4 && l.compare(l.size() - 4, 4, ".htm") == 0) { if (extLen) *extLen = 4; return true; }
  return false;
}
json cleanPages(const json& list) {
  json out = json::array();
  if (!list.is_array()) return out;
  for (const json& p : list) {
    if (!p.is_object()) continue;
    const json& fv = get(p, "file");
    std::string file = trim(truthy(fv) ? toString(fv) : std::string());
    if (file.size() >= 2 && file.front() == '"' && file.back() == '"') file = file.substr(1, file.size() - 2);
    size_t ext = 0;
    if (file.empty() || !isAbsoluteWin(file) || !endsHtml(file, &ext)) continue;
    const json& lv = get(p, "label");
    std::string label = sliceUnits(trim(truthy(lv) ? toString(lv) : std::string()), 24);
    if (label.empty()) { const size_t s = file.find_last_of("\\/"); const std::string base = s == std::string::npos ? file : file.substr(s + 1); label = base.substr(0, base.size() - ext); }
    out.push_back({ { "label", label }, { "file", file } });
    if (out.size() >= 12) break;
  }
  return out;
}

// ---- lib/tilebuttons.js, function for function (fixtures: core/test/deck/gen-tilebuttons.js -> tilebuttons.json)
static const char* const kTileButtonIds[] = { "move", "refresh", "close", "sleep", "special", "wake", "resume", "bringHere", "restart", "reload", "browser", "retry" };
static bool tileButtonOffByDefault(const std::string& id) { return id == "sleep" || id == "special"; }
static std::string cleanTileLabel(const json& v) {
  if (!v.is_string()) return "";
  std::string s; for (char ch : str(v)) { const unsigned char u = (unsigned char)ch; if (u < 0x20 || u == 0x7f) continue; s += ch; }
  s = trim(s);
  // at most 24 UTF-16 units (lib/tilebuttons.js LABEL_MAX), a cut surrogate pair dropped whole: sliceUnits never splits one
  const std::string cut = sliceUnits(s, 24);
  return cut.size() == s.size() ? s : trim(cut);
}
json defaultTileButtons() {
  json o = json::object();
  for (const char* id : kTileButtonIds) o[id] = { { "on", !tileButtonOffByDefault(id) }, { "label", "" } };
  return o;
}
json cleanTileButtons(const json& v, const json& base) {
  const json src = v.is_object() ? v : json::object();
  json out = json::object();
  for (const char* id : kTileButtonIds) {
    json p = { { "on", !tileButtonOffByDefault(id) }, { "label", "" } };
    const json& bb = get(base, id);
    if (base.is_object() && bb.is_object()) p = { { "on", get(bb, "on").is_boolean() ? get(bb, "on") : p["on"] }, { "label", cleanTileLabel(get(bb, "label")) } };
    const json& e = get(src, id);
    const bool isObj = e.is_object();
    out[id] = { { "on", isObj && get(e, "on").is_boolean() ? get(e, "on") : p["on"] },
                { "label", isObj && e.find("label") != e.end() ? json(cleanTileLabel(e["label"])) : p["label"] } };
  }
  return out;
}

static json spread(const json& a, const json& b) {         // { ...a, ...b }
  json o = a.is_object() ? a : json::object();
  if (b.is_object()) for (auto it = b.begin(); it != b.end(); ++it) o[it.key()] = it.value();
  return o;
}

json mergeSettings(const json& d, const json& sIn) {
  const json s = sIn.is_object() ? sIn : json::object();
  json out = spread(d, s);
  out["aliases"] = spread(json::object(), truthy(get(s, "aliases")) ? get(s, "aliases") : d["aliases"]);
  out["pages"] = cleanPages(get(s, "pages").is_array() ? get(s, "pages") : json::array());
  json bars = json::object();
  for (auto it = d["bars"].begin(); it != d["bars"].end(); ++it) bars[it.key()] = spread(it.value(), get(get(s, "bars"), it.key().c_str()));
  out["bars"] = bars;
  out["barLabels"] = spread(d["barLabels"], get(s, "barLabels"));
  out["msgLines"] = spread(d["msgLines"], get(s, "msgLines"));
  out["tileButtons"] = cleanTileButtons(get(s, "tileButtons"));
  out["phone"] = spread(d["phone"], get(s, "phone"));
  return out;
}

static bool oneOf(const json& v, std::initializer_list<const char*> options) {
  if (!v.is_string()) return false;
  for (const char* o : options) if (v == o) return true;
  return false;
}
static bool isHex(const json& v) {
  if (!v.is_string()) return false;
  const std::string& s = str(v);
  if (s.size() != 7 || s[0] != '#') return false;
  for (size_t i = 1; i < 7; i++) { const char c = s[i]; if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'))) return false; }
  return true;
}
static double clampRound(double v, double lo, double hi) { return std::max(lo, std::min(hi, deck::session::js::round(v))); }

// ---- the effort level's look (rules.hpp)
const char* const kEffortLevels[6] = { "low", "medium", "high", "xhigh", "max", "ultracode" };
static std::string lowerHex(const std::string& s) { std::string o = s; for (char& c : o) if (c >= 'A' && c <= 'F') c = (char)(c - 'A' + 'a'); return o; }
json cleanEffortLook(const json& v) {
  json out = json::object();
  if (!v.is_object()) return out;
  for (const char* lv : kEffortLevels) {
    const json& e = get(v, lv);
    if (!e.is_object()) continue;
    json c = json::object();
    if (oneOf(get(e, "show"), { "tag", "color", "both", "none" })) c["show"] = get(e, "show");
    if (isHex(get(e, "color"))) c["color"] = lowerHex(str(get(e, "color")));
    if (get(e, "motion") == json(false)) c["motion"] = false;
    if (!c.empty()) out[lv] = c;
  }
  return out;
}
EffortLook effortLookFor(const json& settings, const std::string& levelIn, bool ultracode) {
  EffortLook l;
  std::string level; for (char ch : levelIn) level += (char)std::tolower((unsigned char)ch);
  const json& style = get(settings, "effortStyle");
  std::string show = oneOf(style, { "tag", "color", "none" }) ? str(style) : std::string("tag");
  if (ultracode) l.key = "ultracode";
  else if (!level.empty()) { l.key = "high"; for (const char* lv : kEffortLevels) if (level == lv && level != "ultracode") l.key = level; }
  if (!l.key.empty()) {
    const json& e = get(get(settings, "effortLook"), l.key.c_str());
    if (oneOf(get(e, "show"), { "tag", "color", "both", "none" })) show = str(get(e, "show"));
    if (isHex(get(e, "color"))) l.colour = lowerHex(str(get(e, "color")));
    if (get(e, "motion") == json(false)) l.motion = false;
  }
  l.tag = show == "tag" || show == "both"; l.color = show == "color" || show == "both";
  return l;
}

// ---- the new-line keys (rules.hpp)
json cleanNewlineKeys(const json& v, const json& current) {
  json out = json::object();
  for (const char* k : { "claude", "agy", "codex", "grok" }) {
    const json& e = get(v, k);
    const json& keep = get(current, k);
    if (!v.is_object() || !v.contains(k)) { if (keep.is_object() && !keep.empty()) out[k] = keep; continue; }
    if (!e.is_object()) continue;
    json c = json::object();
    if (get(e, "shiftEnter") == json(false)) c["shiftEnter"] = false;
    if (get(e, "backslashEnter") == json(false) && input::backslashBoxShown(k)) c["backslashEnter"] = false;
    if (!c.empty()) out[k] = c;
  }
  return out;
}
input::NewlineKeys newlineKeysFor(const json& settings, const std::string& kind) {
  input::NewlineKeys k;
  if (!input::newlineKind(kind)) return k;
  const json& e = get(get(settings, "newlineKeys"), kind.c_str());
  k.shiftEnter = get(e, "shiftEnter") != json(false);
  k.backslashEnter = get(e, "backslashEnter") != json(false) || !input::backslashBoxShown(kind);
  return k;
}

json applySettings(const json& D, const json& settings, const json& s, const std::string& newPhoneToken) {
  json next = settings;
  if (!truthy(s)) return next;
  double n = 0;
  const json& al = get(s, "aliases");
  if (al.is_object() && (!al.empty() || truthy(get(s, "aliasesExplicit")))) {
    json a = json::object();
    for (auto it = al.begin(); it != al.end(); ++it) { const std::string val = trim(truthy(it.value()) ? toString(it.value()) : std::string()); if (!it.key().empty() && !val.empty()) a[it.key()] = val; }
    next["aliases"] = a;
  }
  if (finiteNumber(s, "fontSize", &n)) next["fontSize"] = (int)clampRound(n, 9, 28);
  if (finiteNumber(s, "zoomFontSize", &n)) { const double z = deck::session::js::round(n); next["zoomFontSize"] = z <= 0 ? 0 : (int)std::max(9.0, std::min(40.0, z)); }
  // the note "think about compacting" (deck_more.cpp compactNudgeTick; 2026-12-23): typed once into a working Claude
  // session whose context has passed this many THOUSAND tokens. 0 = never, and so is no key at all.
  if (finiteNumber(s, "compactNudgeK", &n)) { const double z = deck::session::js::round(n); next["compactNudgeK"] = z <= 0 ? 0 : (int)std::max(20.0, std::min(2000.0, z)); }
  if (get(s, "cwd").is_string() && !trim(str(get(s, "cwd"))).empty()) next["cwd"] = trim(str(get(s, "cwd")));
  if (get(s, "autoTrust").is_boolean()) next["autoTrust"] = get(s, "autoTrust");
  if (get(s, "fontFamily").is_string()) next["fontFamily"] = sliceUnits(trim(str(get(s, "fontFamily"))), 80);
  if (oneOf(get(s, "effortStyle"), { "tag", "color", "none" })) next["effortStyle"] = get(s, "effortStyle");
  // each level's own look (rules.hpp effortLook): what came is the whole of it, cleaned; {} = every level as effortStyle says
  if (get(s, "effortLook").is_object()) next["effortLook"] = cleanEffortLook(get(s, "effortLook"));
  // each kind of AI's new-line keys (rules.hpp): the kinds that came replace theirs, the others are kept
  if (get(s, "newlineKeys").is_object()) next["newlineKeys"] = cleanNewlineKeys(get(s, "newlineKeys"), get(settings, "newlineKeys"));
  if (oneOf(get(s, "sidebarSide"), { "left", "right" })) next["sidebarSide"] = get(s, "sidebarSide");
  if (oneOf(get(s, "pinSide"), { "edge", "centre" })) next["pinSide"] = get(s, "pinSide");
  // what a new session takes of the grid's free cells (0.9.18; the shells' placeNew): "one" = the first free cell
  // (absent = this, the default: the user on ask page r82); "fill" = the first empty region, as it was before 0.9.18;
  // "none" = no pane, it starts as a tile in the sidebar
  if (oneOf(get(s, "newSessionPane"), { "fill", "one", "none" })) next["newSessionPane"] = get(s, "newSessionPane");
  if (oneOf(get(s, "driver"), { "auto", "phone", "desk" })) next["driver"] = get(s, "driver");
  if (oneOf(get(s, "resumeChoice"), { "ask", "full", "summary", "never" })) next["resumeChoice"] = get(s, "resumeChoice");
  if (get(s, "animations").is_boolean()) next["animations"] = get(s, "animations");
  if (get(s, "stateLine").is_boolean()) next["stateLine"] = get(s, "stateLine");
  // auditors (auditors.hpp): false = each file from an auditor waits on its child's tile for Send; a template over the AUDITOR prompt
  if (get(s, "auditorAutoSend").is_boolean()) next["auditorAutoSend"] = get(s, "auditorAutoSend");
  // connected sessions (links.hpp): false = a session may not open a connection itself (deck-link connect); the menu still can
  if (get(s, "sessionsMayConnect").is_boolean()) next["sessionsMayConnect"] = get(s, "sessionsMayConnect");
  // tiles managed by a session (bin/deck-ctl; deck_more.cpp handleCtlRequest): true = a session in a tile may list the
  // tiles and end, sleep, wake, rename or close another one. Off unless somebody turned it on.
  if (get(s, "sessionsMayManage").is_boolean()) next["sessionsMayManage"] = get(s, "sessionsMayManage");
  // a session sends its own send page, each text marked as that session's (bin/deck-ctl send; deck_launch.cpp ctlSend,
  // 0.9.14): on unless false
  if (get(s, "sessionsMaySend").is_boolean()) next["sessionsMaySend"] = get(s, "sessionsMaySend");
  // pages whose button runs commands (runpage.hpp): on unless false; off = they are listed, and Run is off
  if (get(s, "sessionsMayRunPages").is_boolean()) next["sessionsMayRunPages"] = get(s, "sessionsMayRunPages");
  if (get(s, "boardHint").is_boolean()) next["boardHint"] = get(s, "boardHint");   // the board (board.hpp): an idle session is told of new lines; off unless true
  if (get(s, "boardEveryone").is_boolean()) next["boardEveryone"] = get(s, "boardEveryone");   // ... a session may post a line for EVERY session (post --everyone); on unless false
  // the person's own Claude model rows (tilemodel.hpp parseUserModelRows: `Name = id`, `-id`, `word = id`, one a line or `;`):
  // kept as typed, 4,000 characters at most; "" = none
  if (get(s, "claudeModels").is_string()) { std::string t = str(get(s, "claudeModels")); if (t.size() > 4000) t.resize(4000); next["claudeModels"] = t; }
  // the public build's opt-in for the live usage bars (core/deck/edition.hpp; the private edition polls whatever it says)
  if (get(s, "usageLive").is_boolean()) next["usageLive"] = get(s, "usageLive");
  // and its opt-in for the cloud session list (the same token): ignored by the owner's deck, which always lists them
  if (get(s, "cloudLive").is_boolean()) next["cloudLive"] = get(s, "cloudLive");
  // Pause (pause.hpp): false = after a restart only "Pause until restart" tiles get RESUME by themselves (default: every paused tile)
  if (get(s, "resumeAfterRestart").is_boolean()) next["resumeAfterRestart"] = get(s, "resumeAfterRestart");
  if (get(s, "auditorPrompt").is_string()) { std::string v = get(s, "auditorPrompt").get<std::string>(); if (v.size() > 20000) v.resize(20000); next["auditorPrompt"] = v; }
  const json& bars = get(s, "bars");
  if (bars.is_object() || bars.is_array()) {
    json nb = json::object();
    for (auto it = D["bars"].begin(); it != D["bars"].end(); ++it) {
      const json& d = it.value(); const json& v = get(bars, it.key().c_str());
      const json& name = get(v, "name");
      nb[it.key()] = { { "show", get(v, "show").is_boolean() ? get(v, "show") : d["show"] },
        { "name", (name.is_string() && !trim(str(name)).empty()) ? json(sliceUnits(trim(str(name)), 40)) : d["name"] },
        { "from", isHex(get(v, "from")) ? get(v, "from") : d["from"] }, { "to", isHex(get(v, "to")) ? get(v, "to") : d["to"] } };
    }
    next["bars"] = nb;
  }
  const json& bl = get(s, "barLabels");
  if (bl.is_object() || bl.is_array()) next["barLabels"] = { { "time", !(get(bl, "time") == false) }, { "day", !(get(bl, "day") == false) } };
  if (oneOf(get(s, "barLabelMode"), { "reset", "countdown" })) next["barLabelMode"] = get(s, "barLabelMode");
  const json& nt = get(s, "notify");
  if (nt.is_object() || nt.is_array()) {
    const json& d = D["notify"];
    auto b = [&](const char* k) { return get(nt, k).is_boolean() ? get(nt, k) : d[k]; };
    next["notify"] = { { "waiting", b("waiting") }, { "done", b("done") }, { "asks", b("asks") }, { "sound", b("sound") },
      { "minTurnSec", finiteNumber(nt, "minTurnSec", &n) ? json((int)clampRound(n, 0, 3600)) : d["minTurnSec"] } };
  }
  const json& ml = get(s, "msgLines");
  if (ml.is_object() || ml.is_array()) {
    auto c = [&](const char* k) { return finiteNumber(ml, k, &n) ? json((int)clampRound(n, 1, 40)) : D["msgLines"][k]; };
    next["msgLines"] = { { "normal", c("normal") }, { "wide", c("wide") } };
  }
  // the tile buttons: what came in over what was there (lib/tilebuttons.js clean(s.tileButtons, next.tileButtons))
  if (get(s, "tileButtons").is_object()) next["tileButtons"] = cleanTileButtons(get(s, "tileButtons"), get(next, "tileButtons"));
  const json& ph = get(s, "phone");
  if (ph.is_object() || ph.is_array()) {
    const json& d = truthy(get(settings, "phone")) ? get(settings, "phone") : D["phone"];
    next["phone"] = { { "enabled", get(ph, "enabled").is_boolean() ? get(ph, "enabled") : get(d, "enabled") },
      { "port", finiteNumber(ph, "port", &n) ? json((int)clampRound(n, 1024, 65535)) : get(d, "port") },
      { "bind", oneOf(get(ph, "bind"), { "tailscale", "all", "localhost" }) ? get(ph, "bind") : get(d, "bind") },
      { "token", get(ph, "newToken") == true ? json(newPhoneToken) : get(d, "token") } };
  }
  if (get(s, "pages").is_array()) next["pages"] = cleanPages(get(s, "pages"));
  const json& hb = get(s, "hibernate");
  if (hb.is_object() || hb.is_array()) next["hibernate"] = hibernateConfigJson(spread(get(settings, "hibernate"), hb));
  if (get(s, "oneWindow").is_boolean()) next["oneWindow"] = get(s, "oneWindow");
  const json& ak = get(s, "asks");
  if (ak.is_object() || ak.is_array()) {
    const json& d = truthy(get(settings, "asks")) ? get(settings, "asks") : D["asks"];
    const json& dt = get(ak, "deckThreshold");
    const bool given = ak.is_object() && ak.find("deckThreshold") != ak.end();
    json th;
    if (dt.is_null() || dt == "") th = nullptr;
    else { const double v = toNumber(dt); th = std::isfinite(v) ? json((int)clampRound(v, 0, 999)) : get(d, "deckThreshold"); }
    auto b = [&](const char* k) { return get(ak, k).is_boolean() ? get(ak, k) : (get(d, k).is_boolean() ? get(d, k) : D["asks"][k]); };
    next["asks"] = { { "deckThreshold", given ? th : get(d, "deckThreshold") }, { "picker", oneOf(get(ak, "picker"), { "alongside", "pane" }) ? get(ak, "picker") : get(d, "picker") },
      { "usePages", b("usePages") }, { "background", b("background") }, { "showTile", b("showTile") }, { "showMarks", b("showMarks") }, { "closeOnDone", b("closeOnDone") } };
  }
  if (get(s, "stepEscape").is_boolean()) next["stepEscape"] = get(s, "stepEscape");
  if (get(s, "shiftTapZoom").is_boolean()) next["shiftTapZoom"] = get(s, "shiftTapZoom");
  // Gemini (agy) tiles: agy.hpp settingsOf cleans every field (main.js `next.agy = Agy.settingsOf({ ...Agy.settingsOf(settings.agy), ...s.agy })`)
  // (agy.hpp mergeSaved: a view of an earlier build sends its list without the row in agy's standard place - it is kept)
  if (get(s, "agy").is_object()) next["agy"] = agy::mergeSaved(get(settings, "agy"), s["agy"]);
  // Codex tiles: what is kept with what the view sent over it, every field cleaned (codex.hpp settingsOf)
  if (get(s, "codex").is_object()) { json c = codex::settingsOf(get(settings, "codex")); for (auto it = s["codex"].begin(); it != s["codex"].end(); ++it) c[it.key()] = it.value(); next["codex"] = codex::settingsOf(c); }
  // Grok tiles: the same (grok.hpp settingsOf)
  if (get(s, "grok").is_object()) { json c = grok::settingsOf(get(settings, "grok")); for (auto it = s["grok"].begin(); it != s["grok"].end(); ++it) c[it.key()] = it.value(); next["grok"] = grok::settingsOf(c); }
  // Remote control per account (2026-12-17): { "<provider>:<id>": "on" | "off" }; anything else (and none) = as the program
  // decides. Grok has no start option to switch it on (only GROK_REMOTE_CONTROL=0, 2.0 and later), Codex none at all (its
  // remote control is a service for the whole computer): what they cannot do is dropped.
  if (get(s, "accountRemote").is_object()) {
    json out = json::object();
    for (auto it = s["accountRemote"].begin(); it != s["accountRemote"].end(); ++it) {
      const std::string k = it.key(), v = it.value().is_string() ? it.value().get<std::string>() : std::string();
      const size_t c = k.find(':');
      if (c == std::string::npos || c == 0 || c + 1 >= k.size() || k.size() > 100 || (v != "on" && v != "off")) continue;
      const std::string p = k.substr(0, c);
      if (p == "codex" || (p == "grok" && v == "on") || (p != "claude" && p != "gemini" && p != "grok")) continue;
      out[k] = v;
    }
    next["accountRemote"] = out;
  }
  // Codex and Grok accounts (2026-12-17; providers.hpp agentAccounts): the rows the table sent, cleaned. The row in the
  // program's default folder lends its label to settings.codex.label / grok.label, the square a deck of an earlier build draws.
  for (const char* p : { "codex", "grok" }) {
    const std::string key = std::string(p) + "Accounts";
    if (!get(s, key.c_str()).is_array()) continue;
    next[key] = providers::cleanAccounts(s[key]);
    for (const json& a : next[key]) if (str(a["home"]).empty()) {
      json c = std::string(p) == "codex" ? codex::settingsOf(get(next, p)) : grok::settingsOf(get(next, p));
      c["label"] = a["label"];
      next[p] = std::string(p) == "codex" ? codex::settingsOf(c) : grok::settingsOf(c);
      break;
    }
  }
  // Settings > Providers: a program's path, per kind (a string, trimmed, at most 1000 characters; any other key dropped)
  const json& pr = get(s, "programs");
  if (pr.is_object()) {
    json p = json::object();
    for (const char* k : { "claude", "agy", "codex", "grok" }) {
      const json& v = get(pr, k), &was = get(get(settings, "programs"), k);
      p[k] = v.is_string() ? json(sliceUnits(trim(str(v)), 1000)) : was.is_string() ? was : json("");
    }
    next["programs"] = p;
  }
  // Settings > Providers: the variables kept out of Claude sessions (providers.hpp; none by default). main.js:
  // `if (s.claude && typeof s.claude === 'object' && s.claude.stripEnv !== undefined) next.claude = { stripEnv: cleanStrip(...) }`
  if (get(s, "claude").is_object() && s["claude"].contains("stripEnv")) next["claude"] = { { "stripEnv", providers::cleanStrip(s["claude"]["stripEnv"], json::array()) } };
  const json& gr = get(s, "grid");
  if (gr.is_object() || gr.is_array()) {
    auto one = [&](const char* k, int& out) {              // Number(v): a missing key is NaN, null is 0 -> clamps to 1
      if (!gr.is_object() || gr.find(k) == gr.end()) return false;
      const double v = toNumber(gr[k]);
      if (!std::isfinite(v)) return false;
      out = (int)clampRound(v, 1, 4);                      // Layout.MAX
      return true;
    };
    int rows = 0, cols = 0;
    const bool hr = one("rows", rows), hc = one("cols", cols);
    next["grid"] = { { "rows", hr ? json(rows) : get(get(settings, "grid"), "rows") }, { "cols", hc ? json(cols) : get(get(settings, "grid"), "cols") } };
  }
  return next;
}

}}  // namespace deck::core
