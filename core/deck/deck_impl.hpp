// core/deck/deck_impl.hpp — Deck::Impl, shared by deck.cpp (tiles, processes, clients, the call table) and
// deck_more.cpp (hibernation, restart when quiet, triggers, sessions elsewhere / past, moves). Private to core/deck.
#pragma once
#include "onedeck.hpp"
#include "agy.hpp"
#include "codex.hpp"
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
#include "auditors.hpp"
#include "edition.hpp"
#include "startup.hpp"
#include "tilemodel.hpp"
#include "links.hpp"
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

#include <deque>
#include <map>
#include <optional>
#include <set>

namespace deck { namespace core {
struct Account;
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
constexpr double HELD_TICK_MS = 2000;      // lib/queue.js start(): how often the held prompts are looked at (5 s until 2026-12-07)
constexpr double TRIGGER_INBOX_MS = 4000;
constexpr double TRIGGER_PARTIAL_MS = 10000;   // an inbox file that is not all there yet is kept this long (lib/triggers.js PARTIAL_KEEP)
constexpr double DESK_INBOX_MS = 1500;                 // lib/deskopen.js start(pollMs = 1500)
constexpr double EXIT_WATCHDOG_MS = 8000;              // main.js armExitWatchdog
constexpr size_t CLOUD_TASK_MAX = 24000;               // main.js CLOUD_TASK_MAX

inline json optJ(const std::optional<std::string>& s) { return s && !s->empty() ? json(*s) : json(); }
inline json numJ(double d) { return d == std::floor(d) && std::fabs(d) < 9e15 ? json((int64_t)d) : json(d); }

extern const char* const kAskGuestReason;            // why a guest deck refuses askDone / askDraft / askClear
bool terminalReply(const std::string& s);            // main.js TERMINAL_REPLY
bool usageNotice(const std::string& text);           // main.js USAGE_NOTICE
std::string cleanTriggerName(const std::string& name);   // lib/triggers.js cleanName ("" = not a name)

struct TrustWatch { std::string text; bool done = false; double since = 0; bool answering = false; int tries = 0; bool entered = false; int quiet = 0; double answerSince = 0; };

struct Tile {
  TileState s;
  std::string linkKey;                     // CLAUDE_DECK_TILE_KEY of this start (links.hpp): memory only, never in tiles.json
  session::Replay replay;
  session::Utf8Decoder decoder;
  std::unique_ptr<Pty> pty;
  uint64_t gen = 0;                        // which process the tile holds: events of an older one are dropped (`tile.pty !== p`)
  uint32_t pid = 0;
  double createdAt = 0;
  std::unique_ptr<session::TranscriptTail> tail;
  std::string tailFile; uint64_t tailOffset = 0;
  // a long stretch of it is being read on the shell's worker (seams.hpp Worker): `tail` stays as it was until the
  // answer comes (tailJob names the read; an answer to an older one is dropped)
  bool tailBusy = false; uint64_t tailJob = 0;
  bool hasPending = false; int pendCols = 0, pendRows = 0; int resizeTimer = 0;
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
  bool agyHasView = false; agy::View agyView;
  agy::OwnTitle agyOwnTitle;               // the name its session gave itself (agy.hpp ownTitle), empty = none
  // a Gemini tile's title: that name, else its first prompt's first line (main.js agyTitleOf)
  std::string agyTitle() const { return !agyOwnTitle.title.empty() ? agyOwnTitle.title : agyHasView ? agyView.title : std::string(); }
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
  double codexAskAt = 0; std::string codexAskText;   // the question it has open, saved with the tile (tiles.json codexAsked)
  std::string codexName; double codexNameAt = 0;
  std::string codexRecent; bool codexApproval = false;   // ...and whether its newest window title says it waits for a yes or no to a command (codex.hpp actionRequired)
  std::string codexTitle() const { return !codexName.empty() ? codexName : codexHasView ? codexView.title : std::string(); }
};

struct SpawnSpec {
  std::string kind;
  std::optional<std::string> account, sessionId, cwd, moveFrom;
  bool force = false;                      // a move: `userswitch --force` (the target copy is backed up)
  std::string moveDir;                     // a move away from an account that is not in Settings: the folder the tile last ran in
  bool hasBrowser = false; std::optional<bool> browser;
  bool hasDesk = false; std::optional<std::string> desk;
  std::string model, prompt;               // this start only
  std::optional<std::string> cloudId, task; // kind 'cloud': the session it holds, or the task `claude --cloud` makes one from
  std::optional<std::string> conversationId;  // kind 'agy': the conversation it resumes (agy --conversation <id>)
  std::optional<std::string> agyAccount;      // kind 'agy': its Gemini account's id; unset = what the tile had (a new tile: the only one)
  std::optional<std::string> codexSession;    // kind 'codex': the session it resumes (codex resume <id>)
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
  std::string promptsDir() const { return joinPath(stateDir, "prompts"); }
  void promptsLook();                       // deck.cpp
  void promptsStart();                      // the reference copies (prompts/defaults, README.txt), then the first look
  std::string promptText(const std::string& id) const { return promptStore.text(id); }
  // The deck's skills (deck_skills.cpp, skills.hpp): Settings > Providers > "Deck skills", and the refresh at the start
  std::vector<skills::Target> skillsTargets();
  std::vector<std::pair<std::string, std::function<void(const json&)>>> skillsWaiting; bool skillsOut = false;
  void skillsRun(const std::string& what, std::function<void(const json&)> done);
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
    std::string exe, cwd; EnvList env; json last; double at = 0; std::string error; } agyPoll;
  std::shared_ptr<bool> agyAlive = std::make_shared<bool>(true);
  std::shared_ptr<bool> tailAlive = std::make_shared<bool>(true);   // a worker's answer (a transcript read, a listing) after shutdown is dropped
  uint64_t tailJobs = 0;                                            // the last read handed to the worker
  bool agyOn() const;                       // installed here, switched on, and this deck may start sessions
  json providersView() const { return providers::view({ { "claude", true }, { "gemini", agyOn() } }); }   // main.js providersView: the registry as the views get it
  bool agyRecheck();                        // Settings opened: look for agy again (one stat)
  agy::FileTimes agyFiles(const json& acct);
  bool agyClaimIn(const json& acct, const std::vector<Tile*>& list);
  agy::Dirs agyDirsOf(const Tile& t);
  std::string agyTurn(Tile& t, bool fresh);   // a Gemini tile's turn for special prompts and auditors (agy.hpp turnOf)
  bool agyAtPrompt(Tile& t);                  // idle, and its prompt on the screen
  agy::Quiet agyQuiet(Tile& t, double at);    // for the restart check and Pause: its turn and its open background tasks (agy.hpp quiet)
  void moveAgyTile(Tile& tile, const std::string& targetId, std::function<void()> ok, std::function<void(const std::string&)> err);
  void agyClaimTick();
  void agyTileTick();
  void agyWatch(Tile& t, const std::string& d);
  void agyErrTick(Tile& t);                // its stderr file: the remote-control refusal noted once, the file emptied past its cap
  void agyShowStderr(Tile& t);             // the file's tail into its pane (an agy that ended with an error)
  const agy::Status* agyLive(const Tile& t) const;
  void syncAgyUsage();
  void agyPollNow();
  json agyUsageView() const;
  // Codex tiles (codex.hpp; deck_codex.cpp): the program ("" = not installed here: no button, no key in the meta), the
  // session files' birth times, a claim made while the restore guard held, and the session index as last read
  std::string codexExePath; codex::FileTimes codexKnown; bool codexUnsaved = false;
  std::string codexIndexText; double codexIndexAt = 0; uint64_t codexIndexSize = 0; double codexIndexMtime = 0;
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
  json codexUsageView() const;              // the newest limits any Codex tile's session file carries, or null
  // the shell-host scan
  std::set<std::string> shellHostSeen; std::map<std::string, int> shellConsoleFails;
  // ask pages (lib/asks.js), the page viewer (lib/viewer.js), the on-call's desks (lib/deskopen.js), cloud sessions (lib/cloud.js)
  std::unique_ptr<AskFeed> asks; bool asksSeenInit = false; json asksSeen;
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
    }
    return nullptr;
  }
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
  void saveState(const json& extra = json::object());
  void saveWindows() { saveState({ { "windows", windowsState() } }); }
  void keepWindowsAtQuit();                // the last window closing: every window closed in the 2 minutes before it
  void saveSettings();
  void loadSettings();
  void loadAccounts();
  void refreshAccounts();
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
  json triggerSet(const std::string& name, bool value, const std::string& by);
  json triggerDeclare(const std::string& name, const std::string& by);
  bool triggerRemove(const std::string& name);
  double triggerRisenAt(const std::string& name) const;
  void drainTriggerInbox();
  // hibernation
  struct HView { std::string id, kind, status; bool hasSession, running, resumable, asleep, pinned; std::vector<std::string> shownBy; int held, background; double lastActivityAt; };
  HView hibernateView(Tile& t, double at);
  void hibernateTick();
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
  bool pausable(const Tile& t) const { return t.pty && !t.s.asleep && !t.s.exited && ((t.s.kind == "claude" && t.s.sessionId && !t.s.sessionId->empty()) || t.s.kind == "agy" || t.s.kind == "codex"); }
  // what a pause is kept under: the session id; a Gemini tile's conversation ("" until it has one), its file named for
  // the conversation, else for the tile; a Codex tile's session ("" until its first prompt made one), likewise
  std::string pauseSidOf(const Tile& t) const { return t.s.kind == "agy" ? t.agyConversation : t.s.kind == "codex" ? t.codexSession : (t.s.sessionId ? *t.s.sessionId : std::string()); }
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
    return pauseFileOf(pauseSidOf(t));
  }
  std::string pauseDir() const { return joinPath(stateDir, "pause"); }
  void typePrompt(const std::string& id, const std::string& text, bool esc);
  // kind: why ("deck" | "pc" | "account" | "wifi", pause.hpp pauseKinds); resumeTile: "" = the pause's own; resumeAll
  // all: every running Claude session, paused or not (2026-12-01; main.js resumeAll opts.all)
  bool resumable(const Tile& t) const { return !t.s.exited && ((t.s.kind == "claude" && t.s.sessionId && !t.s.sessionId->empty()) || ((t.s.kind == "agy" || t.s.kind == "codex") && t.pty)); }
  // a tile that runs an agent which is not Claude Code: a Gemini (agy) tile or a Codex tile. Its status is "shell"
  // while it runs, it never sleeps, it ends on a gentle Ctrl+C, and it takes special prompts.
  static bool agentKind(const std::string& k) { return k == "agy" || k == "codex"; }
  bool pauseTile(const std::string& id, bool untilRestart, std::string& why, const std::string& kind = "deck");
  bool resumeTile(const std::string& id, std::string& why, const std::string& kind = std::string());
  int pauseAll(bool untilRestart, const std::string& kind = "deck");
  int resumeAll(const std::string& kind = std::string(), bool all = false);
  void pauseTick();
  // auditors and their children (main.js makeAuditor / setAuditorChild / auditorTick; auditors.hpp)
  std::string auditorInbox(const std::string& id) const { return joinPath(joinPath(stateDir, "auditors"), id); }
  json makeAuditor(const std::string& id, const json& string, std::string& why);
  bool unmakeAuditor(const std::string& id, std::string& why);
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
  // connected sessions (links.hpp; 2026-12-03): two Claude tiles told about each other, deck-link's requests
  Links links; std::unique_ptr<LinksInbox> linksInbox;
  void loadLinks(const std::set<std::string>& back);   // links.json; a link whose tile did not come back ends
  void startLinksInbox();
  void saveLinks();
  json linkParty(const Tile& t, const session::LiveMap& live);
  void queueLink(const std::string& target, const std::string& text, const std::string& link, const std::string& what);
  json connectTiles(const std::string& a, const std::string& b, const json& purpose, const std::string& by, std::string& why);
  bool disconnectLink(const std::string& id, const std::string& how, const std::string& byTile, std::string& why);
  void endLinksOf(const std::string& id);
  json handleLinkRequest(const json& raw);
  json linksView(const std::string& id);
  void startDeskInbox();                    // after the restore: a desk is placed in a window
  void armExitWatchdog();
  Entry* primaryEntry();
  std::string tileTitle(const Tile& t) const;          // t.userTitle || t.knownTitle || t.tail.title, "" = none
  // ask pages
  json doneAsk(const std::string& sessionId, const json& pages);
  void notifyNewAsks();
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
