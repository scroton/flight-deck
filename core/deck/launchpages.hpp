// core/deck/launchpages.hpp — SESSION LAUNCH PAGES (2026-12-24: "Add a new thing to the Claude Deck: session
// launch pages, shown in the same pane as the asks").
//
// When a session hands the user new sessions to start, the overnight-ask skill writes <run>/sessions.json and builds
// <run>/LAUNCH.html (its tools/launch_page.py): one row per session - the tile's name, its account, what it does, its
// ask (<run>/<dir>/ASK.md). The deck lists those next to the ask pages - "Start sessions: <title> (N)" - and shows
// each as rows it draws ITSELF, with Start / Copy ask / Copy rename on every row. The run's own LAUNCH.html is never
// loaded by the deck: a page out of a run folder is content, and nothing in it may start a session.
//
// HOW THE DECK FINDS THEM: a registration, not a search. An ask page is found by a look at ONE folder the skill
// writes (asks.hpp: <state_dir>/<session id>.json); a launch page lives in a run folder that can be anywhere, so
// launch_page.py writes a small record of each page it builds into one folder of its own:
//   <dir>/<id>.json   { "v": 1, "id", "run", "title", "page", "built": <ms>,
//                       "sessions": [{ "order", "dir", "tile", "account", "model", "does", "cwd"? }] }
//   <dir> = LAUNCH_PAGE_STATE_DIR, else <home>/.local/state/launch-pages. The deck READS that folder (every
//   kAskScanMs, with the ask pages' folder and like it beside the main thread) and never writes it.
// The ask itself is not in the record: the deck reads <run>/<dir>/ASK.md at the moment it is copied or typed, so a
// page whose asks changed needs no rebuild here. `dir` is one folder name (no separator, no ".."): nothing else is read.
//
// WHAT THE DECK KEEPS OF ITS OWN: <state>/launch-pages.json - which rows are started (by the deck's Start, by a tile
// seen with the row's title, by hand) and which pages were dismissed. A page leaves the list when every row is started
// (and the ask of each one the deck started went in and began a turn) or it is dismissed; a rebuild after a dismissal lists it again while a row is still to start. A record older than
// kLaunchKeepMs is not listed.
//
// A SECOND KIND, FOR SESSIONS THAT ALREADY RUN (2026-12-28, of a start page bent into "paste this line into each
// of the 5 tiles": "a different version that sessions can send, that will preserve the instructions and check the name
// correctly"). A record that says "kind": "send" is a page of TEXT FOR OPEN TILES - "Send to sessions: <title>":
//   - "note": what the person is to know or do, shown under the title as it was written (its line breaks kept). Any
//     page may carry one; before, such words had only the title to go in.
//   - a row's "tile" names a session that is IN the deck: the title it goes by (case ignored), or - "session" - 8 or
//     more characters of its tile's or its session's id, which wins (a title can change, an id cannot). The deck says
//     on the row which session it found, or that none or several answer to the name; it never guesses among several.
//   - no account, no model, no rename: nothing is started. Send types the row's text (<run>/<dir>/ASK.md, as it is)
//     into that session as the person's paste would arrive - between two of its steps when it works, at its prompt
//     when it is idle ("when": "idle" on the page: only at its idle prompt).
//   - a tile that has a row's name does NOT tick the row (on a start page it does): here the tile is there from the
//     first moment. A row is ticked by Send, or by hand.
//   - "by": the tile id of the session that made the page. That session may send the page itself (bin/deck-ctl send,
//     0.9.14; deck_launch.cpp ctlSend): the same texts, each under a first line that says which session sent it and
//     that it is not the user's word. A record without it is the person's alone to send.
// A kind this deck does not know is not listed: it could not say what its buttons would do.
//
// A ROW THE PERSON APPROVED AHEAD (0.9.15; 2026-12-28, of a send he reads in the evening and its session sends
// in the night when its condition is met: "In 0.9.15, right after"). Approve on a send page's row types nothing: the
// deck keeps WHEN and the sha256 of the row's text as it would be typed then. When the session that made the page
// later sends that row (deck-ctl send), and the text is still that text, it is typed as the person's own Send types
// it - no first line - and the row says who sent it and when it was approved. A text that changed since makes the
// approval VOID: the row waits for the person again (the look at the folder reads the approved rows' texts and says
// so on the row before anybody sends). Only a window's call approves: no session can approve a row.
//
// A THIRD KIND, "run": commands the person runs with one press (runpage.hpp says what it is and what guards it;
// deck_run.cpp runs it). Only a window of this computer is shown one: a phone and a remote desk never get it.
//
// A CODEX OR GROK TILE'S OWN FOLDER (asked for on 2027-01-01: a Codex session opens, closes and moves no tile; it makes a page
// for that). Its sandbox lets it write only inside its workspace, so the page tool leaves the record in
// <the tile's start folder>/.flight-deck/launch-pages when the folder above refuses it, and the deck reads that folder of every
// Codex and Grok tile it has (LaunchOwn). Less is taken from there: start and send pages only, never commands to run; the page's
// own folder must be inside the tile's start folder; its maker is a tile of that folder or nobody; an id the folder above
// has stays that folder's. A tile that is gone takes its pages off the list; what was started of them is remembered.
//
// PURE: files through Files, time through Clock, no timers of its own (the deck's ask scan drives it).
#pragma once
#include "seams.hpp"
#include "tilemodel.hpp"
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <string>
#include <vector>

namespace deck { namespace core {

constexpr double kLaunchKeepMs = 7 * 24 * 3600e3;   // a page built longer ago than this is not listed
constexpr uint64_t kLaunchRecordMax = 256 * 1024;   // a record is a few KB; anything larger is not one
constexpr size_t kLaunchRowsMax = 60;
constexpr size_t kLaunchAskMax = 200 * 1024;        // an ASK.md is a few KB
constexpr size_t kLaunchNoteMax = 2000;             // a page's note for the person, in bytes
constexpr size_t kRunWordsMax = 2400, kRunNameMax = 800;   // a run page's texts and names, in bytes (the page tool: 600 and 200 characters)

std::string launchStateDir(Files& files, Env& env);   // LAUNCH_PAGE_STATE_DIR, else <home>/.local/state/launch-pages
bool launchIdOk(const std::string& id);               // [A-Za-z0-9_-]{4,64}
bool launchDirOk(const std::string& dir);             // one folder name: no separator, no "..", 1 to 80 bytes

// One look at the folder (any thread; nothing of the feed is touched): the names, a stat of each, a read of each that changed.
// asks (0.9.15): the rows the person approved ahead and nobody sent yet - "<page id>\n<dir>" and the row's ASK.md; the
// look reads each and gives the hash of its text (launchTextHash), for the feed to see whether the approval still stands
struct LaunchOwn { std::string dir, root; std::vector<std::string> tiles; };   // one agent folder: its launch-pages, the start folder, the tiles that run there
struct LaunchLookPlan { std::string dir; std::vector<LaunchOwn> own; std::map<std::string, std::pair<double, uint64_t>> known; std::vector<std::pair<std::string, std::string>> asks; };   // id -> (mtimeMs, size)
struct LaunchLook {
  struct File { std::string id; double mtimeMs = 0; uint64_t size = 0; bool fresh = false; json data; int own = -1; };   // own: which of plan.own it lies in, -1 = the folder itself
  bool dirThere = false;
  std::vector<LaunchOwn> own;                         // plan.own, as it was looked at
  std::vector<File> files;
  std::map<std::string, std::string> askHash;         // of plan.asks: those that could be read
};
LaunchLook launchLookAt(Files& files, const LaunchLookPlan& plan);
// A row's text as it is typed: the file without a BOM, with one kind of line end, its end trimmed. "" + why when it
// cannot be given. And the hash an approval keeps of it (sha256, hex).
std::string launchAskRead(Files& files, const std::string& file, std::string& why);
std::string launchTextHash(const std::string& text);

// session: a send row's id (8+ characters), "" = by its title. ai: the kind of session a START row is for, from the
// record's "ai": "" = Claude (none named, or "claude"), "agy" ("gemini" or "agy"), "codex", "grok"; any other word is
// kept as "?" + the word, and such a row is never started
// changes, undo, checked: a RUN row's (runpage.hpp): what its command changes, whether it can be undone, what was checked
struct LaunchRow { std::string dir, tile, account, model, does, cwd, session, ai, changes, undo, checked; double order = 0; };
// by: a send page - the tile of the session that made it (the record's "by": the tool writes the tile it ran in). Only
// that session may send the page itself (deck-ctl send, 0.9.14); "" = nobody but the person
struct LaunchPage { std::string id, run, title, page, note, by; bool send = false, idle = false; double built = 0; std::vector<LaunchRow> rows;   // send: text for open tiles; idle: typed only at an idle prompt
  // run: commands to run (runpage.hpp). tool: by the clean-up tool, from its page `file` with the fingerprint `sha`; close: the
  // session that made the page (`by`) is closed first; why: what stops that session from running them; cwd: where they start
  bool run_ = false, tool = false, close = false;
  bool calm = false;   // its file passed the look "cleanup" when the record was read (the asks tile's word; the pane asks runShow)
  std::string bySession;   // the session that made it, when the record says so: `by` can hold another one by now
  std::string bad;         // the deck could not take the record as it is (a text too long, a row or a folder it does not take): said, and nothing of it is run
  std::string file, sha, why, cwd;
  std::string own; };      // the agent folder its record lies in, "" = the folder every session writes to
// what became of a run page's press: "wait" (for its session to finish), "closing", "running", "done", "failed",
// "stopped" (its tile was closed or started again), "lost" (the deck was closed while it ran)
struct LaunchRun { double at = 0, endedAt = 0; std::string state, tile, note; };

class LaunchFeed {
 public:
  LaunchFeed(Files* files, Clock* clock, std::string dir, std::string stateFile);
  const std::string& dir() const { return dir_; }
  void setOwn(std::vector<LaunchOwn> own) { own_ = std::move(own); }   // before each look
  std::shared_ptr<LaunchLookPlan> lookPlan() const;
  bool apply(LaunchLook& look);                       // true = the list changed
  // The tiles the deck has now, title -> tile id: a row whose tile exists is started ("seen"). True = something changed.
  bool seeTiles(const std::map<std::string, std::string>& titles);
  // meta.launches: the pages to list, newest first. `account`: what the deck knows of a row's account ({ id, label, abbr }
  // or null: no such account here).
  // `target`: the session a send page's row is for, as the deck finds it now ({ id, title, ... }, or { why } when none
  // or several answer to the row's name).
  json view(const std::function<json(const std::string& account)>& account, const ModelList* models = nullptr,   // models: the deck's own list (none: the built-in rows)
            const std::function<json(const LaunchRow& row)>& target = nullptr,
            // a start row that is not for Claude: { acct: { id, label, abbr, ai } or null, why: the reason or null }
            const std::function<json(const LaunchRow& row)>& agent = nullptr) const;
  const LaunchPage* page(const std::string& id) const;
  const LaunchRow* row(const std::string& id, const std::string& dir) const;
  bool started(const std::string& id, const std::string& dir) const;
  // `heldId`: a send page's row - the held prompt its text became (0.9.14: the row says what became of it)
  // `by`: the row was sent by its page's own session (0.9.14): that session's name, for the row to say
  // `approvedAt` (0.9.15): the row went out on the person's approval of that moment
  void markStarted(const std::string& id, const std::string& dir, const std::string& how, const std::string& tileId, const std::string& heldId = std::string(), const std::string& by = std::string(), double approvedAt = 0);
  // A row approved ahead (0.9.15). approve: `text` is the row's text now (askText); false when there is no such row or
  // it is started already. approval: 0 none, 1 it stands, 2 void (its text changed since). approvalHolds: `text` is
  // what would be typed now - true when it is the approved text; when it is not, the approval is void from here on.
  bool approve(const std::string& id, const std::string& dir, const std::string& text);
  bool unapprove(const std::string& id, const std::string& dir);
  int approval(const std::string& id, const std::string& dir, double* at = nullptr) const;
  bool approvalHolds(const std::string& id, const std::string& dir, const std::string& text);
  // the held prompts of sent rows that nothing is known of yet; and what became of one: typed (when; `note` = the held
  // prompt's own, if it has one), or not typed (typedAt 0, `note` says why)
  std::vector<std::string> heldOpen() const;
  bool heldDone(const std::string& heldId, double typedAt, const std::string& note);
  void unmark(const std::string& id, const std::string& dir);
  void dismiss(const std::string& id);
  const LaunchRun* runOf(const std::string& id) const;   // a run page's press; null = not pressed
  void setRun(const std::string& id, const LaunchRun& run);
  void clearRun(const std::string& id);                  // the press was taken back before anything ran
  // <run>/<dir>/ASK.md, read now. "" + why when it cannot be given.
  std::string askPath(const std::string& id, const std::string& dir) const;
  std::string askText(const std::string& id, const std::string& dir, std::string& why) const;
 private:
  struct Mark { double at = 0; std::string how, tile, held, by; double typed = 0; std::string note; double approved = 0; };
  struct Approval { double at = 0; std::string hash; bool gone = false; };   // gone: the text is no longer the approved one
  struct State { std::map<std::string, Mark> started; std::map<std::string, Approval> approved; double dismissed = 0; LaunchRun run; };
  bool listed(const LaunchPage& p) const;
  void load();
  void save();
  Files* files_; Clock* clock_; std::string dir_, stateFile_;
  std::vector<LaunchOwn> own_;
  std::map<std::string, LaunchPage> pages_;
  std::map<std::string, std::pair<double, uint64_t>> known_;
  std::map<std::string, State> state_;
  std::map<std::string, std::string> titles_;         // as the last seeTiles had them
};

// "Opus 5.6", "opus", "Opus 5.6, high", "claude-opus-5-6 · xhigh" -> the tile model's id and the effort ("" = none named
// or not one the deck knows: the account's default)
void launchModel(const std::string& text, std::string& model, std::string& effort, const ModelList* models = nullptr);

}}  // namespace deck::core
