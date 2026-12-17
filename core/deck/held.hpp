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
// compactedAt: when the session's last compaction was done (ms; 0 = none known): Claude's /compact output record
// (session/transcript.hpp TailFacts), a Gemini tile's first MODEL row after agy's CHECKPOINT row (agy.hpp View).
struct HeldTile { bool exists = false; std::string kind; json sessionId; bool exited = false, hasPty = false; std::string status; int promptSeen = -1; double turnOverAt = 0, lastInputAt = 0, compactedAt = 0; };

// A SERIES THAT WAITS FOR A CHECKPOINT (2026-12-16: Prepare for compaction on a Codex tile). A `next` / `typed` spec may
// carry `checkpoint`, a field only the deck's own views set, and only for such a series:
//   "ask"    on the first prompt: it asks the session for a checkpoint
//   "need"   on each prompt behind it (the /compact line, the carry-on): it goes in only when the session's answer to
//            the "ask" before it says the checkpoint is made (HeldDeps::checkpoint). Any other answer drops the whole
//            series: state "failed" with the reason in `note`, as a prompt that could not be delivered.
// "need" is bound to the newest "ask" of the same tile as it is added (there must be one); once one of them went in, the
// rest of that series is free (the answer to the /compact is no checkpoint). A prompt without the field - every one a
// person queues, a bare /compact too - is never held or dropped by this: that is why the views say it, and the queue
// does not guess a series from its texts. A tile that is no Codex tile: the field is left out.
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
  std::function<void(const std::string& tileId)> noteInput;
  std::function<double(const std::string& name)> triggerRisenAt;
  std::function<HeldCheckpoint(const std::string& tileId, double askedAt)> checkpoint;   // asked while the tile is idle
  std::function<void(const std::string& tileId, const std::string& line)> said;           // a line for the deck's log (a dropped series)
  std::function<void()> onChange;
  std::function<void(double ms, std::function<void()>)> later;    // setTimeout
  double confirmMs = 3000;                                        // 0 = deliver + confirm at once (tests)
};

class HeldPrompts {
 public:
  explicit HeldPrompts(HeldDeps deps);
  json add(const std::string& tileId, const json& spec);          // throws std::runtime_error with the JS's words
  bool remove(const std::string& id);
  void forgetTile(const std::string& tileId);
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
  bool confirmedNow(const std::string& tileId) const;
  void finishSent(const std::string& id, double now, bool confirmed);
  void confirm(const std::string& id, const std::string& tileId, double now, int tries);
  std::set<std::string> noEnter_;   // typed, its Enter held back: a Codex tile's approval prompt had come up
  bool enterHeldBack(const std::string& id, double now);
  json* find(const std::string& id);
  std::string checkpointHold(json& i, const HeldTile& t, double now);   // why a "need" waits, "" = it may go; drops its series when it may never
  HeldDeps d_;
  std::vector<json> items_;
};

}}  // namespace deck::core
