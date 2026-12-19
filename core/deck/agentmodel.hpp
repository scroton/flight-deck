// core/deck/agentmodel.hpp - a Gemini, Codex or Grok tile's OWN model and effort (release 41, "any AI", row 3.2), as a
// Claude tile has had since 2026-11-24 (tilemodel.hpp). The tile keeps `model` and `effort` (empty = the program's own),
// saves them in tiles.json, and passes them on every start of that tile; a change restarts the tile at its next idle,
// its session resumed, never mid-turn (the same path as Claude's: setTileModel, tileModelTick). Nothing is written into
// a program's own settings.
//
//   Gemini  --model <id> (agy's own ids, agy.hpp models(); "Other..." any id `agy models` prints) and
//           --effort <none|low|medium|high|xhigh|max> (agy --help)
//   Grok    -m <model> (a name as typed: `grok models` needs its leader and a sign-in, so no list is read) and
//           --reasoning-effort <none|minimal|low|medium|high|xhigh|max> (grok --help; its docs 14-headless-mode.md:
//           "a model only accepts the levels its menu advertises")
//   Codex   -m <model> (a name as typed). No effort: Codex takes one only through -c, which its help calls deprecated.
#pragma once
#include "../third_party/nlohmann/json.hpp"
#include <string>
#include <vector>

namespace deck { namespace core { namespace agentmodel {

using json = nlohmann::json;

// the efforts a kind takes, in its own order; empty = none (Codex)
const std::vector<std::string>& efforts(const std::string& kind);
// a model name as a person types it: letters, digits and . _ - : / [ ] = , + at most 120; "" / "default" = the program's
// own. 0 = not a name, 1 = the default, 2 = a name (out)
int cleanName(const json& v, std::string& out);
// a stored value (tiles.json): a name or ""; an effort the kind takes or ""
std::string storedName(const json& v);
std::string storedEffort(const std::string& kind, const json& v);
// change: { model?, effort?, default? } (a key present = set it; null / "default" = back to the program's own).
// { ok: true, model, effort, changed } | { ok: false, error }. Gemini's model goes through agy.hpp's own rule.
json plan(const std::string& kind, const std::string& curModel, const std::string& curEffort, const json& change);
// a launch's args with the tile's own model and effort: Gemini adds --effort (its --model is agy::launch's); Grok's
// -m replaces the one Settings gave, and --reasoning-effort is added; Codex's -m is added
void apply(const std::string& kind, std::vector<std::string>& args, const std::string& model, const std::string& effort);

}}}  // namespace deck::core::agentmodel
