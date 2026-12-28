// core/deck/deck_launch.cpp — session launch pages on Deck::Impl (launchpages.hpp says what they are): the look at
// their folder, meta.launches, and what a row's buttons do - Start (a new tile on the row's account, named for the
// row, its ask typed at its first prompt), the ask to copy or show, the tick by hand, the page dismissed. And the
// second kind, text for sessions that already run: which session a row is for, and Send.
#include "deck_impl.hpp"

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

void D::launchScanTick() {
  if (!launches || launchLookOut) return;
  const std::shared_ptr<LaunchLookPlan> plan = launches->lookPlan();
  const std::shared_ptr<LaunchLook> look = std::make_shared<LaunchLook>();
  Files* files = sm.files;
  const double asked = now();
  const auto then = [this, look] {
    if (!launches) return;
    bool changed = launches->apply(*look);
    if (launches->seeTiles(launchTitles())) changed = true;
    if (changed) pushMeta();
  };
  launchLookOut = lookBeside([files, plan, look] { *look = launchLookAt(*files, *plan); },
    [this, then, asked](bool ran) { launchLookOut = false; slowLookSaid("the launch pages' folder", asked); if (ran) then(); });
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

// A start row that is not for Claude ("ai" in the record): the account its tile would start on, as the panes show a
// Claude row's, or why this deck starts none. The row's "account" is the Gemini or Codex account's id or label in
// Settings > Accounts (case ignored); a row that names none means the only one. Never a guess between two.
json D::launchAgent(const LaunchRow& r, std::string& why) const {
  why.clear();
  if (r.ai == "grok") { why = "A Grok session is started by hand (Start opens Claude, Gemini and Codex tiles)"; return json(); }
  if (r.ai != "agy" && r.ai != "codex") { why = "The row is for \"" + (r.ai.empty() ? std::string() : r.ai.substr(1)) + "\", which is no kind of session this deck starts"; return json(); }
  const bool gem = r.ai == "agy";
  const std::string name = gem ? "Gemini" : "Codex";
  if (!(gem ? agyOn() : codexOn())) {
    why = (gem ? agyExePath.empty() : codexExePath.empty()) ? name + " is not installed on this computer"
      : !opt.allowClaude ? "Starting sessions is switched off in this deck" : name + " tiles are switched off in Settings";
    return json();
  }
  const std::string want = lowerAscii(js::trim(r.account));
  const json list = gem ? agy::accountsView(js::get(settings, "agy")) : agentAccountsView("codex");
  json hit;
  if (want.empty()) {
    hit = gem ? agy::onlyAccount(js::get(settings, "agy")) : agentAccountFor("codex", std::string());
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
  return launches->view([this](const std::string& name) -> json {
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
    return json{ { "acct", a.is_object() ? a : json() }, { "why", why.empty() ? json() : json(why) } };
  });
}

std::string D::launchStart(const json& spec) {
  if (!launches) throw std::runtime_error("this deck lists no launch pages");
  const json& l = js::get(spec, "launch");
  const std::string id = js::str(js::get(l, "id")), dir = js::str(js::get(l, "dir"));
  const LaunchPage* page = launches->page(id);
  const LaunchRow* row = launches->row(id, dir);
  if (!page || !row) throw std::runtime_error("that launch page, or that row of it, is not there any more");
  if (!opt.allowClaude) throw std::runtime_error("starting Claude sessions is switched off in the native local deck (allowClaude)");
  if (page->send) throw std::runtime_error("that page is text for sessions that already run: it starts none (Send types a row's text into its session)");
  const LaunchRow r = *row;                            // (a look may replace the page while the tile starts)
  { const auto titles = launchTitles(); const auto live = titles.find(r.tile);
    if (live != titles.end()) throw std::runtime_error("a tile named \"" + r.tile + "\" is open already"); }
  // a row for a Gemini or Codex session (the record's "ai"): its own kind of tile, on that program's account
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
  // (a Gemini or Codex tile starts on its program's own model: the row's words are not one of the deck's list, and
  // its name in the deck is the tile's title below - neither program takes a name at its start)
  if (!other) {
    launchModel(r.model, sp.model, sp.effort, &models);
    sp.name = sessionName(r.tile);                     // the session's own name from its first moment (no /rename to type)
  }
  { const json& c = js::get(spec, "cols"); const json& rw = js::get(spec, "rows");
    if (c.is_number() && rw.is_number() && c.get<double>() >= 2 && c.get<double>() <= 1000 && rw.get<double>() >= 1 && rw.get<double>() <= 500) { sp.cols = (int)c.get<double>(); sp.rows = (int)rw.get<double>(); } }
  const std::string tid = spawnTile(sp, nullptr);
  Tile* t = tileById(tid);
  if (!t) throw std::runtime_error("the session did not start");
  t->s.userTitle = r.tile;                             // the tile's name at once; the session's own name went with its start (--name)
  if (!sp.model.empty()) t->s.model = sp.model;        // the row's model and effort are the tile's own from here on (tilemodel.hpp)
  if (!sp.effort.empty()) t->s.effort = sp.effort;
  try { if (held) held->add(tid, json{ { "kind", "next" }, { "text", ask } }); }
  catch (const std::exception& e) { logEvent("launch", id8(tid) + ": \"" + r.tile + "\" was started, but its ask was not held for it: " + e.what()); }
  launches->markStarted(id, dir, "deck", tid);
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
json D::launchSend(const std::string& id, const std::string& dir) {
  if (!launches) throw std::runtime_error("this deck lists no launch pages");
  const LaunchPage* page = launches->page(id);
  const LaunchRow* row = launches->row(id, dir);
  if (!page || !row) throw std::runtime_error("that page, or that row of it, is not there any more");
  if (!page->send) throw std::runtime_error("that page starts new sessions: it sends nothing to one that runs");
  if (!held) throw std::runtime_error("this deck holds no prompts");
  const LaunchRow r = *row; const bool idle = page->idle; const std::string pageTitle = page->title;
  std::string why;
  Tile* t = launchTarget(r, why);
  if (!t) throw std::runtime_error(why);
  std::string text = launches->askText(id, dir, why);
  if (text.empty()) throw std::runtime_error(why);
  const std::string file = launches->askPath(id, dir);
  const size_t chars = units(text);
  const bool pointer = chars > kHeldMax;               // too long for one paste: the session is told where it is
  if (pointer) text = "Read the file " + file + " in full and do what it asks: it is text for this session, too long to paste here.";
  const std::string tid = t->s.id, title = boardTitle(*t), state = boardState(*t);
  held->add(tid, json{ { "kind", idle ? "next" : "typed" }, { "text", text } });   // (throws its own words: the page says them)
  launches->markStarted(id, dir, "sent", tid);
  logEvent("launch", id8(tid) + ": the text of the row \"" + r.tile + "\" of the page \"" + pageTitle + "\" is held for \"" + title + "\" (" + state + "), "
    + (pointer ? "over " + std::to_string(kHeldMax) + " characters, so it is told to read " + file : std::to_string(chars) + " characters")
    + (idle ? ": typed at its idle prompt" : ": typed as a paste would arrive"));
  pushMeta();
  return { { "tile", tid }, { "title", title }, { "state", state }, { "chars", (double)chars }, { "when", idle ? "idle" : "now" }, { "pointer", pointer } };
}

void D::launchTick(const std::string& id, const std::string& dir, bool on) {
  if (!launches) return;
  if (on) launches->markStarted(id, dir, "hand", std::string()); else launches->unmark(id, dir);
  launches->seeTiles(launchTitles());
  pushMeta();
}

void D::launchDismiss(const std::string& id) {
  if (!launches) return;
  const LaunchPage* p = launches->page(id);
  if (p) logEvent("launch", "the launch page \"" + p->title + "\" was dismissed");
  launches->dismiss(id);
  pushMeta();
}

}}  // namespace deck::core
