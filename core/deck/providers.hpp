// core/deck/providers.hpp - lib/providers.js, ported: the provider registry. Every LLM whose terminal program the deck
// runs, and its accounts, described ONE way (2026-12-07: "we should organize it to handle each different llm and
// the accounts the same way"). What a new provider needs: docs/PROVIDERS.md. Checked against the JavaScript by
// core/test/deck/providers_test.cpp over core/test/fixtures/deck/providers.json (gen-providers.js).
//
// An entry (registry()[i]): id, name, program, kind (the tile kind it makes), settingsKey, colour { fill, border, text,
// hover }, account { tells: "env" | "home", env, command: "keywords" | "exe" | "none", commandHint, folderHint, blank:
// "unset" | "keep" (a row with no folder: the variable removed, or the environment left as the deck has it), stored (the
// settings key of its account list, "" = elsewhere), label (the first row's label when none is named) }, stripEnv [].
// Storage does not move: Claude accounts are the alias file + settings.aliases, Gemini accounts settings.agy.accounts;
// Codex and Grok accounts (2026-12-17) settings.codexAccounts / settings.grokAccounts, [{ id, label, home }].
// Every account of every provider is a row; no provider has a built-in one (2026-12-08). This gives ONE view over
// them, in the user's order (settings.accountOrder): allAccounts() for the squares, accountRows() for Settings >
// Accounts, splitRows() for the table's way back.
#pragma once
#include "rules.hpp"
#include <functional>
#include <string>

namespace deck { namespace core { namespace providers {

const json& registry();                                         // lib/providers.js PROVIDERS
json byId(const std::string& id);                               // the entry, or null
json byKind(const std::string& kind);                           // a cloud tile is a Claude account's; a shell has none
json cleanStrip(const json& v, const json& fallback);           // a strip list as typed (a string) or stored (an array)
json stripList(const json& settings, const std::string& id);    // settings[settingsKey].stripEnv, else the default
EnvList stripEnv(const EnvList& env, const json& names, bool isWin);
// the environment that tells a program its account: { dir, standard } for "env", { home } for "home"
EnvList accountEnv(const std::string& id, const EnvList& env, const json& acct, bool isWin);
json view(const json& offered);                                 // the meta's `providers` ({ <id>: false } = not offered)
// the user's order of the rows: `order` is settings.accountOrder, a list of "<provider>:<id>" keys. Rows it names come
// first, in its order; the rest keep the order they came in, after them.
json ordered(const json& rows, const json& order);
// what the table sent back ([{ provider, key }]: a Claude row's keyword, a Gemini row's id) -> the keys to keep.
// claudeIdOf: the account's id for a keyword ("" = no such account)
json orderFrom(const json& list, const std::function<std::string(const std::string&)>& claudeIdOf);
// a Codex or Grok account list, cleaned: [{ id, label, home }], one row per id and per folder (home "" = the environment
// as the deck has it: the program's own default)
json cleanAccounts(const json& list);
// a Codex or Grok provider's accounts: settings[account.stored] cleaned; before a deck with them first starts (no list),
// the one account every earlier deck had: { id: <provider id>, label: settings[settingsKey].label, home: "" }
json agentAccounts(const json& settings, const std::string& id);
// every account of every offered provider, in the user's order: [{ provider, id, label, title }]. agents: { codex:
// { offered, accounts }, grok: { offered, accounts } }
json allAccounts(const json& claude, bool geminiOffered, const json& geminiAccounts, const json& order = json(), const json& agents = json());
// Settings > Accounts: [{ provider, id, command, dir, label, who, fixed }] (fixed: false for every row). gemini: { found,
// accounts } or null; agents: { codex: { found, accounts }, grok: { found, accounts } }
json accountRows(const json& claudeRows, const json& aliases, const json& gemini, const json& order = json(), const json& agents = json());
// the table back: { claude: [{ keywords, dir, label, id }], gemini: { accounts, listed: true } | null, codex: [{ id, label,
// home }] | null, grok: the same, order: [{ provider, key }] }. hasGemini: the deck has agy, so no Gemini row means every
// one was removed (else gemini is null: left alone); hasCodex, hasGrok the same
json splitRows(const json& rows, bool hasGemini = false, bool hasCodex = false, bool hasGrok = false);
// The name a program's own sign-in file gives its account (a Codex or Grok auth.json, agy's token file): an "email"
// entry, or the email inside an id token. "" = it names none. Nothing else of the text is kept (2026-12-22).
std::string signInName(const std::string& text);

}}}  // namespace deck::core::providers
