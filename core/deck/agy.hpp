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

// ---- a Gemini tile's OWN remote control (lib/agy.js planRemote / remoteOf; 2026-12-11, ask r34: "off by default,
// and a per-tile switch"). A tile's own value is on, off, or none (= as Settings). planRemote: `value` is what is asked:
// true, false, or null (as Settings); anything else is an error. remoteOf: what the tile's next start uses.
struct RemotePlan { bool ok = false; std::string error; std::optional<bool> own; bool changed = false; };
RemotePlan planRemote(const std::optional<bool>& own, const json& value);
bool remoteOf(const std::optional<bool>& own, const json& settings);

// ---- agy's standard error, kept out of the pane (2026-12-11; lib/agy.js stderrTail). A Gemini tile's agy writes it to a
// file of its own (PtySpawn::stderrFile). What an agy that ended with an error gets written into its pane: the file's
// last 2000 bytes at most (then from the first whole line), trailing blank lines dropped, its last 15 lines, joined with
// CR LF. "" = nothing to show.
std::string stderrTail(const std::string& text);
// the file shows Google's remote-control service refusing this agy's link (HTTP 429 RESOURCE_EXHAUSTED on the
// webchannel): about ten links may be live on an account, and agy retries for ever
bool stderrShowsRemoteControlRefused(const std::string& text);
inline constexpr uint64_t kStderrFileCap = 1000000;   // bytes; past it the deck empties the file (agy appends on)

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
// The turn, read off the same rows (2026-12-08; lib/agy.js transcriptView): `last` / `lastAt` the newest row ("user" a
// prompt, "work" a reply that calls tools / a tool's result / a system message, "answer" a reply that calls none, "" none
// read); textAt when lastText was written; the newest prompt's kind ("pause" | "resume" | "other") and time; and the
// background tasks still open (a RUNNING row "Tool is running as a background task with task id: <id>" with no
// `Task id "<id>" finished` after it), carried from read to read. A TIMER (agy's schedule tool: "Task Description: Timer:
// 2h 42m 30s, ...") gets no such row: it ends when it fires (a SYSTEM_MESSAGE with `sender=<id>`), and `due` (start +
// its length, ms; 0 = not a timer) says when it is over whatever was written (2026-12-16).
struct Task { std::string id; double at = 0; double due = 0; };
struct View { double size = -1; std::string title, lastText; double textAt = 0; std::string last; double lastAt = 0;
  bool hasPrompt = false; std::string promptKind; double promptAt = 0; std::vector<Task> tasks;
  // lib/agy.js: when the session last went on after a compaction (ms, 0 = none read): the first MODEL row after agy's
  // `CHECKPOINT` row; `checkpoint` = such a row was read and no MODEL row has followed yet (held.cpp afterCompact)
  double compactedAt = 0; bool checkpoint = false; };
View transcriptView(const std::string& file, const View* prev, Files& files);
// A Gemini session's OWN name for its tile (lib/agy.js ownTitle; 2026-12-09): one line of plain text the session
// writes to brain/<id>/scratch/tile-title.txt. One stat a tick; its first 512 bytes are read only when its time or size
// changed. Missing, a folder, empty or blank: an empty title, and the first prompt's first line shows again.
struct OwnTitle { double mtimeMs = -1, size = -1; std::string title; };
std::string titlePath(const std::string& convDir, const std::string& id);
OwnTitle ownTitle(const std::string& file, const OwnTitle* prev, Files& files);
// The name agy keeps for the conversation ITSELF: the `title` field of annotations/<id>.pbtxt beside the conversations
// folder, a small protobuf text file agy writes anew at each change. It holds what the person typed after `/rename` in
// the pane, and before that a short name agy makes up by itself; the file does not say which of the two it is. Read as
// the own title is: one stat a tick, its first 2,048 bytes only when its time or size changed. A file with no such
// field: an empty title. An empty file, or one that ends inside the title (agy is writing it): what was known stays
// and the next tick reads again. Not in lib/agy.js (the Electron deck is parked).
std::string renamePath(const std::string& convDir, const std::string& id);
OwnTitle renamedTitle(const std::string& file, const OwnTitle* prev, Files& files);
// Whose name that is (0.9.14). agy's file does not say, but history.jsonl beside the conversations folder holds every
// line typed into a pane of that account, one JSON object a line, and a slash command carries its conversation's id and
// what was typed ("display": "/rename <name>"). The name is the PERSON's when the newest /rename of this conversation
// there gave exactly it; any other name is one agy made up. One stat a tick while the answer is no: the file is read
// when the name is a new one (all of it, its last 8 MB when it is longer) and, after that, only what it grew by. A
// last line agy is still writing is read again at the next tick.
struct RenameBy { std::string title; double size = -1; bool person = false; };
std::string historyPath(const std::string& convDir);
RenameBy renameBy(const std::string& historyFile, const std::string& conv, const std::string& title, const RenameBy* prev, Files& files);
// A Gemini tile for the restart check and for Pause (lib/agy.js quiet): status "off" | "waiting" | "starting" | "busy" |
// "idle" - agy's statusLine first (turnOf), without it ("nostatus") the transcript (a prompt, tool call or result this
// process wrote under two minutes ago) and then the screen (busyVisible); tasks: the names ("47" of <conversation>/task-47)
// of the background tasks this process started that are still open (a timer whose time has passed is not).
struct Quiet { std::string status; std::vector<std::string> tasks; };
std::string taskName(const std::string& id);
Quiet quiet(const std::string& turn, const View* view, double startedAt, double now, bool screenBusy);
bool busyVisible(const std::string& recent);          // "esc to cancel" drawn after the last "? for shortcuts"

// what agy's statusLine wrote for a tile (lib/agy.js readStatus / statusOf)
struct Status {
  std::string file; double mtimeMs = 0;
  std::string tile;
  std::optional<std::string> conversationId, state, agentState, model, effort;
  std::optional<double> contextPct;
  std::optional<double> contextTokens;               // the same in tokens, where the status program wrote it (0.9.11: the deck's own does, agybridge.cpp)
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
// its own home folder (agy's .gemini\antigravity-cli under it; "" = this user's home).
// EVERY Gemini account is a row of settings.agy.accounts (2026-12-08: no main account). The install in agy's
// standard place - the agy the deck found, in this user's own home - is the row with exe and home both blank: a row like
// the others (its own id and label, not first by rule, removable). Nothing falls back to it: accountOf answers null for
// an id that is not in the list.
json accountsOf(const json& list);                    // settings.agy.accounts, cleaned (one row per id and per install)
std::string idFrom(const std::string& label);         // an id from a label: lower case, other runs '-', 24 characters
json standardOf(const json& settings);                // the row with exe and home blank, or null
json accountOf(const json& settings, const std::string& id);   // that row, or null: not in Settings (never another's)
json onlyAccount(const json& settings);               // what a request that names none means: the only row, else null
json accountsView(const json& settings);              // [{ id, label }], in the list's order
// a deck's first start with rows for every install (settings.agy.listed unset): the built-in install of an earlier deck
// becomes a row at the top, its id from settings.agy.label. { agy: the settings to keep, added: the row made | null }
json listAll(const json& settings);
// settings.agy as a Settings save leaves it: what is kept (cur) with what the view sent (inc) over it. A view of an
// earlier build sends no `listed`: its list never holds the row in agy's standard place (its built-in account, named by
// `label`), so that row is kept, and a `label` it sends is that row's.
json mergeSaved(const json& cur, const json& inc);
struct Dirs { std::string conversations, status; };
Dirs accountDirs(const json& acct, Env& env, const std::string& home);   // an install's folders (no home of its own: this user's)
EnvList accountEnv(const EnvList& env, const json& acct, bool isWin);    // its home as USERPROFILE / HOME (+ HOMEDRIVE, HOMEPATH)
std::vector<std::string> conversationFiles(const std::string& dir, const std::string& id, Files& files);   // <id>.db, -wal, -shm there
// copy a conversation (+ brain\<id>) into another install's folders, whatever the target has set aside first:
// { copied: [names], setAside: [names] }; throws when the source has no .db
json copyConversation(const std::string& fromDir, const std::string& toDir, const std::string& id, double nowMs, Files& files);

}}}  // namespace deck::core::agy
