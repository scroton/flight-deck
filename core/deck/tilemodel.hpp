// core/deck/tilemodel.hpp - lib/tilemodel.js, ported: A TILE'S OWN MODEL AND EFFORT (2026-11-24).
//
// `claude --resume <id> --model <m> --effort <e>` sets both for THAT SESSION ONLY and never touches any account's
// settings.json. The deck keeps two fields on the tile (`model`, `effort`; empty = the account's default), saves them in
// tiles.json (the shared layout carries the tile as it is), and passes them on every Claude start (rules.cpp claudeLaunch).
// A change takes a restart of the tile (the same session resumed), so it waits for the tile's next idle, never mid-turn.
//
// The session's own request (bin/deck-tile-model, the same inbox format as the Electron deck's):
//   1. it writes <state folder>/tile-model/<id>.request.json whole; the state folder is the one of CLAUDE_DECK_STATE;
//   2. the deck TAKES it (renames it to <id>.taken.json), checks it, applies it to that tile as the menu would;
//   3. it answers <id>.ack.json: { id, ok: true, tileId, model, effort, applies, at } | { id, ok: false, error, at }.
// One line per request goes to <state folder>/tile-model/log.jsonl. Old answers and taken files are pruned after a day.
//
// PURE over two seams: Files and Clock; the shell calls drain() every kTileModelPollMs. Checked against the REAL
// lib/tilemodel.js (core/test/deck/gen-tilemodel.js).
#pragma once
#include "seams.hpp"
#include <functional>
#include <optional>
#include <string>
#include <vector>

namespace deck { namespace core {

extern const char* const kTileModelDir;                                   // DIR: "tile-model"
constexpr double kTileModelPollMs = 1500;
constexpr double kTileModelPruneMs = 24 * 3600e3;
constexpr double kTileModelTypingMs = 30000;                              // step(): typed into within this = not idle yet

struct ModelChoice { const char* id; const char* name; const char* alias; };
const std::vector<ModelChoice>& tileModels();                             // MODELS
const std::vector<std::string>& tileEfforts();                            // EFFORTS

// ---- THE LIST GROWS (lib/tilemodel.js buildModels; 2026-12-24: "is there a way to make the deck pull in new ones next
// time?" / "Both and can this be something users can modify maybe?"). tileModels() is the floor. A deck's own list is
// buildModels(published, learned, user): ids from the edition's published list, ids the deck saw a Claude session of its own
// run, and the person's own rows (Settings, Tiles, "Claude models": `Name = id`, `-id`, `word = id`, an id alone). From the
// first two NO text is taken: only ids of the shape claude-<family>-<n>-<n>, named by the deck itself ("Opus 5.7"). A family's
// word means the newest shown row of the family unless the person's rows say otherwise. Tiles store full ids.
struct ModelRow {
  std::string id, name, alias;            // alias: the first of `words`, "" = none
  std::vector<std::string> words;         // every word that means this row
  bool hidden = false;                    // known (a pin on it holds, its id is taken), not shown
  std::string from;                       // "built-in" | "published" | "learned" | "yours"
};
using ModelList = std::vector<ModelRow>;
struct ModelIdParts { std::string family; int major = 0, minor = 0; };
bool parseModelId(const std::string& id, ModelIdParts* out = nullptr);    // MODEL_ID_RE
std::string derivedModelName(const std::string& id);                      // derivedName: "Opus 5.7", else the id
json parseUserModelRows(const json& text);                                // parseUserRows: { rows, hide, pins, bad }
ModelList buildModels(const json& published, const json& learned, const json& user);
json modelsJson(const ModelList& list);                                   // [{ id, name, alias, words, hidden, from }]

enum class Clean { Value, Default, Unknown };
// cleanModel / cleanEffort: an alias or an id -> Value (out = the id) | Default (out = "") | Unknown.
// `list` = the deck's own (buildModels); none = the built-in rows.
Clean cleanModel(const json& v, std::string& out, const ModelList* list = nullptr);
Clean cleanEffort(const json& v, std::string& out);
std::string storedModel(const json& v, const ModelList* list = nullptr);  // a tiles.json value: a known id or ""
std::string storedEffort(const json& v);
std::string modelName(const std::string& id, const ModelList* list = nullptr);   // nameOf
// plan(cur, change): { ok: true, model, effort, changed } | { ok: false, error }; model / effort "" = the default
json tileModelPlan(const std::string& curModel, const std::string& curEffort, const json& change, const ModelList* list = nullptr);
// step(pending, views, now) -> { refresh: [ids], drop: [ids] }; view = { id, kind, asleep, running, ready, background, talking, lastKeyAt }
json tileModelStep(const std::vector<std::string>& pending, const json& views, double now);
// checkRequest -> { ok: true, req: { id, tile, change, by } } | { ok: false, error }
json tileModelCheckRequest(const json& raw, const std::string& id, double now, const ModelList* list = nullptr);
bool tileModelIdOk(const std::string& id);                                // ID_RE

class TileModelInbox {
 public:
  // apply(req) -> { ok: true, tileId, model, effort, applies } | { ok: false, error }; it may throw std::exception
  // models() -> the deck's own list at that moment (none = the built-in rows)
  TileModelInbox(Files& files, Clock& clock, std::string dir, std::function<json(const json& req)> apply, std::function<const ModelList*()> models = nullptr);
  void start();                 // mkdir + the first drain
  std::vector<json> drain();    // the acks written this pass
  const std::string& dir() const { return dir_; }
 private:
  Files& files_; Clock& clock_;
  std::string dir_;
  std::function<json(const json&)> apply_;
  std::function<const ModelList*()> models_;
  bool busy_ = false;
};

}}  // namespace deck::core
