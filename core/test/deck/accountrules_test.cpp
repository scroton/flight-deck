// core/test/deck/accountrules_test.cpp - core/deck/accountrules.cpp against what the REAL lib/accountrules.js answered:
// core/test/fixtures/deck/accountrules.json, written by core/test/deck/gen-accountrules.js (regenerate after it changed).
// What each account sees is rules, not rank (2026-12-08). The deck around it (the launch environments, the
// features, Settings and its "why" view) is deck_scenarios.cpp "account rules".
#include "t.hpp"
#include "../../deck/accountrules.hpp"

void testAccountRules(const std::string& fixtures);

namespace {
using namespace deck::core;
std::string S(const json& v) { return v.is_string() ? v.get<std::string>() : std::string(); }
std::vector<std::string> strs(const json& a) { std::vector<std::string> o; for (const json& x : a) o.push_back(x.get<std::string>()); return o; }
}

void testAccountRules(const std::string& fixtures) {
  if (!want("accountrules")) return;
  namespace R = accountrules;
  const json f = loadFixture(fixtures, "accountrules");
  const json& accounts = f["accounts"];
  const json& rules = f["rules"];
  const json& labelMap = f["labelMap"];
  auto acctOf = [&](const std::string& key) { const size_t c = key.find(':'); return R::accountOf(key.substr(0, c), key.substr(c + 1), labelMap); };
  check("accountrules: the features a rule can hide are the JavaScript's", R::features() == f["features"], R::features().dump().substr(0, 200));
  int i = 0;
  for (const json& c : f["cleanWord"]) { const std::string got = R::cleanWord(c["in"]); check("accountrules cleanWord #" + std::to_string(i++), got == S(c["out"]), c["in"].dump() + " -> " + got); }
  i = 0;
  for (const json& c : f["cleanLabels"]) { const json got = R::cleanLabels(c["in"]); check("accountrules cleanLabels #" + std::to_string(i++), got == c["out"], c["in"].dump() + " -> " + got.dump()); }
  i = 0;
  for (const json& c : f["cleanLabelMap"]) { const json got = R::cleanLabelMap(c["in"]); check("accountrules cleanLabelMap #" + std::to_string(i++), got == c["out"], got.dump() + "  want " + c["out"].dump()); }
  i = 0;
  for (const json& c : f["cleanSelector"]) { const std::string got = R::cleanSelector(c["in"], accounts); check("accountrules cleanSelector #" + std::to_string(i++) + " " + c["in"].dump(), got == S(c["out"]), got + "  want " + S(c["out"])); }
  i = 0;
  for (const json& c : f["cleanWho"]) { const json got = R::cleanWho(c["in"], accounts); check("accountrules cleanWho #" + std::to_string(i++), got == c["out"], got.dump() + "  want " + c["out"].dump()); }
  i = 0;
  for (const json& c : f["cleanRule"]) { const json got = R::cleanRule(c["in"], accounts); check("accountrules cleanRule #" + std::to_string(i++), got == c["out"], c["in"].dump().substr(0, 120) + " -> " + got.dump().substr(0, 200) + "  want " + c["out"].dump().substr(0, 200)); }
  i = 0;
  for (const json& c : f["cleanRules"]) { const json got = R::cleanRules(c["in"], accounts); check("accountrules cleanRules #" + std::to_string(i++), got == c["out"], got.dump().substr(0, 300)); }
  for (size_t k = 0; k < rules.size(); k++) check("accountrules ruleWords #" + std::to_string(k), R::ruleWords(rules[k]) == S(f["ruleWords"][k]), R::ruleWords(rules[k]));
  i = 0;
  for (const json& c : f["whoWords"]) { const std::string got = R::whoWords(c["who"]); check("accountrules whoWords #" + std::to_string(i++), got == S(c["out"]), got); }
  i = 0;
  for (const json& c : f["accountOf"]) {
    const R::Acct a = R::accountOf(S(c["provider"]), S(c["id"]), labelMap);
    check("accountrules accountOf #" + std::to_string(i++), json(a.labels) == c["labels"] && R::accountKey(a) == S(c["key"]), json(a.labels).dump() + " " + R::accountKey(a));
  }
  i = 0;
  for (const json& c : f["matches"]) { const bool got = R::matches(S(c["sel"]), acctOf(S(c["acct"]))); check("accountrules matches #" + std::to_string(i++) + " " + S(c["sel"]) + " / " + S(c["acct"]), got == c["out"].get<bool>()); }
  i = 0;
  for (const json& c : f["hides"]) { const bool got = R::hides(rules[c["rule"].get<size_t>()], acctOf(S(c["acct"]))); check("accountrules hides #" + std::to_string(i++) + " rule " + c["rule"].dump() + " / " + S(c["acct"]), got == c["out"].get<bool>()); }
  i = 0;
  for (const json& c : f["nameMatches"]) { const bool got = R::nameMatches(S(c["p"]), S(c["n"]), c["ci"].get<bool>()); check("accountrules nameMatches #" + std::to_string(i++) + " " + S(c["p"]) + " ~ " + S(c["n"]), got == c["out"].get<bool>()); }
  const std::vector<std::string> names = strs(f["names"]);
  i = 0;
  for (const json& c : f["launchFacts"]) { const bool got = R::isLaunchFact(S(c["n"]), c["isWin"].get<bool>()); check("accountrules isLaunchFact #" + std::to_string(i++) + " " + S(c["n"]), got == c["out"].get<bool>()); }
  i = 0;
  for (const json& c : f["hiddenVariables"]) { const json got = R::hiddenVariables(rules, acctOf(S(c["acct"])), names, c["isWin"].get<bool>()); check("accountrules hiddenVariables #" + std::to_string(i++) + " " + S(c["acct"]), got == c["out"], got.dump() + "  want " + c["out"].dump()); }
  i = 0;
  for (const json& c : f["envFor"]) {
    EnvList env; for (const json& p : c["env"]) env.emplace_back(p[0].get<std::string>(), p[1].get<std::string>());
    json got = json::array(); for (const auto& kv : R::envFor(rules, acctOf(S(c["acct"])), env, c["isWin"].get<bool>())) got.push_back(json::array({ kv.first, kv.second }));
    check("accountrules envFor #" + std::to_string(i++) + " " + S(c["acct"]), got == c["out"], got.dump().substr(0, 300));
  }
  i = 0;
  for (const json& c : f["folderRule"]) { const int got = R::folderRule(rules, acctOf(S(c["acct"])), S(c["folder"]), c["isWin"].get<bool>()); check("accountrules folderRule #" + std::to_string(i++) + " " + S(c["folder"]) + " / " + S(c["acct"]), got == c["out"].get<int>(), std::to_string(got)); }
  i = 0;
  for (const json& c : f["featureRule"]) { const int got = R::featureRule(rules, acctOf(S(c["acct"])), S(c["feature"])); check("accountrules featureRule #" + std::to_string(i++) + " " + S(c["feature"]) + " / " + S(c["acct"]), got == c["out"].get<int>(), std::to_string(got)); }
  i = 0;
  for (const json& c : f["why"]) { const json got = R::why(rules, acctOf(S(c["acct"])), names, c["isWin"].get<bool>()); check("accountrules why #" + std::to_string(i++) + " " + S(c["acct"]), got == c["out"], got.dump().substr(0, 400)); }
  { const json got = R::why(json::array(), acctOf("claude:claudev"), names, true); check("accountrules why: no rule = everything shared", got == f["whyNone"] && got["hidden"].empty() && got["shared"] == (int)names.size(), got.dump()); }
  i = 0;
  for (const json& c : f["fromLists"]) { const json got = R::fromLists(c["in"]); check("accountrules fromLists #" + std::to_string(i++), got == c["out"], got.dump().substr(0, 300)); }
  i = 0;
  for (const json& c : f["toLists"]) { const json got = R::toLists(c["rules"]); check("accountrules toLists #" + std::to_string(i++), got == c["out"], got.dump()); }
  i = 0;
  for (const json& c : f["withList"]) { const json got = R::withList(c["rules"], S(c["provider"]), c["names"]); check("accountrules withList #" + std::to_string(i++), got == c["out"], got.dump().substr(0, 400)); }
  // the day it switches over: the two lists of an earlier release, as rows and back, take the same names away
  { const json lists = { { "claude", json::array() }, { "gemini", json::array({ "SLACK_MCP_TOKEN", "FLOOR_DB_URL", "SSOT_DB_URL", "GV_SHARED_SECRET", "PLAN_PROD_WEBAPP_TOKEN", "PLAN_PROD_WEBAPP_URL" }) } };
    const json rs = R::fromLists(lists);
    const std::vector<std::string> env = { "PATH", "SLACK_MCP_TOKEN", "floor_db_url", "KEEP" };
    check("accountrules: the six names of the Gemini list are six rows \"hidden from provider gemini\", the same list again, nothing for a Claude account",
      rs.size() == 6 && R::toLists(rs) == lists && R::hiddenVariables(rs, R::accountOf("gemini", "gm", json()), env, true) == std::vector<std::string>{ "SLACK_MCP_TOKEN", "floor_db_url" }
      && R::hiddenVariables(rs, R::accountOf("claude", "vv", json()), env, true).empty(), rs.dump().substr(0, 200)); }
}
