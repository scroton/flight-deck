// core/deck/providers.hpp - lib/providers.js, ported: the provider registry. Every LLM whose terminal program the deck
// runs, and its accounts, described ONE way (2026-12-07: "we should organize it to handle each different llm and
// the accounts the same way"). What a new provider needs: docs/PROVIDERS.md. Checked against the JavaScript by
// core/test/deck/providers_test.cpp over core/test/fixtures/deck/providers.json (gen-providers.js).
//
// An entry (registry()[i]): id, name, program, kind (the tile kind it makes), settingsKey, colour { fill, border, text,
// hover }, account { tells: "env" | "home", env, command: "keywords" | "exe", commandHint, folderHint }, stripEnv [].
// Storage does not move: Claude accounts are the alias file + settings.aliases, Gemini accounts settings.agy.accounts
// beside the default install. This gives ONE view over them: allAccounts() for the squares, accountRows() for
// Settings > Accounts, splitRows() for the table's way back.
#pragma once
#include "rules.hpp"
#include <string>

namespace deck { namespace core { namespace providers {

extern const char* const kDefaultAccount;                       // "default": a provider's built-in account
const json& registry();                                         // lib/providers.js PROVIDERS
json byId(const std::string& id);                               // the entry, or null
json byKind(const std::string& kind);                           // a cloud tile is a Claude account's; a shell has none
json cleanStrip(const json& v, const json& fallback);           // a strip list as typed (a string) or stored (an array)
json stripList(const json& settings, const std::string& id);    // settings[settingsKey].stripEnv, else the default
EnvList stripEnv(const EnvList& env, const json& names, bool isWin);
// the environment that tells a program its account: { dir, isDefault } for "env", { home } for "home"
EnvList accountEnv(const std::string& id, const EnvList& env, const json& acct, bool isWin);
json view(const json& offered);                                 // the meta's `providers` ({ <id>: false } = not offered)
// every account of every offered provider: [{ provider, id, label, title }]
json allAccounts(const json& claude, bool geminiOffered, const json& geminiAccounts);
// Settings > Accounts: [{ provider, id, command, dir, label, who, fixed }]. gemini: { found, label, accounts } or null
json accountRows(const json& claudeRows, const json& aliases, const json& gemini);
// the table back: { claude: [{ keywords, dir, label, id }], gemini: { label, accounts } | null }
json splitRows(const json& rows);

}}}  // namespace deck::core::providers
