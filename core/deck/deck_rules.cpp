// core/deck/deck_rules.cpp - what each account sees is rules, not rank, on Deck::Impl (accountrules.hpp holds the rules
// themselves; main.js has the same functions under the same names). 2026-12-08: "an elegant way of handling what
// should be hidden from each other, rather than main has all the things"; his answer to ask r28 Q1: "Build it with
// feature rules editable too".
//
// The table is settings.accountRules, the labels settings.accountLabels. Everything is shared unless a rule hides it:
//   variable  left out of the environment a session of that account starts with (ruleEnv: every launch goes through it)
//   folder    not handed to a session of that account (a Gemini tile's --add-dir)
//   feature   links (connectTiles refuses), send (the views leave its tiles out of "Send to several"), elsewhere and
//             past (its sessions are not listed), usage (its usage is not read or shown)
// What an earlier deck kept - Settings > Providers' two lists - became the table's first rows at the first start
// (rulesFirstStart), and the table keeps writing the two lists back (rulesSaved), so an earlier release and a view of one
// read and write the same names.
#include "deck_impl.hpp"

namespace deck { namespace core {

using D = Deck::Impl;
namespace R = accountrules;

json D::accountRules() const { const json& r = js::get(settings, "accountRules"); return r.is_array() ? r : json::array(); }
R::Acct D::ruleAcct(const std::string& provider, const std::string& id) const { return R::accountOf(provider, id, js::get(settings, "accountLabels")); }
// every account there is, for a selector typed as "account vv": [{ provider, id }]
json D::ruleAccounts() const {
  json out = json::array();
  for (const Account& a : accounts) out.push_back({ { "provider", "claude" }, { "id", a.id } });
  for (const json& g : agy::accountsView(js::get(settings, "agy"))) out.push_back({ { "provider", "gemini" }, { "id", g["id"] } });
  // Codex and Grok accounts (2026-12-17): `provider:codex`, `account:codex:<id>` reach them like any other
  // (where the program is found here, as their rows in Settings > Accounts)
  if (!codexExePath.empty()) for (const json& a : agentAccounts("codex")) out.push_back({ { "provider", "codex" }, { "id", a["id"] } });
  if (!grokExePath.empty()) for (const json& a : agentAccounts("grok")) out.push_back({ { "provider", "grok" }, { "id", a["id"] } });
  return out;
}
// the environment a session of that account starts with: `env` less the variables a rule hides from it
EnvList D::ruleEnv(const std::string& provider, const std::string& id, const EnvList& env) const {
  return R::envFor(accountRules(), ruleAcct(provider, id), env, sm.env->os() == "win32");
}
// ...and their names (for a launch that takes the list)
json D::ruleHidden(const std::string& provider, const std::string& id, const EnvList& env) const {
  std::vector<std::string> names; for (const auto& kv : env) names.push_back(kv.first);
  return json(R::hiddenVariables(accountRules(), ruleAcct(provider, id), names, sm.env->os() == "win32"));
}
bool D::ruleFolderHidden(const std::string& provider, const std::string& id, const std::string& folder) const {
  return R::folderRule(accountRules(), ruleAcct(provider, id), folder, sm.env->os() == "win32") >= 0;
}
// a tile's account as the rules see it (a Claude tile under any keyword of its account: the account's id)
static void tileAccount(const D& d, const Tile& t, std::string& provider, std::string& id) {
  if (t.s.kind == "agy") { provider = "gemini"; id = t.agyAccount; return; }
  if (t.s.kind == "codex" || t.s.kind == "grok") { provider = t.s.kind; id = t.agentAccount; return; }   // (2026-12-17)
  provider = "claude";
  const Account* a = d.acctById(t.s.account);
  id = a ? a->id : (t.s.account ? *t.s.account : std::string());
}
// is this feature hidden from the tile's account?  -> the rule's place in the table, or -1 (a terminal has no account)
int D::featureRuleOf(const Tile& t, const char* feature) const {
  if (t.s.kind != "claude" && t.s.kind != "cloud" && t.s.kind != "agy" && t.s.kind != "codex" && t.s.kind != "grok") return -1;
  std::string provider, id; tileAccount(*this, t, provider, id);
  return R::featureRule(accountRules(), ruleAcct(provider, id), feature);
}
// "" when the feature is the tile's to use, else why not, naming the rule
std::string D::featureRefusal(const Tile& t, const char* feature) const {
  const int i = featureRuleOf(t, feature);
  if (i < 0) return std::string();
  const json rules = accountRules();
  const std::string note = js::str(js::get(rules[(size_t)i], "note"));
  return "an account rule hides this from its account (rule " + std::to_string(i + 1) + ": " + R::ruleWords(rules[(size_t)i]) + (note.empty() ? std::string() : "; " + note) + ")";
}
// the features hidden from the tile's account: ["links", "send"] (the views dim what they cannot offer)
json D::hiddenFeatures(const Tile& t) const {
  json out = json::array();
  if (accountRules().empty()) return out;
  for (const json& f : R::features()) if (featureRuleOf(t, js::str(f["id"]).c_str()) >= 0) out.push_back(f["id"]);
  return out;
}
// the Claude accounts a feature is NOT hidden from (the lists and the polls go over these)
std::vector<Account> D::accountsFor(const char* feature) const {
  const json rules = accountRules();
  if (rules.empty()) return accounts;
  std::vector<Account> out;
  for (const Account& a : accounts) if (R::featureRule(rules, ruleAcct("claude", a.id), feature) < 0) out.push_back(a);
  return out;
}
// Settings' "why" view, one per account: { "<provider>:<id>": { key, labels, hidden: [...], shared } }
json D::accountsWhy() const {
  const json rules = accountRules();
  const bool win = sm.env->os() == "win32";
  std::vector<std::string> names; for (const auto& kv : baseEnv(sm.env->environment())) names.push_back(kv.first);
  json out = json::object();
  for (const json& a : ruleAccounts()) {
    const R::Acct acct = ruleAcct(js::str(a["provider"]), js::str(a["id"]));
    out[R::accountKey(acct)] = R::why(rules, acct, names, win);
  }
  return out;
}

// The table at a start. The first start of a deck with it (settings.rulesMade unset): what an earlier deck kept in its
// two lists becomes the table's first rows - "hidden from provider gemini" for each name of Gemini's list, the same for
// Claude's (none by default). Nothing behaves differently on that day. A later start: this deck always writes the two
// lists back from the table (rulesSaved), so a list that says something else was changed by an EARLIER release run in
// between, and the table's rows for that list follow it. In memory; the file takes it at the next save of any setting
// (the rows come out the same at every start until then).
void D::rulesFirstStart() {
  const json lists = { { "claude", providers::stripList(settings, "claude") }, { "gemini", agy::settingsOf(js::get(settings, "agy"))["stripEnv"] } };
  if (js::get(settings, "rulesMade") == json(true)) {
    json rules = accountRules();
    const json mine = accountrules::toLists(rules);
    for (const char* p : { "claude", "gemini" }) if (mine[p] != lists[p]) {
      rules = accountrules::withList(rules, p, lists[p]);
      logEvent("accounts", std::string("the account rules follow the list an earlier release changed (the variables kept out of ") + (std::string(p) == "gemini" ? "Gemini" : "Claude") + " sessions: " + std::to_string(lists[p].size()) + " name(s))");
    }
    settings["accountRules"] = rules;
    return;
  }
  const bool kept = lists["gemini"] != json(agy::secretEnv()) || !lists["claude"].empty();      // (a settings file always has them: the defaults are not a choice somebody made)
  json rules = R::fromLists(lists);
  for (const json& r : R::cleanRules(js::get(settings, "accountRules"), ruleAccounts())) rules.push_back(r);
  settings["accountRules"] = rules;
  settings["accountLabels"] = R::cleanLabelMap(js::get(settings, "accountLabels"));
  settings["rulesMade"] = true;
  if (!rules.empty()) logEvent("accounts", "the account rules table starts with " + std::to_string(rules.size()) + (kept ? " row(s) from the lists an earlier deck kept (the variables kept out of Gemini and Claude sessions): the same names are hidden, from the same accounts" : " row(s), the variables kept out of Gemini sessions by default"));
}
// A Settings save, after the settings themselves were merged (`s`: what the view sent). The table and the labels when
// it sent them; a view of an EARLIER build sends its two lists instead, and the rows of that list follow. Then the two
// lists are written back from the table, so both always say the same.
void D::rulesSaved(const json& s) {
  if (!s.is_object()) return;
  const json accts = ruleAccounts();
  const json before = json::array({ accountRules(), js::get(settings, "accountLabels").is_object() ? settings["accountLabels"] : json::object() });
  json rules = accountRules();
  if (js::get(s, "accountRules").is_array()) rules = R::cleanRules(s["accountRules"], accts);
  else {
    if (js::get(s, "agy").is_object() && s["agy"].contains("stripEnv")) rules = R::withList(rules, "gemini", agy::settingsOf(js::get(settings, "agy"))["stripEnv"]);
    if (js::get(s, "claude").is_object() && s["claude"].contains("stripEnv")) rules = R::withList(rules, "claude", providers::stripList(settings, "claude"));
  }
  settings["accountRules"] = rules; settings["rulesMade"] = true;
  // the labels of the accounts the view showed (an emptied box removes them); an account it had no row for - a Gemini
  // account on a PC without agy, one not listed here - keeps its own
  if (js::get(s, "accountLabels").is_object()) {
    json next = R::cleanLabelMap(s["accountLabels"]);
    const json old = R::cleanLabelMap(js::get(settings, "accountLabels"));
    for (auto it = old.begin(); it != old.end(); ++it) if (!s["accountLabels"].contains(it.key())) next[it.key()] = it.value();
    settings["accountLabels"] = next;
  }
  const json lists = R::toLists(rules);
  { json a = js::get(settings, "agy").is_object() ? settings["agy"] : json::object(); a["stripEnv"] = lists["gemini"]; settings["agy"] = a; }
  settings["claude"] = { { "stripEnv", lists["claude"] } };
  // the table or a label changed: Gemini's usage poll is made again (its environment is made once), by the rules as they
  // are now. The Claude usage poll asks accountsFor("usage") at every round.
  const json after = json::array({ accountRules(), js::get(settings, "accountLabels").is_object() ? settings["accountLabels"] : json::object() });
  if (after != before && agyPoll.made) { if (agyPoll.timer) clearTimer(agyPoll.timer); agyPoll = AgyPoll(); agyPoll.gen++; syncAgyUsage(); }
}

}}  // namespace deck::core
