// core/test/deck/providers_test.cpp - core/deck/providers.cpp against what the REAL lib/providers.js answered:
// core/test/fixtures/deck/providers.json, written by core/test/deck/gen-providers.js (regenerate after it changed).
// The deck around it (the meta's `providers` and `allAccounts`, the squares, Settings) is deck_scenarios.cpp "providers".
#include "t.hpp"
#include "../../deck/providers.hpp"

void testProviders(const std::string& fixtures);

namespace {
using namespace deck::core;
EnvList envOf(const json& pairs) { EnvList e; for (const json& p : pairs) e.emplace_back(p[0].get<std::string>(), p[1].get<std::string>()); return e; }
json pairsOf(const EnvList& e) { json a = json::array(); for (const auto& kv : e) a.push_back(json::array({ kv.first, kv.second })); return a; }
}

void testProviders(const std::string& fixtures) {
  if (!want("providers")) return;
  const json f = loadFixture(fixtures, "providers");
  check("providers: the registry is the JavaScript's, field for field", providers::registry() == f["registry"], providers::registry().dump().substr(0, 300));
  int i = 0;
  for (const json& c : f["byId"]) { const json got = providers::byId(c["id"]); check("providers byId #" + std::to_string(i++), got == c["out"], got.dump().substr(0, 120)); }
  i = 0;
  for (const json& c : f["byKind"]) { const json got = providers::byKind(c["kind"]); check("providers byKind " + c["kind"].get<std::string>(), got == c["out"], got.dump().substr(0, 120)); i++; }
  i = 0;
  for (const json& c : f["cleanStrip"]) {
    const json got = providers::cleanStrip(c["undef"] == json(true) ? json() : c["v"], c["fallback"]);
    // a JSON null stands for both undefined (use the fallback) and null (the fallback too: neither a string nor an array)
    check("providers cleanStrip #" + std::to_string(i++), got == c["out"], c["v"].dump() + " -> " + got.dump() + "  want " + c["out"].dump());
  }
  i = 0;
  for (const json& c : f["stripList"]) { const json got = providers::stripList(c["settings"], c["id"]); check("providers stripList #" + std::to_string(i++), got == c["out"], c["settings"].dump() + " " + c["id"].dump() + " -> " + got.dump() + "  want " + c["out"].dump()); }
  i = 0;
  for (const json& c : f["accountEnv"]) {
    const json got = pairsOf(providers::accountEnv(c["id"], envOf(c["env"]), c["acct"], c["isWin"].get<bool>()));
    check("providers accountEnv #" + std::to_string(i++), got == c["out"], c["id"].dump() + " " + c["acct"].dump() + " win " + c["isWin"].dump() + " -> " + got.dump() + "  want " + c["out"].dump());
  }
  i = 0;
  for (const json& c : f["stripEnv"]) { const json got = pairsOf(providers::stripEnv(envOf(c["env"]), c["names"], c["isWin"].get<bool>())); check("providers stripEnv #" + std::to_string(i++), got == c["out"], got.dump() + "  want " + c["out"].dump()); }
  i = 0;
  for (const json& c : f["view"]) { const json got = providers::view(c["offered"]); check("providers view #" + std::to_string(i++), got == c["out"], got.dump().substr(0, 200)); }
  i = 0;
  for (const json& c : f["allAccounts"]) { const json got = providers::allAccounts(c["claude"], c["offered"].get<bool>(), c["accounts"], c["order"], c["agents"]); check("providers allAccounts #" + std::to_string(i++), got == c["out"], got.dump() + "  want " + c["out"].dump()); }
  i = 0;
  for (const json& c : f["accountRows"]) { const json got = providers::accountRows(c["claudeRows"], c["aliases"], c["gemini"], c["order"], c["agents"]); check("providers accountRows #" + std::to_string(i++), got == c["out"], got.dump() + "  want " + c["out"].dump()); }
  i = 0;
  for (const json& c : f["splitRows"]) { const json got = providers::splitRows(c["rows"], c["hasGemini"].get<bool>(), c["hasCodex"].get<bool>(), c["hasGrok"].get<bool>()); check("providers splitRows #" + std::to_string(i++), got == c["out"], c["rows"].dump().substr(0, 200) + " -> " + got.dump() + "  want " + c["out"].dump()); }
  // Codex and Grok accounts (2026-12-17): a list as stored, and the one row every earlier deck had
  i = 0;
  for (const json& c : f["cleanAccounts"]) { const json got = providers::cleanAccounts(c["list"]); check("providers cleanAccounts #" + std::to_string(i++), got == c["out"], got.dump() + "  want " + c["out"].dump()); }
  i = 0;
  for (const json& c : f["agentAccounts"]) { const json got = providers::agentAccounts(c["settings"], c["id"]); check("providers agentAccounts #" + std::to_string(i++), got == c["out"], c["settings"].dump() + " " + c["id"].dump() + " -> " + got.dump() + "  want " + c["out"].dump()); }
  // the user's order of the rows (2026-12-08: nothing is first by rule)
  i = 0;
  for (const json& c : f["ordered"]) { const json got = providers::ordered(c["rows"], c["order"]); check("providers ordered #" + std::to_string(i++), got == c["out"], got.dump() + "  want " + c["out"].dump()); }
  i = 0;
  const json ids = f["orderIds"];
  for (const json& c : f["orderFrom"]) {
    const json got = providers::orderFrom(c["list"], [&](const std::string& k) { return ids.contains(k) ? ids[k].get<std::string>() : std::string(); });
    check("providers orderFrom #" + std::to_string(i++), got == c["out"], got.dump() + "  want " + c["out"].dump());
  }
}
