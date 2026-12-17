// core/deck/codex.hpp — Codex tiles: OpenAI's terminal agent `codex` (the Codex CLI) in a deck tile, at the level of the
// first Gemini tile (docs/work/active/2026-12-16-feat-codex-tiles.md; 2026-12-16: "having it integrated into the
// native deck is top priority"). Written for the core first: the Electron deck has no twin of this file yet, so its
// checks are C++ (core/test/deck/codex_test.cpp), not a fixture made from JavaScript.
//
// Nothing here runs by itself: no process, no timer. Finding codex is platform::codexExe (one stat); a deck that finds
// none shows no button (deck.cpp). What the deck knows of a Codex session it reads from the session file Codex itself
// writes ("rollout" file, facts of codex-cli 0.178.0, 2026-12-16):
//   <CODEX_HOME or ~/.codex>/sessions/YYYY/MM/DD/rollout-<local time of the start>-<session id>.jsonl
// - the file is BORN AT THE FIRST PROMPT, not at the start; its first line (`session_meta`, about 22 KB) names the folder
//   the session runs in (`payload.cwd`) within its first kilobyte;
// - one JSON object a line: { timestamp, type, payload }. `event_msg` payloads carry the turn: `task_started`,
//   `task_complete` (`last_agent_message`), `turn_aborted`, `token_count` (`rate_limits.primary` = the 5 hour window,
//   `.secondary` = the week: `used_percent`, `resets_at` in epoch seconds; `plan_type`), `item_completed` (`item.type`
//   `UserMessage` / `AgentMessage`, `item.content[0].text`); `turn_context` carries `model` and `effort`;
// - Windows does not move the file's time or listed size while Codex holds it open: the reader asks for the bytes past
//   its offset at every look and never trusts a stat;
// - the session's own name ("thread name") is in <CODEX_HOME>/session_index.jsonl, a line { id, thread_name, updated_at }
//   written a few seconds after the first prompt, and again whenever it changes (the last line for an id wins).
#pragma once
#include "seams.hpp"
#include <map>
#include <set>
#include <string>
#include <vector>

namespace deck { namespace core { namespace codex {

constexpr double UP_MS = 4000;                       // Codex's screen is taken as drawn this long after its start
constexpr double SCAN_MS = 2000;                     // the sessions folder at most every 2 s, and only while a tile waits
constexpr double CLAIM_BEFORE_MS = 2000;             // a file born this long before the tile's start is still its own
constexpr double ENTER_BEFORE_MS = 2000, ENTER_AFTER_MS = 30000;   // two tiles in one folder: the file follows an Enter this closely
constexpr double CLAIM_ANY_MS = 60000;               // ...and after this long the earliest-started tile takes it
constexpr size_t BLOCKED_WHY_MAX = 160;              // how much of a "CHECKPOINT BLOCKED ..." line the tile repeats (UTF-16 units)
constexpr uint64_t FIRST_READ_MAX = 4u << 20;        // a long session resumed: only its last 4 MB is read at first

const std::vector<std::string>& secretEnv();          // the names a Codex session never gets (as a Gemini tile's)
json defaults();                                     // DEFAULT_SETTINGS.codex: { enabled, label, cwd, profile, stripEnv }
json settingsOf(const json& s);                      // settings.codex with the defaults filled in, every field cleaned
// the folder a new Codex tile starts in: Settings' folder when it exists, else ~/codex when it exists, else home
std::string startFolder(const json& s, const std::string& home, Files& files);
// Where a Codex tile's pause file goes: <its start folder>/.flight-deck/pause (2026-12-16). Codex may write only inside its
// own folders, so a file beside the deck's state folder was refused every time ("PAUSE BLOCKED"). The deck makes it
// when it sends the PAUSE (deck_codex.cpp codexPauseFolder), with <start folder>/.flight-deck/.gitignore holding `*`,
// so that nothing of it shows in a repository the session works in.
std::string pauseFolder(const std::string& startFolder);
std::string homeDir(Env& env, const std::string& home);        // CODEX_HOME, else ~/.codex
std::string sessionsDir(Env& env, const std::string& home);    // CLAUDE_DECK_CODEX_SESSIONS (a test's folder), else <homeDir>/sessions
std::string indexFile(Env& env, const std::string& home);      // the session_index.jsonl beside that folder
bool isSessionId(const std::string& id);                       // a UUID
bool profileOk(const std::string& name);                       // a profile's name: letters, digits, '.', '_', '-' (it becomes a file name)
EnvList stripEnv(const EnvList& env, const json& names, bool isWin);
// the npm package's own folder when `exe` is the program inside it (...\node_modules\@openai\codex\node_modules\
// @openai\codex-<platform>\vendor\<triple>\bin\codex[.exe]), else "". Codex's npm launcher (bin/codex.js) does nothing
// but name that folder and the package manager in the environment before it starts this program.
std::string packageRoot(const std::string& exe);

struct Launch { std::string file; std::vector<std::string> args; EnvList env; };
// `codex --no-daemon [-p <profile>] -C <folder>`, or `codex resume <id> --no-daemon [-p <profile>] -C <folder>`.
// --no-daemon: the tile's Codex runs its own server, so it has THIS start's settings and environment, not those of a
// background server another Codex window left running. Never --dangerously-bypass-approvals-and-sandbox, never
// --approve-for-me, never a sandbox flag: the profile (Codex's own config layer) says what the session may do.
Launch launch(const std::string& exe, const std::string& sessionId, const EnvList& env, const json& settings, bool isWin, const std::string& cwd);

// ---- which session file is a tile's
using FileTimes = std::map<std::string, double>;      // session file path -> born (ms)
std::string rolloutId(const std::string& name);       // the id in "rollout-<time>-<id>.jsonl", "" for another name
// the session files of the newest `days` day folders: one list a folder, a stat for each file not in `known` (a week:
// the folder is the day the session STARTED, and a tile can be prompted for the first time days after its start)
FileTimes listRollouts(const std::string& sessionsDir, const FileTimes& known, Files& files, int days = 7);
std::set<std::string> seenIds(const FileTimes& files);   // their ids, lower case
std::string findRollout(const std::string& sessionsDir, const std::string& id, Files& files);   // a session's file, wherever it is ("" = none)
std::string rolloutCwd(const std::string& file, Files& files);   // `session_meta`'s cwd, read off the file's first 8 KB ("" = not there yet)
bool sameFolder(const std::string& a, const std::string& b, bool isWin);

// A tile holds the first session file that appears after its start, in its own folder, that no tile holds. With two
// such tiles in one folder the file goes to the one an Enter was typed into just before it was born.
struct ClaimTile { std::string id, session, cwd; double startedAt = 0; bool hasSeen = false; std::set<std::string> seen; std::vector<double> enters; };
struct Claim { std::string id, session, file; };
std::vector<Claim> claimSessions(const std::vector<ClaimTile>& tiles, const FileTimes& files, double now, bool isWin, Files& fs);

// ---- what a session file says, carried from read to read (only what is new is read and parsed)
struct View {
  uint64_t offset = 0;                               // read up to here (always the start of a line)
  bool started = false;                              // the first read was made
  std::string title;                                 // the first prompt's first line
  std::string lastText; double textAt = 0;           // the newest answer
  bool busy = false, waiting = false;                // a turn runs; it stands still on a question to its person (request_user_input)
  std::string waitCall;                              // ...that question's call id: its output is the answer
  // a question Codex asked while it went on working (request_user_input_async: its call is "accepted" at once): open
  // until the person's next prompt. The deck's own PAUSE / RESUME is no answer to it, so it outlives a deck restart.
  // (nor is any other prompt of the deck's own: Prepare for compaction, the carry-on, End session). `answeredAt` = the
  // person's newest prompt. The deck saves the open question with the tile: a long file's beginning is not read again.
  bool asked = false; double askedAt = 0; std::string question; double answeredAt = 0;
  // ...and its options (2026-12-17: the tile shows them as buttons): the first question's, each one line, when its call
  // asks ONE question - several questions in one call have no one-line answer, so none (the question then says how many)
  std::vector<std::string> options;
  // what its commands left running: the number Codex gave each -> when it was first said to run on. A command's
  // `session_id` (its output has no exit code), closed by its CommandExecution record, which comes after the turn too;
  // or "cell N", a script still running, closed by the `wait` that does not say it runs on.
  std::map<std::string, double> jobs;
  std::map<std::string, std::string> waitCells;      // a `wait` call's id -> the cell it waits for
  double turnAt = 0, doneAt = 0;                     // when the newest turn began / the newest one ended
  // the newest prompt a person sent it: when, and what it is - "pause" | "resume" | "other" (session/transcript.hpp
  // promptKind: Pause / Resume follow a Codex tile by it, as they do a Gemini tile's; pause.hpp)
  bool hasPrompt = false; double promptAt = 0; std::string promptKind;
  std::string model, effort;                         // `turn_context`
  json usage;                                        // usageOf(the newest rate_limits), else null
  double compactedAt = 0;                            // when its context was last compacted (0 = never read)
  double ctxTokens = 0, ctxWindow = 0;               // what the conversation holds (the newest answer's tokens) and may hold: both as Codex reports them; 0 = not known (after a compaction until its next answer)
  double lastAt = 0;                                 // the newest record's time
};
View rolloutView(const std::string& file, const View* prev, Files& files);
void applyLine(View& v, const std::string& line);     // one line of the file (rolloutView's step; the tests call it)
// Prepare for compaction's first prompt asks a Codex session to end its answer with the line CHECKPOINT READY, or to say
// CHECKPOINT BLOCKED: the /compact and the carry-on behind it go in only after the first (held.hpp `checkpoint`).
bool checkpointReadyLine(const std::string& text);    // its last line that is not blank (a ``` or ** around it left out) is exactly that
// What the answer to a checkpoint prompt typed at `askedAt` says. Asked only while the tile is IDLE (turnOf), so a view
// that still says busy is a turn its process did not live to end. Waiting: that prompt, or the end of its turn, is
// not in the file yet. NotReady: `why` is the words for the tile.
enum class Checkpoint { Waiting, Ready, NotReady };
Checkpoint checkpointOf(const View* view, double askedAt, std::string& why);
// the same rule over the five facts it reads, for another kind's own view (a Grok tile's: grok.hpp)
Checkpoint checkpointFrom(bool hasPrompt, double promptAt, bool busy, double doneAt, const std::string& lastText, double textAt, double askedAt, std::string& why);
// { session: { used, resetsAt }, week: { used, resetsAt }, plan, at } - the shape a Gemini tile's bars take - or null
json usageOf(const json& rateLimits, double at);
// The conversation's context, in percent USED of the window the session reports (as a Claude tile's bar; Codex's own
// footer says what is left): { used, tokens, window, level } or null. The levels are Codex's own proposal (2026-12-16,
// provisional): "yellow" from min(400k tokens, 70 %) on = prepare for compaction, "red" above min(500k, 85 %) = compact
// at the next safe moment, else "green". ~/.codex's status line program on the owner's PC has the same rule.
json contextOf(const View* view);
// that rule itself, for any kind that reports its tokens and its window (a Grok tile's: grok.hpp contextOf); null when the window is not known
json contextFor(double tokens, double window);
// the session's own name: the last line of session_index.jsonl for this id ("" = none)
std::string threadName(const std::string& indexText, const std::string& id);

// Codex's own setup screen on Windows ("Input disabled until setup completes." / "Set up the Codex agent sandbox"):
// nothing typed reaches the session while it is up. Read off what the tile last drew: the newest of that screen's
// lines against the newest of its composer's ("Ask Codex to do anything", "? for shortcuts": seen live 2026-12-16).
bool setupVisible(const std::string& recent);
// Codex waits for its person's yes or no to a command: while that prompt is up, and only then, its window title starts
// "[ ! ] Action Required" (or "[ . ]": it blinks; seen live 2026-12-16, 0.178.0). Its session file says NOTHING then.
// `drawn` = some of what the tile drew: 1 / 0 = its newest whole title (OSC 0 / 2) says so / does not, -1 = no title in it.
// At that prompt the keys y, p, Esc and Enter ANSWER it: the deck types nothing into the tile until it is gone.
int actionRequired(const std::string& drawn);
bool deckPrompt(const std::string& text);               // a prompt that starts as one of the deck's own for Codex does (prompts.hpp codex.prep / compact / carry-on / end)
std::string plainTitle(const std::string& title);      // a title without that start and without the working mark (one braille sign)
// the jobs still running that THIS process started (one that ended took its commands with it), by Codex's own numbers
std::vector<std::string> jobsOf(const View* view, double startedAt);
// a tile's turn: "off" | "starting" | "setup" | "waiting" | "busy" | "idle". Without a session file yet (never
// prompted) a tile that is up is idle.
std::string turnOf(bool running, double startedAt, double now, const View* view, bool setup, bool approval = false);
// the turn as the views show it: at its prompt with a question of its own still open, a tile is waiting for its person too
// (what may be TYPED goes by turnOf: a prompt the person queued is an answer)
std::string shownTurn(const std::string& turn, const View* view);

}}}  // namespace deck::core::codex
