// core/deck/deck_more.cpp — the rest of main.js on Deck::Impl: triggers (lib/triggers.js), special prompts' wiring
// (lib/queue.js is core/deck/held.cpp), hibernation + the memory guard, restart when quiet + the update offer,
// sessions elsewhere / past, adopt, account moves, and the shell-host scan (lib/shellhost.js).
#include "deck_impl.hpp"
#include "agentmodel.hpp"

#include <algorithm>
#include <stdexcept>

namespace deck { namespace core {

using D = Deck::Impl;

// ---------------------------------------------------------------- triggers (lib/triggers.js)
std::string cleanTriggerName(const std::string& name) {
  const std::string n = js::trim(name);
  if (n.empty() || n.size() > 64) return std::string();
  for (char c : n) if (!(js::isWordChar((unsigned char)c) || c == '.' || c == '-')) return std::string();
  return n;
}
// The Claude usage reads, in the log: one line when an account's read changes - its state (ok, expired, rate-limited,
// error + why, no-credentials), the plan its sign-in names and where its week ends. Until 2026-12-22 the log said nothing
// of them: when the user's bars read 94 % beside Claude's own app at 38 %, it could not say whether the reads were failing
// (a failed read keeps the last good numbers on the tile without a word). Never a number that moves at every read.
void D::usageNote() {
  if (!usage) return;
  const json& all = usage->data();
  for (auto it = all.begin(); it != all.end(); ++it) {
    const json& v = it.value();
    const std::string state = js::str(js::get(v, "state"));
    std::string said = state.empty() ? std::string("?") : state;
    if (state == "error") said += ": " + js::str(js::get(v, "error"));
    const json& plan = js::get(v, "plan"); const json& ends = js::get(js::get(v, "week"), "resetsAt");
    said += std::string(" (plan ") + (plan.is_string() ? plan.get<std::string>() : std::string("?")) + ", week ends " + (ends.is_string() ? ends.get<std::string>() : std::string("?")) + ")";
    std::string& last = usageSaid[it.key()];
    if (last == said) continue;
    last = said;
    logEvent("usage", it.key() + ": " + said);
  }
}

void D::loadTriggers() {
  triggers.clear();
  std::string text;
  if (!sm.files->read(joinPath(stateDir, "triggers.json"), text)) return;
  const json j = json::parse(text, nullptr, false);
  const json& m = js::get(j, "triggers");
  if (!m.is_object()) return;
  for (auto it = m.begin(); it != m.end(); ++it) {
    const std::string n = cleanTriggerName(it.key());
    if (n.empty() || !it.value().is_object()) continue;
    const double at = js::toNumber(js::get(it.value(), "at"));
    triggers[n] = { js::truthy(js::get(it.value(), "value")), std::isnan(at) ? 0 : at, js::truthy(js::get(it.value(), "by")) ? js::toString(js::get(it.value(), "by")) : std::string() };
  }
}
void D::saveTriggers() {
  json m = json::object();
  for (const auto& kv : triggers) m[kv.first] = { { "value", kv.second.value }, { "at", numJ(kv.second.at) }, { "by", kv.second.by } };
  sm.files->write(joinPath(stateDir, "triggers.json"), json{ { "triggers", m } }.dump(2, ' ', false, json::error_handler_t::replace));
}
void D::triggersChanged() { saveTriggers(); pushMeta(); }
json D::triggerPub(const std::string& name) const {
  auto it = triggers.find(name);
  if (it == triggers.end()) return json();
  return { { "name", name }, { "value", it->second.value }, { "at", numJ(it->second.at) }, { "by", it->second.by } };
}
json D::triggersList() const { json out = json::array(); for (const auto& kv : triggers) out.push_back(triggerPub(kv.first)); return out; }   // std::map: sorted by name
// The list as a Settings panel shows it (0.9.17; 2026-12-28, of the parked projects: "The list of triggers in
// Settings"). Until now no screen showed a trigger: whether one is on, who turned it on and which prompts wait for it
// could be read only with a session's `deck-trigger --list` or in the file. Each row carries the four fields of
// triggersList(), the held prompts that name it (how many, and in which tiles) and one line of the deck's OWN words,
// so that a window, a Mac and a remote desk say the same. meta's `triggers` and triggersList() keep their shape.
namespace {
// when, in the deck's own local time: "14:02" today, "yesterday 14:02", "tue 14:02" within a week, else the date
std::string triggerWhen(double at, double atOff, double now, double nowOff) {
  const double la = at + atOff, ln = now + nowOff;
  const long long da = (long long)std::floor(la / 86400000.0), dn = (long long)std::floor(ln / 86400000.0);
  const int mins = (int)std::floor(std::fmod(std::fmod(la, 86400000.0) + 86400000.0, 86400000.0) / 60000.0);
  char hm[16]; std::snprintf(hm, sizeof hm, "%02d:%02d", mins / 60, mins % 60);
  if (da == dn) return hm;
  if (da == dn - 1) return std::string("yesterday ") + hm;
  if (da < dn && dn - da < 7) { static const char* const days[] = { "sun", "mon", "tue", "wed", "thu", "fri", "sat" }; return std::string(days[(((da % 7) + 7) % 7 + 4) % 7]) + " " + hm; }
  // (days since 1970-01-01 to a date: the usual civil-from-days arithmetic)
  const long long z = da + 719468, era = (z >= 0 ? z : z - 146096) / 146097;
  const long long doe = z - era * 146097, yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
  const long long doy = doe - (365 * yoe + yoe / 4 - yoe / 100), mp = (5 * doy + 2) / 153;
  const long long d = doy - (153 * mp + 2) / 5 + 1, m = mp < 10 ? mp + 3 : mp - 9, y = yoe + era * 400 + (m <= 2 ? 1 : 0);
  char buf[32]; std::snprintf(buf, sizeof buf, "%04lld-%02lld-%02lld", y, m, d);
  return buf;
}
// who set it, in words. `by` is "desk" (this deck's own screens), "remote" (a remote desk or the phone), or what a
// session's drop said (the deck skill's default: session:<its folder's name>): a session's text, so cut and cleaned
std::string triggerBy(const std::string& by) {
  if (by.empty()) return std::string();
  if (by == "desk") return "at this deck";
  if (by == "remote") return "from a remote desk or the phone";
  if (by == "session") return "by a session";
  std::string s; for (unsigned char ch : by) { if (ch < 0x20 || ch == 0x7f) continue; s += (char)ch; if (s.size() >= 60) break; }
  if (s.rfind("session:", 0) == 0) return s.size() > 8 ? "by a session in " + s.substr(8) : std::string("by a session");
  return s.empty() ? std::string() : "by " + s;
}
}
json D::triggersView() {
  const double at = now(), nowOff = sm.clock->localOffsetMs(at);
  const json all = held ? held->list() : json::array();
  json rows = json::array();
  for (const auto& kv : triggers) {
    json r = triggerPub(kv.first);
    int n = 0; std::vector<std::string> in;
    for (const json& h : all) {
      if (js::str(js::get(h, "kind")) != "triggered" || cleanTriggerName(js::str(js::get(h, "trigger"))) != kv.first) continue;
      n++;
      const Tile* t = tileById(js::str(js::get(h, "tileId")));
      std::string title = t ? tileTitle(*t) : std::string();
      if (title.empty()) title = "a session with no title";
      if (std::find(in.begin(), in.end(), title) == in.end()) in.push_back(title);
    }
    r["prompts"] = n; r["tiles"] = in;
    std::string line;
    if (kv.second.value) {
      line = "On since " + triggerWhen(kv.second.at, sm.clock->localOffsetMs(kv.second.at), at, nowOff);
      const std::string who = triggerBy(kv.second.by);
      if (!who.empty()) line += ", turned on " + who;
    } else if (kv.second.at > 0) line = "Off; last turned on " + triggerWhen(kv.second.at, sm.clock->localOffsetMs(kv.second.at), at, nowOff);
    else line = "Off; never turned on";
    line += ". ";
    if (!n) line += "No prompt waits for it.";
    else {
      line += std::to_string(n) + (n == 1 ? " prompt is" : " prompts are") + " typed each time it turns on, in ";
      for (size_t i = 0; i < in.size() && i < 3; i++) line += std::string(i ? ", " : "") + "\"" + in[i] + "\"";
      if (in.size() > 3) line += " and " + std::to_string(in.size() - 3) + " more";
      line += ".";
    }
    r["line"] = line;
    rows.push_back(std::move(r));
  }
  return json{ { "triggers", rows } };
}
json D::triggerSet(const std::string& name, bool value, const std::string& by) {
  const std::string n = cleanTriggerName(name);
  if (n.empty()) throw std::runtime_error("bad trigger name (letters, digits, . _ - only; 64 max)");
  const auto it = triggers.find(n);
  const TriggerRow prev = it == triggers.end() ? TriggerRow() : it->second;
  const bool rising = value && !prev.value;
  triggers[n] = { value, rising ? now() : prev.at, !by.empty() ? by : prev.by };
  triggersChanged();
  return triggerPub(n);
}
json D::triggerDeclare(const std::string& name, const std::string& by) {
  const std::string n = cleanTriggerName(name);
  if (n.empty()) throw std::runtime_error("bad trigger name");
  if (triggers.find(n) == triggers.end()) { triggers[n] = { false, 0, by }; triggersChanged(); }
  return triggerPub(n);
}
bool D::triggerRemove(const std::string& name) {
  const std::string n = cleanTriggerName(name);
  if (n.empty() || triggers.find(n) == triggers.end()) return false;
  triggers.erase(n); triggersChanged();
  return true;
}
double D::triggerRisenAt(const std::string& name) const {
  const auto it = triggers.find(cleanTriggerName(name));
  return it != triggers.end() && it->second.value ? it->second.at : 0;
}
// The inbox: a session (the deck-triggers skill) drops a file naming a trigger; the deck sets it and deletes
// the file. Polled every 4 s (main.js also watches the folder; the poll is its own belt-and-braces).
// The skill's script writes the file in place, so a look can come between the file's creation and its text. A file that
// cannot be read, is empty, or opens a JSON object that does not parse is taken for one still being written: it is LEFT
// for the next look, and removed only once it is TRIGGER_PARTIAL_MS old (a drop that is really malformed). Before
// 2026-12-07 it was deleted at once, and the trigger was lost.
// The poll: the folder is listed beside the main thread; only a file found there brings the drain here.
void D::triggerInboxTick() {
  if (triggerLookOut) return;
  const std::shared_ptr<bool> any = std::make_shared<bool>(false);
  Files* files = sm.files;
  const std::string dir = joinPath(stateDir, "trigger-inbox");
  const double asked = now();
  triggerLookOut = lookBeside([files, dir, any] { *any = !files->list(dir).empty(); },
    [this, any, asked](bool ran) { triggerLookOut = false; slowLookSaid("the trigger inbox", asked); if (ran && *any) drainTriggerInbox(); });
  if (!triggerLookOut) drainTriggerInbox();
}
void D::drainTriggerInbox() {
  const std::string dir = joinPath(stateDir, "trigger-inbox");
  const double at = now();
  for (const std::string& f : sm.files->list(dir)) {
    const std::string p = joinPath(dir, f);
    std::string raw;
    bool whole = false;
    if (sm.files->read(p, raw)) {
      raw = js::trim(raw);
      json name; bool value = true; std::string by = "session"; bool ok = true;
      if (!raw.empty() && raw[0] == '{') {
        const json j = json::parse(raw, nullptr, false);
        if (j.is_discarded()) ok = false;
        else { name = js::get(j, "name"); if (j.is_object() && j.contains("value")) value = js::truthy(j["value"]); if (js::truthy(js::get(j, "by"))) by = js::toString(js::get(j, "by")); }
      } else name = raw;
      whole = ok && !raw.empty();
      if (ok && js::truthy(name) && !cleanTriggerName(js::toString(name)).empty()) { try { triggerSet(js::toString(name), value, by); } catch (...) { /* malformed drop */ } }
    }
    if (!whole) { const FileStat st = sm.files->stat(p); if (st.exists && at - st.mtimeMs < TRIGGER_PARTIAL_MS) continue; }
    sm.files->remove(p);
  }
}

// ---------------------------------------------------------------- the periodic machinery (main.js whenReady)
void D::initMore() {
  loadTriggers();
  sm.files->makeDirs(joinPath(stateDir, "trigger-inbox"));
  HeldDeps hd;
  hd.now = [this] { return now(); };
  hd.minutesOfDay = [this](double at) {
    const double local = at + sm.clock->localOffsetMs(at);
    const double dayMs = std::fmod(std::fmod(local, 86400000.0) + 86400000.0, 86400000.0);
    return (int)(dayMs / 60000.0);
  };
  hd.uuid = [this] { return sm.random->uuid(); };
  const std::string heldFile = joinPath(stateDir, "held-prompts.json");
  hd.load = [this, heldFile](std::string& out) { return sm.files->read(heldFile, out); };
  hd.save = [this, heldFile](const std::string& text) { sm.files->write(heldFile, text); };
  hd.tile = [this](const std::string& id) {
    HeldTile h; Tile* t = tileById(id);
    if (!t) return h;
    h.exists = true; h.kind = t->s.kind; h.sessionId = optJ(t->s.sessionId); h.exited = t->s.exited; h.hasPty = !!t->pty;
    h.status = t->pty ? (t->s.asleep ? "asleep" : (t->s.lastStatus && !t->s.lastStatus->empty() ? *t->s.lastStatus : "starting")) : "off";
    // a Gemini tile: its own turn and its own prompt (agy.hpp turnOf / promptVisible)
    if (t->s.kind == "agy") { h.status = agyTurn(*t, true); if (h.status == "idle" && agyStarting(*t)) h.status = "starting"; h.promptSeen = agy::promptVisible(t->replay.all()) ? 1 : 0; h.compactedAt = t->agyHasView ? t->agyView.compactedAt : 0; }
    // a Codex tile: its turn is its session file's (codex.hpp turnOf); its own setup screen counts as still starting,
    // and its prompt is taken as up whenever it is idle (what its composer draws is not read)
    // (both read their files NOW, in place: whether a prompt may go in is never decided on a look beside the main thread)
    else if (t->s.kind == "codex") { codexReadNow(*t); const std::string turn = codexTurn(*t); h.status = turn == "setup" ? std::string("starting") : turn; h.promptSeen = turn == "idle" ? 1 : 0; h.compactedAt = t->codexHasView ? t->codexView.compactedAt : 0; h.turnAt = t->codexHasView ? t->codexView.turnAt : 0;
      h.composerEmpty = t->composer.empty();   // (an answer to its question: deck_keys.cpp) - the question open: its file's, else (not read yet since a restart) the one saved with the tile
      h.askedAt = t->codexHasView ? (t->codexView.asked ? t->codexView.askedAt : 0) : t->codexAskAt; }
    // a Grok tile: its turn is its session's files' (grok.hpp turnOf), its first-run screens count as still starting; no
    // turn-over or after-compaction way in while it works (held.hpp: a Grok tile is typed into only at its idle prompt)
    else if (t->s.kind == "grok") { grokReadNow(*t); const std::string turn = grokTurn(*t); h.status = turn == "setup" ? std::string("starting") : turn; h.promptSeen = turn == "idle" ? 1 : 0; h.turnAt = t->grokHasView ? t->grokView.turnAt : 0; }
    // a session Claude Code calls busy only because a background agent of it runs: when its own turn ended (main.js held deps)
    // (not while the tail's first read is still on the worker: it knows nothing of the file's history yet)
    // ...and when its last compaction was done (held.cpp afterCompact)
    else if (t->tail && !tailUnread(*t)) { const std::optional<double> over = t->tail->facts().turnOverAt; h.turnOverAt = over ? *over : 0; const std::optional<double> comp = t->tail->facts().compactedAt; h.compactedAt = comp ? *comp : 0; }
    h.lastInputAt = t->s.lastInputAt; h.lastKeyAt = t->s.lastKeyAt;
    return h;
  };
  hd.recentOutput = [this](const std::string& id) { Tile* t = tileById(id); return t ? t->replay.all() : std::string(); };
  hd.write = [this](const std::string& id, const std::string& data) { Tile* t = tileById(id); if (t && t->pty) { t->pty->write(data); codexNoteEnter(*t, data); if (data.find('\r') != std::string::npos) t->typedText = false; } };
  // a prompt's text, the way the tile's kind takes it (a Grok tile on Windows: one line, no escape; grok.hpp typed)
  hd.paste = [this](const std::string& id, const std::string& text) { Tile* t = tileById(id); if (t && t->pty) { t->pty->write(pasteFor(*t, text)); grokNoteTyped(*t, text); } };
  hd.noteInput = [this](const std::string& id) { if (Tile* t = tileById(id)) { t->s.hadInput = true; t->s.lastInputFrom = "deck"; t->s.lastInputAt = now(); } };
  hd.triggerRisenAt = [this](const std::string& name) { return triggerRisenAt(name); };
  // Prepare for compaction on a Codex tile: what its answer to the checkpoint prompt says (codex.hpp checkpointOf)
  hd.checkpoint = [this](const std::string& id, double askedAt) {
    HeldCheckpoint c; Tile* t = tileById(id);
    if (!t || (t->s.kind != "codex" && t->s.kind != "grok")) return c;
    if (t->s.kind == "grok") grokReadNow(*t);                // (a Grok tile's answer is the one in its files now)
    else codexReadNow(*t);                                   // (a Codex tile's too)
    const codex::Checkpoint is = t->s.kind == "grok" ? grok::checkpointOf(t->grokHasView ? &t->grokView : nullptr, askedAt, c.why) : codex::checkpointOf(t->codexHasView ? &t->codexView : nullptr, askedAt, c.why);
    c.state = is == codex::Checkpoint::Ready ? HeldCheckpoint::Ready : is == codex::Checkpoint::NotReady ? HeldCheckpoint::NotReady : HeldCheckpoint::Waiting;
    return c;
  };
  hd.said = [this](const std::string& id, const std::string& line) { logEvent("prompts", id8(id) + ": " + line); };
  hd.took = [this](const std::string& id, const std::string& text, double since) {
    Tile* t = tileById(id);
    if (!t || t->s.kind != "claude" || !t->tail || tailUnread(*t)) return false;
    if (text.rfind("/compact", 0) == 0) return t->tail->facts().compactedAt.value_or(0) >= since && since > 0;   // (a command leaves no prompt record: the compaction itself says it)
    return t->tail->tookPrompt(text, since);
  };
  hd.lost = [this](const std::string& id) { Tile* t = tileById(id); return t && agyLost(*t); };
  // a BUSY Codex tile, Codex's own queue switched on (row 3.9, release 41): Prepare for compaction's first prompt (its
  // checkpoint ask) and End session's go through `codex queue` at once; a prompt of the person's own waits as ever
  hd.queue = [this](const std::string& id, const json& item, std::function<void(bool, const std::string&)> done) {
    Tile* t = tileById(id);
    if (!t || t->s.kind != "codex") return false;
    const std::string text = js::str(js::get(item, "text"));
    const bool prep = js::get(item, "checkpoint") == "ask", end = !text.empty() && text == promptText("codex.end");
    if (!prep && !end) return false;
    return codexQueue(*t, text, prep ? std::string("Prepare for compaction") : std::string("End session"), std::move(done));
  };
  hd.onChange = [this] { launchHeldLook(); pushMeta(); };   // (a send page's row follows its held text: deck_launch.cpp)
  hd.later = [this](double ms, std::function<void()> fn) { setTimer(ms, std::move(fn)); };
  held.reset(new HeldPrompts(std::move(hd)));

  if (sm.http && sm.credentials && opt.usagePolling) {
    usage.reset(new UsagePoller(*sm.clock, *sm.files, sm.http, sm.credentials, joinPath(stateDir, "usage-cache.json")));
    auto poll = [this] { if (usageLive()) usage->pollAll(accountsFor("usage"), false, [this] { usageNote(); pushMeta(); }); };   // (not an account whose usage a rule hides)
    setTimer(0, poll);
    setTimer(USAGE_TICK_MS, poll, USAGE_TICK_MS);
  }
  if (sm.lifecycle) bootPrint = sm.lifecycle->fingerprint();
  setTimer(0, [this] { drainTriggerInbox(); });                 // anything dropped while the deck was down
  setTimer(TRIGGER_INBOX_MS, [this] { triggerInboxTick(); }, TRIGGER_INBOX_MS);
  setTimer(HELD_TICK_MS, [this] { held->tick(); }, HELD_TICK_MS);
  setTimer(HIBERNATE_TICK_MS, [this] { hibernateTick(); }, HIBERNATE_TICK_MS);
  setTimer(QUIET_TICK_MS, [this] { blockersFileTick(); quietTick(); }, QUIET_TICK_MS);
  setTimer(PAUSE_TICK_MS, [this] { pauseTick(); }, PAUSE_TICK_MS);
  setTimer(AUDITOR_TICK_MS, [this] { auditorTick(); }, AUDITOR_TICK_MS);
  setTimer(SHELL_HOST_TICK_MS, [this] { scanShellHosted(); }, SHELL_HOST_TICK_MS);
  setTimer(UPDATE_CHECK_MS, [this] { checkUpdate(); }, UPDATE_CHECK_MS);
}

// ---------------------------------------------------------------- hibernation (main.js hibernateView / hibernateTick / memoryGuard)
D::HView D::hibernateView(Tile& t, double at) {
  HView v;
  v.id = t.s.id; v.kind = t.s.kind; v.hasSession = t.s.sessionId && !t.s.sessionId->empty();
  v.status = t.s.asleep ? "asleep" : t.s.waking ? "starting" : (t.pty ? (t.s.kind == "shell" || t.s.kind == "program" || agentKind(t.s.kind) ? "shell" : (t.s.lastStatus && !t.s.lastStatus->empty() ? *t.s.lastStatus : "starting")) : "off");
  v.running = !!t.pty; v.resumable = isResumable(t, at); v.asleep = t.s.asleep; v.pinned = t.s.pinned;
  v.shownBy = shownBy(t);
  v.held = held ? (int)held->countFor(t.s.id) : 0;
  // (its transcript still being read for the first time: what runs in it is not known yet, so it counts as some)
  v.background = (t.pty && t.s.kind == "claude" && t.tail) ? (tailUnread(t) ? 1 : (int)t.tail->background(t.s.startedAt, at).size()) : 0;
  v.lastActivityAt = std::max(std::max(t.s.startedAt, t.s.lastStoppedAt), std::max(t.s.lastInputAt, t.s.busySince));
  if (agentKind(t.s.kind)) agentSleepView(t, at, v);       // a Gemini, Codex or Grok tile: its own facts (release 41)
  v.moving = beingMoved(t);
  return v;
}
// lib/hibernate.js sleepBlocker: why this tile may not sleep, "" = it may (the reason strings are core/session/meta.cpp's,
// which a Claude tile's meta still says; a Gemini, Codex or Grok tile's meta says these: agentSleepBlocker). The same
// rules for the four kinds (row 3.7), and for those three one more: text typed into its prompt and not sent.
static std::string sleepWhy(const D::HView& t, double now, const session::HibernateConfig& cfg) {
  if (!cfg.enabled) return "hibernation is off";
  if ((t.kind != "claude" && !D::agentKind(t.kind)) || !t.hasSession) return "not a resumable session";
  if (!t.resumable) return "nothing to resume yet";
  if (t.asleep) return "already asleep";
  if (t.moving) return "being moved to another account";
  if (!t.running) return "not running";
  if (cfg.keepPinned && t.pinned) return "pinned";
  if (!t.shownBy.empty()) { std::string s; for (const std::string& x : t.shownBy) s += (s.empty() ? "" : ", ") + x; return "on screen (" + s + ")"; }
  if (t.held > 0) return "holding a prompt";
  if (t.status != "idle") return "status: " + t.status;
  if (t.background > 0) return "background work running (" + std::to_string(t.background) + ")";
  if (t.composer) return "text typed into its prompt and not sent";
  const double quiet = now - t.lastActivityAt;
  if (!(quiet >= cfg.idleMinutes * 60000.0)) return "active " + js::numberText(std::max(0.0, js::round(quiet / 1000))) + "s ago";
  return std::string();
}
static bool maySleep(const D::HView& t, double now, const session::HibernateConfig& cfg) { return sleepWhy(t, now, cfg).empty(); }

// ---- a Gemini, Codex or Grok tile (2026-12-17, release 41, row 3.7). Its session is resumed at its wake (agy
// --conversation, codex resume, grok --resume), so it may sleep only once that session is ON DISK: a Gemini conversation
// whose transcript the deck has read, a Codex session whose file it found, a Grok session whose folder it found. Never
// while busy, waiting for its person, in a setup screen, with a background job of its own still running, or with text
// typed into its prompt and not sent. Everything below is what the looks beside the main thread last brought: no file is
// read here (the restore guard's rule: a start whose files were not looked at yet is busy, never idle).
bool D::agentResumable(const Tile& t) const {
  if (t.accountGone) return false;
  if (t.s.kind == "agy") return !t.agyConversation.empty() && t.agyHasView;
  if (t.s.kind == "codex") return !t.codexSession.empty() && !t.codexFile.empty();
  if (t.s.kind == "grok") return !t.grokSession.empty() && !t.grokDir.empty();
  return false;
}
void D::agentSleepView(Tile& t, double at, HView& v) {
  v.hasSession = !pauseSidOf(t).empty();                 // its conversation / session id is known
  v.resumable = v.hasSession && agentResumable(t);
  v.composer = t.typedText;
  if (!t.pty || t.s.asleep || t.s.waking) return;        // (status: asleep, starting or off, as hibernateView said)
  double last = 0;
  if (t.s.kind == "agy") {
    const agy::Quiet q = agyQuiet(t, at);
    v.status = q.status; v.background = (int)q.tasks.size();
    if (const agy::Status* a = agyLive(t)) last = a->at;
    if (t.agyHasView) last = std::max(last, std::max(t.agyView.lastAt, std::max(t.agyView.textAt, t.agyView.promptAt)));
  } else if (t.s.kind == "codex") {
    const codex::View* cv = t.codexHasView ? &t.codexView : nullptr;
    v.status = codex::shownTurn(codexTurn(t), cv);       // (a question of its own still open = waiting)
    v.background = (int)codex::jobsOf(cv, t.s.startedAt).size();
    if (cv) last = std::max(cv->lastAt, std::max(cv->doneAt, cv->turnAt));
  } else if (t.s.kind == "grok") {
    const grok::View* gv = t.grokHasView ? &t.grokView : nullptr;
    v.status = grokTurn(t);
    v.background = (int)grok::jobsOf(gv, t.s.startedAt).size();
    if (gv) last = std::max(gv->lastAt, std::max(gv->doneAt, gv->turnAt));
  }
  v.lastActivityAt = std::max(v.lastActivityAt, last);
}
std::string D::agentSleepBlocker(Tile& t, double at) {
  return sleepWhy(hibernateView(t, at), at, session::hibernateConfig(js::get(settings, "hibernate")));
}
// a sleep the person asked for (the tile's sleep button): as on a Claude tile, whatever Settings say, whether it is on
// screen, pinned or was just used - but never a turn, a question, a setup screen, a job, unsent text or a session that
// could not be resumed (its wake would start a new one)
std::string D::agentSleepRefusal(Tile& t, double at) {
  HView v = hibernateView(t, at);
  v.shownBy.clear(); v.held = 0; v.pinned = false;
  session::HibernateConfig c; c.enabled = true; c.idleMinutes = 0; c.keepPinned = false;
  return sleepWhy(v, at, c);
}
void D::hibernateTick() {
  const double at = now();
  if (restoring(at)) return;
  std::vector<HView> views;
  for (auto& t : tiles) views.push_back(hibernateView(*t, at));
  // wakes go first: a tile that is wanted must never wait a tick behind a sleep decision
  for (const HView& v : views) {
    if (!v.asleep) continue;
    if (!pressureOn && !v.shownBy.empty()) wakeTile(v.id, "on screen");
    else if (v.held > 0) wakeTile(v.id, "a prompt is waiting for it");
  }
  const session::HibernateConfig cfg = session::hibernateConfig(js::get(settings, "hibernate"));
  if (cfg.enabled) {
    std::vector<const HView*> cand;
    for (const HView& v : views) if (maySleep(v, at, cfg)) cand.push_back(&v);
    std::stable_sort(cand.begin(), cand.end(), [](const HView* a, const HView* b) { return a->lastActivityAt < b->lastActivityAt; });
    for (size_t i = 0; i < cand.size() && (int)i < cfg.maxPerTick; i++) sleepTile(cand[i]->id, "idle", [](bool) {});
  }
  // the memory guard: at 90 % of the commit limit every session that MAY sleep sleeps now
  double used = 0, limit = 0;
  if (!sm.procs->commit(used, limit) || !(limit > 0)) return;
  const double pressure = used / limit;
  pressureOn = pressureOn ? !(pressure < 0.85) : pressure >= 0.9;
  if (!(pressure >= 0.9)) return;
  session::HibernateConfig c = cfg; c.enabled = true; c.idleMinutes = 0; c.keepPinned = false;
  std::vector<const HView*> picks;
  std::vector<HView> bare = views;
  for (HView& v : bare) v.shownBy.clear();
  // never a session touched in the last 5 minutes: its half-typed prompt would be lost (lib/hibernate.js PRESSURE_GRACE_MS)
  for (const HView& v : bare) if (maySleep(v, at, c) && at - v.lastActivityAt >= 5 * 60000.0) picks.push_back(&v);
  if (picks.empty()) return;
  std::stable_sort(picks.begin(), picks.end(), [](const HView* a, const HView* b) { return a->lastActivityAt < b->lastActivityAt; });
  for (const HView* p : picks) sleepTile(p->id, "memory", [](bool) {});
  if (at - pressureNotifiedAt > 5 * 60000.0 && sm.notifier) {
    pressureNotifiedAt = at;
    const int pct = (int)js::round(pressure * 100);
    auto gb = [](double x) { char b[32]; std::snprintf(b, sizeof b, "%.1f", x / 1073741824.0); return std::string(b); };
    Toast toast; toast.kind = "memory"; toast.title = std::string(edition::kProductName) + ": memory is nearly full";
    toast.body = "Committed memory is at " + std::to_string(pct) + "% (" + gb(used) + " of " + gb(limit) + " GB). Put " + std::to_string(picks.size()) + " idle session" + (picks.size() == 1 ? "" : "s")
      + " to sleep; they resume when you open them. Close something big (Chrome?) if it keeps happening.";
    sm.notifier->toast(toast);
  }
}

// ---------------------------------------------------------------- restart when quiet (main.js quietState / quietTick / restartDeck / checkUpdate)
std::vector<session::QuietView> D::quietViews(double at) {
  std::vector<session::QuietView> out;
  for (auto& t : tiles) {
    t->s.running = !!t->pty;
    session::QuietView v = session::quietView(t->s, t->meta, t->tail.get(), at);
    // a Gemini tile counts like a Claude session (2026-12-08: a restart cut one mid-turn): its turn in flight, its
    // permission question, its start, and each background task it started that is still open (agyQuiet)
    if (t->s.kind == "agy" && t->pty) {
      const agy::Quiet q = agyQuiet(*t, at);
      v.status = q.status;
      if (!(t->s.agyLast && (*t->s.agyLast == "busy" || *t->s.agyLast == "waiting"))) v.busySince = 0;   // a turn read off its transcript or screen: no start time
      v.waitingFor = json();
      for (const std::string& name : q.tasks) { session::BackgroundWork b; b.id = name; b.kind = "task"; b.label = name; v.background.push_back(b); }
    }
    // a Codex tile counts too: a turn in flight, a question inside it, its start (its setup screen with it)
    if (t->s.kind == "codex" && t->pty) {
      const std::string turn = codexTurn(*t);
      v.status = turn == "setup" ? std::string("starting") : turn;
      if (!(t->s.agyLast && (*t->s.agyLast == "busy" || *t->s.agyLast == "waiting"))) v.busySince = 0;
      v.waitingFor = t->codexApproval ? json("a yes or no to a command") : json();
      // ...and each command of its that still runs after the turn (a question it asked is no reason: it is asked again, or kept)
      for (const std::string& name : codex::jobsOf(t->codexHasView ? &t->codexView : nullptr, t->s.startedAt)) { session::BackgroundWork b; b.id = name; b.kind = "task"; b.label = name; v.background.push_back(b); }
    }
    // ...and a Grok tile: its turn, what it waits for, its first-run screens, the background tasks it left running
    if (t->s.kind == "grok" && t->pty) {
      const std::string turn = grokTurn(*t);
      const grok::View* gv = t->grokHasView ? &t->grokView : nullptr;
      v.status = turn == "setup" ? std::string("starting") : turn;
      if (!(t->s.agyLast && (*t->s.agyLast == "busy" || *t->s.agyLast == "waiting"))) v.busySince = 0;
      const std::string why = grok::limitVisible(t->grokRecent) ? "limit" : grok::waitingFor(gv);
      v.waitingFor = turn != "waiting" ? json() : why == "question" ? json("its question") : why == "plan" ? json("its plan review") : why == "limit" ? json("its usage limit") : json("a yes or no");
      for (const std::string& name : grok::jobsOf(gv, t->s.startedAt)) { session::BackgroundWork b; b.id = name; b.kind = "task"; b.label = name; v.background.push_back(b); }
    }
    out.push_back(v);
  }
  return out;
}
json D::restartView(double at) {
  const std::vector<session::QuietView> views = quietViews(at);
  json v = quiet.view(session::restartBlockers(views, at), at);
  v["shells"] = session::shellsLost(views);
  // offered until it is dismissed ("Later") or taken — a later change to the files offers again
  v["update"] = hasUpdate && updateSig != dismissedUpdate ? json{ { "files", updateFiles }, { "since", numJ(updateSince) } } : json();
  return v;
}
bool D::setQuiet(bool on, const std::string& why) {
  if (on) quiet.arm(why, now()); else quiet.cancel();
  pushMeta();
  return quiet.armed;
}
// What a restart would cut, for a session OUTSIDE the deck (2026-12-08: at the release 27 restart the box's
// deck-restart could not know a Gemini tile was mid-turn; ask r28 Q2 "Its own file, restart-blockers.json").
// <state folder>/restart-blockers.json:
//   { v: 1, at: <ISO time written>, everySeconds: 30, pid, armed,
//     blockers: [{ id, title, reason }]      the restart strip's own rows ("mid-turn (3m)", "background task: 47", ...)
//     paused:   [{ id, title, state: "pausing" | "paused", untilRestart }]
//     shells:   <terminal tiles a restart brings back empty> }
// Written when the rows change (a reason's counting numbers aside) and at least every 30 s, so a reader tells "nothing
// in the way" from "the deck is not answering" by the time; beside the main thread where the shell has a worker. A
// normal quit removes it: no file = no deck running (or a deck of an earlier build).
void D::blockersFileTick() {
  if (restarting || down || blockersOut) return;
  const double at = now();
  if (restoring(at)) return;
  const std::vector<session::QuietView> views = quietViews(at);
  const json rows = session::restartBlockers(views, at);
  json paused = json::array();
  for (auto& t : tiles) {
    const json p = pauses.view(t->s.id);
    if (!p.is_object() || !(p["state"] == "pausing" || p["state"] == "paused")) continue;
    paused.push_back({ { "id", t->s.id }, { "title", js::truthy(js::get(t->meta, "title")) ? js::get(t->meta, "title") : json("untitled session") }, { "state", p["state"] }, { "untilRestart", p["untilRestart"] } });
  }
  // the key: the rows without their counting numbers ("mid-turn (3m)", "typed 12s ago" change every tick)
  std::string key = paused.dump() + "|" + std::to_string(session::shellsLost(views)) + (quiet.armed ? "|armed" : "|");
  for (const json& r : rows) { key += "|" + js::str(r["id"]) + ":"; for (char c : js::str(r["reason"])) if (!(c >= '0' && c <= '9')) key += c; }
  if (key == blockersKey && at - blockersAt < 30000) return;
  blockersKey = key; blockersAt = at;
  const json out = { { "v", 1 }, { "at", isoTime(at) }, { "everySeconds", 30 }, { "pid", sm.env->pid() }, { "armed", quiet.armed },
    { "blockers", rows }, { "paused", paused }, { "shells", session::shellsLost(views) } };
  Files* files = sm.files; const std::string file = joinPath(stateDir, "restart-blockers.json"), text = out.dump(1);
  const auto write = [files, file, text] { files->writeAtomic(file, text); };
  blockersOut = lookBeside(write, [this](bool) { blockersOut = false; });
  if (!blockersOut) write();
}
void D::quietTick() {
  if (!quiet.armed || restarting) return;
  const double at = now();
  if (restoring(at)) return;                   // the restore is still spawning: never restart into it
  if (quiet.step(!session::restartBlockers(quietViews(at), at).empty(), at) != "go") return;
  // one fresh look before acting: re-read every live status and transcript, then decide again
  pushMeta();
  const double again = now();
  if (!session::restartBlockers(quietViews(again), again).empty()) { quiet.step(true, again); return; }
  const std::string why = quiet.why == "update" ? "quiet, for the update" : "quiet";
  if (!restartDeck(why)) quiet.cancel();       // a shell that cannot relaunch: stop asking every two seconds
}
bool D::restartDeck(const std::string& why) {
  if (restarting) return false;
  if (!sm.lifecycle) return false;
  restarting = true;
  quiet.cancel();
  saveState({ { "windows", windowsState() } });
  if (!sm.lifecycle->restart(why)) { restarting = false; return false; }
  armExitWatchdog();                           // main.js restartDeck: exitWatchdog() before app.quit()
  return true;
}
void D::checkUpdate() {
  if (!sm.lifecycle || !bootPrint.is_object()) return;
  const json cur = sm.lifecycle->fingerprint();
  if (!cur.is_object()) return;
  std::set<std::string> names;
  for (auto it = bootPrint.begin(); it != bootPrint.end(); ++it) names.insert(it.key());
  for (auto it = cur.begin(); it != cur.end(); ++it) names.insert(it.key());
  json changed = json::array(); std::string sig;
  for (const std::string& f : names) {
    if (js::get(bootPrint, f.c_str()) == js::get(cur, f.c_str())) continue;
    changed.push_back(f);
    if (!sig.empty()) sig += "|";
    sig += f + ":" + js::toString(js::get(cur, f.c_str()));
  }
  const std::string before = hasUpdate ? updateSig : std::string();
  if (!changed.empty()) { if (!(hasUpdate && updateSig == sig)) updateSince = now(); hasUpdate = true; updateFiles = changed; updateSig = sig; }
  else { hasUpdate = false; updateSig.clear(); }
  if ((hasUpdate ? updateSig : std::string()) != before) pushMeta();
}
void D::dismissUpdate() { if (hasUpdate) dismissedUpdate = updateSig; pushMeta(); }

// ---------------------------------------------------------------- sessions elsewhere / past (main.js externalSessions / pastSessions)
// the last `"<key>":"<json string>"` after `prefix` in text; null when none. A value that is not a JSON string
// literal makes the whole lookup null, as the JS's JSON.parse throws out of quickTitle.
static bool stringAfter(const std::string& text, const std::string& prefix, bool last, json& out, bool& bad) {
  size_t at = last ? text.rfind(prefix) : text.find(prefix);
  // the regex needs the closing quote too: walk back / on until a match that closes
  while (at != std::string::npos) {
    size_t j = at + prefix.size(); bool closed = false;
    while (j < text.size()) { if (text[j] == '\\') { if (j + 1 >= text.size() || text[j + 1] == '\n') break; j += 2; continue; } if (text[j] == '"') { closed = true; break; } j++; }
    if (closed) {
      const json v = json::parse("\"" + text.substr(at + prefix.size(), j - at - prefix.size()) + "\"", nullptr, false);
      if (v.is_discarded()) { bad = true; return false; }
      out = v; return true;
    }
    if (last) { if (at == 0) break; at = text.rfind(prefix, at - 1); } else at = text.find(prefix, at + 1);
  }
  return false;
}
static json quickTitle(Files& files, const std::string& file) {
  const FileStat st = files.stat(file);
  if (!st.exists || st.isDir) return json();
  const uint64_t tailLen = std::min<uint64_t>(st.size, 262144);
  std::string tail, head;
  if (!files.readFrom(file, st.size - tailLen, tail, nullptr)) return json();
  if (tail.size() > tailLen) tail.resize((size_t)tailLen);
  for (int pass = 0; pass < 2; pass++) {
    if (pass == 1) { if (!files.readRange(file, 0, std::min<uint64_t>(st.size, 262144), head)) return json(); }
    const std::string& text = pass == 0 ? tail : head;
    json v; bool bad = false;
    if (stringAfter(text, "\"type\":\"custom-title\",\"customTitle\":\"", true, v, bad)) return v;
    if (bad) return json();
    if (stringAfter(text, "\"type\":\"ai-title\",\"aiTitle\":\"", true, v, bad)) return v;
    if (bad) return json();
  }
  return json();
}
// ---------------------------------------------------------------- a branch Claude Code named by itself keeps the tile's name
// (main.js keepBranchTitle / titleOfSession.) 2026-12-07: after an account move a tile "appears to lose it's
// original name and receive the resume prompt as a name". Claude Code's account-switch dialog (new that week) carries
// the session on as a BRANCH: a new session id, which the tile follows (followTiles), named "<the first prompt it
// finds> (Branch)" by a custom-title record; the parent's own title was an ai-title and is not carried over. So:
// while the tile's transcript is such a branch (TranscriptTail::namedAsBranch), the tile shows the name it had when it
// followed there (followTiles keeps it), or, with none (a tile renamed before this was built; a restart in between),
// the parent session's title, looked up once in whichever account holds that transcript. A /rename inside the branch
// ends it (the custom-title no longer ends " (Branch)"); the tile's own name (userTitle) is above all of this.
std::string D::titleOfSession(const std::string& sessionId, int depth) const {
  for (const Account& a : accounts) {
    const std::string f = findTranscript(a.dir, sessionId);
    if (f.empty()) continue;
    const json v = quickTitle(*sm.files, f);
    if (!v.is_string() || v.get<std::string>().empty()) continue;
    const std::string title = v.get<std::string>();
    static const std::string end = " (Branch)";
    if (depth < 4 && title.size() > end.size() && title.compare(title.size() - end.size(), end.size(), end) == 0) {
      // the parent is such a branch itself (a session moved twice): its own parent's name
      std::string head; json from; bool bad = false;
      const size_t at = sm.files->readRange(f, 0, 65536, head) ? head.find("\"forkedFrom\":{") : std::string::npos;
      const size_t close = at == std::string::npos ? at : head.find('}', at);
      if (close != std::string::npos && stringAfter(head.substr(at, close - at + 1), "\"sessionId\":\"", false, from, bad) && from.is_string() && from.get<std::string>() != sessionId) {
        const std::string up = titleOfSession(from.get<std::string>(), depth + 1);
        if (!up.empty()) return up;
      }
    }
    return title;
  }
  return std::string();
}
bool D::keepBranchTitle(Tile& t) {
  session::TranscriptTail& tail = *t.tail;
  if (!tail.namedAsBranch() || !t.s.sessionId) return false;
  bool learned = false;
  if (t.titleKept.empty() || t.titleKeptFor != *t.s.sessionId) {
    const std::string& from = *tail.forkedFrom;
    if (t.branchLooked == *t.s.sessionId) return false;      // looked: the parent has no name, so the branch's own stays
    t.branchLooked = *t.s.sessionId;
    const std::string found = titleOfSession(from, 0);
    if (found.empty()) return false;
    t.titleKept = found; t.titleKeptFor = *t.s.sessionId; learned = true;
    logEvent("follow", "tile " + id8(t.s.id) + ": session " + *t.s.sessionId + " is a branch of " + from + " that Claude Code named by itself: the tile keeps the name \"" + found + "\"");
  }
  tail.setBranchBase(t.titleKept);
  return learned;
}

// ---------------------------------------------------------------- a /rename after the tile was named: the last name wins
// 2026-12-30: "When I type /rename in a session, its deck tile should take the new name too ... also when the
// tile was named by hand or by a start page: the last name I gave wins." A tile's own name (userTitle) is above the
// session's, so a /rename typed later never showed. The deck cannot ask Claude Code when a name was typed; it knows
// the session's name (the newest custom-title record of its transcript) and remembers what that was when the tile
// got its own name (nameOver). A custom-title that differs from it was written later: the tile takes it. Never: a
// branch's name that Claude Code made up (namedAsBranch), a session with no custom-title, an auditor or its child
// (the deck names those, and types the names to the sessions). Only a transcript read to its end counts.
void D::nameGiven(Tile& t) {
  t.nameOverKnown = false; t.nameOver.clear();
  if (!t.s.userTitle || t.s.userTitle->empty() || t.s.kind != "claude") return;
  if (!t.tail || t.tailBusy || t.tailOffset == 0) return;   // not read yet: the first read says what it is
  t.nameOverKnown = true; t.nameOver = t.tail->customTitle ? *t.tail->customTitle : std::string();
}
bool D::renameWins(Tile& t) {
  if (!t.s.userTitle || t.s.userTitle->empty()) {            // no name of its own: the session's shows as it is
    if (!t.nameOverKnown) return false;
    t.nameOverKnown = false; t.nameOver.clear(); return true;
  }
  if (!t.tail || t.tailBusy || t.tailOffset == 0) return false;
  const std::string own = t.tail->customTitle ? *t.tail->customTitle : std::string();
  if (!t.nameOverKnown) { t.nameOverKnown = true; t.nameOver = own; return true; }
  if (own == t.nameOver) return false;
  t.nameOver = own;
  const std::string name = js::trim(own);
  if (name.empty() || t.tail->namedAsBranch() || auditors.isAuditor(t.s.id) || auditors.child(t.s.id) || name == *t.s.userTitle) return true;
  logEvent("title", "tile " + id8(t.s.id) + ": /rename in its session: \"" + *t.s.userTitle + "\" -> \"" + name + "\" (the last name given wins)");
  t.s.userTitle = name;
  return true;
}

static json quickCwd(Files& files, const std::string& file) {
  std::string head;
  if (!files.readRange(file, 0, 8192, head)) return json();
  json v; bool bad = false;
  return stringAfter(head, "\"cwd\":\"", false, v, bad) ? v : json();
}

// THE FILE SIDE of the two listings, on whatever thread runs it: the shell's Worker when there is one. Every past
// session's file is stat'ed and the newest 80 are opened three times each; the window asks for both lists by itself
// (a badge's count: every 10 s and every 60 s), and on a busy disk that held the main thread for up to 84 s (the stall
// logger on the office deck, 2026-12-07 15:43). These touch Files and ProcessList::alive only, and what they are handed.
static std::vector<json> externalRows(Files& files, ProcessList& procs, const std::vector<Account>& accounts, const std::set<std::string>& hosted) {
  std::vector<json> out;
  for (const Account& a : accounts) {
    const std::string dir = joinPath(a.dir, "sessions");
    for (const std::string& n : files.list(dir)) {
      if (n.size() < 5 || n.compare(n.size() - 5, 5, ".json") != 0) continue;
      std::string text;
      if (!files.read(joinPath(dir, n), text)) continue;
      const json j = json::parse(text, nullptr, false);
      if (!js::truthy(j) || !js::truthy(js::get(j, "sessionId")) || !js::truthy(js::get(j, "pid"))) continue;
      const std::string sid = js::toString(js::get(j, "sessionId"));
      if (hosted.count(sid)) continue;
      if (!js::get(j, "pid").is_number() || !procs.alive(js::get(j, "pid").get<double>())) continue;
      if (js::truthy(js::get(j, "kind")) && js::get(j, "kind") != "interactive") continue;
      const std::string f = findTranscriptIn(files, a.dir, sid);
      const json& su = js::get(j, "statusUpdatedAt"); const json& up = js::get(j, "updatedAt");
      out.push_back({ { "sessionId", js::get(j, "sessionId") }, { "account", a.id }, { "label", a.label }, { "pid", js::get(j, "pid") },
        { "status", js::truthy(js::get(j, "status")) ? js::get(j, "status") : json("idle") }, { "statusUpdatedAt", js::truthy(su) ? su : (js::truthy(up) ? up : json(0)) },
        { "cwd", js::truthy(js::get(j, "cwd")) ? js::get(j, "cwd") : json() }, { "name", js::truthy(js::get(j, "name")) ? js::get(j, "name") : json() },
        { "title", f.empty() ? json() : quickTitle(files, f) } });
    }
  }
  return out;
}
std::set<std::string> D::hostedSessionIds() const {
  std::set<std::string> hosted;
  for (const auto& t : tiles) {
    if (t->s.sessionId && !t->s.sessionId->empty()) hosted.insert(*t->s.sessionId);
    if (!t->agyConversation.empty()) hosted.insert(t->agyConversation);
    if (!t->codexSession.empty()) hosted.insert(t->codexSession);
    if (!t->grokSession.empty()) hosted.insert(t->grokSession);
  }
  return hosted;
}
std::vector<agentlists::Source> D::agentSources(const char* feature) const {
  std::vector<agentlists::Source> out;
  const json rules = accountRules();
  if (agyOn()) for (const json& a : agy::accountsOf(js::get(js::get(settings, "agy"), "accounts"))) {
    const std::string id = js::str(js::get(a, "id"));
    if (accountrules::featureRule(rules, ruleAcct("gemini", id), feature) >= 0) continue;
    const agy::Dirs dirs = agy::accountDirs(a, *sm.env, home);
    std::string label = js::str(js::get(a, "label")); if (label.empty()) label = id;
    agentlists::Source s; s.kind = "agy"; s.account = id; s.label = label; s.dir = dirs.conversations; s.statusDir = dirs.status;
    out.push_back(s);
  }
  // Codex and Grok: one source per account (2026-12-17), each its own folder
  if (codexOn()) for (const json& a : agentAccounts("codex")) {
    const std::string id = js::str(a["id"]), own = js::str(a["home"]);
    if (accountrules::featureRule(rules, ruleAcct("codex", id), feature) >= 0) continue;
    agentlists::Source s; s.kind = "codex"; s.account = id; s.label = js::str(a["label"]);
    s.dir = codexSessionsFor(own); s.index = codexIndexFor(own);
    out.push_back(s);
  }
  if (grokOn()) for (const json& a : agentAccounts("grok")) {
    const std::string id = js::str(a["id"]), gh = grokHomeFor(js::str(a["home"]));
    if (accountrules::featureRule(rules, ruleAcct("grok", id), feature) >= 0) continue;
    agentlists::Source s; s.kind = "grok"; s.account = id; s.label = js::str(a["label"]);
    s.dir = joinPath(gh, "sessions"); s.index = joinPath(gh, "active_sessions.json");   // (its live sessions, with their pid)
    out.push_back(s);
  }
  return out;
}
void D::takeAgentSession(const json& row, SpawnSpec& sp) const {
  const json& sid = js::get(row, "sessionId");
  if (!sid.is_string() || sid.get<std::string>().empty()) return;
  const std::string id = sid.get<std::string>();
  for (const auto& t : tiles) if (lowerAscii(sp.kind == "agy" ? t->agyConversation : sp.kind == "grok" ? t->grokSession : t->codexSession) == lowerAscii(id)) throw std::runtime_error("already open here");
  // a Codex or Grok row names the account it is kept under (2026-12-17)
  if ((sp.kind == "codex" || sp.kind == "grok") && !sp.agentAccount && js::get(row, "account").is_string()) sp.agentAccount = js::get(row, "account").get<std::string>();
  if (sp.kind == "grok") {
    if (!grok::isSessionId(id)) throw std::runtime_error("not a Grok session's id: " + id);
    sp.grokSession = lowerAscii(id);
  } else if (sp.kind == "agy") {
    if (!agy::isConversationId(id)) throw std::runtime_error("not a Gemini conversation's id: " + id);
    sp.conversationId = id;
    if (!sp.agyAccount && js::get(row, "account").is_string()) sp.agyAccount = js::get(row, "account").get<std::string>();   // the account it is kept under
  } else {
    if (!codex::isSessionId(id)) throw std::runtime_error("not a Codex session's id: " + id);
    sp.codexSession = id;
  }
  // a folder that is gone would stop it from starting: the provider's own folder then, the session is the same
  if (sp.cwd && !sm.files->isDir(*sp.cwd)) sp.cwd.reset();
}
json D::externalSessions() {
  std::vector<json> rows = externalRows(*sm.files, *sm.procs, accountsFor("elsewhere"), hostedSessionIds());
  for (json& r : agentlists::elsewhere(*sm.files, *sm.procs, agentSources("elsewhere"), ownPidsNow(), hostedSessionIds(), now())) rows.push_back(std::move(r));
  return externalFinish(std::move(rows));
}   // (not an account a rule hides them for)
json D::externalFinish(std::vector<json> out) {
  // Cloud sessions of every account that no tile holds (lib/cloud.js lists them once a minute). Opening one here
  // touches nothing: it keeps running in the cloud, and the tile is its page.
  if (cloud && cloudLive()) {   // (the public build: only with its opt-in on; off, nothing was fetched to list)
    std::set<std::string> hostedCloud;
    for (const auto& t : tiles) if (t->s.cloudId && !t->s.cloudId->empty()) hostedCloud.insert(cloudKey(*t->s.cloudId));
    const json rows = cloud->elsewhere(hostedCloud);
    if (rows.is_array()) for (const json& v : rows) {
      const Account* a = accountById(accounts, js::str(js::get(v, "account"))); if (!a) continue;
      out.push_back({ { "cloud", true }, { "cloudId", js::get(v, "id") }, { "account", a->id }, { "label", a->label }, { "pid", "cloud" }, { "status", js::get(v, "status") },
        { "statusUpdatedAt", js::truthy(js::get(v, "lastAt")) ? js::get(v, "lastAt") : json(0) }, { "cwd", nullptr }, { "name", "cloud session" }, { "title", js::get(v, "title") } });
    }
  }
  std::stable_sort(out.begin(), out.end(), [](const json& x, const json& y) { return js::toNumber(js::get(y, "statusUpdatedAt")) < js::toNumber(js::get(x, "statusUpdatedAt")); });
  return out;
}
static json pastRows(Files& files, ProcessList& procs, const std::vector<Account>& accounts, const std::set<std::string>& hosted, size_t limit) {
  const session::LiveMap live = readLiveOf(files, procs, accounts);
  struct Row { json o; std::string file; double mtime; };
  std::vector<Row> out;
  for (const Account& a : accounts) {
    const std::string projects = joinPath(a.dir, "projects");
    for (const std::string& slug : files.list(projects)) {
      const std::string d = joinPath(projects, slug);
      for (const std::string& f : files.list(d)) {
        if (f.size() < 6 || f.compare(f.size() - 6, 6, ".jsonl") != 0) continue;
        const std::string sid = f.substr(0, f.size() - 6);
        if (hosted.count(sid)) continue;
        const session::LiveRecord* l = live.get(sid);
        if (l && l->alive) continue;
        const FileStat st = files.stat(joinPath(d, f));
        if (!st.exists || st.isDir) continue;
        if (st.size < 2000) continue;                       // never got a real message
        out.push_back({ { { "sessionId", sid }, { "account", a.id }, { "label", a.label }, { "mtime", st.mtimeMs }, { "size", st.size } }, joinPath(d, f), st.mtimeMs });
      }
    }
  }
  std::stable_sort(out.begin(), out.end(), [](const Row& x, const Row& y) { return y.mtime < x.mtime; });
  json top = json::array();
  for (size_t i = 0; i < out.size() && i < limit; i++) {
    json o = out[i].o;
    o["title"] = quickTitle(files, out[i].file); o["cwd"] = quickCwd(files, out[i].file);
    top.push_back(o);
  }
  return top;
}
// the providers' rows among Claude's, newest first; `limit` is each one's own, so a busy Claude week hides no Gemini session
static json pastWith(json claude, std::vector<json> agents) {
  if (agents.empty()) return claude;
  for (json& r : agents) claude.push_back(std::move(r));
  std::stable_sort(claude.begin(), claude.end(), [](const json& x, const json& y) { return js::toNumber(js::get(y, "mtime")) < js::toNumber(js::get(x, "mtime")); });
  return claude;
}
json D::pastSessions(size_t limit) {
  return pastWith(pastRows(*sm.files, *sm.procs, accountsFor("past"), hostedSessionIds(), limit), agentlists::past(*sm.files, *sm.procs, agentSources("past"), ownPidsNow(), hostedSessionIds(), limit));
}

// The same two for a caller that can wait (every `call`): the file side on the shell's Worker, the answer through the
// pump. One of each is out at a time; a second asker while it is out gets the same answer (the list is seconds old at
// most, as it was when two windows asked one after the other). With no Worker: as before, at once.
void D::pastSessionsLater(std::function<void(const json&)> done) {
  if (!sm.worker) { done(pastSessions()); return; }
  pastListing.waiting.push_back(std::move(done));
  if (pastListing.out) return;
  pastListing.out = true;
  const std::shared_ptr<json> res = std::make_shared<json>(json::array());
  Files* files = sm.files; ProcessList* procs = sm.procs;
  const std::vector<Account> accts = accountsFor("past"); const std::set<std::string> hosted = hostedSessionIds();
  const std::shared_ptr<bool> alive = tailAlive;
  const std::vector<agentlists::Source> agents = agentSources("past"); const std::set<uint32_t> ours = ownPidsNow();
  sm.worker->run([res, files, procs, accts, hosted, agents, ours](const std::atomic<bool>& stop) {
      *res = pastRows(*files, *procs, accts, hosted, 80);
      if (!stop) *res = pastWith(std::move(*res), agentlists::past(*files, *procs, agents, ours, hosted, 80));
    },
    [this, alive, res] {
      if (!*alive || down) return;
      pastListing.out = false;
      std::vector<std::function<void(const json&)>> w; w.swap(pastListing.waiting);
      for (auto& f : w) f(*res);
    });
}
void D::externalSessionsLater(std::function<void(const json&)> done) {
  if (!sm.worker) { done(externalSessions()); return; }
  externalListing.waiting.push_back(std::move(done));
  if (externalListing.out) return;
  externalListing.out = true;
  const std::shared_ptr<std::vector<json>> rows = std::make_shared<std::vector<json>>();
  Files* files = sm.files; ProcessList* procs = sm.procs;
  const std::vector<Account> accts = accountsFor("elsewhere"); const std::set<std::string> hosted = hostedSessionIds();
  const std::shared_ptr<bool> alive = tailAlive;
  const std::vector<agentlists::Source> agents = agentSources("elsewhere"); const std::set<uint32_t> ours = ownPidsNow(); const double at = now();
  sm.worker->run([rows, files, procs, accts, hosted, agents, ours, at](const std::atomic<bool>& stop) {
      *rows = externalRows(*files, *procs, accts, hosted);
      if (!stop) for (json& r : agentlists::elsewhere(*files, *procs, agents, ours, hosted, at)) rows->push_back(std::move(r));
    },
    [this, alive, rows] {
      if (!*alive || down) return;
      externalListing.out = false;
      const json list = externalFinish(std::move(*rows));
      std::vector<std::function<void(const json&)>> w; w.swap(externalListing.waiting);
      for (auto& f : w) f(list);
    });
}

// A page of a session's transcript for the phone's text view. Before 2026-12-17 the whole file was read and every line
// parsed HERE, at each page asked for (a transcript can be hundreds of MB): 25 of the office deck's 86 stalls of 12-14 to
// 12-17. The job touches nothing of the deck's; an answer after shutdown is dropped (the caller is gone with the deck).
void D::transcriptLater(const std::string& configDir, const std::string& sessionId, const json& opts, std::function<void(const json&)> done, std::function<void(const std::string&)> fail) {
  struct Out { json page; std::string error; };
  const std::shared_ptr<Out> r = std::make_shared<Out>();
  Files* files = sm.files;
  const std::shared_ptr<bool> alive = tailAlive;
  const double asked = now();
  sm.worker->run([r, files, configDir, sessionId, opts](const std::atomic<bool>& stop) {
      if (stop) return;
      const std::string file = findTranscriptIn(*files, configDir, sessionId);
      std::string text;
      if (file.empty() || !files->read(file, text)) { r->error = "no transcript on disk for this session yet"; return; }
      if (stop) return;
      try { r->page = transcriptPage(text, opts); } catch (const std::exception& e) { r->error = e.what(); }
    },
    [this, alive, r, done, fail, asked] {
      if (!*alive || down) return;
      slowLookSaid("a transcript page for the phone's text view", asked);
      if (!r->error.empty()) fail(r->error); else done(r->page);
    });
}

// main.js adoptSession: a Claude session running elsewhere is ended there and resumed in a tile here.
void D::adoptSession(const json& s, std::function<void(const json&)> ok, std::function<void(const std::string&)> err) {
  if (js::truthy(js::get(s, "cloudId"))) { ok(openCloud(s)); return; }   // a cloud session from Elsewhere: nothing is killed or moved
  SpawnSpec sp;
  const std::string kind = js::str(js::get(s, "kind"));
  const bool agent = kind == "agy" || kind == "codex" || kind == "grok";   // Gemini's, Codex's or Grok's: the same, with its own way to resume
  if (agent) {
    if (kind == "agy" ? !agyOn() : kind == "grok" ? !grokOn() : !codexOn()) throw std::runtime_error(kind == "agy" ? "Gemini (agy) tiles are off here" : kind == "grok" ? "Grok tiles are off here" : "Codex tiles are off here");
    sp.kind = kind;
    if (js::truthy(js::get(s, "cwd"))) sp.cwd = js::toString(js::get(s, "cwd"));
    takeAgentSession(s, sp);
    if (!sp.conversationId && !sp.codexSession && !sp.grokSession) throw std::runtime_error("no session named");
    if (kind == "codex" && agentAccountFor("codex", sp.agentAccount ? *sp.agentAccount : std::string()).is_null()) throw std::runtime_error("the Codex account \"" + (sp.agentAccount ? *sp.agentAccount : std::string()) + "\" is not in Settings > Accounts");
    // a Grok session is never taken from where it runs when it could not start here (grok.hpp fence): said before anything ends
    if (kind == "grok") {
      std::string note; const bool isWin = sm.env->os() == "win32";
      const std::string where = sp.cwd && !grok::homeOrAbove(*sp.cwd, home, isWin) ? *sp.cwd : grok::startFolder(js::get(settings, "grok"), home, *sm.files, isWin, note);
      const json xa = agentAccountFor("grok", sp.agentAccount ? *sp.agentAccount : std::string());
      if (xa.is_null()) throw std::runtime_error("the Grok account \"" + (sp.agentAccount ? *sp.agentAccount : std::string()) + "\" is not in Settings > Accounts");
      const std::string why = grokFenceFor(js::str(xa["home"]), sm.env->resolvePath(where));   // (that account's own config.toml)
      if (!why.empty()) throw std::runtime_error(why);
    }
  } else {
    const std::string account = js::truthy(js::get(s, "account")) ? js::toString(js::get(s, "account")) : std::string("undefined");
    const Account* acct = accountById(accounts, account);
    if (!acct) throw std::runtime_error("unknown account: " + account);
    const std::string sessionId = js::truthy(js::get(s, "sessionId")) ? js::toString(js::get(s, "sessionId")) : std::string();
    for (const auto& t : tiles) if (t->s.sessionId && *t->s.sessionId == sessionId) throw std::runtime_error("already open here");
    sp.kind = "claude"; sp.account = acct->id; sp.sessionId = sessionId;
    if (js::truthy(js::get(s, "cwd"))) sp.cwd = js::toString(js::get(s, "cwd"));
  }
  // NOT in main.js: adopting ENDS the session's process where it runs. A deck that may not start Claude would
  // end it and then fail to bring it back, so it refuses before touching anything.
  if (!opt.allowClaude) throw std::runtime_error("starting Claude sessions is switched off in the native local deck (allowClaude)");
  double pid = js::get(s, "pid").is_number() ? js::get(s, "pid").get<double>() : 0;
  if (agent) {
    // the row is seconds old and names a process by number: ended only if that process still holds THIS session now
    const std::vector<agentlists::Source> sources = agentSources("elsewhere");
    double held = 0;
    for (const agentlists::Live& l : agentlists::live(*sm.files, *sm.procs, sources, ownPidsNow()))
      if (l.source->kind == kind && l.id == (kind == "agy" ? *sp.conversationId : kind == "grok" ? *sp.grokSession : *sp.codexSession)) held = (double)l.pid;
    pid = held;
  }
  if (pid > 0) sm.procs->killTree((uint32_t)pid);
  // wait for the process to be gone so the resume does not race the dying copy (25 looks, 200 ms apart)
  std::shared_ptr<std::function<void(int)>> step = std::make_shared<std::function<void(int)>>();
  std::weak_ptr<std::function<void(int)>> weak = step;
  *step = [this, pid, sp, ok, err, weak](int i) {
    if (i < 25 && pid > 0 && sm.procs->alive(pid)) { auto keep = weak.lock(); setTimer(200, [keep, i] { if (keep) (*keep)(i + 1); }); return; }
    try { ok(spawnTile(sp, nullptr)); } catch (const std::exception& e) { err(e.what()); }
  };
  (*step)(0);
}

// "Bring it here" on a tile the same-session guard left open in a terminal (main.js bringHere): Elsewhere's adopt for
// that tile - the other process is ended (the user's click asked for exactly that), then the session resumes here.
// Never for the other deck's sessions.
void D::bringHere(const std::string& id, std::function<void(bool)> done) {
  Tile* t = tileById(id);
  if (!t || t->pty || t->elsewhere != "terminal" || !(t->elsewherePid > 0)) { done(false); return; }
  const double pid = t->elsewherePid;
  sm.procs->killTree((uint32_t)pid);
  std::shared_ptr<std::function<void(int)>> step = std::make_shared<std::function<void(int)>>();
  std::weak_ptr<std::function<void(int)>> weak = step;
  *step = [this, pid, id, done, weak](int i) {
    if (i < 25 && sm.procs->alive(pid)) { auto keep = weak.lock(); setTimer(200, [keep, i] { if (keep) (*keep)(i + 1); }); return; }
    restartTile(id); done(true);
  };
  (*step)(0);
}

// ---------------------------------------------------------------- a move userswitch refused (2026-11-27)
// The refused move's session is whole on the source account: the tile starts it again there. A DIVERGED refusal also
// puts both copies in t.diverged (diverge.hpp), which the strip reads; its buttons come back through divergedChoice.
void D::recoverRefusedMove(Tile& t, const std::string& fromId, const std::string& toId, const std::string& text) {
  const Account* from = accountById(accounts, fromId);
  const Account* to = toId.empty() ? nullptr : accountById(accounts, toId);
  if (!from) throw std::runtime_error("unknown account: " + fromId);
  const std::string sid = t.s.sessionId ? *t.s.sessionId : std::string();
  json view;
  if (diverge::refusedAsDiverged(text) && to) {
    const json cmp = diverge::compare(*sm.files, diverge::findSession(*sm.files, from->dir, sid), diverge::findSession(*sm.files, to->dir, sid));
    const json pub = publicAccounts(accounts);
    auto label = [&](const Account* a) { for (const json& x : pub) if (x["id"] == a->id && x["label"].is_string()) return x["label"].get<std::string>(); return a->id; };
    view = diverge::stripView(sid, from->id, label(from), to->id, label(to), cmp, diverge::refusalLasts(text));
    logEvent("move", "tile " + id8(t.s.id) + " refused as DIVERGED: only " + from->id + " " + view["source"]["only"].dump() + ", only " + to->id + " " + view["target"]["only"].dump() + ", shared " + view["shared"].dump());
  } else logEvent("move", "tile " + id8(t.s.id) + " refused (exit " + std::to_string(t.s.exitCode ? *t.s.exitCode : -1) + "): back on " + from->id);
  SpawnSpec sp = respawnSpec(t);
  sp.kind = "claude"; sp.account = from->id; sp.sessionId = t.s.sessionId; sp.cwd = t.s.cwd;
  spawnTile(sp, &t);
  t.replay.pushUncounted("\r\n[claude-deck] the move to " + (to ? to->id : std::string("the other account")) + " was refused; this session is back on " + from->id + "\r\n");
  t.diverged = view.is_object() ? view : json(nullptr);
  pushMeta();
}

// The strip's three buttons. stay: the strip closes (the tile already runs on the source). force: the same move with
// --force (userswitch backs the target copy up). target: the SOURCE copy is backed up next to itself first (the account
// switch's cleanup later retires the source copy and its only-source entries would be lost with it), then the target's
// copy resumes as it is. A backup that fails puts the tile back on the source.
void D::divergedChoice(const std::string& id, const std::string& choice, std::function<void()> ok, std::function<void(const std::string&)> err) {
  Tile* tile = tileById(id);
  if (!tile || !tile->diverged.is_object()) throw std::runtime_error("nothing to decide on this tile");
  const std::string srcId = tile->diverged["source"]["account"].get<std::string>(), tgtId = tile->diverged["target"]["account"].get<std::string>();
  const Account* from = accountById(accounts, srcId);
  const Account* to = accountById(accounts, tgtId);
  if (!from || !to) throw std::runtime_error("unknown account");
  if (choice == "stay") { tile->diverged = nullptr; pushMeta(); ok(); return; }
  if (choice == "force") { tile->diverged = nullptr; moveTile(id, to->id, { { "force", true } }, ok, err); return; }
  if (choice != "target") throw std::runtime_error("unknown choice");
  killPty(*tile, [this, id, srcId, tgtId, ok, err] {
    Tile* t = tileById(id);
    if (!t) { ok(); return; }
    const Account* f = accountById(accounts, srcId);
    const Account* g = accountById(accounts, tgtId);
    const std::string sid = t->s.sessionId ? *t->s.sessionId : std::string();
    const std::string file = f ? diverge::findSession(*sm.files, f->dir, sid) : std::string();
    const std::string backup = file.empty() ? std::string() : diverge::backUp(*sm.files, file, now());
    SpawnSpec sp = respawnSpec(*t);
    sp.kind = "claude"; sp.sessionId = t->s.sessionId; sp.cwd = t->s.cwd;
    if (backup.empty() || !g) {   // no backup, no switch: the tile goes back on the source as it was
      sp.account = srcId;
      try { spawnTile(sp, t); } catch (...) { /* the tile stays as it is */ }
      pushMeta();
      err("could not back up the " + srcId + " copy");
      return;
    }
    logEvent("move", "tile " + id8(id) + " keeps " + tgtId + "'s copy; " + srcId + "'s copy backed up to " + backup.substr(backup.find_last_of("\\/") + 1));
    t->tail.reset(); resetTile(id);
    t->diverged = nullptr;
    sp.account = tgtId;
    try { spawnTile(sp, t); ok(); } catch (const std::exception& e) { err(e.what()); }
    pushMeta();
  });
}

// ---------------------------------------------------------------- account moves (main.js moveTile / moveAll)
void D::moveTile(const std::string& id, const std::string& targetId, const json& opts, std::function<void()> ok, std::function<void(const std::string&)> err) {
  Tile* tile = tileById(id);
  if (!tile) throw std::runtime_error("no such tile");
  if (tile->s.kind == "agy") { moveAgyTile(*tile, targetId, ok, err); return; }   // to another Gemini account (deck_agy.cpp)
  if (tile->s.kind == "codex" || tile->s.kind == "grok") { moveAgentTile(*tile, targetId, ok, err); return; }   // to another Codex / Grok account (deck_accounts.cpp)
  if (tile->s.kind != "claude" || !tile->s.sessionId || tile->s.sessionId->empty()) throw std::runtime_error("only Claude sessions can be moved");   // (a terminal, a cloud tile; the agents above have their own)
  const Account* target = accountById(accounts, targetId);
  if (!target) throw std::runtime_error("unknown account: " + targetId);
  if (tile->s.account && target->id == *tile->s.account) throw std::runtime_error("the session is already in that account");
  const std::optional<std::string> from = tile->s.account;
  const std::string targetAcct = target->id;
  // main.js moveTile: a session that never got a message has no transcript in ANY account - nothing to move
  // (userswitch refuses it); it starts afresh on the new account under the same id, as the plain spawn does
  bool conversation = false;
  for (const Account& a : accounts) if (!findTranscript(a.dir, *tile->s.sessionId).empty()) { conversation = true; break; }
  // a tile whose account is not in Settings any more: its conversation is in the folder it last ran in (accountDir),
  // and the move reads it from there (spawnTile's move launch: SpawnSpec::moveDir)
  const std::string goneDir = tile->accountGone && from && !acctById(from) ? tile->accountDir : std::string();
  if (!goneDir.empty() && !findTranscript(goneDir, *tile->s.sessionId).empty()) conversation = true;
  killPty(*tile, [this, id, from, targetAcct, opts, ok, err, conversation, goneDir] {
    Tile* t = tileById(id);
    if (!t) { ok(); return; }
    t->tail.reset();
    resetTile(id);
    SpawnSpec sp = respawnSpec(*t, opts);
    sp.kind = "claude"; sp.account = targetAcct; sp.sessionId = t->s.sessionId; sp.cwd = t->s.cwd;
    t->diverged = nullptr;
    if (conversation) { sp.moveFrom = from; sp.moveDir = goneDir; sp.force = js::truthy(js::get(opts, "force")); t->movePendingFrom = from; t->movePendingTo = targetAcct; t->movePendingAt = now(); }
    else sp.moveFrom.reset();
    try { spawnTile(sp, t); ok(); } catch (const std::exception& e) { err(e.what()); }
  });
}
// /spend limit|usage limit|rate limit|limit resets|\/usage-credits|hit your (org'?s )?(monthly|weekly|session)|out of (usage|credits)|usage.*reset/i
bool usageNotice(const std::string& textIn) {
  const std::string s = lowerAscii(textIn);
  for (const char* w : { "spend limit", "usage limit", "rate limit", "limit resets", "/usage-credits", "out of usage", "out of credits" }) if (s.find(w) != std::string::npos) return true;
  for (size_t p = s.find("hit your "); p != std::string::npos; p = s.find("hit your ", p + 1)) {
    size_t i = p + 9;
    if (s.compare(i, 6, "org's ") == 0) i += 6; else if (s.compare(i, 5, "orgs ") == 0) i += 5;
    if (s.compare(i, 7, "monthly") == 0 || s.compare(i, 6, "weekly") == 0 || s.compare(i, 7, "session") == 0) return true;
  }
  for (size_t p = s.find("usage"); p != std::string::npos; p = s.find("usage", p + 1)) {
    const size_t nl = s.find_first_of("\n\r", p);
    const size_t r = s.find("reset", p + 5);
    if (r != std::string::npos && (nl == std::string::npos || r < nl)) return true;
  }
  return false;
}
void D::moveAll(const std::string& fromId, const std::string& toId, bool continueIfUsage, const json& onlyIds, std::function<void(const json&)> ok, std::function<void(const std::string&)> /*err*/) {
  // the public build has no move-all and no "continue" after a usage notice (core/deck/edition.hpp): one tile at a time, by hand
  if (edition::kPublic) throw std::runtime_error("moving every session at once is not in this build: move each tile from its menu");
  struct Target { std::string id, sessionId; bool usage; };
  std::shared_ptr<std::vector<Target>> targets = std::make_shared<std::vector<Target>>();
  // Two GEMINI accounts (main.js moveAll; 2026-12-09), named "g:<id>" as Send to several names them: every Gemini
  // tile of the one moves to the other (moveTile -> moveAgyTile, one at a time). No "continue": a usage notice is Claude's.
  const bool gemFrom = fromId.rfind("g:", 0) == 0, gemTo = toId.rfind("g:", 0) == 0;
  std::string toAcct;
  if (gemFrom || gemTo) {
    if (!gemFrom || !gemTo) throw std::runtime_error("pick two accounts of the same provider");
    const std::string gf = fromId.size() > 2 ? fromId.substr(2) : std::string("default"), gt = toId.substr(2);
    if (agy::accountOf(js::get(settings, "agy"), gt).is_null()) throw std::runtime_error("unknown account");
    if (gf == gt) throw std::runtime_error("same account");
    for (const auto& t : tiles) {
      if (t->s.kind != "agy" || (t->agyAccount.empty() ? std::string("default") : t->agyAccount) != gf) continue;
      if (onlyIds.is_array() && std::find(onlyIds.begin(), onlyIds.end(), json(t->s.id)) == onlyIds.end()) continue;
      targets->push_back({ t->s.id, std::string(), false });
    }
    toAcct = gt; continueIfUsage = false;
  } else {
  if (!claudeFound()) throw std::runtime_error(kNoClaude);   // no Claude Code on this computer: no Claude move (release 41)
  const Account* from = accountById(accounts, fromId); const Account* to = accountById(accounts, toId);
  if (!from || !to) throw std::runtime_error("unknown account");
  if (from->id == to->id) throw std::runtime_error("same account");
  toAcct = to->id;
  for (const auto& t : tiles) {
    if (t->s.kind != "claude" || !t->s.sessionId || t->s.sessionId->empty() || !t->s.account || *t->s.account != from->id) continue;
    if (onlyIds.is_array() && std::find(onlyIds.begin(), onlyIds.end(), json(t->s.id)) == onlyIds.end()) continue;
    readTailNow(*t);                         // (a long read still with the worker: its last answer is needed now)
    const session::TailFacts* f = t->tail ? &t->tail->facts() : nullptr;
    targets->push_back({ t->s.id, *t->s.sessionId, f && f->lastText && !f->lastText->empty() && usageNotice(*f->lastText) });
  }
  }
  std::shared_ptr<json> errors = std::make_shared<json>(json::array());
  std::shared_ptr<std::function<void(size_t)>> step = std::make_shared<std::function<void(size_t)>>();
  std::weak_ptr<std::function<void(size_t)>> weak = step;
  *step = [this, targets, errors, toAcct, continueIfUsage, ok, weak](size_t i) {
    if (i >= targets->size()) {
      int usageSessions = 0; for (const Target& t : *targets) if (t.usage) usageSessions++;
      ok({ { "moved", (int)targets->size() - (int)errors->size() }, { "errors", *errors }, { "usageSessions", usageSessions } });
      return;
    }
    const Target tg = (*targets)[i];
    std::shared_ptr<std::function<void(size_t)>> self = weak.lock();
    auto next = [this, self, i] { setTimer(300, [self, i] { if (self) (*self)(i + 1); }); };
    auto bad = [errors, tg, next](const std::string& e) { errors->push_back(tg.id.substr(0, 8) + ": " + e); next(); };
    try {
      moveTile(tg.id, toAcct, json(), [this, tg, continueIfUsage, next] { if (continueIfUsage && tg.usage) sayContinueWhenReady(tg.id, tg.sessionId, 0); next(); }, bad);
    } catch (const std::exception& e) { bad(e.what()); }
  };
  // the chain is kept alive by the timers and callbacks it hands itself to
  std::shared_ptr<std::function<void(size_t)>> keep = step;
  setTimer(0, [keep] { (*keep)(0); });
}
// Wait (up to 90 s) for the tile's new process to register as a live idle session, then type "continue".
void D::sayContinueWhenReady(const std::string& tileId, const std::string& sessionId, int i) {
  if (i >= 90) return;
  setTimer(1000, [this, tileId, sessionId, i] {
    Tile* t = tileById(tileId);
    if (!t || !t->pty || !t->s.sessionId || *t->s.sessionId != sessionId) return;
    const session::LiveMap live = readLive();
    const session::LiveRecord* l = live.get(sessionId);
    if (l && l->alive && l->statusText() == "idle" && l->statusUpdatedAt > t->s.startedAt) {
      setTimer(1200, [this, tileId] {
        Tile* tile = tileById(tileId);
        if (!tile || !tile->pty) return;
        tile->pty->write("continue");
        setTimer(250, [this, tileId] { Tile* again = tileById(tileId); if (again && again->pty) again->pty->write("\r"); });
      });
      return;
    }
    sayContinueWhenReady(tileId, sessionId, i + 1);
  });
}

// ---------------------------------------------------------------- redraw every pane once the restore is done (main.js)
// A resumed Claude Code draws over the screen the deck restored for it until the pane is redrawn; restorerefresh.hpp
// decides when the restore is over, and every restored tile still running is redrawn once (redrawTiles) - the same as
// clicking each pane's name (2026-12-02), never the tile's refresh.
bool D::upAfterStart(const Tile& t, const session::LiveMap& live) const {   // its own record since this start, any status
  if (!t.pty || !t.s.sessionId) return false;
  const session::LiveRecord* l = live.get(*t.s.sessionId);
  return l && l->alive && l->statusUpdatedAt > t.s.startedAt;
}
bool D::readyAfterStart(const Tile& t, const session::LiveMap& live) const {
  if (!t.pty || !t.s.sessionId) return false;
  const session::LiveRecord* l = live.get(*t.s.sessionId);
  return l && l->alive && l->statusText() == "idle" && l->statusUpdatedAt > t.s.startedAt;
}
void D::startRestoreRefresh(const std::vector<std::string>& ids) {
  if (ids.empty() || js::get(settings, "refreshAfterRestore") == json(false)) { restoreRefresh.start({}, now()); return; }
  restoreRefresh.start(ids, now());
  restoreRefreshTimer = setTimer(RESTORE_REFRESH_TICK_MS, [this] { restoreRefreshTick(); }, RESTORE_REFRESH_TICK_MS);
}
void D::restoreRefreshTick() {
  if (restarting) return;
  const double at = now();
  const session::LiveMap live = readLive();
  std::vector<RestoreRefresh::View> views;
  for (auto& t : tiles) {
    RestoreRefresh::View v;
    v.id = t->s.id; v.kind = t->s.kind; v.asleep = t->s.asleep; v.exited = t->s.exited; v.running = !!t->pty;
    // agy writes no status record: its screen is taken as drawn agy::UP_MS after its start (main.js AGY_UP_MS)
    v.up = agentKind(t->s.kind) ? (!!t->pty && at - t->s.startedAt > agy::UP_MS) : upAfterStart(*t, live);   // (Codex writes none either)
    views.push_back(v);
  }
  std::vector<std::string> ids;
  if (restoreRefresh.step(views, at, restoring(at), ids)) redrawTiles(ids);
  if (restoreRefresh.phase == "done" && restoreRefreshTimer) { logEvent("restore-redraw", "done: " + std::to_string(restoreRefresh.redrawn()) + " redrawn"); clearTimer(restoreRefreshTimer); restoreRefreshTimer = 0; }
}
// main.js redrawTiles: the pane-name click for these sessions in every view that holds them - each window and remote desk
// is sent `view:redraw-tiles` and runs its own redraw (the view cleared, the replay since the pty last changed size, a
// shown pane's pty nudged); a session nobody shows gets one nudge here so Claude Code repaints. No process ends.
void D::redrawTiles(const std::vector<std::string>& ids) {
  if (ids.empty()) return;
  std::string list; for (const std::string& id : ids) list += (list.empty() ? "" : " ") + id8(id);
  logEvent("restore-redraw", "redrawing " + std::to_string(ids.size()) + ": " + list);
  const json payload = ids;
  for (Entry* w : winEntries()) sendToEntry(w, "view:redraw-tiles", payload);
  deskEvent("view:redraw-tiles", payload);
  setTimer(300, [this, ids] {
    for (const std::string& id : ids) {
      Tile* t = tileById(id);
      if (!t || !t->pty || !t->hasLastSize || !shownBy(*t).empty()) continue;
      nudgeTile(id, t->lastCols, t->lastRows, "office");
    }
  });
}

// ---------------------------------------------------------------- Pause / Resume / Pause until restart (main.js; pause.hpp)
// The pause file is <stateDir>/pause/<session id>.md: the deck only names it, the session writes it. Resume never
// interrupts a turn and waits for the restore refresh (restorerefresh.hpp settled).
void D::typePrompt(const std::string& id, const std::string& text, bool esc) {
  Tile* t = tileById(id);
  if (!t || !t->pty) return;
  const uint64_t gen = t->gen;
  auto same = [this, id, gen]() -> Tile* { Tile* x = tileById(id); return x && x->pty && x->gen == gen ? x : nullptr; };
  auto paste = [this, id, text, same] {
    Tile* a = same(); if (!a) return;
    // Codex's approval prompt came up since: its keys ARE the answer, so neither the text nor the Enter goes in
    if (a->s.kind == "codex" && a->codexApproval) { logEvent("codex", id8(id) + ": a prompt of the deck was not typed: it waits for a yes or no to a command"); return; }
    // a Grok tile: typed into only at its idle prompt (grok.hpp: never while it works, asks or shows a first-run screen)
    if (a->s.kind == "grok") { grokReadNow(*a); const std::string st = grokTurn(*a); if (st != "idle") { logEvent("grok", id8(id) + ": a prompt of the deck was not typed: it is " + st); return; } }
    a->pty->write(pasteFor(*a, text));
    grokNoteTyped(*a, text);
    setTimer(enterAfter(*a), [this, id, same] {
      Tile* b = same(); if (!b) return;
      if (b->s.kind == "codex" && b->codexApproval) { logEvent("codex", id8(id) + ": no Enter after the deck's prompt: it waits for a yes or no to a command"); return; }
      if (b->s.kind == "grok") { grokReadNow(*b); const std::string st = grokTurn(*b); if (st != "idle" && st != "busy") { logEvent("grok", id8(id) + ": no Enter after the deck's prompt: it is " + st); return; } }
      b->pty->write("\r");
      b->typedText = false;                     // (whatever stood in its prompt went with the deck's text)
      codexNoteEnter(*b, "\r");                 // a Codex tile without a session yet: this Enter makes its session file (codexClaimTick)
      b->s.lastInputFrom = "deck"; b->s.lastInputAt = now();
      // ONE Enter into a Grok tile, never a second (on its empty composer mid-turn an Enter sends the queue and cancels the turn)
      if (b->s.kind == "grok") return;
      // Enter once more if it did not turn busy (a paste still being read)
      setTimer(2500, [this, same] {
        Tile* c = same(); if (!c) return;
        // a Gemini tile: its own turn (a text ending in `\` made the first Enter a newline there: this one sends it)
        if (c->s.kind == "agy") { const std::string st = agyTurn(*c, true); if (st != "busy" && st != "waiting") c->pty->write("\r"); return; }
        // a Codex tile: its turn as its session file says it now (an Enter into its empty composer does nothing)
        if (c->s.kind == "codex") { codexReadNow(*c); if (codexTurn(*c) == "idle") { c->pty->write("\r"); codexNoteEnter(*c, "\r"); } return; }
        if (!c->s.sessionId) return;
        const session::LiveMap live = readLive();
        const session::LiveRecord* l = live.get(*c->s.sessionId);
        const std::string st = l && l->alive ? l->statusText() : std::string();
        if (st != "busy" && st != "waiting") c->pty->write("\r");
      });
    });
  };
  if (esc) { t->pty->write("\x1b"); setTimer(800, paste); } else paste();
}
bool D::pauseTile(const std::string& id, bool untilRestart, std::string& why, const std::string& kindIn) {
  Tile* t = tileById(id);
  if (!t || !pausable(*t)) { why = "only a running Claude or Gemini session can be paused"; return false; }
  const std::string kind = pauseCleanKind(kindIn);
  const bool gem = t->s.kind == "agy";       // a Gemini tile: its last answer is its transcript's (agyView), its wording its own
  const bool cdx = t->s.kind == "codex";     // a Codex tile (2026-12-16): its last answer is its session file's (codexView), its wording Codex's own
  const bool grk = t->s.kind == "grok";      // a Grok tile (2026-12-17): its last answer is its session's updates.jsonl (grokView)
  // the text: the user's own file for this provider and reason when there is one, else the built-in (prompts.hpp:
  // claude.pause.<kind> / gemini.pause.<kind> - a Gemini tile's own wording - / codex.pause.<kind>). Blank = this
  // provider has no such prompt (none of the three kinds today): nothing is typed
  const std::string textId = prompts::providerOf(t->s.kind) + ".pause." + kind, text = promptText(textId);
  if (text.empty()) { why = std::string("there is no Pause prompt for a ") + (cdx ? "Codex" : grk ? "Grok" : gem ? "Gemini" : "Claude") + " session (" + textId + "): your own goes in " + joinPath(promptsDir(), textId + ".txt"); return false; }
  // a Codex tile is typed into only once its composer is up: never into its setup screen (nothing typed reaches the
  // session there), never while it is still starting, and never at a question of its own (its approval prompt above all:
  // Esc there is the person's "no" to the command, Enter the "yes"). A turn in flight gets the Esc first.
  std::string cxTurn;
  if (cdx) {
    codexReadNow(*t);                        // the answer it ends on NOW is what "it has answered" is measured against
    cxTurn = codexTurn(*t);
    if (cxTurn == "setup") { why = "Codex's own setup screen is up: nothing typed reaches the session until it is done"; return false; }
    if (cxTurn == "waiting") { why = t->codexApproval ? "Codex waits for your yes or no to a command: answer it first (a key typed now would be the answer)" : "Codex waits for your answer to its question: answer it first"; return false; }
    if (cxTurn != "idle" && cxTurn != "busy") { why = "the Codex session is still starting"; return false; }
  }
  // A Grok tile: its PAUSE goes in only at its idle prompt. Esc does not stop a Grok turn and Ctrl+C is never sent
  // (docs/03-keyboard-shortcuts.md), and a line typed mid-turn could meet a permission card that takes its keys (digits
  // answer it): so no queued line either. Busy = refused, with when to try again.
  if (grk) {
    grokReadNow(*t);
    const std::string turn = grokTurn(*t);
    if (turn == "setup") { why = "Grok's first-run screen is up (sign-in, folder trust or a notice): nothing typed reaches the session until it is done"; return false; }
    if (turn == "waiting") { why = "Grok waits for your answer (a permission, a question or a plan review): answer it first (a key typed now would be the answer)"; return false; }
    if (turn == "busy") { why = "Grok is working: its Pause goes in only at its idle prompt (Esc does not stop a Grok turn, and keys typed mid-turn can answer a permission card); pause it again when this turn is over"; return false; }
    if (turn != "idle") { why = "the Grok session is still starting"; return false; }
  }
  if (!cdx && !grk) sm.files->makeDirs(pauseDir());
  if (!gem && !cdx && !grk) readTailNow(*t);   // the text it ends on NOW is what "it has answered" is measured against
  const bool hasText = gem ? t->agyHasView && !t->agyView.lastText.empty() : cdx ? t->codexHasView && !t->codexView.lastText.empty() : grk ? t->grokHasView && !t->grokView.lastText.empty() : t->tail && t->tail->facts().lastText;
  const std::string before = !hasText ? std::string() : gem ? t->agyView.lastText : cdx ? t->codexView.lastText : grk ? t->grokView.lastText : *t->tail->facts().lastText;
  const std::string file = pauseFileFor(*t);   // kept with the pause (Resume names it); a /clear ends the pause
  if (cdx) codexPauseFolder(*t, file);        // (a Codex tile's is in its own start folder)
  else if (grk) grokPauseFolder(*t, file);    // (a Grok tile's too)
  else sm.files->makeDirs(dirName(file));     // (a Gemini tile's is in its own folder: agyPauseDir)
  pauses.pause(id, now(), untilRestart, hasText, before, file, pauseSidOf(*t), kind);   // a /clear (a new session id) ends it
  saveState(); pushMeta();
  logEvent("pause", id8(id) + (gem ? " (gemini)" : cdx ? " (codex)" : grk ? " (grok)" : "") + (untilRestart ? " until restart" : "") + (kind != "deck" ? " (" + kind + ")" : "") + ": PAUSE sent (" + file + ")");
  // its placeholders are filled as ever. Esc first, to interrupt the turn - but not into an idle Codex composer (there
  // is nothing to interrupt, and Esc is a key of its own there)
  // (0.9.14: nor into a Gemini tile at its idle prompt - until then it got one whatever its state)
  const bool gemIdle = gem && agyTurn(*t, true) == "idle";
  typePrompt(id, pauseFill(text, file, ""), !grk && !gemIdle && (!cdx || cxTurn != "idle"));   // (never an Esc into a Grok tile)
  return true;
}
// a paused tile, or one that is not (2026-12-01: "allow the resume to be picked even if they haven't been paused")
bool D::resumeTile(const std::string& id, std::string& why, const std::string& kind) {
  Tile* t = tileById(id);
  if (!t || !resumable(*t)) { why = "only a Claude or Gemini session can be resumed"; return false; }
  // (a provider with no RESUME text for this reason - none of the three kinds today, until the user writes a
  // file - is told so here: a Resume that could type nothing is never queued)
  { const std::string textId = prompts::providerOf(t->s.kind) + ".resume." + (kind.empty() ? pauses.kindOf(id) : pauseCleanKind(kind));
    if (promptText(textId).empty()) { why = std::string("there is no Resume prompt for a ") + (t->s.kind == "codex" ? "Codex" : t->s.kind == "grok" ? "Grok" : t->s.kind == "agy" ? "Gemini" : "Claude") + " session (" + textId + "): your own goes in " + joinPath(promptsDir(), textId + ".txt"); return false; } }
  const std::string file = pauses.fileOf(id);
  const bool was = pauses.canResume(id);
  if (!pauses.resume(id, kind.empty() ? std::string() : pauseCleanKind(kind), now(), file.empty() ? pauseFileFor(*t) : file, pauseSidOf(*t))) { why = "a RESUME is going in already"; return false; }
  logEvent("pause", id8(id) + (t->s.kind == "agy" ? " (gemini)" : t->s.kind == "codex" ? " (codex)" : t->s.kind == "grok" ? " (grok)" : "") + ": Resume asked" + (was ? "" : " (not paused)") + (pauses.kindOf(id) != "deck" ? " (" + pauses.kindOf(id) + ")" : "") + " (sent once the session is idle)");
  if (t->s.asleep) wakeTile(id, "resume");
  saveState(); pushMeta(); pauseTick();
  return true;
}
// every running Claude session, Gemini tile and Codex tile not paused already (each its own Esc + prompt; the timers
// keep them apart). The count is of the ones that took it: a Codex tile still starting, or one with no Pause text, is
// refused (pauseTile) and logged.
int D::pauseAll(bool untilRestart, const std::string& kind) {
  std::vector<std::string> ids;
  for (auto& t : tiles) if (pausable(*t) && !pauses.canResume(t->s.id)) ids.push_back(t->s.id);
  int n = 0;
  for (const std::string& id : ids) { std::string why; if (pauseTile(id, untilRestart, why, kind)) n++; else logEvent("pause", id8(id) + ": not paused with the others: " + why); }
  return n;
}
// every paused tile (its own reason, or `kind`); all: every running Claude session, paused or not (an asleep one is left
// asleep: it had nothing running), each with `kind`
int D::resumeAll(const std::string& kind, bool all) {
  int n = 0;
  std::vector<std::string> ids;
  for (auto& t : tiles) {
    auto it = pauses.m.find(t->s.id);
    const bool go = all ? pausable(*t) && !(it != pauses.m.end() && (it->second.state == "resuming" || it->second.want)) : pauses.canResume(t->s.id);
    if (go) ids.push_back(t->s.id);
  }
  for (const std::string& id : ids) { std::string why; if (resumeTile(id, why, kind)) n++; }
  return n;
}
void D::pauseTick() {
  // a pause change made while the restore was running (saveState skips those): saved once it is over
  if (pauseUnsaved && !restoring(now()) && !restarting) { pauseUnsaved = false; saveState(); }
  // nothing paused and no session whose newest prompt is a PAUSE (pasted or typed by hand: pause.hpp): nothing to do
  if (restarting) return;
  // a transcript whose history the worker is still reading says nothing yet: no pause is judged by half of one
  for (auto& t : tiles) if (tailUnread(*t) || agyUnread(*t)) return;   // (a Gemini tile's files not looked at yet: the same)
  if (pauses.m.empty()) {
    bool any = false;
    for (auto& t : tiles) if ((t->tail && t->tail->facts().lastPromptKind && *t->tail->facts().lastPromptKind == "pause") || (t->s.kind == "agy" && t->agyHasView && t->agyView.hasPrompt && t->agyView.promptKind == "pause")
      || (t->s.kind == "codex" && t->codexHasView && t->codexView.hasPrompt && t->codexView.promptKind == "pause")
      || (t->s.kind == "grok" && t->grokHasView && t->grokView.hasPrompt && t->grokView.promptKind == "pause")) any = true;
    if (!any) return;
  }
  // a Resume waiting for a session that is asleep (hibernated while paused): wake it, so the Resume can go
  if (!restoring(now())) {
    std::vector<std::string> wake;
    for (auto& t : tiles) { auto it = pauses.m.find(t->s.id); if (it != pauses.m.end() && it->second.want && t->s.asleep && !t->s.waking) wake.push_back(t->s.id); }
    for (const std::string& id : wake) wakeTile(id, "resume");
  }
  const session::LiveMap live = readLive();
  std::vector<Pauses::View> views;
  for (auto& t : tiles) {
    Pauses::View v; v.id = t->s.id; v.running = !!t->pty && !t->s.asleep; v.ready = readyAfterStart(*t, live);
    const session::LiveRecord* l = t->s.sessionId ? live.get(*t->s.sessionId) : nullptr;
    v.status = l && l->alive ? l->statusText() : "starting"; v.statusAt = l ? l->statusUpdatedAt : 0;
    if (t->tail && t->tail->facts().lastText) { v.hasText = true; v.lastText = *t->tail->facts().lastText; }
    if (t->tail && t->tail->facts().lastAssistantAt) { const double at = js::dateParse(*t->tail->facts().lastAssistantAt); v.lastAssistantAt = std::isnan(at) ? 0.0 : at; }
    if (t->tail && t->tail->facts().lastPromptKind) { v.hasPrompt = true; v.promptKind = *t->tail->facts().lastPromptKind; v.promptAt = t->tail->facts().lastPromptAt.value_or(0); }
    if (t->s.sessionId) v.sid = *t->s.sessionId;
    // a Gemini tile (2026-12-08): its turn and open background tasks (agyQuiet), its transcript's last answer and newest
    // prompt (agyView). It is "paused" only once it is idle with no task open (hold), and a RESUME goes in at its prompt.
    if (t->s.kind == "agy") {
      const agy::Quiet q = agyQuiet(*t, now());
      const agy::Status* a = agyLive(*t);
      const auto rec = pauses.m.find(t->s.id);
      v.running = !!t->pty; v.status = q.status; v.statusAt = a ? a->at : 0;
      // (a Wi-Fi pause leaves local tasks running: an open task does not hold that one at "pausing")
      v.hold = q.status != "idle" || (!q.tasks.empty() && !(rec != pauses.m.end() && pauseCleanKind(rec->second.kind) == "wifi"));
      v.ready = rec != pauses.m.end() && rec->second.want && q.status == "idle" && agy::promptVisible(t->replay.all());
      v.hasText = t->agyHasView && !t->agyView.lastText.empty(); v.lastText = v.hasText ? t->agyView.lastText : std::string();
      v.lastAssistantAt = t->agyHasView ? t->agyView.textAt : 0;
      v.hasPrompt = t->agyHasView && t->agyView.hasPrompt; v.promptKind = v.hasPrompt ? t->agyView.promptKind : std::string(); v.promptAt = v.hasPrompt ? t->agyView.promptAt : 0;
      v.sid = t->agyConversation;
    }
    // a Codex tile (2026-12-16): the same, from its session file (codexView) - its turn (codex.hpp turnOf; its setup
    // screen counts as still starting), the answer it ends on and when, its newest prompt and that prompt's kind. It
    // is "paused" only once its turn is over (hold), and a RESUME goes in when it is idle - never into its setup
    // screen, never while it starts. A background task this process started and has not ended (codex.hpp jobsOf) holds
    // it at "pausing", as a Gemini tile's open tasks do (0.9.14; a Wi-Fi pause leaves local tasks running).
    if (t->s.kind == "codex") {
      const std::string turn = codexTurn(*t);
      const codex::View* cv = t->codexHasView ? &t->codexView : nullptr;
      const auto rec = pauses.m.find(t->s.id);
      v.running = !!t->pty; v.status = turn == "setup" ? std::string("starting") : turn; v.statusAt = cv ? cv->doneAt : 0;
      v.hold = turn != "idle" || (!codex::jobsOf(cv, t->s.startedAt).empty() && !(rec != pauses.m.end() && pauseCleanKind(rec->second.kind) == "wifi"));
      v.ready = rec != pauses.m.end() && rec->second.want && turn == "idle";
      v.hasText = cv && !cv->lastText.empty(); v.lastText = v.hasText ? cv->lastText : std::string();
      v.lastAssistantAt = cv ? cv->textAt : 0;
      v.hasPrompt = cv && cv->hasPrompt; v.promptKind = v.hasPrompt ? cv->promptKind : std::string(); v.promptAt = v.hasPrompt ? cv->promptAt : 0;
      v.sid = t->codexSession;
    }
    // a Grok tile (2026-12-17): the same, from its session's files (grokView); a RESUME goes in only at its idle prompt
    if (t->s.kind == "grok") {
      const std::string turn = grokTurn(*t);
      const grok::View* gv = t->grokHasView ? &t->grokView : nullptr;
      const auto rec = pauses.m.find(t->s.id);
      v.running = !!t->pty; v.status = turn == "setup" ? std::string("starting") : turn; v.statusAt = gv ? gv->doneAt : 0;
      v.hold = turn != "idle" || (!grok::jobsOf(gv, t->s.startedAt).empty() && !(rec != pauses.m.end() && pauseCleanKind(rec->second.kind) == "wifi"));   // (its background tasks too, 0.9.14)
      v.ready = rec != pauses.m.end() && rec->second.want && turn == "idle";
      v.hasText = gv && !gv->lastText.empty(); v.lastText = v.hasText ? gv->lastText : std::string();
      v.lastAssistantAt = gv ? gv->textAt : 0;
      v.hasPrompt = gv && gv->hasPrompt; v.promptKind = v.hasPrompt ? gv->promptKind : std::string(); v.promptAt = v.hasPrompt ? gv->promptAt : 0;
      v.sid = t->grokSession;
    }
    views.push_back(v);
  }
  bool changed = false;
  std::map<std::string, std::string> was; for (const auto& kv : pauses.m) was[kv.first] = kv.second.state;
  // a Gemini tile about to finish its RESUME: agy has no rename of its own (a shell command does it), so when the
  // resume is done and the pause file is still there, the deck gives it its .resumed name (main.js gemResuming)
  std::map<std::string, std::string> gemResuming;
  for (const auto& kv : pauses.m) { if (kv.second.state != "resuming") continue; Tile* t = tileById(kv.first); if (t && t->s.kind == "agy") gemResuming[kv.first] = kv.second.file.empty() ? pauseFileFor(*t) : kv.second.file; }
  const std::vector<std::string> resume = pauses.step(views, now(), [this](const std::string& id) { return restoreRefresh.settled(id); }, changed);
  for (const auto& kv : gemResuming) {
    // only a RESUME that is DONE: not a pause cleared by another prompt or a /clear (that session never resumed), and
    // not while its turn still runs (an answer that only quotes the prompt's "not paused" ends the record early)
    Tile* gt = tileById(kv.first);
    if (pauses.m.count(kv.first) || std::find(pauses.cleared.begin(), pauses.cleared.end(), kv.first) != pauses.cleared.end() || !gt || agyQuiet(*gt, now()).status != "idle" || !sm.files->isFile(kv.second)) continue;
    if (sm.files->rename(kv.second, kv.second + ".resumed")) logEvent("pause", id8(kv.first) + " (gemini): resumed with its pause file still there: renamed to .resumed");
  }
  for (const std::string& id : pauses.seen) { logEvent("pause", id8(id) + ": a PAUSE prompt in its transcript (not typed by the deck): pausing"); was.erase(id); }
  for (const std::string& id : pauses.cleared) { logEvent("pause", id8(id) + ": another prompt after the pause, or a /clear (a new session id): no longer paused"); was.erase(id); }
  for (const std::string& id : resume) {
    Tile* t = tileById(id);
    const bool gem = t && t->s.kind == "agy", cdx = t && t->s.kind == "codex", grk = t && t->s.kind == "grok";
    if (!t || (!gem && !cdx && !grk && !t->s.sessionId)) continue;
    const std::string saved = pauses.fileOf(id), file = saved.empty() ? pauseFileFor(*t) : saved;
    const std::string kind = pauses.kindOf(id);
    // (the user's own file when there is one, else the built-in: prompts.hpp claude.resume.<kind> / gemini.resume.<kind>
    // / codex.resume.<kind>)
    const std::string textId = prompts::providerOf(t->s.kind) + ".resume." + kind, text = promptText(textId);
    // no such prompt (a pause read back, or one seen in its transcript, on a Codex tile whose RESUME text is blank -
    // the public edition, or the user's file went): nothing is typed and the tile stays paused, said in the log
    // (forgotten, it would be marked again from its own transcript, whose newest prompt is still the PAUSE)
    if (text.empty()) { logEvent("pause", id8(id) + (cdx ? " (codex)" : grk ? " (grok)" : gem ? " (gemini)" : "") + ": no Resume prompt (" + textId + "): nothing typed, it stays paused"); pauses.stay(id); changed = true; continue; }
    logEvent("pause", "resuming " + id8(id) + (gem ? " (gemini)" : cdx ? " (codex)" : grk ? " (grok)" : "") + (kind != "deck" ? " (" + kind + ")" : "") + " (" + file + ")");
    typePrompt(id, pauseFill(text, file, pauseLocalStamp(deckStartedAt, sm.clock->localOffsetMs(deckStartedAt))), false);
  }
  for (const auto& kv : was) {                    // pausing -> paused (its PAUSED line); resuming -> done; a closed tile
    auto it = pauses.m.find(kv.first);
    const std::string now_ = it == pauses.m.end() ? std::string(kv.second == "resuming" ? "resumed" : "gone") : it->second.state;
    if (now_ != kv.second && now_ != "resuming") logEvent("pause", id8(kv.first) + ": " + kv.second + " -> " + now_);
  }
  if (changed) { if (restoring(now())) pauseUnsaved = true; saveState(); pushMeta(); }
}

// ---------------------------------------------------------------- auditor sessions and their children (main.js; auditors.hpp)
// An auditor's inbox is <stateDir>/auditors/<tile id>/; a file to-<n>.md there is typed into its child n - the deck
// typing it makes it the user's own turn - once that child is idle (never into a running turn, never while paused),
// then moved to sent/. Making a child is the authorisation; un-childing, un-making or closing either ends it.
// a Claude session, or a Gemini (agy) tile (2026-12-03: its turn is read from agy's statusLine, agyTurn), or a Codex
// or Grok tile (release 41, row 3.6: its turn from its own files; an auditor of theirs writes its inbox through --add-dir)
static bool auditable(const Tile* t) { return t && !t->s.exited && ((t->s.kind == "claude" && t->s.sessionId && !t->s.sessionId->empty()) || t->s.kind == "agy" || t->s.kind == "codex" || t->s.kind == "grok"); }
static std::optional<std::string> optTitle(const std::string& s) { return s.empty() ? std::nullopt : std::optional<std::string>(s); }
// the tile's own name, before the deck renamed it a child (main.js ownTitle); a chat's QB keeps its own
static std::string ownTitle(const Auditors& auditors, const Tile& t) {
  if (auditors.isAuditor(t.s.id)) return auditors.nameOf(t.s.id);
  const Auditors::Kid* k = auditors.child(t.s.id);
  return k && k->hasPrev ? k->prevTitle : t.s.knownTitle && !t.s.knownTitle->empty() ? *t.s.knownTitle : (t.tail && t.tail->facts().title) ? *t.tail->facts().title
    : t.s.kind == "codex" ? t.codexTitle() : t.s.kind == "grok" ? t.grokTitle() : t.agyTitle();
}
// role: "qb" | "chat" (auditors.hpp, the roles); none = an auditor, and a rename keeps the role it has
json D::makeAuditor(const std::string& id, const json& string, const json& role, std::string& why) {
  Tile* t = tileById(id);
  if (!auditable(t)) { why = "only a Claude, Gemini, Codex or Grok session can be an auditor"; return nullptr; }
  const Auditors::Result r = auditors.make(id, string.is_string() ? string.get<std::string>() : std::string(), !!t->s.userTitle, t->s.userTitle ? *t->s.userTitle : std::string(), role.is_string() ? role.get<std::string>() : std::string());
  if (!r.ok) { why = r.why; return nullptr; }
  const std::string inbox = auditorInbox(id);
  sm.files->makeDirs(inbox); sm.files->makeDirs(joinPath(inbox, "sent")); sm.files->makeDirs(joinPath(inbox, "refused"));
  t->s.userTitle = r.string;
  for (const auto& c : auditors.children(id)) if (Tile* ct = tileById(c.first)) ct->s.userTitle = auditors.nameOf(c.first, ownTitle(auditors, *ct));
  if (!r.again) {
    const json tmpl = js::get(settings, "auditorPrompt");
    std::string tp = tmpl.is_string() ? tmpl.get<std::string>() : std::string();
    if (tp.find_first_not_of(" \t\r\n") == std::string::npos) tp.clear();
    Deliveries::Item it; it.kind = "auditor"; it.target = id; it.text = auditorPrompt(tp, r.string, inbox, std::string(1, pathSep()), t->s.kind, r.role);
    deliveries.add(it, false, now());
  }
  // a Gemini auditor running without its inbox in --add-dir is started again with it (its conversation resumes); the
  // AUDITOR prompt waits for that start's idle prompt, as it waits for any. A Codex or Grok auditor likewise (release 41:
  // `codex resume <id> ... --add-dir <inbox>`, `grok --resume <id> ... --add-dir <inbox>`)
  if ((t->s.kind == "agy" || t->s.kind == "codex" || t->s.kind == "grok") && t->pty && std::find(t->agyDirs.begin(), t->agyDirs.end(), inbox) == t->agyDirs.end()) refreshTile(id, json::object(), [] {});
  logEvent("auditor", id8(id) + " " + (r.again ? "renamed" : "made") + (r.role.empty() ? std::string() : std::string(" a ") + auditorRoleWord(r.role) + ",") + " \"" + r.string + "\" (" + inbox + ")");
  // a run's QB and its chat: joined by the deck (after the prompt, so the CHILD line comes second)
  std::string kid, chat, no;
  if ((!r.again || r.renamed) && auditors.joinFor(id, kid, chat)) { setAuditorChild(kid, chat, no); if (!no.empty()) logEvent("auditor", "the QB and its chat were not joined: " + no); }
  saveState(); pushMeta(); auditorTick();
  json out = { { "string", r.string }, { "inbox", inbox } };
  // said to the person (the view shows a result's note): Grok in ask mode asks before each file the auditor writes
  if (t->s.kind == "grok") out["note"] = "Grok asks you before each file it writes: each prompt it writes for a child waits for your yes";
  else if (t->s.kind == "codex") out["note"] = "Codex may write its inbox (--add-dir); a profile whose sandbox is read-only cannot";
  return out;
}
// leftWhy: "un-made" (the menu) | "closed" (its tile closed): what a QB's chat is told
bool D::unmakeAuditor(const std::string& id, std::string& why, const std::string& leftWhy) {
  Auditors::Ended prev; std::vector<Auditors::Ended> kids; const std::string name = auditors.nameOf(id);
  if (!auditors.unmake(id, prev, kids)) { why = "not an auditor"; return false; }
  if (Tile* t = tileById(id)) t->s.userTitle = optTitle(prev.prevTitle);
  for (const auto& c : kids) { if (Tile* ct = tileById(c.id)) ct->s.userTitle = optTitle(c.prevTitle); if (!auditors.isAuditor(c.id)) deliveries.dropFor(c.id); }   // (a chat's QB goes on as a QB: its own CHILD lines stay)
  deliveries.dropFor(id); deliveries.dropFrom(id);
  if (!prev.parent.empty()) tellChildLeft(prev.parent, id, prev.parentN, name, leftWhy == "closed" ? "closed" : "un-made");   // a QB: its chat is told
  logEvent("auditor", id8(id) + " un-made (" + std::to_string(kids.size()) + " children ended)");
  saveState(); pushMeta();
  return true;
}
json D::setAuditorChild(const std::string& id, const std::string& parent, std::string& why) {
  Tile* t = tileById(id);
  if (!auditable(t)) { why = "only a Claude, Gemini, Codex or Grok session can be a child"; return nullptr; }
  const bool hadTitle = !!t->s.userTitle; const std::string before = hadTitle ? *t->s.userTitle : std::string();
  const Auditors::Result r = auditors.setChild(id, parent);
  if (!r.ok) { why = r.why; return nullptr; }
  if (r.again) return { { "n", r.n } };
  if (!r.left.empty()) { const std::string left = r.left; deliveries.drop([&](const Deliveries::Item& i) { return i.target == id && i.from == left; }); tellChildLeft(left, id, r.leftN, ownTitle(auditors, *t), "un-childed"); }
  else auditors.setPrevTitle(id, hadTitle, before);
  AuditorChildFacts f; f.cwd = t->s.cwd;
  // a Gemini child: its conversation id, and `account gemini` (the auditor then knows a prompt's text cannot grant it permissions)
  if (t->s.kind == "agy") { f.sessionId = t->agyConversation; f.account = "gemini"; f.browser = 0; }
  // ...a Codex or Grok child (release 41): its session, `account codex` / `account grok`, the same knowledge
  else if (t->s.kind == "codex" || t->s.kind == "grok") { f.sessionId = pauseSidOf(*t); f.account = t->s.kind; f.browser = 0; }
  else { f.sessionId = *t->s.sessionId; f.account = t->s.account ? *t->s.account : std::string(); f.browser = t->s.browser ? (*t->s.browser ? 1 : 0) : -1; }
  f.title = ownTitle(auditors, *t);
  if (auditors.role(parent) == "chat") f.files = auditorInbox(id);   // a chat's QB: where its state.md and news.md are
  t->s.userTitle = auditors.nameOf(id, f.title);   // a QB's child keeps its own title after its number
  Deliveries::Item it; it.kind = "line"; it.target = parent; it.about = id; it.text = auditorChildLine(r.n, f);
  deliveries.add(it, false, now());
  logEvent("auditor", id8(parent) + ": " + it.text);
  saveState(); pushMeta(); auditorTick();
  return { { "n", r.n }, { "name", *t->s.userTitle } };
}
// the auditor is told a child left it (2026-11-23) - unless the deck had not yet typed that child's CHILD line
// (then the line is dropped and the auditor never heard of it)
void D::tellChildLeft(const std::string& parent, const std::string& id, int n, const std::string& title, const std::string& leftWhy) {
  if (deliveries.drop([&](const Deliveries::Item& i) { return i.about == id && i.target == parent; })) return;
  if (!auditors.isAuditor(parent)) return;
  Deliveries::Item it; it.kind = "line"; it.target = parent; it.text = auditorLeftLine(n, title, leftWhy);
  deliveries.add(it, false, now());
  logEvent("auditor", id8(parent) + ": " + it.text);
}
// leftWhy: "un-childed" (the menu) | "closed" (its tile closed)
bool D::unchildTile(const std::string& id, std::string& why, const std::string& leftWhy) {
  Auditors::Ended e; const Auditors::Kid* k = auditors.child(id); const std::string parent = k ? k->parent : std::string();
  Tile* t0 = tileById(id); const std::string title = t0 && k ? ownTitle(auditors, *t0) : std::string();
  if (!auditors.unchild(id, &e)) { why = "not a child"; return false; }
  if (Tile* t = tileById(id)) t->s.userTitle = optTitle(e.prevTitle);
  if (auditors.isAuditor(id)) deliveries.drop([&](const Deliveries::Item& i) { return i.target == id && i.from == parent; }); else deliveries.dropFor(id);   // a QB: only what came from its chat
  tellChildLeft(parent, id, e.n, title, leftWhy == "closed" ? "closed" : "un-childed");
  deliveries.drop([&](const Deliveries::Item& i) { return i.about == id; });   // its CHILD line, if not typed yet
  logEvent("auditor", id8(id) + " un-childed (was child " + std::to_string(e.n) + " of " + id8(parent) + ")");
  saveState(); pushMeta();
  return true;
}
void D::endAuditorTies(const std::string& id) {
  std::string why;
  if (auditors.isAuditor(id)) unmakeAuditor(id, why, "closed"); else if (auditors.child(id)) unchildTile(id, why, "closed");
  deliveries.dropFor(id);
}
bool D::auditorSend(const std::string& itemId, std::string& why) {
  if (!deliveries.send(itemId)) { why = "nothing waiting to send"; return false; }
  pushMeta(); auditorTick(); return true;
}
bool D::auditorDrop(const std::string& itemId, std::string& why) {
  Deliveries::Item* p = deliveries.get(itemId);
  if (!p || (p->state != "hold" && p->state != "queued")) { why = "nothing waiting to drop"; return false; }
  const Deliveries::Item it = *p;
  deliveries.remove(itemId);
  if (!it.file.empty()) refuseAuditorFile(it.from, it.name, "not sent: the user dropped it on the child tile");
  pushMeta(); return true;
}
// <inbox>/<name> -> <inbox>/<sub>/<stamp> <name>, a note line on top for refused/; "" when it could not be moved
std::string D::moveAuditorFile(const std::string& from, const std::string& name, const std::string& sub, const std::string& note) {
  const std::string inbox = auditorInbox(from), src = joinPath(inbox, name), dir = joinPath(inbox, sub);
  const double at = now(); const std::string stamp = auditorFileStamp(at, sm.clock->localOffsetMs(at));
  sm.files->makeDirs(dir);
  std::string dst = joinPath(dir, stamp + " " + name);
  for (int k = 2; sm.files->stat(dst).exists; k++) dst = joinPath(dir, stamp + " (" + std::to_string(k) + ") " + name);
  bool ok = false;
  if (!note.empty()) { std::string raw; ok = sm.files->read(src, raw) && sm.files->write(dst, note + "\n\n" + raw) && sm.files->remove(src); }
  else ok = sm.files->rename(src, dst);
  if (!ok) { logEvent("auditor", "could not move " + src + " to " + sub); return std::string(); }
  return dst;
}
// one line in <inbox>/log.md per delivery or refusal: the back-and-forth kept on file
void D::logAuditorFile(const std::string& from, int n, const std::string& name, const std::string& outcome) {
  const double at = now(); const std::string file = joinPath(auditorInbox(from), "log.md");
  std::string cur; sm.files->read(file, cur);
  if (!sm.files->write(file, cur + auditorLogLine(pauseLocalStamp(at, sm.clock->localOffsetMs(at)), n, name, outcome) + "\n")) logEvent("auditor", "could not write " + file);
}
void D::refuseAuditorFile(const std::string& from, const std::string& name, const std::string& why) {
  const double at = now(); const Auditors::Aud* a = auditors.auditor(from); const int n = auditorToIndex(name);
  const std::string who = a ? a->string : from;
  const std::string note = auditorRefusedNote(pauseLocalStamp(at, sm.clock->localOffsetMs(at)), who, n, why);
  if (!moveAuditorFile(from, name, "refused", note).empty()) {
    logEvent("auditor", id8(from) + ": " + name + " refused (" + (why.empty() ? "no child " + std::to_string(n) : why) + ")");
    logAuditorFile(from, n, name, "refused: " + (why.empty() ? who + " has no child " + std::to_string(n) : why));
  }
}
void D::drainAuditorInboxes(double at) {
  std::vector<std::pair<std::string, std::string>> list; for (const auto& kv : auditors.a) list.push_back({ kv.first, kv.second.string });
  for (const auto& aud : list) {
    const std::string& aid = aud.first; const std::string inbox = auditorInbox(aid);
    if (!auditors.isAuditor(aid)) continue;
    std::vector<int> kids; for (const auto& c : auditors.children(aid)) kids.push_back(c.second);
    const AuditorInboxPlan plan = auditorInboxPlan(sm.files->list(inbox), kids, deliveries.pendingFiles(aid));
    std::vector<std::pair<std::string, int>> all = plan.refuse; all.insert(all.end(), plan.take.begin(), plan.take.end());
    for (const auto& f : all) {
      const std::string file = joinPath(inbox, f.first);
      const FileStat st = sm.files->stat(file);
      if (!st.exists || st.isDir) continue;
      const double age = at - st.mtimeMs;
      if (age < AUDITOR_SETTLE_MS) continue;                       // still being written
      const std::string child = auditors.childAt(aid, f.second);
      if (child.empty()) { refuseAuditorFile(aid, f.first); continue; }
      if (st.size == 0) { if (age >= AUDITOR_EMPTY_MAX_MS) refuseAuditorFile(aid, f.first, "an empty file"); continue; }
      if (st.size > AUDITOR_TEXT_MAX * 4) { refuseAuditorFile(aid, f.first, "over " + std::to_string(AUDITOR_TEXT_MAX) + " characters"); continue; }
      std::string raw; if (!sm.files->read(file, raw)) continue;
      std::string first = auditorPromptText(raw); first = first.substr(0, first.find('\n')); if (first.size() > 120) first.resize(120);
      const bool hold = !auditorAutoSendOn(settings);
      Deliveries::Item it; it.kind = "file"; it.target = child; it.from = aid; it.fromName = aud.second; it.n = f.second; it.name = f.first; it.file = file; it.firstLine = first; it.urgent = auditorIsNow(f.first);
      deliveries.add(it, hold, at);
      logEvent("auditor", id8(aid) + ": " + f.first + " for " + auditors.nameOf(child) + (it.urgent ? " (URGENT: mid-turn)" : "") + (hold ? " (waits for Send)" : ""));
      pushMetaSoon();
    }
  }
}
void D::auditorTick() {
  const double at = now();
  if (restarting || restoring(at) || (auditors.a.empty() && deliveries.items.empty())) return;
  drainAuditorInboxes(at);
  bool any = false; for (const auto& i : deliveries.items) if (i.state == "queued") any = true;
  if (!any) return;
  // a connection's message for a BUSY Codex tile, Codex's own queue switched on (row 3.9, release 41): handed to `codex
  // queue` now instead of waiting for its idle prompt; refused, it is typed there as ever
  if (codexQueueOn()) {
    std::vector<std::string> ids;
    for (const auto& i : deliveries.items) if (i.state == "queued" && i.kind == "link" && !i.noQueue) { const Tile* t = tileById(i.target); if (t && t->s.kind == "codex") ids.push_back(i.id); }
    for (const std::string& itemId : ids) {
      Deliveries::Item* it = deliveries.get(itemId); Tile* t = it ? tileById(it->target) : nullptr;
      if (!it || !t) continue;
      it->state = "sending";
      const bool took = codexQueue(*t, it->text, "a connection's message", [this, itemId](bool ok, const std::string&) {
        Deliveries::Item* x = deliveries.get(itemId); if (!x || x->state != "sending") return;
        if (ok) { deliveries.last[x->target] = now(); logEvent("link", x->name + ": " + (x->fromName.empty() ? std::string("a message") : x->fromName) + " handed to Codex's own queue"); deliveries.remove(itemId); }
        else { x->state = "queued"; x->noQueue = true; }
        pushMeta();
      });
      if (!took) { if (Deliveries::Item* x = deliveries.get(itemId)) x->state = "queued"; }
    }
  }
  const session::LiveMap live = readLive();
  std::vector<Deliveries::View> views;
  for (auto& t : tiles) {
    Deliveries::View v; v.id = t->s.id; v.running = !!t->pty && !t->s.asleep; v.asleep = t->s.asleep && !t->s.waking; v.paused = pauses.has(t->s.id);
    const session::LiveRecord* l = t->s.sessionId ? live.get(*t->s.sessionId) : nullptr;
    v.statusAt = l ? l->statusUpdatedAt : 0;
    const bool free = !pauses.talking(t->s.id) && restoreRefresh.settled(t->s.id);
    v.ready = readyAfterStart(*t, live) && free;
    v.live = !!t->pty && l && l->alive && l->statusUpdatedAt > t->s.startedAt && free;   // up after its start, idle or not (an urgent file)
    // how long a Claude session has been busy without a stop (auditors.hpp LINK_MID_TURN_MS: a connection's message then goes in mid-turn)
    if (t->s.kind == "claude" && t->pty && !t->s.asleep && t->s.lastStatus && *t->s.lastStatus == "busy" && t->s.busySince > 0 && free) v.busyFor = std::max(0.0, at - t->s.busySince);
    // a Gemini tile: idle at its prompt by agy's statusLine and its screen; up = a status written since this start
    // (asleep since release 41: woken for what waits for it, as a Claude tile is)
    if (t->s.kind == "agy") { const agy::Status* a = agyLive(*t); v.running = !!t->pty; v.asleep = t->s.asleep && !t->s.waking; v.statusAt = a ? a->at : 0; v.ready = agyAtPrompt(*t) && free; v.live = !!a && free; }
    // a Codex tile (release 41): idle at its prompt by its session file, no question of its own open (another session's
    // message would read as the answer), never at its approval prompt; up = idle or in a turn (an urgent file: Esc first)
    if (t->s.kind == "codex") {
      const codex::View* cv = t->codexHasView ? &t->codexView : nullptr;
      const std::string turn = codex::shownTurn(codexTurn(*t), cv);
      // (statusAt: its newest turn's start or end - a turn begun after the typing says it took it, as a Claude record does)
      v.running = !!t->pty; v.asleep = t->s.asleep && !t->s.waking; v.statusAt = cv ? std::max(cv->turnAt, cv->doneAt) : 0;
      v.ready = turn == "idle" && free; v.live = (turn == "idle" || turn == "busy") && !t->codexApproval && free;
    }
    // a Grok tile (release 41): typed into only at its idle prompt - never mid-turn, so "up" is the same as idle (no Esc:
    // it does not stop a Grok turn, and keys mid-turn can meet a permission card)
    if (t->s.kind == "grok") {
      const std::string turn = grokTurn(*t);
      v.running = !!t->pty; v.asleep = t->s.asleep && !t->s.waking; v.statusAt = t->grokHasView ? std::max(t->grokView.turnAt, t->grokView.doneAt) : 0;
      v.ready = turn == "idle" && free; v.live = v.ready;
    }
    // a message of its own still on its way through Codex's queue: nothing else is typed into it meanwhile (the order holds)
    for (const auto& i : deliveries.items) if (i.state == "sending" && i.target == t->s.id) v.running = false;
    // ...nor while it is being moved to another account (it waits for its start there)
    if (beingMoved(*t)) { v.running = false; v.asleep = false; }
    views.push_back(v);
  }
  std::vector<std::string> wake;
  const std::vector<Deliveries::Item> type = deliveries.step(views, at, wake);
  for (const std::string& id : wake) wakeTile(id, "auditor");
  for (const Deliveries::Item& it : type) {
    Tile* t = tileById(it.target);
    if (!t) continue;
    const std::string who = t->s.userTitle ? *t->s.userTitle : id8(it.target);
    std::string text = it.text;
    if (it.kind == "file") {
      std::string raw;
      if (!sm.files->read(it.file, raw)) { logEvent("auditor", it.name + " for " + who + ": the file is gone, nothing typed"); deliveries.remove(it.id); logAuditorFile(it.from, it.n, it.name, "refused: the file was gone when it was due, nothing typed"); continue; }
      text = auditorPromptText(raw);
      if (text.empty()) { deliveries.remove(it.id); refuseAuditorFile(it.from, it.name, "an empty file"); continue; }
      if (text.size() > AUDITOR_TEXT_MAX) { deliveries.remove(it.id); refuseAuditorFile(it.from, it.name, "over " + std::to_string(AUDITOR_TEXT_MAX) + " characters"); continue; }
      if (Deliveries::Item* kept = deliveries.get(it.id)) { std::string first = text.substr(0, text.find('\n')); if (first.size() > 120) first.resize(120); kept->firstLine = first; }
      const std::string sent = moveAuditorFile(it.from, it.name, "sent", std::string());
      logEvent("auditor", it.name + " from " + it.fromName + " typed into " + who + (it.esc ? " mid-turn (Esc)" : "") + (sent.empty() ? std::string() : " (" + sent + ")"));
      logAuditorFile(it.from, it.n, it.name, it.esc ? "delivered mid-turn (Esc)" : "delivered");
    } else if (it.kind == "link") logEvent("link", it.name + ": " + (it.fromName.empty() ? std::string("a message") : it.fromName) + " typed into " + who
      + (it.midTurn > 0 ? " between two of its steps (it has worked " + std::to_string((long long)(it.midTurn / 60000)) + " min without ending its turn)" : std::string()));
    else logEvent("auditor", (it.kind == "auditor" ? std::string("the ") + (auditors.role(it.target) == "qb" ? "QB" : auditors.role(it.target) == "chat" ? "CHAT" : "AUDITOR") + " prompt" : std::string("a CHILD line")) + " typed into " + who);
    typePrompt(it.target, text, it.esc);
  }
  if (!type.empty()) pushMeta();
}

// ---------------------------------------------------------------- a Claude session started inside a shell tile (lib/shellhost.js + main.js scanShellHosted)
void D::scanShellHosted() {
  bool anyShell = false, anyInShell = false;
  for (const auto& t : tiles) { if (t->s.kind == "shell" && t->pty && t->pid) anyShell = true; if (t->inShell) anyInShell = true; }
  if (!anyShell && !anyInShell) return;
  const session::LiveMap live = readLive();
  // a /clear inside a shell-hosted session is a move, not the session ending (followTiles before leftShell)
  if (followTiles(live)) pushMeta();
  // leftShell: a tile that took on a session in its shell and no longer runs it is a shell again
  for (auto& tp : tiles) {
    Tile& t = *tp;
    if (!t.inShell || !t.pty) continue;
    const session::LiveRecord* l = t.s.sessionId ? live.get(*t.s.sessionId) : nullptr;
    if (l && l->alive && t.s.account && l->account == *t.s.account) continue;
    t.s.kind = "shell"; t.s.account.reset(); t.s.sessionId.reset(); t.inShell = false; t.tail.reset(); t.s.knownTitle.reset(); t.s.lastStatus.reset(); t.s.browser.reset(); t.s.model.reset(); t.s.effort.reset(); t.s.modelPending = false;
    t.claudeBound = false; t.claudePid = 0; t.claudeProcStart = json(); t.followRefused.reset();
    saveState(); pushMeta();
  }
  auto runningShells = [this] { std::vector<Tile*> v; for (auto& t : tiles) if (t->s.kind == "shell" && t->pty && t->pid) v.push_back(t.get()); return v; };
  std::vector<Tile*> shells = runningShells();
  if (shells.empty()) return;
  std::set<std::string> hosted;
  for (const auto& t : tiles) if (t->s.sessionId && !t->s.sessionId->empty()) hosted.insert(*t->s.sessionId);
  double since = shells[0]->s.startedAt; for (Tile* t : shells) since = std::min(since, t->s.startedAt);
  struct Cand { std::string sessionId, key; const session::LiveRecord* live; uint32_t pid; };
  std::vector<Cand> cands;
  for (const auto& kv : live.entries()) {
    const session::LiveRecord& l = kv.second;
    if (!l.alive || hosted.count(kv.first)) continue;
    if (js::truthy(l.kind) && l.kind != "interactive") continue;
    if (l.startedAt != 0 && l.startedAt < since - 5000) continue;
    const std::string key = js::toString(l.pid) + ":" + (js::truthy(l.procStart) ? js::toString(l.procStart) : std::string());
    if (shellHostSeen.count(key)) continue;
    cands.push_back({ kv.first, key, &l, l.pid.is_number() ? (uint32_t)l.pid.get<double>() : 0 });
  }
  if (cands.empty()) return;
  std::map<uint32_t, uint32_t> parents;
  if (!sm.procs->parents(parents) || parents.empty()) return;        // the snapshot failed: try again next tick
  auto place = [this](Tile* t, const Cand& c) {
    if (!t || t->s.kind != "shell") return;
    for (const auto& x : tiles) if (x->s.sessionId && *x->s.sessionId == c.sessionId) return;
    // shellTookSession: the tile takes the session on in place; the running process is left alone
    t->s.kind = "claude"; t->s.account = c.live->account; t->s.sessionId = c.sessionId;
    if (js::truthy(c.live->cwd)) t->s.cwd = js::toString(c.live->cwd);
    t->inShell = true; t->tail.reset(); t->s.knownTitle.reset(); t->s.lastStatus.reset(); t->s.lastStoppedInit = false; t->s.browser.reset(); t->s.model.reset(); t->s.effort.reset(); t->s.modelPending = false; t->trust.reset();
    t->direct = false; t->claudeBound = true; t->claudePid = c.live->pid.is_number() ? c.live->pid.get<double>() : 0; t->claudeProcStart = c.live->procStart; t->followRefused.reset();
    saveState(); pushMeta();
  };
  std::vector<Cand> unplaced;
  for (const Cand& c : cands) {
    if (!c.pid || parents.find(c.pid) == parents.end()) continue;    // gone, or too new for the snapshot
    // ownerOf: walk up from the session's pid until a shell tile's pty pid turns up
    Tile* owner = nullptr;
    uint32_t p = parents[c.pid];
    for (int i = 0; i < 12 && p; i++) {
      for (Tile* t : shells) if (t->pid == p) owner = t;
      if (owner) break;
      const auto nx = parents.find(p);
      if (nx == parents.end() || nx->second == p) break;
      p = nx->second;
    }
    if (owner) { shellHostSeen.insert(c.key); place(owner, c); } else unplaced.push_back(c);
  }
  shells = runningShells();
  if (unplaced.empty() || shells.empty()) { for (const Cand& c : unplaced) shellHostSeen.insert(c.key); return; }
  // The walk found no tile: the session runs in some other window, or its chain broke on the way up
  // (`usw --start`). The console it is attached to says which.
  std::vector<uint32_t> ask; for (const Cand& c : unplaced) ask.push_back(c.pid); for (Tile* t : shells) ask.push_back(t->pid);
  std::map<uint32_t, int64_t> hosts;
  if (!sm.procs->consoleHosts(ask, hosts) || hosts.empty()) {        // could not ask: try again next tick, three times at most
    for (const Cand& c : unplaced) { const int n = ++shellConsoleFails[c.key]; if (n >= 3) { shellHostSeen.insert(c.key); shellConsoleFails.erase(c.key); } }
    return;
  }
  for (const Cand& c : unplaced) {
    shellHostSeen.insert(c.key);
    const auto h = hosts.find(c.pid);
    if (h == hosts.end() || !(h->second > 0)) continue;
    Tile* one = nullptr; int n = 0;
    for (Tile* t : runningShells()) { const auto th = hosts.find(t->pid); if (t->pid != c.pid && th != hosts.end() && th->second == h->second) { one = t; n++; } }
    if (n == 1) place(one, c);
  }
}

// ---------------------------------------------------------------- a tile's own model and effort (main.js setTileModel; tilemodel.hpp)
// The menu, the phone and the session's own request all end here. The fields are stored and saved at once; the tile restarts (the
// same session resumed with --model / --effort) at its next idle, never mid-turn, so a busy tile is marked `modelPending`.
// Nothing here touches any account's settings.json: the flags are the session's only.
void D::tileModelTick() {
  if (restarting || restoring(now())) return;
  std::vector<std::string> pending;
  for (auto& t : tiles) if (t->s.modelPending) pending.push_back(t->s.id);
  if (pending.empty()) { if (tileModelTimer) { clearTimer(tileModelTimer); tileModelTimer = 0; } return; }
  const double at = now();
  const session::LiveMap live = readLive();
  json views = json::array();
  for (auto& t : tiles) {
    const int bg = (t->pty && t->s.kind == "claude" && t->tail) ? (tailUnread(*t) ? 1 : (int)t->tail->background(t->s.startedAt, at).size()) : 0;   // unread: not known yet
    // a Gemini tile is ready when agy is idle at its prompt (its statusLine and its screen: agyAtPrompt)
    // ...a Codex or Grok tile when its turn is idle (its files say so; release 41)
    const bool ready = t->s.kind == "agy" ? agyAtPrompt(*t) : t->s.kind == "codex" ? codexTurn(*t) == "idle" : t->s.kind == "grok" ? grokTurn(*t) == "idle" : readyAfterStart(*t, live);
    views.push_back({ { "id", t->s.id }, { "kind", t->s.kind }, { "asleep", t->s.asleep }, { "running", !!t->pty }, { "ready", ready },
      { "talking", pauses.talking(t->s.id) }, { "background", bg }, { "lastKeyAt", numJ(t->s.lastKeyAt) } });
  }
  const json r = tileModelStep(pending, views, at);
  for (const json& id : r["drop"]) { Tile* t = tileById(id.get<std::string>()); if (t) t->s.modelPending = false; }
  for (const json& jid : r["refresh"]) {
    const std::string id = jid.get<std::string>();
    Tile* t = tileById(id); if (!t) continue;
    t->s.modelPending = false;
    logEvent("tile-model", "restarting " + id8(id) + " with " + (t->s.model ? *t->s.model : std::string("the default model")) + " / " + (t->s.effort ? *t->s.effort : std::string("the default effort")));
    refreshTile(id, json(), [] {});
  }
  if (!r["drop"].empty() || !r["refresh"].empty()) pushMeta();
}
// change: { model?, effort?, default? } (a key present = set it; null / "default" = back to the account's)
json D::setTileModel(const std::string& id, const json& change, std::string& why) {
  Tile* t = tileById(id);
  if (!t) { why = "no such tile"; return json(); }
  if (t->s.kind != "claude" && t->s.kind != "agy" && t->s.kind != "codex" && t->s.kind != "grok") { why = "only a Claude, Gemini, Codex or Grok tile has a model"; return json(); }
  // a Gemini tile's own remote control rides with its model: `remoteControl` true / false / null (= as Settings), the same
  // restart at its next idle (agy.hpp planRemote; 2026-12-11). The result names it only when the change did.
  const bool rcAsked = change.is_object() && change.contains("remoteControl");
  agy::RemotePlan rc;
  if (rcAsked) {
    if (t->s.kind != "agy") { why = "only a Gemini tile has remote control"; return json(); }
    rc = agy::planRemote(t->agyRemote, change["remoteControl"]);
    if (!rc.ok) { why = rc.error; return json(); }
  }
  json rest = change; if (rcAsked) rest.erase("remoteControl");
  // (Gemini, Codex, Grok: agentmodel.hpp - the program's own model names and efforts; release 41)
  const json p = t->s.kind != "claude" ? agentmodel::plan(t->s.kind, t->s.model ? *t->s.model : std::string(), t->s.effort ? *t->s.effort : std::string(), rest)
    : tileModelPlan(t->s.model ? *t->s.model : std::string(), t->s.effort ? *t->s.effort : std::string(), rest, &models);
  if (!js::truthy(js::get(p, "ok"))) { why = js::str(js::get(p, "error")); return json(); }
  const std::string m = js::str(js::get(p, "model")), e = js::str(js::get(p, "effort"));
  auto withRc = [&](json r) { if (rcAsked) r["remoteControl"] = rc.own ? json(*rc.own) : json(); return r; };
  if (!js::truthy(js::get(p, "changed")) && !(rcAsked && rc.changed)) return withRc({ { "ok", true }, { "model", optJ(m.empty() ? std::nullopt : std::optional<std::string>(m)) }, { "effort", optJ(e.empty() ? std::nullopt : std::optional<std::string>(e)) }, { "applies", "no change" } });
  if (m.empty()) t->s.model.reset(); else t->s.model = m;
  if (e.empty()) t->s.effort.reset(); else t->s.effort = e;
  if (rcAsked) t->agyRemote = rc.own;
  saveState();
  std::string applies = "when this tile next starts";
  if (!t->s.asleep) {
    t->s.modelPending = true;
    applies = t->pty ? "at the next idle (never mid-turn)" : "now";
    if (!tileModelTimer) tileModelTimer = setTimer(2000, [this] { tileModelTick(); }, 2000);
    tileModelTick();
  }
  pushMeta();
  return withRc({ { "ok", true }, { "model", optJ(m.empty() ? std::nullopt : std::optional<std::string>(m)) }, { "effort", optJ(e.empty() ? std::nullopt : std::optional<std::string>(e)) },
    { "applies", applies }, { "note", "takes effect after a restart of this tile; the first answer re-reads its context" } });
}
// the session's own request (bin/deck-tile-model): the tile named by its CLAUDE_DECK_TILE
json D::applyTileModelRequest(const json& req) {
  Tile* t = tileById(js::str(js::get(req, "tile")));
  if (!t) return { { "ok", false }, { "error", "this deck has no such tile" } };
  if (t->s.kind != "claude") return { { "ok", false }, { "error", "only a Claude tile has a model and effort" } };
  noteReal("changed a tile's model or effort");
  std::string why;
  const std::string tid = t->s.id;
  json r = setTileModel(tid, js::get(req, "change"), why);
  if (!why.empty()) return { { "ok", false }, { "error", why } };
  r["tileId"] = tid;
  return r;
}
void D::startTileModelInbox() {
  if (down) return;
  tileModelInbox.reset(new TileModelInbox(*sm.files, *sm.clock, joinPath(stateDir, kTileModelDir), [this](const json& req) { return applyTileModelRequest(req); },
    [this]() -> const ModelList* { return &models; }));
  tileModelInbox->start();
  setTimer(kTileModelPollMs, [this] { tileModelInboxTick(); }, kTileModelPollMs);
}
// Empty nearly always (a session asks for its own model a few times a day): the folder is listed beside the main thread,
// and only a request found there brings a drain here (deskInboxTick's pattern; 2026-12-17).
void D::tileModelInboxTick() {
  if (!tileModelInbox || tileModelLookOut) return;
  const std::shared_ptr<bool> any = std::make_shared<bool>(false);
  Files* files = sm.files;
  const std::string dir = joinPath(stateDir, kTileModelDir);
  const double asked = now();
  tileModelLookOut = lookBeside([files, dir, any] { for (const std::string& n : files->list(dir)) if (isRequestFileName(n)) { *any = true; break; } },
    [this, any, asked](bool ran) { tileModelLookOut = false; slowLookSaid("the tile-model inbox", asked); if (ran && *any && tileModelInbox && !down) tileModelInbox->drain(); });
  if (!tileModelLookOut) tileModelInbox->drain();
}

// ---------------------------------------------------------------- connected sessions (2026-12-03; links.hpp, main.js)
// Two Claude tiles joined by a LINK: each told who the other is and how to message it. What the deck carries goes in
// through the deliveries (at the target's next turn, woken if asleep, never mid-turn) and starts with the link's tag and
// its sender. A session proves its tile with its start's key (CLAUDE_DECK_TILE_KEY).
void D::loadLinks(const std::set<std::string>& back) {
  json list = json::array();
  { std::string text; if (sm.files->read(joinPath(stateDir, kLinksFile), text)) { if (text.compare(0, 3, "\xEF\xBB\xBF") == 0) text.erase(0, 3); const json j = json::parse(text, nullptr, false); if (!j.is_discarded()) list = j; } }
  links = Links(list);
  const std::vector<json> gone = links.keepTiles([&](const std::string& id) { return back.count(id) > 0; });
  if (!gone.empty()) { logEvent("link", std::to_string(gone.size()) + " link(s) ended with tiles that did not come back"); saveLinks(); }
}
void D::saveLinks() { if (!sm.files->writeAtomic(joinPath(stateDir, kLinksFile), links.toJSON().dump(2))) logEvent("link", "save failed"); }
void D::startLinksInbox() {
  if (down) return;
  linksInbox.reset(new LinksInbox(*sm.files, *sm.clock, joinPath(stateDir, kLinksDir), [this](const json& raw) { return handleLinkRequest(raw); }));
  agentLinkInboxes.clear();
  linksInbox->start();
  setTimer(kLinksPollMs, [this] { linksInboxTick(); }, kLinksPollMs);
}
// The inbox is empty nearly always: its folder is listed beside the main thread, and only a request found there
// brings a drain here (which lists again, takes each request by renaming it, and answers).
// Since release 41 the same for each running Codex or Grok tile's own folder (<start folder>/.flight-deck/links): one
// inbox a folder (two tiles in one folder share it: a request names its tile and proves it with its key), its log kept
// in the deck's own links folder. A folder no running Codex or Grok tile has any more is forgotten.
void D::linksInboxTick() {
  if (!linksInbox || linksLookOut) return;
  std::vector<std::string> dirs = { linksInbox->dir() };
  std::set<std::string> want;
  for (const auto& t : tiles) if ((t->s.kind == "codex" || t->s.kind == "grok") && t->pty) want.insert(agentLinksDir(*t));
  for (auto it = agentLinkInboxes.begin(); it != agentLinkInboxes.end();) { if (!want.count(it->first)) it = agentLinkInboxes.erase(it); else ++it; }
  for (const std::string& d : want) {
    if (!agentLinkInboxes.count(d)) agentLinkInboxes[d].reset(new LinksInbox(*sm.files, *sm.clock, d, [this](const json& raw) { return handleLinkRequest(raw); }, linksInbox->dir()));
    dirs.push_back(d);
  }
  const auto drainDir = [this](const std::string& d) {
    if (linksInbox && d == linksInbox->dir()) { linksInbox->drain(); return; }
    auto it = agentLinkInboxes.find(d); if (it != agentLinkInboxes.end() && it->second) it->second->drain();
  };
  const std::shared_ptr<std::vector<bool>> found = std::make_shared<std::vector<bool>>(dirs.size(), false);
  Files* files = sm.files;
  const double asked = now();
  linksLookOut = lookBeside([files, dirs, found] { for (size_t i = 0; i < dirs.size(); i++) for (const std::string& n : files->list(dirs[i])) if (linkRequestName(n, nullptr)) { (*found)[i] = true; break; } },
    [this, dirs, found, asked, drainDir](bool ran) { linksLookOut = false; slowLookSaid("the links inbox", asked); if (!ran || down) return; for (size_t i = 0; i < dirs.size(); i++) if ((*found)[i]) drainDir(dirs[i]); });
  if (!linksLookOut) for (const std::string& d : dirs) drainDir(d);
}
// what a session is told about a tile (links.hpp "a party"); the key is only for checking a request
json D::linkParty(const Tile& t, const session::LiveMap& live) {
  const session::LiveRecord* l = t.s.sessionId ? live.get(*t.s.sessionId) : nullptr;
  std::string title = t.s.userTitle ? *t.s.userTitle : js::str(js::get(t.meta, "title"));
  if (title.empty() && t.s.knownTitle) title = *t.s.knownTitle;
  if (title.empty() && l && js::truthy(l->name)) title = js::toString(l->name);
  return { { "id", t.s.id }, { "kind", t.s.kind }, { "title", title.empty() ? json() : json(title) }, { "account", t.s.account ? json(*t.s.account) : json() },
    { "cwd", t.s.cwd.empty() ? json() : json(t.s.cwd) },
    // a Gemini tile: its agy conversation; a Codex or Grok tile: its session (release 41)
    { "sessionId", t.s.sessionId ? json(*t.s.sessionId) : agentKind(t.s.kind) && !pauseSidOf(t).empty() ? json(pauseSidOf(t)) : json() },
    { "name", l && js::truthy(l->name) ? l->name : json() }, { "messaging", l ? l->messaging : false }, { "key", t.linkKey.empty() ? json() : json(t.linkKey) } };
}
void D::queueLink(const std::string& target, const std::string& text, const std::string& link, const std::string& what) {
  Deliveries::Item it; it.kind = "link"; it.target = target; it.text = text; it.name = link; it.fromName = what;
  deliveries.add(it, false, now());
}
// a Claude session, or a running Gemini (agy) tile (2026-12-08; its conversation id may not exist yet), or a Codex or Grok
// tile (release 41, row 3.5: the deck's own channel types into it at its next idle, as into a Gemini tile). A sleeping
// one is woken for what is typed into it.
static bool linkable(const Tile* t) { return t && !t->s.exited && ((t->s.kind == "claude" && t->s.sessionId) || ((t->s.kind == "agy" || t->s.kind == "codex" || t->s.kind == "grok") && (t->pty || t->s.asleep))); }
static const std::vector<std::string> kLinkKinds = { "claude", "agy", "codex", "grok" };
std::string D::agentLinksDir(const Tile& t) const { return joinPath(joinPath(sm.env->resolvePath(t.s.cwd), ".flight-deck"), "links"); }
// the folder bin/deck-link writes a Codex or Grok tile's requests into, and a .gitignore of `*` beside it that keeps the
// folder out of the repository the session works in (as its pause folder's: codexPauseFolder). deck-link makes the
// folder itself when it is missing; what cannot be made is said in the log
void D::agentLinksFolder(const Tile& t) {
  if (t.s.kind != "codex" && t.s.kind != "grok") return;
  const std::string dir = agentLinksDir(t), ignore = joinPath(dirName(dir), ".gitignore");
  if (!sm.files->makeDirs(dir) && !sm.files->isDir(dir)) { logEvent("link", id8(t.s.id) + " (" + t.s.kind + "): its links folder could not be made: " + dir); return; }
  if (!sm.files->isFile(ignore) && !sm.files->write(ignore, "*\n")) logEvent("link", id8(t.s.id) + " (" + t.s.kind + "): " + ignore + " could not be written");
}
std::string D::deckLinkCommand() const { return "node \"" + joinPath(joinPath(joinPath(home, ".local"), "bin"), "deck-link") + "\""; }
json D::connectTiles(const std::string& aId, const std::string& bId, const json& purpose, const std::string& byIn, std::string& why) {
  Tile* a = tileById(aId); Tile* b = tileById(bId);
  if (!linkable(a) || !linkable(b)) { why = "only two running Claude, Gemini, Codex or Grok sessions can be connected"; return json(); }
  if (a == b) { why = "a session cannot be connected to itself"; return json(); }
  // an account rule hides links from one of the two accounts (deck_rules.cpp): said with the rule, whoever asked
  for (const Tile* t : { a, b }) { const std::string no = featureRefusal(*t, "links"); if (!no.empty()) { why = "links are hidden from " + id8(t->s.id) + ": " + no; return json(); } }
  const session::LiveMap live = readLive();
  const json pa = linkParty(*a, live), pb = linkParty(*b, live);
  const std::string by = byIn != "user" && (byIn == a->s.id || byIn == b->s.id) ? byIn : std::string("user");
  json r;
  try { r = links.open(a->s.id, b->s.id, linkChannelOf(pa, pb), by, purpose.is_string() ? purpose : json(""), now(), *sm.random); }
  catch (const std::exception& e) { why = e.what(); return json(); }
  if (!r["fresh"].get<bool>()) return r;
  // each side's id as it is NOW is the one it is named by for the life of this link (links.hpp `name`)
  { const std::string lid = js::str(r["link"]["id"]); links.name(lid, a->s.id, linkWho(json::object(), pa)); links.name(lid, b->s.id, linkWho(json::object(), pb)); if (const json* now_ = links.get(lid)) r["link"] = *now_; }
  const json& l = r["link"];
  const json opener = by == "user" ? json() : (by == a->s.id ? pa : pb);
  // a Codex or Grok side: its links folder made now, and its CONNECTED message names the command whole (Grok has no
  // skill; Codex's skill says the same)
  agentLinksFolder(*a); agentLinksFolder(*b);
  const auto cmdFor = [this](const Tile& t) { return t.s.kind == "codex" || t.s.kind == "grok" ? deckLinkCommand() : std::string(); };
  queueLink(a->s.id, linkConnectText(l, pa, pb, opener, cmdFor(*a)), js::str(l["id"]), "the CONNECTED message");
  queueLink(b->s.id, linkConnectText(l, pb, pa, opener, cmdFor(*b)), js::str(l["id"]), "the CONNECTED message");
  logEvent("link", js::str(l["id"]) + ": " + id8(a->s.id) + " <-> " + id8(b->s.id) + " (" + js::str(l["channel"]) + "; opened by " + (by == "user" ? std::string("the user") : "the session in " + id8(by)) + ")");
  saveLinks(); pushMeta(); auditorTick();
  return r;
}
// how: "user" (the deck's Disconnect: both sides told) | "session" (byTile closed it: the other side told)
bool D::disconnectLink(const std::string& id, const std::string& how, const std::string& byTile, std::string& why) {
  const json l = links.close(id);
  if (l.is_null()) { why = "no such connection"; return false; }
  const session::LiveMap live = readLive();
  for (const std::string& side : { js::str(l["a"]), js::str(l["b"]) }) {
    if (how == "session" && side == byTile) continue;          // the session that closed it has its answer
    const Tile* t = tileById(side); const Tile* o = tileById(side == js::str(l["a"]) ? js::str(l["b"]) : js::str(l["a"]));
    if (t && o) queueLink(side, linkClosedText(l, linkParty(*o, live), how == "session" ? "session" : "user"), id, "the CLOSED message");
  }
  logEvent("link", id + ": closed (" + (how == "session" ? "by the session in " + id8(byTile) : std::string("by the user")) + ")");
  saveLinks(); pushMeta(); auditorTick();
  return true;
}
// a tile closing: its links end, each other side is told; nothing still waits to be typed into it
void D::endLinksOf(const std::string& id) {
  deliveries.drop([&](const Deliveries::Item& i) { return i.kind == "link" && i.target == id; });
  const std::vector<json> out = links.forTile(id);
  if (out.empty()) return;
  const Tile* t = tileById(id);
  const session::LiveMap live = readLive();
  const json gone = t ? linkParty(*t, live) : json{ { "id", id }, { "kind", "claude" } };
  links.dropTile(id);
  for (const json& l : out) { const std::string o = js::str(l["a"]) == id ? js::str(l["b"]) : js::str(l["a"]); if (tileById(o)) queueLink(o, linkClosedText(l, gone, "gone"), js::str(l["id"]), "the CLOSED message"); }
  saveLinks();
}
// a request from bin/deck-link (links.hpp LinksInbox) -> { ok, note } | { ok: false, error }
json D::handleLinkRequest(const json& raw) {
  const session::LiveMap live = readLive();
  json parties = json::array();
  for (const auto& t : tiles) if (t->s.kind == "claude" || agentKind(t->s.kind)) parties.push_back(linkParty(*t, live));
  if (js::get(raw, "op").is_string() && js::str(js::get(raw, "op")).rfind("ctl.", 0) == 0) return handleCtlRequest(raw, parties);   // bin/deck-ctl
  if (js::get(raw, "op").is_string() && js::str(js::get(raw, "op")).rfind("board.", 0) == 0) return handleBoardRequest(raw, parties);   // bin/deck-board
  const json c = linkCheckRequest(raw, parties, links, js::get(settings, "sessionsMayConnect") != json(false), now(), kLinkKinds);
  if (!js::truthy(js::get(c, "ok"))) return c;
  const std::string op = js::str(c["op"]), fromId = js::str(c["from"]["id"]);
  if (op == "send") {
    const Tile* to = tileById(js::str(c["to"]));
    if (!to) return { { "ok", false }, { "error", "the other session is gone" } };
    queueLink(to->s.id, linkMessageText(c["link"], c["from"], c["text"]), js::str(c["link"]["id"]), "a message from " + id8(fromId));
    pushMeta(); auditorTick();
    const std::string title = js::str(linkParty(*to, live)["title"]);
    return { { "ok", true }, { "note", "queued on link " + js::str(c["link"]["id"]) + ": the deck types it into \"" + (title.empty() ? std::string("the other session") : title) + "\" at its next turn" + (to->s.asleep ? " (it is asleep: the deck wakes it first)" : "") } };
  }
  if (op == "close") { std::string why; disconnectLink(js::str(c["link"]["id"]), "session", fromId, why); return { { "ok", true }, { "note", "link " + js::str(c["link"]["id"]) + " closed; the other session is told" } }; }
  if (op == "list") return { { "ok", true }, { "note", linkListText(links.forTile(fromId), fromId, [&](const std::string& id) { const Tile* t = tileById(id); return t ? linkParty(*t, live) : json(); }) } };
  std::string why;
  const json r = connectTiles(fromId, js::str(c["to"]), c["why"], fromId, why);
  if (!why.empty()) return { { "ok", false }, { "error", why } };
  if (!r["fresh"].get<bool>()) return { { "ok", true }, { "note", "already connected: link " + js::str(r["link"]["id"]) + " (deck-link list)" } };
  return { { "ok", true }, { "note", "connected: link " + js::str(r["link"]["id"]) + ". Each of you gets the CONNECTED message (who, how, the rules) at its next turn; yours comes when this turn ends." } };
}
// ---- THE NOTE "THINK ABOUT COMPACTING" (2026-12-23, ask page r59, of a session that worked a whole night in one
// turn and was compacted three times by Claude Code itself at 967,000 tokens, never at a point of its own choosing: "is
// there a way to have it send them something like 'think about compacting' after 400 and then it can do that when it's
// convenient for the session? thats the best; using the compaction setup we set up, with the session choosing when").
// settings.compactNudgeK (Settings > Tiles, in thousands of tokens; 0 or no key = never). A Claude tile (a Gemini or Codex
// tile too since 0.9.11: its own figure and its own words, compactNudgeTick) whose context -
// the input side of its newest answer, what the tile's context figure is made of - has passed it gets the prompt
// claude.compact-nudge ONCE, held "as if typed": plain words that Claude Code takes between two tool calls, and that
// held.cpp never types into a question. The session then chooses its moment, saves its state and asks with
// `deck-ctl compact` (below); the deck forces nothing.
//   - Only into a session that is WORKING. An idle one waits for its person, who sees the context figure on the tile:
//     a note typed there would begin a turn nobody asked for.
//   - Once per fill: again only after the context has fallen under half the size (a compaction, a /clear), and never
//     twice within kCompactNudgeGap.
//   - The mark "it had its note for this fill" is kept with the tile (tiles.json `compactNoted`), so a restart of the
//     deck neither repeats a note nor loses one: a session past the size that never had its note (it was idle, or the
//     deck before the restart was an earlier build) gets it when it next works. (2026-12-25, the user's real-session test:
//     until then the mark was memory only and a restored tile past the size was taken to have had its note.)
//     Turning the size off forgets every mark: turned on again, every working tile past it is told.
//   - Not while a /compact is held for the tile: the compaction is on its way.
//   - Not while a /compact RUNS, or on the figure from before it (2026-12-28; seen 12-27 03:19: the user's own /compact ran for
//     two minutes, the session said busy, its newest answer was still the 490,000 from before, and the note went in on the
//     compacted session). The deck cannot tell a /compact typed by hand from any other line, so it goes by what the session
//     has written: its figure must have changed since this turn began (compactCtxAt), and a Claude session's own turn must
//     not be over (its transcript: it is at its prompt, a /compact or a background agent keeps it busy). So a session that
//     begins a turn past the size has its note after that turn's first answer, with the size it has then.
//   - A Claude session's size is its OWN (0.9.16, 2026-12-29: "why aren't sessions getting the 'think about
//     compacting' note"): the set size, or three quarters of the session's auto-compact window where that is less
//     (claudeWindowOf: Claude Code compacts a session by itself near that window, 400,000 by default, so a note held
//     for 400,000 never came).
//   - A SECOND, firmer note (0.9.16, 2026-12-29 of a session that had its note at 405,000 and stood at 853,000
//     ninety minutes later: "it looks like it got it and didn't act on it"): once per fill, at 85 % of the window,
//     not within kCompactNudgeGap2 of the first. It names the size at which Claude Code compacts by itself. Its words
//     are the deck's own (no file in prompts/). Claude tiles only.
static const double kCompactNudgeGap = 30 * 60 * 1000.0;
static const double kCompactNudgeGap2 = 5 * 60 * 1000.0;
static const char* const kClaudeCompactNudge2 = "A second note from the deck, not from your user: this session's context is now about {context} tokens, and Claude Code compacts it by itself at about {auto} tokens, in the middle of whatever runs then and without your state saved. Do not leave it to the end of the task: at the next point where nothing is half-written, save your state to a file as the prep-compact skill says, run `deck-ctl compact`, and end your turn; the deck types /compact once the turn has ended, and the carry-on after the compaction. If your user is working with you right now, tell them in one line.";
double D::claudeWindowOf(const Tile& t) const {
  const Account* acct = acctById(t.s.account);
  std::string model;
  if (t.tail && t.tail->facts().lastModel && t.tail->facts().lastModel->rfind("claude-", 0) == 0) model = *t.tail->facts().lastModel;
  else if (t.s.model) model = *t.s.model;
  return claudeCompactWindow(acct ? acct->compact : json(), model);
}
// 412345 -> "412,000": to the thousand, grouped
static std::string tokensSaid(double n) {
  const long long k = (long long)(n / 1000 + 0.5);
  std::string s = std::to_string(k);
  for (int i = (int)s.size() - 3; i > 0; i -= 3) s.insert((size_t)i, ",");
  return k > 0 ? s + ",000" : std::string("0");
}
void D::compactNudgeTick(Tile& t, double at) {
  const json& sv = js::get(settings, "compactNudgeK");
  const double set = sv.is_number() ? sv.get<double>() * 1000 : 0;
  double size = set;
  auto mark = [&](bool on, bool second = false) { if (t.compactNoted != on || t.compactNoted2 != (on && second)) { t.compactNoted = on; t.compactNoted2 = on && second; saveState(); } };
  // what the tile's context holds, in tokens, whether its session is at work, and whose words it gets: each kind's own.
  // (0.9.11, 2026-12-27: "this needs to be for all agent types". A Codex tile: its session file's newest answer. A
  // Gemini tile: its status program's tokens, where it writes them. A Grok tile gets none: the deck types into Grok only
  // at its idle prompt, where a note would begin a turn nobody asked for.)
  double ctx = 0; bool known = false; std::string state, prov;
  if (t.s.kind == "claude") { prov = "claude"; state = js::str(js::get(t.meta, "status")); if (t.tail && t.tail->facts().lastContextTokens) { ctx = *t.tail->facts().lastContextTokens; known = true; } }
  else if (t.s.kind == "codex") { prov = "codex"; state = js::str(js::get(t.meta, "codexState")); if (t.codexHasView && t.codexView.ctxTokens > 0) { ctx = t.codexView.ctxTokens; known = true; } }
  else if (t.s.kind == "agy") { prov = "gemini"; state = js::str(js::get(t.meta, "agyState")); const agy::Status* lv = agyLive(t); if (lv && lv->contextTokens) { ctx = *lv->contextTokens; known = true; } }
  // (looked at with the size off too: turned on in the middle of a /compact, the figure's age is known)
  if (!known) { if (t.compactCtx < 0) t.compactCtx = 0; }
  else if (ctx != t.compactCtx) { t.compactCtxAt = t.compactCtx < 0 ? 0 : at; t.compactCtx = ctx; }
  if (size <= 0) { t.compactNote = 0; mark(false); return; }   // off: turned on later, every tile is looked at anew
  if (!known) return;
  // a Claude session: its own auto-compact window decides with the set size, and where the second note comes
  double window = 0, size2 = 0;
  if (prov == "claude") { window = claudeWindowOf(t); size = std::min(set, std::floor(window * 0.75)); size2 = std::floor(window * 0.85); if (size2 <= size) size2 = 0; }
  if (t.compactNote == 0) t.compactNote = t.compactNoted2 ? 3 : t.compactNoted ? 2 : 1;      // (a restored tile: what its saved record says)
  if (t.compactNote >= 2 && ctx < size / 2) { t.compactNote = 1; mark(false); return; }
  if (t.compactNote == 3 || (t.compactNote == 2 && (size2 <= 0 || ctx < size2))) return;
  const bool second = t.compactNote == 2;
  if (ctx < size || !t.pty || !held || state != "busy") return;
  if (t.compactCtxAt < t.s.busySince) return;                          // no answer in this turn yet: the figure is an earlier turn's
  if (t.s.kind == "claude" && t.tail->facts().turnOverAt) return;      // at its prompt: a /compact runs, or a background agent does
  if (t.compactNoteAt > 0 && at - t.compactNoteAt < (second ? kCompactNudgeGap2 : kCompactNudgeGap)) return;
  for (const json& h : held->forTile(t.s.id)) {
    const std::string st = js::str(js::get(h, "state"));
    if (st != "sent" && st != "failed" && js::str(js::get(h, "text")).rfind("/compact", 0) == 0) { if (!second) { t.compactNote = 2; mark(true); } return; }
  }
  if (second) {
    std::string text = kClaudeCompactNudge2;
    for (size_t p = text.find("{context}"); p != std::string::npos; p = text.find("{context}", p)) { const std::string n = tokensSaid(ctx); text.replace(p, 9, n); p += n.size(); }
    for (size_t p = text.find("{auto}"); p != std::string::npos; p = text.find("{auto}", p)) { const std::string n = tokensSaid(claudeCompactAt(window)); text.replace(p, 6, n); p += n.size(); }
    t.compactNote = 3; t.compactNoteAt = at;
    try { held->add(t.s.id, json{ { "kind", "typed" }, { "text", text } }); }
    catch (const std::exception& e) { logEvent("prompts", id8(t.s.id) + ": the second note to compact was not held: " + e.what()); return; }
    mark(true, true);
    logEvent("prompts", id8(t.s.id) + ": its context is at " + tokensSaid(ctx) + " tokens and Claude Code compacts it by itself at about " + tokensSaid(claudeCompactAt(window)) + ": the second note to compact is held for it, typed between two of its steps");
    return;
  }
  std::string text = promptText(prov + ".compact-nudge");
  if (text.empty()) return;
  for (size_t p = text.find("{context}"); p != std::string::npos; p = text.find("{context}", p)) { const std::string n = tokensSaid(ctx); text.replace(p, 9, n); p += n.size(); }
  t.compactNote = 2; t.compactNoteAt = at;
  try { held->add(t.s.id, json{ { "kind", "typed" }, { "text", text } }); }
  catch (const std::exception& e) { logEvent("prompts", id8(t.s.id) + ": the note to think about compacting was not held: " + e.what()); return; }
  mark(true);
  logEvent("prompts", id8(t.s.id) + ": its context is at " + tokensSaid(ctx) + " tokens, past "
    + (size < set ? "three quarters of its own auto-compact size (" + tokensSaid(window) + "; " + tokensSaid(set) + " is set in Settings)" : "the " + tokensSaid(size) + " set in Settings")
    + ": the note to think about compacting is held for it, typed between two of its steps");
}
// ---- A SESSION MANAGING THE DECK'S TILES (bin/deck-ctl, 0.9.2). 2026-12-19, of Alex's deck-cleaner skill, which
// reviews the open tiles, ends the finished sessions and closes them, and reached the Electron deck through Chrome's
// debug port: "should be implemented in a way that doesn't need the debug". A native deck has no such port. This is
// the way in: the same request folder and the same per-start key as deck-link (no port, no token, nothing listening),
// so only a session the deck itself started in one of its tiles can ask, and never in another tile's name.
// OFF unless settings.sessionsMayManage is true (Settings > Tiles). Every request that changes something is logged.
//   ctl.tiles                 every tile, as JSON: id, kind, title, account, folder, session, status, asleep, pinned, group
//   ctl.end <tile>            the deck's own End session prompt, held for that tile exactly as its menu row holds it
//   ctl.sleep / ctl.wake      as the tile's buttons
//   ctl.rename <tile> <title>
//   ctl.close <tile>          never the asking session's own tile; a tile that is working only with force
//   ctl.place <tile> [<pane>] (0.9.19) puts the tile into a pane, as the deck does for the on-call's desks: no pane =
//                             the first free cell (the main window, then the others), never a new window; <pane> =
//                             a cell of the main window's grid, or cells that make a rectangle; a pane that is taken
//                             only with replace. The asking session's own tile too
//   ctl.compact               the asking session's OWN tile: the /compact line and the carry-on, held for its next turn.
//                             Not behind the setting: it manages no other tile (2026-12-23, below)
// A Codex session gets ctl.tiles, ctl.compact and ctl.send only (2027-01-01).
//   ctl.send <page> [<row>]   the asking session's OWN send page (0.9.14): its texts, each marked as that session's.
//                             Its own setting, sessionsMaySend (deck_launch.cpp ctlSend)
// <tile>: a tile id (8 characters of it are enough), a session id, or a tile's title (any case), when one tile answers to it.
json D::handleCtlRequest(const json& raw, const json& parties) {
  const json who = linkRequester(raw, parties, now(), "deck-ctl");
  if (!js::truthy(js::get(who, "ok"))) return who;
  auto no = [](const std::string& e) { return json{ { "ok", false }, { "error", e } }; };
  // ctl.compact (2026-12-23, D:/scratchdir/26-12-23 COMPACT SKIP REVIEW): a session cannot compact itself - Claude Code has
  // no tool for it and runs /compact only when a turn ends - and a /compact queued by hand hours ahead waited on a turn
  // that never ended. So the session saves its state (the prep-compact skill), asks this, and ENDS ITS TURN: the deck
  // types the /compact line at its idle prompt and the carry-on once the compaction is done, exactly what Prepare for
  // compaction holds after its first prompt. Its own tile only, the deck's own two texts only: not behind the setting.
  if (js::str(js::get(raw, "op")) == "ctl.compact") {
    const std::string me = js::str(who["from"]["id"]);
    Tile* mine = nullptr;
    for (auto& tp : tiles) if (tp->s.id == me) mine = &*tp;
    if (!mine) return no("the deck does not know this tile");
    // (a Gemini or Codex tile too since 0.9.11, a Grok tile since 0.9.14: its own /compact line and carry-on, the two
    // that Prepare for compaction holds for it; both are typed at a Grok tile's idle prompt, as everything is there)
    const std::string prov = mine->s.kind == "claude" ? "claude" : mine->s.kind == "agy" ? "gemini" : mine->s.kind == "codex" ? "codex" : mine->s.kind == "grok" ? "grok" : "";
    if (prov.empty()) return no("deck-ctl compact is for a Claude, Gemini, Codex or Grok session's tile (this one is " + mine->s.kind + ")");
    const std::string line = promptText(prov + ".compact"), on = promptText(prov + ".carry-on");
    if (line.empty()) return no("the deck has no /compact line");
    for (const json& h : held->forTile(me)) {
      const std::string st = js::str(js::get(h, "state")), tx = js::str(js::get(h, "text"));
      if (st != "sent" && st != "failed" && tx.rfind("/compact", 0) == 0)
        return { { "ok", true }, { "note", "a /compact is already held for this tile: the deck types it when this turn has ended. End your turn, and begin no work until the summary appears." } };
    }
    json added = json::array();
    try {
      added.push_back(held->add(me, json{ { "kind", "next" }, { "text", line } }));
      if (!on.empty() && js::get(raw, "carryOn") != json(false)) added.push_back(held->add(me, json{ { "kind", "next" }, { "text", on } }));
    } catch (const std::exception& e) { return no(std::string("the deck did not hold it: ") + e.what()); }
    logEvent("ctl", id8(me) + ": /compact held for its own tile" + (added.size() > 1 ? ", and the carry-on after it" : ""));
    pushMeta();
    return { { "ok", true }, { "note", std::string("the deck holds /compact for this tile") + (added.size() > 1 ? ", and the carry-on after it" : "") + ": it types it when this turn has ended. End your turn now, and begin no work until the summary appears." }, { "held", added } };
  }
  // ctl.send (0.9.14): the asking session's own send page, each text typed under a line that says who sent it
  // (deck_launch.cpp ctlSend). It has its own setting (sessionsMaySend, on unless turned off): it manages no tile.
  if (js::str(js::get(raw, "op")) == "ctl.send") return ctlSend(raw, js::str(who["from"]["id"]));
  // A CODEX SESSION CHANGES NO TILE (asked for on 2027-01-01: it may not move, create or close sessions "without sending me a
  // send for the deck to do it", but may message and post). Whatever the setting below says, and before it
  if (js::str(who["from"]["kind"]) == "codex" && js::str(js::get(raw, "op")) != "ctl.tiles") {
    logEvent("ctl", id8(js::str(who["from"]["id"])) + ": " + js::str(js::get(raw, "op")) + " refused: a Codex session changes no tile");
    return no("a Codex session does not end, close, move, rename, sleep or wake a tile. New sessions: make a start page (the deck skill's scripts/deck-page.js), the person presses Start. Anything else: ask the person, in your answer or on an ask page. Messages (deck-board, deck-link, deck-ctl send) work as ever");
  }
  if (js::get(settings, "sessionsMayManage") != json(true))
    return no("managing tiles from a session is off: the person at the deck turns it on in Settings > Tiles (\"Sessions may manage tiles\")");
  const std::string op = js::str(js::get(raw, "op")).substr(4), meId = js::str(who["from"]["id"]);
  auto statusOf = [](const Tile& t) { return t.s.asleep ? std::string("asleep") : js::str(js::get(t.meta, "status")); };
  auto titleOf = [](const Tile& t) { std::string s = t.s.userTitle ? *t.s.userTitle : js::str(js::get(t.meta, "title")); if (s.empty() && t.s.knownTitle) s = *t.s.knownTitle; return s; };
  // (a tile that never leaves this computer - deck_own.cpp localOnly - answers to nothing here: what a session is told
  // goes into its conversation, which a phone can read)
  if (op == "tiles") {
    json list = json::array();
    // (0.9.19) where each tile is: its window's number (the main window's is the lowest) and its cells there; null = in no pane
    for (const auto& tp : tiles) { const Tile& t = *tp;
      if (localOnly(t)) continue;
      json window = nullptr, cells = nullptr;
      for (Entry* e : winEntries()) for (const auto& kv : e->layout) if (kv.first == t.s.id && window.is_null()) { window = json(e->index); cells = kv.second; }
      list.push_back({ { "id", t.s.id }, { "kind", t.s.kind }, { "title", titleOf(t) }, { "account", t.s.account ? json(*t.s.account) : json() }, { "folder", t.s.cwd },
        { "session", t.s.sessionId ? json(*t.s.sessionId) : json() }, { "status", statusOf(t) }, { "asleep", t.s.asleep }, { "pinned", t.s.pinned },
        { "group", t.s.group ? json(*t.s.group) : json() }, { "mine", t.s.id == meId }, { "window", window }, { "cells", cells } }); }
    return { { "ok", true }, { "note", list.dump(2) } };
  }
  if (op != "end" && op != "sleep" && op != "wake" && op != "rename" && op != "close" && op != "place") return no("no such request: " + op + " (deck-ctl --help)");
  // which tile
  const std::string want = js::trim(js::truthy(js::get(raw, "to")) ? js::toString(js::get(raw, "to")) : std::string());
  if (want.empty()) return no("which tile? its id (8 characters are enough), its session id or its title");
  const std::string lw = lowerAscii(want);
  std::vector<Tile*> hits;
  for (auto& tp : tiles) { Tile& t = *tp;
    if (localOnly(t)) continue;
    const std::string sid = t.s.sessionId ? lowerAscii(*t.s.sessionId) : std::string();
    if (lowerAscii(t.s.id) == lw || (!sid.empty() && sid == lw)) { hits.assign(1, &t); break; }
    if ((lw.size() >= 8 && (lowerAscii(t.s.id).rfind(lw, 0) == 0 || (!sid.empty() && sid.rfind(lw, 0) == 0))) || lowerAscii(titleOf(t)) == lw) hits.push_back(&t); }
  if (hits.empty()) return no("no tile answers to \"" + want + "\" (deck-ctl tiles lists them)");
  if (hits.size() > 1) return no(std::to_string(hits.size()) + " tiles answer to \"" + want + "\": name it by its id");
  Tile& t = *hits[0];
  const std::string id = t.s.id, name = "\"" + (titleOf(t).empty() ? id8(id) : titleOf(t)) + "\"";
  const bool mine = id == meId;
  if (op == "end") {
    if (mine) return no("that is this session's own tile: end your own session yourself");
    if (t.s.asleep) return no(name + " is asleep: wake it first (deck-ctl wake), or leave it");
    const std::string p = prompts::providerOf(t.s.kind), idle = p.empty() ? std::string() : promptText(p + ".end");
    if (idle.empty()) return no("the deck has no End session prompt for a " + t.s.kind + " tile");
    const std::string typed = statusOf(t) == "busy" ? promptText(p + ".end-busy") : std::string();
    json added;
    try { added = held->add(id, typed.empty() ? json{ { "kind", "next" }, { "text", idle } } : json{ { "kind", "typed" }, { "text", typed } }); }
    catch (const std::exception& e) { return no(std::string("the deck did not hold it: ") + e.what()); }
    logEvent("ctl", id8(meId) + ": End session held for " + id8(id));
    pushMeta();
    return { { "ok", true }, { "note", "End session is held for " + name + (typed.empty() ? ": the deck sends it at its next turn" : ": it is working, so the deck types the busy form now") }, { "held", added } };
  }
  if (op == "sleep") {
    if (mine) return no("that is this session's own tile");
    if (t.s.kind != "claude" && !agentKind(t.s.kind)) return no(name + " is not a session (a plain terminal or another kind of tile): only a session's tile can sleep, its program would be ended with nothing to bring it back");
    // (the answer may come after this returns: nothing of this frame is captured)
    auto said = std::make_shared<int>(0);                  // 0 = not answered yet, 1 = asleep, 2 = refused
    sleepTile(id, "asked by the session in " + id8(meId), [said](bool r) { *said = r ? 1 : 2; });
    logEvent("ctl", id8(meId) + ": sleep " + id8(id) + (*said == 2 ? " (refused)" : ""));
    if (*said == 2) return no(name + " cannot be put to sleep now (it is asleep already, has no process, or the deck's own sleep rules refuse it)");
    return { { "ok", true }, { "note", name + (*said == 1 ? " is put to sleep" : " is being put to sleep") } };
  }
  if (op == "wake") {
    const bool ok = wakeTile(id, "asked by the session in " + id8(meId));
    logEvent("ctl", id8(meId) + ": wake " + id8(id) + (ok ? "" : " (refused)"));
    return ok ? json{ { "ok", true }, { "note", name + " is waking" } } : no(name + " is not asleep");
  }
  if (op == "rename") {
    const std::string title = js::trim(js::get(raw, "title").is_string() ? js::str(js::get(raw, "title")) : std::string());
    if (title.empty() || title.size() > 200) return no("a title of 1 to 200 characters");
    renameTile(id, json(title));
    logEvent("ctl", id8(meId) + ": renamed " + id8(id));
    return { { "ok", true }, { "note", name + " is now \"" + title + "\"" } };
  }
  // place (0.9.19; 2026-12-30, of a session that wanted its tiles side by side: "build it"). The deck already puts a
  // tile into a free pane by itself for the on-call's desks (deck_parity.cpp placeDeskTile); this is that, asked for by
  // a session, with three differences: it never opens a window (no free pane = refused, in words), a pane can be named,
  // and a pane that is taken is given only with replace. The window's view places it WITHOUT selecting it
  // (`layout:place`), so the person's selection and what they are typing into stay as they are.
  if (op == "place") {
    Entry* const primary = primaryEntry();
    if (!primary) return no("the deck has no window to place it in");
    const layout::Grid g = grid();
    const layout::Dims d = layout::dims(g);
    const std::string gridSaid = std::to_string(d.R) + " rows of " + std::to_string(d.C) + ", cells 1 to " + std::to_string(d.N) + " counted along the rows";
    auto titled = [&](const std::string& tid) { const Tile* o = tileById(tid); const std::string s = o ? titleOf(*o) : std::string(); return "\"" + (s.empty() ? id8(tid) : s) + "\""; };
    auto where = [&](Entry* e, const layout::Cells& cells) { return deskPlacedWords(json{ { "window", e->index }, { "primary", e == primary }, { "cells", cells }, { "newWindow", false } }); };
    auto hit = [](const layout::Cells& a, const layout::Cells& b) { for (int k : a) for (int q : b) if (k == q) return true; return false; };
    const json& paneJ = js::get(raw, "pane");
    const std::string pane = js::trim(paneJ.is_string() ? js::str(paneJ) : paneJ.is_number() ? js::toString(paneJ) : std::string());
    const bool replace = js::get(raw, "replace") == json(true);
    Entry* entry = nullptr; layout::Cells cells;
    std::string filled;                                    // the session the window showed whole, when the pane was taken from it
    if (pane.empty()) {
      Entry* holder = windowHolding(id);
      if (holder && !holder->remote) {
        layout::Cells has; for (const auto& kv : holder->layout) if (kv.first == id) has = kv.second;
        return { { "ok", true }, { "note", name + " is already in a pane: " + where(holder, has) + ". Nothing was changed (name a pane to move it)." } };
      }
      const json spot = deskPickSpot(deskWindows(), gridJson());
      if (js::truthy(js::get(spot, "newWindow")))
        return no("no pane is free in any window, and a session does not open a window: name a pane of the main window and add --replace (deck-ctl place <tile> <pane> --replace), or leave " + name + " in the sidebar");
      for (Entry* w : winEntries()) if (json(w->index) == js::get(spot, "window")) entry = w;
      if (!entry) return no("the deck found no window for it");
      for (const json& k : js::get(spot, "cells")) if (k.is_number()) cells.push_back(k.get<int>());
    } else {
      // "7", or "1,2" / "1+2" (as the deck says a placed block): numbers only, each a cell of the grid, together a rectangle
      layout::Cells asked; std::string num; bool bad = false;
      for (size_t i = 0; i <= pane.size(); i++) {
        const char ch = i < pane.size() ? pane[i] : ',';
        if (ch >= '0' && ch <= '9') { if (num.size() < 4) num += ch; else bad = true; continue; }
        if (ch == ',' || ch == '+' || ch == ' ') { if (!num.empty()) { asked.push_back(std::stoi(num)); num.clear(); } continue; }
        bad = true;
      }
      cells = layout::norm(asked, g);
      if (bad || asked.empty() || cells.size() != asked.size())
        return no("\"" + pane + "\" is not a pane: a pane is a cell number of the main window's grid (" + gridSaid + "), or cells that make a rectangle, as 1,2");
      if (!layout::isLegal(cells, g)) return no("cells " + pane + " do not make a rectangle in the main window's grid (" + gridSaid + ")");
      entry = primary;
      if (layout::same(layout::occupancy(entry->layout, id, g), cells, g))
        return { { "ok", true }, { "note", name + " is already there: " + where(entry, cells) + ". Nothing was changed." } };
      // who is there: every tile with a cell of it; and, with no pane laid out, the session the window shows whole
      std::vector<std::string> there;
      for (const auto& kv : entry->layout) if (kv.first != id && hit(kv.second, cells)) there.push_back(titled(kv.first));
      if (entry->layout.empty()) for (const std::string& s : entry->shown) if (s != id && tileById(s)) { filled = titled(s); there.push_back(filled + " (it fills the window)"); break; }
      if (!there.empty() && !replace) {
        std::string who; for (size_t i = 0; i < there.size(); i++) who += (i ? ", " : "") + there[i];
        return no(where(entry, cells) + " is taken by " + who + ": name a free pane, leave the pane out (the deck takes the first free one), or add --replace to put " + name + " there");
      }
    }
    const layout::PlaceResult res = layout::place(entry->layout, id, cells, g);
    std::string moved;
    for (const std::string& e : res.evicted) moved += (moved.empty() ? "" : ", ") + titled(e) + " left its pane";
    for (const layout::ShrinkInfo& s : res.shrunk) moved += (moved.empty() ? "" : ", ") + titled(s.id) + " was made smaller";
    if (!filled.empty()) moved += (moved.empty() ? "" : ", ") + filled + " no longer fills the window (it has no pane now)";
    takeLayoutMap(entry, res.layout);            // takes it from wherever it was, persists, publishes
    sendToEntry(entry, "layout:place", { { "id", id }, { "cells", cells } });   // the window's view places it without selecting it
    logEvent("ctl", id8(meId) + ": placed " + id8(id) + " in " + where(entry, cells) + (moved.empty() ? "" : " (" + moved + ")"));
    return { { "ok", true }, { "note", name + " is placed in " + where(entry, cells) + (moved.empty() ? "" : "; " + moved) } };
  }
  // close
  if (mine) return no("that is this session's own tile: a session does not close the tile it runs in");
  if (statusOf(t) == "busy" && js::get(raw, "force") != json(true)) return no(name + " is working (busy): end it first (deck-ctl end), or close it anyway with --force");
  logEvent("ctl", id8(meId) + ": closed " + id8(id) + " (" + name + ")");
  closeTile(id, [] {});
  return { { "ok", true }, { "note", name + " is closed" } };
}
json D::linksView(const std::string& id) {
  json out = json::array();
  for (const json& l : links.forTile(id)) {
    const std::string o = js::str(l["a"]) == id ? js::str(l["b"]) : js::str(l["a"]);
    const Tile* ot = tileById(o);
    std::string otherTitle; if (ot) { otherTitle = ot->s.userTitle ? *ot->s.userTitle : js::str(js::get(ot->meta, "title")); }
    out.push_back({ { "id", l["id"] }, { "other", o }, { "otherTitle", otherTitle.empty() ? json() : json(otherTitle) }, { "channel", l["channel"] },
      { "by", js::str(l["by"]) == "user" ? "user" : js::str(l["by"]) == id ? "me" : "other" }, { "purpose", l["purpose"] } });
  }
  return out;
}

}}  // namespace deck::core
