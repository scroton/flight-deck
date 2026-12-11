// core/deck/accountrules.hpp - lib/accountrules.js, ported: what each account sees is RULES, not rank (the user,
// 2026-12-08: "an elegant way of handling what should be hidden from each other, rather than main has all the things";
// his answer to ask r28 Q1: "Build it with feature rules editable too").
//
// Everything is shared unless a rule hides it. Accounts carry labels: their provider, plus words of the user's own
// (settings.accountLabels: { "<provider>:<id>": [words] }). One table (settings.accountRules), read both ways - a rule
// is { kind: "variable" | "folder" | "feature", name, way: "hide" | "keep", who: [selectors], note }: hidden FROM the
// accounts `who` names, or kept TO them (hidden from every other account). A hide always wins. why() answers, for one
// account, what is hidden from it and which rule did it.
// Selectors: "provider:<id>" | "label:<word>" | "account:<provider>:<id>" | "all".
//
// PURE: JSON and strings in, JSON and strings out; no file, no clock. Checked against the JavaScript by
// core/test/deck/accountrules_test.cpp over core/test/fixtures/deck/accountrules.json (gen-accountrules.js).
#pragma once
#include "seams.hpp"
#include <string>
#include <vector>

namespace deck { namespace core { namespace accountrules {

// an account as the rules see it
struct Acct { std::string provider, id; std::vector<std::string> labels; };

const json& features();                                           // FEATURES: [{ id, name, hidden }]
std::string cleanWord(const json& v);                             // a label word: lower case, other runs '-', 24 characters; "" = none
json cleanLabels(const json& v);                                  // as typed ("Company, test") or stored -> [words]
json cleanLabelMap(const json& m);                                // settings.accountLabels, cleaned
std::string cleanSelector(const json& v, const json& accounts);   // as typed -> its stored form, or ""
json cleanWho(const json& v, const json& accounts);               // as typed or stored -> [selectors]
json cleanRule(const json& r, const json& accounts);              // the rule, or null
json cleanRules(const json& list, const json& accounts);          // settings.accountRules, cleaned
Acct accountOf(const std::string& provider, const std::string& id, const json& labelMap);
std::string accountKey(const Acct& a);                            // "<provider>:<id>"
bool matches(const std::string& selector, const Acct& a);
bool hides(const json& rule, const Acct& a);                      // does this rule hide its thing from this account?
bool nameMatches(const std::string& pattern, const std::string& name, bool ci);   // `*` = any run of characters
// the variables of `names` (an environment's) hidden from the account, in the order given
// LAUNCH_FACTS: what a rule never takes away - the variables that tell a session which account it is and where its
// home is, and the ones the deck sets for every session
bool isLaunchFact(const std::string& name, bool isWin);
std::vector<std::string> hiddenVariables(const json& rules, const Acct& a, const std::vector<std::string>& names, bool isWin);
EnvList envFor(const json& rules, const Acct& a, const EnvList& env, bool isWin);  // the environment less what is hidden
int folderRule(const json& rules, const Acct& a, const std::string& folder, bool isWin);   // the rule's place, or -1
int featureRule(const json& rules, const Acct& a, const std::string& feature);             // the rule's place, or -1
std::string whoWords(const json& who);
std::string ruleWords(const json& rule);                          // "variable FLOOR_DB_URL: hidden from provider gemini"
// the "why" view of one account: { key, labels, hidden: [{ kind, name, rule, words, note, matches? }], shared }
json why(const json& rules, const Acct& a, const std::vector<std::string>& names, bool isWin);
// what an earlier deck kept (Settings > Providers' two lists) <-> the table's rows
json fromLists(const json& lists);                                // { claude: [names], gemini: [names] } -> rules
bool isListRule(const json& rule, const std::string& provider);
json toLists(const json& rules);                                  // rules -> { claude: [names], gemini: [names] }
json withList(const json& rules, const std::string& provider, const json& names);   // a view of an earlier build saved one list

}}}  // namespace deck::core::accountrules
