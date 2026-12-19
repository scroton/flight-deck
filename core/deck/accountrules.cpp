// core/deck/accountrules.cpp - lib/accountrules.js, ported (see accountrules.hpp).
#include "accountrules.hpp"
#include "agy.hpp"
#include "../session/jsutil.hpp"
#include <algorithm>

namespace deck { namespace core { namespace accountrules {

namespace js = deck::session::js;

const json& features() {
  static const json f = json::array({
    { { "id", "links" }, { "name", "Links between tiles" }, { "hidden", "its tiles cannot be connected with another session" } },
    { { "id", "send" }, { "name", "Send to several" }, { "hidden", "its tiles are left out of \"Send to several sessions\"" } },
    { { "id", "elsewhere" }, { "name", "Its sessions outside the deck" }, { "hidden", "its sessions that run outside the deck are not listed under Elsewhere" } },
    { { "id", "past" }, { "name", "Past sessions" }, { "hidden", "its past sessions are not listed" } },
    { { "id", "usage" }, { "name", "Usage bars" }, { "hidden", "its usage is not read or shown" } },
  });
  return f;
}
static bool isFeature(const std::string& id) { for (const json& f : features()) if (f["id"] == id) return true; return false; }
static std::string featureName(const std::string& id) { for (const json& f : features()) if (f["id"] == id) return f["name"].get<std::string>(); return id; }

// String(v == null ? '' : v)
static std::string text(const json& v) { return v.is_null() ? std::string() : v.is_string() ? v.get<std::string>() : js::toString(v); }
static std::string lowerA(std::string s) { for (char& c : s) if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a'); return s; }
static std::string upperA(std::string s) { for (char& c : s) if (c >= 'a' && c <= 'z') c = (char)(c - 'a' + 'A'); return s; }
static bool contains(const json& list, const std::string& v) { for (const json& x : list) if (x.is_string() && x.get<std::string>() == v) return true; return false; }

// lowerAscii(String(v).trim()).replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 24).replace(/-+$/, '')
std::string cleanWord(const json& v) { return agy::idFrom(js::trim(text(v))); }

// String.split(/[\s,]+/)
static std::vector<std::string> splitBlanks(const std::string& s) {
  std::vector<std::string> out; std::string cur; bool inSep = false;
  for (size_t i = 0; i < s.size();) {
    size_t j = i; const uint32_t cp = js::nextCodePoint(s, j);
    if (cp == ',' || js::isSpace(cp)) { if (!inSep) { out.push_back(cur); cur.clear(); } inSep = true; }
    else { cur.append(s, i, j - i); inSep = false; }
    i = j;
  }
  out.push_back(cur);
  return out;
}
json cleanLabels(const json& v) {
  json out = json::array();
  std::vector<json> list;
  if (v.is_string()) for (const std::string& x : splitBlanks(v.get<std::string>())) list.push_back(x);
  else if (v.is_array()) for (const json& x : v) list.push_back(x);
  for (const json& x : list) { const std::string w = cleanWord(x); if (!w.empty() && !contains(out, w)) out.push_back(w); }
  if (out.size() > 12) out.erase(out.begin() + 12, out.end());
  return out;
}
json cleanLabelMap(const json& m) {
  json out = json::object();
  if (!m.is_object()) return out;
  for (auto it = m.begin(); it != m.end(); ++it) {
    const std::string key = js::trim(it.key());
    // /^[a-z]+:.+$/
    size_t i = 0; while (i < key.size() && key[i] >= 'a' && key[i] <= 'z') i++;
    if (i == 0 || i >= key.size() || key[i] != ':' || i + 1 >= key.size() || key.find('\n') != std::string::npos || key.find('\r') != std::string::npos) continue;
    const json l = cleanLabels(it.value());
    if (!l.empty()) out[key] = l;
  }
  return out;
}
static bool idOk(const std::string& s) {                  // /^[A-Za-z0-9_-]{1,64}$/
  if (s.empty() || s.size() > 64) return false;
  for (char c : s) if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_' || c == '-')) return false;
  return true;
}
std::string cleanSelector(const json& v, const json& accounts) {
  // String(v).trim().replace(/[ \t]+/g, ' ')
  std::string raw; { const std::string t = js::trim(text(v)); bool sp = false; for (char c : t) { if (c == ' ' || c == '\t') { if (!sp) raw += ' '; sp = true; } else { raw += c; sp = false; } } }
  const std::string s = lowerA(raw);
  if (s.empty()) return std::string();
  if (s == "all" || s == "everyone" || s == "*") return "all";
  // /^(provider|label|account)[ :](.+)$/ (`.` takes no line end)
  std::string what;
  for (const char* w : { "provider", "label", "account" }) { const size_t n = std::char_traits<char>::length(w); if (s.compare(0, n, w) == 0 && s.size() > n + 1 && (s[n] == ' ' || s[n] == ':')) { what = w; break; } }
  if (what.empty() || s.find('\n') != std::string::npos || s.find('\r') != std::string::npos) { const std::string w = cleanWord(s); return w.empty() ? std::string() : "label:" + w; }
  const std::string tail = s.substr(what.size() + 1);
  if (what == "provider") { const std::string w = cleanWord(tail); return w.empty() ? std::string() : "provider:" + w; }
  if (what == "label") { const std::string w = cleanWord(tail); return w.empty() ? std::string() : "label:" + w; }
  const std::string rest = js::trim(raw.substr(8));       // (an account's id keeps its case)
  // /^([A-Za-z]+)[: ](.+)$/
  { size_t i = 0; while (i < rest.size() && ((rest[i] >= 'A' && rest[i] <= 'Z') || (rest[i] >= 'a' && rest[i] <= 'z'))) i++;
    if (i > 0 && i + 1 < rest.size() && (rest[i] == ':' || rest[i] == ' ')) { const std::string id = js::trim(rest.substr(i + 1)); if (idOk(id)) return "account:" + lowerA(rest.substr(0, i)) + ":" + id; } }
  if (!idOk(rest)) return std::string();
  const json* hit = nullptr; int hits = 0;
  if (accounts.is_array()) for (const json& x : accounts) if (x.is_object() && lowerA(text(js::get(x, "id"))) == lowerA(rest)) { hit = &x; hits++; }
  return hits == 1 ? "account:" + text(js::get(*hit, "provider")) + ":" + text(js::get(*hit, "id")) : "account:claude:" + rest;
}
json cleanWho(const json& v, const json& accounts) {
  std::vector<json> list;
  if (v.is_string()) {                                    // split(/[,;\n]+/)
    const std::string s = v.get<std::string>(); std::string cur; bool inSep = false;
    for (char c : s) { if (c == ',' || c == ';' || c == '\n') { if (!inSep) { list.push_back(cur); cur.clear(); } inSep = true; } else { cur += c; inSep = false; } }
    list.push_back(cur);
  } else if (v.is_array()) for (const json& x : v) list.push_back(x);
  json out = json::array();
  for (const json& x : list) { const std::string s = cleanSelector(x, accounts); if (!s.empty() && !contains(out, s)) out.push_back(s); }
  if (out.size() > 24) out.erase(out.begin() + 24, out.end());
  return out;
}
static bool varName(const std::string& n) {               // /^[A-Za-z_*][A-Za-z0-9_*]{0,79}$/, and not only stars
  if (n.empty() || n.size() > 80) return false;
  bool onlyStars = true;
  for (size_t i = 0; i < n.size(); i++) {
    const char c = n[i];
    const bool alpha = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_' || c == '*';
    if (!(alpha || (i > 0 && c >= '0' && c <= '9'))) return false;
    if (c != '*') onlyStars = false;
  }
  return !onlyStars;
}
static bool plainName(const std::string& n) {             // /^[A-Za-z_][A-Za-z0-9_]*$/
  if (n.empty()) return false;
  for (size_t i = 0; i < n.size(); i++) { const char c = n[i]; const bool alpha = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_'; if (!(alpha || (i > 0 && c >= '0' && c <= '9'))) return false; }
  return true;
}
json cleanRule(const json& r, const json& accounts) {
  if (!r.is_object()) return json();
  const json& k = js::get(r, "kind");
  if (!(k == "variable" || k == "folder" || k == "feature")) return json();
  const std::string kind = k.get<std::string>();
  std::string name = js::trim(text(js::get(r, "name")));
  if (kind == "variable") { if (!varName(name)) return json(); }
  else if (kind == "feature") { name = lowerA(name); if (!isFeature(name)) return json(); }
  else { name = js::sliceUnits(name, 400); if (name.empty()) return json(); }
  const json who = cleanWho(js::get(r, "who"), accounts);
  if (who.empty()) return json();
  // String(note).replace(/[\r\n\t]+/g, ' ').trim().slice(0, 200)
  std::string note; { const std::string t = text(js::get(r, "note")); bool run = false; for (char c : t) { if (c == '\r' || c == '\n' || c == '\t') { if (!run) note += ' '; run = true; } else { note += c; run = false; } } }
  note = js::sliceUnits(js::trim(note), 200);
  return { { "kind", kind }, { "name", name }, { "way", js::get(r, "way") == "keep" ? "keep" : "hide" }, { "who", who }, { "note", note } };
}
json cleanRules(const json& list, const json& accounts) {
  json out = json::array();
  if (list.is_array()) for (const json& r : list) { const json c = cleanRule(r, accounts); if (!c.is_null()) out.push_back(c); }
  if (out.size() > 200) out.erase(out.begin() + 200, out.end());
  return out;
}

std::string accountKey(const Acct& a) { return (a.provider.empty() ? std::string("claude") : a.provider) + ":" + a.id; }
Acct accountOf(const std::string& provider, const std::string& id, const json& labelMap) {
  Acct a; a.provider = provider; a.id = id;
  const json& l = js::get(labelMap, (provider + ":" + id).c_str());
  if (l.is_array()) for (const json& w : l) if (w.is_string()) a.labels.push_back(w.get<std::string>());
  return a;
}
bool matches(const std::string& sel, const Acct& a) {
  if (sel == "all") return true;
  if (sel.compare(0, 9, "provider:") == 0) return sel.substr(9) == a.provider;
  if (sel.compare(0, 6, "label:") == 0) { const std::string w = sel.substr(6); return std::find(a.labels.begin(), a.labels.end(), w) != a.labels.end() || w == a.provider; }   // (the provider is a label too)
  if (sel.compare(0, 8, "account:") == 0) return sel.substr(8) == a.provider + ":" + a.id;
  return false;
}
bool hides(const json& rule, const Acct& a) {
  bool named = false;
  const json& who = js::get(rule, "who");
  if (who.is_array()) for (const json& s : who) if (s.is_string() && matches(s.get<std::string>(), a)) named = true;
  return js::get(rule, "way") == "keep" ? !named : named;
}
bool nameMatches(const std::string& pattern, const std::string& name, bool ci) {
  const std::string p = ci ? upperA(pattern) : pattern, n = ci ? upperA(name) : name;
  if (p.find('*') == std::string::npos) return p == n;
  std::vector<std::string> parts; { size_t i = 0; for (;;) { const size_t j = p.find('*', i); if (j == std::string::npos) { parts.push_back(p.substr(i)); break; } parts.push_back(p.substr(i, j - i)); i = j + 1; } }
  if (n.compare(0, parts[0].size(), parts[0]) != 0) return false;
  size_t at = parts[0].size();
  for (size_t i = 1; i + 1 < parts.size(); i++) { const size_t j = n.find(parts[i], at); if (j == std::string::npos) return false; at = j + parts[i].size(); }
  const std::string& last = parts.back();
  return n.size() - at >= last.size() && n.compare(n.size() - last.size(), last.size(), last) == 0;
}
bool isLaunchFact(const std::string& name, bool isWin) {
  // (CODEX_HOME, GROK_HOME: a Codex or Grok account's folder, 2026-12-17)
  static const char* const facts[] = { "CLAUDE_CONFIG_DIR", "CODEX_HOME", "GROK_HOME", "HOME", "USERPROFILE", "HOMEDRIVE", "HOMEPATH", "CLAUDE_CODE_FORCE_SESSION_PERSISTENCE", "CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG", "TERM_PROGRAM", "COLORTERM" };
  std::string n = name;
  if (isWin) for (char& c : n) if (c >= 'a' && c <= 'z') c = (char)(c - 'a' + 'A');
  for (const char* f : facts) if (n == f) return true;
  return false;
}
std::vector<std::string> hiddenVariables(const json& rules, const Acct& a, const std::vector<std::string>& names, bool isWin) {
  std::vector<const json*> rs;
  if (rules.is_array()) for (const json& r : rules) if (js::get(r, "kind") == "variable" && hides(r, a)) rs.push_back(&r);
  std::vector<std::string> out;
  for (const std::string& n : names) {
    if (isLaunchFact(n, isWin)) continue;
    for (const json* r : rs) if (nameMatches(text(js::get(*r, "name")), n, isWin)) { out.push_back(n); break; }
  }
  return out;
}
EnvList envFor(const json& rules, const Acct& a, const EnvList& env, bool isWin) {
  std::vector<std::string> names; for (const auto& kv : env) names.push_back(kv.first);
  const std::vector<std::string> gone = hiddenVariables(rules, a, names, isWin);
  EnvList out;
  for (const auto& kv : env) if (std::find(gone.begin(), gone.end(), kv.first) == gone.end()) out.push_back(kv);
  return out;
}
// String(p).replace(/[\\/]+/g, '/').replace(/\/+$/, ''), lower-cased (A-Z) on Windows
static std::string normFolder(const std::string& p, bool isWin) {
  std::string s; bool sep = false;
  for (char c : p) { if (c == '\\' || c == '/') { if (!sep) s += '/'; sep = true; } else { s += c; sep = false; } }
  while (!s.empty() && s.back() == '/') s.pop_back();
  return isWin ? lowerA(s) : s;
}
int folderRule(const json& rules, const Acct& a, const std::string& folder, bool isWin) {
  const std::string f = normFolder(folder, isWin);
  if (f.empty() || !rules.is_array()) return -1;
  for (size_t i = 0; i < rules.size(); i++) {
    const json& r = rules[i];
    if (js::get(r, "kind") != "folder" || !hides(r, a)) continue;
    const std::string base = normFolder(text(js::get(r, "name")), isWin);
    if (!base.empty() && (f == base || f.compare(0, base.size() + 1, base + "/") == 0)) return (int)i;
  }
  return -1;
}
int featureRule(const json& rules, const Acct& a, const std::string& feature) {
  if (rules.is_array()) for (size_t i = 0; i < rules.size(); i++) { const json& r = rules[i]; if (js::get(r, "kind") == "feature" && js::get(r, "name") == feature && hides(r, a)) return (int)i; }
  return -1;
}
std::string whoWords(const json& who) {
  std::string out;
  if (who.is_array()) for (const json& sj : who) {
    const std::string s = text(sj);
    std::string w;
    if (s == "all") w = "every account";
    else if (s.compare(0, 8, "account:") == 0) { std::string rest = s.substr(8); size_t i = 0; while (i < rest.size() && rest[i] >= 'a' && rest[i] <= 'z') i++; if (i > 0 && i < rest.size() && rest[i] == ':') rest = rest.substr(i + 1); w = "account " + rest; }
    else { w = s; const size_t c = w.find(':'); if (c != std::string::npos) w[c] = ' '; }
    if (!out.empty()) out += ", ";
    out += w;
  }
  return out;
}
std::string ruleWords(const json& r) {
  const std::string kind = text(js::get(r, "kind")), name = text(js::get(r, "name"));
  return (kind == "feature" ? "feature \"" + featureName(name) + "\"" : kind + " " + name) + ": " + (js::get(r, "way") == "keep" ? "kept to" : "hidden from") + " " + whoWords(js::get(r, "who"));
}
json why(const json& rules, const Acct& a, const std::vector<std::string>& names, bool isWin) {
  json hidden = json::array();
  if (rules.is_array()) for (size_t i = 0; i < rules.size(); i++) {
    const json& r = rules[i];
    if (!hides(r, a)) continue;
    json row = { { "kind", js::get(r, "kind") }, { "name", js::get(r, "name") }, { "rule", (int)i + 1 }, { "words", ruleWords(r) }, { "note", js::truthy(js::get(r, "note")) ? js::get(r, "note") : json("") } };
    if (js::get(r, "kind") == "variable") { json m = json::array(); for (const std::string& n : names) if (!isLaunchFact(n, isWin) && nameMatches(text(js::get(r, "name")), n, isWin)) m.push_back(n); row["matches"] = m; }
    hidden.push_back(row);
  }
  json labels = json::array({ a.provider }); for (const std::string& l : a.labels) labels.push_back(l);
  return { { "key", accountKey(a) }, { "labels", labels }, { "hidden", hidden }, { "shared", (int)names.size() - (int)hiddenVariables(rules, a, names, isWin).size() } };
}

json fromLists(const json& lists) {
  json out = json::array();
  for (const char* provider : { "claude", "gemini" }) {
    const json& l = js::get(lists, provider);
    if (!l.is_array()) continue;
    const std::string sel = std::string("provider:") + provider;
    for (const json& nj : l) {
      const std::string n = text(nj);
      if (!plainName(n)) continue;
      bool have = false; for (const json& r : out) if (r["name"] == n && r["who"][0] == sel) have = true;
      if (!have) out.push_back({ { "kind", "variable" }, { "name", n }, { "way", "hide" }, { "who", json::array({ sel }) }, { "note", "" } });
    }
  }
  return out;
}
bool isListRule(const json& r, const std::string& provider) {
  const json& who = js::get(r, "who");
  return js::get(r, "kind") == "variable" && js::get(r, "way") == "hide" && who.is_array() && who.size() == 1 && who[0] == "provider:" + provider && plainName(text(js::get(r, "name")));
}
json toLists(const json& rules) {
  json out = { { "claude", json::array() }, { "gemini", json::array() } };
  if (rules.is_array()) for (const json& r : rules) for (const char* p : { "claude", "gemini" }) if (isListRule(r, p) && !contains(out[p], text(js::get(r, "name")))) out[p].push_back(text(js::get(r, "name")));
  return out;
}
json withList(const json& rules, const std::string& provider, const json& names) {
  std::vector<std::string> want;
  if (names.is_array()) for (const json& nj : names) { const std::string n = text(nj); if (plainName(n) && std::find(want.begin(), want.end(), n) == want.end()) want.push_back(n); }
  json out = json::array();
  long long at = -1;
  std::vector<std::pair<std::string, json>> old;
  if (rules.is_array()) for (const json& r : rules) {
    if (isListRule(r, provider)) {
      if (at < 0) at = (long long)out.size();
      const std::string n = text(js::get(r, "name"));
      bool have = false; for (const auto& kv : old) if (kv.first == n) have = true;
      if (!have) old.emplace_back(n, r);
      continue;
    }
    out.push_back(r);
  }
  size_t pos = at < 0 ? out.size() : (size_t)at;
  for (const std::string& n : want) {
    json row = { { "kind", "variable" }, { "name", n }, { "way", "hide" }, { "who", json::array({ "provider:" + provider }) }, { "note", "" } };
    for (const auto& kv : old) if (kv.first == n) row = kv.second;
    out.insert(out.begin() + (long long)pos++, row);
  }
  return out;
}

}}}  // namespace deck::core::accountrules
