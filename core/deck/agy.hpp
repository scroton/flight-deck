// core/deck/agy.hpp — Gemini tiles: Google's terminal agent `agy` (the Antigravity CLI) in a deck tile. lib/agy.js and
// lib/agyusage.js, function for function (phase 2 of docs/work/active/2026-12-03-feat-agy-tiles.md); the fixtures come
// from that JavaScript: core/test/deck/gen-agy.js -> core/test/fixtures/deck/agy.json (core deck test, section `agy`).
//
// Nothing here runs by itself: no process, no timer. Finding agy is platform::agyExe (one stat per path); a deck that
// finds none shows no button and starts no poller (deck.cpp). What each function is: lib/agy.js's header.
#pragma once
#include "seams.hpp"
#include <map>
#include <optional>
#include <set>
#include <string>
#include <vector>

namespace deck { namespace core { namespace agy {

// the file must appear this soon around the tile's first Enter (or, with --remote-control, its start) to be its conversation
constexpr double CLAIM_BEFORE_MS = 2000, CLAIM_AFTER_MS = 120000, CLAIM_RC_MS = 30000;
constexpr double USAGE_EVERY_MS = 5 * 60000.0;       // lib/agyusage.js EVERY_MS
constexpr double USAGE_TIMEOUT_MS = 30000;           // ... TIMEOUT_MS
constexpr double UP_MS = 4000;                       // main.js AGY_UP_MS: agy's screen is taken as drawn this long after its start
constexpr double SCAN_MS = 2000;                     // main.js agyClaimTick: the conversations folder at most every 2 s

const std::vector<std::string>& secretEnv();          // SECRET_ENV
json defaults();                                     // DEFAULTS (DEFAULT_SETTINGS.agy)
json settingsOf(const json& s);                      // settings.agy with the defaults filled in, every field cleaned
std::string startFolder(const json& s, const std::string& home, Files& files);
std::string conversationsDir(Env& env, const std::string& home);   // CLAUDE_DECK_AGY_CONVERSATIONS: a test's folder
std::string statusDir(Env& env, const std::string& home);          // CLAUDE_DECK_AGY_STATUS: a test's folder
EnvList stripEnv(const EnvList& env, const json& names, bool isWin);
bool isConversationId(const std::string& id);

struct Launch { std::string file; std::vector<std::string> args; EnvList env; };
// `agy` or `agy --conversation <id>`, `--remote-control` while that setting is on; never -c, never
// --dangerously-skip-permissions. `tileId` ("" = none) rides as DECK_TILE_ID (the statusLine bridge names its tile).
// `addDirs`: folders outside its workspace this agy may write unattended (--add-dir, repeatable): an auditor's inbox.
// `model`: the tile's own model (storedModel below; `--model <id>`, that session only), "" = agy's own default.
Launch launch(const std::string& exe, const std::string& conversationId, const EnvList& env, const json& settings, bool isWin, const std::string& tileId,
              const std::vector<std::string>& addDirs = {}, const std::string& model = std::string());

// ---- a Gemini tile's own model (lib/agy.js MODELS / cleanModel / storedModel / modelName / planModel; 2026-12-06).
// agy's ids carry the effort ("gemini-4-neon-high"), and such an id must never be passed with `--effort` as well (agy
// then falls back to its default model): a Gemini tile keeps ONE field, its model, and the deck passes `--model` alone.
// The list is `agy models` of 2026-12-06; any id of the right shape is accepted (agy's list changes with its versions).
struct Model { const char* id; const char* name; };
const std::vector<Model>& models();
// 0 = not an id (JS undefined), 1 = the default (JS null), 2 = an id, in `out` (trimmed, lower case)
int cleanModel(const json& v, std::string& out);
std::string storedModel(const json& v);                 // what a tile keeps and agy is handed: an id, or ""
std::string modelName(const std::string& id);           // the list's name for it, else the id itself
// A change to a Gemini tile's model: { model?, default? } (an effort is refused: it is part of the id)
// -> { ok: true, model: id | null, effort: null, changed } | { ok: false, error }
json planModel(const std::string& curModel, const json& change);

using FileTimes = std::map<std::string, double>;      // conversation file name -> born (ms)
// one list, a stat for each <uuid>.db not in `known` (whose times are taken as they are)
FileTimes listConversations(const std::string& dir, const FileTimes& known, Files& files);
std::set<std::string> seenNames(const FileTimes& files);   // lower-cased

struct ClaimTile { std::string id, conversationId; double startedAt = 0; bool hasSeen = false; std::set<std::string> seen; double submitAt = 0; bool rc = false; };
struct Claim { std::string id, conversationId; };
std::vector<Claim> claimConversations(const std::vector<ClaimTile>& tiles, const FileTimes& files);
std::vector<Claim> claimByStatus(const std::string& dir, const std::vector<ClaimTile>& tiles, Files& files);

std::string transcriptPath(const std::string& convDir, const std::string& id);
std::string promptText(const json& content);
struct View { double size = -1; std::string title, lastText; };
View transcriptView(const std::string& file, const View* prev, Files& files);

// what agy's statusLine wrote for a tile (lib/agy.js readStatus / statusOf)
struct Status {
  std::string file; double mtimeMs = 0;
  std::string tile;
  std::optional<std::string> conversationId, state, agentState, model, effort;
  std::optional<double> contextPct;
  json quota;                                        // an object (or array, as JS takes it), else null
  double at = 0;
};
std::string statusFileFor(const std::string& dir, const std::string& tileId, const std::string& conversationId);
Status statusOf(const json& o);
std::optional<Status> readStatus(const std::string& file, const std::optional<Status>& prev, Files& files);
json statusUsage(const Status* s);                    // { session, week, group, at } or null

struct Watch { bool waiting = false; std::string tail; };
std::string plainText(const std::string& s);
Watch watchPermission(const std::string& tail, const std::string& chunk);
// Special prompts and auditors on a Gemini tile (2026-12-03; lib/agy.js promptVisible / turnOf, from the Gemini side's
// answers on agy 1.5.23): agy's prompt on the screen (`>` with nothing after it, or its "? for shortcuts" footer), and its
// turn - "off" | "waiting" (a permission question up) | "nostatus" (no statusLine bridge) | "idle" | "busy" | "starting".
bool promptVisible(const std::string& recent);
std::string turnOf(bool running, bool waiting, const Status* live);

json parseUsage(const std::string& text);             // lib/agyusage.js parseUsage: the view, or null

// ---- Gemini accounts: other agy installs (lib/agy.js "Gemini accounts"; 2026-12-03, ask page r15 Q3: "build it how
// we think it would work (separate installs for the different accounts) and then leave it in untested"). BUILT, NOT RUN
// AGAINST A REAL SECOND INSTALL. An account is { id, label, exe, home }: its own agy (exe; "" = the one the deck found) and
// its own home folder (agy's .gemini\antigravity-cli under it; "" = this user's home). "default" = the deck's own agy.
constexpr const char* DEFAULT_ACCOUNT = "default";
json accountsOf(const json& list);                    // settings.agy.accounts, cleaned (accountsOf)
json accountOf(const json& settings, const std::string& id);   // that account, else the default install
json accountsView(const json& settings);              // [{ id, label }], the default install first
struct Dirs { std::string conversations, status; };
Dirs accountDirs(const json& acct, Env& env, const std::string& home);   // an install's folders (the default: as before)
EnvList accountEnv(const EnvList& env, const json& acct, bool isWin);    // its home as USERPROFILE / HOME (+ HOMEDRIVE, HOMEPATH)
std::vector<std::string> conversationFiles(const std::string& dir, const std::string& id, Files& files);   // <id>.db, -wal, -shm there
// copy a conversation (+ brain\<id>) into another install's folders, whatever the target has set aside first:
// { copied: [names], setAside: [names] }; throws when the source has no .db
json copyConversation(const std::string& fromDir, const std::string& toDir, const std::string& id, double nowMs, Files& files);

}}}  // namespace deck::core::agy
