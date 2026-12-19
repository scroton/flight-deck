// core/deck/grok.hpp - Grok tiles: xAI's terminal agent `grok` (Grok Build) in a deck tile, the fourth kind (the user
// 2026-12-17: "start working on grok integration"). Built the way the Codex tile was (codex.hpp), but from Grok's
// PUBLIC SOURCE only (github.com/xai-org/grok-build at 2bdd1d6, version 1.0.45, 2026-09-29): no real Grok has been seen
// in a tile. Every fact below names the source file it comes from ("cg/" = crates/codegen/), and the work file
// docs/work/active/2026-12-17-feat-grok-tiles.md lists what only a real session can confirm.
//
// Nothing here runs by itself: no process, no timer. Finding grok is platform::grokExe (one stat).
//
// WHERE GROK KEEPS A SESSION (cg/xai-grok-config/src/paths.rs:61-100; cg/xai-dirs/src/lib.rs:28-49):
//   <GROK_HOME or ~/.grok>/sessions/<the cwd, percent-encoded>/<session id>/
//   summary.json     title (generated_title, else session_summary), info.cwd, current_model_id, reasoning_effort,
//                    session_kind / hidden (a subagent's), num_messages, last_active_at (persistence.rs:1151-1273)
//   events.jsonl     { ts, type, ... }: turn_started, phase_changed, tool_started / tool_completed, permission_requested
//                    / permission_resolved, turn_ended (cg/xai-grok-session-events/src/types.rs, log.rs, tracker.rs)
//   updates.jsonl    { timestamp (unix seconds), method, params: { sessionId, update: { sessionUpdate, ... } } }: the
//                    conversation (user_message_chunk / agent_message_chunk, rewind_marker, task_backgrounded /
//                    task_completed, auto_compact_*, turn_completed; session/storage/mod.rs:671-740, 1530-1655)
//   signals.json     camelCase counters: contextTokensUsed, contextWindowTokens, written at a turn's end (signals.rs:208-245)
//   ~/.grok/active_sessions.json   [{ session_id, pid, cwd, opened_at }]: the sessions a running grok has open, with its
//                    pid (cg/xai-grok-active-sessions/src/lib.rs:16-22). One process can hold several (/new).
// The deck names a new session itself (`-s <uuid>`): nothing is claimed from new files, unlike Codex.
//
// WHAT IS NEVER TYPED INTO A GROK TILE (docs/work: "TYPING"): nothing while it asks for a permission, a question or a
// plan review, nothing during its first-run screens (sign-in, folder trust, a notice), nothing while it works (a
// permission card can come up between two keys, and digits 1-9 answer it), never a second Enter (on an empty composer
// mid-turn it sends the queue and cancels the turn), never Esc, Ctrl+C, Ctrl+O or a lone digit.
#pragma once
#include "seams.hpp"
#include "codex.hpp"
#include <map>
#include <set>
#include <string>
#include <vector>

namespace deck { namespace core { namespace grok {

constexpr double UP_MS = 4000;                       // its screen is taken as drawn this long after its start
constexpr double SCAN_MS = 2000;                     // active_sessions.json at most every 2 s, while a Grok tile runs
constexpr double ENTER_AFTER_MS = 300;               // the one Enter after a prompt's text: its own read batch (event_loop.rs:3610-3715)
constexpr double TITLE_HOLD_MS = 1500;               // "Action Required" blinks while its window is not focused (title.rs:183-196)
constexpr double COMPACT_WAIT_MS = 180000;           // a /compact the deck typed counts as running until its end is written, or this long
constexpr uint64_t FIRST_READ_MAX = 4u << 20;        // a long session resumed: only its last 4 MB is read at first
constexpr size_t TEXT_MAX = 65536;                   // of the newest answer, its last 64 KB is kept

json defaults();                                     // DEFAULT_SETTINGS.grok: { enabled, label, cwd, model, stripEnv }
json settingsOf(const json& s);                      // settings.grok with the defaults filled in, every field cleaned
bool modelOk(const std::string& name);               // a model's name: letters, digits, '.', '_', '-', ':', '/'
bool isSessionId(const std::string& id);             // a UUID

// THE FOLDERS. Grok's home: GROK_HOME when set (used as it is), else ~/.grok.
std::string homeDir(Env& env, const std::string& home);
std::string sessionsDir(Env& env, const std::string& home);   // <home>/sessions
std::string activeFile(Env& env, const std::string& home);    // <home>/active_sessions.json
std::string configFile(Env& env, const std::string& home);    // <home>/config.toml
// The folder a new Grok tile starts in: Settings' folder when it exists and is not the home folder (nor one that holds
// it: CLAUDE.md and AGENTS.md there would be read, cg/xai-grok-config/src/compat.rs:311-318), else <home>/grok (the deck
// makes it). `note`: why Settings' folder was passed over ("" = it was not).
std::string startFolder(const json& s, const std::string& home, Files& files, bool isWin, std::string& note);
bool homeOrAbove(const std::string& dir, const std::string& home, bool isWin);
// the instruction file Grok reads in `dir` or a folder above it up to its git root (CLAUDE.md, CLAUDE.local.md,
// AGENTS.md: read whatever the switches say, docs/12-project-rules.md:28-38), "" = none. A start there is allowed; the
// deck says it in its log.
std::string instructionFile(const std::string& dir, Files& files);
// Where a Grok tile's pause file goes: <its start folder>/.flight-deck/pause (as a Codex tile's: codex.hpp pauseFolder)
std::string pauseFolder(const std::string& startFolder);

// THE FENCE (2026-12-17, decided). Grok applies Claude's settings.json - its permission allow / deny / ask rules,
// defaultMode, and `env` injected into every command it runs - and no variable turns that off; only `[claude_compat]
// imported = true` in Grok's own config.toml does (cg/xai-grok-config/src/claude_import.rs:26-37;
// cg/xai-grok-permission-rules/src/claude_settings.rs:310-411). So while such a file exists (~/.claude/settings.json or
// settings.local.json, or one in the start folder's .claude up to its git root) and config.toml does not say so, the
// deck starts NO Grok tile: fence() is the words why and the one line to add ("" = it may start). The deck never writes
// Grok's configuration itself.
bool claudeImported(const std::string& configToml);
// `[compat.claude]` with skills, rules, agents, mcps, hooks and sessions all false (Grok's guide, 05-configuration
// "Harness compatibility"): Claude's skills, rules, agents, MCP servers, hooks and sessions kept out
const std::vector<std::string>& compatClaudeCells();
bool compatClaudeOff(const std::string& configToml);
// ownHome: a Grok account's folder of its own (its GROK_HOME, 2026-12-17; "" = Grok's default, as before): ITS
// config.toml is read, and it must hold both blocks, [claude_compat] imported = true and [compat.claude] all false; the
// words say which to add, and where
std::string fence(Env& env, const std::string& home, const std::string& startFolder, Files& files, const std::string& ownHome = std::string());

struct Launch { std::string file; std::vector<std::string> args; EnvList env; };
// A new session: `grok --cwd <folder> -s <newId> --permission-mode default --no-leader --no-auto-update [-m <model>]`
// (cli.rs:421, 581, 679, 723, 759, 513); one to resume: `--resume <id>` in the place of `-s`. On a Mac also `--sandbox
// workspace`; never on Windows, where it does nothing (cg/xai-grok-sandbox/src/lib.rs:189-260). Never --yolo,
// --always-approve, --dangerously-skip-permissions, acceptEdits or auto. The environment: the strip list gone, and
// Grok's reading of Claude's, Cursor's and Codex's files, its telemetry, trace upload and feedback asks switched off.
Launch launch(const std::string& exe, const std::string& newId, const std::string& resumeId, const EnvList& env, const json& settings, bool isWin, const std::string& cwd);
const std::vector<std::string>& offEnv();             // the variables set to "false" at every start

// ---- which folder is a session's
std::string encodeCwd(const std::string& cwd);        // urlencoding::encode: every byte but A-Z a-z 0-9 - _ . ~ as %XX
// <sessions>/<encodeCwd(cwd)>/<id> when it is there, else the first <sessions>/<any>/<id> (a long path's folder is a
// hash: paths.rs:61-80), "" = none yet
std::string sessionFolder(const std::string& sessionsDir, const std::string& id, const std::string& cwd, Files& files);

// ---- the sessions a running grok has open (active_sessions.json)
struct Active { std::string id, cwd; uint32_t pid = 0; double openedAt = 0; };
std::vector<Active> activeOf(const std::string& text);
// After /new (or /resume) inside a tile its process opens another session (lifecycle.rs:340-348; the old one stays a
// live tab): the newest one this pid has open, opened after `since`, when it is not `current` ("" = stay)
std::string followOf(const std::vector<Active>& list, uint32_t pid, const std::string& current, double since);

// ---- what a session's files say, carried from read to read (only what is new is read and parsed)
struct Prompt { double at = 0; std::string text, answer; double answerAt = 0; };   // a person's prompt and the answer after it
struct View {
  bool started = false;
  // summary.json, read again when its size or time moved
  uint64_t sumSize = 0; double sumMtime = 0;
  std::string title, cwd, model, effort, kind; bool hidden = false; double lastActive = 0;
  // signals.json: what the conversation holds and may hold (0 = not known)
  uint64_t sigSize = 0; double sigMtime = 0;
  double ctxTokens = 0, ctxWindow = 0;
  // events.jsonl
  uint64_t evOffset = 0; bool evStarted = false;
  bool busy = false; double turnAt = 0, doneAt = 0;
  int perms = 0;                                     // permission_requested without its permission_resolved
  std::map<std::string, int> tools;                  // tool_started without its tool_completed, by name
  // updates.jsonl
  uint64_t upOffset = 0; bool upStarted = false;
  std::vector<Prompt> prompts; size_t promptBase = 0;   // the person's prompts (the newest 64), counted from promptBase
  bool inUser = false, seenIndex = false; int64_t runIndex = -1;   // the rewind count (storage/mod.rs:1008-1050)
  bool textBreak = false;                            // something else came between two answer pieces
  std::string firstPrompt;                           // the first prompt's first line (a title for want of one)
  std::string lastText; double textAt = 0;           // the newest answer that survives a rewind
  bool hasPrompt = false; double promptAt = 0; std::string promptKind;   // the newest prompt: when, and "pause" | "resume" | "other"
  std::map<std::string, double> jobs;                // task_backgrounded without its task_completed: task id -> when
  double compactedAt = 0;                            // the newest compaction's end (auto_compact_completed / _failed / _cancelled)
  double lastAt = 0;
};
void applyEvent(View& v, const std::string& line);    // one line of events.jsonl
void applyUpdate(View& v, const std::string& line);   // one line of updates.jsonl
void applySummary(View& v, const std::string& text);  // summary.json
void applySignals(View& v, const std::string& text);  // signals.json
View readView(const std::string& dir, const View* prev, Files& files);   // the session folder: what is new in it
// what it waits for while its turn runs: "permission" | "question" (ask_user_question) | "plan" (exit_plan_mode) | ""
std::string waitingFor(const View* v);
json contextOf(const View* v);                        // codex::contextFor over its signals: percent USED, Codex's three levels
std::vector<std::string> jobsOf(const View* v, double startedAt);   // background tasks still running that THIS process started
codex::Checkpoint checkpointOf(const View* v, double askedAt, std::string& why);   // codex.hpp's rule (its prompt's time is whole seconds)

// ---- its screen
// Grok's window title (OSC 0, title.rs:20-250, config.rs:67-85): "⚠ Action Required - ⠋ - <activity> - <name> - grok"
// while a PERMISSION waits (never for a question or a plan review), else without the first part. 1 / 0 = the newest whole
// title says so / does not, -1 = no title in it.
int actionRequired(const std::string& drawn);
std::string plainTitle(const std::string& title);    // its own name off an idle title ("<name> - grok"), "" for any other
// one of its first-run screens is the newest thing it drew (views/welcome/mod.rs:780-1090, consent.rs): sign-in, folder
// trust, a notice to accept, no access for the account
// (over once a composer is drawn after it: its placeholder, or, since 1.0.112 has none, its footer "Shift+Tab:mode")
bool gateVisible(const std::string& recent, bool open = false);   // open: its session is open already
// its usage-limit card is up (app/dispatch/billing.rs: "You hit your weekly limit." ...), the composer's footer not drawn after
// it. Nothing in its files says so (the turn ended with an error), and Enter there chooses "Upgrade tier", a digit any row
bool limitVisible(const std::string& recent);
// its weekly allowance as the composer's footer last drew it ("Weekly limit left: 5%", seen on 1.0.112): the newest such
// line whole in `recent` -> percent LEFT (0..100); false = none drawn (the words may stand between colour escapes)
bool weeklyLeft(const std::string& recent, double& left);
// that reading as a usage bar, the shape a Codex tile's take: { session: null, week: { used, left, resetsAt: null }, at,
// seen: true } - dated by when it was SEEN (Grok says no reset time there)
json weeklyUsage(double left, double seenAt);
// its session's composer is drawn ("Build anything", the empty prompt's placeholder: views/prompt_widget/mod.rs:3344; the
// home screen's says "Type a message...", views/welcome/prompt.rs:31) with no first-run screen after it: its session is open
// (1.0.112 draws no placeholder, but its footer "Shift+Tab:mode", which is there only while the prompt has the focus
// (actions/defaults.rs CycleMode, When::PromptFocused). A RESUMED session is named in active_sessions.json only once its
// first prompt goes in, so for it the footer is the one sign)
bool composerVisible(const std::string& recent);
// a tile's turn: "off" | "starting" | "setup" | "waiting" | "busy" | "idle". `open` = its session is open in its process
// (active_sessions.json names it, or this process wrote a turn): until then a tile that is up shows a first-run screen
std::string turnOf(bool running, double startedAt, double now, const View* view, bool gate, bool approval, bool open, bool compacting = false);
// What the deck types for a prompt's text: on Windows ONE line, its line ends as blanks and no escape at all (the
// console hands keys over, and an Enter inside the text would send part of it, a line feed comes as Ctrl+Enter:
// event_loop.rs:3510-3715); elsewhere a bracketed paste (crossterm reads it as one paste). Either way a blank goes after a
// last backslash (Enter would make a new line) and after a last word that starts with @ (its file list would take Enter).
std::string typed(const std::string& text, bool isWin);

}}}  // namespace deck::core::grok
