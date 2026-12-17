// core/deck/agybridge.hpp - THE DECK'S OWN GEMINI STATUS BRIDGE (release 41, "any AI", 2026-12-17). A Gemini tile knows
// whether agy is busy or idle, its model, effort, context and quota only from a status file agy's statusLine command
// writes (agy.hpp readStatus). Until now that command was the owner's own script (~/gemini/setup/agy-statusline.js, Node),
// so every other person's Gemini tile had no status: no busy / idle, and Pause and queued prompts never went in
// (held.cpp: "Gemini reports no status").
//
// Now the deck passes its own for each tile it starts, by agy's own means: `--settings` ("settings for this session only,
// never saved: a JSON object of settings.json keys", agy --help) with a `statusLine` whose command is the deck's own
// program in its status mode (Windows: `FlightDeck.exe --agy-status`, opt.agyStatusCommand). Nothing is written into the
// person's agy settings. agy starts that command at each status refresh WITHOUT a shell (split on blanks; a quote is
// passed through as it is: the owner's script's notes), with the session's JSON on stdin and its own environment, which
// carries what the deck put in it:
//   DECK_TILE_ID          the tile (the file before agy has a conversation id: tile-<id>.json)
//   DECK_AGY_STATUS_DIR   the folder the deck reads (agy.hpp statusDir, or that Gemini account's own)
//   DECK_AGY_STATUS_NEXT  the person's OWN statusLine command, from their agy settings.json: run after the file is
//                         written, the same stdin, its output printed as the status line - theirs goes on working
// The status mode writes exactly what the owner's script wrote (statusOf reads it), and prints only the person's own
// line (with none, nothing: agy's own default line stays, as `stack_with_default` says).
//
// PURE: the status mode's shell (windows/src/agystatus.hpp) does the reading, writing and the process.
#pragma once
#include "../third_party/nlohmann/json.hpp"
#include <string>
#include <vector>

namespace deck { namespace core { namespace agy {

using json = nlohmann::json;

constexpr const char* kStatusDirEnv = "DECK_AGY_STATUS_DIR";
constexpr const char* kStatusNextEnv = "DECK_AGY_STATUS_NEXT";
constexpr const char* kStatusArg = "--agy-status";

// agy's statusLine payload -> the status file's object: { v:1, conversationId, tile, state busy|idle|starting,
// agentState, model, effort, contextPct, quota{<bucket>:{remaining, resetInSec}}, at } - the owner's script, key for key.
// No e-mail, plan or transcript path from the payload is ever kept.
json bridgeStatus(const json& payload, const std::string& tileId, const std::string& nowIso);
// where it goes: <dir>/<conversationId>.json; before agy has one, <dir>/tile-<tile id, [^\w.-] as _>.json; "" = neither
std::string bridgeFile(const std::string& dir, const json& status, char sep);
// the tile's own file, removed once the conversation's is written ("" = none)
std::string bridgeTileFile(const std::string& dir, const std::string& tileId, char sep);

// The person's own statusLine (their agy settings.json `statusLine`, null = none): the command to run after the deck's
// ("" = none: not an object, switched off, not a command, or the deck's own status mode).
std::string personalStatusCommand(const json& statusLine);
// the `statusLine` value the deck passes for a tile: the person's object (its other keys kept) with the deck's command,
// enabled, type "command"; stack_with_default theirs, else true (agy's own line stays and the deck's adds nothing)
json bridgeSetting(const std::string& command, const json& personal);
// agy's args with the setting merged into the --settings it already has (the full-screen mode's), or one added
void withBridge(std::vector<std::string>& args, const json& setting);
// a command as agy starts it: split on blanks, nothing else
std::vector<std::string> splitCommand(const std::string& cmd);

}}}  // namespace deck::core::agy
