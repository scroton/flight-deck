// core/deck/providers.cpp - lib/providers.js, ported (see providers.hpp).
#include "providers.hpp"
#include "agy.hpp"
#include "util.hpp"
#include "hash.hpp"
#include "../session/jsutil.hpp"
#include <algorithm>
#include <cctype>
#include <set>

namespace deck { namespace core { namespace providers {

namespace js = deck::session::js;

const json& registry() {
  // (the squares' colours: 2026-12-17, windows/src/ui.hpp toneOf's square and hover)
  static const json reg = json::array({
    { { "id", "claude" }, { "name", "Claude" }, { "program", "Claude Code" }, { "kind", "claude" }, { "settingsKey", "claude" },
      { "colour", { { "fill", "#ac5233" }, { "border", "#ac5233" }, { "text", "#ffffff" }, { "hover", "#b75d3d" } } },
      { "account", { { "tells", "env" }, { "env", "CLAUDE_CONFIG_DIR" }, { "command", "keywords" }, { "commandHint", "keyword(s)" }, { "folderHint", "~/.claude-name" }, { "blank", "unset" }, { "stored", "" }, { "label", "" } } },
      { "stripEnv", json::array() } },
    { { "id", "gemini" }, { "name", "Gemini" }, { "program", "agy" }, { "kind", "agy" }, { "settingsKey", "agy" },
      { "colour", { { "fill", "#3363bc" }, { "border", "#3363bc" }, { "text", "#ffffff" }, { "hover", "#4071cb" } } },
      { "account", { { "tells", "home" }, { "env", "" }, { "command", "exe" }, { "commandHint", "its agy (blank = the one found)" }, { "folderHint", "its home folder (blank = yours)" }, { "blank", "keep" }, { "stored", "" }, { "label", "gm" } } },
      { "stripEnv", agy::secretEnv() } },
    // OpenAI's Codex CLI: an account is its own CODEX_HOME (`codex --help`: "-p Layer $CODEX_HOME/<name>.config.toml"), one program for all
    { { "id", "codex" }, { "name", "Codex" }, { "program", "Codex CLI" }, { "kind", "codex" }, { "settingsKey", "codex" },
      { "colour", { { "fill", "#794ec7" }, { "border", "#794ec7" }, { "text", "#ffffff" }, { "hover", "#865ed4" } } },
      { "account", { { "tells", "env" }, { "env", "CODEX_HOME" }, { "command", "none" }, { "commandHint", "" }, { "folderHint", "its CODEX_HOME (blank = ~/.codex)" }, { "blank", "keep" }, { "stored", "codexAccounts" }, { "label", "cx" } } },
      { "stripEnv", agy::secretEnv() } },
    // xAI's Grok Build: an account is its own GROK_HOME (its guide, 05-configuration: "Override config directory (default: ~/.grok)")
    { { "id", "grok" }, { "name", "Grok" }, { "program", "Grok Build" }, { "kind", "grok" }, { "settingsKey", "grok" },
      { "colour", { { "fill", "#097773" }, { "border", "#097773" }, { "text", "#ffffff" }, { "hover", "#168581" } } },
      { "account", { { "tells", "env" }, { "env", "GROK_HOME" }, { "command", "none" }, { "commandHint", "" }, { "folderHint", "its GROK_HOME (blank = ~/.grok)" }, { "blank", "keep" }, { "stored", "grokAccounts" }, { "label", "gk" } } },
      { "stripEnv", agy::secretEnv() } },
  });
  return reg;
}

json byId(const std::string& id) {
  for (const json& p : registry()) if (p["id"] == id) return p;
  return json();
}
json byKind(const std::string& kind) {
  const std::string k = kind == "cloud" ? std::string("claude") : kind;
  for (const json& p : registry()) if (p["kind"] == k) return p;
  return json();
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

json cleanStrip(const json& v, const json& fallback) {
  std::vector<std::string> names;
  if (v.is_string()) names = splitNames(v.get<std::string>());
  else if (v.is_array()) for (const json& n : v) names.push_back(js::toString(n));
  else if (fallback.is_array()) for (const json& n : fallback) names.push_back(js::toString(n));
  json clean = json::array();
  for (const std::string& n0 : names) { const std::string n = js::trim(n0); if (envNameOk(n) && std::find(clean.begin(), clean.end(), json(n)) == clean.end()) clean.push_back(n); }
  return clean;
}
json stripList(const json& settings, const std::string& id) {
  const json p = byId(id);
  if (p.is_null()) return json::array();
  const json& own = js::get(settings, js::str(p["settingsKey"]).c_str());
  return cleanStrip(own.is_object() ? js::get(own, "stripEnv") : json(), p["stripEnv"]);
}
EnvList stripEnv(const EnvList& env, const json& names, bool isWin) { return agy::stripEnv(env, names, isWin); }

EnvList accountEnv(const std::string& id, const EnvList& env, const json& acct, bool isWin) {
  const json p = byId(id);
  if (p.is_null()) return env;
  if (p["account"]["tells"] != "env") return agy::accountEnv(env, acct, isWin);
  // Codex, Grok: a row with no folder leaves the environment as the deck has it (account.blank "keep")
  if (p["account"]["blank"] == "keep" && !(acct.is_object() && js::truthy(js::get(acct, "dir")))) return env;
  const std::string var = js::str(p["account"]["env"]);
  EnvList out;
  for (const auto& kv : env) {
    std::string k = kv.first; if (isWin) for (char& c : k) c = (char)std::toupper((unsigned char)c);
    if (k != var) out.push_back(kv);
  }
  const std::string dir = acct.is_object() ? js::str(js::get(acct, "dir")) : std::string();
  if (!(acct.is_object() && js::truthy(js::get(acct, "standard"))) && !dir.empty()) out.push_back({ var, dir });   // (the standard folder: the variable left unset)
  return out;
}

json view(const json& offered) {
  json out = json::array();
  for (const json& p : registry()) {
    const json& on = js::get(offered, js::str(p["id"]).c_str());
    out.push_back({ { "id", p["id"] }, { "name", p["name"] }, { "program", p["program"] }, { "kind", p["kind"] }, { "colour", p["colour"] }, { "offered", on != json(false) },
      { "command", p["account"]["command"] }, { "commandHint", p["account"]["commandHint"] }, { "folderHint", p["account"]["folderHint"] } });
  }
  return out;
}

// `x || y` over two JSON values read as strings
static std::string firstOf(const json& a, const json& b) { return js::truthy(a) ? js::toString(a) : js::truthy(b) ? js::toString(b) : std::string(); }

static std::string orderKey(const json& r) {
  const std::string p = js::truthy(js::get(r, "provider")) ? js::toString(js::get(r, "provider")) : std::string("claude");
  return p + ":" + (js::truthy(js::get(r, "id")) ? js::toString(js::get(r, "id")) : std::string());
}
json ordered(const json& rows, const json& order) {
  std::vector<std::string> want;
  if (order.is_array()) for (const json& k : order) want.push_back(js::toString(k));
  std::vector<std::pair<size_t, json>> list;
  if (rows.is_array()) for (const json& r : rows) {
    size_t at = want.size(); const std::string k = orderKey(r);
    for (size_t i = 0; i < want.size(); i++) if (want[i] == k) { at = i; break; }
    list.emplace_back(at, r);
  }
  std::stable_sort(list.begin(), list.end(), [](const std::pair<size_t, json>& a, const std::pair<size_t, json>& b) { return a.first < b.first; });
  json out = json::array();
  for (const auto& kv : list) out.push_back(kv.second);
  return out;
}
// the providers whose rows are named by their id (a Claude row by a keyword)
static bool rowProvider(const json& p) { return p == json("gemini") || p == json("codex") || p == json("grok"); }
json orderFrom(const json& list, const std::function<std::string(const std::string&)>& claudeIdOf) {
  json out = json::array();
  if (list.is_array()) for (const json& r : list) {
    if (!r.is_object()) continue;
    const std::string provider = rowProvider(js::get(r, "provider")) ? js::get(r, "provider").get<std::string>() : std::string("claude");
    const std::string key = js::truthy(js::get(r, "key")) ? js::toString(js::get(r, "key")) : std::string();
    const std::string id = provider == "claude" && claudeIdOf ? claudeIdOf(key) : key;
    const json k = provider + ":" + id;
    if (!id.empty() && std::find(out.begin(), out.end(), k) == out.end()) out.push_back(k);
  }
  return out;
}

// lib/agy.js ACCOUNT_ID: /^[a-z0-9][a-z0-9-]{0,23}$/
static bool accountIdOk(const std::string& id) {
  if (id.empty() || id.size() > 24) return false;
  for (size_t i = 0; i < id.size(); i++) { const char c = id[i]; const bool an = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9'); if (!an && !(i > 0 && c == '-')) return false; }
  return true;
}
static std::string lowered(std::string s) { for (char& c : s) c = (char)std::tolower((unsigned char)c); return s; }
json cleanAccounts(const json& list) {
  json out = json::array();
  std::set<std::string> seen, where;
  if (!list.is_array()) return out;
  for (const json& a : list) {
    if (!a.is_object()) continue;
    const std::string id = lowered(js::trim(js::truthy(js::get(a, "id")) ? js::toString(js::get(a, "id")) : std::string()));
    if (!accountIdOk(id) || seen.count(id)) continue;
    const std::string home = js::trim(js::truthy(js::get(a, "home")) ? js::toString(js::get(a, "home")) : std::string());
    if (where.count(lowered(home))) continue;            // the same folder twice: one row
    seen.insert(id); where.insert(lowered(home));
    std::string label = js::sliceUnits(js::trim(js::truthy(js::get(a, "label")) ? js::toString(js::get(a, "label")) : std::string()), 8);
    if (label.empty()) label = id.substr(0, 8);
    out.push_back({ { "id", id }, { "label", label }, { "home", home } });
  }
  return out;
}
json agentAccounts(const json& settings, const std::string& id) {
  const json p = byId(id);
  if (p.is_null() || js::str(p["account"]["stored"]).empty()) return json::array();
  const json& list = js::get(settings, js::str(p["account"]["stored"]).c_str());
  if (list.is_array()) return cleanAccounts(list);
  const json& own = js::get(settings, js::str(p["settingsKey"]).c_str());
  const json& lj = own.is_object() ? js::get(own, "label") : json();
  std::string label = js::sliceUnits(js::trim(js::truthy(lj) ? js::toString(lj) : std::string()), 8);
  if (label.empty()) label = js::str(p["account"]["label"]);
  return json::array({ { { "id", id }, { "label", label }, { "home", "" } } });
}

json allAccounts(const json& claude, bool geminiOffered, const json& geminiAccounts, const json& order, const json& agents) {
  json out = json::array();
  if (claude.is_array()) for (const json& a : claude) {
    out.push_back({ { "provider", "claude" }, { "id", js::get(a, "id") }, { "label", js::truthy(js::get(a, "label")) ? js::get(a, "label") : js::get(a, "id") },
      { "title", "New Claude session in " + firstOf(js::get(a, "email"), js::get(a, "id")) } });
  }
  if (geminiOffered && geminiAccounts.is_array()) for (const json& a : geminiAccounts) {
    const std::string lab = firstOf(js::get(a, "label"), js::get(a, "id"));
    out.push_back({ { "provider", "gemini" }, { "id", js::get(a, "id") }, { "label", js::truthy(js::get(a, "label")) ? js::get(a, "label") : js::get(a, "id") },
      { "title", "New Gemini session (agy) in " + lab } });
  }
  for (const char* k : { "codex", "grok" }) {
    const json& x = js::get(agents, k);
    if (!js::truthy(js::get(x, "offered"))) continue;
    const json& list = js::get(x, "accounts");
    if (list.is_array()) for (const json& a : list) {
      const std::string lab = firstOf(js::get(a, "label"), js::get(a, "id"));
      out.push_back({ { "provider", k }, { "id", js::get(a, "id") }, { "label", js::truthy(js::get(a, "label")) ? js::get(a, "label") : js::get(a, "id") },
        { "title", "New " + js::str(byId(k)["name"]) + " session in " + lab } });
    }
  }
  return ordered(out, order);
}

json accountRows(const json& claudeRows, const json& aliases, const json& gemini, const json& order, const json& agents) {
  json out = json::array();
  if (claudeRows.is_array()) for (const json& r : claudeRows) {
    std::string command;
    const json& kws = js::get(r, "keywords");
    if (kws.is_array()) for (const json& k : kws) { if (!command.empty()) command += ", "; command += js::toString(k); }
    const json& email = js::get(r, "email");
    const json& own = js::get(aliases, ("id:" + js::toString(js::get(r, "id"))).c_str());   // the row's own label, else its sign-in's
    const json& lab = js::truthy(own) ? own : js::truthy(email) ? js::get(aliases, js::toString(email).c_str()) : js::get(aliases, js::toString(js::get(r, "id")).c_str());
    out.push_back({ { "provider", "claude" }, { "id", js::truthy(js::get(r, "id")) ? js::get(r, "id") : json() }, { "command", command }, { "dir", js::truthy(js::get(r, "dir")) ? js::get(r, "dir") : json("") },
      { "label", js::truthy(lab) ? lab : json("") }, { "who", js::truthy(email) ? email : json() }, { "fixed", false } });
  }
  if (gemini.is_object() && js::truthy(js::get(gemini, "found"))) {
    const json& accts = js::get(gemini, "accounts");
    if (accts.is_array()) for (const json& a : accts) {
      out.push_back({ { "provider", "gemini" }, { "id", js::get(a, "id") }, { "command", js::truthy(js::get(a, "exe")) ? js::get(a, "exe") : json("") }, { "dir", js::truthy(js::get(a, "home")) ? js::get(a, "home") : json("") },
        { "label", js::truthy(js::get(a, "label")) ? js::get(a, "label") : js::get(a, "id") }, { "who", nullptr }, { "fixed", false } });
    }
  }
  for (const char* k : { "codex", "grok" }) {
    const json& x = js::get(agents, k);
    if (!x.is_object() || !js::truthy(js::get(x, "found"))) continue;
    const json& list = js::get(x, "accounts");
    if (list.is_array()) for (const json& a : list)
      out.push_back({ { "provider", k }, { "id", js::get(a, "id") }, { "command", "" }, { "dir", js::truthy(js::get(a, "home")) ? js::get(a, "home") : json("") },
        { "label", js::truthy(js::get(a, "label")) ? js::get(a, "label") : js::get(a, "id") }, { "who", nullptr }, { "fixed", false } });
  }
  return ordered(out, order);
}

// ---------------------------------------------------------------- who is signed in (Settings > Accounts, 2026-12-22)
// the user: "I have signed in and none of them reflect that, how does the deck determine that". It did not: only a Claude
// row named its sign-in (from the profile file in its folder). Codex, Grok and agy name the account only inside their
// sign-in file, beside the tokens: this reads the NAME out of such a file's text and nothing else - an entry whose key
// says email, or the email claim of an id token (a JWT: three parts, the middle one base64 of JSON). The formats are the
// programs' own and may change: a text that names nobody gives "", and the row then says only that a sign-in is there.
static bool emailLike(const std::string& s) {
  const size_t at = s.find('@');
  return at != std::string::npos && at > 0 && s.size() <= 254 && s.find('.', at) != std::string::npos && s.find_first_of(" \t\r\n\"<>") == std::string::npos;
}
static std::string jwtEmail(const std::string& t) {
  const size_t a = t.find('.'), b = a == std::string::npos ? a : t.find('.', a + 1);
  if (b == std::string::npos || t.find('.', b + 1) != std::string::npos || b - a < 8 || t.size() > 16384) return std::string();
  const json p = json::parse(unbase64(t.substr(a + 1, b - a - 1)), nullptr, false);
  if (!p.is_object()) return std::string();
  const json& e = js::get(p, "email");
  return e.is_string() && emailLike(e.get<std::string>()) ? e.get<std::string>() : std::string();
}
static std::string nameIn(const json& v, int depth) {
  if (depth > 5) return std::string();
  if (v.is_object()) {
    for (auto it = v.begin(); it != v.end(); ++it)
      if (it.value().is_string() && lowerAscii(it.key()).find("email") != std::string::npos && emailLike(it.value().get<std::string>())) return it.value().get<std::string>();
    for (auto it = v.begin(); it != v.end(); ++it)
      if (it.value().is_string() && it.value().get<std::string>().size() > 40) { const std::string e = jwtEmail(it.value().get<std::string>()); if (!e.empty()) return e; }
    for (auto it = v.begin(); it != v.end(); ++it)
      if (it.value().is_structured()) { const std::string e = nameIn(it.value(), depth + 1); if (!e.empty()) return e; }
  } else if (v.is_array()) {
    for (const json& x : v) if (x.is_structured()) { const std::string e = nameIn(x, depth + 1); if (!e.empty()) return e; }
  }
  return std::string();
}
std::string signInName(const std::string& text) {
  const std::string t = js::trim(text);
  if (t.empty() || t.size() > (1u << 20)) return std::string();
  const json j = json::parse(t, nullptr, false);
  return j.is_discarded() ? jwtEmail(t) : nameIn(j, 0);
}

// String(x || '').trim()
static std::string trimmed(const json& v) { return js::trim(js::truthy(v) ? js::toString(v) : std::string()); }
json splitRows(const json& rows, bool hasGemini, bool hasCodex, bool hasGrok) {
  json claude = json::array(), accounts = json::array(), order = json::array();
  json agents = { { "codex", json::array() }, { "grok", json::array() } };
  bool seenGemini = false, seenCodex = false, seenGrok = false;
  if (rows.is_array()) for (const json& r : rows) {
    if (!r.is_object()) continue;
    const std::string provider = js::truthy(js::get(r, "provider")) ? js::toString(js::get(r, "provider")) : std::string("claude");
    const std::string lab = trimmed(js::get(r, "label")), command = trimmed(js::get(r, "command")), dir = trimmed(js::get(r, "dir"));
    const json& rid = js::get(r, "id");
    if (provider == "claude") {
      claude.push_back({ { "keywords", command }, { "dir", dir }, { "label", lab }, { "id", js::truthy(rid) ? rid : json() } });
      const std::vector<std::string> kws = splitNames(command);          // command.split(/[\s,]+/).filter(Boolean)[0]
      for (const std::string& k : kws) if (!k.empty()) { order.push_back({ { "provider", "claude" }, { "key", k } }); break; }
      continue;
    }
    if (provider == "codex" || provider == "grok") {
      (provider == "codex" ? seenCodex : seenGrok) = true;
      const std::string base = agy::idFrom(js::truthy(rid) ? js::toString(rid) : lab);
      if (base.empty()) continue;
      json& list = agents[provider];
      std::string id = base;
      auto taken = [&](const std::string& x) { for (const json& a : list) if (a["id"] == x) return true; return false; };
      for (int n = 2; taken(id); n++) id = base.substr(0, 21) + "-" + std::to_string(n);
      list.push_back({ { "id", id }, { "label", lab.empty() ? id.substr(0, 8) : lab }, { "home", dir } });
      order.push_back({ { "provider", provider }, { "key", id } });
      continue;
    }
    if (provider != "gemini") continue;
    seenGemini = true;
    const std::string base = agy::idFrom(js::truthy(rid) ? js::toString(rid) : lab);
    if (base.empty()) continue;
    std::string id = base;
    auto taken = [&](const std::string& x) { for (const json& a : accounts) if (a["id"] == x) return true; return false; };
    for (int n = 2; taken(id); n++) id = base.substr(0, 21) + "-" + std::to_string(n);
    accounts.push_back({ { "id", id }, { "label", lab.empty() ? id.substr(0, 8) : lab }, { "exe", command }, { "home", dir } });
    order.push_back({ { "provider", "gemini" }, { "key", id } });
  }
  json out = { { "claude", claude } };
  out["gemini"] = seenGemini || hasGemini ? json{ { "accounts", accounts }, { "listed", true } } : json();
  out["codex"] = seenCodex || hasCodex ? agents["codex"] : json();
  out["grok"] = seenGrok || hasGrok ? agents["grok"] : json();
  out["order"] = order;
  return out;
}

}}}  // namespace deck::core::providers
