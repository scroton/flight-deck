// core/deck/deck_keys.cpp — feat/keys-and-questions (release 41, 2026-12-17) on Deck::Impl:
//   - every write into a tile's terminal is watched (watchWrites): what is not the person's own typing is the deck's;
//   - the person's typing (personWrite, from writeTile): the new-line keys of its kind of AI (core/input/newline.hpp: the
//     deck's own "\ then Enter" for Codex, the blank that stops Grok's), and the guess at what its prompt holds
//     (core/input/composer.hpp);
//   - a question Codex asked while it works on, as buttons: its options in the tile's meta, and an option clicked typed as
//     the person's answer through the held path (codexAnswer), only at Codex's idle prompt with an empty composer.
// Kept in a file of its own (deck.cpp, held.cpp and settings.hpp are changed by other branches at the same time).
#include "deck_impl.hpp"
#include "../input/newline.hpp"

namespace deck { namespace core {

using D = Deck::Impl;

namespace {
// A tile's terminal with every write reported first (the person's own are reported too: the report says nothing then)
class WatchedPty : public Pty {
 public:
  WatchedPty(std::unique_ptr<Pty> in, std::function<void(const std::string&)> wrote) : in_(std::move(in)), wrote_(std::move(wrote)) {}
  uint32_t pid() const override { return in_->pid(); }
  int cols() const override { return in_->cols(); }
  int rows() const override { return in_->rows(); }
  bool write(const std::string& bytes) override { if (wrote_) wrote_(bytes); return in_->write(bytes); }
  bool resize(int cols, int rows) override { return in_->resize(cols, rows); }
  void kill() override { in_->kill(); }
  bool exited() const override { return in_->exited(); }
  std::vector<uint32_t> processTree() const override { return in_->processTree(); }
 private:
  std::unique_ptr<Pty> in_;
  std::function<void(const std::string&)> wrote_;
};
}  // namespace

// spawnTile's: a new process's terminal, watched. A write that is not the person's (personWrite) is the deck's own: the
// "\" the person typed before it is no longer their last key, and what it types counts in the prompt's text.
std::unique_ptr<Pty> D::watchWrites(std::unique_ptr<Pty> p, const std::string& id) {
  if (!p) return p;
  return std::unique_ptr<Pty>(new WatchedPty(std::move(p), [this, id](const std::string& bytes) {
    Tile* t = tileById(id);
    if (!t || t->personWriting) return;
    t->typedKeys.other();
    t->composer.wrote(bytes);
  }));
}

// whether a tile stands at its program's own prompt (idle, or working with its composer open): never at an approval
// prompt, a question of its own, a picker, its setup or first-run screen, while it starts
bool D::atOwnPrompt(Tile& t) {
  if (!t.pty) return false;
  if (t.s.kind == "codex") { const std::string turn = codexTurn(t); return turn == "idle" || turn == "busy"; }
  if (t.s.kind == "grok") { const std::string turn = grokTurn(t); return turn == "idle" || turn == "busy"; }
  return false;
}

// the person's own input into a tile (writeTile): its kind's new-line keys, then into the terminal
void D::personWrite(Tile& t, const std::string& data) {
  if (!t.pty) return;
  trustPersonKey(t, data);                  // the folder-trust prompt is the person's from their first key (deck.cpp)
  std::string out = data;
  if (!terminalReply(data)) {
    const input::BackslashRule rule = input::backslashRuleOf(t.s.kind);
    // (the turn is looked up only for an Enter right after a typed "\": never a cost on any other key)
    const bool armed = data == "\r" && t.typedKeys.armed() && (rule == input::BackslashRule::Deck || rule == input::BackslashRule::ProgramStops);
    out = t.typedKeys.person(data, rule, newlineKeysFor(settings, t.s.kind).backslashEnter, armed && atOwnPrompt(t));
    if (out != data) logEvent("keys", id8(t.s.id) + (rule == input::BackslashRule::Deck ? ": \\ then Enter made a new line" : ": \\ then Enter sent as typed (its box is off)"));
    t.composer.wrote(out);
  }
  t.personWriting = true;
  t.pty->write(out);
  t.personWriting = false;
}

// ---------------------------------------------------------------- a question Codex asked, as buttons
// The answer the person chose that still waits in the held list for this question ({ text, note }), else null
json D::codexAnswerWaiting(const Tile& t) const {
  if (!held || !t.codexHasView || !t.codexView.asked) return json();
  for (const json& i : held->forTile(t.s.id)) {
    const json& a = js::get(i, "answers");
    const std::string st = js::str(js::get(i, "state"));
    if (!a.is_number() || a.get<double>() != t.codexView.askedAt || st == "sent" || st == "failed") continue;
    return { { "text", js::get(i, "text") }, { "note", js::truthy(js::get(i, "note")) ? js::get(i, "note") : json() } };
  }
  return json();
}
// meta codexOptions ([] = none: no question, or one whose answer is not one line) and codexAnswer
void D::codexAskMeta(Tile& t) {
  const bool open = t.codexHasView && t.codexView.asked;
  t.meta["codexOptions"] = open ? json(t.codexView.options) : json::array();
  t.meta["codexAnswer"] = open ? codexAnswerWaiting(t) : json();
}
// codexAnswer(id, index): the option's words typed as the person's answer. The held path does it (held.cpp): at Codex's
// idle prompt with an empty composer, pasted, Enter, confirmed as any prompt the deck types; while Codex works it waits
// there, and the tile says so. One answer a question: a second click replaces the first while it waits. The question
// answered (the person typed something) or asked anew before it goes in: it is dropped (held.cpp `answers`).
json D::codexAnswer(Client& c, const std::string& id, const json& index, std::string& why) {
  Tile* t = tileById(id);
  if (!t || t->s.kind != "codex" || !held) { why = "no such Codex session"; return json(); }
  if (!c.remote && officeLocked(id)) { why = refusedReason(id); return json(); }   // as typing: refused here while a remote drives it (R10)
  if (!t->codexHasView || !t->codexView.asked) { why = "Codex has no question open now (it was answered, or it asked anew)"; return json(); }
  const std::vector<std::string>& opts = t->codexView.options;
  const int i = index.is_number_integer() ? index.get<int>() : -1;
  if (i < 0 || i >= (int)opts.size()) { why = "that is not one of the question's options"; return json(); }
  const double askedAt = t->codexView.askedAt;
  for (const json& x : held->forTile(id)) {
    const json& a = js::get(x, "answers");
    const std::string st = js::str(js::get(x, "state"));
    if (a.is_number() && a.get<double>() == askedAt && st != "sent" && st != "failed" && st != "sending") held->remove(js::str(js::get(x, "id")));
  }
  json item;
  try { item = held->add(id, { { "kind", "next" }, { "text", opts[i] }, { "emptyComposer", true }, { "answers", numJ(askedAt) } }); }
  catch (const std::exception& e) { why = e.what(); return json(); }
  logEvent("codex", id8(id) + ": answer " + std::to_string(i + 1) + " of " + std::to_string(opts.size()) + " to its question, queued for its prompt");
  pushMeta();
  return item;
}

}}  // namespace deck::core
