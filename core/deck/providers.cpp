// core/deck/providers.cpp - lib/providers.js, ported (see providers.hpp).
#include "providers.hpp"
#include "agy.hpp"
#include "util.hpp"
#include "../session/jsutil.hpp"
#include <algorithm>
#include <cctype>

namespace deck { namespace core { namespace providers {

namespace js = deck::session::js;

const json& registry() {
  static const json reg = json::array({
    { { "id", "claude" }, { "name", "Claude" }, { "program", "Claude Code" }, { "kind", "claude" }, { "settingsKey", "claude" },
      { "colour", { { "fill", "#b85c3c" }, { "border", "#b85c3c" }, { "text", "#ffffff" }, { "hover", "#c96d4c" } } },
      { "account", { { "tells", "env" }, { "env", "CLAUDE_CONFIG_DIR" }, { "command", "keywords" }, { "commandHint", "keyword(s)" }, { "folderHint", "~/.claude-name" } } },
      { "stripEnv", json::array() } },
    { { "id", "gemini" }, { "name", "Gemini" }, { "program", "agy" }, { "kind", "agy" }, { "settingsKey", "agy" },
      { "colour", { { "fill", "#2b5bb5" }, { "border", "#2b5bb5" }, { "text", "#ffffff" }, { "hover", "#3a6bc7" } } },
      { "account", { { "tells", "home" }, { "env", "" }, { "command", "exe" }, { "commandHint", "its agy (blank = the one found)" }, { "folderHint", "its home folder (blank = yours)" } } },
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
json orderFrom(const json& list, const std::function<std::string(const std::string&)>& claudeIdOf) {
  json out = json::array();
  if (list.is_array()) for (const json& r : list) {
    if (!r.is_object()) continue;
    const std::string provider = js::get(r, "provider") == json("gemini") ? "gemini" : "claude";
    const std::string key = js::truthy(js::get(r, "key")) ? js::toString(js::get(r, "key")) : std::string();
    const std::string id = provider == "claude" && claudeIdOf ? claudeIdOf(key) : key;
    const json k = provider + ":" + id;
    if (!id.empty() && std::find(out.begin(), out.end(), k) == out.end()) out.push_back(k);
  }
  return out;
}

json allAccounts(const json& claude, bool geminiOffered, const json& geminiAccounts, const json& order) {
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
  return ordered(out, order);
}

json accountRows(const json& claudeRows, const json& aliases, const json& gemini, const json& order) {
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
  return ordered(out, order);
}

// String(x || '').trim()
static std::string trimmed(const json& v) { return js::trim(js::truthy(v) ? js::toString(v) : std::string()); }
json splitRows(const json& rows, bool hasGemini) {
  json claude = json::array(), accounts = json::array(), order = json::array();
  bool seenGemini = false;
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
  out["order"] = order;
  return out;
}

}}}  // namespace deck::core::providers
