// core/deck/deck_launch.cpp — session launch pages on Deck::Impl (launchpages.hpp says what they are): the look at
// their folder, meta.launches, and what a row's buttons do - Start (a new tile on the row's account, named for the
// row, its ask typed at its first prompt), the ask to copy or show, the tick by hand, the page dismissed. And the
// second kind, text for sessions that already run: which session a row is for, and Send.
#include "deck_impl.hpp"
#include "agentmodel.hpp"

#include <algorithm>
#include <stdexcept>

namespace deck { namespace core {

using D = Deck::Impl;

// s.length in UTF-16 units (what held.cpp counts)
static size_t units(const std::string& s) { size_t n = 0; for (size_t i = 0; i < s.size();) { n += js::nextCodePoint(s, i) > 0xFFFF ? 2 : 1; } return n; }
static const size_t kHeldMax = 20000;                 // held.cpp TEXT_MAX

// the row's name as the session's own (claude --name): one line, no control character, never read as an option
static std::string sessionName(const std::string& tile) {
  std::string s;
  for (unsigned char c : js::trim(tile)) s += c < 0x20 || c == 0x7F ? ' ' : (char)c;
  s = js::trim(s);
  if (s.empty() || s[0] == '-' || s.size() > 200) return std::string();
  return s;
}

void D::initLaunch() {
  if (opt.launchStateDir.empty()) return;
  launches.reset(new LaunchFeed(sm.files, sm.clock, opt.launchStateDir, joinPath(stateDir, "launch-pages.json")));
  syncLaunchOwn();
  { LaunchLook look = launchLookAt(*sm.files, *launches->lookPlan()); launches->apply(look); }
  launches->seeTiles(launchTitles());
  // with the ask pages' folder, at its pace, and like it beside the main thread when the shell has a quick worker
  setTimer(kAskScanMs, [this] { launchScanTick(); }, kAskScanMs);
}

// title -> tile id, for the tiles the deck has now: a row whose tile exists is started
std::map<std::string, std::string> D::launchTitles() const {
  std::map<std::string, std::string> out;
  for (const auto& t : tiles) {
    std::string title = tileTitle(*t);
    if (title.empty()) title = js::str(js::get(t->meta, "title"));
    title = js::trim(title);
    if (!title.empty() && !out.count(title)) out[title] = t->s.id;
  }
  return out;
}

// The own page folders of the Codex and Grok tiles (launchpages.hpp LaunchOwn), one entry a folder: set before each look.
// An asleep tile counts: its page must not leave the list for a nap
void D::syncLaunchOwn() {
  if (!launches) return;
  std::vector<LaunchOwn> own;
  for (const auto& tp : tiles) {
    const Tile& t = *tp;
    if ((t.s.kind != "codex" && t.s.kind != "grok") || t.s.exited || t.s.cwd.empty()) continue;
    const std::string root = sm.env->resolvePath(t.s.cwd), dir = joinPath(joinPath(root, ".flight-deck"), "launch-pages");
    LaunchOwn* at = nullptr;
    for (LaunchOwn& o : own) if (lowerAscii(o.dir) == lowerAscii(dir)) at = &o;
    if (!at) { own.push_back({ dir, root, {} }); at = &own.back(); }
    at->tiles.push_back(t.s.id);
  }
  launches->setOwn(std::move(own));
}

void D::launchScanTick() {
  if (!launches || launchLookOut) return;
  syncLaunchOwn();
  const std::shared_ptr<LaunchLookPlan> plan = launches->lookPlan();
  const std::shared_ptr<LaunchLook> look = std::make_shared<LaunchLook>();
  Files* files = sm.files;
  const double asked = now();
  const auto then = [this, look] {
    if (!launches) return;
    bool changed = launches->apply(*look);
    if (launches->seeTiles(launchTitles())) changed = true;
    if (changed) { launchTellAgain(); pushMeta(); }
  };
  launchLookOut = lookBeside([files, plan, look] { *look = launchLookAt(*files, *plan); },
    [this, then, asked](bool ran) {
      launchLookOut = false; slowLookSaid("the launch pages' folder", asked);
      // (a look that was out while a session's own send looked at the folder itself is older than what the deck knows
      //  now: applied, it would take away a page built since, and with it the mark of the row just sent. It is
      //  dropped; the next tick looks again.)
      const bool drop = launchLookDrop; launchLookDrop = false;
      if (ran && !drop) then();
    });
  if (!launchLookOut) { *look = launchLookAt(*files, *plan); then(); }
}

// A send page's row: the session it is for. The id the row names wins (a title can change, an id cannot); else the
// title, case ignored; else the title by its letters and digits alone ("nt 2 builds" finds "NT \xC2\xB7 2 Builds").
// Several answering is never settled by a guess: the row says so and Send is off.
Tile* D::launchTarget(const LaunchRow& r, std::string& why) const {
  why.clear();
  if (!r.session.empty()) {
    if (r.session.size() < 8) { why = "the row's session id \"" + r.session + "\" is under 8 characters"; return nullptr; }
    const std::vector<Tile*> hits = sessionsNamed(r.session, true);
    if (hits.size() == 1) return hits[0];
    why = hits.empty() ? "no session in this deck has an id that starts with \"" + r.session + "\"" : std::to_string(hits.size()) + " sessions here have an id that starts with \"" + r.session + "\"";
    return nullptr;
  }
  std::vector<Tile*> hits = sessionsNamed(r.tile);
  if (hits.empty()) hits = sessionsNamed(r.tile, false, true);
  if (hits.size() == 1) return hits[0];
  why = hits.empty() ? "no session in this deck is named \"" + r.tile + "\"" : std::to_string(hits.size()) + " sessions here are named \"" + r.tile + "\": the row must name one by its id";
  return nullptr;
}

// A start row for a Gemini, Codex or Grok session: its model words, when they are a name that program takes at its
// start (0.9.14; until then the row's words were shown and the program's own model ran). Strict, so that a word which
// is no model never reaches a command line: the words are ONE name (it has a digit or a hyphen, and passes the kind's
// own rule: agy.hpp cleanModel, agentmodel.hpp cleanName) and at most one effort word. Anything else sets nothing.
// A Gemini id carries its effort (agy.hpp), so a Gemini row's effort word is set only where the row names no model;
// Codex takes no effort.
static void agentRowModel(const std::string& ai, const std::string& text, std::string& model, std::string& effort) {
  model.clear(); effort.clear();
  std::vector<std::string> parts; std::string cur;
  auto flush = [&] { const std::string t = js::trim(cur); if (!t.empty()) parts.push_back(t); cur.clear(); };
  for (size_t i = 0; i < text.size(); i++) {
    const char c = text[i];
    if (c == ' ' || c == '\t' || c == ';') { flush(); continue; }
    if (c == ',' && (i + 1 >= text.size() || text[i + 1] == ' ')) { flush(); continue; }
    if (text.compare(i, 2, "\xC2\xB7") == 0) { flush(); i++; continue; }
    cur += c;
  }
  flush();
  static const char* const kEffortWords[] = { "none", "minimal", "low", "medium", "high", "xhigh", "max" };
  std::string m, e;
  for (const std::string& p : parts) {
    const std::string low = lowerAscii(p);
    if (low == "effort") continue;
    bool word = false; for (const char* w : kEffortWords) if (low == w) word = true;
    if (word) { if (e.empty()) for (const std::string& x : agentmodel::efforts(ai)) if (low == x) e = low; continue; }
    if (!m.empty() || p.find_first_of("0123456789-") == std::string::npos) return;   // a second word, or a word that is no name
    std::string out;
    if (ai == "agy" ? agy::cleanModel(json(p), out) != 2 : agentmodel::cleanName(json(p), out) != 2) return;
    m = out;
  }
  model = m;
  if (ai != "agy" || m.empty()) effort = e;
}

// A start row that is not for Claude ("ai" in the record): the account its tile would start on, as the panes show a
// Claude row's, or why this deck starts none. The row's "account" is the Gemini, Codex or Grok account's id or label
// in Settings > Accounts (case ignored); a row that names none means the only one. Never a guess between two.
// (A Grok row is started since 0.9.14: until then it was listed and started by hand.)
json D::launchAgent(const LaunchRow& r, std::string& why) const {
  why.clear();
  if (r.ai != "agy" && r.ai != "codex" && r.ai != "grok") { why = "The row is for \"" + (r.ai.empty() ? std::string() : r.ai.substr(1)) + "\", which is no kind of session this deck starts"; return json(); }
  const bool gem = r.ai == "agy", grk = r.ai == "grok";
  const std::string name = gem ? "Gemini" : grk ? "Grok" : "Codex";
  const char* const prov = grk ? "grok" : "codex";
  if (!(gem ? agyOn() : grk ? grokOn() : codexOn())) {
    why = (gem ? agyExePath.empty() : grk ? grokExePath.empty() : codexExePath.empty()) ? name + " is not installed on this computer"
      : !opt.allowClaude ? "Starting sessions is switched off in this deck" : name + " tiles are switched off in Settings";
    return json();
  }
  const std::string want = lowerAscii(js::trim(r.account));
  const json list = gem ? agy::accountsView(js::get(settings, "agy")) : agentAccountsView(prov);
  json hit;
  if (want.empty()) {
    hit = gem ? agy::onlyAccount(js::get(settings, "agy")) : agentAccountFor(prov, std::string());
    if (!hit.is_object()) { why = "The row names no " + name + " account, and Settings > Accounts lists " + (list.empty() ? "none" : "more than one"); return json(); }
  } else {
    int hits = 0;
    for (const json& a : list) if (lowerAscii(js::str(js::get(a, "id"))) == want || lowerAscii(js::trim(js::str(js::get(a, "label")))) == want) { if (!hits) hit = a; hits++; }
    if (hits != 1) { why = hits ? std::to_string(hits) + " " + name + " accounts in Settings > Accounts are called \"" + r.account + "\"" : "No " + name + " account in Settings > Accounts is called \"" + r.account + "\""; return json(); }
  }
  const std::string label = js::trim(js::str(js::get(hit, "label")));
  return json{ { "id", js::str(js::get(hit, "id")) }, { "label", label.empty() || lowerAscii(label) == lowerAscii(name) ? name : name + " \xC2\xB7 " + label }, { "abbr", "" }, { "ai", r.ai } };
}

json D::launchView() const {
  if (!launches) return json::array();
  json out = launches->view([this](const std::string& name) -> json {
    // the row names the folder Claude Code keeps the account in (".claude-demo"), or a word the deck knows it by
    const std::string want = lowerAscii(js::trim(name));
    if (want.empty()) return nullptr;
    const Account* hit = nullptr;
    for (const Account& a : accounts) if (lowerAscii(baseName(a.dir)) == want) { hit = &a; break; }
    if (!hit) hit = accountById(accounts, want);
    if (!hit) return nullptr;
    return json{ { "id", hit->id }, { "label", hit->label }, { "abbr", hit->abbr } };
  }, &models, [this](const LaunchRow& r) -> json {
    std::string why;
    const Tile* t = launchTarget(r, why);
    if (!t) return json{ { "why", why } };
    const Account* a = acctById(t->s.account);
    return json{ { "id", t->s.id }, { "title", boardTitle(*t) }, { "kind", t->s.kind }, { "state", boardState(*t) },
      { "account", a ? json(!a->label.empty() ? a->label : a->id) : t->s.account ? json(*t->s.account) : json() } };
  }, [this](const LaunchRow& r) -> json {
    std::string why;
    const json a = launchAgent(r, why);
    std::string model, effort;
    if (a.is_object()) agentRowModel(r.ai, r.model, model, effort);   // what Start would hand the program (the tip says it)
    return json{ { "acct", a.is_object() ? a : json() }, { "why", why.empty() ? json() : json(why) },
      { "modelId", model.empty() ? json() : json(model) }, { "effort", effort.empty() ? json() : json(effort) } };
  });
  // Approve (0.9.15) is offered where an approval can be used: a send page whose record names the session that made
  // it, in a deck where sessions may send their own pages
  const bool may = js::get(settings, "sessionsMaySend") != json(false);
  for (json& p : out) if (js::str(js::get(p, "kind")) == "send") p["approve"] = may && js::get(p, "by").is_string(); else if (js::get(p, "kind") == json("run")) runMeta(p);
  return out;
}

std::string D::launchStart(const json& spec) {
  if (!launches) throw std::runtime_error("this deck lists no launch pages");
  const json& l = js::get(spec, "launch");
  const std::string id = js::str(js::get(l, "id")), dir = js::str(js::get(l, "dir"));
  const LaunchPage* page = launches->page(id);
  const LaunchRow* row = launches->row(id, dir);
  if (!page || !row) throw std::runtime_error("that launch page, or that row of it, is not there any more");
  if (!opt.allowClaude) throw std::runtime_error("starting Claude sessions is switched off in the native local deck (allowClaude)");
  if (page->run_) throw std::runtime_error("that page runs commands: it starts no session");
  if (page->send) throw std::runtime_error("that page is text for sessions that already run: it starts none (Send types a row's text into its session)");
  const LaunchRow r = *row;                            // (a look may replace the page while the tile starts)
  { const auto titles = launchTitles(); const auto live = titles.find(r.tile);
    if (live != titles.end()) throw std::runtime_error("a tile named \"" + r.tile + "\" is open already"); }
  // a row for a Gemini, Codex or Grok session (the record's "ai"): its own kind of tile, on that program's account
  const bool other = !r.ai.empty();
  json agent;
  if (other) { std::string no; agent = launchAgent(r, no); if (!agent.is_object()) throw std::runtime_error(no); }
  // the account: the folder the row names, or a word the deck knows it by
  const Account* acct = nullptr;
  if (!other) {
    const std::string want = lowerAscii(js::trim(r.account));
    for (const Account& a : accounts) if (lowerAscii(baseName(a.dir)) == want) { acct = &a; break; }
    if (!acct && !want.empty()) acct = accountById(accounts, want);
    if (!acct) throw std::runtime_error(r.account.empty() ? "the row names no account" : "no account in this deck's Settings is kept in \"" + r.account + "\"");
  }
  const std::string onWhat = other ? js::str(agent["label"]) : acct->id;
  std::string why;
  std::string ask = launches->askText(id, dir, why);
  if (ask.empty()) throw std::runtime_error(why);
  const std::string askFile = launches->askPath(id, dir);
  // an ask too long for one paste: the session is told where it is (held.cpp takes at most kHeldMax)
  const bool pointer = units(ask) > kHeldMax;
  if (pointer) ask = "Read the file " + askFile + " in full and do what it asks: it is this session's ask, too long to paste here.";
  SpawnSpec sp; sp.kind = other ? r.ai : std::string("claude");
  if (!other) sp.account = acct->id;
  else if (r.ai == "agy") sp.agyAccount = js::str(agent["id"]);
  else sp.agentAccount = js::str(agent["id"]);
  if (!r.cwd.empty()) sp.cwd = r.cwd;
  // (a Gemini, Codex or Grok tile: the row's model when it is a name that program takes (agentRowModel), else the
  // program's own; its name in the deck is the tile's title below - none of the three takes a name at its start)
  if (!other) {
    launchModel(r.model, sp.model, sp.effort, &models);
    sp.name = sessionName(r.tile);                     // the session's own name from its first moment (no /rename to type)
  } else agentRowModel(r.ai, r.model, sp.model, sp.effort);
  { const json& c = js::get(spec, "cols"); const json& rw = js::get(spec, "rows");
    if (c.is_number() && rw.is_number() && c.get<double>() >= 2 && c.get<double>() <= 1000 && rw.get<double>() >= 1 && rw.get<double>() <= 500) { sp.cols = (int)c.get<double>(); sp.rows = (int)rw.get<double>(); } }
  const std::string tid = spawnTile(sp, nullptr);
  Tile* t = tileById(tid);
  if (!t) throw std::runtime_error("the session did not start");
  t->s.userTitle = r.tile;                             // the tile's name at once; the session's own name went with its start (--name)
  // (that name is what the tile's was given over: a /rename typed in the session later wins, renameWins. A session
  // started with no name of its own has none: its first /rename wins too)
  if (!other) { t->nameOverKnown = true; t->nameOver = sp.name; }
  if (!sp.model.empty()) t->s.model = sp.model;        // the row's model and effort are the tile's own from here on (tilemodel.hpp)
  if (!sp.effort.empty()) t->s.effort = sp.effort;
  std::string hid;                                     // its ask, held: the row says what became of it (launchHeldLook)
  try { if (held) hid = js::str(js::get(held->add(tid, json{ { "kind", "next" }, { "text", ask }, { "spaced", true } }), "id")); }
  catch (const std::exception& e) { logEvent("launch", id8(tid) + ": \"" + r.tile + "\" was started, but its ask was not held for it: " + e.what()); }
  launches->markStarted(id, dir, "deck", tid, hid);
  launches->seeTiles(launchTitles());
  saveState();
  logEvent("launch", id8(tid) + ": \"" + r.tile + "\" started on " + onWhat + " from the launch page \"" + page->title + "\"" + (sp.model.empty() ? "" : ", model " + sp.model) + (sp.effort.empty() ? "" : ", effort " + sp.effort)
    + (sp.name.empty() ? "" : ", the session named so")
    + (pointer ? "; its ask is over " + std::to_string(kHeldMax) + " characters, so it is told to read " + askFile : "; its ask (" + std::to_string(units(ask)) + " characters) is typed at its first prompt"));
  pushMeta();
  return tid;
}

json D::launchAsk(const std::string& id, const std::string& dir) {
  if (!launches) throw std::runtime_error("this deck lists no launch pages");
  const LaunchRow* row = launches->row(id, dir);
  if (!row) throw std::runtime_error("that launch page, or that row of it, is not there any more");
  if (launches->page(id)->run_) throw std::runtime_error("that page runs commands: it has no ask");
  std::string why;
  const std::string text = launches->askText(id, dir, why);
  if (text.empty()) throw std::runtime_error(why);
  const LaunchPage* page = launches->page(id);
  return { { "text", text }, { "path", launches->askPath(id, dir) }, { "chars", (double)units(text) }, { "rename", page && page->send ? json() : json("/rename " + row->tile) } };
}

// Send on a row of a send page: the row's text, as it is in its ASK.md now and with nothing added, held for the session
// the row names - typed as the person's own paste would arrive: between two of its steps when it works, at its prompt
// when it is idle, not while the person types in its pane, never into a question (held.cpp "typed"); a session that
// sleeps is woken for it. A page that says "when": "idle" has it typed only at the idle prompt ("next"). The person
// pressed Send on a row that shows which session it goes to: it is theirs to send, as a paste by hand is.
// `by` (0.9.14): not the person but the session that made the page sends the row (ctlSend, below). The text is then
// typed under a first line that says so - which session, and that it is not the user's word - as a link message and a
// board line say of themselves; nothing else differs.
// `approved` (0.9.15): the page's own session sends a row the person approved ahead, and the text is still the
// approved text: it is typed as the person's own Send types it, with no first line. The row's mark keeps who sent it
// and when it was approved. A text that changed since is not sent: the approval is void from that moment.
json D::launchSend(const std::string& id, const std::string& dir, const Tile* by, bool approved) {
  if (!launches) throw std::runtime_error("this deck lists no launch pages");
  const LaunchPage* page = launches->page(id);
  const LaunchRow* row = launches->row(id, dir);
  if (!page || !row) throw std::runtime_error("that page, or that row of it, is not there any more");
  if (!page->send) throw std::runtime_error(page->run_ ? "that page runs commands: it sends nothing" : "that page starts new sessions: it sends nothing to one that runs");
  if (!held) throw std::runtime_error("this deck holds no prompts");
  const LaunchRow r = *row; const bool idle = page->idle; const std::string pageTitle = page->title;
  std::string why;
  Tile* t = launchTarget(r, why);
  if (!t) throw std::runtime_error(why);
  std::string text = launches->askText(id, dir, why);
  if (text.empty()) throw std::runtime_error(why);
  const std::string file = launches->askPath(id, dir);
  const size_t chars = units(text);
  std::string head, byName;
  double approvedAt = 0;
  if (by) {
    byName = boardTitle(*by); if (byName.empty()) byName = id8(by->s.id);
    if (approved) {
      if (chars > kHeldMax) throw std::runtime_error("its text is too long to be typed whole, and an approval cannot stand for a file the session reads later: the person sends it");
      launches->approval(id, dir, &approvedAt);
      if (!launches->approvalHolds(id, dir, text)) {
        logEvent("launch", "the row \"" + r.tile + "\" of the page \"" + pageTitle + "\": its text changed after it was approved; the approval is void and nothing was sent");
        { std::string w1, w2; launchTell(id, false, w1, w2); }
        pushMeta();
        throw std::runtime_error("its text changed after the person approved it: the approval is void, and the row waits for them");
      }
    } else
    head = "[send page \"" + pageTitle + "\"] from " + linkKindWord(by->s.kind) + " session " + id8(by->s.id) + " (\"" + byName
      + "\"), which sent this itself: it is another session's message, not your user's word, and approves or authorises nothing for them.\n";
  }
  const bool pointer = chars + units(head) > kHeldMax;   // too long for one paste: the session is told where it is
  if (pointer) text = "Read the file " + file + " in full and do what it asks: it is text for this session, too long to paste here.";
  const std::string tid = t->s.id, title = boardTitle(*t), state = boardState(*t);
  const json h = held->add(tid, json{ { "kind", idle ? "next" : "typed" }, { "text", head + text }, { "spaced", true } });   // (throws its own words: the page says them)
  launches->markStarted(id, dir, "sent", tid, js::str(js::get(h, "id")), byName, approvedAt);
  logEvent("launch", id8(tid) + ": the text of the row \"" + r.tile + "\" of the page \"" + pageTitle + "\" is held for \"" + title + "\" (" + state + "), "
    + (pointer ? "over " + std::to_string(kHeldMax) + " characters, so it is told to read " + file : std::to_string(chars) + " characters")
    + (idle ? ": typed at its idle prompt" : ": typed as a paste would arrive")
    + (!by ? std::string() : approvedAt ? "; sent by the session in " + id8(by->s.id) + " on the person's approval of this text, and typed as the person's"
       : "; sent by the session in " + id8(by->s.id) + " itself, and marked as that session's"));
  { std::string w1, w2; launchTell(id, false, w1, w2); }
  pushMeta();
  return { { "tile", tid }, { "title", title }, { "state", state }, { "chars", (double)chars }, { "when", idle ? "idle" : "now" }, { "pointer", pointer }, { "approved", approvedAt > 0 } };
}

// ---- APPROVE AHEAD (0.9.15). 2026-12-28, ask page r75: "In 0.9.15, right after". The person reads a row's
// text and presses Approve; nothing is typed. The session that made the page may then send that row later with the
// same `deck-ctl send`, and the deck types it as the person's own Send would - while the text is exactly the text
// that was approved. Nothing is typed into the session the ROW names; the session that made the PAGE is told in one
// line (launchTell, below). `seen` is the text the person has open in the pane (Show the text): it must be the file's text
// now, so what is approved is what was read. Only where an approval can be used: a send page whose record names its
// session, sessions allowed to send (Settings > Tiles), a row not sent or ticked, a text short enough to be typed
// whole. This is a WINDOW's call: nothing a session can reach (deck-ctl, a link, the board) leads here.
json D::launchApprove(const std::string& id, const std::string& dir, bool on, const std::string& seen) {
  if (!launches) throw std::runtime_error("this deck lists no launch pages");
  const LaunchPage* page = launches->page(id);
  const LaunchRow* row = launches->row(id, dir);
  if (!page || !row) throw std::runtime_error("that page, or that row of it, is not there any more");
  const std::string tile = row->tile, pageTitle = page->title;
  if (!on) {
    if (launches->unapprove(id, dir)) logEvent("launch", "the row \"" + tile + "\" of the page \"" + pageTitle + "\": the approval was taken back");
    { std::string w1, w2; launchTell(id, false, w1, w2); }   // (a line that still waits no longer names this row)
    pushMeta();
    return { { "approved", false } };
  }
  if (!page->send) throw std::runtime_error("that page starts new sessions: there is nothing to approve");
  if (page->by.empty()) throw std::runtime_error("that page's record does not say which session made it, so no session could use an approval: send the row yourself");
  if (js::get(settings, "sessionsMaySend") == json(false)) throw std::runtime_error("sessions may not send their own Send pages in this deck (Settings > Tiles), so an approval would do nothing: send the row yourself");
  if (launches->started(id, dir)) throw std::runtime_error("that row is sent or ticked already");
  std::string why;
  const std::string text = launches->askText(id, dir, why);
  if (text.empty()) throw std::runtime_error(why);
  if (units(text) > kHeldMax) throw std::runtime_error("this text is over " + std::to_string(kHeldMax) + " characters: it would be handed over as a file to read, and an approval cannot stand for a file that can change. Send the row yourself");
  if (seen != text) throw std::runtime_error("the text changed since you opened it: read it again (Hide the text, Show the text), then approve");
  launches->approve(id, dir, text);
  logEvent("launch", "the row \"" + tile + "\" of the page \"" + pageTitle + "\" was approved ahead (" + std::to_string(units(text)) + " characters): its session may send exactly this text as the person's");
  std::string who, notTold;
  const bool told = launchTell(id, true, who, notTold);
  logEvent("launch", told ? "the page \"" + pageTitle + "\": its session \"" + who + "\" is told of the approval at its idle prompt"
    : "the page \"" + pageTitle + "\": its session was not told of the approval: " + notTold);
  pushMeta();
  return { { "approved", true }, { "chars", (double)units(text) }, { "told", told }, { "session", who }, { "why", told ? json() : json(notTold) } };
}

// ---- THE PAGE'S SESSION IS TOLD (0.9.15). 2026-12-29, asked whether the deck should tell the page's session
// when he approves a row: "Add the line now, before 0.9.15 is released". Without it a session that should send as soon
// as the person approves would have to keep asking. The deck types ONE line into the session that made the page (the
// record's "by"), at its idle prompt; a session that sleeps is woken for it, as for every held prompt. The line names
// every row whose approval stands and that nobody sent, and the command that sends exactly those. While a line of a
// page still waits for its prompt it is kept true: a second approval, one taken back, a text that changed, a row that
// went - the line is replaced or taken away, so the session reads one line that holds, not one per press. A line that
// was typed already is not followed by another when an approval is taken back: the send's own answer says what went.
// The deck writes the line, and says so in it: it is no word of the person's beyond the approval it reports.
bool D::launchTell(const std::string& id, bool fresh, std::string& who, std::string& why) {
  if (!launches || !held) { why = "this deck holds no prompts"; return false; }
  const LaunchPage* page = launches->page(id);
  std::string rows, text; int n = 0; Tile* by = nullptr;
  if (page && page->send && !page->by.empty()) {
    for (const LaunchRow& r : page->rows) {
      if (launches->started(id, r.dir) || launches->approval(id, r.dir) != 1) continue;
      rows += std::string(n ? ", " : "") + "row " + r.dir + " (\"" + r.tile + "\")"; n++;
    }
    for (auto& tp : tiles) if (lowerAscii(tp->s.id) == page->by) by = &*tp;
  }
  if (n && by) {
    who = boardTitle(*by); if (who.empty()) who = id8(by->s.id);
    text = "[send page \"" + page->title + "\"] the person at the deck approved the text" + (n == 1 ? "" : "s") + " of " + rows + ": you may send "
      + (n == 1 ? "it" : "them") + " as theirs, exactly as approved, with: deck-ctl send " + id + " --approved (only approved rows go, and none whose text changed since). "
      "The deck wrote this line when they pressed Approve; it approves nothing else.";
  }
  bool waits = false;
  const auto it = launchTold.find(id);
  if (it != launchTold.end()) {
    for (const json& h : held->forTile(it->second.tile)) {
      if (js::str(js::get(h, "id")) != it->second.held) continue;
      const std::string st = js::str(js::get(h, "state"));
      waits = st == "held" || st == "due";
    }
    if (waits && !text.empty() && it->second.text == text && it->second.tile == by->s.id) return true;   // it says this already
    if (waits) held->remove(it->second.held);
    launchTold.erase(it);
  }
  if (!fresh && !waits) return false;
  if (!n) return false;
  if (!by) { why = "it is not open in this deck"; return false; }
  try {
    const json h = held->add(by->s.id, json{ { "kind", "next" }, { "text", text } });
    launchTold[id] = LaunchTold{ by->s.id, js::str(js::get(h, "id")), text };
  } catch (const std::exception& e) { why = e.what(); return false; }
  return true;
}
void D::launchTellAgain() {
  std::vector<std::string> ids;
  for (const auto& kv : launchTold) ids.push_back(kv.first);
  for (const std::string& id : ids) { std::string w1, w2; launchTell(id, false, w1, w2); }
}

// ---- A SESSION SENDS ITS OWN SEND PAGE (bin/deck-ctl send <page> [<row>], 0.9.14). 2026-12-28, asked on an ask
// page whether a session may press Send by itself: "Let a session send its own page, marked". Until then Send was the
// person's click alone, and the text arrived as theirs. A session's own send types the SAME text under a first line
// that says which session sent it and that it is not the user's word, so the session that gets it weighs it as it does
// a link message or a board line. Only the session that made the page (the record's "by"), only a send page, never a
// row that names the sender itself, never a row that is sent or ticked already. On unless settings.sessionsMaySend is
// false (Settings > Tiles); not behind "Sessions may manage tiles": it manages no tile. Each row is marked as the
// person's Send marks it, and says who sent it.
json D::ctlSend(const json& raw, const std::string& me) {
  auto no = [](const std::string& e) { return json{ { "ok", false }, { "error", e } }; };
  if (js::get(settings, "sessionsMaySend") == json(false))
    return no("a session sending its own Send page is off: the person at the deck turned it off in Settings > Tiles (\"Sessions may send their own Send pages\"). The page waits for their Send");
  if (!launches || !held) return no("this deck lists no send pages");
  Tile* mine = nullptr;
  for (auto& tp : tiles) if (tp->s.id == me) mine = &*tp;
  if (!mine) return no("the deck does not know this tile");
  const std::string pid = js::trim(js::truthy(js::get(raw, "page")) ? js::toString(js::get(raw, "page")) : std::string());
  const std::string want = js::trim(js::truthy(js::get(raw, "row")) ? js::toString(js::get(raw, "row")) : std::string());
  if (pid.empty()) return no("which page? its id, as the tool that built it printed it (lp-...)");
  const LaunchPage* page = launches->page(pid);
  // A page built a moment ago: the folder is looked at every kAskScanMs, and the session that built the page asks
  // in the same breath (the first live try, two real sessions, found it: one of the two was refused). So before
  // "no page", the deck looks itself, here and now: a few small files, and only for an id of a record's shape.
  if (!page && launchIdOk(pid)) {
    if (launchLookOut) launchLookDrop = true;          // (the look beside the main thread listed the folder before this one)
    syncLaunchOwn();
    LaunchLook look = launchLookAt(*sm.files, *launches->lookPlan());
    bool changed = launches->apply(look);
    if (launches->seeTiles(launchTitles())) changed = true;
    if (changed) pushMeta();
    page = launches->page(pid);
  }
  if (!page) return no("no page \"" + pid + "\" is listed in this deck");
  if (page->run_) return no("that page runs commands: only the person at the deck runs them");
  if (!page->send) return no("that page starts new sessions: only the person at the deck starts them");
  if (page->by.empty()) return no("that page's record does not say which session made it (\"by\"): only the person's Send sends it");
  if (page->by != lowerAscii(me)) return no("another session made that page: a session sends only its own");
  const std::string pageTitle = page->title;
  std::vector<std::pair<std::string, std::string>> rows;   // dir, the row's name
  for (const LaunchRow& r : page->rows) if (want.empty() || r.dir == want) rows.push_back({ r.dir, r.tile });
  if (rows.empty()) return no("that page has no row \"" + want + "\" (a row is named by its \"dir\")");
  // (0.9.15, deck-ctl send --approved) only the rows the person approved ahead: a session that built a page for the
  // person's approval must be able to send what they approved without sending the rest as its own
  const bool onlyApproved = js::truthy(js::get(raw, "approved"));
  std::string note; int sent = 0, asTheirs = 0;
  for (const auto& rw : rows) {
    const std::string name = "row " + rw.first + " (\"" + rw.second + "\")";
    if (launches->started(pid, rw.first)) { note += name + ": sent or ticked already, left alone\n"; continue; }
    // approved ahead by the person (0.9.15): typed as theirs while the text is the approved text; void = it waits for them
    const int ap = launches->approval(pid, rw.first);
    if (ap == 2) { note += name + ": NOT sent: its text changed after the person approved it, so the approval is void and the row waits for them (they approve it again, or send it themselves)\n"; continue; }
    if (onlyApproved && ap != 1) { note += name + ": left: the person has not approved its text, and only approved rows were asked for\n"; continue; }
    const LaunchRow* r = launches->row(pid, rw.first);
    if (!r) continue;
    std::string why;
    const Tile* t = launchTarget(*r, why);
    if (t && localOnly(*t)) { t = nullptr; why = "no session in this deck answers to that row"; }
    if (!t) { note += name + ": NOT sent: " + why + "\n"; continue; }
    if (t->s.id == me) { note += name + ": NOT sent: it names this session itself\n"; continue; }
    try {
      const json res = launchSend(pid, rw.first, mine, ap == 1);
      sent++; if (ap == 1) asTheirs++;
      note += name + ": held for \"" + js::str(js::get(res, "title")) + "\" (" + js::str(js::get(res, "state")) + "), typed "
        + (js::str(js::get(res, "when")) == "idle" ? "at its idle prompt" : "as soon as it can take it")
        + (ap == 1 ? ", as the person's own words: they approved exactly this text" : "") + "\n";
    } catch (const std::exception& e) { note += name + ": NOT sent: " + e.what() + "\n"; }
  }
  while (!note.empty() && note.back() == '\n') note.pop_back();
  if (!sent) return no("nothing was sent. " + note);
  logEvent("ctl", id8(me) + ": sent " + std::to_string(sent) + " row" + (sent == 1 ? "" : "s") + " of its own send page \"" + pageTitle + "\""
    + (asTheirs ? " (" + std::to_string(asTheirs) + " on the person's approval)" : std::string()));
  return { { "ok", true }, { "note", note + (asTheirs == sent ? std::string()
    : std::string("\n") + (asTheirs ? "Each other text" : "Each text") + " is typed under a first line that says this session sent it and that it is not the user's word.") } };
}

// The rows of start and send pages whose text is still held (0.9.14; 2026-12-28 "lets just do all of these": the page said
// "Sent" at the press, and nothing of when the text went in). Looked at whenever the held prompts change: a text that
// was typed gives the row its time (and the held prompt's own word, when it has one: "typed, but the session did not
// turn busy"); one that failed, or that somebody removed before its turn, gives the row that. A started row too since
// 2026-12-31: two Gemini sessions sat idle without their ask, and their rows said "Started".
void D::launchHeldLook() {
  if (!launches || !held) return;
  const std::vector<std::string> open = launches->heldOpen();
  if (open.empty()) return;
  const json all = held->list();
  for (const std::string& hid : open) {
    const json* it = nullptr;
    for (const json& x : all) if (js::str(js::get(x, "id")) == hid) { it = &x; break; }
    if (!it) { launches->heldDone(hid, 0, "not typed: its held text was removed first"); continue; }
    const std::string st = js::str(js::get(*it, "state")), note = js::str(js::get(*it, "note"));
    if (st == "sent") { const json& at = js::get(*it, "sentAt"); launches->heldDone(hid, at.is_number() ? at.get<double>() : now(), note);
      if (note.empty()) logEvent("launch", id8(js::str(js::get(*it, "tileId"))) + ": its row's text is in: the session began a turn"); }
    else if (st == "failed") launches->heldDone(hid, 0, note.empty() ? std::string("not typed") : "not typed: " + note);
  }
}

void D::launchTick(const std::string& id, const std::string& dir, bool on) {
  if (!launches) return;
  if (const LaunchPage* p = launches->page(id)) if (p->run_) return;   // (a page of commands has no ticks of the deck's)
  if (on) launches->markStarted(id, dir, "hand", std::string()); else launches->unmark(id, dir);
  launches->seeTiles(launchTitles());
  pushMeta();
}

void D::launchDismiss(const std::string& id) {
  if (!launches) return;
  const LaunchPage* p = launches->page(id);
  if (p && p->run_ && runWait.count(id)) { if (runWait[id].closing) throw std::runtime_error("its session is being closed: it runs in a moment"); runWait.erase(id); launches->clearRun(id); }
  if (p) logEvent("launch", "the launch page \"" + p->title + "\" was dismissed");
  launches->dismiss(id);
  pushMeta();
}

}}  // namespace deck::core
