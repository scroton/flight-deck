// core/deck/held.hpp — special prompts (lib/queue.js HeldPrompts), ported: a message the deck keeps for one
// session and types in when a condition is met — timed, next (the next idle-at-prompt), recurring (a daily
// window + interval), triggered (a named trigger's rising edge). PURE: the tile, the clock, the file and the
// timers come in as functions. The due rule is the one core/model/prompts.hpp also holds; this file is the whole
// class (the list, its file, the delivery: bracketed paste, Enter, the busy confirmation).
#pragma once
#include "../third_party/nlohmann/json.hpp"
#include <functional>
#include <set>
#include <string>
#include <vector>

namespace deck { namespace core {

using json = nlohmann::json;

// lib/queue.js promptVisible: the prompt marker (❯ or >) at the start of a line of the recent output
bool promptVisible(const std::string& recent);
bool heldInWindow(int mins, int start, int end);

// promptSeen: the tile's own answer to "its prompt is on the screen" (a Gemini tile's: 1 / 0); -1 = promptVisible here
// turnOverAt: when the session's own turn ended (ms; 0 = one is running, or not known: session/transcript.hpp TailFacts);
// lastInputAt: when something was last typed into the tile, by a person or by the deck (0 = never).
// lastKeyAt: when a PERSON last typed a key into the tile (0 = never): a line the deck types ("typed") waits until
// that is TYPING_QUIET old, so it does not land in the middle of what they are typing (held.cpp).
// compactedAt: when the session's last compaction was done (ms; 0 = none known): Claude's /compact output record
// (session/transcript.hpp TailFacts), a Gemini tile's first MODEL row after agy's CHECKPOINT row (agy.hpp View).
struct HeldTile { bool exists = false; std::string kind; json sessionId; bool exited = false, hasPty = false; std::string status; int promptSeen = -1; double turnOverAt = 0, lastInputAt = 0, lastKeyAt = 0, compactedAt = 0, turnAt = 0;   // turnAt: when its newest turn began (Codex, Grok: their session files say it)
  bool composerEmpty = true; double askedAt = 0; };   // its prompt holds nothing, as counted; the question it has open (Codex: when it asked; 0 = none)
// AN ANSWER TO A QUESTION (2026-12-17: an option of a question Codex asked, clicked on its tile): a `next` spec may carry
// `answers` (when the question was asked) and `emptyComposer`. It goes in only while the tile's open question is that one
// (else it is dropped: "failed", the question answered or asked anew), and only at an empty composer.

// A SERIES THAT WAITS FOR A CHECKPOINT (2026-12-16: Prepare for compaction on a Codex tile). A `next` / `typed` spec may
// carry `checkpoint`, a field only the deck's own views set, and only for such a series:
//   "ask"    on the first prompt: it asks the session for a checkpoint
//   "need"   on each prompt behind it (the /compact line, the carry-on): it goes in only when the session's answer to
//            the "ask" before it says the checkpoint is made (HeldDeps::checkpoint). Any other answer drops the whole
//            series: state "failed" with the reason in `note`, as a prompt that could not be delivered.
// "need" is bound to the newest "ask" of the same tile as it is added (there must be one); once one of them went in, the
// rest of that series is free (the answer to the /compact is no checkpoint). A prompt without the field - every one a
// person queues, a bare /compact too - is never held or dropped by this: that is why the views say it, and the queue
// does not guess a series from its texts. A tile that is no Codex or Grok tile: the field is left out.
//
// TEXTS FOR SEVERAL SESSIONS AT ONCE, AND A TEXT THAT GOT LOST (2026-12-31: of four Gemini sessions started from one page,
// two never got their ask and one got its last third: agy makes its conversation by itself 1 to 5 seconds after its start,
// and what is typed before that goes nowhere). Three things keep it from happening:
//   - a Gemini tile with no conversation yet counts as still starting (deck_agy.cpp agyStarting: HeldDeps::tile says so);
//   - `spaced: true` on a `next` / `typed` spec (the rows of start and send pages): such texts go in one after the other,
//     SPACED_GAP apart, whatever their sessions;
//   - a prompt after which no turn began, in a session that says for certain that nothing reached it (HeldDeps::lost), is
//     typed once more, never a third time. One that began no turn is said in the log, whatever its kind.
//
// A GROK TILE (2026-12-17; grok.hpp) is typed into only at its idle prompt: `typed` waits as `next` does (a permission
// card can come up mid-turn between two keys, and its digits answer it), its text goes in its own way (HeldDeps::paste),
// ONE Enter follows it and never another (an Enter on its empty composer mid-turn sends its queue and cancels the turn).
struct HeldCheckpoint { enum State { Waiting, Ready, NotReady } state = Waiting; std::string why; };

struct HeldDeps {
  std::function<double()> now;
  std::function<int(double)> minutesOfDay;                       // local minutes since midnight at an instant
  std::function<std::string()> uuid;
  std::function<bool(std::string&)> load;                         // the file's text; false when there is none
  std::function<void(const std::string&)> save;
  std::function<HeldTile(const std::string& tileId)> tile;        // tileById + statusOf
  std::function<std::string(const std::string& tileId)> recentOutput;
  std::function<void(const std::string& tileId, const std::string& data)> write;
  // a prompt's text into the tile, the way its kind takes it (deck_grok.cpp pasteFor); unset = a bracketed paste via write
  std::function<void(const std::string& tileId, const std::string& text)> paste;
  std::function<void(const std::string& tileId)> noteInput;
  std::function<double(const std::string& name)> triggerRisenAt;
  std::function<HeldCheckpoint(const std::string& tileId, double askedAt)> checkpoint;   // asked while the tile is idle
  std::function<void(const std::string& tileId, const std::string& line)> said;           // a line for the deck's log (a dropped series)
  std::function<bool(const std::string& tileId)> lost;            // nothing that was typed has reached its session (a Gemini conversation with nothing in it); unset = never
  // the session's own record holds this text, typed at or after `since` (a Claude tile's transcript: TranscriptTail::tookPrompt); unset = never
  std::function<bool(const std::string& tileId, const std::string& text, double since)> took;
  std::function<void()> onChange;
  std::function<void(double ms, std::function<void()>)> later;    // setTimeout
  double confirmMs = 3000;                                        // 0 = deliver + confirm at once (tests)
  // A "next" prompt for a BUSY Codex tile handed to Codex's own queue (`codex queue`) instead of waiting for its idle
  // prompt (release 41, row 3.9; OFF unless settings.codex.queueWhenBusy). The deck says whether this item may go that way
  // and starts it (true); `done` comes once Codex answered: ok, or why not - the item then waits for the idle prompt as
  // ever, and never tries the queue again. Unset = never.
  std::function<bool(const std::string& tileId, const json& item, std::function<void(bool ok, const std::string& why)> done)> queue;
};

class HeldPrompts {
 public:
  explicit HeldPrompts(HeldDeps deps);
  json add(const std::string& tileId, const json& spec);          // throws std::runtime_error with the JS's words
  bool remove(const std::string& id);
  void forgetTile(const std::string& tileId);
  size_t boardTaken(const std::string& tileId, const std::set<std::string>& ids);   // board lines its session read or answered by itself
  json forTile(const std::string& tileId) const;                  // [pub(item)], in display order
  json list() const;
  void tick();
  size_t countFor(const std::string& tileId) const;
 private:
  json pub(const json& i) const;
  double sortKey(const json& i) const;
  bool due(const json& i, double now) const;
  void changed();
  void deliver(const std::string& itemId, double now);
  bool sweepSent(double now);                                      // finished rows: proved, or gone by age and number (true = something changed)
  void joinBoard(const std::string& itemId);                       // a Gemini tile: every board line that waits for it, one text
  bool confirmedNow(const std::string& tileId, double since = 0) const;
  void finishSent(const std::string& id, double now, bool confirmed);
  void confirm(const std::string& id, const std::string& tileId, double now, int tries);
  std::set<std::string> noEnter_;   // typed, its Enter held back: a Codex tile's approval prompt had come up
  bool enterHeldBack(const std::string& id, double now);
  double spacedAt_ = 0;             // when the newest `spaced` text went in
  bool again(const std::string& id, const std::string& tileId);   // typed, and nothing reached the session: due once more (true)
  bool queueBusy(json& item, const std::string& tileId, double now);   // HeldDeps::queue: handed to Codex's queue (true)
  json* find(const std::string& id);
  std::string checkpointHold(json& i, const HeldTile& t, double now);   // why a "need" waits, "" = it may go; drops its series when it may never
  HeldDeps d_;
  std::vector<json> items_;
};

}}  // namespace deck::core
