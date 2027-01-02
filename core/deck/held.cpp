// core/deck/held.cpp — see held.hpp. lib/queue.js, function for function.
#include "held.hpp"
#include "../session/jsutil.hpp"
#include "../session/replay.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <functional>
#include <map>
#include <set>
#include <stdexcept>

namespace deck { namespace core {

namespace js = deck::session::js;

static const double HOLD_WINDOW = 6 * 3600 * 1000.0;   // after a TIMED prompt's time, how long it keeps trying; and how long any one-shot waits for a session that is not running
static const double WAIT_SAID = 3600 * 1000.0;         // a "next turn" prompt that has waited this long says so: in its note (by the hour) and once in the log
static const double TYPING_QUIET = 4000.0;       // a line the deck types waits until the person's last key in that pane is this old (2026-12-27:
                                                 // a board reply landed in the middle of the sentence its person was typing into a Gemini tile)
static const double TURN_OVER_SETTLE = 3000.0;   // a busy session's own turn has been over this long before a held prompt goes in
static const double SPACED_GAP = 3000.0;         // between two texts of start / send pages, whatever their sessions (held.hpp)
static const double SENT_KEEP = 60 * 1000.0;        // a clean send stays listed this long (a minute since 2026-12-07; ten before); a failed one until removed
// MORE THAN FIVE FINISHED ROWS ON ONE TILE (2027-01-02, of a list of "typed?" rows: "can we have these disappear faster if
// there are more than 5?"): the newest five keep their time; of the older ones a clean send goes after 10 seconds, one the
// deck could not confirm after a minute. A failed one never went in: it stays until removed, whatever the number.
static const size_t SENT_MANY = 5;
static const double SENT_KEEP_MANY = 10 * 1000.0;
static const size_t TEXT_MAX = 20000;
static const int DAY = 24 * 60;

static json numJ(double d) { return d == std::floor(d) && std::fabs(d) < 9e15 ? json((int64_t)d) : json(d); }
static double num(const json& v) { return v.is_number() ? v.get<double>() : 0; }

// stripAnsi: CSI sequences become a line break, OSC ... BEL goes
static std::string stripAnsi(const std::string& s) {
  std::string out; out.reserve(s.size());
  for (size_t i = 0; i < s.size();) {
    if (s[i] == '\x1b' && i + 1 < s.size() && s[i + 1] == '[') {
      size_t j = i + 2;
      while (j < s.size() && ((s[j] >= '0' && s[j] <= '9') || s[j] == ';' || s[j] == '?' || s[j] == '<' || s[j] == '=' || s[j] == '>')) j++;
      if (j < s.size() && ((s[j] >= 'A' && s[j] <= 'Z') || (s[j] >= 'a' && s[j] <= 'z'))) { out += '\n'; i = j + 1; continue; }
    } else if (s[i] == '\x1b' && i + 1 < s.size() && s[i + 1] == ']') {
      const size_t j = s.find('\x07', i + 2);
      if (j != std::string::npos) { i = j + 1; continue; }
    }
    out += s[i++];
  }
  return out;
}
bool promptVisible(const std::string& recentIn) {
  // .slice(-262144) counts UTF-16 units; a byte cut that lands inside a character only loses that character
  std::string recent = recentIn.size() > 262144 * 3 ? recentIn.substr(recentIn.size() - 262144 * 3) : recentIn;
  { const size_t units = deck::session::utf16Length(recent); if (units > 262144) recent = deck::session::sliceFromUtf16(recent, units - 262144); }
  const std::string s = stripAnsi(recent);
  auto markerAt = [&](size_t i) {                           // [ \t]*[❯>][ \t ]
    while (i < s.size() && (s[i] == ' ' || s[i] == '\t')) i++;
    if (i < s.size() && s[i] == '>') i++;
    else if (s.compare(i, 3, "\xE2\x9D\xAF") == 0) i += 3;
    else return false;
    return i < s.size() && (s[i] == ' ' || s[i] == '\t' || s.compare(i, 2, "\xC2\xA0") == 0);
  };
  if (markerAt(0)) return true;
  for (size_t i = 0; i < s.size(); i++) {
    if (s[i] == '\n') { if (markerAt(i + 1)) return true; }
    else if (s.compare(i, 3, "\xE2\x94\x80") == 0) { if (markerAt(i + 3)) return true; }
  }
  return false;
}
bool heldInWindow(int mins, int start, int end) {
  if (start == end) return true;
  return start < end ? (mins >= start && mins < end) : (mins >= start || mins < end);
}

HeldPrompts::HeldPrompts(HeldDeps deps) : d_(std::move(deps)) {
  std::string text;
  if (d_.load && d_.load(text)) {
    const json j = json::parse(text, nullptr, false);
    const json& items = js::get(j, "items");
    if (items.is_array()) for (const json& i : items) {
      if (!i.is_object() || !js::truthy(js::get(i, "id")) || !js::truthy(js::get(i, "tileId")) || !js::get(i, "text").is_string()) continue;
      json it = i;
      if (!js::truthy(js::get(it, "kind"))) it["kind"] = "timed";            // older files: timed prompts with an `at`
      if (js::get(it, "state") == "sending") it["state"] = "held";
      items_.push_back(it);
    }
  }
}

json* HeldPrompts::find(const std::string& id) { for (json& i : items_) if (js::get(i, "id") == id) return &i; return nullptr; }
void HeldPrompts::changed() {
  if (d_.save) d_.save(json{ { "items", items_ } }.dump(2, ' ', false, json::error_handler_t::replace));
  if (d_.onChange) d_.onChange();
}
static bool gateIs(const json& i, const char* what) { return js::get(i, "checkpoint") == what; }
static bool oneShot(const json& i) { const std::string k = js::str(js::get(i, "kind")); return k == "timed" || k == "next" || k == "typed"; }
double HeldPrompts::sortKey(const json& i) const { return oneShot(i) ? num(js::get(i, "at")) : num(js::get(i, "createdAt")); }

json HeldPrompts::pub(const json& i) const {
  auto orNull = [&](const char* k) { const json& v = js::get(i, k); return js::truthy(v) ? v : json(); };
  auto keep = [&](const char* k) { return js::get(i, k); };                   // ?? null
  json o = { { "id", js::get(i, "id") }, { "tileId", js::get(i, "tileId") }, { "kind", js::get(i, "kind") }, { "text", js::get(i, "text") },
    { "createdAt", js::get(i, "createdAt") }, { "state", js::get(i, "state") }, { "at", orNull("at") }, { "everyMin", orNull("everyMin") },
    { "startMin", keep("startMin") }, { "endMin", keep("endMin") }, { "trigger", orNull("trigger") }, { "sentAt", orNull("sentAt") },
    { "lastSentAt", orNull("lastSentAt") }, { "note", orNull("note") }, { "after", orNull("after") } };
  if (js::truthy(js::get(i, "checkpoint"))) o["checkpoint"] = js::get(i, "checkpoint");   // (only on a prompt that has it)
  if (js::get(i, "answers").is_number()) o["answers"] = js::get(i, "answers");             // (an answer to a question: held.hpp)
  if (js::truthy(js::get(i, "src"))) o["src"] = js::get(i, "src");                          // ("board": a line of the deck's board)
  return o;
}

json HeldPrompts::add(const std::string& tileId, const json& spec) {
  const HeldTile t = d_.tile(tileId);
  if (!t.exists) throw std::runtime_error("no such session");
  if (t.kind != "claude" && t.kind != "agy" && t.kind != "codex" && t.kind != "grok") throw std::runtime_error("only a Claude or Gemini session takes a special prompt");   // a Gemini tile since 2026-12-03; Codex, Grok since 2026-12-16 / 17
  const json& rawText = js::get(spec, "text");
  std::string text = rawText.is_null() ? std::string() : js::toString(rawText);
  { std::string n; for (size_t k = 0; k < text.size(); k++) { if (text[k] == '\r') { n += '\n'; if (k + 1 < text.size() && text[k + 1] == '\n') k++; } else n += text[k]; } text = js::trim(n); }
  if (text.empty()) throw std::runtime_error("nothing to send");
  const size_t len = deck::session::utf16Length(text);
  if (len > TEXT_MAX) throw std::runtime_error("too long (" + std::to_string(len) + " characters; " + std::to_string(TEXT_MAX) + " at most)");
  const std::string kind = js::truthy(js::get(spec, "kind")) ? js::toString(js::get(spec, "kind")) : "timed";
  const double now = d_.now();
  json base = { { "id", d_.uuid() }, { "tileId", tileId }, { "sessionId", js::truthy(t.sessionId) ? t.sessionId : json() }, { "kind", kind }, { "text", text },
    { "createdAt", numJ(now) }, { "state", "held" }, { "tries", 0 }, { "note", nullptr } };
  if (js::get(spec, "src") == "board") { base["src"] = "board"; if (js::get(spec, "lines").is_array()) base["lines"] = js::get(spec, "lines"); }   // (lines: their ids, for boardTaken)
  if (js::get(spec, "spaced") == true && (kind == "next" || kind == "typed")) base["spaced"] = true;
  auto n = [&](const char* k) { return js::toNumber(spec.is_object() && spec.contains(k) ? spec[k] : json(std::nan(""))); };
  if (kind == "timed") {
    const double when = n("at");
    if (!(when > 0)) throw std::runtime_error("no time given");
    base["at"] = numJ(when);
  } else if (kind == "next" || kind == "typed") {
    base["at"] = numJ(now);
    // a `next` prompt that FOLLOWS A COMPACTION (lib/queue.js add; afterCompact in tick): one queued while a `/compact`
    // prompt of the same session still waits - Prepare for compaction's "Carry on", from every shell and the phone, and
    // one queued by hand behind a /compact - or one whose spec says so
    if (kind == "next") {
      bool after = js::get(spec, "after") == "compact";
      if (!after) for (const json& x : items_) {
        if (js::get(x, "tileId") != tileId || !oneShot(x)) continue;
        const std::string st = js::str(js::get(x, "state")); if (st == "sent" || st == "failed") continue;
        const std::string tx = js::str(js::get(x, "text"));   // /^\/compact(\s|$)/ (a stored text is trimmed: what follows is its own white space)
        if (tx.compare(0, 8, "/compact") == 0 && (tx.size() == 8 || std::strchr(" \t\n\v\f\r", tx[8]) || (tx.size() > 9 && tx[8] == '\xC2' && tx[9] == '\xA0'))) { after = true; break; }
      }
      if (after) base["after"] = "compact";
    }
    // a series that waits for a checkpoint (held.hpp): the deck's own views' field, a Codex or Grok tile's only
    const json& gate = js::get(spec, "checkpoint");
    const bool gated = t.kind == "codex" || t.kind == "grok";
    if (gated && gate == "ask") base["checkpoint"] = "ask";
    else if (gated && gate == "need") {
      const json* ask = nullptr;
      for (const json& x : items_) if (js::get(x, "tileId") == tileId && gateIs(x, "ask")) ask = &x;   // the newest
      if (!ask) throw std::runtime_error("no checkpoint prompt before this one");
      base["checkpoint"] = "need"; base["askId"] = js::get(*ask, "id"); base["askedAt"] = numJ(num(js::get(*ask, "askedAt")));
      for (const json& x : items_) if (gateIs(x, "need") && js::get(x, "askId") == js::get(*ask, "id") && (js::get(x, "state") == "sending" || js::get(x, "state") == "sent")) base["free"] = true;
    }
    if (kind == "next" && js::get(spec, "answers").is_number()) { base["answers"] = js::get(spec, "answers"); base["emptyComposer"] = true; }   // an answer (held.hpp)
  } else if (kind == "recurring") {
    const double every = js::round(n("everyMin"));
    if (!(every >= 1)) throw std::runtime_error("no interval given (minutes, at least 1)");
    auto wrap = [&](const char* k) { double v = n(k); if (std::isnan(v)) v = 0; const long long r = (long long)js::round(v); return (int)(((r % DAY) + DAY) % DAY); };
    base["everyMin"] = numJ(every); base["startMin"] = wrap("startMin"); base["endMin"] = wrap("endMin"); base["lastSentAt"] = 0;
  } else if (kind == "triggered") {
    const std::string trig = js::trim(js::truthy(js::get(spec, "trigger")) ? js::toString(js::get(spec, "trigger")) : std::string());
    if (trig.empty()) throw std::runtime_error("no trigger named");
    base["trigger"] = trig; base["firedAt"] = 0;
  } else throw std::runtime_error("unknown special-prompt kind: " + kind);
  items_.push_back(base);
  changed();
  return pub(base);
}
bool HeldPrompts::remove(const std::string& id) {
  const size_t before = items_.size();
  items_.erase(std::remove_if(items_.begin(), items_.end(), [&](const json& i) { return js::get(i, "id") == id; }), items_.end());
  if (items_.size() != before) changed();
  return items_.size() != before;
}
// Board lines its session has seen by itself meanwhile (deck-board read, or a reply to one): what waits of them is not typed
// any more. A text of several lines goes only when all of them were seen.
size_t HeldPrompts::boardTaken(const std::string& tileId, const std::set<std::string>& ids) {
  const size_t before = items_.size();
  items_.erase(std::remove_if(items_.begin(), items_.end(), [&](const json& i) {
    const json& l = js::get(i, "lines");
    if (js::get(i, "tileId") != tileId || !l.is_array() || l.empty() || (js::get(i, "state") != "held" && js::get(i, "state") != "due")) return false;
    for (const json& x : l) if (!x.is_string() || !ids.count(x.get<std::string>())) return false;
    return true; }), items_.end());
  if (items_.size() != before) changed();
  return before - items_.size();
}
// The board lines that wait for the same Gemini tile, oldest first, joined into `i`, which goes in now: ONE text, one turn
// (tick: they waited for its turn to end). TEXT_MAX holds for the whole; what does not fit waits for the next time.
static bool boardWait(const json& i) { return js::get(i, "src") == "board" && js::get(i, "kind") == "typed"; }
void HeldPrompts::joinBoard(const std::string& id) {
  json* ip = find(id); if (!ip || !boardWait(*ip)) return;
  const json tileId = js::get(*ip, "tileId");
  std::vector<const json*> rest;
  for (const json& x : items_) if (&x != ip && js::get(x, "tileId") == tileId && boardWait(x) && (js::get(x, "state") == "held" || js::get(x, "state") == "due")) rest.push_back(&x);
  std::stable_sort(rest.begin(), rest.end(), [&](const json* a, const json* b) { return sortKey(*a) < sortKey(*b); });
  std::string text = js::str(js::get(*ip, "text")); json lines = js::get(*ip, "lines").is_array() ? js::get(*ip, "lines") : json::array();
  std::set<std::string> in; size_t n = 1;
  for (const json* x : rest) {
    const std::string more = text + "\n\n" + js::str(js::get(*x, "text"));
    if (deck::session::utf16Length(more) > TEXT_MAX - 100) break;
    text = more; n++; in.insert(js::str(js::get(*x, "id")));
    if (js::get(*x, "lines").is_array()) for (const json& l : js::get(*x, "lines")) lines.push_back(l);
  }
  if (in.empty()) return;
  (*ip)["text"] = "[board] " + std::to_string(n) + " messages came while you worked, the oldest first.\n\n" + text;
  if (!lines.empty()) (*ip)["lines"] = lines;
  items_.erase(std::remove_if(items_.begin(), items_.end(), [&](const json& x) { return in.count(js::str(js::get(x, "id"))) > 0; }), items_.end());
}
void HeldPrompts::forgetTile(const std::string& tileId) {
  const size_t before = items_.size();
  items_.erase(std::remove_if(items_.begin(), items_.end(), [&](const json& i) { return js::get(i, "tileId") == tileId; }), items_.end());
  if (items_.size() != before) changed();
}
size_t HeldPrompts::countFor(const std::string& tileId) const { size_t n = 0; for (const json& i : items_) if (js::get(i, "tileId") == tileId) n++; return n; }
json HeldPrompts::forTile(const std::string& tileId) const {
  std::vector<const json*> v;
  for (const json& i : items_) if (js::get(i, "tileId") == tileId) v.push_back(&i);
  std::stable_sort(v.begin(), v.end(), [&](const json* a, const json* b) { return sortKey(*a) < sortKey(*b); });
  json out = json::array(); for (const json* i : v) out.push_back(pub(*i));
  return out;
}
json HeldPrompts::list() const {
  std::vector<const json*> v;
  for (const json& i : items_) v.push_back(&i);
  std::stable_sort(v.begin(), v.end(), [&](const json* a, const json* b) { return sortKey(*a) < sortKey(*b); });
  json out = json::array(); for (const json* i : v) out.push_back(pub(*i));
  return out;
}

bool HeldPrompts::due(const json& i, double now) const {
  const std::string kind = js::str(js::get(i, "kind"));
  if (kind == "recurring") {
    if (!heldInWindow(d_.minutesOfDay ? d_.minutesOfDay(now) : 0, (int)num(js::get(i, "startMin")), (int)num(js::get(i, "endMin")))) return false;
    const double last = num(js::get(i, "lastSentAt"));
    if (last != 0 && now - last < num(js::get(i, "everyMin")) * 60000) return false;
    return true;
  }
  if (kind == "triggered") {
    const double risen = d_.triggerRisenAt ? d_.triggerRisenAt(js::str(js::get(i, "trigger"))) : 0;
    if (!(risen != 0)) return false;
    return !(num(js::get(i, "firedAt")) >= risen);
  }
  return num(js::get(i, "at")) <= now;
}

// A prompt that needs the checkpoint before it (held.hpp "A SERIES THAT WAITS FOR A CHECKPOINT"): "" = it may go in now,
// else what it waits for. A series whose checkpoint will never come is dropped here: each one of it that still waits
// is "failed", with the reason.
std::string HeldPrompts::checkpointHold(json& i, const HeldTile& t, double now) {
  if (!gateIs(i, "need") || js::truthy(js::get(i, "free"))) return std::string();
  std::string why;
  const double askedAt = num(js::get(i, "askedAt"));
  const json* ask = find(js::str(js::get(i, "askId")));
  const std::string askState = ask ? js::str(js::get(*ask, "state")) : std::string();
  if (askState == "failed") why = "the checkpoint prompt before it was not delivered";
  else if (askedAt == 0 && !ask) why = "the checkpoint prompt before it was removed";
  else if (askedAt == 0 || (ask && askState != "sent")) return "waiting for the checkpoint prompt before it";
  else if (t.status != "idle" || !d_.checkpoint) return "waiting for the session's checkpoint";
  else {
    const HeldCheckpoint c = d_.checkpoint(js::str(js::get(i, "tileId")), askedAt);
    if (c.state == HeldCheckpoint::Ready) return std::string();
    if (c.state == HeldCheckpoint::Waiting) return "waiting for the session's checkpoint";
    why = c.why;
  }
  const json askId = js::get(i, "askId");
  int n = 0;
  for (json& x : items_) {
    const std::string st = js::str(js::get(x, "state"));
    if (!gateIs(x, "need") || js::get(x, "askId") != askId || st == "sent" || st == "failed" || st == "sending") continue;
    x["state"] = "failed"; x["note"] = "not sent: " + why; x["doneAt"] = numJ(now); n++;
  }
  if (d_.said) d_.said(js::str(js::get(i, "tileId")), "no checkpoint: " + why + "; " + std::to_string(n) + (n == 1 ? " prompt" : " prompts") + " behind it not sent");
  return "not sent: " + why;
}

// WHAT BECOMES OF A ROW WHOSE TEXT WENT IN. The deck looks once, three seconds after Enter, whether the session turned busy;
// a big session is slower than that, or was busy and took the line between two steps. Found 2027-01-02: 152 of 152 such
// rows on one deck had reached their sessions, some days before, and each waited for a cross. So the session's own record
// is asked on every tick, and a row it proves is a clean send from when it was typed: an old one goes at once.
bool HeldPrompts::sweepSent(double now) {
  bool dirty = false;
  std::map<std::string, std::vector<double>> byTile;
  for (json& i : items_) {
    if (js::get(i, "state") != "sent") continue;
    const std::string tileId = js::str(js::get(i, "tileId"));
    if (js::truthy(js::get(i, "note")) && d_.took && d_.took(tileId, js::str(js::get(i, "text")), num(js::get(i, "sentAt")))) { i["note"] = nullptr; dirty = true; }
    byTile[tileId].push_back(num(js::get(i, "doneAt")));
  }
  for (auto& t : byTile) std::sort(t.second.begin(), t.second.end(), std::greater<double>());
  const size_t before = items_.size();
  items_.erase(std::remove_if(items_.begin(), items_.end(), [&](const json& i) {
    if (js::get(i, "state") != "sent") return false;
    const bool clean = !js::truthy(js::get(i, "note"));
    const double doneAt = num(js::get(i, "doneAt")), age = now - doneAt;
    if (clean && age > SENT_KEEP) return true;
    const std::vector<double>& all = byTile[js::str(js::get(i, "tileId"))];
    return all.size() > SENT_MANY && doneAt < all[SENT_MANY - 1] && age > (clean ? SENT_KEEP_MANY : SENT_KEEP);
  }), items_.end());
  return dirty || items_.size() != before;
}

void HeldPrompts::tick() {
  const double now = d_.now();
  bool dirty = sweepSent(now);
  std::set<std::string> taken;
  for (const json& i : items_) if (js::get(i, "state") == "sending") taken.insert(js::str(js::get(i, "tileId")));
  std::set<std::string> waiting;   // tiles with an earlier prompt of this pass still held (a prompt after a compaction never overtakes one)
  std::vector<std::string> order;
  { std::vector<const json*> v; for (const json& i : items_) v.push_back(&i);
    std::stable_sort(v.begin(), v.end(), [&](const json* a, const json* b) { return sortKey(*a) < sortKey(*b); });
    for (const json* i : v) order.push_back(js::str(js::get(*i, "id"))); }
  auto hold = [&](json& i, const std::string& note) {
    if (js::get(i, "note") != note || js::get(i, "state") != "due") { i["state"] = "due"; i["note"] = note; if (!js::truthy(js::get(i, "heldSince"))) i["heldSince"] = numJ(now); }
  };
  auto fail = [&](json& i, const std::string& note) { i["state"] = "failed"; i["note"] = note; i["doneAt"] = numJ(now); };
  for (const std::string& id : order) {
    json* ip = find(id); if (!ip) continue;
    json& i = *ip;
    const std::string state = js::str(js::get(i, "state"));
    if (state == "sent" || state == "failed") continue;   // (sweepSent)
    if (state == "sending") continue;
    if (!due(i, now)) continue;
    const std::string tileId = js::str(js::get(i, "tileId"));
    if (taken.count(tileId)) { hold(i, "another special prompt is going in first"); dirty = true; continue; }
    const HeldTile t = d_.tile(tileId);
    if (!t.exists) { fail(i, "the session is no longer in the deck"); dirty = true; continue; }
    const double at = num(js::get(i, "at"));
    if (js::get(i, "answers").is_number() && num(js::get(i, "answers")) != t.askedAt) { fail(i, "not sent: the question was answered, or asked anew"); dirty = true; continue; }
    if (t.exited || !t.hasPty) {
      hold(i, "the session is not running");
      if (oneShot(i) && now - at > HOLD_WINDOW) { fail(i, "the session was not running"); if (d_.said) d_.said(tileId, "a special prompt was dropped: the session was not running for 6 hours"); }
      dirty = true; continue;
    }
    std::string reason;
    if (js::str(js::get(i, "kind")) == "typed" && t.kind != "grok") {   // "as if typed": no wait for idle, never into a question, no Esc, no prompt-marker test (a Grok tile: never mid-turn, held.hpp)
      if (t.status == "waiting") reason = "the session is waiting for you (a question is up)";
      else if (t.status == "starting") reason = "the session is still starting";
      else if (t.status == "asleep") reason = "the session is asleep";
      else if (t.status == "nostatus") reason = "Gemini reports no status (agy's statusLine bridge is not running)";
      else if (t.status != "busy" && t.status != "idle" && t.status != "shell") reason = "the session is " + t.status;
      // A BOARD LINE FOR A WORKING GEMINI TILE waits for the end of its turn (asked for on 2027-01-01, after 18 lines stood one under
      // the other in a Gemini session's own queue): agy takes typed text one message a turn, each a turn of its own. Here they
      // wait together and go in as one message (joinBoard).
      else if (t.kind == "agy" && t.status == "busy" && js::get(i, "src") == "board" && !(t.turnOverAt > 0 && t.turnOverAt > t.lastInputAt && now - t.turnOverAt >= TURN_OVER_SETTLE))
        reason = "the session is busy: what waits from the board goes in as one message when its turn ends";
    }
    // BUSY, BUT ITS OWN TURN IS OVER (lib/queue.js turnOver; 2026-12-15): Claude Code says busy for as long as a
    // background agent of the session runs, also when the session is back at its prompt. Its transcript says when its
    // own turn ended: the prompt goes in then, as at idle - once that end is TURN_OVER_SETTLE old and NEWER than the last
    // thing typed into the tile (a prompt the deck has just sent, a /compact still running, a person typing: none has a
    // turn end after it yet).
    // ...AND A PROMPT THAT FOLLOWS A COMPACTION (`after: "compact"`; lib/queue.js afterCompact, 2026-12-16): a session
    // can begin a turn BY ITSELF as its compaction ends (a task notification that was waiting; agy simply goes on), and
    // `next` would hold the prompt until that turn ends, after the work it was meant to start. Once the transcript says
    // the compaction is done - NEWER than the last thing typed into the tile (the deck's /compact line) and than the
    // prompt, and TURN_OVER_SETTLE old - it goes in as if typed. Never ahead of an earlier prompt of the tile that still
    // waits (`waiting`), never into a question (the tests after this one are not reached: busy is not waiting).
    else if (t.status == "busy" && !(t.turnOverAt > 0 && t.turnOverAt > t.lastInputAt && now - t.turnOverAt >= TURN_OVER_SETTLE)) {
      const bool afterCompact = js::get(i, "after") == "compact" && !waiting.count(tileId) && t.compactedAt > 0 && t.compactedAt > t.lastInputAt
        && t.compactedAt >= num(js::get(i, "createdAt")) && now - t.compactedAt >= TURN_OVER_SETTLE;
      // a busy Codex tile with Codex's own queue switched on: the prompt is handed to `codex queue` now, for its next turn
      // (HeldDeps::queue; release 41). No key is typed: none can meet its approval prompt.
      if (!afterCompact && t.kind == "codex" && d_.queue && js::str(js::get(i, "kind")) == "next" && queueBusy(i, tileId, now)) { taken.insert(tileId); dirty = true; continue; }
      if (!afterCompact) reason = "the session is busy";
    }
    else if (t.status == "waiting") reason = "the session is waiting for you (a question is up)";
    else if (t.status == "starting") reason = "the session is still starting";
    else if (t.status == "asleep") reason = "the session is asleep";
    else if (t.status == "nostatus") reason = "Gemini reports no status (agy's statusLine bridge is not running)";
    else if (t.status != "idle" && t.status != "busy") reason = "the session is " + t.status;
    else if (!(t.promptSeen >= 0 ? t.promptSeen == 1 : promptVisible(d_.recentOutput(tileId)))) reason = "no prompt on the screen yet";
    else if (js::truthy(js::get(i, "emptyComposer")) && !t.composerEmpty) reason = "text is in its prompt: send it or clear it first";
    // a person is typing in that pane right now: the deck's own line waits for a pause (it names no time, so it only waits)
    if (reason.empty() && js::str(js::get(i, "kind")) == "typed" && t.lastKeyAt > 0 && now - t.lastKeyAt < TYPING_QUIET) reason = "you are typing in its pane";
    if (reason.empty()) {
      reason = checkpointHold(i, t, now);
      if (js::get(i, "state") == "failed") { dirty = true; continue; }   // its series was dropped
    }
    if (reason.empty() && js::truthy(js::get(i, "spaced")) && spacedAt_ > 0 && now - spacedAt_ < SPACED_GAP) reason = "the text for another session goes in first";
    if (!reason.empty()) {
      // A prompt with a TIME is late after HOLD_WINDOW and is dropped. "Next turn" and "as if typed" name no time: while
      // their session runs they wait for it, however long (lib/queue.js tick; 2026-12-23: a run sat in ONE turn for 15.8
      // hours; the /compact held for its next turn was dropped at 6 hours, unseen). The note says for how long it has
      // waited, by the hour; the log says it once, when the first hour has passed.
      const std::string kd = js::str(js::get(i, "kind"));
      const bool waits = kd == "next" || kd == "typed";
      if (oneShot(i) && !waits && now - at > HOLD_WINDOW) {
        fail(i, "not delivered: " + reason + " for 6 hours after its time");
        if (d_.said) d_.said(tileId, "a timed prompt was dropped: " + reason + " for 6 hours after its time");
      } else if (waits) {
        const long long h = (long long)std::floor((now - at) / WAIT_SAID);
        hold(i, h >= 1 ? reason + ", for " + std::to_string(h) + " h now" : reason);
        if (h >= 1 && !js::truthy(js::get(i, "waitSaid"))) { i["waitSaid"] = true; if (d_.said) d_.said(tileId, "a prompt for its next turn has waited " + std::to_string(h) + " h: " + reason + ". It goes in when the session's turn ends"); }
      }
      else hold(i, reason);
      waiting.insert(tileId);
      dirty = true; continue;
    }
    if (t.kind == "agy") joinBoard(id);
    deliver(id, now);
    taken.insert(tileId);
    dirty = true;
  }
  if (dirty) changed();
}

void HeldPrompts::deliver(const std::string& id, double now) {
  json* ip = find(id); if (!ip) return;
  json& i = *ip;
  const std::string tileId = js::str(js::get(i, "tileId"));
  i["state"] = "sending"; i["tries"] = (int)num(js::get(i, "tries")) + 1; i["note"] = nullptr;
  if (js::truthy(js::get(i, "spaced"))) spacedAt_ = now;
  if (js::truthy(js::get(i, "waitSaid")) && d_.said) d_.said(tileId, "the prompt that waited goes in now, after " + std::to_string((long long)std::floor((now - num(js::get(i, "at"))) / WAIT_SAID)) + " h");
  // a checkpoint asked for: the prompts behind it count its answer from now; the first of those in: the rest are free
  if (gateIs(i, "ask")) { i["askedAt"] = numJ(now); for (json& x : items_) if (gateIs(x, "need") && js::get(x, "askId") == id) x["askedAt"] = numJ(now); }
  else if (gateIs(i, "need")) for (json& x : items_) if (gateIs(x, "need") && js::get(x, "askId") == js::get(i, "askId")) x["free"] = true;
  if (d_.paste) d_.paste(tileId, js::str(js::get(i, "text"))); else d_.write(tileId, "\x1b[200~" + js::str(js::get(i, "text")) + "\x1b[201~");
  if (d_.noteInput) d_.noteInput(tileId);
  // (never an Enter into a Codex tile whose approval prompt came up since: it would be the person's "yes"; into a Grok tile
  // only at its prompt, idle or in a turn it began by itself: a question, a plan review or a first-run screen takes Enter too)
  auto enter = [this, id, tileId] {
    const HeldTile t = d_.tile(tileId);
    if (!t.exists || !t.hasPty) return;
    if (t.kind == "codex" && t.status == "waiting") { noEnter_.insert(id); return; }
    if (t.kind == "grok" && t.status != "idle" && t.status != "busy") { noEnter_.insert(id); return; }
    d_.write(tileId, "\r");
  };
  if (d_.confirmMs == 0) { enter(); if (enterHeldBack(id, now)) return; const bool ok = confirmedNow(tileId); if (!ok && again(id, tileId)) return; finishSent(id, now, ok); changed(); return; }
  { const HeldTile t = d_.tile(tileId); d_.later(t.kind == "grok" ? 300 : 150, enter); }   // (Grok: the Enter in a read of its own, grok.hpp ENTER_AFTER_MS)
  d_.later(d_.confirmMs, [this, id, tileId, now] { confirm(id, tileId, now, 0); });
}
// Handed to Codex's own queue (HeldDeps::queue): "sending" until Codex answered, then sent - or, refused, back to waiting
// for the idle prompt (typed as ever), never queued again. A checkpoint asked this way counts its answer from now, as
// deliver() has it: Codex writes the prompt into its session file when it takes it, and the answer after it.
bool HeldPrompts::queueBusy(json& i, const std::string& tileId, double now) {
  if (js::truthy(js::get(i, "queueRefused"))) return false;
  const std::string id = js::str(js::get(i, "id"));
  const json before = i;
  i["state"] = "sending"; i["note"] = nullptr;
  const bool took = d_.queue(tileId, i, [this, id](bool ok, const std::string& why) {
    json* p = find(id); if (!p || js::get(*p, "state") != "sending") return;
    const std::string tile = js::str(js::get(*p, "tileId"));
    if (ok) { finishSent(id, d_.now(), true); if (d_.said) d_.said(tile, "handed to Codex's own queue (codex queue): it runs at its next turn"); }
    else { (*p)["state"] = "due"; (*p)["queueRefused"] = true; (*p)["note"] = "Codex's queue refused it (" + why + "): it goes in at its next idle prompt"; if (d_.said) d_.said(tile, "codex queue refused a prompt: " + why); }
    changed();
  });
  json* p = find(id); if (!p) return took;
  if (!took) { *p = before; return false; }
  (*p)["tries"] = (int)num(js::get(*p, "tries")) + 1;
  if (gateIs(*p, "ask")) { (*p)["askedAt"] = numJ(now); for (json& x : items_) if (gateIs(x, "need") && js::get(x, "askId") == id) x["askedAt"] = numJ(now); }
  if (d_.noteInput) d_.noteInput(tileId);
  return true;
}

// `since`: when the text went in. A turn begun after that is this prompt's, also when it is over already (the first real
// Grok answered in 1.3 s: the prompt stood as "typed?" though it had been answered)
bool HeldPrompts::confirmedNow(const std::string& tileId, double since) const {
  const HeldTile t = d_.tile(tileId);
  if (since > 0 && t.exists && t.hasPty && t.turnAt >= since) return true;
  const std::string st = t.exists && t.hasPty ? t.status : "off";
  return st == "busy" || st == "waiting";
}
// a standing kind re-arms on the tick's clock; a one-shot is done
void HeldPrompts::finishSent(const std::string& id, double now, bool confirmed) {
  json* p = find(id); if (!p) return;
  json& it = *p;
  const std::string kind = js::str(js::get(it, "kind"));
  if (kind == "recurring") { it["lastSentAt"] = numJ(now); it["state"] = "held"; it["note"] = nullptr; }
  else if (kind == "triggered") { it["firedAt"] = numJ(d_.triggerRisenAt ? d_.triggerRisenAt(js::str(js::get(it, "trigger"))) : now); it["state"] = "held"; it["note"] = nullptr; }
  else { it["state"] = "sent"; it["sentAt"] = numJ(now); it["doneAt"] = numJ(now); it["note"] = nullptr; }
  if (!confirmed && oneShot(it)) {
    const std::string how = num(js::get(it, "tries")) > 1 ? "typed twice" : "typed";
    it["note"] = how + ", but the session did not turn busy \xE2\x80\x94 check it";
    if (d_.said) d_.said(js::str(js::get(it, "tileId")), "a prompt was " + how + ", but the session did not turn busy: look at it");
  }
}
// no turn began, and the session says nothing reached it: the text goes in once more (never a second time)
bool HeldPrompts::again(const std::string& id, const std::string& tileId) {
  json* p = find(id); if (!p || !oneShot(*p) || num(js::get(*p, "tries")) > 1 || !d_.lost) return false;
  const HeldTile t = d_.tile(tileId);
  if (!t.exists || !t.hasPty || !d_.lost(tileId)) return false;
  (*p)["state"] = "due"; (*p)["note"] = "typed, but nothing reached the session: it is typed once more";
  if (d_.said) d_.said(tileId, "a prompt was typed, but nothing reached the session: it is typed once more");
  changed();
  return true;
}
// The text stands in the composer, not sent: say so (a one-shot is done with; a standing kind comes round again)
bool HeldPrompts::enterHeldBack(const std::string& id, double now) {
  if (!noEnter_.erase(id)) return false;
  finishSent(id, now, false);
  if (json* p = find(id)) (*p)["note"] = "typed, but not sent: the session asked for your yes or no just then \xE2\x80\x94 press Enter there once that is answered";
  changed();
  return true;
}
void HeldPrompts::confirm(const std::string& id, const std::string& tileId, double now, int tries) {
  if (enterHeldBack(id, now)) return;
  if (confirmedNow(tileId, now)) { finishSent(id, now, true); changed(); return; }
  const HeldTile t = d_.tile(tileId);
  // Enter once more if it did not turn busy (a paste still being read) - never into a Grok tile: on its empty composer
  // mid-turn an Enter sends the queue and cancels the turn (agent_view/queue.rs try_send_now_queued_from_prompt)
  if (tries < 2 && t.exists && t.hasPty && t.kind != "grok") { d_.write(tileId, "\r"); d_.later(d_.confirmMs, [this, id, tileId, now, tries] { confirm(id, tileId, now, tries + 1); }); return; }
  if (again(id, tileId)) return;
  finishSent(id, now, false); changed();
}

}}  // namespace deck::core
