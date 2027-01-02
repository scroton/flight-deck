// core/deck/deck_impl.hpp — Deck::Impl, shared by deck.cpp (tiles, processes, clients, the call table) and
// deck_more.cpp (hibernation, restart when quiet, triggers, sessions elsewhere / past, moves). Private to core/deck.
#pragma once
#include <mutex>
#include "onedeck.hpp"
#include "owntiles.hpp"
#include "agy.hpp"
#include "codex.hpp"
#include "grok.hpp"
#include "agentlists.hpp"
#include "providers.hpp"
#include "accountrules.hpp"
#include "deck.hpp"
#include "hash.hpp"
#include "asks.hpp"
#include "cloud.hpp"
#include "deskopen.hpp"
#include "driverrule.hpp"
#include "held.hpp"
#include "presence.hpp"
#include "remote.hpp"
#include "remoterule.hpp"
#include "restorerefresh.hpp"
#include "pause.hpp"
#include "prompts.hpp"
#include "skills.hpp"
#include "skilldrafts.hpp"
#include "auditors.hpp"
#include "edition.hpp"
#include "platform.hpp"
#include "startup.hpp"
#include "trustscreen.hpp"
#include "tilemodel.hpp"
#include "launchpages.hpp"
#include "links.hpp"
#include "board.hpp"
#include "diverge.hpp"
#include "statefile.hpp"
#include "transcript_page.hpp"
#include "usage.hpp"
#include "util.hpp"
#include "viewer.hpp"
#include "../model/layout.hpp"
#include "../session/jsutil.hpp"
#include "../session/livestate.hpp"
#include "../session/meta.hpp"
#include "../session/replay.hpp"
#include "../session/transcript.hpp"
#include "../input/composer.hpp"

#include <deque>
#include <map>
#include <optional>
#include <set>

namespace deck { namespace core {
struct Account;
struct AccountFiles;                        // deck.cpp: what refreshAccounts reads for one account
// deck.cpp: Claude Code's own records and transcripts, read with nothing of the deck's (so a Worker's job may)
std::string findTranscriptIn(Files& files, const std::string& configDir, const std::string& sessionId);
// `sig`: everything the answer was made of (each file's name and text, and whether its pid was alive), for "did it change"
session::LiveMap readLiveOf(Files& files, ProcessList& procs, const std::vector<Account>& accounts, std::string* sig = nullptr);

namespace js = deck::session::js;
using deck::session::TileState;

constexpr double META_INTERVAL_MS = 2000;
constexpr double SPAWN_GAP_MS = 400;
constexpr double ACCOUNT_REFRESH_MS = 60000;
constexpr double HIBERNATE_TICK_MS = 30000;
constexpr double QUIET_TICK_MS = 2000;
constexpr double RESTORE_REFRESH_TICK_MS = 2000;      // main.js RESTORE_REFRESH_TICK_MS
constexpr double PAUSE_TICK_MS = 2000;                // main.js PAUSE_TICK_MS
constexpr double AUDITOR_TICK_MS = 2000;              // main.js AUDITOR_TICK_MS (auditors.hpp)
constexpr double SHELL_HOST_TICK_MS = 3000;
constexpr double UPDATE_CHECK_MS = 30000;
constexpr double USAGE_TICK_MS = 10000;
constexpr double AGY_START_MS = 20000;     // how long a Gemini tile without a conversation counts as still starting (deck_agy.cpp agyStarting)
constexpr double HELD_TICK_MS = 2000;      // lib/queue.js start(): how often the held prompts are looked at (5 s until 2026-12-07)
constexpr double TRIGGER_INBOX_MS = 4000;
constexpr double TRIGGER_PARTIAL_MS = 10000;   // an inbox file that is not all there yet is kept this long (lib/triggers.js PARTIAL_KEEP)
constexpr double DESK_INBOX_MS = 1500;                 // lib/deskopen.js start(pollMs = 1500)
constexpr double EXIT_WATCHDOG_MS = 8000;              // main.js armExitWatchdog
constexpr size_t CLOUD_TASK_MAX = 24000;               // main.js CLOUD_TASK_MAX

inline json optJ(const std::optional<std::string>& s) { return s && !s->empty() ? json(*s) : json(); }
inline json numJ(double d) { return d == std::floor(d) && std::fabs(d) < 9e15 ? json((int64_t)d) : json(d); }

extern const char* const kAskGuestReason;            // why a guest deck refuses askDone / askDraft / askClear
extern const char* const kNoClaude;
extern const char* const kSkillDraftsEnv;             // CLAUDE_DECK_SKILL_DRAFTS: where a Codex, Gemini or Grok tile writes a draft skill (deck_skilldrafts.cpp)
extern const char* const kAgentAsksEnv;               // CLAUDE_DECK_ASKS: a Codex or Grok tile's own ask folder (deck_agentasks.cpp)
extern const char* const kAgentAsksReader;            // how Done's one line tells a Codex or Grok session to read its answers                  // a Claude tile with no Claude Code on this computer (deck_programs.cpp)
bool terminalReply(const std::string& s);            // main.js TERMINAL_REPLY
bool usageNotice(const std::string& text);           // main.js USAGE_NOTICE
std::string cleanTriggerName(const std::string& name);   // lib/triggers.js cleanName ("" = not a name)

// main.js trustWatch. `screen`: the tile's screen as the core keeps it while the watch runs with the setting on
// (trustscreen.hpp; 2026-12-17, audit row A8): read first, as Electron reads its renderer's (probeTrust); `byStream` = the
// screen never showed what the output did, so the output stream is read as before (trustCycle). lastOutputAt: the
// newest piece of output; keyAt: the deck's last key into the dialog; misses: looks in a row with no prompt on screen.
// nudged: the stream cycle has moved the pty a column off the tile's own size to get a full repaint (it goes back on
// every way out: D::trustEnd); baseCols / baseRows: the pty's size before its first nudge (the own size of a tile whose
// pane has said none yet).
struct TrustWatch { std::string text; bool done = false; double since = 0; bool answering = false; int tries = 0; bool entered = false; int quiet = 0; double answerSince = 0;
  std::unique_ptr<TrustScreen> screen; bool byStream = false; double lastOutputAt = 0, keyAt = 0; int misses = 0;
  std::string odd;   // the last look: the prompt and its marker on screen, a row under the marked option not the dialog's (said when it gives up)
  OddLooks oddLooks; bool tolerant = false;   // the same such screen for TRUST_ODD_LOOKS looks: the dialog, with a row the deck does not know (startup.hpp)
  bool nudged = false; int baseCols = 0, baseRows = 0;
  // until the session OPENS (2026-12-17, the user: a large session moved to another account sat on the prompt, unanswered:
  // the move and the load took minutes, and the watch ended two minutes after the tile's start). There is no clock on the
  // watch: it ends when the session has opened (D::trustOpened: its input box on the screen, its record of this run
  // alive, a record it wrote in this run), a person typed into the tile, or the process is gone. rounds: answerings
  // given up (40 looks / two minutes each); a new paint of the prompt starts another, at most 3. waitsForPerson: given up
  // with the prompt maybe still up: the tile is shown waiting ("startup: trust prompt"). openLookAt / openLookDue: the
  // input-box look, at most every 250 ms while output comes (and once 260 ms after the last piece).
  int rounds = 0; bool waitsForPerson = false; double openLookAt = 0; bool openLookDue = false; };

struct Tile {
  TileState s;
  std::string linkKey;                     // CLAUDE_DECK_TILE_KEY of this start (links.hpp): memory only, never in tiles.json
  session::Replay replay;
  session::Utf8Decoder decoder;
  std::unique_ptr<Pty> pty;
  uint64_t gen = 0;                        // which process the tile holds: events of an older one are dropped (`tile.pty !== p`)
  uint32_t pid = 0;
  double createdAt = 0;
  // a terminal that runs a page's commands (deck_run.cpp): never kept over a restart; runPage = the page while it runs
  bool oneRun = false; std::string runWord; bool runOk = false; std::string runPage; size_t runRows = 0; bool runTool = false;
  std::unique_ptr<session::TranscriptTail> tail;
  std::string tailFile; uint64_t tailOffset = 0;
  // a long stretch of it is being read on the shell's worker (seams.hpp Worker): `tail` stays as it was until the
  // answer comes (tailJob names the read; an answer to an older one is dropped)
  bool tailBusy = false; uint64_t tailJob = 0;
  bool hasPending = false; int pendCols = 0, pendRows = 0; int resizeTimer = 0;
  bool nudging = false;                    // nudgeTile's one-column kick is under way (its 100 ms): the size heal leaves it be
  // the note "think about compacting" (deck_more.cpp compactNudgeTick): 0 = not looked at yet, 1 = under the size (the
  // note goes in when it passes), 2 = said for this fill; and when it was last held.
  // (3 = the second, firmer note was said too: 0.9.16)
  int compactNote = 0; double compactNoteAt = 0;
  // the context figure the note goes by, and when the deck saw it change (0 = it was there at the first look: its age is
  // not known). A figure older than the turn that runs is no measure of it: a /compact at work, or one just done.
  double compactCtx = -1, compactCtxAt = 0;
  bool compactNoted = false;               // ...2, kept with the tile (tiles.json `compactNoted`): a restart of the deck knows it
  bool compactNoted2 = false;              // ...3 (`compactNoted2`)
  std::string sizeSaid;                    // the last "[size]" fault said for it (said once until it changes)
  bool hasLastSize = false; int lastCols = 0, lastRows = 0;
  bool resumable = false; double resumableAt = 0;
  // a move under way (main.js tile.movePending): the account it left and when; a quick non-zero exit puts it back
  std::optional<std::string> movePendingFrom; double movePendingAt = 0;
  std::string movePendingTo;               // ...and the account it was going to (a refusal's strip names it)
  json diverged;                           // a move refused as DIVERGED: both copies, for the strip (diverge.hpp); null = none
  ClaudeLaunch lastLaunch;
  bool inShell = false;                    // shellTookSession: the pty is a shell with Claude running inside it
  // lib/tilefollow.js: the claude.exe this start runs, learned from its record (pid + procStart); `direct` = the pty IS
  // claude.exe (its pid writes sessions/<pid>.json); followRefused = the id last refused (another tile holds it)
  bool direct = false, claudeBound = false; double claudePid = 0; json claudeProcStart;
  std::optional<std::string> followRefused;
  // The name a tile keeps through a branch Claude Code named by itself (keepBranchTitle): titleKept = the name,
  // titleKeptFor = the session id it is kept for (the one the tile followed to, or the branch whose parent was looked
  // up); branchLooked = the branch whose parent was looked up and has no name. Kept in tiles.json as `titleKept`.
  std::string titleKept, titleKeptFor, branchLooked;
  // A /rename in the session after the tile was given a name of its own (by hand, by a start page): the last name
  // given wins (2026-12-30; renameWins). nameOver = the session's own name (its newest custom-title record,
  // "" = none) as it was when the tile got its name; a custom-title that differs from it is a newer /rename, and
  // the tile takes it. nameOverKnown false = not known (a tile an earlier deck saved, a session the tile has just
  // followed to, a name given before the transcript was read): the first one read is taken as it, and changes
  // nothing. Kept in tiles.json as `nameOver`.
  bool nameOverKnown = false; std::string nameOver;
  std::unique_ptr<StartupWatch> startup;
  std::unique_ptr<TrustWatch> trust;
  json meta;                               // t.meta: what the last pass published
  // the same-session guard (onedeck.hpp holderOf): its session is live in another process, so it was not resumed here.
  // "deck" = the other Claude Deck has it, "terminal" = a Claude process outside both decks (elsewherePid)
  std::string elsewhere; double elsewherePid = 0; int elsewhereTries = 0;
  // a Gemini (agy) tile (agy.hpp; main.js spawnTile's agy branch): the conversation it resumes ("" until its first prompt,
  // or --remote-control, made one), the folder's files at this start (never claimed), its first Enter since this start,
  // what this process's statusLine wrote, its transcript's title and last message, and its permission prompt
  std::string agyConversation;
  std::vector<std::string> agyDirs;        // the --add-dir folders of this start (the pause files' folder; an auditor's inbox)
  std::string agyAccount;                  // its Gemini account: the id of its row in settings.agy.accounts (agy.hpp "Gemini accounts")
  // No account is a fallback (2026-12-08): a tile whose account is no longer in Settings is kept, not started, and
  // says so (meta accountGone). What its account last was is remembered, so a row that only changed its keyword is found
  // again by its folder, and a move away from a gone account still knows where the conversation lives.
  bool accountGone = false;
  std::string accountDir;                  // a Claude tile: the folder its account lives in (the launch that last worked)
  std::string agyHome; bool agyHomeKnown = false;   // a Gemini tile: its account's home folder ("" = this user's own)
  bool agyHasSeen = false; std::set<std::string> agySeen;
  double agySubmitAt = 0, agyScanAt = 0; bool agyRc = false;
  std::optional<agy::Status> agyStatus;
  uint64_t agyStart = 0; bool agyStatusRead = false;   // this start's number (Impl::agyStarts); its status file looked at since
  bool agyHasView = false; agy::View agyView;
  agy::OwnTitle agyOwnTitle;               // the name its session gave itself (agy.hpp ownTitle), empty = none
  agy::OwnTitle agyRenamed;                // the name agy keeps for the conversation: the person's /rename in the pane, or agy's own short name (agy.hpp renamedTitle)
  // a Gemini tile's title: the session's own name, else agy's name for the conversation, else its first prompt's first
  // line (main.js agyTitleOf has the first and the last). The session's own name stays ahead: agy names EVERY
  // conversation by itself, and that name would hide each session's own title
  agy::RenameBy agyRenameBy;               // whether that name is the person's: agy's history holds their /rename of it (agy.hpp renameBy; 0.9.14)
  // the person's /rename in the pane; else the session's own line; else the name agy made up; else the first prompt's first line
  std::string agyTitle() const {
    if (agyRenameBy.person && !agyRenamed.title.empty() && agyRenameBy.title == agyRenamed.title) return agyRenamed.title;
    return !agyOwnTitle.title.empty() ? agyOwnTitle.title : !agyRenamed.title.empty() ? agyRenamed.title : agyHasView ? agyView.title : std::string();
  }
  bool agyWaiting = false; std::string agyTail; double agyQuietUntil = 0, agyWaitSince = 0;
  std::string agyRecent;                   // the newest 64 KB it wrote: its screen, read only without the statusLine bridge (agy.hpp busyVisible)
  std::optional<bool> agyRemote;           // its OWN remote control: on / off; none = as Settings (agy.hpp planRemote; 2026-12-11)
  // its agy's standard error goes to this file, not its pane (seams.hpp PtySpawn::stderrFile; 2026-12-11)
  std::string agyErrFile; double agyErrCheckedAt = 0; uint64_t agyErrRead = 0; bool agyRcRefused = false;
  // a Codex tile (codex.hpp; kind "codex", 2026-12-16): the session it resumes ("" until its first prompt made one), the
  // session files that were there at this start (never claimed), the Enters typed into it while it holds none, the
  // session file once it has one and what it says, the session's own name, and what it last drew (its setup screen)
  std::string codexSession, codexFile;
  bool codexHasSeen = false; std::set<std::string> codexSeen; std::vector<double> codexEnters; double codexScanAt = 0;
  bool codexHasView = false; codex::View codexView;
  uint64_t codexStart = 0; bool codexLooked = false;   // this start's number (Impl::codexStarts); a look of its files came back since
  double codexAskAt = 0; std::string codexAskText;   // the question it has open, saved with the tile (tiles.json codexAsked)
  std::vector<std::string> codexAskOptions;          // ...and its options (codex.hpp View::options)
  std::string codexName; double codexNameAt = 0;
  std::string codexRecent; bool codexApproval = false;   // ...and whether its newest window title says it waits for a yes or no to a command (codex.hpp actionRequired)
  std::string codexTitle() const { return !codexName.empty() ? codexName : codexHasView ? codexView.title : std::string(); }
  // a Grok tile (grok.hpp; kind "grok", 2026-12-17): the session it holds (the deck names it at its first start, `-s`;
  // later starts resume it), whether that session was ever opened (else a start names a fresh one), its folder once
  // found and what its files say, whether its process has its session open yet (its first-run screens are past), the
  // /compact the deck typed and when, and what it last drew (its first-run screens, its window title)
  std::string grokSession, grokDir; bool grokMade = false;
  double grokScanAt = 0; bool grokHasView = false; grok::View grokView;
  uint64_t grokStart = 0; bool grokLooked = false;     // this start's number (Impl::grokStarts); a look of its session came back since
  bool grokOpen = false; double grokCompactAt = 0; std::string grokRefused;
  std::string grokRecent; bool grokApproval = false; double grokApprovalAt = 0;
  // what was last written into its terminal, for its kind's "\ then Enter" (core/input/newline.hpp; deck_keys.cpp): every
  // write is watched (watchWrites); personWriting = the write going on is the person's own (personWrite)
  input::BackslashEnter typedKeys; bool personWriting = false;
  input::ComposerGuess composer;           // ...and what its prompt holds, as counted (core/input/composer.hpp): an answer the deck types goes in only when empty
  std::string grokTitle() const { return grokHasView ? (!grokView.title.empty() ? grokView.title : grokView.firstPrompt) : std::string(); }
  // a Codex or Grok tile's account (2026-12-17; deck_accounts.cpp): the id of its row in settings.codexAccounts /
  // grokAccounts, and that row's folder as the tile last started ("" = the program's own default: CODEX_HOME / GROK_HOME
  // as the deck has it, else ~/.codex / ~/.grok). A tile whose row is gone keeps both, says so (accountGone) and is not started.
  std::string agentAccount, agentHome; bool agentHomeKnown = false;
  double agentSince = 0;                   // when a move brought it to this account (0 = it started here): limits its file read before that are the other account's
  std::string movingTo;                    // a move to another account is out (its files compared and copied beside the main thread): that account's label
  // Grok's weekly limit as its composer's footer last said it ("Weekly limit left: 5%"; grok.hpp weeklyLeft): percent
  // left (-1 = never seen in this tile) and when it was seen
  double grokWeekLeft = -1, grokWeekAt = 0;
  // a Gemini, Codex or Grok tile (2026-12-17, release 41): its person typed text into its prompt since its last Enter
  // (agentsleep.hpp typedAfter). That text lives only in the process: the tile does not sleep while it stands.
  bool typedText = false;
  // a web tile or a program tile (owntiles.hpp; kinds "web" and "program", 2026-12-22): the id of its row in this
  // computer's settings, why it is not started ("not started", for the sidebar; "" = nothing wrong), and the reader of its
  // program's title and bell
  std::string ownId, ownProblem; owntiles::StreamWatch ownWatch;
};

struct SpawnSpec {
  std::string kind;
  std::optional<std::string> account, sessionId, cwd, moveFrom;
  bool force = false;                      // a move: `userswitch --force` (the target copy is backed up)
  std::string moveDir;                     // a move away from an account that is not in Settings: the folder the tile last ran in
  bool hasBrowser = false; std::optional<bool> browser;
  bool hasDesk = false; std::optional<std::string> desk;
  std::string model, effort, prompt;       // this start only
  std::string name;                        // this start only, a NEW Claude session's own name (claude --name; rules.hpp)
  std::optional<std::string> cloudId, task; // kind 'cloud': the session it holds, or the task `claude --cloud` makes one from
  std::optional<std::string> conversationId;  // kind 'agy': the conversation it resumes (agy --conversation <id>)
  std::optional<std::string> agyAccount;      // kind 'agy': its Gemini account's id; unset = what the tile had (a new tile: the only one)
  std::optional<std::string> codexSession;    // kind 'codex': the session it resumes (codex resume <id>)
  std::optional<std::string> grokSession;     // kind 'grok': the session it resumes (grok --resume <id>)
  std::optional<std::string> agentAccount;    // kind 'codex' / 'grok': its account's id; unset = what the tile had (a new tile: the only one)
  std::optional<std::string> ownId;           // kinds 'web' / 'program': the row of this computer's settings; everything else comes from that row
  bool hasRemote = false; std::optional<bool> remote;   // the tile's own remote control, named (true / false; none = as its account): it keeps it
  std::string runFile; std::vector<std::string> runArgs;   // kind 'shell', this start only: what it runs in place of the shell (deck_run.cpp)
  int cols = 0, rows = 0;                     // a new tile: the size of the pane it goes into, when the shell says it (0 = 120 x 30)
};

// A window of the deck (main.js `wins`): a real one, or a remote desk's virtual entry.
struct Entry {
  int index = 0;
  ClientId client = 0;
  bool remote = false;
  std::vector<std::string> shown; bool hidden = false;
  layout::LayoutMap layout;
  json bounds;
  bool visible = true, focused = false;    // the shell's word (a real window)
};
struct Client {
  ClientId id = 0;
  bool remote = false;
  bool inited = false;                     // a window: deskInit was called
  bool desk = false;                       // a remote: deskInit registered it as a window
  bool viaDesk = false;                    // a remote that came in on the desk's socket path
  json deskName; std::string deskKind = "browser";      // what its deskInit said ({ name, kind })
  Entry* entry = nullptr;
  bool hasAttached = false; std::string attached;        // a phone shows one tile
  std::set<std::string> attachedSet;                     // a window / a desk: every pane it carries
  std::set<std::string> shownSet; bool hidden = false;   // a desk's ws.shown / ws.hidden (as sent, unfiltered)
  bool hasMetaKey = false; std::string metaKey; double metaAt = 0;
};

struct QuietRestart {                      // lib/quietrestart.js
  double settleMs = 60000;
  bool armed = false; std::string why; double armedAt = 0; bool hasQuietSince = false; double quietSince = 0;
  void arm(const std::string& w, double now) { if (armed) { if (w == "manual") why = "manual"; return; } armed = true; why = w.empty() ? "manual" : w; armedAt = now; hasQuietSince = false; }
  void cancel() { armed = false; why.clear(); armedAt = 0; hasQuietSince = false; }
  std::string step(bool blocked, double now) {
    if (!armed) return "off";
    if (blocked) { hasQuietSince = false; return "wait"; }
    if (!hasQuietSince) { hasQuietSince = true; quietSince = now; return settleMs <= 0 ? "go" : "settling"; }
    return now - quietSince >= settleMs ? "go" : "settling";
  }
  json view(const json& rows, double now) const {
    return { { "armed", armed }, { "why", armed ? json(why) : json() }, { "armedAt", armed ? numJ(armedAt) : json() }, { "quietSince", hasQuietSince ? numJ(quietSince) : json() },
      { "settleLeftMs", armed && hasQuietSince ? numJ(std::max(0.0, settleMs - (now - quietSince))) : json() }, { "blockers", rows } };
  }
};

struct TriggerRow { bool value = false; double at = 0; std::string by; };

struct Deck::Impl {
  DeckOptions opt;
  Seams sm;
  Sink sink;
  std::string home, stateDir, aliasFile;
  json defaults, settings;
  std::vector<Account> accounts;
  std::vector<std::unique_ptr<Tile>> tiles;
  std::vector<std::string> groups;
  std::set<std::string> ownGroups;   // group names seen on tiles that never leave this computer (deck_own.cpp): kept in tiles.json, so a closed tile's name stays here
  std::unique_ptr<StateFile> tilesStore;
  // clients and windows
  std::vector<std::unique_ptr<Client>> clients; ClientId nextClient = 1;
  std::vector<std::unique_ptr<Entry>> entries; int nextWindowIndex = 0;
  json savedWindows = json::array(); size_t savedTaken = 0;
  // windows closed while others stayed open (main.js closedWindows): the quit keeps those closed in its last 2 minutes
  struct ClosedWin { int index = 0; json bounds; layout::LayoutMap layout; double at = 0; };
  std::vector<ClosedWin> closedWins;
  bool hadWindow = false;                  // a window of the deck's own has existed (addWindow / openWindow)
  bool hasDeskIndex = false; int deskIndex = 0;
  // timers
  struct Timer { int id; double due; double every; std::function<void()> fn; };
  std::vector<Timer> timers; int nextTimer = 1;
  // spawn queue
  std::deque<std::function<void()>> spawnQueue; bool spawnTimerOn = false;
  double restoringUntil = 0, restoreCapAt = 0; int restorePending = 0;
  bool tilesRead = false;                  // restore() has read tiles.json; until then nothing is saved (saveState): a window can move first
  // kills in flight
  struct Dying { std::unique_ptr<Pty> pty; uint64_t gen; bool done; std::function<void()> then; };
  std::vector<Dying> dying;
  uint64_t nextGen = 1;
  std::map<std::string, double> refusedNoteAt;
  bool started = false, down = false, restarting = false;
  // special prompts, triggers, restart when quiet, the update offer, hibernation
  std::unique_ptr<HeldPrompts> held;
  std::map<std::string, TriggerRow> triggers;
  QuietRestart quiet;
  // restart-blockers.json (blockersFileTick): what was last written, and when
  std::string blockersKey; double blockersAt = 0; bool blockersOut = false;   // (Out: a write is with the worker - never a second one)
  void blockersFileTick();
  RestoreRefresh restoreRefresh; int restoreRefreshTimer = 0;   // redraw every restored session's pane once (restorerefresh.hpp)
  Pauses pauses; double deckStartedAt = 0; bool pauseUnsaved = false;                      // Pause / Resume / Pause until restart (pause.hpp)
  // The prompts the deck sends (prompts.hpp; 2026-12-16): the built-ins, and over them the user's own files,
  // <state folder>/prompts/<id>.txt. Read at the start and looked at again at most every 5 s, on the meta pass
  // (promptsLook, from collectMeta); every meta carries the texts in force (`prompts`) and the folder (`promptsDir`).
  // promptText(id) is THE RULE: the user's file when there is one, else the built-in.
  prompts::Store promptStore;
  bool promptsLookOut = false;               // a look of the prompts folder is out (beside the main thread: promptsLook)
  std::string promptsDir() const { return joinPath(stateDir, "prompts"); }
  void promptsLook();                       // deck.cpp
  void promptsStart();                      // the reference copies (prompts/defaults, README.txt), then the first look
  std::string promptText(const std::string& id) const { return promptStore.text(id); }
  // The deck's skills (deck_skills.cpp, skills.hpp): Settings > Providers > "Deck skills", and the refresh at the start
  std::vector<skills::Target> skillsTargets();
  struct SkillsJob { std::string what; std::function<void(const json&)> done; json args; };
  std::vector<SkillsJob> skillsWaiting; bool skillsOut = false;
  void skillsRun(const std::string& what, std::function<void(const json&)> done, const json& args = json());
  // Skill drafts (skilldrafts.hpp, deck_skilldrafts.cpp; 0.9.12): a skill a Codex, Gemini or Grok session drafted in
  // its own start folder, read and approved by the person in Settings > Providers > Deck skills
  std::string draftsDirOf(const std::string& cwd);
  std::function<std::vector<skilldrafts::Source>(Files&)> draftSources();   // the tiles' folders now; each kind's standard folder looked up when called
  std::string draftsKeep() const { return joinPath(stateDir, "skill-drafts"); }
  std::map<std::string, size_t> draftsByTile; size_t draftsTotal = 0; bool draftsLookOut = false;
  void draftsTook(const skilldrafts::Waiting& got);
  void draftsTick();                        // which tiles have a draft waiting: every 20 s, beside the main thread
  void draftsStart();
  void draftCall(const std::string& fn, const json& args, std::function<void(const json&)> done);
  void skillsNext();
  void skillsCall(bool install, std::function<void(const json&)> done);
  void skillsStart();
  Auditors auditors; Deliveries deliveries;                      // auditor sessions and their children (auditors.hpp)
  json bootPrint; bool hasUpdate = false; json updateFiles; double updateSince = 0; std::string updateSig, dismissedUpdate;
  bool pressureOn = false; double pressureNotifiedAt = 0;
  std::set<std::string> settingsWarningsShown;
  int metaSoonTimer = 0;
  // usage
  std::unique_ptr<UsagePoller> usage;
  std::map<std::string, std::string> usageSaid;   // what usageNote last logged of each account's read
  void usageNote();                               // a line in the log when an account's usage read changes (deck_more.cpp)
  // the live usage bars may poll (core/deck/edition.hpp): always in the private edition; in the public one only when
  // settings.json `usageLive` is true (an opt-in: it reads the accounts' Claude Code sign-in)
  bool usageLive() const { return !edition::kPublic || js::get(settings, "usageLive") == json(true); }
  // the cloud session list and each cloud tile's status (lib/cloud.js: the accounts' Claude Code sign-in again):
  // always in the owner's deck; in the public one only when settings.json `cloudLive` is true (2026-11-24 ask r4
  // Q5: the same opt-in as the usage bars, off by default). Off = no token read, no request
  bool cloudLive() const { return !edition::kPublic || js::get(settings, "cloudLive") == json(true); }
  // Gemini (agy) tiles (agy.hpp; main.js AGY_EXE, agyKnown, agyUnsaved, agyUsage): the program ("" = not installed here:
  // no button, no key in the meta, no poller), the conversations folder's birth times, a claim made while the restore
  // guard held (saved at the first tick after it), and the quota poll (`agy usage --json` every 5 min while one runs)
  std::string agyExePath; std::map<std::string, agy::FileTimes> agyKnown; bool agyUnsaved = false;   // agyKnown: per conversations folder
  // made: the poller exists (main.js `agyUsage` not null; its exe, folder and environment are taken when it is made, as
  // new AgyUsage({...}) does); gen: a poll answering after the poller was remade (agyRecheck) or the deck went is dropped
  struct AgyPoll { bool made = false, running = false, inFlight = false; int timer = 0; uint64_t gen = 0;
    std::string exe, cwd, account; EnvList env; json last; double at = 0; std::string error; } agyPoll;   // account: the Gemini account's id it asks
  std::shared_ptr<bool> agyAlive = std::make_shared<bool>(true);
  std::shared_ptr<bool> tailAlive = std::make_shared<bool>(true);   // a worker's answer (a transcript read, a listing) after shutdown is dropped
  uint64_t tailJobs = 0;                                            // the last read handed to the worker
  // ---- the four programs (deck_programs.cpp; 2026-12-17, "any AI"). Claude: where it was found when the shell asked the
  // deck to look (opt.claudeLookup; "" = not on this computer), looked for again when Settings opens and every minute
  // while it is missing. `found`: each kind as last looked for, for Settings > Providers ("where it looked").
  std::string claudeExePath; std::map<std::string, platform::Found> found;
  bool claudeFound() const { return !opt.claudeLookup || !claudeExePath.empty(); }
  std::string claudeProgram() const { return opt.claudeLookup && !claudeExePath.empty() ? claudeExePath : opt.claudeExe; }
  platform::Found lookFor(const std::string& kind);   // the override (CLAUDE_DECK_<X>), the typed path (settings.<key>.path), its places, the PATH
  bool claudeRecheck();                     // looked for again; found now = the keyword file seeded (explicitAccounts), the meta pushed
  void claudeWatch();                       // every minute while Claude is missing (a later install shows without a restart)
  json programsView();                      // getSettings `programs`: { <kind>: { found, path, looked, typedMissing } }
  bool askKindFound() const;                // a kind whose sessions can use ask pages is here (Claude, Gemini, Codex, Grok)
  bool agyOn() const;                       // installed here, switched on, and this deck may start sessions
  json providersView() const { return providers::view({ { "claude", claudeFound() }, { "gemini", agyOn() }, { "codex", codexOn() && !agentAccounts("codex").empty() }, { "grok", grokOn() && !agentAccounts("grok").empty() } }); }   // main.js providersView: the registry as the views get it
  bool agyRecheck();                        // Settings opened: look for agy again (one stat)
  agy::FileTimes agyFiles(const json& acct);
  bool agyClaimIn(const json& acct, const std::vector<Tile*>& list);
  agy::Dirs agyDirsOf(const Tile& t);
  std::string agyTurn(Tile& t, bool fresh);   // a Gemini tile's turn for special prompts and auditors (agy.hpp turnOf)
  bool agyAtPrompt(Tile& t);                  // idle, and its prompt on the screen
  agy::Quiet agyQuiet(Tile& t, double at);    // for the restart check and Pause: its turn and its open background tasks (agy.hpp quiet)
  void moveAgyTile(Tile& tile, const std::string& targetId, std::function<void()> ok, std::function<void(const std::string&)> err);
  void agyClaimTick();
  // ...and the claim's own looks (the conversations or the status folder, while a prompted tile holds none) beside it
  bool agyClaimOut = false;
  std::string agyClaimSig() const;           // what a claim was planned on: a look planned before a change here is dropped
  void agyTileTick();
  // A Gemini tile's files (its status file, its transcript, the name it gave itself, its stderr file) were looked at HERE at
  // every collectMeta: a stat or three per tile. Release 39 on a busy disk, 2026-12-17: 24 of the office deck's 86 stalls
  // of 12-14 to 12-17 were those stats and reads (the worst lasted 28.6 s). With a quick worker they are looked at beside
  // the main thread (agyLook: every 250 ms at most, one look out at a time) and what comes back is applied here; without
  // one (and at the first collectMeta of a run, before readLive has found out: liveQuick), in place, as before.
  bool agyLookOut = false; double agyNextAt = 0; uint64_t agyStarts = 0;
  void agyLook();
  void agyTileInPlace(Tile& t);
  bool agyWaitingTick();                     // a permission prompt answered elsewhere: agy's statusLine moved past the tool
  // its files not looked at since this start (its status) or since it holds its conversation (its transcript): what it does
  // is NOT KNOWN, so nothing is judged by it - the pause tick waits and the restart check counts it busy (tailUnread's rule)
  bool agyUnread(const Tile& t) const { return liveQuick && t.s.kind == "agy" && t.pty && (!t.agyStatusRead || (!t.agyConversation.empty() && !t.agyHasView)); }
  void agyWatch(Tile& t, const std::string& d);
  void agyErrTick(Tile& t);                // its stderr file: the remote-control refusal noted once, the file emptied past its cap
  void agyShowStderr(Tile& t);             // the file's tail into its pane (an agy that ended with an error)
  const agy::Status* agyLive(const Tile& t) const;
  bool agyStarting(const Tile& t) const;   // not ready for its first prompt: no conversation yet
  bool agyLost(Tile& t);                   // idle, and nothing that was typed has reached its conversation
  void syncAgyUsage();
  void agyPollNow();
  json agyUsageView() const;
  json agyUsageFor(const std::string& account) const;   // the newest quota read of that Gemini account (its tiles' statuses, the poll), or null
  // Codex tiles (codex.hpp; deck_codex.cpp): the program ("" = not installed here: no button, no key in the meta), the
  // session files' birth times, a claim made while the restore guard held, and the session index as last read
  // (each account's sessions folder its own: the files seen there, and its session index as last read, by their paths)
  std::string codexExePath; std::map<std::string, codex::FileTimes> codexKnown; bool codexUnsaved = false;
  struct CodexIndex { std::string text; double at = 0; uint64_t size = 0; double mtime = 0; };
  std::map<std::string, CodexIndex> codexIndexes;
  bool codexOn() const;                     // installed here, switched on, and this deck may start sessions
  bool codexRecheck();                      // Settings opened: look for codex again
  void codexClaimTick();
  void codexTileTick();
  void codexWatch(Tile& t, const std::string& d);
  void codexReadFile(Tile& t);              // what is new in its session file, and its open question kept
  void codexNoteEnter(Tile& t, const std::string& data);
  std::string codexTurn(Tile& t);           // "off" | "starting" | "setup" | "waiting" | "busy" | "idle" (codex.hpp turnOf)
  void codexPauseFolder(const Tile& t, const std::string& file);   // the folder of its pause file, made as the PAUSE goes in
  void codexReadNow(Tile& t);               // what its session file says NOW (Pause measures "it has answered" against it)
  void codexTakeView(Tile& t, codex::View v, bool first);   // a reading of its file taken in (its open question kept)
  // Since 2026-12-17 (agyLook's rule): the index, each tile's session file and the claim's listing are looked at beside the
  // main thread when the shell has a quick worker; in place without one. What decides whether a key may go in NOW stays
  // in place (codexReadNow). Until a look of this start came back its turn is NOT KNOWN: busy, never idle.
  bool codexLookOut = false, codexClaimOut = false; double codexNextAt = 0; uint64_t codexStarts = 0;
  void codexLook();
  std::string codexClaimSig() const;
  bool codexUnread(const Tile& t) const { return liveQuick && t.s.kind == "codex" && t.pty && !t.codexSession.empty() && (!t.codexLooked || (!t.codexFile.empty() && !t.codexHasView)); }
  json codexUsageView() const;              // the newest limits any Codex tile's session file carries, or null
  // Codex's own queue for a BUSY Codex tile (deck_codex.cpp; release 41, row 3.9; off unless settings.codex.queueWhenBusy):
  // `codex queue --thread <its session> --message <text>`, hidden, no shell between, the text one argument. false = not
  // this way (off, no session on disk, not in a turn, at its approval prompt or a question of its own, a text too long)
  bool codexQueueOn() const;
  bool codexQueue(Tile& t, const std::string& text, const std::string& what, std::function<void(bool, const std::string&)> done);
  // Grok tiles (grok.hpp; deck_grok.cpp): the program ("" = not installed here: no button, no key in the meta), and
  // ~/.grok/active_sessions.json as last read (which session each running grok has open)
  // (each account's own active_sessions.json, by its path)
  struct GrokActive { std::vector<grok::Active> list; double at = 0; uint64_t size = 0; double mtime = 0; };
  std::string grokExePath; std::map<std::string, GrokActive> grokActives;
  bool grokUnsaved = false;
  bool grokOn() const;                      // installed here, switched on, and this deck may start sessions
  bool grokRecheck();                       // Settings opened: look for grok again
  void grokTileTick();                      // each pass: its session followed, its files read
  void grokWatch(Tile& t, const std::string& d);   // what it drew: its first-run screens, its window title
  void grokReadNow(Tile& t);                // what its session's files say NOW
  // The same rule as Codex's: active_sessions.json, the session's folder and its files looked at beside the main thread;
  // grokReadNow (a key about to go in) in place; a start (or a followed session) not looked at yet is busy, never idle.
  bool grokLookOut = false; double grokNextAt = 0; uint64_t grokStarts = 0;
  void grokLook();
  void grokFollow(double at);               // a /new or /resume inside a tile: it follows its process (active_sessions.json)
  bool grokUnread(const Tile& t) const { return liveQuick && t.s.kind == "grok" && t.pty && !t.grokSession.empty() && (!t.grokLooked || (!t.grokDir.empty() && !t.grokHasView)); }
  std::string grokTurn(Tile& t);            // "off" | "starting" | "setup" | "waiting" | "busy" | "idle" (grok.hpp turnOf)
  void grokOpened(Tile& t);
  bool grokApprovalNow(const Tile& t) const;   // its window title says a permission waits (or did a moment ago: it blinks)
  void grokPauseFolder(const Tile& t, const std::string& file);   // the folder of its pause file, made as the PAUSE goes in
  // what the deck types for a prompt's text into this tile (grok.hpp typed; every other kind: a bracketed paste), and how
  // long after it the one Enter goes in
  std::string pasteFor(const Tile& t, const std::string& text) const;
  double enterAfter(const Tile& t) const { return t.s.kind == "grok" ? grok::ENTER_AFTER_MS : 150; }
  void grokNoteTyped(Tile& t, const std::string& text);   // a /compact the deck typed: the tile counts as busy until it ends
  // Codex and Grok accounts (deck_accounts.cpp; 2026-12-17, docs/PROVIDERS.md): settings.codexAccounts / grokAccounts
  json agentAccounts(const std::string& provider) const;  // the rows, cleaned ([] for another provider)
  // a tile's or a request's row: the one named; one that names none means the only row, else the one in the program's own
  // default folder (what a view of an earlier build meant); null = not in Settings, never another account's
  json agentAccountFor(const std::string& provider, const std::string& want) const;
  json agentStandard(const std::string& provider) const;  // the row in the program's own default folder, or null
  bool agentAccountsFirstStart();                          // the one account of an earlier deck becomes the first row (true = changed)
  // a restored Codex / Grok tile's account from tiles.json (none named = an earlier deck's: the row in the default folder);
  // false = not in Settings: the tile is kept, exited, accountGone, not started
  bool restoreAgentAccount(Tile& b, const json& saved, SpawnSpec& sp);
  std::string agentOwnHome(const Tile& t) const;           // its row's folder ("" = the default), or the one it last ran in when the row is gone
  std::string codexHomeFor(const std::string& own) const;  // an account's CODEX_HOME: its own folder, else the deck's / ~/.codex
  std::string codexSessionsFor(const std::string& own) const;
  std::string codexIndexFor(const std::string& own) const;
  std::string grokHomeFor(const std::string& own) const;   // an account's GROK_HOME: its own folder, else the deck's / ~/.grok
  std::string codexSessionsOf(const Tile& t) const { return codexSessionsFor(agentOwnHome(t)); }
  std::string grokHomeOf(const Tile& t) const { return grokHomeFor(agentOwnHome(t)); }
  std::string agentLabel(const std::string& provider, const std::string& id) const;   // a row's label ("" = no such row)
  json agentAccountsView(const std::string& provider) const;   // the meta's codexAccounts / grokAccounts: [{ id, label }]
  // the fence for one Grok account (grok.hpp fence): "" = it may start
  std::string grokFenceFor(const std::string& own, const std::string& cwd) const;
  std::string agentSignedIn(const std::string& provider, const std::string& own) const;   // Settings > Accounts: the email its sign-in file names, "signed in", or "" (none there)
  bool codexUsageIsOwn(const Tile& t) const;              // not a reading a moved session brought from its old account
  json codexUsageFor(const std::string& account) const;   // the newest limits a tile of that Codex account read, or null
  json grokUsageOf(const Tile& t) const;                  // a Grok tile's weekly bar: its own reading, else its account's newest
  void grokWeekWatch(Tile& t);                            // the footer's "Weekly limit left: N%" read off what it drew
  // REMOTE CONTROL, as "with the browser" is (deck_accounts.cpp; 2026-12-17): settings.accountRemote { "<provider>:<id>":
  // "on" | "off" } per account (none = as the program decides; a Gemini account with none: Settings > Providers > Gemini's
  // switch, settings.agy.remoteControl, which earlier decks read), and a tile's own choice over it (Tile::agyRemote, any kind)
  std::string accountRemote(const std::string& provider, const std::string& id) const;   // "on" | "off" | ""
  std::optional<bool> remoteFor(const Tile& t) const;     // what its next start uses: on, off, or as the program decides
  json remoteView(const Tile& t) const;                   // the tile meta's `remote`: { own, account, next, can }
  // a Codex or Grok tile to another account of its provider (3.8): its session's files copied (never a credential, never
  // deleted), the tile resumed there
  void moveAgentTile(Tile& tile, const std::string& targetId, std::function<void()> ok, std::function<void(const std::string&)> err);
  // `work` beside the main thread (lookBeside), then `then` here; with no quick worker both here, at once
  void carrySession(Tile& t, const std::string& fromOwn, const std::string& toOwn);   // its row's folder changed in Settings: the session is copied there before the start
  void besideOrHere(std::function<void()> work, std::function<void()> then);
  // the shell-host scan
  std::set<std::string> shellHostSeen; std::map<std::string, int> shellConsoleFails;
  // ask pages (lib/asks.js), the page viewer (lib/viewer.js), the on-call's desks (lib/deskopen.js), cloud sessions (lib/cloud.js)
  std::unique_ptr<AskFeed> asks; bool asksSeenInit = false; json asksSeen;
  // session launch pages (launchpages.hpp, deck_launch.cpp): listed with the asks
  std::unique_ptr<LaunchFeed> launches; bool launchLookOut = false;
  bool launchLookDrop = false;             // the look that is out is older than ctlSend's own look: its answer is not applied
  void initLaunch();
  void launchScanTick();
  void syncLaunchOwn();                    // the Codex and Grok tiles' own page folders join the look
  std::map<std::string, std::string> launchTitles() const;
  json launchView() const;
  std::string launchStart(const json& spec);   // newTile { launch: { id, dir } }: the row's tile, started and given its ask
  json launchAsk(const std::string& id, const std::string& dir);
  Tile* launchTarget(const LaunchRow& row, std::string& why) const;   // a send page's row: the session it is for; null + why when none or several answer
  json launchAgent(const LaunchRow& row, std::string& why) const;     // a start row for a Gemini or Codex session: { id, label, abbr, ai } of its account; null + why when Start cannot open it
  // a send page's row: its text held for that session, typed as a paste would arrive. `by`: its page's own session
  // sends it (0.9.14); with `approved` on the person's approval of exactly this text (0.9.15): typed as theirs
  json launchSend(const std::string& id, const std::string& dir, const Tile* by = nullptr, bool approved = false);
  // Approve on a send page's row (0.9.15; a window's call, never a session's): nothing is typed; `seen` is the text
  // the person has open, and it must be the row's text now
  json launchApprove(const std::string& id, const std::string& dir, bool on, const std::string& seen);
  // (0.9.15) the page's own session is told of an approval: ONE line at its idle prompt that names every row whose
  // approval stands and that nobody sent. launchTold: page id -> the line that still waits { tile, held item, its text }.
  // `fresh`: an approval was just given (a line is due); else only a line that still waits is put right or taken away.
  struct LaunchTold { std::string tile, held, text; };
  std::map<std::string, LaunchTold> launchTold;
  bool launchTell(const std::string& id, bool fresh, std::string& who, std::string& why);
  void launchTellAgain();                  // every line that still waits, after the pages changed
  json ctlSend(const json& raw, const std::string& me);               // bin/deck-ctl send: a session sends its OWN send page, each text marked as that session's (0.9.14)
  void launchHeldLook();                                               // ...and what became of that held text since (0.9.14): the row says it
  void launchTick(const std::string& id, const std::string& dir, bool on);
  void launchDismiss(const std::string& id);
  // a page whose button runs commands (runpage.hpp, deck_run.cpp): a window's calls, and what follows a press
  struct RunPlan { std::string file, title, page, cwd; std::vector<std::string> args; size_t rows = 0; bool tool = false, closing = false; double idleAt = 0; };
  std::map<std::string, RunPlan> runWait; int runTimer = 0;
  std::map<std::string, json> runShown;                // page id -> what was on show at its press: the pane goes on showing that
  json runShow(const std::string& id);
  json runStart(const std::string& id, const std::string& sha, const json& readRows);
  void runStop(const std::string& id);
  void runTick();
  void runClosed(const std::string& id);
  std::string runSpawn(const std::string& id, const RunPlan& plan);
  void runEnded(Tile& t, int code);
  void runCut(Tile& t);
  void runMeta(json& page) const;
  Tile* runMaker(const LaunchPage& p) const;
  std::string runMakerBusy(Tile& t);
  std::string runFolder(const LaunchPage& p) const;    // where its commands start
  static std::string plainTitle(const std::string& s);
  Viewer viewer;
  struct HtmlHit { uint64_t size = 0; double mtime = 0, at = 0; json list; };
  std::map<std::string, HtmlHit> sessionHtmlCache; std::deque<std::string> sessionHtmlOrder;
  std::unique_ptr<DeskOpenInbox> deskInbox;
  std::unique_ptr<CloudPoller> cloud;
  bool watchdogArmed = false;
  // one deck at a time (onedeck.hpp): the marker's start time; written only by a deck that passed the guard
  bool oneDeckOn = false, oneDeckStopped = false; std::string oneDeckStartedAt;
  int liveSessionCount() const;
  void writeDeckMarker(bool running);
  void writeDeckMarkerWith(bool running, const json& raw);   // the marker as read (onedeck::readJson), decided and written here
  void heartbeatTick();                       // every 30 s: the marker read beside, written here; then publishShared
  bool markerLookOut = false, publishOut = false, publishAgain = false, quitting = false;
  // every pid this deck started (its tiles' processes, ever, and the Claude processes it learned they run): never "elsewhere"
  std::set<double> ownPids;
  // who else holds this session now (onedeck.hpp holderOf): the live records, ownPids, the other deck's tiles while it runs
  onedeck::Holder sessionHolder(const std::string& sessionId);
  void bringHere(const std::string& id, std::function<void(bool)> done);   // "Bring it here" on an "open elsewhere" tile
  // what this deck's own files hold now, as the shared layout's writer reads them ({ tilesJson, held, triggers, settings })
  json ownLayoutFiles();
  // the call table's user actions (a real change: onedeck.hpp); "" = not one
  static std::string realChangeOf(const std::string& fn);
  // the shared layout's writer (onedeck.hpp Sharer), for a deck that passed the guard; a real change marks the next write
  std::unique_ptr<onedeck::Sharer> sharer;
  void noteReal(const std::string& what);
  void publishShared();

  // ---------------------------------------------------------------- small things (deck.cpp)
  double now() const { return sm.clock->nowMs(); }
  // one line of the deck's log (seams.hpp Log): "<local time> [tag] text"; nothing without a log
  void logEvent(const std::string& tag, const std::string& text) { if (!sm.log) return; const double t = now(); sm.log->line(pauseLocalStamp(t, sm.clock->localOffsetMs(t)) + " [" + tag + "] " + text); }
  static std::string id8(const std::string& id) { return id.substr(0, 8); }
  Tile* tileById(const std::string& id) { for (auto& t : tiles) if (t->s.id == id) return t.get(); return nullptr; }
  // the tile an ask page's session id names (main.js askTileFor; 2026-12-09): a Claude tile by its session id, a
  // Gemini tile by its agy conversation id (its ask.py gives the page that id). Compared in lower case.
  Tile* askTileFor(const std::string& sid) {
    const std::string w = lowerAscii(sid); if (w.empty()) return nullptr;
    for (auto& t : tiles) {
      if (t->s.kind == "claude" && t->s.sessionId && !t->s.sessionId->empty() && lowerAscii(*t->s.sessionId) == w) return t.get();
      if (t->s.kind == "agy" && !t->agyConversation.empty() && lowerAscii(t->agyConversation) == w) return t.get();
      if ((t->s.kind == "codex" || t->s.kind == "grok") && agentAskSession(*t) == w) return t.get();   // (deck_agentasks.cpp)
    }
    return nullptr;
  }
  // ---- a Codex or Grok tile's own ask pages (deck_agentasks.cpp; row 3.3, 2026-12-17)
  std::string agentAsksDir(const std::string& cwd);   // <its start folder>/.flight-deck/asks
  std::string agentAskSession(const Tile& t) const;   // the id its pages are filed under: its session id, lower case ("" = none yet)
  void syncAgentAsks();                     // every running Codex and Grok tile's folder, for the feed's next look
  Tile* tileByGen(uint64_t gen) { for (auto& t : tiles) if (t->pty && t->gen == gen) return t.get(); return nullptr; }
  Client* clientById(ClientId id) { for (auto& c : clients) if (c->id == id) return c.get(); return nullptr; }
  layout::Grid grid() const;
  json gridJson() const;
  std::string driver() const;
  bool send(ClientId c, const json& frame) { return sink ? sink(c, frame) : false; }
  int setTimer(double ms, std::function<void()> fn, double every = 0);
  void clearTimer(int id);
  void runTimers();

  // entries
  std::vector<Entry*> winEntries();        // real windows, in the order made
  std::vector<Entry*> allEntries();        // those, then the remote desks
  Entry* windowHolding(const std::string& id);
  bool winVisible(const Entry& w) const { return w.remote ? !w.hidden : (w.visible && !w.hidden); }
  void sendToEntry(Entry* e, const std::string& name, const json& payload);
  void deskEvent(const std::string& name, const json& payload);
  void toWindows(const json& frame);
  void toAll(const json& frame);
  json layoutJson(const layout::LayoutMap& l) const;
  json windowsState();

  // persistence
  std::string settingsFile() const { return joinPath(stateDir, "settings.json"); }
  bool restoring(double at) const { return (restorePending > 0 && at < restoreCapAt) || at < restoringUntil; }
  bool titleUnsaved = false;   // a title (or the name a tile was named over) learned while restoring: saved once the restore is over (collectMeta)
  void saveState(const json& extra = json::object());
  void saveWindows() { saveState({ { "windows", windowsState() } }); }
  void keepWindowsAtQuit();                // the last window closing: every window closed in the 2 minutes before it
  void saveSettings();
  void loadSettings();
  void loadAccounts();
  void refreshAccounts();
  void refreshAccountsTick();                 // the minute's refresh: the two files of each account read beside the main thread
  void applyAccountFiles(Account& a, const AccountFiles& f);
  bool accountsLookOut = false;
  void explicitAccounts();                    // the first start with no built-in account: every provider's accounts become rows
  json agyAccountFor(const std::string& want) const;   // a Gemini tile's row: the one named, the only one when none is; null = not in Settings
  json goneView(const Tile& t) const;         // meta accountGone: { id, where } | null
  // What each account sees is rules, not rank (deck_rules.cpp; accountrules.hpp): settings.accountRules / accountLabels
  json accountRules() const;
  accountrules::Acct ruleAcct(const std::string& provider, const std::string& id) const;
  json ruleAccounts() const;                  // [{ provider, id }] of every account
  EnvList ruleEnv(const std::string& provider, const std::string& id, const EnvList& env) const;   // env less what is hidden from that account
  json ruleHidden(const std::string& provider, const std::string& id, const EnvList& env) const;   // ...the names it loses
  bool ruleFolderHidden(const std::string& provider, const std::string& id, const std::string& folder) const;
  int featureRuleOf(const Tile& t, const char* feature) const;        // the rule's place, or -1
  std::string featureRefusal(const Tile& t, const char* feature) const;   // "" or why not, naming the rule
  json hiddenFeatures(const Tile& t) const;   // meta hiddenFeatures: the features hidden from the tile's account
  std::vector<Account> accountsFor(const char* feature) const;        // the Claude accounts a feature is not hidden from
  json accountsWhy() const;                   // Settings' "why" view, one per account
  void rulesFirstStart();                     // an earlier deck's two lists become the table's first rows
  void rulesSaved(const json& sent);          // a Settings save: the table, the labels, and the two lists written back
  const Account* acctById(const std::optional<std::string>& id) const { return id ? accountById(accounts, *id) : nullptr; }

  // transcripts + live status
  std::string findTranscript(const std::string& configDir, const std::string& sessionId) const;
  void pollTail(Tile& t, double at);
  void readTailOffThread(Tile& t, double at);          // more than kTailInline bytes to read, and the shell has a Worker
  void readTailNow(Tile& t);                           // its facts are needed this instant: read in place, the worker's answer dropped
  // the worker has its FIRST read: the file has a history and `tail` knows none of it yet (nothing is judged by it)
  static bool tailUnread(const Tile& t) { return t.tail && t.tailBusy && t.tailOffset == 0; }
  // The sessions' status files (every account's sessions/*.json, and is each pid alive). Until 2026-12-08 they were
  // read HERE at every collectMeta, about 90 file calls a time. With the disk busy each call took tens of ms, pushMeta
  // came from many timers, and the office deck's window froze for 172 s (the stall logger: readLiveOf < collectMeta).
  // Now: the first read of a run is in place; after it the shell's quick worker reads them every kLiveEveryMs and this
  // returns what it last brought, at once. A change brings a pushMeta. A shell without a quick worker (the tests'
  // default, the Mac shell today): in place every time, as before.
  session::LiveMap readLive() const;
  static constexpr double kLiveEveryMs = 250;
  mutable session::LiveMap liveKept; mutable std::string liveSig;
  mutable bool liveHave = false, liveBusy = false, liveQuick = false;
  mutable double liveAt = 0, liveSlowSaidAt = 0;
  void refreshLive();                       // ask the quick worker for a read (nothing while one is out)
  void liveTick();                          // from tick(): keeps what readLive returns fresh whoever asks, or nobody
  // Each transcript's size (and, for a tile with none yet, where its transcript is) was looked at here at every
  // collectMeta, under a budget, in release 24; since 2026-12-08 the quick worker looks (tailLook, every 250 ms at
  // most, one look at a time) and what a turn added is read there too (readTailBeside). The phone page's fingerprint
  // (extras) likewise: what the last look brought, a new look every 5 s.
  double tailNextAt = 0;
  bool tailLookOut = false;
  void tailLook();
  void pollTailAt(Tile& t, double at, const FileStat& st, bool beside);
  bool readTailBeside(Tile& t, uint64_t size);
  json extrasKept; double extrasAt = 0;
  // The deck's other periodic looks at small files and folders (2026-12-08, release 24 on a disk Windows Update kept
  // busy: 18 stalls of 1 to 23.6 s, every one in such a look): the ask pages' folder every 4 s, deck.json every 30 s,
  // the links inbox every 1.5 s, the trigger inbox every 4 s, the phone page's files. lookBeside runs `look` on the
  // shell's quick worker (it touches nothing of the deck's) and `then` here afterwards: then(false) when the worker
  // gave the job up. False = no quick worker (or the deck is going down): nothing ran, the caller works in place.
  bool lookBeside(std::function<void()> look, std::function<void(bool ran)> then);
  void slowLookSaid(const char* what, double asked);     // a look that took a second or more is logged, once a minute each
  std::map<std::string, double> slowLookAt;
  bool askLookOut = false, askBeatOut = false, linksLookOut = false, triggerLookOut = false, extrasOut = false;
  void askScanTick();
  void askBeatTick();
  void linksInboxTick();
  void triggerInboxTick();
  // ...and since 2026-12-17 (release 39 on a busy disk: 15 of 86 stalls listed one of these two folders, nearly always
  // empty) the desk-open inbox and the tile-model inbox, every 1.5 s each: listed beside, drained here only when a
  // request is found there
  bool deskInboxLookOut = false, tileModelLookOut = false;
  static bool isRequestFileName(const std::string& n) { static const char k[] = ".request.json"; const size_t m = sizeof k - 1; return n.size() > m && n.compare(n.size() - m, m, k) == 0; }
  void deskInboxTick();
  void tileModelInboxTick();
  bool isResumable(Tile& t, double at);

  // meta
  bool watching(const std::string& id) const;
  bool phoneWatching(const std::string& id) const;
  bool remoteShows(const std::string& id) const;          // lib/phone.js remoteShows: a desk's visible tab shows it in a pane
  // the registry as remoterule.hpp reads it (`own`: the deck's own windows only)
  std::vector<remoterule::Entry> ruleEntries(const std::vector<Entry*>& list) const;
  DeskRule deskRule() const { DeskRule r; r.ownWindowsOnly = !opt.remoteDeskIsAWindow; r.claim = opt.driverClaim; return r; }
  json deskMetaFor(const json& remoteMetaOfDesk, const Client& c);
  std::vector<std::string> shownBy(const Tile& t);
  json collectMeta();
  bool followTiles(const session::LiveMap& live);   // /clear or /resume inside a tile: it follows its process (lib/tilefollow.js)
  void pushMeta();
  void pushMetaSoon();
  void sendRemoteMeta(const json& meta);
  json extras();
  json publicPlatform() const;
  json phoneStatus();
  void maybeNotify(Tile& t, const std::string& status, double turnMs);
  bool anyWindowFocused();

  // spawning + ending
  void queueSpawn(std::function<void()> fn);
  void drainSpawns();
  std::string spawnTile(const SpawnSpec& spec, Tile* existing);
  void killPty(Tile& t, std::function<void()> then, double graceMs = 2500);
  void finishKill(uint64_t gen);
  void reapDying();
  void watchStartup(Tile& t, uint64_t gen, const std::string& d);
  void trustCycle(const std::string& id, uint64_t gen);
  void trustOwnSize(const Tile& t, int& cols, int& rows) const;   // the size the tile's pane last asked for (else before the nudges)
  void trustEnd(Tile& t);                   // the watch ends, by whatever way: the pty back at the tile's own size
  // Every second: a running tile whose pty is not at the size its pane last asked for, with no resize, nudge or trust
  // nudge under way, is put back, and deck.log says so ("[size]"). (2026-12-17: a new session's text scrambled in a
  // 71-column pane until the pane's refresh: the trust cycle had left the pty a column off and a re-asked size was dropped.)
  void sizeHealTick();
  void trustLook(const std::string& id, uint64_t gen);   // one look at the core's own screen of the tile, at most one key
  void trustByStream(Tile& t, uint64_t gen, const std::string& why);   // from the screen to the stream cycle (trustCycle)
  void trustGaveUp(Tile& t);                // one answering's limits reached: a deck.log line, the tile shown waiting
  void trustUnnudge(Tile& t);               // a pty the stream cycle left a column off goes back to the tile's own size
  void trustOpened(Tile& t, const std::string& how);   // the session has opened: the watches are over for this start
  void trustOpenLook(const std::string& id, uint64_t gen);   // its input box on the core's screen of it?
  void trustPersonKey(Tile& t, const std::string& data);   // a person's own key (personWrite): the watch is over

  // tile actions
  void closeTile(const std::string& id, std::function<void()> done);
  SpawnSpec respawnSpec(const Tile& t, const json& opts = json()) const;
  void refreshTile(const std::string& id, const json& opts, std::function<void()> done);
  void restartTile(const std::string& id);
  void sleepTile(const std::string& id, const std::string& why, std::function<void(bool)> done);
  bool wakeTile(const std::string& id, const std::string& why);
  bool setPinned(const std::string& id, bool pinned);
  void reorderPinned(const json& ids);
  void renameTile(const std::string& id, const json& title);
  bool keepBranchTitle(Tile& t);                       // true = it learned a name to keep (save the state)
  bool renameWins(Tile& t);                            // a /rename after the tile was named: true = save the state
  void nameGiven(Tile& t);                             // the tile was just given its own name: what the session's is now
  std::string titleOfSession(const std::string& sessionId, int depth) const;
  void setTileGroup(const std::string& id, const json& group);
  json setGroups(const json& names);
  void resetTile(const std::string& id) { toAll({ { "t", "reset" }, { "id", id } }); }

  // input / size
  bool remoteDrives(const std::string& id) const;        // this tree's rule (the claim off)
  // the claim (driverrule.hpp; main.js whoLooks / sizeDriver on the review branch)
  driverrule::Who whoLooks(const std::string& id) const;
  std::string sizeDriver(const std::string& id) const;
  bool officeLocked(const std::string& id) const;          // R10 under either rule
  std::string refusedReason(const std::string& id) const;
  bool sizeAccepted(const std::string& id, const char* from) const;
  const char* kindOf(const Client& c) const { return !c.remote ? "office" : c.desk ? "remote" : "phone"; }
  void noteKeys(const std::string& id, const std::string& data, const char* kind = "office");
  void noteDriver(const std::string& id, const char* from, const char* kind);
  // the deck's contract with the sessions it hosts: deck-state.json (core/deck/presence.hpp)
  std::unique_ptr<Presence> presence; bool presenceEverWritten = false; std::string presenceWritten;
  std::string presenceFile() const { return joinPath(stateDir, "deck-state.json"); }
  std::string savePastedImage(const std::string& id, const json& b64, const json& mime, std::string& why);
  void startPresence();
  void writePresence();
  void sawInput(const char* kind) { if (presence && presence->input(kind, now())) writePresence(); }
  void presenceTick();
  json remoteDesk() const;
  void writeTile(const std::string& id, const std::string& data);
  // deck_keys.cpp: every write into a tile's terminal watched; the person's own through their kind's new-line keys
  std::unique_ptr<Pty> watchWrites(std::unique_ptr<Pty> p, const std::string& id);
  void personWrite(Tile& t, const std::string& data);
  bool atOwnPrompt(Tile& t);
  // ...and a question Codex asked, as buttons: meta codexOptions / codexAnswer, and the click (call codexAnswer)
  void codexAskMeta(Tile& t);
  json codexAnswerWaiting(const Tile& t) const;
  json codexAnswer(Client& c, const std::string& id, const json& index, std::string& why);
  void windowInput(Client& c, const std::string& id, const std::string& data);
  // `from`: the kind of screen that asked — 'office' | 'phone' | 'remote'. Only the driver's size reaches the pty.
  void resizeTile(const std::string& id, double cols, double rows, const char* from);
  void nudgeTile(const std::string& id, double cols, double rows, const char* from);

  // windows + desks
  layout::LayoutMap cleanLayout(const json& in) const;
  void takeLayout(Entry* entry, const json& in);
  void takeLayoutMap(Entry* entry, layout::LayoutMap l);
  void entryShown(Entry* e, const std::vector<std::string>& ids, bool hidden);
  json deskOpen(Client& c, const json& opts);
  // the desk slot: a deskInit waiting on a probe of the desk that holds it (lib/phone.js deskOpen + probe)
  struct DeskProbe { ClientId caller = 0, other = 0; json rid, opts; double before = 0, t0 = 0; int timer = 0; };
  std::vector<DeskProbe> deskProbes;
  bool deskSlot(Client& c, const json& rid, const json& opts);   // true = answered (or will be); the caller returns
  void deskProbeStep(ClientId caller);
  void deskGone(Client& c);
  void removeEntry(Entry* e);

  // ---- the person's own tiles: a web page, a program (deck_own.cpp; owntiles.hpp)
  json ownRow(const std::string& kind, const std::string& ownId) const;   // its row as it is now, or null
  void loadOwnLists();                      // loadSettings: a hand-edited file's lists cleaned, an id made where one is missing
  std::string ownListsRefusal(const json& s) const;   // a Settings save's two lists: "" or why not (asked before anything changes)
  void takeOwnLists(const json& s);         // ...kept
  bool ownNamed(Tile& t);                   // its row's name as it is now; true = it changed
  void ownMeta(Tile& t);                    // the meta of such a tile, for a local window: ownId, webUrl, ownProblem
  void ownDeckMeta(json& meta) const;       // the deck meta's webTiles / programTiles: [{ id, name }]
  // LEFT OUT OF EVERY PHONE AND REMOTE DESK: a web tile always; a program tile unless its row says `remote: true`
  bool localOnly(const Tile& t) const;
  bool localOnlyId(const std::string& id) const;
  std::set<std::string> localOnlyGroups() const;
  json forRemotes(const json& meta) const;            // before every remoteMeta(...)
  json remoteGroups(const json& names) const;
  json setGroupsFromRemote(const json& names);
  json remoteLayout(const json& layoutIn) const;
  static void eraseOwnLists(json& settingsLike) { if (settingsLike.is_object()) { settingsLike.erase("webTiles"); settingsLike.erase("programTiles"); } }   // both ways: what a remote is sent, what it sends
  void dropFromRemotes();                   // the tick went off, a row was removed: no remote has the tile open any more
  std::string ownFolder(const json& row) const;
  std::string programLaunch(const Tile& t, const json& row, PtySpawn& ps);   // "" = ps is ready, else why not
  void say(Tile& t, const std::string& text);         // a line of the deck's own in its terminal
  void programEnded(Tile& t);
  void programKey(Tile& t, const std::string& data);  // typed into it while it has no process: Enter starts it again
  void programWatch(Tile& t, const std::string& d);   // its output: its title, its bell

  // settings
  json applySettingsCall(const json& s);
  json getSettings(bool desktopShape);
  json saveAccountRows(const json& rows);

  // boot
  void restore();

  // the call table
  void reply(const Client& c, const json& rid, const json& result);
  void fail(const Client& c, const json& rid, const std::string& error);
  void call(Client& c, const json& rid, const std::string& fn, const json& args);
  void handle(ClientId id, const json& m);
  void shutdown();

  // ---------------------------------------------------------------- deck_more.cpp
  void initMore();                          // triggers, held prompts, the periodic ticks
  // triggers
  void loadTriggers(); void saveTriggers(); void triggersChanged();
  json triggerPub(const std::string& name) const;
  json triggersList() const;
  json triggersView();                                 // the list as a Settings panel shows it (0.9.17): deck_more.cpp
  json triggerSet(const std::string& name, bool value, const std::string& by);
  json triggerDeclare(const std::string& name, const std::string& by);
  bool triggerRemove(const std::string& name);
  double triggerRisenAt(const std::string& name) const;
  void drainTriggerInbox();
  // hibernation
  struct HView { std::string id, kind, status; bool hasSession, running, resumable, asleep, pinned; std::vector<std::string> shownBy; int held, background; double lastActivityAt; bool composer = false, moving = false; };
  // a tile on its way to another account: a Claude move (its first two minutes, main.js movePending) or a Codex / Grok one
  bool beingMoved(const Tile& t) const { return !t.movingTo.empty() || (t.movePendingFrom && now() - t.movePendingAt < 120000); }
  HView hibernateView(Tile& t, double at);
  void hibernateTick();
  // A Gemini, Codex or Grok tile sleeps as a Claude tile does (2026-12-17, release 41; deck_more.cpp): its own facts for
  // the view (its turn, its jobs, its session on disk, text typed and not sent), all from what the looks beside the main
  // thread last brought - nothing is read here. agentSleepRefusal: a sleep asked of it ("" = it may).
  void agentSleepView(Tile& t, double at, HView& v);
  bool agentResumable(const Tile& t) const;
  std::string agentSleepRefusal(Tile& t, double at);
  std::string agentSleepBlocker(Tile& t, double at);   // the meta's sleepBlocker for such a tile ("" = it may sleep now)
  // restart when quiet
  std::vector<session::QuietView> quietViews(double at);
  bool setQuiet(bool on, const std::string& why);
  void quietTick();
  bool restartDeck(const std::string& why);
  void checkUpdate();
  void dismissUpdate();
  json restartView(double at);
  // sessions elsewhere / past, adopt, moves
  // Gemini's and Codex's (agentlists.hpp): where each account's sessions are, the accounts a rule hides `feature` for left out;
  // none while the program is not installed or switched off
  std::vector<agentlists::Source> agentSources(const char* feature) const;
  std::set<uint32_t> ownPidsNow() const { std::set<uint32_t> o; for (double p : ownPids) o.insert((uint32_t)p); return o; }
  // a row of Past or Elsewhere (kind "agy" / "codex"): the session it names goes into the spawn; throws when a tile has it
  void takeAgentSession(const json& row, SpawnSpec& sp) const;
  json externalSessions();
  json pastSessions(size_t limit = 80);
  // the same two, answered later: their file side runs on the shell's Worker when there is one (with none: at once)
  void externalSessionsLater(std::function<void(const json&)> done);
  void pastSessionsLater(std::function<void(const json&)> done);
  // the phone's text view of a transcript (the `transcript` call): the file found, read whole and parsed into one page, on
  // the shell's Worker; the page (or the error) answered through the pump. One job per call: each page is its own read.
  void transcriptLater(const std::string& configDir, const std::string& sessionId, const json& opts, std::function<void(const json&)> done, std::function<void(const std::string&)> fail);
  json externalFinish(std::vector<json> rows);          // + the cloud sessions no tile holds, newest first (this thread's part)
  std::set<std::string> hostedSessionIds() const;
  // one listing out at a time: whoever asks while it is out is answered by it
  struct Listing { bool out = false; std::vector<std::function<void(const json&)>> waiting; };
  Listing pastListing, externalListing;
  void adoptSession(const json& s, std::function<void(const json&)> ok, std::function<void(const std::string&)> err);
  void moveTile(const std::string& id, const std::string& target, const json& opts, std::function<void()> ok, std::function<void(const std::string&)> err);
  // a move userswitch refused: the tile starts the source session again, on the source account (main.js recoverRefusedMove)
  void recoverRefusedMove(Tile& t, const std::string& fromId, const std::string& toId, const std::string& text);
  // the strip's three buttons: stay | force | target (main.js divergedChoice)
  void divergedChoice(const std::string& id, const std::string& choice, std::function<void()> ok, std::function<void(const std::string&)> err);
  void moveAll(const std::string& from, const std::string& to, bool continueIfUsage, const json& onlyIds, std::function<void(const json&)> ok, std::function<void(const std::string&)> err);
  void sayContinueWhenReady(const std::string& tileId, const std::string& sessionId, int i);
  // redraw every pane once the restore is done (main.js startRestoreRefresh / restoreRefreshTick / redrawTiles)
  bool readyAfterStart(const Tile& t, const session::LiveMap& live) const;
  bool upAfterStart(const Tile& t, const session::LiveMap& live) const;
  void startRestoreRefresh(const std::vector<std::string>& ids);
  void restoreRefreshTick();
  void redrawTiles(const std::vector<std::string>& ids);
  // Pause / Resume / Pause until restart (main.js pauseTile / resumeTile / pauseAll / resumeAll / pauseTick)
  std::string pauseFileOf(const std::string& sid) const { return joinPath(joinPath(stateDir, "pause"), sid + ".md"); }
  // a running Claude session, or a running Gemini (agy) tile (2026-12-08: Pause covers Gemini tiles), or a
  // running Codex tile (2026-12-16, the Codex tile's next level: as a Gemini tile's, with Codex's own texts)
  bool pausable(const Tile& t) const { return t.pty && !t.s.asleep && !t.s.exited && ((t.s.kind == "claude" && t.s.sessionId && !t.s.sessionId->empty()) || t.s.kind == "agy" || t.s.kind == "codex" || t.s.kind == "grok"); }
  // what a pause is kept under: the session id; a Gemini tile's conversation ("" until it has one), its file named for
  // the conversation, else for the tile; a Codex tile's session ("" until its first prompt made one), likewise
  std::string pauseSidOf(const Tile& t) const { return t.s.kind == "agy" ? t.agyConversation : t.s.kind == "codex" ? t.codexSession : t.s.kind == "grok" ? t.grokSession : (t.s.sessionId ? *t.s.sessionId : std::string()); }
  // A Gemini tile's pause file is NOT inside the deck's own folder (2026-12-09; main.js agyPauseDir): a Gemini setup that
  // denies agy every write under the deck's state (permissions.deny, which --add-dir does not lift) could never write
  // it. Beside the deck's folder instead: <the folder that holds the deck's>/flight-deck-pause/<the deck's folder name>/
  std::string agyPauseDir() const { return agyPauseDirFor(stateDir); }   // pause.hpp
  std::string pauseFileFor(const Tile& t) const {
    if (t.s.kind == "agy") return joinPath(agyPauseDir(), (t.agyConversation.empty() ? "gemini-" + t.s.id : pauseSidOf(t)) + ".md");
    // a Codex tile's is in its own start folder, the one place Codex may always write (codex.hpp pauseFolder), named for
    // its Codex session, else for the tile. Here it is only NAMED: the folder is made when the PAUSE goes in
    // (codexPauseFolder), never by a Resume.
    if (t.s.kind == "codex") return joinPath(codex::pauseFolder(sm.env->resolvePath(t.s.cwd)), (t.codexSession.empty() ? "codex-" + t.s.id : pauseSidOf(t)) + ".md");
    // a Grok tile's likewise (grok.hpp pauseFolder): in its own start folder, named for its session
    if (t.s.kind == "grok") return joinPath(grok::pauseFolder(sm.env->resolvePath(t.s.cwd)), (t.grokSession.empty() ? "grok-" + t.s.id : pauseSidOf(t)) + ".md");
    return pauseFileOf(pauseSidOf(t));
  }
  std::string pauseDir() const { return joinPath(stateDir, "pause"); }
  void typePrompt(const std::string& id, const std::string& text, bool esc);
  // kind: why ("deck" | "pc" | "account" | "wifi", pause.hpp pauseKinds); resumeTile: "" = the pause's own; resumeAll
  // all: every running Claude session, paused or not (2026-12-01; main.js resumeAll opts.all)
  bool resumable(const Tile& t) const { return !t.s.exited && ((t.s.kind == "claude" && t.s.sessionId && !t.s.sessionId->empty()) || ((t.s.kind == "agy" || t.s.kind == "codex" || t.s.kind == "grok") && t.pty)); }
  // a tile that runs an agent which is not Claude Code: a Gemini (agy) tile, a Codex tile or a Grok tile. Its status is
  // "shell" while it runs, it never sleeps, it ends on a gentle Ctrl+C (a Grok tile: never, killPty), and it takes
  // special prompts.
  static bool agentKind(const std::string& k) { return k == "agy" || k == "codex" || k == "grok"; }
  bool pauseTile(const std::string& id, bool untilRestart, std::string& why, const std::string& kind = "deck");
  bool resumeTile(const std::string& id, std::string& why, const std::string& kind = std::string());
  int pauseAll(bool untilRestart, const std::string& kind = "deck");
  int resumeAll(const std::string& kind = std::string(), bool all = false);
  void pauseTick();
  // auditors and their children (main.js makeAuditor / setAuditorChild / auditorTick; auditors.hpp)
  std::string auditorInbox(const std::string& id) const { return joinPath(joinPath(stateDir, "auditors"), id); }
  json makeAuditor(const std::string& id, const json& string, const json& role, std::string& why);   // role "qb" | "chat"; none = an auditor
  bool unmakeAuditor(const std::string& id, std::string& why, const std::string& leftWhy = "un-made");
  json setAuditorChild(const std::string& id, const std::string& parent, std::string& why);
  bool unchildTile(const std::string& id, std::string& why, const std::string& leftWhy = "un-childed");
  void tellChildLeft(const std::string& parent, const std::string& id, int n, const std::string& title, const std::string& leftWhy);
  void logAuditorFile(const std::string& from, int n, const std::string& name, const std::string& outcome);
  void endAuditorTies(const std::string& id);
  bool auditorSend(const std::string& itemId, std::string& why);
  bool auditorDrop(const std::string& itemId, std::string& why);
  std::string moveAuditorFile(const std::string& from, const std::string& name, const std::string& sub, const std::string& note);
  void refuseAuditorFile(const std::string& from, const std::string& name, const std::string& why = std::string());
  void drainAuditorInboxes(double at);
  void auditorTick();
  // the shell-host scan
  void scanShellHosted();

  // ---------------------------------------------------------------- deck_parity.cpp
  void initParity();                        // the ask feed and the cloud poller (before the first meta)
  void startTileModelInbox();               // a session's request to change its own tile's model / effort (tilemodel.hpp)
  json setTileModel(const std::string& id, const json& change, std::string& why);
  json applyTileModelRequest(const json& req);
  void tileModelTick();
  std::unique_ptr<TileModelInbox> tileModelInbox; int tileModelTimer = 0;
  // THIS deck's Claude models (tilemodel.hpp buildModels; deck_models.cpp): the built-in rows, the edition's published
  // ids, ids learned from the deck's own sessions, the person's rows (settings.claudeModels). meta.models.
  ModelList models;
  json modelsPublished = json::array(), modelsLearned = json::array();   // <state>/models.json
  void initModels();
  void rebuildModels(bool push);
  void saveModels();
  void learnModel(const Tile& t);
  json setPublishedModels(const json& ids);
  // connected sessions (links.hpp; 2026-12-03): two Claude tiles told about each other, deck-link's requests
  Links links; std::unique_ptr<LinksInbox> linksInbox;
  // ...and a Codex or Grok tile's own links folder (<start folder>/.flight-deck/links: the one place its sandbox lets it
  // write; release 41), each an inbox of its own, looked at beside the main thread with the deck's own
  std::map<std::string, std::unique_ptr<LinksInbox>> agentLinkInboxes;
  std::string agentLinksDir(const Tile& t) const;
  void agentLinksFolder(const Tile& t);      // made, with a .gitignore of `*` beside it, when a link with the tile opens
  std::string deckLinkCommand() const;       // `node "<home>/.local/bin/deck-link"`: how a session without a skill runs it
  // a Codex or Grok start's environment for bin/deck-link: its own key (CLAUDE_DECK_TILE_KEY, and CLAUDE_DECK_TILE_PROOF,
  // which their commands keep: links.hpp) and its links folder (CLAUDE_DECK_LINKS)
  void agentLinkEnv(Tile& t, EnvList& env);
  void agentAddDirs(Tile& t, std::vector<std::string>& args);   // a Codex or Grok auditor's inbox as --add-dir (deck.cpp; row 3.6)
  void loadLinks(const std::set<std::string>& back);   // links.json; a link whose tile did not come back ends
  void startLinksInbox();
  void saveLinks();
  json linkParty(const Tile& t, const session::LiveMap& live);
  void queueLink(const std::string& target, const std::string& text, const std::string& link, const std::string& what);
  json connectTiles(const std::string& a, const std::string& b, const json& purpose, const std::string& by, std::string& why);
  bool disconnectLink(const std::string& id, const std::string& how, const std::string& byTile, std::string& why);
  void endLinksOf(const std::string& id);
  json handleLinkRequest(const json& raw);
  json handleCtlRequest(const json& raw, const json& parties);   // bin/deck-ctl: a session managing tiles (settings.sessionsMayManage)
  // ---- the board (board.hpp, deck_board.cpp): lines every session can post and read; a reply is typed to its line's author
  Board board;
  size_t boardLogLost = 0;                                       // rows of the record that could not be written since the last one that could
  // The board's files are written BESIDE the main thread, one job at a time: what goes to the archive, then the record's
  // rows, then board.json (2026-12-30: board.json was 1.9 MB, written whole and flushed at each post and most reads, over
  // 2,100 times that day, on the main thread). What comes while a job is out waits for the next one. With no quick worker
  // each is written at once, in place.
  struct BoardJob {
    std::string rows; size_t rowCount = 0;                       // the record's
    std::string lines; std::vector<int> ids;                     // the archive's
    std::shared_ptr<Board> save;                                 // the board as it is to be in board.json; null = not this time
    bool sweep = false; double at = 0;                           // the archive's own old files go
    std::mutex lock; bool ran = false;                           // whoever comes first does it: the worker, or the deck at its quit
    bool rowsOk = true, linesOk = true, saveOk = true; std::vector<std::string> swept;
  };
  std::string boardRows; size_t boardRowCount = 0;
  bool boardDirty = false, boardRetry = false;                   // to be saved; to be saved again at the next tick (it failed)
  bool boardArchiveDue = false, boardAtQuit = false;             // the next save takes the lines that are to leave; every write in place
  size_t boardArchiveFails = 0; double boardSweptAt = 0; bool boardSweepDue = false;
  std::shared_ptr<BoardJob> boardOut;
  static void boardWrite(Files& files, const std::string& stateDir, BoardJob& job);
  void boardWritten(BoardJob& job);
  void boardFlush();
  void boardQuit();                                              // at the deck's end: everything not written yet, in place
  // an archived line by its number, looked for beside the main thread; the request it is for is answered then
  // (LinksInbox::answer). Returns what the inbox is told meanwhile, or the answer when it was looked for in place
  json boardFind(int n, const json& raw, std::function<json(const BoardLine& found)> then);
  void initBoard();
  void saveBoard();
  json boardView();                                              // meta.board: the newest lines, for the pane
  void boardDeliver(const BoardLine& reply);
  void boardDeliverTo(const BoardLine& line);                    // a line with addressees: typed to each of them
  size_t boardTellAll();                                         // lines for every session: typed to each WORKING session that still owes them; how many were told
  std::vector<Tile*> boardFor(const json& names, const std::string& meId);   // --to: titles, ids, group:<name> -> the tiles; throws the words for the asker
  // the sessions one name stands for: a tile's id or its session's (whole, or 8 characters or more of its start), or the
  // title it goes by, case ignored. byId: ids only. loose: titles compared by their letters and digits alone.
  std::vector<Tile*> sessionsNamed(const std::string& want, bool byId = false, bool loose = false) const;
  void boardLog(json ev);                                        // one line of the board's record (board.hpp kBoardLogFile)
  json handleBoardRequest(const json& raw, const json& parties); // bin/deck-board (through the links' inbox)
  json boardPost(const std::string& text, const std::string& replyTo, bool all = false);   // the person at the deck, from the pane (`all`: for every session, 0.9.14)
  void boardTick();
  void compactNudgeTick(Tile& t, double at);   // settings.compactNudgeK: the note "think about compacting", once per fill
  // a Claude tile's auto-compact window (rules.hpp claudeCompactWindow): by the model its session last answered with,
  // else the tile's own, else its account's
  double claudeWindowOf(const Tile& t) const;
  json linksView(const std::string& id);
  void startDeskInbox();                    // after the restore: a desk is placed in a window
  void armExitWatchdog();
  Entry* primaryEntry();
  std::string tileTitle(const Tile& t) const;          // t.userTitle || t.knownTitle || t.tail.title, "" = none
  std::string boardTitle(const Tile& t) const;         // the name a tile goes by on the board: also a Gemini, Codex or Grok tile's own (deck_board.cpp)
  std::string boardState(const Tile& t) const;         // what `deck-board who` says a tile is doing: such a tile's own turn, never "shell"
  // ask pages
  json doneAsk(const std::string& sessionId, const json& pages);
  void notifyNewAsks();
  json dismissAsk(const std::string& sessionId);
  void openAskLink(const std::string& url);
  // the page viewer
  json pagesShown();
  json viewHtml(const json& p);
  json sessionHtml(const std::string& tileId);
  // the on-call's desks
  json deskWindows();
  json placeDeskTile(Tile& t, Entry** entryOut);
  void notifyDeskOpened(Tile& t, Entry* entry, const json& req, const json& place, const std::string& how);
  json openDeskRequest(const json& req);
  // cloud sessions
  SpawnSpec cloudSpec(const json& s);
  void cloudCreated(Tile& t);
  void cloudTick();
  void syncCloudAccounts();
  std::string openCloud(const json& s);
  json cloudMeta(const Tile& t, const json& c) const;
};

}}  // namespace deck::core
