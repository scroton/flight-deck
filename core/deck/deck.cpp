// core/deck/deck.cpp — see deck.hpp. Each function names the main.js / lib/phone.js function it ports; the comments
// there say why a rule exists, so they are not repeated here.
#include "deck_impl.hpp"
#include "agybridge.hpp"
#include "agentmodel.hpp"
#include "onedeck.hpp"
#include "platform.hpp"
#include "agentsleep.hpp"
#include "version.hpp"                                // the number people see and the build: getSettings' last line

#include <algorithm>
#include <cstdio>
#include <stdexcept>

namespace deck { namespace core {

// main.js TERMINAL_REPLY: input a terminal makes on its own (focus, cursor / device reports, OSC answers, mouse)
bool terminalReply(const std::string& s) {
  if (s.empty()) return false;
  size_t i = 0;
  while (i < s.size()) {
    if (s[i] != '\x1b' || i + 1 >= s.size()) return false;
    if (s[i + 1] == ']') {                                   // ESC ] … (BEL | ESC \)
      size_t j = i + 2;
      while (j < s.size() && s[j] != '\x07' && s[j] != '\x1b') j++;
      if (j < s.size() && s[j] == '\x07') { i = j + 1; continue; }
      if (j + 1 < s.size() && s[j] == '\x1b' && s[j + 1] == '\\') { i = j + 2; continue; }
      return false;
    }
    if (s[i + 1] != '[' || i + 2 >= s.size()) return false;
    const char c = s[i + 2];
    if (c == 'I' || c == 'O') { i += 3; continue; }
    if (c == '<') {                                          // ESC [ < digits/; M|m
      size_t j = i + 3; while (j < s.size() && ((s[j] >= '0' && s[j] <= '9') || s[j] == ';')) j++;
      if (j > i + 3 && j < s.size() && (s[j] == 'M' || s[j] == 'm')) { i = j + 1; continue; }
      return false;
    }
    if (c == 'M') {                                          // ESC [ M + three characters
      size_t j = i + 3; int n = 0;
      while (n < 3 && j < s.size()) { js::nextCodePoint(s, j); n++; }
      if (n == 3) { i = j; continue; }
      return false;
    }
    { size_t j = i + 2;                                      // ESC [ [?>]? [digits;]* (R|c|n)
      if (j < s.size() && (s[j] == '?' || s[j] == '>')) j++;
      while (j < s.size() && ((s[j] >= '0' && s[j] <= '9') || s[j] == ';')) j++;
      if (j < s.size() && (s[j] == 'R' || s[j] == 'c' || s[j] == 'n')) { i = j + 1; continue; }
      return false; }
  }
  return true;
}

using D = Deck::Impl;

// ---------------------------------------------------------------- small things
layout::Grid D::grid() const {
  layout::Grid g; const json& v = js::get(settings, "grid");
  if (js::get(v, "rows").is_number()) g.rows = js::get(v, "rows").get<int>();
  if (js::get(v, "cols").is_number()) g.cols = js::get(v, "cols").get<int>();
  return g;
}
json D::gridJson() const { return js::truthy(js::get(settings, "grid")) ? js::get(settings, "grid") : json{ { "rows", 2 }, { "cols", 2 } }; }
std::string D::driver() const { return js::truthy(js::get(settings, "driver")) ? js::toString(js::get(settings, "driver")) : "auto"; }

int D::setTimer(double ms, std::function<void()> fn, double every) {
  timers.push_back({ nextTimer, now() + ms, every, std::move(fn) });
  return nextTimer++;
}
void D::clearTimer(int id) { timers.erase(std::remove_if(timers.begin(), timers.end(), [&](const Timer& t) { return t.id == id; }), timers.end()); }
void D::runTimers() {
  for (int guard = 0; guard < 1000; guard++) {
    const double at = now();
    int pick = -1; double best = 0;
    for (size_t i = 0; i < timers.size(); i++) if (timers[i].due <= at && (pick < 0 || timers[i].due < best || (timers[i].due == best && timers[i].id < timers[(size_t)pick].id))) { pick = (int)i; best = timers[i].due; }
    if (pick < 0) return;
    Timer t = timers[(size_t)pick];
    if (t.every > 0) timers[(size_t)pick].due = at + t.every; else timers.erase(timers.begin() + pick);
    t.fn();
    if (down) return;
  }
}

// ---------------------------------------------------------------- entries (main.js wins / winEntries / allEntries)
std::vector<Entry*> D::winEntries() { std::vector<Entry*> v; for (auto& e : entries) if (!e->remote) v.push_back(e.get()); return v; }
std::vector<Entry*> D::allEntries() { std::vector<Entry*> v = winEntries(); for (auto& e : entries) if (e->remote) v.push_back(e.get()); return v; }
static bool holds(const layout::LayoutMap& l, const std::string& id) { for (const auto& kv : l) if (kv.first == id) return true; return false; }
std::vector<remoterule::Entry> D::ruleEntries(const std::vector<Entry*>& list) const {
  std::vector<remoterule::Entry> out;
  for (const Entry* e : list) {
    remoterule::Entry r; r.index = e->index; r.remote = e->remote; r.shown = e->shown; r.hidden = e->hidden; r.visible = winVisible(*e);
    for (const auto& kv : e->layout) r.layout.push_back(kv.first);
    out.push_back(std::move(r));
  }
  return out;
}
// Which window's layout holds this tile (R5's mark, the toast's window to raise). Under the remote-desk rule: one of the
// deck's OWN windows, never a remote desk (remoterule::holder); with remoteDeskIsAWindow, any entry.
Entry* D::windowHolding(const std::string& id) {
  if (opt.remoteDeskIsAWindow) { for (Entry* e : allEntries()) if (holds(e->layout, id)) return e; return nullptr; }
  const std::vector<Entry*> own = winEntries();
  const int at = remoterule::holder(id, ruleEntries(own));
  return at < 0 ? nullptr : own[(size_t)at];
}
void D::sendToEntry(Entry* e, const std::string& name, const json& payload) { if (e) send(e->client, { { "t", "event" }, { "name", name }, { "payload", payload } }); }
void D::deskEvent(const std::string& name, const json& payload) { for (auto& c : clients) if (c->remote && c->desk) send(c->id, { { "t", "event" }, { "name", name }, { "payload", payload } }); }
void D::toWindows(const json& frame) { for (auto& c : clients) if (!c->remote) send(c->id, frame); }
// (a frame about a tile that never leaves this computer goes to its windows only: deck_own.cpp localOnly)
void D::toAll(const json& frame) { const bool local = localOnlyId(js::str(js::get(frame, "id"))); for (auto& c : clients) if (!c->remote || !local) send(c->id, frame); }
json D::layoutJson(const layout::LayoutMap& l) const { json o = json::object(); for (const auto& kv : l) o[kv.first] = kv.second; return o; }
json D::windowsState() {
  std::vector<Entry*> w = winEntries();
  std::stable_sort(w.begin(), w.end(), [](Entry* a, Entry* b) { return a->index < b->index; });
  json out = json::array();
  for (Entry* e : w) out.push_back({ { "bounds", e->bounds }, { "layout", layoutJson(e->layout) } });
  // a deck with no window open (a headless server run) keeps what the file had, as the Electron deck's last
  // window closing leaves the file as it was
  if (w.empty()) return savedWindows;
  return out;
}

// ---------------------------------------------------------------- persistence (main.js saveState / loadSettings)
void D::saveState(const json& extra) {
  // Before the tiles are read the list in memory is empty, and saving it would empty the file. A window exists by then, and
  // the system may move it (a Mac whose screen the first window does not fit): windowBounds saves.
  if (!tilesRead || restoring(now())) return;
  json data = tilesStore->read();
  if (!data.is_object()) data = json::object();
  for (auto it = extra.begin(); it != extra.end(); ++it) data[it.key()] = it.value();
  data["groups"] = groups;
  if (ownGroups.empty()) data.erase("ownGroups"); else data["ownGroups"] = ownGroups;   // (deck_own.cpp localOnlyGroups)
  json list = json::array();
  for (const auto& tp : tiles) {
    const Tile& t = *tp;
    const bool claude = t.s.kind == "claude" && t.s.sessionId && !t.s.sessionId->empty();
    const bool cloudTile = t.s.kind == "cloud" && t.s.cloudId && !t.s.cloudId->empty();
    if (t.oneRun) continue;                              // it ran a page's commands: not started again after a restart (deck_run.cpp)
    const bool own = owntiles::isOwnKind(t.s.kind);      // a web tile, a program tile: always kept
    if (!claude && !cloudTile && !own && !agentKind(t.s.kind) && !(opt.persistShells && t.s.kind == "shell")) continue;
    json o = { { "id", t.s.id }, { "kind", t.s.kind }, { "account", optJ(t.s.account) }, { "sessionId", optJ(t.s.sessionId) }, { "cwd", t.s.cwd },
      { "pinned", t.s.pinned }, { "group", optJ(t.s.group) }, { "createdAt", numJ(t.createdAt) }, { "title", optJ(t.s.knownTitle) }, { "userTitle", optJ(t.s.userTitle) },
      { "asleep", t.s.asleep }, { "sleptAt", t.s.sleptAt != 0 ? numJ(t.s.sleptAt) : json() }, { "browser", t.s.browser ? json(*t.s.browser) : json() } };
    if (t.s.desk && !t.s.desk->empty()) o["desk"] = *t.s.desk;
    if (claude && !t.titleKept.empty() && t.s.sessionId && t.titleKeptFor == *t.s.sessionId) o["titleKept"] = { { "for", t.titleKeptFor }, { "title", t.titleKept } };   // keepBranchTitle
    if (claude && t.nameOverKnown && t.s.userTitle && !t.s.userTitle->empty()) o["nameOver"] = t.nameOver;   // renameWins
    if (t.s.kind == "claude") { o["model"] = optJ(t.s.model); o["effort"] = optJ(t.s.effort); }   // tilemodel.hpp: null = the account's default
    if (t.compactNoted) o["compactNoted"] = true;   // it had its note "think about compacting" for this fill (deck_more.cpp compactNudgeTick)
    if (t.compactNoted2) o["compactNoted2"] = true; // ...and the second, firmer one
    if (t.s.kind == "agy" && t.s.model && !t.s.model->empty()) o["model"] = *t.s.model;   // a Gemini tile's own model (agy.hpp storedModel); none = agy's default
    if ((t.s.kind == "codex" || t.s.kind == "grok") && t.s.model && !t.s.model->empty()) o["model"] = *t.s.model;   // a Codex or Grok tile's own model (agentmodel.hpp)
    if ((t.s.kind == "agy" || t.s.kind == "grok") && t.s.effort && !t.s.effort->empty()) o["effort"] = *t.s.effort;   // ...and a Gemini or Grok tile's own effort
    { const json p = pauses.saved(t.s.id); if (!p.is_null()) o["pause"] = p; }   // Pause / Pause until restart (pause.hpp)
    { const json a = auditors.saved(t.s.id); if (a.is_object()) for (auto it = a.begin(); it != a.end(); ++it) o[it.key()] = it.value(); }   // { auditor } | { child } (auditors.hpp)
    if (own) { o["ownId"] = t.ownId; o["ownName"] = t.s.ownName; }                       // its row in Settings, by id: never an address or a command
    if (t.s.kind == "cloud") o["cloudId"] = optJ(t.s.cloudId);
    if (t.s.kind == "agy") { o["conversationId"] = t.agyConversation.empty() ? json() : json(t.agyConversation);   // null = never prompted: starts afresh
      o["agyAccount"] = t.agyAccount.empty() ? json() : json(t.agyAccount);                                         // its Gemini account's id
      if (t.agyHomeKnown) o["agyHome"] = t.agyHome;                                                                 // ...and that account's home folder
      if (t.agyRemote) o["remoteControl"] = *t.agyRemote; }                                                          // its own remote control (none = as Settings)
    if (t.s.kind == "codex") o["codexSession"] = t.codexSession.empty() ? json() : json(t.codexSession);           // a Codex tile: null = never prompted: starts afresh
    if (t.s.kind == "codex" && t.codexAskAt > 0) o["codexAsked"] = { { "at", numJ(t.codexAskAt) }, { "question", t.codexAskText }, { "options", t.codexAskOptions } };   // a question of its own still open (+ its options: deck_keys.cpp)
    if (t.s.kind == "grok") o["grokSession"] = t.grokSession.empty() ? json() : json(t.grokSession);              // a Grok tile: the session it holds (resumed once its folder is there)
    if ((t.s.kind == "claude" || t.s.kind == "grok") && t.agyRemote) o["remoteControl"] = *t.agyRemote;            // its own remote control (2026-12-17; none = as its account)
    if (t.s.kind == "codex" || t.s.kind == "grok") {                                                                // its Codex / Grok account (2026-12-17) and that account's folder
      const std::string k = t.s.kind;
      o[k + "Account"] = t.agentAccount.empty() ? json() : json(t.agentAccount);
      if (t.agentHomeKnown) o[k + "Home"] = t.agentHome; }
    if (!t.accountDir.empty()) o["accountDir"] = t.accountDir;                                                      // a Claude tile: its account's folder
    list.push_back(o);
  }
  data["tiles"] = list;
  tilesStore->write(data);
  publishShared();                            // the shared layout follows this deck's tiles.json (onedeck.hpp)
}
void D::saveSettings() { sm.files->writeAtomic(settingsFile(), settings.dump(2, ' ', false, json::error_handler_t::replace)); publishShared(); }

void D::loadSettings() {
  json s = json::object();
  std::string text;
  const bool exists = sm.files->isFile(settingsFile());
  if (exists) {
    bool ok = sm.files->read(settingsFile(), text);
    if (ok) { if (text.compare(0, 3, "\xEF\xBB\xBF") == 0) text.erase(0, 3); json v = json::parse(text, nullptr, false); ok = !v.is_discarded(); if (ok) s = v; }
    if (!ok) sm.files->copy(settingsFile(), settingsFile() + ".unreadable-" + isoStamp(now()));     // keep what could not be read
  }
  settings = mergeSettings(defaults, s);
  // The driver's words. With the claim: 'desk' (the stored word before it) is 'office', anything else that is no
  // value is the default — in memory; the file takes the new word at the next save of any setting. Without it:
  // a file a deck WITH the claim wrote ('office', 'remote') is read back into this tree's three words, so this
  // deck never says a word its clients do not know.
  { const std::string m = driverrule::mode(js::get(settings, "driver"));
    if (opt.driverClaim) settings["driver"] = m.empty() ? js::get(defaults, "driver") : json(m);
    else settings["driver"] = m == "office" ? json("desk") : (m == "auto" || m == "phone") ? json(m) : js::get(defaults, "driver"); }
  loadOwnLists();                             // the person's own web pages and programs (deck_own.cpp)
  if (!js::truthy(js::get(js::get(settings, "phone"), "token"))) { settings["phone"]["token"] = sm.random->hex(8); saveSettings(); }
  if (!sm.files->isFile(settingsFile())) saveSettings();
}

// ---------------------------------------------------------------- accounts (lib/accounts.js + main.js refreshAccounts)
void D::loadAccounts() {
  std::string text;
  sm.files->read(aliasFile, text);
  accounts = parseAccounts(text, home, sm.env->os() == "win32");
  // a deck that may not write the keyword file (a test's, a host without the owner's switch) reads a file that names no
  // account as if the standard folder's line were there (explicitAccounts writes that line where it may)
  // (only where Claude Code is: with none on this computer there is no account of it to show; release 41)
  if (accounts.empty() && !opt.allowAccountEdit && claudeFound()) accounts = parseAccounts(aliasSeedLine(), home, sm.env->os() == "win32");
  syncCloudAccounts();                        // main.js refreshAccounts: `if (cloud) cloud.accounts = accounts`
}
// What refreshAccounts reads for one account: its sign-in's email (.claude.json) and whether its model is a 1M one
// (settings.json). Nothing of the deck's: any thread may (the minute's refresh is read beside the main thread since
// 2026-12-17: release 39 stalled on these reads three times, 12-14 to 12-17).
struct AccountFiles { json email; double contextWindow = 200000; json compact; };
// `state`: where its sign-in is written, in order (rules.hpp accountStateFiles: the standard folder's is ~/.claude.json first)
static AccountFiles readAccountFiles(Files& files, const std::string& dir, const std::vector<std::string>& state) {
  AccountFiles f;
  std::string text;
  for (const std::string& file : state) {
    if (!files.read(file, text)) continue;
    const json j = json::parse(text, nullptr, false);
    const json& e = js::get(js::get(j, "oauthAccount"), "emailAddress");
    if (js::truthy(e)) { f.email = e; break; }
  }
  if (files.read(joinPath(dir, "settings.json"), text)) {
    const json j = json::parse(text, nullptr, false);
    const json& m = js::get(j, "model");
    if (m.is_string() && lowerAscii(m.get<std::string>()).find("[1m]") != std::string::npos) f.contextWindow = 1000000;
    f.compact = claudeCompactConf(j);       // its auto-compact window: what a Claude tile's context is counted against
  }
  return f;
}
void D::refreshAccounts() {
  for (Account& a : accounts) applyAccountFiles(a, readAccountFiles(*sm.files, a.dir, accountStateFiles(a, home, sm.env->os() == "win32")));
}
void D::applyAccountFiles(Account& a, const AccountFiles& f) {
  a.email = f.email;
  a.contextWindow = f.contextWindow;
  a.compact = f.compact;
  a.key = a.email.is_string() ? a.email.get<std::string>() : a.id;
  // its label: the row's own ("id:<id>": two rows can sign in as the same person), else the one kept for its sign-in
  json ab = js::get(js::get(settings, "aliases"), ("id:" + a.id).c_str());
  if (!js::truthy(ab)) ab = js::get(js::get(settings, "aliases"), a.key.c_str());
  if (!js::truthy(ab)) ab = js::get(opt.labelFallback, a.key.c_str());   // none of its own: the labels the shell found (the Electron deck's)
  a.abbr = js::truthy(ab) ? ab : json();
  a.label = js::truthy(a.abbr) ? js::toString(a.abbr) : (a.email.is_string() ? a.email.get<std::string>() : a.id);
}
// The minute's refresh: the files read beside the main thread (lookBeside), applied here to each account that is still the
// same row (its id and its folder); without a quick worker, in place. A start, a Settings save and a reload read in place.
void D::refreshAccountsTick() {
  if (accountsLookOut) return;
  struct Want { std::string id, dir; std::vector<std::string> state; AccountFiles f; };
  const std::shared_ptr<std::vector<Want>> w = std::make_shared<std::vector<Want>>();
  for (const Account& a : accounts) w->push_back({ a.id, a.dir, accountStateFiles(a, home, sm.env->os() == "win32"), AccountFiles() });
  Files* files = sm.files;
  const double asked = now();
  accountsLookOut = lookBeside([files, w] { for (Want& x : *w) x.f = readAccountFiles(*files, x.dir, x.state); },
    [this, w, asked](bool ran) {
      accountsLookOut = false;
      slowLookSaid("the accounts' files", asked);
      if (!ran || down) return;
      for (Account& a : accounts) for (const Want& x : *w) if (x.id == a.id && x.dir == a.dir) { applyAccountFiles(a, x.f); break; }
    });
  if (!accountsLookOut) refreshAccounts();
}

// No provider has a built-in account (2026-12-08: "rather than gilligan + the rest"). The first start of a deck
// that keeps none turns what an earlier deck kept without a row into rows, once, and says so in the log:
//   Claude  the account in Claude Code's standard folder (~/.claude), which an earlier deck kept without a line (and hid
//           whenever the file named another), gets its line ONLY when the file names NO account at all:
//           `alias claude='claude'` (what that deck showed, under the id its tiles carry).
//           A file that names others gets nothing added (2026-12-09: "leave it out"). Releases 28-32 appended
//           `alias main='claude'`, labelled "main", when the standard folder held a sign-in; the reason given for it
//           (sessions living in that folder) were headless runs, and that folder can be the same sign-in and seat as
//           a listed account. A `main` line written by hand, or by one of those releases, is still read as a row like
//           the others (aliasLine / the parse are unchanged) and can be removed in Settings.
//   Gemini  the install in this user's own home (an earlier deck's built-in account, named by settings.agy.label)
//           becomes the first row of settings.agy.accounts (agy.hpp listAll).
// A tile that named no account gets its row's id when it is restored (restore).
void D::explicitAccounts() {
  bool changed = false;
  // With no Claude on this computer nothing of Claude's is written (release 41): not seeded, so a later start - or
  // claudeRecheck, when it is installed while the deck runs - seeds it then. An account the person adds is written.
  // `accountsSeeded` means "seeded once", never "never": a deck whose setup marked it seeded with no Claude there (the
  // installer for a person without Claude) still seeds when Claude comes and there is no keyword file at all. A file
  // the person emptied in Settings is theirs: left as it is.
  const bool seeded = js::get(settings, "accountsSeeded") == json(true);
  if (opt.allowAccountEdit && claudeFound() && (!seeded || (accounts.empty() && !sm.files->isFile(aliasFile)))) {
    if (accounts.empty()) {
      const std::string kw = "claude";
      std::string text; const bool had = sm.files->read(aliasFile, text);
      if (!had || text.empty()) text = aliasHeader(DECK_EDITION_PRODUCT);
      else if (text.back() != '\n') text += '\n';
      text += aliasLine(kw, "", true) + "\n";
      if (had) sm.files->copy(aliasFile, aliasFile + ".bak-" + isoStamp(now()));
      sm.files->write(aliasFile, text);
      loadAccounts();
      logEvent("accounts", "the keyword file named no account: wrote " + aliasLine(kw, "", true) + " in " + aliasFile + " (a row like the others now: Settings > Accounts)");
    }
    settings["accountsSeeded"] = true; changed = true;
  }
  // (in memory; the file takes it at the next save of any setting, as the driver's word does - the row's id comes from
  // the label, so it is the same at every start until then)
  if (js::get(js::get(settings, "agy"), "listed") != json(true)) {
    const json r = agy::listAll(js::get(settings, "agy"));
    settings["agy"] = r["agy"];
    if (!r["added"].is_null()) logEvent("accounts", "Gemini: the install in your own home is the account row \"" + js::str(r["added"]["id"]) + "\" now (label " + js::str(r["added"]["label"]) + ")");
  }
  if (agentAccountsFirstStart()) changed = true;   // Codex and Grok: the one account of an earlier deck is the first row (deck_accounts.cpp)
  rulesFirstStart();                          // what each account sees: an earlier deck's two lists become the table's first rows
  if (changed) saveSettings();
}
// a Gemini tile's row: the one named. A request that names none - a view of an earlier build, whose word for its
// built-in account was no id at all, or "default" - means the only row there is, else the row in agy's standard place
// (what that view meant). null = not in Settings: never another account's.
json D::agyAccountFor(const std::string& want) const {
  const json& set = js::get(settings, "agy");
  const json a = agy::accountOf(set, want);
  if (!a.is_null()) return a;
  if (!want.empty() && want != "default") return json();
  const json only = agy::onlyAccount(set);
  return !only.is_null() ? only : agy::standardOf(set);
}
json D::goneView(const Tile& t) const {
  if (!t.accountGone) return json();
  if (t.s.kind == "agy") return { { "id", t.agyAccount }, { "where", t.agyHomeKnown ? json(t.agyHome.empty() ? std::string("your own home folder") : t.agyHome) : json() } };
  if (t.s.kind == "codex" || t.s.kind == "grok") return { { "id", t.agentAccount }, { "where", t.agentHomeKnown ? json(t.agentHome.empty() ? std::string(t.s.kind == "codex" ? "~/.codex" : "~/.grok") : t.agentHome) : json() } };
  return { { "id", t.s.account ? *t.s.account : std::string() }, { "where", t.accountDir.empty() ? json() : json(t.accountDir) } };
}

// ---------------------------------------------------------------- transcripts + live status (the file reads)
// (free functions: the listings in deck_more.cpp run them on the shell's Worker too, with nothing of the deck's)
std::string findTranscriptIn(Files& files, const std::string& configDir, const std::string& sessionId) {
  if (configDir.empty() || sessionId.empty()) return std::string();
  const std::string projects = joinPath(configDir, "projects");
  for (const std::string& slug : files.list(projects)) {
    const std::string f = joinPath(joinPath(projects, slug), sessionId + ".jsonl");
    if (files.isFile(f)) return f;
  }
  return std::string();
}
std::string D::findTranscript(const std::string& configDir, const std::string& sessionId) const { return findTranscriptIn(*sm.files, configDir, sessionId); }
// A transcript grows by a few KB a turn, and those are read here, in place. What is long is the FIRST read of a session
// with a history (tens of MB: every tile at a start, a tile that takes another session), and parsing that held the
// deck's thread, so the window, for seconds (the stall logger, 2026-12-07: 5.1 s at a start of 22 tiles, 1.6 s in one
// ReadFile). So more than kTailInline bytes go to the shell's Worker when it has one: the tile keeps the tail it had
// (none of the history yet, on a first read: tailUnread) until the answer comes back through the pump.
static const uint64_t kTailInline = 256 * 1024;
static const uint64_t kTailChunk = 4 * 1024 * 1024;       // the worker reads this much at a time
void D::pollTail(Tile& t, double at) {      // TranscriptTail.poll()
  if (t.tailBusy) return;                   // the worker is reading it
  pollTailAt(t, at, sm.files->stat(t.tailFile), false);
}
// The same with the file's stat in hand. `beside` (the stat came from a look beside the main thread, tailLook): the
// few KB a turn added are read beside it too, and fed here when they arrive.
void D::pollTailAt(Tile& t, double at, const FileStat& st, bool beside) {
  if (!st.exists || st.isDir) return;
  const uint64_t size = st.size;
  if (size < t.tailOffset) { t.tailOffset = 0; t.tail->restart(); }
  if (size == t.tailOffset) return;
  if (sm.worker && size - t.tailOffset > kTailInline) { readTailOffThread(t, at); return; }
  if (beside && readTailBeside(t, size)) return;
  std::string bytes; uint64_t sizeNow = 0;
  if (!sm.files->readFrom(t.tailFile, t.tailOffset, bytes, &sizeNow)) return;
  if (bytes.size() > size - t.tailOffset) bytes.resize((size_t)(size - t.tailOffset));
  t.tailOffset += bytes.size();
  t.tail->feed(bytes.data(), bytes.size(), at);
}
void D::readTailOffThread(Tile& t, double at) {
  struct Read { session::TranscriptTail tail; uint64_t offset = 0; bool whole = false; double asked = 0; };
  const std::shared_ptr<Read> r = std::make_shared<Read>();
  r->tail = *t.tail; r->offset = t.tailOffset; r->asked = at;   // a copy: the worker touches nothing of the deck's
  t.tailBusy = true;
  const uint64_t job = t.tailJob = ++tailJobs;
  const std::string id = t.s.id, file = t.tailFile;
  const uint64_t from = t.tailOffset;
  Files* files = sm.files;
  const std::shared_ptr<bool> alive = tailAlive;
  sm.worker->run([r, files, file, at](const std::atomic<bool>& stop) {
    Read* const rd = r.get();
    files->readPieces(file, rd->offset, kTailChunk, [rd, at, &stop](const char* p, size_t n) { rd->offset += n; rd->tail.feed(p, n, at); return !stop.load(); });
    r->whole = !stop.load();
  }, [this, alive, r, id, file, from, job] {
    if (!*alive || down) return;
    Tile* t = tileById(id);
    if (!t || !t->tailBusy || t->tailJob != job) return;   // the tile went, or the read was taken back (readTailNow)
    t->tailBusy = false;
    // the tile's tail was dropped or begun again meanwhile (another session, a reset): this read is of something else
    if (!r->whole || !t->tail || t->tailFile != file || t->tailOffset != from) { if (t->tail && !t->tailFile.empty()) pollTail(*t, now()); return; }
    // (the deck log keeps how long the long ones took: what a start costs, now beside the main thread)
    if (r->offset - from >= 8 * 1024 * 1024) logEvent("tail", id8(id) + ": " + std::to_string((r->offset - from) / (1024 * 1024)) + " MB of its transcript read beside the main thread, "
      + js::numberText(js::round((now() - r->asked) / 100) / 10) + " s after it was asked for");
    *t->tail = std::move(r->tail); t->tailOffset = r->offset;
    pushMetaSoon();
  });
}
// A short stretch of a transcript (what a turn added), read on the quick worker and fed here. The tile is `tailBusy`
// meanwhile, as with a long read, so readTailNow can take it back. False = no quick worker: the caller reads in place.
bool D::readTailBeside(Tile& t, uint64_t size) {
  struct Read { std::string bytes; bool ok = false; };
  const std::shared_ptr<Read> r = std::make_shared<Read>();
  const uint64_t job = ++tailJobs;
  const std::string id = t.s.id, file = t.tailFile;
  const uint64_t from = t.tailOffset, want = size - from;
  Files* files = sm.files;
  if (!lookBeside([r, files, file, from, want] { uint64_t sizeNow = 0; r->ok = files->readFrom(file, from, r->bytes, &sizeNow); if (r->ok && r->bytes.size() > want) r->bytes.resize((size_t)want); },
    [this, r, id, file, from, job](bool ran) {
      Tile* t = tileById(id);
      if (!t || !t->tailBusy || t->tailJob != job) return;   // the tile went, or the read was taken back (readTailNow)
      t->tailBusy = false;
      if (!ran || !r->ok || !t->tail || t->tailFile != file || t->tailOffset != from) return;   // the next look reads it
      t->tailOffset += r->bytes.size();
      t->tail->feed(r->bytes.data(), r->bytes.size(), now());
      pushMetaSoon();
    })) return false;
  t.tailBusy = true; t.tailJob = job;
  return true;
}
// Every Claude tile's transcript, looked at beside the main thread (2026-12-08; until then a stat of each at every
// round of collectMeta, in place, and for a tile with no transcript yet a list of its account's projects and a stat in
// each): where the file is, when the tile has none yet, and how long it is now. What grew is then read (pollTailAt).
void D::tailLook() {
  if (tailLookOut) return;
  struct Want { std::string id, sid, dir, file; bool found = false; FileStat st; };
  const std::shared_ptr<std::vector<Want>> w = std::make_shared<std::vector<Want>>();
  for (auto& tp : tiles) {
    Tile& t = *tp;
    if (t.s.kind != "claude" || !t.s.sessionId || t.s.sessionId->empty() || t.tailBusy) continue;
    Want x; x.id = t.s.id; x.sid = *t.s.sessionId;
    if (t.tail) x.file = t.tailFile;
    else { const Account* acct = acctById(t.s.account); if (!acct) continue; x.dir = acct->dir; }
    w->push_back(std::move(x));
  }
  if (w->empty()) return;
  Files* files = sm.files;
  const double asked = now();
  tailLookOut = lookBeside([files, w] {
      for (Want& x : *w) {
        if (x.file.empty()) { x.file = findTranscriptIn(*files, x.dir, x.sid); x.found = !x.file.empty(); }
        if (!x.file.empty()) x.st = files->stat(x.file);
      }
    },
    [this, w, asked](bool ran) {
      tailLookOut = false;
      slowLookSaid("the transcripts' sizes", asked);
      if (!ran) return;
      const double at = now();
      bool made = false;
      for (const Want& x : *w) {
        Tile* t = tileById(x.id);
        if (!t || x.file.empty() || t->tailBusy || !t->s.sessionId || *t->s.sessionId != x.sid) continue;
        if (!t->tail) { if (!x.found) continue; t->tail.reset(new session::TranscriptTail()); t->tailFile = x.file; t->tailOffset = 0; made = true; }
        else if (t->tailFile != x.file) continue;
        pollTailAt(*t, at, x.st, true);
      }
      if (made) pushMetaSoon();
    });
}
void D::readTailNow(Tile& t) {
  if (liveQuick) {
    // the looks are beside the main thread: what the tile knows can be a look old, read or not. Its end is needed NOW
    // (a click: Pause, a move), so find and read it here, in place, whatever is out.
    if (!t.tail) {
      const Account* acct = acctById(t.s.account);
      const std::string f = acct && t.s.kind == "claude" && t.s.sessionId && !t.s.sessionId->empty() ? findTranscript(acct->dir, *t.s.sessionId) : std::string();
      if (f.empty()) return;
      t.tail.reset(new session::TranscriptTail()); t.tailFile = f; t.tailOffset = 0;
    }
  } else if (!t.tail || !t.tailBusy) return;
  t.tailBusy = false; t.tailJob = 0;        // the worker's answer finds no read of its number
  Worker* const w = sm.worker; sm.worker = nullptr;
  pollTail(t, now());
  sm.worker = w;
}
session::LiveMap readLiveOf(Files& files, ProcessList& procsIn, const std::vector<Account>& accounts, std::string* sig) {
  session::LiveMap map;
  for (const Account& a : accounts) {
    const std::string dir = joinPath(a.dir, "sessions");
    for (const std::string& n : files.list(dir)) {
      if (n.size() < 5 || n.compare(n.size() - 5, 5, ".json") != 0) continue;
      std::string text;
      if (!files.read(joinPath(dir, n), text)) continue;
      ProcessList* procs = &procsIn; char up = '?';
      map.add(a.id, text, [procs, &up](double pid) { const bool is = pid > 0 && procs->alive(pid); up = is ? '1' : '0'; return is; });
      if (sig) { sig->append(a.id); sig->push_back('\x1f'); sig->append(n); sig->push_back('\x1f'); sig->append(text); sig->push_back('\x1f'); sig->push_back(up); sig->push_back('\x1e'); }
    }
  }
  return map;
}
session::LiveMap D::readLive() const {
  D* const self = const_cast<D*>(this);
  if (liveHave && liveQuick) { if (!liveBusy && now() - liveAt >= kLiveEveryMs) self->refreshLive(); return liveKept; }
  // the first read of a run, and every read where the shell's worker takes no quick job: in place
  std::string sig;
  self->liveKept = readLiveOf(*sm.files, *sm.procs, accounts, &sig);
  self->liveSig = std::move(sig); self->liveHave = true; self->liveAt = now();
  self->refreshLive();                       // (finds out whether the worker takes quick jobs: liveQuick)
  return liveKept;
}
void D::refreshLive() {
  if (!sm.worker || liveBusy || down) return;
  struct Read { session::LiveMap map; std::string sig; };
  const std::shared_ptr<Read> r = std::make_shared<Read>();
  Files* files = sm.files; ProcessList* procs = sm.procs;
  const std::vector<Account> accts = accounts;   // a copy: the worker touches nothing of the deck's
  const std::shared_ptr<bool> alive = tailAlive;
  const double asked = now();
  liveQuick = sm.worker->runQuick([r, files, procs, accts](const std::atomic<bool>& stop) { if (!stop.load()) r->map = readLiveOf(*files, *procs, accts, &r->sig); },
    [this, alive, r, asked] {
      if (!*alive || down) return;
      liveBusy = false;
      const double at = now();
      // a slow disk is said, once a minute at most: the next freeze, or its absence, has its reason in the log
      if (at - asked >= 1000 && at - liveSlowSaidAt >= 60000) { liveSlowSaidAt = at; logEvent("disk", "the sessions' status files took " + js::numberText(js::round((at - asked) / 100) / 10) + " s to read (beside the main thread)"); }
      const bool changed = r->sig != liveSig;
      liveKept = std::move(r->map); liveSig = std::move(r->sig); liveAt = at;
      if (changed) pushMetaSoon();
    });
  if (liveQuick) liveBusy = true;
}
void D::liveTick() { if (liveHave && liveQuick && !liveBusy && !down && now() - liveAt >= kLiveEveryMs) refreshLive(); }
bool D::lookBeside(std::function<void()> look, std::function<void(bool)> then) {
  if (!sm.worker || !liveQuick || down) return false;
  const std::shared_ptr<bool> alive = tailAlive;
  const std::shared_ptr<bool> ran = std::make_shared<bool>(false);
  return sm.worker->runQuick([look, ran](const std::atomic<bool>& stop) { if (stop.load()) return; look(); *ran = true; },
    [this, alive, ran, then] { if (!*alive || down) return; then(*ran); });
}
void D::slowLookSaid(const char* what, double asked) {
  const double at = now();
  if (at - asked < 1000 || at - slowLookAt[what] < 60000) return;
  slowLookAt[what] = at;
  logEvent("disk", std::string(what) + " took " + js::numberText(js::round((at - asked) / 100) / 10) + " s to look at (beside the main thread)");
}
// The ask pages' folder, every kAskScanMs. One look at a time: on a slow disk the next waits for the one that is out.
void D::askScanTick() {
  if (!asks || askLookOut) return;
  syncAgentAsks();                           // the Codex and Grok tiles' own ask folders join this look (deck_agentasks.cpp)
  asks->lookPagesBeside(liveQuick);          // the ask log's pages are looked at with the folder (asks.hpp lookPagesBeside)
  const std::shared_ptr<AskLookPlan> plan = asks->lookPlan();
  const std::shared_ptr<AskLook> look = std::make_shared<AskLook>();
  Files* files = sm.files;
  const double asked = now();
  askLookOut = lookBeside([files, plan, look] { *look = askLookAt(*files, *plan); },
    [this, look, asked](bool ran) { askLookOut = false; slowLookSaid("the ask pages' folder", asked); if (ran && asks) asks->scanWith(*look); });
  if (!askLookOut) asks->scan();
}
// deck.json, every kAskBeatSeconds: read beside (is another deck serving the pages?), decided here, written beside.
void D::askBeatTick() {
  if (!asks || askBeatOut || !askKindFound()) return;   // (no kind here can use the pages: nothing written, deck_programs.cpp)
  struct Beat { bool have = false; std::string text; };
  const std::shared_ptr<Beat> b = std::make_shared<Beat>();
  Files* files = sm.files;
  const std::string file = asks->deckFile(), dir = asks->stateDir();
  const auto after = [this](bool was) { if (asks && asks->guest() != was) { asks->scan(); pushMeta(); } };
  askBeatOut = lookBeside([files, file, b] { b->have = files->read(file, b->text); },
    [this, b, files, file, dir, after](bool ran) {
      askBeatOut = false;
      if (!ran || !asks) return;
      const bool was = asks->guest();
      std::string out;
      asks->deckBeat(b->have, b->text, out);
      after(was);
      if (out.empty()) return;
      const auto write = [files, file, dir, out] { files->makeDirs(dir); files->writeAtomic(file, out); };
      if (!lookBeside(write, [](bool) {})) write();
    });
  if (askBeatOut) return;
  const bool was = asks->guest();
  asks->writeDeckFile();
  after(was);
}
bool D::isResumable(Tile& t, double at) {
  if (!t.s.sessionId || t.s.sessionId->empty()) return false;
  if (t.resumable) return true;
  // with a quick worker tailLook finds the transcript, beside the main thread: no look of this thread's own
  if (liveQuick && t.s.kind == "claude") { if (t.tail && !t.tailFile.empty()) t.resumable = true; return t.resumable; }
  if (at - t.resumableAt < 10000) return false;
  t.resumableAt = at;
  const Account* a = acctById(t.s.account);
  t.resumable = a && !findTranscript(a->dir, *t.s.sessionId).empty();
  return t.resumable;
}

// ---------------------------------------------------------------- who is watching (lib/phone.js watching / phoneWatching)
bool D::watching(const std::string& id) const {
  for (const auto& c : clients) if (c->remote && ((c->hasAttached && c->attached == id) || (c->desk && !c->hidden && c->shownSet.count(id)))) return true;
  return false;
}
bool D::phoneWatching(const std::string& id) const {
  for (const auto& c : clients) if (c->remote && !c->desk && c->hasAttached && c->attached == id) return true;
  return false;
}
bool D::remoteShows(const std::string& id) const {
  for (const auto& c : clients) if (c->remote && c->desk && !c->hidden && c->shownSet.count(id)) return true;
  return false;
}
// hibernation's "on screen" set. Under the remote-desk rule a REMOTE DESK IS NOT IN IT: what sleeps and when is decided by
// the windows on this box; a phone attached to a tile still counts ('remote'), as it always has.
std::vector<std::string> D::shownBy(const Tile& t) {
  if (!opt.remoteDeskIsAWindow) return remoterule::shownBy(t.s.id, ruleEntries(winEntries()), phoneWatching(t.s.id));
  std::vector<std::string> out;
  for (Entry* w : allEntries()) if (winVisible(*w) && std::find(w->shown.begin(), w->shown.end(), t.s.id) != w->shown.end()) out.push_back("win:" + std::to_string(w->index));
  if (watching(t.s.id)) out.push_back("remote");
  return out;
}
// what one desk is sent: its own `mirror` per tile, and (the remote-desk rule) no window of the deck's box as a holder
json D::deskMetaFor(const json& desk, const Client& c) {
  return deskMeta(desk, c.shownSet, c.hidden, [this](const std::string& id) { return phoneWatching(id); }, deskRule());
}

// ---------------------------------------------------------------- notifications (main.js maybeNotify)
bool D::anyWindowFocused() { for (Entry* w : winEntries()) if (w->focused && w->visible) return true; return false; }
void D::maybeNotify(Tile& t, const std::string& status, double turnMs) {
  if (!sm.notifier) return;
  const json& n = js::get(settings, "notify");
  const bool isCloud = t.s.kind == "cloud", isAgy = agentKind(t.s.kind);   // a Gemini or a Codex tile's turn ends too
  if (t.s.kind != "claude" && !isCloud && !isAgy) return;
  if (anyWindowFocused()) return;
  const bool waiting = status == "waiting" && !(js::get(n, "waiting").is_boolean() && !js::get(n, "waiting").get<bool>());
  const double minTurn = js::get(n, "minTurnSec").is_number() ? js::get(n, "minTurnSec").get<double>() : 20;
  const bool done = status == "idle" && !(js::get(n, "done").is_boolean() && !js::get(n, "done").get<bool>()) && turnMs >= minTurn * 1000;
  if (!waiting && !done) return;
  const Account* acct = acctById(t.s.account);
  const session::TailFacts* f = t.tail ? &t.tail->facts() : nullptr;
  Toast toast;
  if (isAgy) {   // (each its own provider's name: a Codex or Grok tile is not Gemini)
    const std::string who = t.s.kind == "codex" ? "Codex" : t.s.kind == "grok" ? "Grok" : "Gemini";
    const std::string own = t.s.kind == "codex" ? t.codexTitle() : t.s.kind == "grok" ? t.grokTitle() : t.agyTitle();
    toast.title = who + " \xC2\xB7 " + (t.s.userTitle && !t.s.userTitle->empty() ? *t.s.userTitle : !own.empty() ? own : who);
  }
  else toast.title = (acct ? acct->label : (t.s.account ? *t.s.account : std::string())) + (isCloud ? " \xE2\x98\x81" : "") + " \xC2\xB7 "
    + (t.s.userTitle && !t.s.userTitle->empty() ? *t.s.userTitle : t.s.knownTitle && !t.s.knownTitle->empty() ? *t.s.knownTitle : (f && f->title && !f->title->empty()) ? *f->title : std::string("Claude"));
  if (waiting) toast.body = "waiting for you";
  else {
    toast.body = "done after " + js::numberText(js::round(turnMs / 1000)) + " s";
    // the last thing it said: a cloud tile's is its session's summary (lib/cloud.js), a Claude tile's its transcript's
    std::string last;
    if (isCloud) { const json c = (cloud && t.s.cloudId) ? cloud->session(*t.s.cloudId) : json(); if (js::truthy(js::get(c, "summary"))) last = js::toString(js::get(c, "summary")); }
    else if (isAgy) { if (t.s.kind == "codex") { if (t.codexHasView) last = t.codexView.lastText; } else if (t.s.kind == "grok") { if (t.grokHasView) last = t.grokView.lastText; } else if (t.agyHasView) last = t.agyView.lastText; }   // its own last answer
    else if (f && f->lastText) last = *f->lastText;
    if (!last.empty()) toast.body += ": " + js::sliceUnits(js::collapseSpaces(last), 140);
  }
  toast.silent = js::get(n, "sound").is_boolean() && !js::get(n, "sound").get<bool>();
  toast.kind = waiting ? "waiting" : "done"; toast.tileId = t.s.id;
  sm.notifier->toast(toast);
  Entry* w = windowHolding(t.s.id);
  if (!w || w->remote) { auto ws = winEntries(); w = ws.empty() ? nullptr : ws[0]; }
  if (w) sm.notifier->flash(w->index);
}

// ---------------------------------------------------------------- the meta (main.js collectMeta / pushMeta)
// ---------------------------------------------------------------- a tile follows its session (lib/tilefollow.js + main.js followTiles)
// /clear or /resume <id> inside a tile moves the same claude.exe to another session id; its sessions/<pid>.json says
// so. The tile's process: the pty's pid for a direct spawn, else learned from its own id's record (a userswitch move,
// a shell-hosted session); then only that pid + procStart counts. A record counts when alive, in the tile's account,
// not started before the tile's process (a reused pid's old file). An id another tile holds is refused (kept the old).
bool D::followTiles(const session::LiveMap& live) {
  constexpr double SLACK = 5000;
  bool moved = false;
  std::map<std::string, Tile*> taken;
  for (auto& tp : tiles) {
    Tile& t = *tp;
    if (t.s.kind != "claude" || !t.s.sessionId || t.s.sessionId->empty() || !t.pty) continue;
    auto ok = [&](const session::LiveRecord& r) {
      return r.alive && t.s.account && r.account == *t.s.account && !(r.startedAt > 0 && t.s.startedAt > 0 && r.startedAt < t.s.startedAt - SLACK);
    };
    auto pidOf = [](const session::LiveRecord& r) { return r.pid.is_number() ? r.pid.get<double>() : -1.0; };
    const std::pair<std::string, session::LiveRecord>* hit = nullptr;
    if (!t.claudeBound) {
      if (t.direct && t.pid) { for (const auto& kv : live.all()) if (pidOf(kv.second) == (double)t.pid && ok(kv.second)) { hit = &kv; break; } }
      else for (const auto& kv : live.entries()) if (kv.first == *t.s.sessionId && ok(kv.second)) { hit = &kv; break; }
      if (!hit) continue;
      t.claudeBound = true; t.claudePid = pidOf(hit->second); t.claudeProcStart = hit->second.procStart;
    } else {
      for (const auto& kv : live.all()) {
        const session::LiveRecord& r = kv.second;
        if (pidOf(r) != t.claudePid || !ok(r)) continue;
        if (js::truthy(t.claudeProcStart) && js::truthy(r.procStart) && js::toString(r.procStart) != js::toString(t.claudeProcStart)) continue;
        if (!js::truthy(t.claudeProcStart) && js::truthy(r.procStart)) t.claudeProcStart = r.procStart;
        hit = &kv; break;
      }
      if (!hit) continue;
    }
    const std::string to = hit->first;
    if (to == *t.s.sessionId) { t.followRefused.reset(); continue; }
    Tile* holder = nullptr;
    for (auto& x : tiles) if (x.get() != &t && x->s.sessionId && *x->s.sessionId == to) { holder = x.get(); break; }
    if (!holder && taken.count(to)) holder = taken[to];
    if (holder) {                                     // two tiles never share an id: the old one is kept
      if (!t.followRefused || *t.followRefused != to) logEvent("follow", "tile " + id8(t.s.id) + ": its process moved to session " + to + ", which tile " + id8(holder->s.id) + " holds: kept " + *t.s.sessionId);
      t.followRefused = to; continue;
    }
    taken[to] = &t;
    t.followRefused.reset();
    logEvent("follow", "tile " + id8(t.s.id) + ": session " + *t.s.sessionId + " -> " + to + " (/clear or /resume in the tile)");
    // the name it had goes along, for a session that turns out to be a branch Claude Code named by itself (keepBranchTitle)
    t.titleKept = t.s.knownTitle && !t.s.knownTitle->empty() ? *t.s.knownTitle : (t.tail && t.tail->facts().title) ? *t.tail->facts().title : std::string();
    t.titleKeptFor = t.titleKept.empty() ? std::string() : to; t.branchLooked.clear();
    t.s.sessionId = to;
    t.tail.reset(); t.tailFile.clear(); t.tailOffset = 0;
    t.s.knownTitle.reset(); t.s.lastStoppedInit = false;
    t.nameOverKnown = false; t.nameOver.clear();      // another session: its name as first read is no /rename (renameWins)
    t.resumable = false; t.resumableAt = 0;
    moved = true;
  }
  if (moved) saveState();
  return moved;
}

// The user's own prompts (prompts.hpp): <state folder>/prompts/<id>.txt. One listing, at most every 5 s (the Store
// keeps the time), and a file is read again only when its size or its time changed. A line of the log for each
// file that starts or stops counting, and ONE for a file that is too long.
// With a quick worker the folder is listed (and a changed file read) beside the main thread and applied here when the
// look comes back (2026-12-17); the first look of a run is in place, so the texts in force are known from the start.
void D::promptsLook() {
  struct Said : Log { Impl* d = nullptr; void line(const std::string& text) override { d->logEvent("prompts", text); } } said;
  said.d = this;
  const std::string dir = promptsDir();
  if (!liveQuick) { promptStore.look(dir, *sm.files, now(), sm.log ? &said : nullptr); return; }
  if (promptsLookOut || !promptStore.due(dir, now())) return;
  const std::shared_ptr<prompts::LookPlan> plan = std::make_shared<prompts::LookPlan>(promptStore.plan(dir));
  const std::shared_ptr<prompts::Look> look = std::make_shared<prompts::Look>();
  Files* files = sm.files;
  const double asked = now();
  promptsLookOut = lookBeside([files, plan, look] { *look = prompts::promptsLookAt(*files, *plan); },
    [this, look, asked](bool ran) {
      promptsLookOut = false;
      slowLookSaid("the prompts folder", asked);
      if (!ran || down) return;
      struct Said2 : Log { Impl* d = nullptr; void line(const std::string& text) override { d->logEvent("prompts", text); } } said2;
      said2.d = this;
      const json before = promptStore.overrides();
      promptStore.lookWith(*look, now(), sm.log ? &said2 : nullptr);
      if (promptStore.overrides() != before) pushMetaSoon();
    });
  if (!promptsLookOut) promptStore.look(dir, *sm.files, now(), sm.log ? &said : nullptr);
}
// At the start: the reference copies - prompts/defaults/<id>.txt for every built-in and prompts/README.txt, each
// written only when it differs - then the first look. A file of the user's (prompts/<id>.txt) is never written.
void D::promptsStart() {
  promptStore.writeDefaults(promptsDir(), *sm.files);
  promptsLook();
}

json D::collectMeta() {
  if (started) promptsLook();                  // the user's prompt files, at most every 5 s
  // a prompted Gemini tile takes its conversation (returns at once when none waits for one); its title, message and status
  if (!agyExePath.empty()) { agyClaimTick(); agyTileTick(); }
  // a Codex tile takes its session file once its first prompt made one, and what the file says is read (deck_codex.cpp)
  if (!codexExePath.empty()) { codexClaimTick(); codexTileTick(); }
  // a Grok tile's session (named by the deck; followed after a /new inside it) and what its files say (deck_grok.cpp)
  if (!grokExePath.empty()) grokTileTick();
  const double at = now();
  const session::LiveMap live = readLive();
  followTiles(live);   // before anything reads the tile's session id
  const bool tailRound = !liveQuick || at >= tailNextAt;   // (see tailNextAt: with a quick worker, a look every 250 ms at most)
  if (liveQuick && tailRound) { tailLook(); tailNextAt = at + 250; }   // beside the main thread; what it finds arrives later
  std::vector<std::pair<bool, json>> metas;
  bool titled = false;                       // a cloud tile learned its session's title: save it
  for (auto& tp : tiles) {
    Tile& t = *tp;
    const Account* acct = acctById(t.s.account);
    if (t.s.kind == "claude" && t.s.sessionId && !t.s.sessionId->empty()) {
      if (!liveQuick) {                       // no quick worker: in place, as always
        if (!t.tail) {
          const std::string f = acct ? findTranscript(acct->dir, *t.s.sessionId) : std::string();
          if (!f.empty()) { t.tail.reset(new session::TranscriptTail()); t.tailFile = f; t.tailOffset = 0; }
        }
        if (t.tail) pollTail(t, at);
      }
      if (t.tail && keepBranchTitle(t)) titled = true;
      if (renameWins(t)) titled = true;       // a /rename typed after the tile was named: the last name given wins
    }
    t.s.running = !!t.pty;
    if (t.pty) { t.s.ptyCols = t.pty->cols(); t.s.ptyRows = t.pty->rows(); }
    session::TileTick in;
    in.live = t.s.sessionId ? live.get(*t.s.sessionId) : nullptr;
    in.tail = t.tail.get();
    in.shownBy = shownBy(t);
    if (Entry* w = windowHolding(t.s.id)) in.inWindow = w->index;
    in.held = held ? held->forTile(t.s.id) : json::array();
    for (auto& r : deliveries.linkRows(t.s.id, at)) in.held.push_back(r);   // connected sessions' messages on their way
    in.contextWindow = t.s.kind == "claude" ? claudeWindowOf(t) : acct ? acct->contextWindow : 200000;
    in.resumable = isResumable(t, at);
    in.remoteWatching = watching(t.s.id);
    // the folder-trust watch ends once the session has opened: its record alive for THIS run (this process's, or one
    // started since the tile's start: a moved session's claude.exe runs under Git Bash), or a record it wrote since (a
    // prompt or an answer). (Its input box on the screen: watchStartup.)
    if (t.trust && !t.trust->done) {
      const session::LiveRecord* l = in.live;
      const auto& lastAt = t.tail ? t.tail->facts().lastAt : std::optional<std::string>();
      if (l && l->alive && (js::toNumber(l->pid) == (double)t.pid || l->startedAt >= t.s.startedAt - 5000)) trustOpened(t, "its session record says it runs");
      else if (lastAt && js::dateParse(*lastAt) >= t.s.startedAt) trustOpened(t, "it wrote to its conversation");
    }
    if (t.startup && !t.startup->done) {
      in.startupOpen = true; in.startupSince = t.startup->since;
      const json w = t.startup->waitingOn(at);
      if (js::truthy(w)) in.startupWaitTitle = js::toString(js::get(w, "title"));
    }
    // an answering of the folder-trust prompt that gave up: the tile is waiting for its person, and says so
    if (t.trust && !t.trust->done && t.trust->waitsForPerson) { in.startupOpen = true; in.startupWaitTitle = std::string("trust prompt"); }
    // a cloud tile's session as lib/cloud.js last read it (null until the first read lands)
    json c;
    if (t.s.kind == "cloud" && t.s.cloudId && !t.s.cloudId->empty() && cloud) c = cloud->session(*t.s.cloudId);
    if (c.is_object()) {
      in.cloud = &c;
      const json& ct = js::get(c, "title");
      if (js::truthy(ct) && (!t.s.knownTitle || *t.s.knownTitle != js::toString(ct))) { t.s.knownTitle = js::toString(ct); titled = true; }   // kept in tiles.json for the next boot
    }
    // a Gemini tile: its transcript and the status its running agy wrote (agyTileTick), and its permission prompt
    session::TileTick::Agy ag;
    if (t.s.kind == "agy") {
      const agy::Status* lv = agyLive(t);
      ag.conversationId = t.agyConversation;
      if (!t.agyTitle().empty()) ag.title = t.agyTitle();
      if (t.agyHasView && !t.agyView.lastText.empty()) ag.lastText = t.agyView.lastText;
      ag.live = !!lv;
      ag.state = (t.pty && t.agyWaiting) ? std::optional<std::string>("waiting") : lv ? lv->state : std::nullopt;
      // (its quota: its ACCOUNT's newest reading, never this tile's own older status - agyUsageFor, 2026-12-22; a window past
      // its reset time reads 0)
      if (lv) { ag.model = lv->model; ag.effort = lv->effort; ag.contextPct = lv->contextPct; ag.usage = usageRollTwo(agyUsageFor(t.agyAccount), at); }
      in.agy = &ag;
    }
    // a Codex tile: the same slot (session/meta.hpp TileTick::Agy), filled from its session file (codex.hpp)
    std::string cxTurn;
    if (t.s.kind == "codex") {
      cxTurn = codexTurn(t);
      ag.conversationId = t.codexSession;
      if (!t.codexTitle().empty()) ag.title = t.codexTitle();
      else if (t.s.oscTitle) { const std::string plain = codex::plainTitle(*t.s.oscTitle); if (!plain.empty()) ag.title = plain; }   // (never "[ ! ] Action Required | ...")
      if (t.codexHasView && !t.codexView.lastText.empty()) ag.lastText = t.codexView.lastText;
      ag.live = !!t.pty;
      if (t.pty) ag.state = codex::shownTurn(cxTurn, t.codexHasView ? &t.codexView : nullptr);   // (a question of its own still open = waiting)
      if (t.codexHasView && !t.codexView.model.empty()) ag.model = t.codexView.model;
      if (t.codexHasView && !t.codexView.effort.empty()) ag.effort = t.codexView.effort;
      // THE LIMITS ARE THE ACCOUNT'S: the newest any tile of it has read (codexUsageFor), never this tile's own older
      // reading. 2026-12-21: "codex limits don't update across tiles" - a tile that had been idle for two days drew
      // the bars of two days ago beside a tile of the same account with today's (until then the account's reading only
      // stood in for a tile that had read none, 2026-12-17). Its own reading stands only when the account's is not known.
      if (codexUsageIsOwn(t)) ag.usage = t.codexView.usage;               // (not a reading it brought along from another account: codexUsageIsOwn)
      { const json acct = codexUsageFor(t.agentAccount); if (!acct.is_null()) ag.usage = acct; }
      ag.usage = usageRollTwo(ag.usage, at);                              // (a window past its reset time reads 0, as a Claude account's; 2026-12-22)
      if (featureRuleOf(t, "usage") >= 0) ag.usage = json();              // (a rule hides its account's usage: not shown)
      { const json c2 = codex::contextOf(t.codexHasView ? &t.codexView : nullptr); if (c2.is_object()) ag.contextPct = c2["used"].get<double>(); }   // percent USED, as a Claude tile's `context`
      in.agy = &ag;
    }
    // a Grok tile: the same slot, filled from its session's files (grok.hpp); no limits (none are on disk)
    if (t.s.kind == "grok") {
      const std::string turn = grokTurn(t);
      ag.conversationId = t.grokSession;
      if (!t.grokTitle().empty()) ag.title = t.grokTitle();
      else if (t.s.oscTitle) { const std::string plain = grok::plainTitle(*t.s.oscTitle); if (!plain.empty()) ag.title = plain; }   // (only its idle title: "<name> - grok")
      if (t.grokHasView && !t.grokView.lastText.empty()) ag.lastText = t.grokView.lastText;
      ag.live = !!t.pty;
      if (t.pty) ag.state = turn;
      if (t.grokHasView && !t.grokView.model.empty()) ag.model = t.grokView.model;
      if (t.grokHasView && !t.grokView.effort.empty()) ag.effort = t.grokView.effort;
      { const json c2 = grok::contextOf(t.grokHasView ? &t.grokView : nullptr); if (c2.is_object()) ag.contextPct = c2["used"].get<double>(); }
      in.agy = &ag;
    }
    const bool own = owntiles::isOwnKind(t.s.kind);
    if (own && ownNamed(t)) titled = true;    // a renamed row renames its tiles
    session::TickEffects fx;
    t.meta = session::tileMeta(t.s, in, at, settings, &fx);
    compactNudgeTick(t, at);                  // a working Claude, Gemini or Codex session past settings.compactNudgeK: the note, once per fill
    learnModel(t);                            // a model its session runs that the deck has no row for gets one (deck_models.cpp)
    if (own) ownMeta(t);                      // ownId, webUrl, ownProblem: for this computer's windows (forRemotes takes them out)
    if (!t.elsewhere.empty()) t.meta["elsewhere"] = t.elsewhere;   // the same-session guard: "deck" | "terminal"
    if (t.oneRun) t.meta["oneRun"] = { { "ok", t.runOk }, { "word", t.runWord } };   // it runs a page's commands: how they ended ("" = they run), and no restart
    if (t.s.kind == "agy") t.meta["agyAccount"] = t.agyAccount.empty() ? json() : json(t.agyAccount);   // its Gemini account's id
    if (t.s.kind == "codex" || t.s.kind == "grok") t.meta[t.s.kind + "Account"] = t.agentAccount.empty() ? json() : json(t.agentAccount);   // its Codex / Grok account's id (2026-12-17)
    // ...and its remote control: what its next start uses, and its own value (null = as Settings); 2026-12-11
    if (t.s.kind == "agy") { t.meta["agyRemote"] = remoteFor(t) == std::optional<bool>(true); t.meta["agyRemoteOwn"] = t.agyRemote ? json(*t.agyRemote) : json(); }
    if (t.accountGone) t.meta["accountGone"] = goneView(t);   // its account is not in Settings: { id, where }
    // remote control (2026-12-17): { can, own, account, next } - what it may be, the tile's own, its account's, what its next start uses
    { const json rv = remoteView(t); if (!rv.is_null()) t.meta["remote"] = rv; }
    if (!t.movingTo.empty()) t.meta["moving"] = t.movingTo;   // a move to that account is out (deck_accounts.cpp): the tile says so
    // Grok's weekly limit as its footer last said it (2.6; none read yet: no key, as before)
    if (t.s.kind == "grok") { const json u = grokUsageOf(t); if (!u.is_null()) t.meta["grokUsage"] = u; }
    { const json hf = hiddenFeatures(t); if (!hf.empty()) t.meta["hiddenFeatures"] = hf; }   // the deck features an account rule hides from its account
    // the background tasks its agy started that are still open (their names: ["47"]); a restart would end them (2026-12-08)
    if (t.s.kind == "agy") t.meta["agyTasks"] = t.pty ? json(agyQuiet(t, at).tasks) : json::array();
    // ...and what a Codex tile's commands left running after its turn, by Codex's own numbers; and the question it asked while
    // it works on (null = none open): the tile says so beside "busy", and is waiting once its turn is over
    if (t.s.kind == "codex") {
      t.meta["codexTasks"] = t.pty ? json(codex::jobsOf(t.codexHasView ? &t.codexView : nullptr, t.s.startedAt)) : json::array();
      t.meta["codexContext"] = t.pty ? codex::contextOf(t.codexHasView ? &t.codexView : nullptr) : json();   // the bar's colour is its `level`
      t.meta["codexQuestion"] = t.codexHasView && t.codexView.asked ? json(t.codexView.question) : json();
      codexAskMeta(t);                         // ...its options as buttons, and the answer chosen that still waits (deck_keys.cpp)
    }
    // ...and a Grok tile's: its background tasks still running after its turn, its context, and what it waits for
    if (t.s.kind == "grok") {
      const grok::View* gv = t.grokHasView ? &t.grokView : nullptr;
      t.meta["grokTasks"] = t.pty ? json(grok::jobsOf(gv, t.s.startedAt)) : json::array();
      t.meta["grokContext"] = t.pty ? grok::contextOf(gv) : json();
      std::string why = t.pty ? grok::waitingFor(gv) : std::string();
      if (t.pty && grok::limitVisible(t.grokRecent)) why = "limit";
      else if (why.empty() && t.pty && grokApprovalNow(t)) why = "permission";
      t.meta["grokWaitingFor"] = why.empty() ? json() : json(why);
    }
    // a Gemini, Codex or Grok tile sleeps as a Claude tile does (release 41, deck_more.cpp agentSleepView): why it does not
    // now, and `sleepable` - its session is on disk to resume, so a view may offer its sleep button
    if (agentKind(t.s.kind)) { const std::string no = agentSleepBlocker(t, at); t.meta["sleepBlocker"] = no.empty() ? json() : json(no); t.meta["sleepable"] = !!t.pty && !t.s.asleep && agentResumable(t); }
    if (t.diverged.is_object()) t.meta["diverged"] = t.diverged;   // a move refused as DIVERGED: both copies, for the strip
    if (t.s.kind == "cloud") { const json over = cloudMeta(t, c); for (auto it = over.begin(); it != over.end(); ++it) t.meta[it.key()] = it.value(); }
    if (opt.driverClaim) {
      // set while another KIND of screen drives this session's size: the size the pty is at — or is about to
      // be, mid-debounce — for the office's panes to render at; null: the office drives. And which kind that is.
      const json size = t.pty ? (t.hasPending ? json{ { "cols", t.pendCols }, { "rows", t.pendRows } } : json{ { "cols", t.pty->cols() }, { "rows", t.pty->rows() } }) : json();
      t.meta["mirror"] = localOnly(t) ? json() : driverrule::officeMirror(js::get(settings, "driver"), whoLooks(t.s.id), size);
      t.meta["sizeBy"] = sizeDriver(t.s.id);
    }
    if (fx.finishStartup && t.startup) t.startup->finish();
    if (fx.notify) maybeNotify(t, fx.notifyStatus, fx.turnMs);
    t.meta["pause"] = pauses.view(t.s.id);       // Pause / Resume: { state, untilRestart, want } or null
    { const auto dn = draftsByTile.find(t.s.id);   // skill drafts waiting in its start folder (deck_skilldrafts.cpp): only while there are
      if (dn != draftsByTile.end() && dn->second) t.meta["skillDrafts"] = dn->second; else if (t.meta.is_object()) t.meta.erase("skillDrafts"); }
    { const json a = auditors.view(t.s.id);     // auditor: { string, role?, children } and / or child: { parent, n, auditorName, role? } (auditors.hpp)
      t.meta["auditor"] = a.is_object() && a.contains("auditor") ? a["auditor"] : json(); t.meta["child"] = a.is_object() && a.contains("child") ? a["child"] : json();
      t.meta["auditorMail"] = deliveries.forTile(t.s.id); }
    // its connections (links.hpp): [{ id, other, otherTitle, channel, by, purpose }]; the key's presence tells a view this deck has them
    if (t.s.kind == "claude" || agentKind(t.s.kind)) t.meta["links"] = linksView(t.s.id);   // a Gemini tile links too (2026-12-08); Codex and Grok (release 41)
    // who answers the session's terminal queries, exactly one (14b, remoterule::answerer): this deck's window that
    // shows it, else the remote desk, else the phone. Its windows have terminals only for what they show.
    t.meta["answerer"] = remoterule::answerer(remoterule::officeShows(t.s.id, ruleEntries(winEntries())), remoteShows(t.s.id), phoneWatching(t.s.id));
    metas.emplace_back(t.s.pinned, t.meta);
  }
  // (saveState writes nothing while the deck restores: what was learned then is written once that is over)
  if (titled) titleUnsaved = true;
  if (titleUnsaved && !restoring(at)) { titleUnsaved = false; saveState(); }
  session::DeckInputs in;
  in.now = at; in.restoring = restoring(at);
  in.accounts = publicAccounts(accounts);
  in.settings = settings;
  in.groups = groups;
  in.usage = usage && usageLive() ? usage->view(at) : json::object();
  // (an account whose usage a rule hides is not read and not shown: deck_rules.cpp accountsFor)
  if (in.usage.is_object() && !in.usage.empty() && !accountRules().empty()) {
    std::set<std::string> shown; for (const Account& a : accountsFor("usage")) shown.insert(a.id);
    for (const Account& a : accounts) if (!shown.count(a.id)) in.usage.erase(a.id);
  }
  in.triggers = triggersList();
  in.restart = restartView(at);
  // labels and viewer ids only: a remote never sees a configured page's path (lib/viewer.js)
  in.pagesShown = pagesShown();
  // every session's ask pages waiting on the user, and the last pages they answered (lib/asks.js)
  if (asks) { in.asks = asks->view(); in.askLog = asks->logView(); }
  json meta = session::deckMeta(in, metas);
  // who serves the ask pages: 'off' (no feed), 'writer' (this deck writes deck.json), 'guest' (another deck's
  // heartbeat is fresh: this one shows the asks read-only and writes nothing)
  meta["board"] = boardView();                // the board's newest lines (board.hpp)
  if (draftsTotal) meta["skillDrafts"] = draftsTotal;   // skill drafts waiting for the person (deck_skilldrafts.cpp)
  meta["launches"] = launchView();            // session launch pages, listed with the asks (launchpages.hpp)
  meta["models"] = modelsJson(models);        // this deck's Claude models: the Model menus read them (tilemodel.hpp buildModels)
  meta["auditorRoles"] = json::array({ "auditor", "chat", "qb" });   // makeAuditor takes a role: the views list Chat and QB only for a deck that says so
  meta["askFeed"] = !asks ? json{ { "state", "off" }, { "reason", nullptr } } : asks->guest() ? json{ { "state", "guest" }, { "reason", kAskGuestReason } } : json{ { "state", "writer" }, { "reason", nullptr } };
  // main.js says true always: it makes cloud sessions. Here only a deck that MAY make one says so, so a view
  // offers "new cloud session" exactly when the call would not be refused.
  meta["cloudOption"] = opt.allowClaude && opt.allowCloudCreate && claudeFound();
  // This computer's name, as presence has it: a remote desk says whose deck its restart button restarts (the user
  // 2026-12-23: at home he meant to restart the desk and armed the office deck's restart). "" when the system gives
  // none; a deck of an earlier build sends no key, and a view then says "the deck this desk shows".
  meta["pc"] = sm.env->os() == "win32" ? sm.env->get("COMPUTERNAME") : sm.env->get("HOSTNAME");
  // Claude Code on this computer (deck_programs.cpp; release 41): false = no Claude square, palette row or "move every
  // session" in any view, and the new-session tile says what was found. Always sent; a deck of an earlier build sends
  // none (a view reads a missing key as true).
  meta["claudeFound"] = claudeFound();
  // Gemini (agy) tiles: offered only when agy is installed here and switched on (and this deck may start sessions);
  // agyFound alone = Settings shows its section. agyUsage: agy's quota for those tiles' bars (null until read; no poller
  // without an agy tile). A deck that found no agy sends none of these keys: the views offer nothing.
  if (!agyExePath.empty()) {
    meta["agyFound"] = true; meta["agyOption"] = agyOn();
    meta["agyLabel"] = js::get(agy::settingsOf(js::get(settings, "agy")), "label");
    meta["agyRemoteControl"] = agy::remoteOf(std::nullopt, js::get(settings, "agy"));   // Settings' own value: a tile menu's "As in Settings (on|off)"
    meta["agyUsage"] = usageRollTwo(agyUsageView(), at);
    meta["agyAccounts"] = agy::accountsView(js::get(settings, "agy"));   // Gemini accounts: [{ id, label }], one per row
  }
  // Codex tiles (codex.hpp): offered only when codex is installed here and switched on (and this deck may start
  // sessions); codexFound alone = Settings shows its section. codexUsage: the limits Codex wrote into a tile's session
  // file (null until one was read). A deck that found no codex sends none of these keys.
  // codexAccounts: its account rows [{ id, label }] (2026-12-17); codexOption needs one (every row removed: no square).
  // codexUsageByAccount: { <id>: the limits } of each account a tile has read
  if (!codexExePath.empty()) {
    meta["codexAccounts"] = agentAccountsView("codex");
    meta["codexFound"] = true; meta["codexOption"] = codexOn() && !meta["codexAccounts"].empty();
    meta["codexLabel"] = js::get(codex::settingsOf(js::get(settings, "codex")), "label");
    meta["codexUsage"] = usageRollTwo(codexUsageView(), at);
    json by = json::object(); for (const json& a : meta["codexAccounts"]) { const json u = codexUsageFor(js::str(a["id"])); if (!u.is_null()) by[js::str(a["id"])] = usageRollTwo(u, at); }
    meta["codexUsageByAccount"] = by;
  }
  // Grok tiles (grok.hpp): the same, with no limits (Grok writes none to disk). A deck that found no grok sends none of these keys.
  if (!grokExePath.empty()) {
    meta["grokAccounts"] = agentAccountsView("grok");
    meta["grokFound"] = true; meta["grokOption"] = grokOn() && !meta["grokAccounts"].empty();
    meta["grokLabel"] = js::get(grok::settingsOf(js::get(settings, "grok")), "label");
  }
  // remote control per account as it APPLIES ({ "<provider>:<id>": "on" | "off" }, the accounts with a value; a Gemini account
  // with none follows Settings > Providers > Gemini's switch): the views offer "with / without" where it differs (2026-12-17)
  { json rc = json::object();
    for (const json& a : in.accounts) { const std::string v = accountRemote("claude", js::str(js::get(a, "id"))); if (!v.empty()) rc["claude:" + js::str(js::get(a, "id"))] = v; }
    if (!agyExePath.empty()) for (const json& a : agy::accountsView(js::get(settings, "agy"))) { const std::string v = accountRemote("gemini", js::str(a["id"])); if (!v.empty()) rc["gemini:" + js::str(a["id"])] = v; }
    if (!grokExePath.empty()) for (const json& a : agentAccounts("grok")) { const std::string v = accountRemote("grok", js::str(a["id"])); if (!v.empty()) rc["grok:" + js::str(a["id"])] = v; }
    meta["accountRemote"] = rc; }
  // every provider and every account of each (providers.hpp; main.js providersView / allAccountsView): the new-session
  // squares draw from these two. The keys before them stay as they were, for a remote or a phone page of an earlier build.
  meta["providers"] = providersView();
  meta["allAccounts"] = providers::allAccounts(claudeFound() ? in.accounts : json::array(), agyOn(), agyExePath.empty() ? json::array() : agy::accountsView(js::get(settings, "agy")), js::get(settings, "accountOrder"),
    json{ { "codex", { { "offered", codexOn() }, { "accounts", agentAccountsView("codex") } } }, { "grok", { { "offered", grokOn() }, { "accounts", agentAccountsView("grok") } } } });
  // where the user was last active, as the hosted sessions read it from deck-state.json
  if (presence) { const nlohmann::ordered_json s = presence->state(); meta["presence"] = { { "where", json(s["where"]) }, { "since", json(s["since"]) }, { "lastInputFrom", json(s["lastInputFrom"]) } }; }
  else meta["presence"] = nullptr;
  // the prompts the user wrote over the built-ins (prompts.hpp): { "<id>": "<text>" } of ONLY the ids with a file in
  // force - {} = none - and the folder those files live in (Settings' hint). A view's text for an id is
  // prompts[id] when that is a non-empty string, else its own built-in; a deck of an earlier build sends neither key.
  meta["prompts"] = promptStore.overrides();
  meta["promptsDir"] = promptsDir();
  // the connected remote desk, for the driver button's words on every screen — with the claim only (deck.hpp)
  if (opt.driverClaim) meta["remoteDesk"] = remoteDesk();
  // the PUBLIC build only (core/deck/edition.hpp): the pages it serves (the Electron deck's renderer) name it from here;
  // the owner's decks send no such key, so their pages are as before
  if (edition::kPublic) meta["edition"] = { { "name", edition::kProductName } };
  // ... and its pages show no "move every session" (2026-11-24 ask r4 Q6; the core refuses moveAll there anyway)
  if (edition::kPublic) meta["edition"]["moveAll"] = false;
  ownDeckMeta(meta);                          // webTiles / programTiles: [{ id, name }], each only when its list has a row
  return meta;
}
json D::extras() {
  if (!sm.phone) return { { "assets", "" }, { "build", nullptr }, { "pageKey", "" } };
  // four stats and a read of the phone page's files, at every meta a remote is sent: kept for 5 s under the budget
  // (2026-12-08) ... and after the first, looked at beside the main thread: this returns what the last look brought
  if (liveQuick && extrasAt != 0) {
    if (extrasOut || now() - extrasAt < 5000) return extrasKept;
    const std::function<json()> job = sm.phone->extrasLook();
    if (job) {
      const std::shared_ptr<json> r = std::make_shared<json>();
      const double asked = now();
      extrasOut = lookBeside([job, r] { *r = job(); },
        [this, r, asked](bool ran) { extrasOut = false; slowLookSaid("the phone page's files", asked); if (ran && sm.phone) { extrasKept = sm.phone->extrasWith(*r); extrasAt = now(); } });
      if (extrasOut) return extrasKept;
    }
  }
  extrasKept = sm.phone->extras(); extrasAt = now();
  return extrasKept;
}
// lib/phone.js sendMeta: a remote client is sent a meta when it differs from what that client last got, or
// META_KEEPALIVE_MS after it; a frame the sink refused (a busy socket) is not remembered, so the next tick heals it.
void D::sendRemoteMeta(const json& whole) {
  bool any = false; for (const auto& c : clients) if (c->remote) any = true;
  if (!any) return;
  const json meta = forRemotes(whole);        // less the tiles that never leave this computer (deck_own.cpp)
  const json ex = extras();
  const double at = now();
  bool hasPhone = false, hasDesk = false; json phone, desk; std::string phoneKey;
  // (index, not iterators: a refused send may drop a client from inside the sink)
  for (size_t i = 0; i < clients.size(); i++) {
    Client* c = clients[i].get();
    if (!c->remote) continue;
    json m; std::string key;
    if (c->desk) {
      if (!hasDesk) { desk = remoteMeta(meta, true); hasDesk = true; }
      m = deskMetaFor(desk, *c);
      key = metaKey(m, js::get(ex, "assets"), js::get(ex, "build"));
    } else {
      if (!hasPhone) { phone = phoneMeta(meta); phoneKey = metaKey(phone, js::get(ex, "assets"), js::get(ex, "build")); hasPhone = true; }
      m = phone; key = phoneKey;
    }
    if (c->hasMetaKey && key == c->metaKey && at - c->metaAt < kMetaKeepaliveMs) continue;
    json frame = { { "t", "meta" }, { "meta", m } };
    for (auto it = ex.begin(); it != ex.end(); ++it) frame[it.key()] = it.value();
    const ClientId id = c->id;
    if (send(id, frame)) { if (Client* again = clientById(id)) { again->hasMetaKey = true; again->metaKey = key; again->metaAt = at; } }
  }
}
void D::pushMeta() {
  if (!started || down) return;
  presenceTick();
  const json m = collectMeta();
  toWindows({ { "t", "meta" }, { "meta", m }, { "build", nullptr }, { "assets", "" } });
  sendRemoteMeta(m);
}
void D::pushMetaSoon() { if (metaSoonTimer) clearTimer(metaSoonTimer); metaSoonTimer = setTimer(120, [this] { metaSoonTimer = 0; pushMeta(); }); }

json D::publicPlatform() const {
  const std::string os = sm.env->os();
  // what the shell said, else lib/platform.js's answer for this OS (the Windows table on win32, the Cmd map on a Mac)
  json keyHelp = !opt.keyHelp.is_null() ? opt.keyHelp : platform::keyHelp(os);
  return { { "os", os }, { "isMac", os == "darwin" }, { "keyHelp", keyHelp },
    { "fontStack", !opt.fontStack.empty() ? opt.fontStack : platform::defaultFontStack(os) }, { "shellName", opt.shellName } };
}
json D::phoneStatus() {
  const json& p = js::get(settings, "phone");
  if (sm.phone) return sm.phone->status(p);
  return { { "enabled", js::truthy(js::get(p, "enabled")) }, { "running", false }, { "port", js::get(p, "port") }, { "bind", js::get(p, "bind") }, { "token", js::get(p, "token") },
    { "address", nullptr }, { "serve", nullptr }, { "url", nullptr }, { "clients", 0 }, { "desks", 0 }, { "tailscale", nullptr }, { "error", nullptr } };
}

// ---------------------------------------------------------------- spawning (main.js queueSpawn / spawnTile)
void D::queueSpawn(std::function<void()> fn) {
  spawnQueue.push_back(std::move(fn));
  if (!spawnTimerOn) { spawnTimerOn = true; setTimer(0, [this] { drainSpawns(); }); }
}
void D::drainSpawns() {
  if (spawnQueue.empty()) { spawnTimerOn = false; return; }
  auto fn = std::move(spawnQueue.front()); spawnQueue.pop_front();
  try { fn(); } catch (...) { /* a queued spawn failed: the next one still runs */ }
  setTimer(SPAWN_GAP_MS, [this] { drainSpawns(); });
}

static void envPut(EnvList& env, const std::string& k, const std::string& v) {
  for (auto& kv : env) if (kv.first == k) { kv.second = v; return; }
  env.emplace_back(k, v);
}
// a Codex or Grok start's environment for bin/deck-link (release 41, row 3.5): its own key under both names (links.hpp
// kLinksProofEnv: Codex and Grok keep *KEY* out of their commands) and the folder its requests go in
void D::agentLinkEnv(Tile& t, EnvList& env) {
  t.linkKey = sm.random->hex(16);
  envPut(env, kLinksKeyEnv, t.linkKey); envPut(env, kLinksProofEnv, t.linkKey);
  envPut(env, kLinksDirEnv, agentLinksDir(t));
}

// a Codex or Grok start's --add-dir folders (release 41, row 3.6): an auditor's inbox, made when missing, which its
// session must write and which lies outside its start folder (Codex: "Additional directories that should be writable
// alongside the primary workspace"; Grok: "Also work in this folder", where ask mode asks before each write). Kept in
// agyDirs as a Gemini start's are: makeAuditor starts one again when its inbox is not among them.
void D::agentAddDirs(Tile& t, std::vector<std::string>& args) {
  t.agyDirs.clear();
  if (!auditors.isAuditor(t.s.id)) return;
  const std::string inbox = auditorInbox(t.s.id);
  sm.files->makeDirs(inbox);
  t.agyDirs.push_back(inbox);
  args.push_back("--add-dir"); args.push_back(inbox);
}

// Returns the tile's id. Throws for an unknown account, as main.js does.
std::string D::spawnTile(const SpawnSpec& spec, Tile* existing) {
  const bool withAcct = spec.kind == "claude" || spec.kind == "cloud";
  // A program's path is kept from the deck's start, or from the last time Settings was opened. When no file is there
  // any more (an update put the program elsewhere) or none was found then (it was installed since), it is looked for
  // again before this start (0.9.14): a few stats, and only then.
  if (spec.kind == "agy" && (agyExePath.empty() || !sm.files->isFile(agyExePath))) agyRecheck();
  if (spec.kind == "codex" && (codexExePath.empty() || !sm.files->isFile(codexExePath))) codexRecheck();
  if (spec.kind == "grok" && (grokExePath.empty() || !sm.files->isFile(grokExePath))) grokRecheck();
  if (spec.kind == "agy" && agyExePath.empty()) throw std::runtime_error("Gemini (agy) is not installed on this machine");
  if (spec.kind == "codex" && codexExePath.empty()) throw std::runtime_error("Codex is not installed on this machine");
  if (spec.kind == "grok" && grokExePath.empty()) throw std::runtime_error("Grok is not installed on this machine");
  // Claude Code not on this computer (opt.claudeLookup): a NEW Claude or cloud tile is refused here; a restored one is
  // kept, not started, and its pane says so (below)
  if ((spec.kind == "claude" || spec.kind == "cloud") && !claudeFound() && !existing) throw std::runtime_error(kNoClaude);
  // an unknown kind is never started as anything (a tile saved by a later build): refused by name
  if (spec.kind != "claude" && spec.kind != "cloud" && spec.kind != "shell" && spec.kind != "agy" && spec.kind != "codex" && spec.kind != "grok" && !owntiles::isOwnKind(spec.kind)) throw std::runtime_error("unknown tile kind: " + spec.kind);
  // a web tile or a program tile: what it shows or runs is its row of this computer's settings, as the row is now
  const bool own = owntiles::isOwnKind(spec.kind);
  const std::string ownId = !own ? std::string() : spec.ownId ? *spec.ownId : existing ? existing->ownId : std::string();
  const json ownAt = own ? ownRow(spec.kind, ownId) : json();
  if (own && !existing && !ownAt.is_object()) throw std::runtime_error(spec.kind == "web" ? "this web page is not in Settings > Web pages on this computer" : "this program is not in Settings > Programs on this computer");
  const Account* acct = withAcct ? acctById(spec.account) : nullptr;
  if (withAcct && !acct) {
    if (existing && spec.account && !spec.account->empty()) existing->accountGone = true;   // kept, and it says so (meta accountGone)
    throw std::runtime_error("unknown account: " + (spec.account ? *spec.account : std::string("undefined")));
  }
  // a Gemini tile's account row, before anything changes: one that is not in Settings is not started on another
  json ga;
  if (spec.kind == "agy") {
    const std::string want = spec.agyAccount ? *spec.agyAccount : existing ? existing->agyAccount : std::string();
    ga = agyAccountFor(want);
    if (ga.is_null()) {
      if (existing && !want.empty()) existing->accountGone = true;
      throw std::runtime_error(want.empty() || want == "default" ? std::string("name the Gemini account: Settings > Accounts lists ") + (agy::accountsView(js::get(settings, "agy")).empty() ? "none" : "more than one")
        : "the Gemini account \"" + want + "\" is not in Settings > Accounts");
    }
  }
  // a Codex or Grok tile's account row (deck_accounts.cpp; 2026-12-17), the same way: one that is not in Settings is not started on another
  json xa;
  if (spec.kind == "codex" || spec.kind == "grok") {
    const std::string want = spec.agentAccount ? *spec.agentAccount : existing ? existing->agentAccount : std::string();
    xa = agentAccountFor(spec.kind, want);
    if (xa.is_null()) {
      if (existing && !want.empty()) existing->accountGone = true;
      const std::string name = spec.kind == "codex" ? "Codex" : "Grok";
      throw std::runtime_error(want.empty() ? "name the " + name + " account: Settings > Accounts lists " + (agentAccounts(spec.kind).empty() ? "none" : "more than one")
        : "the " + name + " account \"" + want + "\" is not in Settings > Accounts");
    }
  }
  const double at = now();
  std::unique_ptr<Tile> fresh;
  Tile* tile = existing;
  if (!tile) { fresh.reset(new Tile()); tile = fresh.get(); tile->s.id = sm.random->uuid(); tile->createdAt = at; }
  TileState& s = tile->s;
  const std::optional<bool> hadBrowser = s.browser;
  const std::optional<std::string> hadDesk = s.desk;
  s.kind = spec.kind;
  tile->ownId = ownId; tile->ownProblem.clear(); tile->ownWatch = owntiles::StreamWatch();
  if (own) ownNamed(*tile); else s.ownName.clear();        // (a row that is gone: the name it last had)
  s.account = acct ? std::optional<std::string>(acct->id) : std::nullopt;
  tile->accountGone = false; tile->accountDir = acct ? acct->dir : std::string();
  s.sessionId = spec.sessionId && !spec.sessionId->empty() ? spec.sessionId : std::nullopt;
  const std::string settingsCwd = js::truthy(js::get(settings, "cwd")) ? js::toString(js::get(settings, "cwd")) : std::string();
  s.cwd = own ? std::string()                 // (a program's folder is its row's, looked up at each start: never in the meta or tiles.json)
    : spec.cwd && !spec.cwd->empty() ? *spec.cwd
    : spec.kind == "agy" ? agy::startFolder(agy::settingsOf(js::get(settings, "agy")), home, *sm.files)   // ~/gemini, else home
    : spec.kind == "codex" ? codex::startFolder(js::get(settings, "codex"), home, *sm.files)             // Settings' folder, else ~/codex, else home
    : (!settingsCwd.empty() ? settingsCwd : home);
  // a Grok tile: never in the home folder, nor in one that holds it (Grok reads the instruction files there: grok.hpp)
  if (spec.kind == "grok") {
    const bool isWin = sm.env->os() == "win32";
    std::string note;
    const std::string def = grok::startFolder(js::get(settings, "grok"), home, *sm.files, isWin, note);
    if (!spec.cwd || spec.cwd->empty() || grok::homeOrAbove(*spec.cwd, home, isWin)) {
      if (spec.cwd && !spec.cwd->empty()) logEvent("grok", "tile " + id8(s.id) + ": " + *spec.cwd + " is the home folder or holds it: never a Grok tile's folder; " + def + " instead");
      if (!note.empty()) logEvent("grok", note);
      s.cwd = def;
    }
  }
  s.exited = false; s.exitCode.reset(); s.oscTitle.reset();
  tile->tail.reset(); tile->tailFile.clear(); tile->tailOffset = 0;
  tile->replay.reset();
  const std::optional<std::string> cloudId = spec.kind == "cloud" && spec.cloudId && !spec.cloudId->empty() ? spec.cloudId : std::nullopt;
  const bool watched = spec.kind == "claude" || (spec.kind == "cloud" && !cloudId);   // a Claude Code process starts in this pty
  tile->trust.reset(); tile->startup.reset();
  if (watched) {
    tile->trust.reset(new TrustWatch()); tile->trust->since = at;
    Files* files = sm.files;
    tile->startup.reset(new StartupWatch(at, [files](const std::string& p) { return files->stat(p).exists; }));
  }
  s.startedAt = at; s.lastStatus.reset(); s.lastStoppedInit = false;
  // A respawn (move, refresh, restart) keeps the same view, and that view does not change size, so it never sends a
  // resize for the new process. Starting it at a fixed 120x30 left Claude Code painting 120-column lines into a
  // narrower pane: wrapped, overlapping, torn output. Start it at the size the view last reported instead (main.js
  // spawnTile prevSize; Alex, from the Mac branch).
  const bool hadSize = existing && tile->hasLastSize && tile->lastCols > 1 && tile->lastRows > 1;
  // a new tile: the size of the pane it goes into when the shell says it (newTile's cols / rows), so its first paint is
  // already right; else 120 x 30 until the pane's own resize, 150 ms later (2026-12-17)
  const bool given = !hadSize && spec.cols > 1 && spec.rows > 0;
  const int startCols = hadSize ? tile->lastCols : given ? spec.cols : 120, startRows = hadSize ? tile->lastRows : given ? spec.rows : 30;
  tile->hasLastSize = hadSize || given;
  if (given) { tile->lastCols = spec.cols; tile->lastRows = spec.rows; }
  s.asleep = false; s.sleptAt = 0; s.waking = false;
  s.browser = spec.kind == "claude" ? (spec.hasBrowser ? spec.browser : hadBrowser) : std::nullopt;
  s.desk = spec.kind == "claude" ? (spec.hasDesk ? spec.desk : hadDesk) : std::nullopt;
  // (a Start sessions row for a Gemini, Codex or Grok tile names its model: the tile's own from its first start, 0.9.14)
  if (!existing && (spec.kind == "agy" || spec.kind == "codex" || spec.kind == "grok")) { if (!spec.model.empty()) s.model = spec.model; if (!spec.effort.empty()) s.effort = spec.effort; }
  // the tile's own model and effort stay across every start; a spawn is what applies a pending change
  // (Gemini, Codex and Grok keep theirs too, release 41: agentmodel.hpp; what a kind does not take is dropped here)
  if (spec.kind == "agy") { const std::string m = agy::storedModel(json(s.model ? *s.model : std::string())); if (m.empty()) s.model.reset(); else s.model = m; }   // agy's own id (agy.hpp)
  else if (spec.kind == "codex" || spec.kind == "grok") { const std::string m = agentmodel::storedName(json(s.model ? *s.model : std::string())); if (m.empty()) s.model.reset(); else s.model = m; }
  else if (spec.kind != "claude") { s.model.reset(); s.effort.reset(); }
  if (spec.kind == "agy" || spec.kind == "codex" || spec.kind == "grok") { const std::string e = agentmodel::storedEffort(spec.kind, json(s.effort ? *s.effort : std::string())); if (e.empty()) s.effort.reset(); else s.effort = e; }
  s.modelPending = false;
  tile->inShell = false;
  tile->direct = false; tile->claudeBound = false; tile->claudePid = 0; tile->claudeProcStart = json(); tile->followRefused.reset();
  tile->elsewhere.clear(); tile->elsewherePid = 0;          // the same-session guard's mark: every start looks again
  s.cloudTask = spec.kind == "cloud" ? (spec.task && !spec.task->empty() ? spec.task : s.cloudTask) : std::nullopt;
  s.cloudId = cloudId;
  // agy (agy.hpp): the conversation this tile resumes ("" until its first prompt made one), the folder's files at this
  // start (never claimed), and its first Enter since this start (agyClaimTick)
  if (spec.kind == "agy") {
    const std::string want = spec.conversationId && agy::isConversationId(*spec.conversationId) ? *spec.conversationId : agy::isConversationId(tile->agyConversation) ? tile->agyConversation : std::string();
    tile->agyConversation = want;
    tile->agyAccount = js::str(ga["id"]);          // a move names it; refresh, restart, restore keep the tile's; a new tile that names none: the only one
    tile->agyHome = js::str(ga["home"]); tile->agyHomeKnown = true;
  } else { tile->agyConversation.clear(); tile->agyAccount.clear(); tile->agyHome.clear(); tile->agyHomeKnown = false; }
  tile->agyHasSeen = false; tile->agySeen.clear(); tile->agySubmitAt = 0; tile->agyRc = false; tile->agyScanAt = 0;
  // codex (codex.hpp): the session this tile resumes ("" until its first prompt made one); what its file said is kept
  // through a refresh or restart of the same session, and read on from where it was
  if (spec.kind == "codex") {
    const std::string want = spec.codexSession && codex::isSessionId(*spec.codexSession) ? *spec.codexSession : codex::isSessionId(tile->codexSession) ? tile->codexSession : std::string();
    if (want != tile->codexSession) { tile->codexAskAt = 0; tile->codexAskText.clear(); tile->codexFile.clear(); tile->codexHasView = false; tile->codexView = codex::View(); tile->codexName.clear(); }
    tile->codexSession = want;
  } else { tile->codexSession.clear(); tile->codexAskAt = 0; tile->codexAskText.clear(); tile->codexFile.clear(); tile->codexHasView = false; tile->codexView = codex::View(); tile->codexName.clear(); }
  tile->codexHasSeen = false; tile->codexSeen.clear(); tile->codexEnters.clear(); tile->codexScanAt = 0; tile->codexRecent.clear(); tile->codexApproval = false;
  // its Codex / Grok account: a move names it; refresh, restart, restore keep the tile's; a new tile that names none: the only one
  if (spec.kind == "codex" || spec.kind == "grok") {
    // (the same row, another folder than this tile last ran in: the row was given a new folder in Settings - its session
    // is copied there first, deck_accounts.cpp carrySession; a move to another row has copied its own and says so by
    // agentHomeKnown false)
    if (existing && tile->s.kind == spec.kind && tile->agentHomeKnown && tile->agentAccount == js::str(xa["id"]) && tile->agentHome != js::str(xa["home"])) carrySession(*tile, tile->agentHome, js::str(xa["home"]));
    tile->agentAccount = js::str(xa["id"]); tile->agentHome = js::str(xa["home"]); tile->agentHomeKnown = true;
  }
  else { tile->agentAccount.clear(); tile->agentHome.clear(); tile->agentHomeKnown = false; }
  if (spec.kind != "grok") { tile->grokWeekLeft = -1; tile->grokWeekAt = 0; }
  if (spec.hasRemote) tile->agyRemote = spec.remote;      // its own remote control, named with this start (kept over refreshes and restarts)
  tile->codexStart = ++codexStarts; tile->codexLooked = false;   // a look of its files planned before this start is dropped (codexLook)
  // grok (grok.hpp): what this process drew and whether it has its session open are its own; the session's view is
  // kept through a refresh of the same session (spawnTile's grok branch below picks the session)
  if (spec.kind != "grok") { tile->grokSession.clear(); tile->grokDir.clear(); tile->grokHasView = false; tile->grokView = grok::View(); }
  tile->grokOpen = false; tile->grokRecent.clear(); tile->grokApproval = false; tile->grokApprovalAt = 0; tile->grokCompactAt = 0; tile->grokScanAt = 0;
  tile->grokStart = ++grokStarts; tile->grokLooked = false;     // ...and of its session's (grokLook)
  tile->typedText = false;                                     // a new process: its prompt is empty (agentsleep.hpp)
  if (s.lastStoppedAt == 0) s.lastStoppedAt = at;

  auto adopt = [&] { if (fresh) tiles.push_back(std::move(fresh)); };
  // A start that fails says so in the tile's terminal. A NEW tile has no pane yet: the line waits in its replay. A tile
  // that is already on screen (a restart, a refresh, a wake) had its pane cleared and then got nothing, so it stayed
  // blank whatever was pressed (the office deck, 2026-12-27: two Codex tiles after Codex's own update had left its
  // program half written); its panes are told now, with what a person can do when Windows would not run the file.
  auto failed = [&](const std::string& file, const std::string& why) {
    s.exited = true; s.exitCode = -1; s.running = false;
    const std::string line = "\r\n[claude-deck] failed to start " + file + ": " + why + owntiles::startHint(why) + "\r\n";
    if (fresh) tile->replay.pushUncounted(line); else say(*tile, line);
    logEvent("spawn", "tile " + id8(s.id) + " (" + s.kind + "): failed to start " + file + ": " + why);
    adopt(); saveState(); pushMeta();
    return s.id;
  };
  // a program tile that could not be started says why in its terminal, and stays (never a throw: Enter tries again)
  auto notStarted = [&](const std::string& why, bool again) {
    tile->pty.reset(); tile->pid = 0;
    s.running = false; s.exited = true; s.exitCode.reset(); s.modes.reset();
    tile->ownProblem = "not started";
    logEvent("spawn", "tile " + id8(s.id) + " (program): not started: " + why);
    adopt();
    say(*tile, owntiles::deckLine(why + (again ? owntiles::kTryAgain : "")));
    saveState(); pushMeta();
    return s.id;
  };

  // A cloud tile that has its session runs nothing on this machine. A web tile never does: the shell draws its page.
  if ((spec.kind == "cloud" && cloudId) || spec.kind == "web") {
    tile->pty.reset(); tile->pid = 0; s.running = false; s.modes.reset();
    adopt(); saveState(); pushMeta();
    return s.id;
  }

  // THE SAME-SESSION GUARD (2026-11-24; onedeck.hpp holderOf): a session another process holds - the other Claude
  // Deck's tile, or a Claude process in a terminal - is never resumed here as well. The tile says "open elsewhere";
  // nothing is killed. In the first minute after the deck started a terminal holder is looked at again (5 times, 2 s
  // apart): after a deck restart the old deck's sessions can still be on their way out.
  if (spec.kind == "claude" && s.sessionId && !s.sessionId->empty()) {
    const onedeck::Holder h = sessionHolder(*s.sessionId);
    if (h.held) {
      const std::string where = h.where == "deck" ? std::string("in the other deck") : "in another window (pid " + js::numberText(h.pid) + ")";
      if (h.where == "terminal" && at - deckStartedAt < 60000 && tile->elsewhereTries < 5) {
        tile->elsewhereTries++;
        const std::string id = s.id; const SpawnSpec again = spec;
        setTimer(2000, [this, id, again] { queueSpawn([this, id, again] {
          Tile* t = tileById(id);
          if (!t || t->pty || t->elsewhere.empty()) return;
          try { spawnTile(again, t); } catch (...) {}
        }); });
      } else tile->elsewhereTries = 0;
      tile->elsewhere = h.where; tile->elsewherePid = h.pid;
      tile->pty.reset(); tile->pid = 0; s.running = false; s.exited = true; s.exitCode.reset(); s.modes.reset();
      tile->trust.reset(); tile->startup.reset();
      tile->replay.pushUncounted("\r\n[claude-deck] this session is open " + where + ": it is not resumed here as well.\r\n");
      logEvent("onedeck", "tile " + id8(s.id) + ": session " + *s.sessionId + " is open " + where + ": not resumed here");
      adopt(); saveState(); pushMeta();
      return s.id;
    }
  }
  PtySpawn ps;
  if (spec.kind == "shell") {
    ps.file = opt.shellFile; ps.args = opt.shellArgs;
    if (!spec.runFile.empty()) { ps.file = spec.runFile; ps.args = spec.runArgs; }   // (a page's commands, once: deck_run.cpp)
    ps.env = baseEnv(sm.env->environment());
    // the deck's contract with what it hosts: which tile this is, and where the state file is (presence.hpp)
    for (const auto& kv : tileEnv(s.id, presenceFile())) envPut(ps.env, kv.first, kv.second);
    // ...and where the deck keeps its state, so the deck-triggers skill (and anything else) finds this deck's folder
    envPut(ps.env, "CLAUDE_DECK_USERDATA", stateDir);
  } else if (spec.kind == "program") {
    // the person's own command, from its row in Settings as it is now (deck_own.cpp)
    const std::string why = programLaunch(*tile, ownAt, ps);
    if (!why.empty()) return notStarted(why, ownAt.is_object());
    if (ps.cwd.empty()) ps.cwd = sm.env->resolvePath(!settingsCwd.empty() ? settingsCwd : home);   // none named: where a terminal tile starts
  } else if (spec.kind == "agy") {
    ps.unicodeKeys = true;                    // (seams.hpp: agy loses the link marks and every other such character otherwise)
    // `agy` or `agy --conversation <id>`, the secret variables removed (agy.hpp launch). No account, no CLAUDE_CONFIG_DIR,
    // none of the Claude Code watchers (trust prompt, startup dialogs: `watched` is false); never -c, never
    // --dangerously-skip-permissions. DECK_TILE_ID names the tile to agy's statusLine bridge.
    // a tile on another Gemini account runs that install's agy with its home folder as the user's home (agy.hpp accountEnv)
    const std::string agyExe = js::str(ga["exe"]).empty() ? agyExePath : js::str(ga["exe"]);
    const bool isWin = sm.env->os() == "win32";
    // a Gemini AUDITOR writes its children's prompts into its inbox, outside its workspace: agy lets it only with --add-dir
    // ...and every Gemini tile writes its pause file (Pause, 2026-12-08) into the deck's pause folder the same way
    tile->agyDirs.clear(); sm.files->makeDirs(agyPauseDir()); tile->agyDirs.push_back(agyPauseDir());   // (beside the deck's folder, not in it: deck_impl.hpp agyPauseDir)
    if (auditors.isAuditor(s.id)) tile->agyDirs.push_back(auditorInbox(s.id));
    // a pause that began before its file moved (a release 28 / 29 deck): the folder THAT file is in stays writable for it
    { const std::string f = pauses.fileOf(s.id), d = f.empty() ? std::string() : dirName(f); if (!d.empty() && std::find(tile->agyDirs.begin(), tile->agyDirs.end(), d) == tile->agyDirs.end()) tile->agyDirs.push_back(d); }
    // what the account rules hide from this account (deck_rules.cpp): its variables are taken out here, so agy's own
    // list has nothing left to do; a folder hidden from it is not handed over
    tile->agyDirs.erase(std::remove_if(tile->agyDirs.begin(), tile->agyDirs.end(), [&](const std::string& d) { return ruleFolderHidden("gemini", js::str(ga["id"]), d); }), tile->agyDirs.end());
    const EnvList genv = ruleEnv("gemini", js::str(ga["id"]), providers::accountEnv("gemini", baseEnv(sm.env->environment()), ga, isWin));
    json gset = js::get(settings, "agy").is_object() ? settings["agy"] : json::object(); gset["stripEnv"] = json::array();
    gset["remoteControl"] = remoteFor(*tile) == std::optional<bool>(true);   // the tile's own switch, else its account's (2026-12-11; per account 2026-12-17)
    const agy::Launch l = agy::launch(agyExe, tile->agyConversation, genv, gset, isWin, s.id, tile->agyDirs, s.model ? *s.model : std::string());
    ps.file = l.file; ps.args = l.args; ps.env = l.env;
    agentmodel::apply("agy", ps.args, std::string(), s.effort ? *s.effort : std::string());   // the tile's own effort (--effort; release 41)
    // THE DECK'S OWN STATUS BRIDGE (agybridge.hpp; release 41): agy's statusLine for this session only (--settings), the
    // deck's program in its status mode, writing the status file this tile reads; the person's own statusLine (their agy
    // settings.json, read, never written) is run after it. A shell with none (opt.agyStatusCommand ""): as before.
    if (!opt.agyStatusCommand.empty()) {
      const std::string own = js::str(ga["home"]);
      std::string text; json personal;
      if (sm.files->read(joinPath(joinPath(joinPath(own.empty() ? home : own, ".gemini"), "antigravity-cli"), "settings.json"), text)) {
        const json j = json::parse(text, nullptr, false, true);
        if (j.is_object() && j.contains("statusLine")) personal = j["statusLine"];
      }
      agy::withBridge(ps.args, agy::bridgeSetting(opt.agyStatusCommand, personal));
      envPut(ps.env, agy::kStatusDirEnv, agyDirsOf(*tile).status);
      const std::string next = agy::personalStatusCommand(personal);
      ps.env.erase(std::remove_if(ps.env.begin(), ps.env.end(), [](const std::pair<std::string, std::string>& kv) { return kv.first == agy::kStatusNextEnv; }), ps.env.end());
      if (!next.empty()) envPut(ps.env, agy::kStatusNextEnv, next);
    }
    for (const auto& kv : tileEnv(s.id, presenceFile())) envPut(ps.env, kv.first, kv.second);
    envPut(ps.env, "CLAUDE_DECK_USERDATA", stateDir);
    envPut(ps.env, kSkillDraftsEnv, draftsDirOf(s.cwd));  // where it writes a skill it proposes (deck_skilldrafts.cpp)
    // its own link key for this start, as a Claude tile's (links.hpp; 2026-12-08): agy passes its environment down to what
    // it runs, so bin/deck-link in a Gemini tile proves which tile it is
    tile->linkKey = sm.random->hex(16); envPut(ps.env, kLinksKeyEnv, tile->linkKey);
    tile->agyStatus.reset();                  // what this process's statusLine writes (agyTileTick), never the last one's
    tile->agyStart = ++agyStarts; tile->agyStatusRead = false;   // ...not looked at yet: a look planned before this start is dropped (agyLook)
    tile->agyWaiting = false; tile->agyTail.clear(); tile->agyQuietUntil = 0; tile->agyRecent.clear();   // its permission prompt (agyWatch)
    tile->agyRc = std::find(l.args.begin(), l.args.end(), "--remote-control") != l.args.end();   // agy makes its conversation at the start
    if (tile->agyConversation.empty()) { tile->agySeen = agy::seenNames(agyFiles(ga)); tile->agyHasSeen = true; }
    // a deck that may not start sessions starts no agy either (a --no-claude test deck)
    if (!opt.allowClaude) { s.modes.reset(); return failed(l.file, "starting sessions is switched off in the native local deck (allowClaude)"); }
    // its standard error goes to a file of its own, emptied at each start, never onto its pane (seams.hpp
    // PtySpawn::stderrFile; 2026-12-11: a refused remote-control link was printed over the UI every few seconds)
    { const std::string dir = joinPath(stateDir, "agy-stderr");
      tile->agyErrFile = joinPath(dir, s.id + ".log"); tile->agyErrCheckedAt = at; tile->agyErrRead = 0; tile->agyRcRefused = false;
      sm.files->makeDirs(dir); sm.files->truncate(tile->agyErrFile);
      ps.stderrFile = tile->agyErrFile; }
  } else if (spec.kind == "codex") {
    // `codex --no-daemon [-p <profile>] -C <folder>`, or the same after `resume <id>` (codex.hpp launch): the program
    // of the npm install itself, the variables Settings keeps out of Codex sessions removed. No account, no
    // CLAUDE_CONFIG_DIR, none of the Claude Code watchers; never a flag that lifts Codex's sandbox or its approvals:
    // what the session may do is Codex's own configuration (the profile named in Settings).
    // Its account (2026-12-17): CODEX_HOME = the row's folder (none: as the deck has it), then what the account rules hide.
    const bool isWin = sm.env->os() == "win32";
    const EnvList cenv = ruleEnv("codex", tile->agentAccount, providers::accountEnv("codex", baseEnv(sm.env->environment()), json{ { "dir", tile->agentHome } }, isWin));
    const codex::Launch l = codex::launch(codexExePath, tile->codexSession, cenv, js::get(settings, "codex"), isWin, sm.env->resolvePath(s.cwd));
    ps.file = l.file; ps.args = l.args; ps.env = l.env;
    agentmodel::apply("codex", ps.args, s.model ? *s.model : std::string(), std::string());   // the tile's own model (-m; release 41)
    for (const auto& kv : tileEnv(s.id, presenceFile())) envPut(ps.env, kv.first, kv.second);
    envPut(ps.env, "CLAUDE_DECK_USERDATA", stateDir);
    envPut(ps.env, "CLAUDE_DECK_SUMMARIES", "1");               // a summary page has a Dismiss button here (asks.cpp deckBeat `summaries`)
    envPut(ps.env, kAgentAsksEnv, agentAsksDir(s.cwd));   // where its ask-page skill puts a page for the deck (deck_agentasks.cpp)
    envPut(ps.env, kSkillDraftsEnv, draftsDirOf(s.cwd));  // where it writes a skill it proposes (deck_skilldrafts.cpp)
    agentLinkEnv(*tile, ps.env);           // its key for bin/deck-link, and the folder it writes its requests in (release 41)
    agentAddDirs(*tile, ps.args);          // an auditor writes its children's prompts into its inbox: --add-dir (row 3.6)
    // the session files that are there now are never this tile's (its own is born at its first prompt: codexClaimTick)
    if (tile->codexSession.empty()) {
      const std::string dir = codexSessionsOf(*tile);
      codexKnown[dir] = codex::listRollouts(dir, codexKnown[dir], *sm.files);
      tile->codexSeen = codex::seenIds(codexKnown[dir]); tile->codexHasSeen = true;
    }
    // a deck that may not start sessions starts no codex either (a --no-claude test deck)
    if (!opt.allowClaude) { s.modes.reset(); return failed(l.file, "starting sessions is switched off in the native local deck (allowClaude)"); }
  } else if (spec.kind == "grok") {
    // `grok --cwd <folder> -s <id> --permission-mode default --no-leader --no-auto-update [-m <model>]` - the deck
    // names the session - or `--resume <id>` in the place of `-s` once that session's folder is there (grok.hpp launch).
    // A session whose folder never appeared (its first start never got past Grok's first-run screens) is not resumed:
    // a new id. Never a flag that lifts its asking; on a Mac `--sandbox workspace`, on Windows none (it does nothing there).
    const bool isWin = sm.env->os() == "win32";
    const std::string cwd = sm.env->resolvePath(s.cwd);
    const std::string want = spec.grokSession && grok::isSessionId(*spec.grokSession) ? lowerAscii(*spec.grokSession) : tile->grokSession;
    const std::string folder = grok::sessionFolder(joinPath(grokHomeOf(*tile), "sessions"), want, cwd, *sm.files);
    std::string resumeId, newId;
    if (!folder.empty()) resumeId = want;
    else {
      newId = lowerAscii(sm.random->uuid());
      if (!want.empty()) logEvent("grok", "tile " + id8(s.id) + ": its session " + want + " never made its folder: a new session, " + newId);
    }
    const std::string sid = resumeId.empty() ? newId : resumeId;
    // a new id given while the deck restores is saved as soon as it may be: nothing else may happen before the next start
    if (sid != tile->grokSession || sid != want) { tile->grokHasView = false; tile->grokView = grok::View(); if (restoring(now())) grokUnsaved = true; }
    tile->grokSession = sid; tile->grokDir = folder;
    // its account (2026-12-17): GROK_HOME = the row's folder (none: as the deck has it), then what the account rules hide
    const EnvList genv = ruleEnv("grok", tile->agentAccount, providers::accountEnv("grok", baseEnv(sm.env->environment()), json{ { "dir", tile->agentHome } }, isWin));
    const grok::Launch l = grok::launch(grokExePath, newId, resumeId, genv, js::get(settings, "grok"), isWin, cwd);
    ps.file = l.file; ps.args = l.args; ps.env = l.env;
    // remote control off (docs.grok.com/build/features/remote-control, Grok Build 2.0 and later: "GROK_REMOTE_CONTROL=0
    // turns it off only for the Grok you start with it"); no start option switches it on (its /remote does)
    if (remoteFor(*tile) == std::optional<bool>(false)) envPut(ps.env, "GROK_REMOTE_CONTROL", "0");
    agentmodel::apply("grok", ps.args, s.model ? *s.model : std::string(), s.effort ? *s.effort : std::string());   // the tile's own model (-m) and effort (--reasoning-effort; release 41)
    for (const auto& kv : tileEnv(s.id, presenceFile())) envPut(ps.env, kv.first, kv.second);
    envPut(ps.env, "CLAUDE_DECK_USERDATA", stateDir);
    envPut(ps.env, "CLAUDE_DECK_SUMMARIES", "1");               // a summary page has a Dismiss button here (asks.cpp deckBeat `summaries`)
    envPut(ps.env, kAgentAsksEnv, agentAsksDir(s.cwd));   // where its ask-page skill puts a page for the deck (deck_agentasks.cpp)
    envPut(ps.env, kSkillDraftsEnv, draftsDirOf(s.cwd));  // where it writes a skill it proposes (deck_skilldrafts.cpp)
    agentLinkEnv(*tile, ps.env);           // its key for bin/deck-link, and the folder it writes its requests in (release 41)
    agentAddDirs(*tile, ps.args);          // an auditor writes its children's prompts into its inbox: --add-dir (row 3.6)
    if (!opt.allowClaude) { s.modes.reset(); return failed(l.file, "starting sessions is switched off in the native local deck (allowClaude)"); }
    // THE FENCE (grok.hpp fence): no Grok while it would apply Claude's own settings
    { const std::string why = grokFenceFor(tile->agentHome, cwd); if (!why.empty()) { s.modes.reset(); return failed(l.file, why); } }   // (its account's own config.toml)
    // its default folder is made when missing; an instruction file Grok will read there is said in the log
    if (!sm.files->isDir(cwd)) sm.files->makeDirs(cwd);
    { const std::string f = grok::instructionFile(cwd, *sm.files); if (!f.empty()) logEvent("grok", "tile " + id8(s.id) + ": its folder has " + f + ": Grok reads it"); }
    logEvent("grok", "tile " + id8(s.id) + ": " + (resumeId.empty() ? "new session " : "resumes session ") + sid + " in " + cwd);
  } else {
    // THE SEAM. Everything main.js's Claude branches decide is decided here…
    ClaudeLaunch launch;
    if (spec.moveFrom && !spec.moveFrom->empty()) {
      // userswitch copies the transcript into the target account and execs `claude --resume <id>` there
      const Account* from = acctById(spec.moveFrom);
      std::string us = opt.userswitch; for (char& c : us) if (c == '\\') c = '/';
      launch.file = opt.bash;
      launch.args = { us, "--start" };
      if (spec.force) launch.args.push_back("--force");
      launch.args.push_back(acct->id);
      launch.args.push_back((from ? from->id : *spec.moveFrom) + " --resume " + (s.sessionId ? *s.sessionId : std::string("null")));
      launch.env = ruleEnv("claude", acct->id, envFor(sm.env->environment(), *acct));   // main.js envFor: the registry's rule, then what the account rules hide from this account (deck_rules.cpp)
      envPut(launch.env, "USERSWITCH_ZSHRC", aliasFile);
      // a move AWAY from an account that is no longer in Settings: userswitch finds the source by its keyword, so it
      // reads a copy of the keyword file with one more line, naming the folder the tile last ran in (spec.moveDir)
      if (!from && !spec.moveDir.empty()) {
        const bool win = sm.env->os() == "win32";
        std::string text; sm.files->read(aliasFile, text);
        if (!text.empty() && text.back() != '\n') text += '\n';
        const bool std_ = lowerAscii(normalizePath(spec.moveDir, win)) == lowerAscii(standardDirOf(home, win));
        std::string dir = spec.moveDir; if (win) for (char& c : dir) if (c == '\\') c = '/';
        text += aliasLine(*spec.moveFrom, dir, std_) + "\n";
        const std::string tmp = joinPath(stateDir, "aliases-move.txt");
        sm.files->write(tmp, text);
        envPut(launch.env, "USERSWITCH_ZSHRC", tmp);
      }
      if (s.browser) envPut(launch.env, "CLAUDE_CODE_ENABLE_CFC", *s.browser ? "1" : "0");
      // userswitch takes no flags: the tile's own model and effort ride in the environment (the next plain start uses the flags)
      if (s.model && !s.model->empty()) envPut(launch.env, "ANTHROPIC_MODEL", *s.model);
      if (s.effort && !s.effort->empty()) envPut(launch.env, "CLAUDE_CODE_EFFORT_LEVEL", *s.effort);
      if (s.desk && !s.desk->empty()) envPut(launch.env, "CLAUDE_ONCALL_KIND", *s.desk + "-desk");
      launch.cwd = s.cwd; launch.sessionId = s.sessionId ? *s.sessionId : std::string();
    } else if (spec.kind == "cloud") {
      // `claude --cloud "<task>"` makes the session, prints its link and exits 0 (cloudCreated reads the link off
      // the output). The run is on screen in the tile, so a refusal or a question on the way is answerable.
      launch.file = claudeProgram();
      launch.args = { "--cloud", s.cloudTask ? *s.cloudTask : std::string() };
      launch.env = ruleEnv("claude", acct->id, envFor(sm.env->environment(), *acct));   // main.js envFor: the registry's rule, then what the account rules hide from this account (deck_rules.cpp)
      launch.cwd = s.cwd;
    } else {
      ClaudeLaunchInput in;
      in.parentEnv = sm.env->environment(); in.claudeExe = claudeProgram(); in.account = *acct;
      in.sessionId = s.sessionId ? *s.sessionId : std::string();
      in.transcriptExists = !in.sessionId.empty() && !findTranscript(acct->dir, in.sessionId).empty();
      in.browser = s.browser; in.desk = s.desk; in.cwd = s.cwd; in.freshUuid = sm.random->uuid();
      in.model = !spec.model.empty() ? spec.model : (s.model ? *s.model : std::string());   // a desk launch's model wins for its one start
      in.effort = !spec.effort.empty() ? spec.effort : (s.effort ? *s.effort : std::string()); in.prompt = spec.prompt; in.name = spec.name;
      in.remote = remoteFor(*tile);              // remote control: the tile's own, else its account's (2026-12-17)
      in.stripEnv = ruleHidden("claude", acct->id, envFor(sm.env->environment(), *acct)); in.isWin = sm.env->os() == "win32";   // what the account rules hide from this account
      launch = claudeLaunch(in);
      s.sessionId = launch.sessionId;
      tile->direct = spec.kind == "claude";   // the pty's pid is this claude.exe's (followTiles)
    }
    // the account chose the fullscreen renderer: keep it on even when Claude Code's boot canary would fall back to the
    // classic one for a launch (a PC reset or a deck that died left a start unfinished; lib/tuimode.js, main.js)
    if (acct && spec.kind != "cloud") { std::string text; if (sm.files->read(joinPath(acct->dir, "settings.json"), text) && tuiFullscreen(text)) envPut(launch.env, kTuiFullscreenEnv, "1"); }
    for (const auto& kv : tileEnv(s.id, presenceFile())) envPut(launch.env, kv.first, kv.second);
    envPut(launch.env, "CLAUDE_DECK_USERDATA", stateDir);
    // a Claude tile's own key for this start (links.hpp): bin/deck-link proves with it which tile it runs in, so no session
    // sends as another. New on every start, kept in memory only.
    if (spec.kind != "cloud") { tile->linkKey = sm.random->hex(16); envPut(launch.env, kLinksKeyEnv, tile->linkKey); }
    tile->lastLaunch = launch;
    // making a session in Anthropic's cloud has its own switch, on top of allowClaude
    if (spec.kind == "cloud" && opt.allowClaude && !opt.allowCloudCreate) { s.modes.reset(); return failed(launch.file, "making cloud sessions is switched off in the native local deck (allowCloudCreate)"); }
    // Claude Code is not on this computer: the tile stays, not started, and says so (a later install: Restart)
    if (!claudeFound()) { s.modes.reset(); return failed(launch.file, kNoClaude); }
    // …and the launch itself happens only when the deck was told it may start Claude sessions.
    if (!opt.allowClaude) { s.modes.reset(); return failed(launch.file, "starting Claude sessions is switched off in the native local deck (allowClaude)"); }
    ps.file = launch.file; ps.args = launch.args; ps.env = launch.env;
  }
  if (spec.kind != "program") ps.cwd = sm.env->resolvePath(s.cwd);        // node-pty: cwd = path.resolve(cwd)
  ps.cols = startCols; ps.rows = startRows;

  s.modes.reset();                            // a new process starts with no modes
  tile->decoder.reset();
  const uint64_t gen = nextGen++;
  std::string err;
  std::unique_ptr<Pty> p = sm.ptys->spawn(ps, gen, &err);
  if (!p && spec.kind == "program") return notStarted(owntiles::programName(ps.file) + " could not be started: " + err, true);
  if (!p) return failed(ps.file, err);
  tile->pid = p->pid();
  ownPids.insert((double)tile->pid);          // this deck's own process, ever: never "elsewhere" (the same-session guard)
  tile->pty = watchWrites(std::move(p), s.id); tile->gen = gen; s.running = true; s.ptyCols = startCols; s.ptyRows = startRows;   // (every write watched: deck_keys.cpp)
  adopt(); saveState(); pushMeta();
  if (s.kind == "agy") syncAgyUsage();        // its quota poller runs while an agy tile does
  return s.id;
}

// ---------------------------------------------------------------- Claude Code's startup dialogs (spawnTile's onData)
// The size the tile's pane last asked for (a real resize meanwhile wins), else the pty's before the cycle's first nudge.
void D::trustOwnSize(const Tile& t, int& cols, int& rows) const {
  if (t.hasLastSize && t.lastCols > 1 && t.lastRows > 0) { cols = t.lastCols; rows = t.lastRows; return; }
  cols = t.trust && t.trust->baseCols > 1 ? t.trust->baseCols : (t.pty ? t.pty->cols() : 0);
  rows = t.trust && t.trust->baseRows > 0 ? t.trust->baseRows : (t.pty ? t.pty->rows() : 0);
}
// A pty the stream cycle left a column off goes back to the tile's own size: on every way out of the watch, and when one
// answering gives up. (A pty that is gone needs nothing: a new one starts at it.)
void D::trustUnnudge(Tile& t) {
  if (!t.trust || !t.trust->nudged || !t.pty) return;
  t.trust->nudged = false;
  int c = 0, r = 0; trustOwnSize(t, c, r);
  if (c > 1 && r > 0 && (t.pty->cols() != c || t.pty->rows() != r)) t.pty->resize(c, r);
}
// Every way out of the watch (answered, another screen twice, the session opened, a person's key) ends here.
void D::trustEnd(Tile& t) {
  if (!t.trust) return;
  trustUnnudge(t);
  TrustWatch& w = *t.trust;
  w.done = true; w.waitsForPerson = false; w.screen.reset();
}
// a screen row for deck.log: 80 bytes of it at most, never half a character
static std::string trustRowForLog(const std::string& s) {
  if (s.size() <= 80) return s;
  std::string row = s.substr(0, 80);
  while (!row.empty() && ((unsigned char)row.back() & 0xC0) == 0x80) row.pop_back();
  if (!row.empty() && (unsigned char)row.back() >= 0xC0) row.pop_back();
  return row;
}
// One answering's limits (main.js TRUST_MAX_LOOKS / TRUST_MAX_MS: 40 looks, two minutes since it began) are reached: the
// prompt may still be up. One line in deck.log, and the tile is shown waiting ("startup: trust prompt", the toast of any
// wait) so a person notices it. The watch goes on: a new paint of the prompt is answered again (at most 3 answerings).
void D::trustGaveUp(Tile& t) {
  TrustWatch& w = *t.trust;
  const int looks = w.tries - 1;
  trustUnnudge(t);
  w.answering = false; w.waitsForPerson = true; w.rounds++; w.text.clear(); w.entered = false; w.keyAt = 0; w.misses = 0; w.quiet = 0;
  logEvent("trust", "tile " + t.s.id + ": gave up after " + std::to_string(looks) + " looks; the folder-trust prompt may still be up: the tile is shown waiting for its person"
    + (w.rounds < 3 ? std::string(" (a new paint of the prompt is answered again)") : std::string()));
  // why, when the screen says it (2026-12-18: Claude Code 2.1.352 added a row to the dialog; the log said only "gave up")
  if (!w.odd.empty() && !w.tolerant)
    logEvent("trust", "tile " + id8(t.s.id) + ": the prompt and its marker were on the screen, but a row under the marked option is not one of the dialog's the deck knows: \"" + trustRowForLog(w.odd) + "\" - and the screen kept changing: no key was sent");
  w.odd.clear(); w.oddLooks = OddLooks(); w.tolerant = false;
  pushMeta();
}
// The session has OPENED: the folder-trust watch (and the startup dialogs' watch) is over for this start. A running session
// whose conversation or files show the dialog's words never gets a key for them.
void D::trustOpened(Tile& t, const std::string& how) {
  if (t.trust && !t.trust->done) {
    const TrustWatch& w = *t.trust;
    const bool sawWords = !w.entered && (w.answering || w.rounds > 0 || trustPromptSeen(w.text));   // (after the deck's Enter: answered)
    trustEnd(t);
    if (sawWords) logEvent("trust", "tile " + id8(t.s.id) + ": its session has opened (" + how + "): the folder-trust watch is over for this start, no key is sent");
  }
  if (t.startup && !t.startup->done) t.startup->finish();
}
// The person's own key into the tile (personWrite, deck_keys.cpp: the one path a person's typing takes) ends the watch for
// this start: the prompt, up now or still to come, is theirs. A terminal's reply and a phone's scroll are not keys.
static bool phoneScroll(const std::string& s);   // (below, with the input)
void D::trustPersonKey(Tile& t, const std::string& data) {
  if (!t.trust || t.trust->done || terminalReply(data) || phoneScroll(data)) return;
  trustEnd(t);
  logEvent("trust", "tile " + id8(t.s.id) + ": a key was typed into it: the folder-trust prompt is left to the person");
}
// The input-box look the output's pieces did not make (they came within 250 ms of the last one)
void D::trustOpenLook(const std::string& id, uint64_t gen) {
  Tile* t = tileById(id);
  if (!t || !t->pty || t->gen != gen || !t->trust || t->trust->done) return;
  TrustWatch& w = *t->trust;
  w.openLookDue = false;
  if (!w.screen) return;
  w.openLookAt = now();
  if (composerSeen(w.screen->lines())) trustOpened(*t, "its input box is on the screen");
}
// THE SCREEN FIRST (2026-12-17, audit row A8; main.js probeTrust / lib/trustprompt.js probeStep): the core keeps the tile's
// screen while the watch runs (trustscreen.hpp), so a look reads the rows as they are on screen, whatever cursor moves
// drew them. One look, at most one key: Enter only with the marker SEEN on Yes, Down only with it seen on No. A key never
// goes within 150 ms of the last paint (Claude Code 2.1.334 refuses it and puts the focus back on No), nor before the
// repaint that follows the deck's own last key (a late repaint is not read as the screen it replaces). A person's own
// key ends it. The screen never showing the prompt the output showed (20 looks): the stream cycle below, as before.
void D::trustLook(const std::string& id, uint64_t gen) {
  Tile* t = tileById(id);
  if (!t || !t->pty || t->gen != gen || !t->trust || t->trust->done || !t->trust->answering) return;
  TrustWatch& w = *t->trust;
  const double at = now();
  if (t->s.lastKeyAt > w.answerSince) { trustEnd(*t); logEvent("trust", "tile " + id8(id) + ": a key was typed into it: the folder-trust prompt is left to the person"); return; }
  if (!w.screen) { trustByStream(*t, gen, "no screen of it (the setting came on after it started)"); return; }
  const auto again = [this, id, gen](double ms) { setTimer(ms, [this, id, gen] { trustLook(id, gen); }); };
  if (w.keyAt > 0 && w.lastOutputAt < w.keyAt && at - w.keyAt < 3000) { again(150); return; }   // its repaint after our key: not yet
  if (at - w.lastOutputAt < 150) { again(151 - (at - w.lastOutputAt)); return; }               // a paint still coming in
  // main.js TRUST_MAX_LOOKS / TRUST_MAX_MS: 40 looks, two minutes since the answering began
  if (++w.tries > 40 || at - w.answerSince > 120000) { trustGaveUp(*t); return; }
  const std::vector<std::string> lines = w.screen->lines();
  const ScreenTrust sc = screenTrust(lines);
  w.odd = sc.prompt && !sc.marker.empty() && !sc.standing && !sc.composer ? sc.odd : std::string();
  // a dialog with a row the deck does not know (a later Claude Code's): the same screen for 5 looks, no input box - the
  // dialog all the same (startup.hpp trustOddLook), said once with the row
  if (!w.tolerant && trustOddLook(w.oddLooks, sc, lines)) {
    w.tolerant = true;
    logEvent("trust", "tile " + id8(id) + ": the prompt and its marker stand on the screen with a row under the marked option the deck does not know (\"" + trustRowForLog(w.odd)
      + "\"); the screen has not changed for " + std::to_string(TRUST_ODD_LOOKS) + " looks and no input box is up: taken as the dialog");
  }
  // (a key only for the dialog where it STANDS: its words higher up, with other rows below them, are a conversation's or
  // a file's - a resumed session's history - never the dialog; the input box: opened. lib/trustprompt.js probeStep)
  const std::string step = trustScreenStep(sc, w.entered, w.tolerant);
  if (step == "opened") { trustOpened(*t, "its input box is on the screen"); return; }
  if (step == "answered") { trustEnd(*t); return; }
  if (step == "enter" || step == "down") { if (t->startup) t->startup->keySent(); w.keyAt = at; w.misses = 0; }   // what follows is a new paint
  if (step == "enter") { w.entered = true; t->pty->write("\r"); again(1500); return; }
  if (step == "down") { t->pty->write("\x1b[B"); again(600); return; }
  if (!sc.prompt && !w.entered && ++w.misses >= 20) { trustByStream(*t, gen, "the screen did not show the prompt the output did"); return; }
  again(600);
}
void D::trustByStream(Tile& t, uint64_t gen, const std::string& why) {
  TrustWatch& w = *t.trust;
  logEvent("trust", "tile " + id8(t.s.id) + ": " + why + ": the prompt is read off the output stream");
  w.byStream = true; w.tries = 0; w.answerSince = now();   // (the screen stays: its input box says the session has opened)
  const std::string id = t.s.id;
  setTimer(200, [this, id, gen] { trustCycle(id, gen); });
}
// THE STREAM (main.js trustWatch's cycle): the fallback, and what a tile watched without a screen of its own reads.
void D::trustCycle(const std::string& id, uint64_t gen) {
  Tile* t = tileById(id);
  if (!t || !t->pty || t->gen != gen || !t->trust || t->trust->done || !t->trust->answering) return;
  TrustWatch& w = *t->trust;
  // a person's own key ends it: the dialog (or whatever is up) is theirs to answer
  if (t->s.lastKeyAt > w.answerSince) { trustEnd(*t); logEvent("trust", "tile " + id8(id) + ": a key was typed into it: the folder-trust prompt is left to the person"); return; }
  // main.js TRUST_MAX_LOOKS / TRUST_MAX_MS: 40 looks, two minutes since the answering began
  if (++w.tries > 40 || now() - w.answerSince > 120000) { trustGaveUp(*t); return; }
  w.text.clear();
  // a full repaint is had by changing the pty's size by one column (main.js), but AROUND the tile's own size: one column
  // off it, then back on it at the next look, never further (until 2026-12-17 each look took one more column away, and
  // nothing put it back: a pane of 71 columns was drawn into for 69 or 70)
  { int c = 0, r = 0;
    if (!w.nudged) { w.baseCols = t->pty->cols(); w.baseRows = t->pty->rows(); }
    trustOwnSize(*t, c, r);
    const int to = t->pty->cols() == c ? (c > 100 ? c - 1 : c + 1) : c;
    t->pty->resize(to, r); w.nudged = true; }
  setTimer(800, [this, id, gen] {
    Tile* tile = tileById(id);
    if (!tile || !tile->pty || tile->gen != gen || !tile->trust || tile->trust->done) return;
    TrustWatch& tw = *tile->trust;
    // one look decides one key (startup.cpp trustStreamStep = lib/trustprompt.js streamStep): a look without text, or
    // with the dialog's top but not yet its options, is "look again", never "answered" (2026-12-07: 20 tiles
    // restarting at once, one repaint came later than these 800 ms and the watch ended with the dialog up)
    const std::string step = trustStreamStep(tw.text, tw.entered);
    if (step == "answered") { trustEnd(*tile); return; }
    if (step == "quiet") { if (++tw.quiet >= 2) { trustEnd(*tile); return; } setTimer(800, [this, id, gen] { trustCycle(id, gen); }); return; }   // another screen twice: a person answered it
    if ((step == "enter" || step == "down") && tile->startup) tile->startup->keySent();   // what follows is a new paint
    if (step == "enter") { tw.quiet = 0; tw.entered = true; tile->pty->write("\r"); setTimer(1800, [this, id, gen] { trustCycle(id, gen); }); }
    else if (step == "down") { tw.quiet = 0; tile->pty->write("\x1b[B"); setTimer(800, [this, id, gen] { trustCycle(id, gen); }); }
    else setTimer(800, [this, id, gen] { trustCycle(id, gen); });        // no readable repaint yet
  });
}
void D::watchStartup(Tile& t, uint64_t gen, const std::string& d) {
  const double at = now();
  const bool autoTrust = js::truthy(js::get(settings, "autoTrust"));
  const std::string id = t.s.id;
  if (t.trust && !t.trust->done) {
    TrustWatch& w = *t.trust;
    w.text = trustAppend(w.text, d);
    // the tile's screen, kept by the core until the session opens (trustscreen.hpp), at the pty's size: the prompt is read
    // off it with the setting on, and its input box says the session has opened
    if (opt.trustScreen && t.pty) {
      if (!w.screen && !w.answering && !w.byStream) w.screen.reset(new TrustScreen(t.pty->cols(), t.pty->rows()));   // (never made once answering began)
      if (w.screen) w.screen->feed(d, t.pty->cols(), t.pty->rows());
    }
    w.lastOutputAt = at;
    // NO CLOCK (2026-12-17): the prompt can come minutes after the start (a large session moved to another account and
    // loaded). The watch ends when the session has opened (its input box here; its record or a record it wrote: collectMeta),
    // a person types (noteKeys) or the process is gone.
    if (w.screen) {
      if (at - w.openLookAt >= 250) { w.openLookAt = at; if (composerSeen(w.screen->lines())) trustOpened(t, "its input box is on the screen"); }
      else if (!w.openLookDue) { w.openLookDue = true; setTimer(260, [this, id, gen] { trustOpenLook(id, gen); }); }
    }
    if (!w.done && autoTrust && !w.answering && w.rounds < 3 && trustPromptSeen(w.text)) {
      w.answering = true; w.waitsForPerson = false; w.tries = 0; w.entered = false; w.quiet = 0; w.misses = 0; w.keyAt = 0; w.answerSince = at;
      w.odd.clear(); w.oddLooks = OddLooks(); w.tolerant = false;
      // the screen: the first look 300 ms on (the paint that showed the prompt finishes; main.js probeTrust); without
      // one, the stream cycle as before (its first nudge 700 ms on)
      if (w.screen && !w.byStream) setTimer(300, [this, id, gen] { trustLook(id, gen); });
      else setTimer(700, [this, id, gen] { trustCycle(id, gen); });
    }
  }
  if (t.startup && !t.startup->done) {
    StartupWatch& sw = *t.startup;
    sw.feed(d, at);
    if (sw.wantsContinue(autoTrust, t.s.lastKeyAt)) {
      sw.pending = true;
      setTimer(700, [this, id, gen] {
        Tile* tile = tileById(id);
        if (!tile || !tile->startup) return;
        StartupWatch& w = *tile->startup;
        w.pending = false;
        if (!tile->pty || tile->gen != gen || !w.wantsContinue(js::truthy(js::get(settings, "autoTrust")), tile->s.lastKeyAt)) return;
        const json warning = w.prompt;                                    // the settled paint, not the first piece of it
        if (!tile->pty->write("\r")) return;
        w.answers++; w.keySent();
        // noteSettingsWarning: say what was skipped, once per distinct warning per deck run
        const std::string what = describeWarning(warning);
        if (what.empty() || settingsWarningsShown.count(what)) return;
        settingsWarningsShown.insert(what);
        if (sm.notifier) {
          Toast toast; toast.title = "Claude Code skipped part of a settings file";
          toast.body = what + ". The deck pressed Continue so the sessions start; fix the file to stop the warning.";
          toast.silent = js::get(js::get(settings, "notify"), "sound").is_boolean() && !js::get(js::get(settings, "notify"), "sound").get<bool>();
          toast.kind = "settings-warning"; toast.tileId = id;
          sm.notifier->toast(toast);
        }
      });
    }
  }
}

// ---------------------------------------------------------------- ending a process (main.js killPty)
// `then` runs once the process is gone (or the grace + 4 s has passed), as the JS awaits killPty.
void D::killPty(Tile& t, std::function<void()> then, double graceMs) {
  if (!t.pty) { if (then) then(); return; }
  runCut(t);                                  // (a page's commands were running in it: deck_run.cpp)
  const uint64_t gen = t.gen;
  // Ctrl+C first: agy saves its conversation as it goes, and so does Codex. Never into a Grok tile: Ctrl+C there cancels
  // its turn or clears what is typed (docs/03-keyboard-shortcuts.md); it writes every row as it goes, and its next load
  // closes a turn its process did not end (session/interrupted_turn.rs)
  const bool gentle = t.s.kind == "claude" || (agentKind(t.s.kind) && t.s.kind != "grok");
  dying.push_back({ std::move(t.pty), gen, false, std::move(then) });
  t.s.running = false;
  setTimer(graceMs + 4000, [this, gen] { finishKill(gen); });
  if (gentle) {
    // ask Claude Code to exit by itself first: Ctrl+C three times, spaced
    for (double delay : { 0.0, 180.0, 360.0 }) setTimer(delay, [this, gen] { for (auto& x : dying) if (x.gen == gen && !x.done && x.pty) x.pty->write("\x03"); });
    setTimer(graceMs, [this, gen] { for (auto& x : dying) if (x.gen == gen && !x.done && x.pty) x.pty->kill(); });
  } else {
    for (auto& x : dying) if (x.gen == gen && x.pty) x.pty->kill();
  }
}
void D::finishKill(uint64_t gen) {
  for (auto& x : dying) {
    if (x.gen != gen || x.done) continue;
    x.done = true;
    if (x.pty && !x.pty->exited()) x.pty->kill();            // the grace ran out: no longer waiting for it
    auto then = std::move(x.then); x.then = nullptr;
    if (then) then();
    return;
  }
}
void D::reapDying() {
  for (size_t i = 0; i < dying.size();) {
    if (dying[i].done && (!dying[i].pty || dying[i].pty->exited())) dying.erase(dying.begin() + (long long)i); else i++;
  }
}

// ---------------------------------------------------------------- tile actions
void D::closeTile(const std::string& id, std::function<void()> done) {
  if (held) held->forgetTile(id);                              // a closed session takes its held prompts with it
  pauses.forget(id);
  endAuditorTies(id);                                          // an auditor closed ends its children; a child closed leaves its auditor
  endLinksOf(id);                                              // its connections end; each other side is told (links.hpp)
  Tile* t = tileById(id);
  if (!t) { done(); return; }
  killPty(*t, [this, id, done] {
    bool wasAgy = false;
    for (size_t i = 0; i < tiles.size(); i++) if (tiles[i]->s.id == id) { wasAgy = tiles[i]->s.kind == "agy"; if (tiles[i]->resizeTimer) clearTimer(tiles[i]->resizeTimer); tiles.erase(tiles.begin() + (long long)i); break; }
    saveState(); pushMeta();
    if (wasAgy) syncAgyUsage();               // the last Gemini tile closed: its quota poller stops
    done();
  });
}
SpawnSpec D::respawnSpec(const Tile& t, const json& opts) const {
  SpawnSpec sp;
  // a kind this deck does not know is never started as a Claude session (spawnTile refuses it by name)
  sp.kind = t.s.kind == "shell" ? "shell" : t.s.kind == "agy" ? "agy" : t.s.kind == "codex" ? "codex" : t.s.kind == "grok" ? "grok" : t.s.kind == "claude" || t.s.kind.empty() ? "claude" : t.s.kind;
  sp.cwd = t.s.cwd;
  if (owntiles::isOwnKind(sp.kind)) sp.ownId = t.ownId;                                       // its row, read again at the start
  if (sp.kind == "codex" && !t.codexSession.empty()) sp.codexSession = t.codexSession;        // its session, resumed
  if (sp.kind == "grok" && !t.grokSession.empty()) sp.grokSession = t.grokSession;            // its session, resumed (or a new one when it never made its folder)
  if (sp.kind == "agy" && !t.agyConversation.empty()) sp.conversationId = t.agyConversation;   // its conversation, resumed
  // a refresh "with / without remote control" (2026-12-17): the tile keeps that choice
  if (opts.is_object() && opts.contains("remoteControl")) { const json& rc = opts["remoteControl"]; if (rc.is_boolean()) { sp.hasRemote = true; sp.remote = rc.get<bool>(); } else if (rc.is_null()) { sp.hasRemote = true; sp.remote.reset(); } }
  if (sp.kind == "claude") {
    sp.account = t.s.account; sp.sessionId = t.s.sessionId;
    // browserSpec(opts): named only as true, false or null
    if (opts.is_object() && opts.find("browser") != opts.end()) {
      const json& b = opts["browser"];
      if (b.is_boolean()) { sp.hasBrowser = true; sp.browser = b.get<bool>(); } else if (b.is_null()) { sp.hasBrowser = true; sp.browser.reset(); }
    }
  }
  return sp;
}
void D::refreshTile(const std::string& id, const json& opts, std::function<void()> done) {
  Tile* t = tileById(id);
  if (!t) { done(); return; }
  // a cloud session runs nothing here to restart: its page reloads in the view, and the status is read again at once
  if (t->s.kind == "cloud") { if (t->s.cloudId && !t->s.cloudId->empty() && cloud) cloud->soon(*t->s.cloudId); pushMeta(); done(); return; }
  if (t->s.kind == "web") { pushMeta(); done(); return; }      // (its page reloads in the view, which asked)
  if (t->oneRun) { done(); return; }                           // a page's commands: one press, one run (deck_run.cpp)
  killPty(*t, [this, id, opts, done] {
    Tile* tile = tileById(id);
    if (tile) {
      tile->tail.reset();
      resetTile(id);
      try { spawnTile(respawnSpec(*tile, opts), tile); } catch (...) { /* the account went away: the tile stays as it is */ }
    }
    done();
  });
}
void D::restartTile(const std::string& id) {
  Tile* t = tileById(id);
  if (!t || t->pty || t->s.kind == "web" || t->oneRun) return;
  if (t->s.kind == "cloud" && t->s.cloudId && !t->s.cloudId->empty()) return;      // nothing here to restart (refreshTile reads it again)
  resetTile(id);
  if (t->s.kind == "cloud") {                  // retry a run that made no session
    SpawnSpec sp; sp.kind = "cloud"; sp.account = t->s.account; sp.task = t->s.cloudTask; sp.cwd = t->s.cwd;
    spawnTile(sp, t);
    return;
  }
  spawnTile(respawnSpec(*t), t);
}
void D::sleepTile(const std::string& id, const std::string& why, std::function<void(bool)> done) {
  Tile* t = tileById(id);
  if (!t || t->s.asleep || !t->pty || t->s.kind == "program") { done(false); return; }   // (a program tile never sleeps, whoever asks)
  // Only a session's tile sleeps: Claude, Gemini, Codex, Grok. A plain terminal (or any other kind) has nothing to come
  // back to: its program would be ended here, and wakeTile would start a Claude session in its tile. The idle and the
  // memory sleeps never pick one (sleepWhy); the two direct ways, the `sleepTile` call and `deck-ctl sleep`, came
  // straight here (2026-12-22).
  if (t->s.kind != "claude" && !agentKind(t->s.kind)) { logEvent("sleep", id8(id) + " (" + t->s.kind + "): not put to sleep (" + why + "): only a session's tile can sleep"); done(false); return; }
  // a Gemini, Codex or Grok tile (release 41): never mid-turn, at a question, with a job running, text unsent, or a
  // session its wake could not resume - whoever asks (deck_more.cpp agentSleepRefusal)
  if (agentKind(t->s.kind)) {
    const std::string no = agentSleepRefusal(*t, now());
    if (!no.empty()) { logEvent("sleep", id8(id) + " (" + t->s.kind + "): not put to sleep (" + why + "): " + no); done(false); return; }
    logEvent("sleep", id8(id) + " (" + t->s.kind + "): asleep (" + why + "); its session " + pauseSidOf(*t) + " is resumed when it wakes");
  }
  t->s.asleep = true; t->s.sleptAt = now();
  pushMeta();
  killPty(*t, [this, id, done] {
    Tile* tile = tileById(id);
    if (!tile || !tile->s.asleep) { done(false); return; }
    saveState(); pushMeta();
    if (tile->s.kind == "agy") syncAgyUsage();               // the last running Gemini tile asleep: its quota poller stops
    done(true);
  });
}
bool D::wakeTile(const std::string& id, const std::string& /*why*/) {
  Tile* t = tileById(id);
  if (!t || !t->s.asleep || t->pty) return false;
  t->s.asleep = false; t->s.sleptAt = 0; t->s.waking = true;
  pushMeta();
  queueSpawn([this, id] {
    Tile* tile = tileById(id);
    if (!tile || tile->pty || tile->s.asleep) return;
    tile->s.waking = false;
    resetTile(id);
    SpawnSpec sp; sp.kind = "claude"; sp.account = tile->s.account; sp.sessionId = tile->s.sessionId; sp.cwd = tile->s.cwd;
    if (agentKind(tile->s.kind)) sp = respawnSpec(*tile);   // a Gemini, Codex or Grok tile: its own session, resumed (release 41)
    try { spawnTile(sp, tile); }
    catch (...) { tile->s.asleep = true; tile->s.sleptAt = now(); pushMeta(); }
  });
  return true;
}
bool D::setPinned(const std::string& id, bool pinned) {
  size_t i = 0; for (; i < tiles.size(); i++) if (tiles[i]->s.id == id) break;
  if (i == tiles.size()) return false;
  std::unique_ptr<Tile> t = std::move(tiles[i]);
  tiles.erase(tiles.begin() + (long long)i);
  t->s.pinned = pinned;
  long long lastPinned = -1;
  for (size_t k = 0; k < tiles.size(); k++) if (tiles[k]->s.pinned) lastPinned = (long long)k;
  const bool nowPinned = t->s.pinned;
  tiles.insert(nowPinned ? tiles.begin() + (lastPinned + 1) : tiles.end(), std::move(t));
  saveState(); pushMeta();
  return nowPinned;
}
void D::reorderPinned(const json& ids) {
  std::vector<std::unique_ptr<Tile>> pinned, rest, ordered;
  for (auto& t : tiles) (t->s.pinned ? pinned : rest).push_back(std::move(t));
  if (ids.is_array()) for (const json& id : ids) {
    if (!id.is_string()) continue;
    for (auto& t : pinned) if (t && t->s.id == id.get<std::string>()) { ordered.push_back(std::move(t)); break; }
  }
  for (auto& t : pinned) if (t) ordered.push_back(std::move(t));
  tiles.clear();
  for (auto& t : ordered) tiles.push_back(std::move(t));
  for (auto& t : rest) tiles.push_back(std::move(t));
  saveState(); pushMeta();
}
void D::renameTile(const std::string& id, const json& title) {
  Tile* t = tileById(id); if (!t) return;
  const std::string v = js::trim(js::truthy(title) ? js::toString(title) : std::string());
  t->s.userTitle = v.empty() ? std::nullopt : std::optional<std::string>(v);
  nameGiven(*t);                                      // a /rename typed after this one wins (renameWins)
  saveState(); pushMeta();
}
void D::setTileGroup(const std::string& id, const json& group) {
  Tile* t = tileById(id); if (!t) return;
  std::optional<std::string> g;
  if (group.is_string() && !js::trim(group.get<std::string>()).empty()) g = js::sliceUnits(js::trim(group.get<std::string>()), 40);
  if (g && std::find(groups.begin(), groups.end(), *g) == groups.end()) groups.push_back(*g);
  t->s.group = g;
  if (g && localOnly(*t)) ownGroups.insert(*g);
  saveState(); pushMeta();
}
json D::setGroups(const json& names) {
  std::vector<std::string> clean;
  if (names.is_array()) for (const json& n : names) {
    const std::string g = js::sliceUnits(js::trim(js::truthy(n) ? js::toString(n) : std::string()), 40);
    if (!g.empty() && std::find(clean.begin(), clean.end(), g) == clean.end()) clean.push_back(g);
  }
  for (auto& t : tiles) if (t->s.group && std::find(clean.begin(), clean.end(), *t->s.group) == clean.end()) t->s.group.reset();
  groups = clean;
  for (auto it = ownGroups.begin(); it != ownGroups.end();) { if (std::find(clean.begin(), clean.end(), *it) == clean.end()) it = ownGroups.erase(it); else ++it; }
  saveState(); pushMeta();
  return groups;
}

// ---------------------------------------------------------------- input / size (main.js writeTile, resizeTile, nudgeTile, R10)
// (a tile that never leaves this computer is the office's whatever the driver setting says: with "the phone drives" no
// phone could ever give it a size or a key, and the office would be locked out of it)
bool D::remoteDrives(const std::string& id) const {
  if (localOnlyId(id)) return false;
  const std::string mode = driver();
  return mode == "phone" || (mode == "auto" && watching(id));
}
// The claim: which KIND of screen drives this tile's size. The rule is driverrule.hpp; here is only what it needs
// to know about one session: is a phone attached to it, does a remote desk show it in a pane on a visible tab.
driverrule::Who D::whoLooks(const std::string& id) const { driverrule::Who w; w.phone = phoneWatching(id); w.remote = remoteShows(id); return w; }
std::string D::sizeDriver(const std::string& id) const { return localOnlyId(id) ? std::string("office") : driverrule::driverOf(js::get(settings, "driver"), whoLooks(id)); }
// R10: the office is read-only on a tile another screen drives
bool D::officeLocked(const std::string& id) const {
  if (localOnlyId(id)) return false;
  return opt.driverClaim ? driverrule::inputLocked(js::get(settings, "driver"), whoLooks(id), "office") : remoteDrives(id);
}
std::string D::refusedReason(const std::string& id) const {
  if (!opt.driverClaim) return driver() == "phone" ? "phone" : "phone-attached";
  const std::string r = driverrule::refusedReason(js::get(settings, "driver"), whoLooks(id));   // 'phone' | 'phone-attached' | 'remote' | 'remote-showing'
  return r.empty() ? std::string("phone") : r;
}
// a size (a resize, a redraw's nudge) from a screen of kind `from`: does it reach the pty
bool D::sizeAccepted(const std::string& id, const char* from) const {
  if (localOnlyId(id)) return std::string(from) == "office";
  if (opt.driverClaim) return driverrule::acceptsSize(js::get(settings, "driver"), whoLooks(id), from);
  const bool office = std::string(from) == "office";
  if (office && remoteDrives(id)) return false;
  if (!office && driver() == "desk") return false;
  return true;
}
// /^\x1b\[<(\d+);\d+;\d+M$/ with bit 32 of the button clear: one SGR mouse press or wheel notch, never motion
static bool mousePress(const std::string& s) {
  int b = 0, c = 0, r = 0, used = 0;
  if (s.compare(0, 3, "\x1b[<") != 0 || std::sscanf(s.c_str() + 3, "%d;%d;%dM%n", &b, &c, &r, &used) != 3 || (size_t)used + 3 != s.size()) return false;
  for (size_t i = 3; i + 1 < s.size(); i++) if (!((s[i] >= '0' && s[i] <= '9') || s[i] == ';')) return false;
  return (b & 32) == 0;
}
// /^(?:\x1b\[1;5[FH]|\x1b\[<[\d;]+[Mm])+$/: what the phone page sends by itself while it scrolls
static bool phoneScroll(const std::string& s) {
  if (s.empty()) return false;
  size_t i = 0;
  while (i < s.size()) {
    if (s.compare(i, 6, "\x1b[1;5F") == 0 || s.compare(i, 6, "\x1b[1;5H") == 0) { i += 6; continue; }
    if (s.compare(i, 3, "\x1b[<") != 0) return false;
    size_t j = i + 3; while (j < s.size() && ((s[j] >= '0' && s[j] <= '9') || s[j] == ';')) j++;
    if (j == i + 3 || j >= s.size() || (s[j] != 'M' && s[j] != 'm')) return false;
    i = j + 1;
  }
  return true;
}
// A paste in one piece of input: what is between ESC[200~ and ESC[201~ (a bracketed paste), else the whole piece when
// it is 40 bytes or more with no escape in it (nobody types that in one piece: a paste the screen sent unbracketed,
// in which every line end is an Enter). chars = code points; lines = its lines, a line end at the very end not counted.
struct PasteSeen { size_t chars = 0, lines = 0; bool bracketed = false; };
static PasteSeen pasteSeen(const std::string& d) {
  PasteSeen p; std::string text;
  size_t a = d.find("\x1b[200~");
  if (a != std::string::npos) {
    p.bracketed = true;
    while (a != std::string::npos) {
      a += 6;
      const size_t b = d.find("\x1b[201~", a);
      text += d.substr(a, b == std::string::npos ? std::string::npos : b - a);
      a = b == std::string::npos ? b : d.find("\x1b[200~", b);
    }
  } else if (d.size() >= 40 && d.find('\x1b') == std::string::npos) text = d;
  else return p;
  for (unsigned char c : text) if ((c & 0xC0) != 0x80) p.chars++;
  size_t ends = 0;
  for (size_t i = 0; i < text.size(); i++) if (text[i] == '\r' || text[i] == '\n') {
    if (text[i] == '\r' && i + 1 < text.size() && text[i + 1] == '\n') i++;
    if (i + 1 < text.size()) ends++;
  }
  p.lines = text.empty() ? 0 : ends + 1;
  return p;
}
// `kind` ('office' | 'remote' | 'phone'): the screen it came from, for the state the hosted sessions read
void D::noteKeys(const std::string& id, const std::string& data, const char* kind) {
  const bool phone = std::string(kind) == "phone";
  if (terminalReply(data)) { if (!phone && mousePress(data)) sawInput(kind); return; }
  if (!(phone && phoneScroll(data))) sawInput(kind);
  Tile* t = tileById(id); if (!t) return;
  // A paste is written down: the tile, the screen it came from, its size. Never its text. (2026-12-08: a prompt
  // written for another PC's session was pasted into the On-call Desk and submitted, and nothing on this PC said which
  // screen it had come from; it took the mouse macro's own log and deck-state.json to rule the office out.)
  if (const PasteSeen p = pasteSeen(data); p.chars) {
    std::string from = std::string(kind) == "office" ? "this PC's deck window" : phone ? "the phone page" : "the remote desk";
    if (std::string(kind) == "remote") for (auto& c : clients) if (c->remote && c->desk && c->deskName.is_string()) { from += " (" + c->deskName.get<std::string>() + ")"; break; }
    const std::string title = tileTitle(*t);
    logEvent("input", "a paste into tile " + id8(id) + (title.empty() ? std::string() : " (" + title + ")") + " from " + from + ": " + std::to_string(p.lines) + (p.lines == 1 ? " line, " : " lines, ")
      + std::to_string(p.chars) + (p.chars == 1 ? " character" : " characters") + (p.bracketed ? "" : ", not bracketed (each line end in it is an Enter)"));
  }
  t->s.lastKeyAt = now();
  if (t->startup) t->startup->keySent();           // a person is answering a startup dialog: the next paint is theirs
}
void D::noteDriver(const std::string& id, const char* from, const char* kind) {
  if (Tile* t = tileById(id)) { t->s.hadInput = true; t->s.lastInputFrom = from; t->s.lastInputAt = now(); }
  sawInput(kind);
}

// ---------------------------------------------------------------- where the user is (deck-state.json; presence.hpp)
void D::startPresence() {
  json prev; std::string text;
  if (sm.files->read(presenceFile(), text)) { prev = json::parse(text, nullptr, false); if (prev.is_discarded()) prev = json(); }
  const json deckInfo = { { "pid", sm.env->pid() }, { "startedAt", now() }, { "version", opt.version.empty() ? json() : json(opt.version) } };
  // this PC's name, as os.hostname() gives it to lib/presence.js (a remote desk on this PC = the user at this PC)
  const std::string pcName = sm.env->os() == "win32" ? sm.env->get("COMPUTERNAME") : sm.env->get("HOSTNAME");
  presence.reset(new Presence(deckInfo, js::get(settings, "awayMinutes"), now(), prev, pcName));
  writePresence();
}
// written ONLY when the text differs from what was written last: never on a timer
void D::writePresence() {
  if (!presence) return;
  const std::string text = presence->text();
  if (presenceEverWritten && text == presenceWritten) return;
  if (sm.files->writeAtomic(presenceFile(), text)) { presenceEverWritten = true; presenceWritten = text; }
}
// the connected remote desk ({ name, kind }), or null
json D::remoteDesk() const {
  for (const auto& c : clients) if (c->remote && c->desk) return { { "name", c->deskName }, { "kind", c->deskKind } };
  return json();
}
// what is connected, and the one step time can take (into 'away'): on the meta tick, written only on a change
void D::presenceTick() {
  if (!presence) return;
  bool phone = false;
  for (const auto& c : clients) if (c->remote && !c->desk && !c->viaDesk) phone = true;
  const bool a = presence->connections(remoteDesk(), phone, now());
  const bool b = presence->tick(now());
  if (a || b) writePresence();
}
void D::writeTile(const std::string& id, const std::string& data) {
  Tile* t = tileById(id);
  if (!t) return;
  if (t->s.kind == "program" && !t->pty) { programKey(*t, data); return; }   // it has ended, or never started: Enter starts it again
  if (t->s.asleep) { wakeTile(id, "typed into"); return; }   // the keystroke itself is dropped
  if (t->pty) personWrite(*t, data);        // (its kind's new-line keys: deck_keys.cpp)
  // a Gemini, Codex or Grok tile: text typed into its prompt and not sent keeps it awake (agentsleep.hpp; release 41)
  if (t->pty && agentKind(t->s.kind) && !terminalReply(data)) t->typedText = agentsleep::typedAfter(t->typedText, data);
  // a Gemini tile waiting at its permission prompt: a key from its person answers it (the prompt's redraw after the
  // answer is not a new one for 2 s)
  if (t->s.kind == "agy" && t->agyWaiting) { t->agyWaiting = false; t->agyQuietUntil = now() + 2000; pushMetaSoon(); }
  // a Gemini tile's first Enter: its conversation file appears now (agyClaimTick)
  if (t->s.kind == "agy" && t->pty && t->agyConversation.empty() && t->agySubmitAt == 0 && data.find('\r') != std::string::npos) t->agySubmitAt = now();
  codexNoteEnter(*t, data);                 // a Codex tile without a session yet: its Enters (codexClaimTick)
}
// ipcMain 'tile:input': a window's input, refused while a remote drives the tile (R10)
void D::windowInput(Client& c, const std::string& id, const std::string& data) {
  if (officeLocked(id)) {
    if (terminalReply(data)) return;
    sawInput("office");                              // refused, but a person typed it at this PC
    const double at = now();
    auto it = refusedNoteAt.find(id);
    if (it != refusedNoteAt.end() && at - it->second < 3000) return;
    refusedNoteAt[id] = at;
    send(c.id, { { "t", "event" }, { "name", "input:refused" }, { "payload", { { "id", id }, { "reason", refusedReason(id) } } } });
    return;
  }
  noteKeys(id, data);
  writeTile(id, data);
}
void D::resizeTile(const std::string& id, double cols, double rows, const char* from) {
  Tile* t = tileById(id);
  if (!t || !(cols > 1 && rows > 1)) return;
  if (!sizeAccepted(id, from)) return;
  t->hasPending = true; t->pendCols = (int)cols; t->pendRows = (int)rows;
  if (t->resizeTimer) clearTimer(t->resizeTimer);
  t->resizeTimer = setTimer(150, [this, id] {
    Tile* tile = tileById(id); if (!tile) return;
    tile->resizeTimer = 0;
    const bool had = tile->hasPending; tile->hasPending = false;
    if (!had || !tile->pty) return;
    // the same size again is dropped only when the pty really HAS it: a size asked again heals a pty that something moved
    // off it (2026-12-17: the trust cycle left it a column off, and the pane's re-asked size was dropped as "the same")
    const bool same = tile->hasLastSize && tile->lastCols == tile->pendCols && tile->lastRows == tile->pendRows;
    if (same && tile->pty->cols() == tile->pendCols && tile->pty->rows() == tile->pendRows) return;
    if (same) logEvent("size", "tile " + id8(tile->s.id) + ": its pty was " + std::to_string(tile->pty->cols()) + "x" + std::to_string(tile->pty->rows()) + ", its pane asks " + std::to_string(tile->pendCols) + "x" + std::to_string(tile->pendRows) + " again: put back");
    tile->hasLastSize = true; tile->lastCols = tile->pendCols; tile->lastRows = tile->pendRows;
    tile->replay.markResize();
    tile->pty->resize(tile->pendCols, tile->pendRows);
  });
}
void D::nudgeTile(const std::string& id, double cols, double rows, const char* from) {
  Tile* t = tileById(id); if (!t || !t->pty) return;
  if (!sizeAccepted(id, from)) return;                 // a redraw from a screen that does not own the size: no kick
  if (!(cols > 2 && rows > 1)) return;
  if (t->resizeTimer) { clearTimer(t->resizeTimer); t->resizeTimer = 0; }
  t->hasPending = false;
  const int c = (int)cols, r = (int)rows;
  if (!t->pty->resize(c - 1, r)) return;
  t->nudging = true;
  setTimer(100, [this, id, c, r] {
    Tile* tile = tileById(id);
    if (!tile) return;
    tile->nudging = false;
    if (!tile->pty) return;
    if (!tile->pty->resize(c, r)) return;
    tile->hasLastSize = true; tile->lastCols = c; tile->lastRows = r;
    tile->replay.markResize();
  });
}

// A running tile whose pty is not at the size its pane last asked for is put back, once a second at most, with a line in
// deck.log. Left alone while that size is being changed on purpose: a resize waiting out its 150 ms, nudgeTile's kick, the
// trust cycle's nudges. (The last asked size is the driver's: the office pane's, or a remote's while it drives.)
void D::sizeHealTick() {
  for (auto& tp : tiles) {
    Tile& t = *tp;
    if (!t.pty || !t.hasLastSize || t.lastCols < 2 || t.lastRows < 1 || t.hasPending || t.resizeTimer || t.nudging) continue;
    if (t.trust && t.trust->nudged && !t.trust->done) continue;
    if (t.pty->cols() == t.lastCols && t.pty->rows() == t.lastRows) { t.sizeSaid.clear(); continue; }
    const std::string fault = std::to_string(t.pty->cols()) + "x" + std::to_string(t.pty->rows()) + " -> " + std::to_string(t.lastCols) + "x" + std::to_string(t.lastRows);
    if (fault != t.sizeSaid) { t.sizeSaid = fault; logEvent("size", "tile " + id8(t.s.id) + ": its pty was " + std::to_string(t.pty->cols()) + "x" + std::to_string(t.pty->rows()) + ", the size its pane asked is " + std::to_string(t.lastCols) + "x" + std::to_string(t.lastRows) + ": put back"); }
    t.replay.markResize();
    t.pty->resize(t.lastCols, t.lastRows);
  }
}

// ---------------------------------------------------------------- windows (main.js cleanLayout / takeLayout / tiles:shown / desk*)
layout::LayoutMap D::cleanLayout(const json& in) const {
  layout::LayoutMap clean;
  const layout::Grid g = grid();
  if (!in.is_object()) return clean;
  for (auto it = in.begin(); it != in.end(); ++it) {
    if (!it.value().is_array()) continue;
    layout::Cells set;
    for (const json& c : it.value()) if (c.is_number()) set.push_back(c.get<int>());
    const layout::Cells cells = layout::norm(set, g);
    if (!cells.empty() && layout::isLegal(cells, g)) clean.emplace_back(it.key(), cells);
  }
  return clean;
}
void D::takeLayout(Entry* entry, const json& in) { takeLayoutMap(entry, cleanLayout(in)); }
// A tile lives in exactly one pane of exactly one window (F5) — unless Settings says a session may show in
// several windows (oneWindow off). The window that loses it is told (`layout:evict`).
// Under the remote-desk rule (remoterule.hpp) among the deck's OWN windows only: a remote desk's layout takes nothing from a
// window here, and a window here takes nothing from a remote desk.
void D::takeLayoutMap(Entry* entry, layout::LayoutMap l) {
  entry->layout = std::move(l);
  const json& ow = js::get(settings, "oneWindow");
  const bool oneWindow = !(ow.is_boolean() && !ow.get<bool>());
  if (!opt.remoteDeskIsAWindow) {
    const std::vector<Entry*> own = winEntries();
    size_t taker = own.size();
    for (size_t i = 0; i < own.size(); i++) if (own[i] == entry) taker = i;
    std::vector<std::string> ids; for (const auto& kv : entry->layout) ids.push_back(kv.first);
    for (const remoterule::Eviction& ev : remoterule::evictions(taker, entry->remote, ids, ruleEntries(own), oneWindow)) {
      Entry* other = own[ev.entry];
      other->layout.erase(std::remove_if(other->layout.begin(), other->layout.end(), [&](const std::pair<std::string, layout::Cells>& kv) { return holds(entry->layout, kv.first); }), other->layout.end());
      sendToEntry(other, "layout:evict", json(ev.ids));
    }
  } else if (oneWindow) for (Entry* other : allEntries()) {
    if (other == entry) continue;
    json gone = json::array();
    for (const auto& kv : other->layout) if (holds(entry->layout, kv.first)) gone.push_back(kv.first);
    if (gone.empty()) continue;
    other->layout.erase(std::remove_if(other->layout.begin(), other->layout.end(), [&](const std::pair<std::string, layout::Cells>& kv) { return holds(entry->layout, kv.first); }), other->layout.end());
    sendToEntry(other, "layout:evict", gone);
    if (other->remote) saveState({ { "deskLayout", layoutJson(other->layout) } });
  }
  // a remote desk's layout persists beside the windows' (tiles.json `deskLayout`), restored when a desk connects
  if (entry->remote) saveState({ { "deskLayout", layoutJson(entry->layout) } });
  saveWindows(); pushMeta();
}
// ipcMain 'tiles:shown' / deskShown
void D::entryShown(Entry* e, const std::vector<std::string>& ids, bool hidden) {
  std::vector<std::string> next;
  for (const std::string& id : ids) if (tileById(id)) next.push_back(id);
  const bool same = next == e->shown && e->hidden == hidden;
  remoterule::Shown prev; prev.has = true; prev.shown = e->shown; prev.hidden = e->hidden;
  e->shown = next; e->hidden = hidden;
  if (same) return;
  if (e->remote && !opt.remoteDeskIsAWindow) {
    // THE exception to "a remote does not touch sleep": a tile that ARRIVES on a remote's screen asleep is woken,
    // because there is nothing to stream otherwise. Arrivals only (new to its panes, or its tab back from
    // hidden): the remote's showing it is not "on screen" for hibernation, so the session sleeps again by the
    // office's rules, and a later change to another pane does not wake it a second time.
    remoterule::Shown cur; cur.has = true; cur.shown = next; cur.hidden = hidden;
    for (const std::string& id : remoterule::wakesForRemote(prev, cur, [this](const std::string& x) { Tile* t = tileById(x); return t && t->s.asleep; })) wakeTile(id, "shown on a remote");
    pushMeta();                                 // the driver rule and the mirrors follow what a remote shows
    return;
  }
  // a tile arriving on screen asleep is woken now — not for a hidden window
  if (!hidden) for (const std::string& id : next) { Tile* t = tileById(id); if (t && t->s.asleep) wakeTile(id, "on screen"); }
  pushMeta();
}
void D::removeEntry(Entry* e) {
  for (auto& c : clients) if (c->entry == e) c->entry = nullptr;
  entries.erase(std::remove_if(entries.begin(), entries.end(), [&](const std::unique_ptr<Entry>& x) { return x.get() == e; }), entries.end());
}
// lib/phone.js deskOpen + main.js deskOpen: a remote announces itself as a desk and becomes a window entry.
// Two remote desks at once is unsupported: a second one is refused while the first is connected.
static const char* const kOneDesk = "one desk at a time: another browser desk is connected \xE2\x80\x94 close that tab first";
// The desk slot (lib/phone.js deskOpen, 2026-11-18): a second desk is refused while the first is THERE. One that
// is connected but has not been heard from for deskSilentMs is asked (a ping): no answer within deskProbeMs, and
// the new desk takes its place — a remote whose connection died behind a proxy must not hold the slot.
// True = the caller was answered, or will be when the probe ends.
bool D::deskSlot(Client& c, const json& rid, const json& opts) {
  Client* other = nullptr;
  for (auto& o : clients) if (o.get() != &c && o->remote && o->desk) other = o.get();
  if (!other) return false;
  const double heard = sm.phone ? sm.phone->heardAt(other->id) : -1;
  if (heard < 0 || now() - heard <= opt.deskSilentMs) throw std::runtime_error(kOneDesk);
  const ClientId otherId = other->id;
  if (!sm.phone->ping(otherId)) {                 // it cannot even be asked: gone
    sm.phone->drop(otherId);
    if (Client* still = clientById(otherId)) deskGone(*still);
    return false;
  }
  DeskProbe p; p.caller = c.id; p.other = otherId; p.rid = rid; p.opts = opts; p.before = heard; p.t0 = now();
  const ClientId caller = c.id;
  p.timer = setTimer(std::max(5.0, std::min(100.0, opt.deskProbeMs / 10)), [this, caller] { deskProbeStep(caller); }, std::max(5.0, std::min(100.0, opt.deskProbeMs / 10)));
  deskProbes.erase(std::remove_if(deskProbes.begin(), deskProbes.end(), [&](const DeskProbe& x) { if (x.caller != caller) return false; clearTimer(x.timer); return true; }), deskProbes.end());
  deskProbes.push_back(std::move(p));
  return true;
}
void D::deskProbeStep(ClientId caller) {
  auto it = std::find_if(deskProbes.begin(), deskProbes.end(), [&](const DeskProbe& x) { return x.caller == caller; });
  if (it == deskProbes.end()) return;
  Client* c = clientById(caller);
  Client* other = clientById(it->other);
  const bool alive = other && other->desk && sm.phone && sm.phone->heardAt(it->other) > it->before;
  if (c && !alive && other && other->desk && now() - it->t0 < opt.deskProbeMs) return;       // still waiting
  const DeskProbe p = *it;
  clearTimer(p.timer); deskProbes.erase(it);
  if (!c) return;                                  // the asker left while it waited
  if (alive) { fail(*c, p.rid, kOneDesk); return; }
  // the connected desk did not answer; the new one takes its place
  if (other && sm.phone) sm.phone->drop(p.other);
  if (Client* still = clientById(p.other)) deskGone(*still);
  c = clientById(caller); if (!c) return;
  try { reply(*c, p.rid, deskOpen(*c, p.opts)); }
  catch (const std::exception& e) { if (Client* again = clientById(caller)) fail(*again, p.rid, e.what()); }
}
json D::deskOpen(Client& c, const json& opts) {
  for (auto& o : clients) if (o.get() != &c && o->remote && o->desk) throw std::runtime_error("one desk at a time: another browser desk is connected \xE2\x80\x94 close that tab first");
  c.desk = true; c.attachedSet.clear(); c.shownSet.clear(); c.hidden = false;
  c.hasMetaKey = false;                         // what it was sent as a phone is not what a desk is sent
  c.deskName = presenceName(js::get(opts, "name")); c.deskKind = deskKind(js::get(opts, "kind"));   // the native exe says 'native'; anything else is a browser
  if (!hasDeskIndex) { hasDeskIndex = true; deskIndex = nextWindowIndex++; }
  if (c.entry) removeEntry(c.entry);            // (a second deskInit on one socket: the entry is made again)
  const json st = tilesStore->read();
  layout::LayoutMap saved = cleanLayout(js::get(st, "deskLayout"));
  saved.erase(std::remove_if(saved.begin(), saved.end(), [&](const std::pair<std::string, layout::Cells>& kv) {
    if (!tileById(kv.first) || localOnlyId(kv.first)) return true;
    // the remote-desk rule: it comes back WHOLE, also the sessions a real window holds (both show them). Before it: minus
    // any tile a real window holds, so connecting from afar never pulled a pane off the desktop.
    if (opt.remoteDeskIsAWindow) for (Entry* w : winEntries()) if (holds(w->layout, kv.first)) return true;
    return false; }), saved.end());
  std::unique_ptr<Entry> e(new Entry());
  e->index = deskIndex; e->client = c.id; e->remote = true;
  c.entry = e.get();
  entries.push_back(std::move(e));
  takeLayoutMap(c.entry, saved);                // persists, publishes
  const json meta = deskMetaFor(remoteMeta(forRemotes(collectMeta()), true), c);
  return { { "home", home }, { "meta", meta }, { "platform", publicPlatform() }, { "layout", layoutJson(c.entry->layout) }, { "windowIndex", c.entry->index }, { "grid", gridJson() } };
}
void D::deskGone(Client& c) {
  if (!c.desk) return;
  c.desk = false;
  if (c.entry) { removeEntry(c.entry); pushMeta(); }
}

// ---------------------------------------------------------------- settings (main.js applySettings / settings:get)
static layout::LayoutMap rawLayout(const json& in) {
  layout::LayoutMap out;
  if (in.is_object()) for (auto it = in.begin(); it != in.end(); ++it) {
    if (!it.value().is_array()) continue;
    layout::Cells set; for (const json& c : it.value()) if (c.is_number()) set.push_back(c.get<int>());
    out.emplace_back(it.key(), set);
  }
  return out;
}
json D::applySettingsCall(const json& s) {
  // the person's own web pages and programs are looked at before anything changes: a row that may not be kept refuses the
  // whole save, by its name (deck_own.cpp)
  if (const std::string no = ownListsRefusal(s); !no.empty()) throw std::runtime_error(no);
  const layout::Grid before = grid();
  const json phoneBefore = js::get(settings, "phone");
  // The driver's words in (setDriver, saveSettings). With the claim: the four, and 'desk' as 'office'. Without:
  // this tree's three, and 'office' taken as 'desk' (a client that already speaks the new words changes what it
  // meant to); 'remote' is no value here and changes nothing.
  const std::string driverIn = s.is_object() ? driverrule::mode(js::get(s, "driver")) : std::string();
  if (!opt.driverClaim && driverIn == "office") { json s2 = s; s2["driver"] = "desk"; settings = applySettings(defaults, settings, s2, sm.random->hex(8)); }
  else {
    const json ownLabels = js::get(settings, "aliases");
    settings = applySettings(defaults, settings, s, sm.random->hex(8));
    // a view of an earlier build sends the labels without the rows' own ("id:<id>"): those are kept
    if (s.is_object() && js::get(s, "aliases").is_object() && ownLabels.is_object()) {
      bool sent = false; for (auto it = s["aliases"].begin(); it != s["aliases"].end(); ++it) if (it.key().compare(0, 3, "id:") == 0) sent = true;
      if (!sent) for (auto it = ownLabels.begin(); it != ownLabels.end(); ++it) if (it.key().compare(0, 3, "id:") == 0) settings["aliases"][it.key()] = it.value();
    }
  }
  if (opt.driverClaim && !driverIn.empty()) settings["driver"] = driverIn;
  // the account rows' order (Settings > Accounts, up / down): [{ provider, key }] -> settings.accountOrder
  if (s.is_object() && js::get(s, "accountOrder").is_array())
    settings["accountOrder"] = providers::orderFrom(s["accountOrder"], [this](const std::string& k) { const Account* a = accountById(accounts, k); return a ? a->id : std::string(); });
  if (s.is_object() && s.contains("claudeModels")) rebuildModels(false);   // the person's own model rows (the meta after this save carries the list)
  rulesSaved(s);                              // the account rules and labels; the two lists of an earlier release kept the same (deck_rules.cpp)
  // a program path typed in Settings > Providers: the four looked for again at once (deck_programs.cpp)
  if (s.is_object() && js::get(s, "programs").is_object()) { agyRecheck(); codexRecheck(); grokRecheck(); claudeRecheck(); }
  // settings.awayMinutes (the review branch's setting; DEFAULT_SETTINGS on this tree does not have it yet)
  { const json& am = js::get(s, "awayMinutes");
    if (s.is_object() && s.contains("awayMinutes") && !(am.is_string() && am.get<std::string>().empty()) && !am.is_null() && std::isfinite(js::toNumber(am))) settings["awayMinutes"] = awayMinutes(am);
    if (presence && presence->setAwayMinutes(js::get(settings, "awayMinutes"), now())) writePresence(); }
  const layout::Grid after = grid();
  if (before.rows != after.rows || before.cols != after.cols) {
    for (Entry* w : allEntries()) w->layout = layout::regrid(w->layout, before, after);
    const json st = tilesStore->read();
    saveWindows();
    saveState({ { "deskLayout", layoutJson(layout::regrid(rawLayout(js::get(st, "deskLayout")), before, after)) } });
    for (Entry* w : winEntries()) { json payload = gridJson(); payload["layout"] = layoutJson(w->layout); sendToEntry(w, "grid:changed", payload); }
    deskEvent("grid:changed", gridJson());       // the remote desk is a window too (it re-reads its layout on init)
  }
  takeOwnLists(s);
  saveSettings(); refreshAccounts();
  dropFromRemotes();                           // a program whose tick went off, or whose row is gone: no remote has it open any more
  pushMeta();
  if (asks && askKindFound()) asks->writeDeckFile();   // sessions read the new threshold / picker mode at their next ask (a guest writes nothing)
  const json& phoneAfter = js::get(settings, "phone");
  bool phoneChanged = false;
  for (const char* k : { "enabled", "port", "bind", "token" }) if (js::get(phoneBefore, k) != js::get(phoneAfter, k)) phoneChanged = true;
  if (phoneChanged && sm.phone) { sm.phone->sync(phoneAfter); pushMeta(); }
  json out = settings; out["accounts"] = publicAccounts(accounts); out["phoneStatus"] = phoneStatus();
  return out;
}
json D::getSettings(bool desktopShape) {
  json out = settings;
  out["accounts"] = publicAccounts(accounts); out["accountRows"] = accountRows(accounts);
  if (!desktopShape) {
    // the phone may read settings, but never the token: regenerating it from the page would lock the page out
    const json& p = js::get(settings, "phone");
    out["phone"] = { { "enabled", js::get(p, "enabled") }, { "port", js::get(p, "port") }, { "bind", js::get(p, "bind") } };
    return out;
  }
  out["agyFound"] = agyRecheck();             // Settings opened: agy looked for again (its section shows only when found)
  // main.js providerSettingsView: the registry, ONE table of every provider's accounts, Claude's strip list, and agy's
  // settings as they APPLY (a settings.json whose agy object lacks a field showed it empty, and Save stored the empty one)
  { const json st = agy::settingsOf(js::get(settings, "agy"));
    out["providers"] = providersView();
    out["allAccountRows"] = providers::accountRows(out["accountRows"], js::get(settings, "aliases"), json{ { "found", !agyExePath.empty() }, { "accounts", st["accounts"] } }, js::get(settings, "accountOrder"),
      json{ { "codex", { { "found", codexRecheck() }, { "accounts", agentAccounts("codex") } } }, { "grok", { { "found", grokRecheck() }, { "accounts", agentAccounts("grok") } } } });
    // who is signed in on each Gemini, Codex and Grok row (`signed`: an email, "signed in", or null; a Claude row's is `who`)
    for (json& r : out["allAccountRows"]) {
      const std::string pv = js::str(js::get(r, "provider"));
      if (pv == "claude" || !js::truthy(js::get(r, "id"))) continue;
      const std::string who = agentSignedIn(pv, js::str(js::get(r, "dir")));
      r["signed"] = who.empty() ? json() : json(who);
    }
    out["claude"] = { { "stripEnv", providers::stripList(settings, "claude") } };
    // what each account sees (deck_rules.cpp): the table, the labels, the features a rule can hide, the "why" view of
    // every account, and the variables the deck removes for every session whatever the table says
    out["accountRules"] = accountRules(); out["accountLabels"] = js::get(settings, "accountLabels").is_object() ? settings["accountLabels"] : json::object();
    out["ruleFeatures"] = accountrules::features(); out["accountWhy"] = accountsWhy();
    out["ruleOwn"] = json::array({ "CLAUDE_*", "CLAUDECODE*", "AI_AGENT", "NO_COLOR" });
    out["agy"] = st; }
  // Codex (codex.hpp): looked for again as Settings opens; its section shows only when found
  out["codexFound"] = codexRecheck();
  out["codex"] = codex::settingsOf(js::get(settings, "codex"));
  out["codexAccounts"] = agentAccounts("codex");   // its account rows as they apply (2026-12-17; the table has them as rows too)
  // Grok (grok.hpp): the same
  out["grokFound"] = grokRecheck();
  out["grok"] = grok::settingsOf(js::get(settings, "grok"));
  out["grokAccounts"] = agentAccounts("grok");
  // each account's remote control as saved ({ "<provider>:<id>": "on" | "off" }; none = as the program decides; 2026-12-17)
  out["accountRemote"] = js::get(settings, "accountRemote").is_object() ? settings["accountRemote"] : json::object();
  // Claude (deck_programs.cpp): looked for again too; its own settings show only where it is found. `programs`: where
  // each of the four was looked for and found (Settings > Providers), and the paths typed there (settings.programs)
  out["claudeFound"] = claudeRecheck();
  out["programs"] = programsView();
  out["aliasFile"] = aliasFile; out["userswitch"] = opt.userswitch; out["bash"] = opt.bash;
  out["phoneStatus"] = phoneStatus();
  // Settings' last line: "Flight Deck 0.9.0, build 20261217-abcdef0" (the repo's VERSION; the shell's build; release 41)
  out["deckVersion"] = kNativeDeckNumber; out["deckBuild"] = opt.build;
  return out;
}

// main.js saveAccountRows / writeAliasFile: the account editor writes the alias file userswitch parses
static std::string toHomeRelative(const std::string& dir, const std::string& home, bool win) {
  const std::string norm = normalizePath(dir, win), h = normalizePath(home, win);
  // .split(path.sep).join('/'): only Windows has a separator to turn (a '\\' in a POSIX path is a character)
  auto fwd = [win](std::string s) { if (win) for (char& c : s) if (c == '\\') c = '/'; return s; };
  if (lowerAscii(norm).compare(0, h.size(), lowerAscii(h)) == 0) return "$HOME" + fwd(norm.substr(h.size()));
  return fwd(norm);
}
json D::saveAccountRows(const json& rows) {
  if (!opt.allowAccountEdit) throw std::runtime_error("not in the native local deck yet: saveAccounts");
  std::string text = aliasHeader(DECK_EDITION_PRODUCT);
  bool lines = false;
  if (rows.is_array()) for (const json& r : rows) {
    const std::string kws = js::truthy(js::get(r, "keywords")) ? js::toString(js::get(r, "keywords")) : std::string();
    std::vector<std::string> keywords; std::string cur;
    for (size_t i = 0; i <= kws.size();) {                      // split(/[\s,]+/)
      if (i == kws.size()) { if (!cur.empty()) keywords.push_back(cur); break; }
      size_t j = i; const uint32_t cp = js::nextCodePoint(kws, j);
      if (cp == ',' || js::isSpace(cp)) { if (!cur.empty()) keywords.push_back(cur); cur.clear(); } else cur.append(kws, i, j - i);
      i = j;
    }
    std::string dir = js::trim(js::truthy(js::get(r, "dir")) ? js::toString(js::get(r, "dir")) : std::string());
    if (dir.empty() || keywords.empty()) continue;
    auto sepAt = [&](size_t n) { return dir.size() == n || dir[n] == '\\' || dir[n] == '/'; };
    if (dir[0] == '~' && sepAt(1)) dir = home + dir.substr(1);
    else if (dir.compare(0, 5, "$HOME") == 0 && sepAt(5)) dir = home + dir.substr(5);
    else if (lowerAscii(dir).compare(0, 13, "%userprofile%") == 0) dir = home + dir.substr(13);
    // path.isAbsolute: path.win32's (a drive and a separator, or a leading separator) or path.posix's (a leading '/')
    const bool win = sm.env->os() == "win32";
    const bool absolute = win ? ((dir.size() > 2 && dir[1] == ':' && (dir[2] == '\\' || dir[2] == '/')) || dir[0] == '\\' || dir[0] == '/') : dir[0] == '/';
    if (!absolute) dir = joinPath(home, dir);
    sm.files->makeDirs(dir);
    const std::string rel = toHomeRelative(dir, home, win);
    // the account in Claude Code's standard folder is a row like the others; its line carries no CLAUDE_CONFIG_DIR
    const bool standard = lowerAscii(normalizePath(dir, win)) == lowerAscii(standardDirOf(home, win));
    for (const std::string& kw : keywords) if (aliasKeywordOk(kw, standard)) { text += aliasLine(kw, rel, standard) + "\n"; lines = true; }
  }
  // no Claude account named and no keyword file yet (a person without Claude saving Settings): nothing of Claude's is
  // written (release 41)
  if (!lines && !sm.files->isFile(aliasFile)) return accountRows(accounts);
  if (sm.files->isFile(aliasFile)) sm.files->copy(aliasFile, aliasFile + ".bak-" + isoStamp(now()));
  sm.files->write(aliasFile, text);
  loadAccounts(); refreshAccounts();          // reloadAccounts
  return accountRows(accounts);
}

// ---------------------------------------------------------------- boot (main.js whenReady: the restore)
void D::restore() {
  const json st = tilesStore->loadAtBoot().data;
  groups.clear();
  const json& gs = js::get(st, "groups");
  if (gs.is_array()) for (const json& g : gs) if (g.is_string() && !js::trim(g.get<std::string>()).empty()) groups.push_back(g);
  ownGroups.clear();                           // before any tile is back: the first meta a remote gets already leaves them out
  const json& ogs = js::get(st, "ownGroups");
  if (ogs.is_array()) for (const json& g : ogs) if (g.is_string()) ownGroups.insert(g.get<std::string>());
  // R7: every window comes back with its layout. Older state files have one `bounds` and one `layout`.
  const json& ws = js::get(st, "windows");
  json saved = (ws.is_array() && !ws.empty()) ? ws
    : json::array({ { { "bounds", js::get(st, "bounds") }, { "layout", js::truthy(js::get(st, "layout")) ? js::get(st, "layout") : json::object() } } });
  // R13: an auxiliary window that had nothing in any of its cells does not come back; the primary always does
  savedWindows = json::array();
  for (size_t i = 0; i < saved.size(); i++) {
    const layout::LayoutMap lay = cleanLayout(js::get(saved[i], "layout"));
    if (i > 0 && lay.empty()) continue;
    savedWindows.push_back({ { "bounds", js::truthy(js::get(saved[i], "bounds")) ? js::get(saved[i], "bounds") : json() }, { "layout", layoutJson(lay) } });
  }
  // windows the shell made before start() take their saved place now
  for (Entry* e : winEntries()) if (savedTaken < savedWindows.size()) {
    const json& sw = savedWindows[savedTaken++];
    if (js::truthy(js::get(sw, "bounds"))) e->bounds = js::get(sw, "bounds");
    e->layout = cleanLayout(js::get(sw, "layout"));
  }
  const json& list = js::get(st, "tiles");
  const size_t count = list.is_array() ? list.size() : 0;
  restoringUntil = now() + count * SPAWN_GAP_MS + 2000;
  tilesRead = true;
  int queued = 0;
  std::vector<std::string> restoredClaude;     // restorerefresh.hpp: the sessions refreshed once the restore is over
  // A Gemini, Codex or Grok tile the deck last closed ASLEEP comes back asleep, as a Claude tile does below
  // (restoreSleeping; release 41): its session kept for its wake, nothing started. One that names no session is started.
  const bool sleepOn = js::truthy(js::get(js::get(settings, "hibernate"), "enabled"));
  auto backAsleep = [&](Tile& b, const json& s, const SpawnSpec& sp, const std::string& session) {
    if (!sleepOn || !js::truthy(js::get(s, "asleep")) || session.empty()) return false;
    const double slept = js::get(s, "sleptAt").is_number() ? js::get(s, "sleptAt").get<double>() : 0;
    b.s.cwd = sp.cwd ? *sp.cwd : home;
    b.s.startedAt = slept != 0 ? slept : b.createdAt; b.s.lastStoppedAt = b.s.startedAt;
    b.s.asleep = true; b.s.sleptAt = slept != 0 ? slept : now();
    return true;
  };
  if (list.is_array()) for (const json& s : list) {
    // a Gemini (agy) tile comes back with its conversation (agy.hpp); none when agy is not here
    if (js::get(s, "kind") == "agy") {
      if (agyExePath.empty() || !js::get(s, "id").is_string()) continue;
      std::shared_ptr<std::unique_ptr<Tile>> base = std::make_shared<std::unique_ptr<Tile>>(new Tile());
      Tile& b = **base;
      b.s.id = js::get(s, "id"); b.createdAt = js::get(s, "createdAt").is_number() && js::truthy(js::get(s, "createdAt")) ? js::get(s, "createdAt").get<double>() : now();
      b.s.kind = "agy";
      b.s.pinned = js::truthy(js::get(s, "pinned"));
      if (js::truthy(js::get(s, "group"))) b.s.group = js::toString(js::get(s, "group"));
      if (js::truthy(js::get(s, "title"))) b.s.knownTitle = js::toString(js::get(s, "title"));
      if (js::truthy(js::get(s, "userTitle"))) b.s.userTitle = js::toString(js::get(s, "userTitle"));
      if (js::get(s, "conversationId").is_string()) b.agyConversation = js::get(s, "conversationId").get<std::string>();
      if (js::get(s, "agyAccount").is_string()) b.agyAccount = js::get(s, "agyAccount").get<std::string>();   // its Gemini account
      if (js::get(s, "agyHome").is_string()) { b.agyHome = js::get(s, "agyHome").get<std::string>(); b.agyHomeKnown = true; }
      // a tile an earlier deck saved names no account (null was its built-in install): it gets the id of the row in agy's
      // standard place, the same folder it always ran in (2026-12-08: every tile stores an explicit account id)
      if (b.agyAccount.empty()) {
        const json std_ = agy::standardOf(js::get(settings, "agy"));
        if (!std_.is_null()) { b.agyAccount = js::str(std_["id"]); agyUnsaved = true; logEvent("accounts", "tile " + id8(b.s.id) + ": it named no Gemini account (an earlier deck's built-in one): now \"" + b.agyAccount + "\", the same install"); }
      }
      { const std::string m = agy::storedModel(js::get(s, "model")); if (!m.empty()) b.s.model = m; }             // its own model
      { const std::string e = agentmodel::storedEffort("agy", js::get(s, "effort")); if (!e.empty()) b.s.effort = e; }   // ...and effort (release 41)
      { const json& rc = js::get(s, "remoteControl"); if (rc.is_boolean()) b.agyRemote = rc.get<bool>(); }         // its own remote control
      // paused before the restart (2026-12-08: Pause covers Gemini tiles): as a Claude tile's, below
      pauses.load(b.s.id, js::get(s, "pause"), js::get(settings, "resumeAfterRestart") != json(false));
      auditors.load(b.s.id, s);                                           // an auditor or a child (auditors.hpp), settled with the rest below
      SpawnSpec sp; sp.kind = "agy";
      if (js::truthy(js::get(s, "cwd"))) sp.cwd = js::toString(js::get(s, "cwd"));
      if (js::get(s, "conversationId").is_string()) sp.conversationId = js::get(s, "conversationId").get<std::string>();
      // its account is not in Settings: the tile stays, not started, and says so. Never another account's.
      if (agy::accountOf(js::get(settings, "agy"), b.agyAccount).is_null()) {
        b.accountGone = true; b.s.exited = true; b.s.cwd = sp.cwd ? *sp.cwd : home; b.s.startedAt = b.createdAt; b.s.lastStoppedAt = b.createdAt;
        logEvent("accounts", "tile " + id8(b.s.id) + ": its Gemini account \"" + b.agyAccount + "\" is not in Settings > Accounts: kept, not started");
        tiles.push_back(std::move(*base));
        continue;
      }
      if (backAsleep(b, s, sp, b.agyConversation)) { tiles.push_back(std::move(*base)); continue; }
      queued++; restorePending++; restoredClaude.push_back(b.s.id);
      queueSpawn([this, base, sp] {
        Tile* raw = base->get();
        try { tiles.push_back(std::move(*base)); spawnTile(sp, raw); }
        catch (...) { for (size_t i = 0; i < tiles.size(); i++) if (tiles[i].get() == raw) { tiles.erase(tiles.begin() + (long long)i); break; } }
        if (--restorePending == 0) restoringUntil = now() + 2000;
      });
      continue;
    }
    // a Codex tile comes back with its session resumed (codex.hpp); none when codex is not here
    if (js::get(s, "kind") == "codex") {
      if (codexExePath.empty() || !js::get(s, "id").is_string()) continue;
      std::shared_ptr<std::unique_ptr<Tile>> base = std::make_shared<std::unique_ptr<Tile>>(new Tile());
      Tile& b = **base;
      b.s.id = js::get(s, "id"); b.createdAt = js::get(s, "createdAt").is_number() && js::truthy(js::get(s, "createdAt")) ? js::get(s, "createdAt").get<double>() : now();
      b.s.kind = "codex";
      b.s.pinned = js::truthy(js::get(s, "pinned"));
      if (js::truthy(js::get(s, "group"))) b.s.group = js::toString(js::get(s, "group"));
      if (js::truthy(js::get(s, "title"))) b.s.knownTitle = js::toString(js::get(s, "title"));
      if (js::truthy(js::get(s, "userTitle"))) b.s.userTitle = js::toString(js::get(s, "userTitle"));
      // paused before the restart (2026-12-16: Pause covers Codex tiles): as a Gemini tile's above, a Claude tile's below
      pauses.load(b.s.id, js::get(s, "pause"), js::get(settings, "resumeAfterRestart") != json(false));
      auditors.load(b.s.id, s);                                           // an auditor or a child (release 41, row 3.6), settled below
      { const std::string m = agentmodel::storedName(js::get(s, "model")); if (!m.empty()) b.s.model = m; }   // its own model (release 41)
      SpawnSpec sp; sp.kind = "codex";
      if (js::truthy(js::get(s, "cwd"))) sp.cwd = js::toString(js::get(s, "cwd"));
      if (js::get(s, "codexSession").is_string() && codex::isSessionId(js::get(s, "codexSession").get<std::string>())) { b.codexSession = js::get(s, "codexSession").get<std::string>(); sp.codexSession = b.codexSession; }
      { const json& q = js::get(s, "codexAsked"); if (!b.codexSession.empty() && js::get(q, "at").is_number()) { b.codexAskAt = js::get(q, "at").get<double>(); b.codexAskText = js::str(js::get(q, "question")); for (const json& o : js::get(q, "options").is_array() ? js::get(q, "options") : json::array()) if (o.is_string()) b.codexAskOptions.push_back(o.get<std::string>()); } }
      if (!restoreAgentAccount(b, s, sp)) { tiles.push_back(std::move(*base)); continue; }   // its account is not in Settings: kept, not started
      if (backAsleep(b, s, sp, b.codexSession)) { tiles.push_back(std::move(*base)); continue; }
      queued++; restorePending++; restoredClaude.push_back(b.s.id);
      queueSpawn([this, base, sp] {
        Tile* raw = base->get();
        try { tiles.push_back(std::move(*base)); spawnTile(sp, raw); }
        catch (...) { for (size_t i = 0; i < tiles.size(); i++) if (tiles[i].get() == raw) { tiles.erase(tiles.begin() + (long long)i); break; } }
        if (--restorePending == 0) restoringUntil = now() + 2000;
      });
      continue;
    }
    // a Grok tile comes back with its session resumed (grok.hpp); none when grok is not here
    if (js::get(s, "kind") == "grok") {
      if (grokExePath.empty() || !js::get(s, "id").is_string()) continue;
      std::shared_ptr<std::unique_ptr<Tile>> base = std::make_shared<std::unique_ptr<Tile>>(new Tile());
      Tile& b = **base;
      b.s.id = js::get(s, "id"); b.createdAt = js::get(s, "createdAt").is_number() && js::truthy(js::get(s, "createdAt")) ? js::get(s, "createdAt").get<double>() : now();
      b.s.kind = "grok";
      b.s.pinned = js::truthy(js::get(s, "pinned"));
      if (js::truthy(js::get(s, "group"))) b.s.group = js::toString(js::get(s, "group"));
      if (js::truthy(js::get(s, "title"))) b.s.knownTitle = js::toString(js::get(s, "title"));
      if (js::truthy(js::get(s, "userTitle"))) b.s.userTitle = js::toString(js::get(s, "userTitle"));
      pauses.load(b.s.id, js::get(s, "pause"), js::get(settings, "resumeAfterRestart") != json(false));
      auditors.load(b.s.id, s);                                           // an auditor or a child (release 41, row 3.6), settled below
      { const std::string m = agentmodel::storedName(js::get(s, "model")), e = agentmodel::storedEffort("grok", js::get(s, "effort")); if (!m.empty()) b.s.model = m; if (!e.empty()) b.s.effort = e; }   // its own model and effort (release 41)
      SpawnSpec sp; sp.kind = "grok";
      if (js::truthy(js::get(s, "cwd"))) sp.cwd = js::toString(js::get(s, "cwd"));
      if (js::get(s, "grokSession").is_string() && grok::isSessionId(js::get(s, "grokSession").get<std::string>())) { b.grokSession = lowerAscii(js::get(s, "grokSession").get<std::string>()); sp.grokSession = b.grokSession; }
      { const json& rc = js::get(s, "remoteControl"); if (rc.is_boolean()) b.agyRemote = rc.get<bool>(); }   // its own remote control (2026-12-17)
      if (!restoreAgentAccount(b, s, sp)) { tiles.push_back(std::move(*base)); continue; }   // its account is not in Settings: kept, not started
      if (backAsleep(b, s, sp, b.grokSession)) { tiles.push_back(std::move(*base)); continue; }
      queued++; restorePending++; restoredClaude.push_back(b.s.id);
      queueSpawn([this, base, sp] {
        Tile* raw = base->get();
        try { tiles.push_back(std::move(*base)); spawnTile(sp, raw); }
        catch (...) { for (size_t i = 0; i < tiles.size(); i++) if (tiles[i].get() == raw) { tiles.erase(tiles.begin() + (long long)i); break; } }
        if (--restorePending == 0) restoringUntil = now() + 2000;
      });
      continue;
    }
    // a web tile or a program tile (owntiles.hpp): back with its row, and a program started again; one whose row was
    // removed comes back too, and says so. Never asleep.
    if (owntiles::isOwnKind(js::str(js::get(s, "kind")))) {
      if (!js::get(s, "id").is_string()) continue;
      std::shared_ptr<std::unique_ptr<Tile>> base = std::make_shared<std::unique_ptr<Tile>>(new Tile());
      Tile& b = **base;
      b.s.id = js::get(s, "id").get<std::string>(); b.createdAt = js::get(s, "createdAt").is_number() && js::truthy(js::get(s, "createdAt")) ? js::get(s, "createdAt").get<double>() : now();
      b.s.kind = js::str(js::get(s, "kind"));
      b.s.pinned = js::truthy(js::get(s, "pinned"));
      if (js::truthy(js::get(s, "group"))) b.s.group = js::toString(js::get(s, "group"));
      if (js::truthy(js::get(s, "userTitle"))) b.s.userTitle = js::toString(js::get(s, "userTitle"));
      b.ownId = js::str(js::get(s, "ownId")); b.s.ownName = js::str(js::get(s, "ownName"));
      if (b.s.group && localOnly(b)) ownGroups.insert(*b.s.group);   // (it is queued: its group is this computer's before it is back)
      SpawnSpec sp; sp.kind = b.s.kind; sp.ownId = b.ownId;
      queued++; restorePending++;
      queueSpawn([this, base, sp] {
        Tile* raw = base->get();
        try { tiles.push_back(std::move(*base)); spawnTile(sp, raw); }
        catch (...) { for (size_t i = 0; i < tiles.size(); i++) if (tiles[i].get() == raw) { tiles.erase(tiles.begin() + (long long)i); break; } }
        dropFromRemotes();                     // (a remote may have asked for it by its id while it still waited here)
        if (--restorePending == 0) restoringUntil = now() + 2000;
      });
      continue;
    }
    // a kind this deck does not know (a tile a later build saved) is never started as a Claude session: left out, said
    { const json& k = js::get(s, "kind");
      if (k.is_string() && k != "claude" && k != "shell" && k != "cloud") { logEvent("restore", "tile " + id8(js::str(js::get(s, "id"))) + ": kind \"" + k.get<std::string>() + "\" is not this deck's: not started"); continue; } }
    const bool shell = opt.persistShells && js::get(s, "kind") == "shell";
    std::optional<std::string> account = js::get(s, "account").is_string() ? std::optional<std::string>(js::get(s, "account").get<std::string>()) : std::nullopt;
    // a cloud tile comes back as its session (no process; through the queue all the same, so the tiles keep their order)
    const bool isCloud = js::get(s, "kind") == "cloud";
    if (!shell && !(isCloud ? isCloudId(js::str(js::get(s, "cloudId"))) : js::truthy(js::get(s, "sessionId")))) continue;
    if (!js::get(s, "id").is_string()) continue;
    // Its account is not in Settings (2026-12-08: such a tile is not dropped and not moved to another account).
    // A row that holds the same folder is the same account under another keyword: the tile takes its id. Else the tile
    // stays, not started, and says so.
    const std::string savedDir = js::get(s, "accountDir").is_string() ? js::get(s, "accountDir").get<std::string>() : std::string();
    bool gone = false;
    if (!shell && !acctById(account)) {
      if (!account || account->empty()) continue;            // (it never had one: nothing to keep)
      const Account* same = nullptr;
      if (!savedDir.empty()) for (const Account& a : accounts) if (lowerAscii(a.dir) == lowerAscii(savedDir)) same = &a;
      if (same) { logEvent("accounts", "tile " + id8(js::get(s, "id").get<std::string>()) + ": its account \"" + *account + "\" is \"" + same->id + "\" now (the same folder)"); account = same->id; agyUnsaved = true; }
      else if (isCloud) continue;
      else gone = true;
    }
    std::shared_ptr<std::unique_ptr<Tile>> base = std::make_shared<std::unique_ptr<Tile>>(new Tile());
    Tile& b = **base;
    b.s.id = js::get(s, "id"); b.createdAt = js::get(s, "createdAt").is_number() ? js::get(s, "createdAt").get<double>() : now();
    b.s.pinned = js::truthy(js::get(s, "pinned"));
    if (js::truthy(js::get(s, "group"))) b.s.group = js::toString(js::get(s, "group"));
    if (js::truthy(js::get(s, "title"))) b.s.knownTitle = js::toString(js::get(s, "title"));
    if (js::truthy(js::get(s, "userTitle"))) b.s.userTitle = js::toString(js::get(s, "userTitle"));
    if (js::get(s, "browser").is_boolean()) b.s.browser = js::get(s, "browser").get<bool>();
    { const json& rc = js::get(s, "remoteControl"); if (rc.is_boolean()) b.agyRemote = rc.get<bool>(); }   // its own remote control (2026-12-17)
    { const json& k = js::get(s, "titleKept"); if (js::get(k, "for").is_string() && js::get(k, "title").is_string()) { b.titleKeptFor = js::get(k, "for").get<std::string>(); b.titleKept = js::get(k, "title").get<std::string>(); } }
    if (b.s.userTitle && js::get(s, "nameOver").is_string()) { b.nameOverKnown = true; b.nameOver = js::get(s, "nameOver").get<std::string>(); }   // renameWins
    if (!shell && !isCloud) { const std::string m = storedModel(js::get(s, "model"), &models), e = storedEffort(js::get(s, "effort")); if (!m.empty()) b.s.model = m; if (!e.empty()) b.s.effort = e; }
    b.compactNoted = !shell && !isCloud && js::get(s, "compactNoted") == json(true);   // (compactNudgeTick: no second note for the same fill)
    b.compactNoted2 = b.compactNoted && js::get(s, "compactNoted2") == json(true);
    if (js::get(s, "desk").is_string() && !js::get(s, "desk").get<std::string>().empty()) b.s.desk = js::get(s, "desk").get<std::string>();
    // paused before the restart: a mark "until restart" resumes by itself; with settings.resumeAfterRestart (default on) every one does
    if (!shell && !isCloud) pauses.load(b.s.id, js::get(s, "pause"), js::get(settings, "resumeAfterRestart") != json(false));
    if (!shell && !isCloud) auditors.load(b.s.id, s);                     // an auditor or a child (auditors.hpp); settled below
    SpawnSpec sp;
    sp.kind = shell ? "shell" : isCloud ? "cloud" : "claude";
    if (isCloud) { sp.account = account; sp.cloudId = js::str(js::get(s, "cloudId")); }
    else if (!shell) { sp.account = account; sp.sessionId = js::toString(js::get(s, "sessionId")); }
    if (js::truthy(js::get(s, "cwd"))) sp.cwd = js::toString(js::get(s, "cwd"));
    if (gone) {
      b.s.kind = "claude"; b.s.account = account; b.s.sessionId = sp.sessionId; b.s.cwd = sp.cwd ? *sp.cwd : home;
      b.s.exited = true; b.s.startedAt = b.createdAt; b.s.lastStoppedAt = b.createdAt;
      b.accountGone = true; b.accountDir = savedDir;
      logEvent("accounts", "tile " + id8(b.s.id) + ": its account \"" + *account + "\" is not in Settings > Accounts: kept, not started");
      tiles.push_back(std::move(*base));
      continue;
    }
    if (!shell && !isCloud && js::truthy(js::get(s, "asleep")) && js::truthy(js::get(js::get(settings, "hibernate"), "enabled"))) {
      // restoreSleeping: a tile the deck last closed asleep comes back asleep
      const double slept = js::get(s, "sleptAt").is_number() ? js::get(s, "sleptAt").get<double>() : 0;
      b.s.kind = "claude"; b.s.account = acctById(account)->id; b.s.sessionId = sp.sessionId; b.s.cwd = sp.cwd ? *sp.cwd : home;
      b.s.startedAt = slept != 0 ? slept : b.createdAt; b.s.lastStoppedAt = b.s.startedAt;
      b.s.asleep = true; b.s.sleptAt = slept != 0 ? slept : now();
      tiles.push_back(std::move(*base));
      continue;
    }
    queued++; restorePending++;
    if (sp.kind == "claude") restoredClaude.push_back(b.s.id);
    queueSpawn([this, base, sp] {
      Tile* raw = base->get();
      try { tiles.push_back(std::move(*base)); spawnTile(sp, raw); }
      catch (...) { for (size_t i = 0; i < tiles.size(); i++) if (tiles[i].get() == raw) { tiles.erase(tiles.begin() + (long long)i); break; } }
      if (--restorePending == 0) restoringUntil = now() + 2000;
    });
  }
  auditors.settle();                          // a child whose auditor did not come back is a child no more
  { std::set<std::string> back;                // the connections whose two tiles came back (links.hpp)
    if (list.is_array()) for (const json& s : list) if (js::get(s, "id").is_string() && js::get(s, "kind") != "cloud" && js::truthy(js::get(s, "sessionId")) && js::get(s, "account").is_string() && acctById(std::optional<std::string>(js::get(s, "account").get<std::string>()))) back.insert(js::get(s, "id").get<std::string>());
    // ...and a Gemini, Codex or Grok tile that came back (release 41; a Gemini tile's links had ended at every restart)
    for (const auto& t : tiles) if (agentKind(t->s.kind)) back.insert(t->s.id);
    if (list.is_array()) for (const json& s : list) if (js::get(s, "id").is_string() && ((js::get(s, "kind") == "agy" && !agyExePath.empty()) || (js::get(s, "kind") == "codex" && !codexExePath.empty()) || (js::get(s, "kind") == "grok" && !grokExePath.empty()))) back.insert(js::get(s, "id").get<std::string>());
    loadLinks(back); }
  restoreCapAt = now() + queued * SPAWN_GAP_MS + 120000;
  restoringUntil = now() + 2000;
  startRestoreRefresh(restoredClaude);
}

// ---------------------------------------------------------------- the call table (main.js PHONE_ACTIONS + the window's IPC handlers)
// A window: `rid` 0 sends no reply at all (PROTOCOL.md). A remote: lib/phone.js answers every call, whatever its rid.
void D::reply(const Client& c, const json& rid, const json& result) {
  if (c.remote) { send(c.id, { { "t", "ok" }, { "rid", rid }, { "result", result } }); return; }
  if (rid.is_number() && rid.get<double>() != 0) send(c.id, { { "t", "ok" }, { "rid", rid }, { "result", result } });
}
void D::fail(const Client& c, const json& rid, const std::string& error) {
  if (c.remote || (rid.is_number() && rid.get<double>() != 0)) send(c.id, { { "t", "err" }, { "rid", rid }, { "error", error } });
}

static const char* const REMOTE_ACTIONS[] = { "input", "askDraftGet", "askLogState", "askDraft", "askClear", "askDone", "askDismiss", "userInput", "resize", "newTile", "closeTile",
  "moveTile", "divergedChoice", "restartTile", "refreshTile", "renameTile", "pin", "setGroup", "setGroups", "viewHtml", "sessionHtml", "transcript", "externalSessions", "pastSessions",
  "adoptSession", "bringHere", "moveAll", "refreshUsage", "setDriver", "holdAdd", "triggersList", "triggersView", "triggerSet", "holdRemove", "getSettings", "saveSettings", "sleepTile", "wakeTile",
  "reorder", "saveAccounts", "nudge", "screenProbeReply", "triggerDeclare", "triggerRemove", "restartWhenQuiet", "restartNow", "updateLater", "pasteImage",
  "setTileModel", "pauseTile", "resumeTile", "pauseAll", "resumeAll", "makeAuditor", "unmakeAuditor", "setAuditorChild", "unchildTile", "auditorSend", "auditorDrop", "connectTiles", "disconnectLink", "boardPost",
  "deckSkills", "installDeckSkills", "skillDraftRead", "skillDraftInstall", "skillDraftDiscard", "codexAnswer", "launchAsk", "launchTick", "launchDismiss", "launchSend", "launchApprove" };   // (these two: a remote desk's, not a phone's - call() below)

// main.js savePastedImage: png / jpeg / gif / webp, 20 MB at most, in <stateDir>/paste (the deck's own folder: the
// core has no temp folder of its own). "" + why when refused.
std::string D::savePastedImage(const std::string& id, const json& b64, const json& mime, std::string& why) {
  if (!tileById(id)) { why = "no such session"; return ""; }
  const std::string m = mime.is_string() ? mime.get<std::string>() : std::string();
  const char* ext = m == "image/png" ? ".png" : m == "image/jpeg" ? ".jpg" : m == "image/gif" ? ".gif" : m == "image/webp" ? ".webp" : nullptr;
  if (!ext) { why = "not a picture this can take (png, jpeg, gif, webp)"; return ""; }
  const std::string bytes = unbase64(b64.is_string() ? b64.get<std::string>() : std::string());
  if (bytes.empty()) { why = "an empty picture"; return ""; }
  if (bytes.size() > 20u * 1024 * 1024) { why = "a picture over 20 MB"; return ""; }
  const std::string dir = joinPath(stateDir, "paste");
  sm.files->makeDirs(dir);
  std::string stamp = isoStamp(now()); for (char& ch : stamp) if (ch == ':' || ch == '.') ch = '-';
  const std::string file = joinPath(dir, stamp + "-" + sm.random->hex(3) + ext);
  if (!sm.files->write(file, bytes)) { why = "the picture could not be saved"; return ""; }
  return file;
}

// newTile's { cols, rows }: the size of the pane the new tile goes into, when the shell knows it (spawnTile starts it so)
static SpawnSpec paneSized(SpawnSpec sp, const json& a) {
  const json& c = js::get(a, "cols"); const json& r = js::get(a, "rows");
  if (c.is_number() && r.is_number() && c.get<double>() >= 2 && c.get<double>() <= 1000 && r.get<double>() >= 1 && r.get<double>() <= 500) { sp.cols = (int)c.get<double>(); sp.rows = (int)r.get<double>(); }
  return sp;
}
void D::call(Client& c, const json& rid, const std::string& fn, const json& args) {
  auto arg = [&](size_t i) -> const json& { return args.is_array() && i < args.size() ? args[i] : js::null(); };
  auto idArg = [&](size_t i) { return arg(i).is_string() ? arg(i).get<std::string>() : std::string(); };
  auto num = [&](size_t i) { return arg(i).is_number() ? arg(i).get<double>() : std::nan(""); };
  const ClientId cid = c.id; const bool remote = c.remote;
  // an answer that arrives later (a kill, a move): to the caller if it is still there
  auto later = [this, cid, rid](const json& result) { if (Client* cl = clientById(cid)) reply(*cl, rid, result); };
  auto laterErr = [this, cid, rid](const std::string& e) { if (Client* cl = clientById(cid)) fail(*cl, rid, e); };

  if (fn == "deskInit") {
    if (remote) { if (deskSlot(c, rid, arg(0))) return; reply(c, rid, deskOpen(c, arg(0))); return; }
    c.inited = true;
    reply(c, rid, { { "home", home }, { "meta", collectMeta() }, { "platform", publicPlatform() }, { "layout", c.entry ? layoutJson(c.entry->layout) : json::object() },
      { "windowIndex", c.entry ? c.entry->index : 0 }, { "grid", gridJson() } });
    return;
  }
  if (remote) {
    bool known = false; for (const char* a : REMOTE_ACTIONS) if (fn == a) known = true;
    if (!known) throw std::runtime_error("unknown action: " + fn);
    // ...and a page that runs commands is not there for a remote either (runpage.hpp)
    if (launches && fn.rfind("launch", 0) == 0) if (const LaunchPage* lp = launches->page(js::str(arg(0)))) if (lp->run_) throw std::runtime_error("no such page");
    // a tile that never leaves this computer (deck_own.cpp): for a remote there is none, whatever it asks of it
    if (localOnlyId(idArg(0)) || localOnlyId(idArg(1))) throw std::runtime_error("no such session");
  }
  if (fn == "newTile") {
    // a web tile or a program tile: { kind, ownId, cols, rows } and nothing else is read - the address or the command is
    // its row's in this computer's settings. Only this computer's own windows make one.
    if (owntiles::isOwnKind(js::str(js::get(arg(0), "kind")))) {
      if (remote) throw std::runtime_error("these tiles are opened on the deck's own computer");
      SpawnSpec sp; sp.kind = js::str(js::get(arg(0), "kind")); sp.ownId = js::str(js::get(arg(0), "ownId"));
      reply(c, rid, spawnTile(paneSized(sp, arg(0)), nullptr));
      return;
    }
    // kind 'cloud' with a task makes a cloud session (main.js cloudSpec): checked before a tile exists
    if (js::get(arg(0), "kind") == "cloud") { reply(c, rid, spawnTile(paneSized(cloudSpec(arg(0)), arg(0)), nullptr)); return; }
    // a Gemini (agy) tile: only when agy is installed here and switched on (main.js newTileSpec)
    if (js::get(arg(0), "kind") == "agy") {
      if (!agyOn()) throw std::runtime_error(agyExePath.empty() ? "Gemini (agy) is not installed on this machine"
        : !opt.allowClaude ? "starting sessions is switched off in the native local deck (allowClaude)" : "Gemini (agy) tiles are switched off in Settings");
      SpawnSpec sp; sp.kind = "agy";
      if (js::truthy(js::get(arg(0), "cwd"))) sp.cwd = js::toString(js::get(arg(0), "cwd"));
      if (js::get(arg(0), "agyAccount").is_string()) sp.agyAccount = js::get(arg(0), "agyAccount").get<std::string>();   // another Gemini account's install
      if (js::get(arg(0), "remoteControl").is_boolean()) { sp.hasRemote = true; sp.remote = js::get(arg(0), "remoteControl").get<bool>(); }   // "with / without remote control" (2026-12-17)
      takeAgentSession(arg(0), sp);
      reply(c, rid, spawnTile(paneSized(sp, arg(0)), nullptr));
      return;
    }
    // a Codex tile: only when codex is installed here and switched on
    if (js::get(arg(0), "kind") == "codex") {
      if (!codexOn()) throw std::runtime_error(codexExePath.empty() ? "Codex is not installed on this machine"
        : !opt.allowClaude ? "starting sessions is switched off in the native local deck (allowClaude)" : "Codex tiles are switched off in Settings");
      SpawnSpec sp; sp.kind = "codex";
      if (js::truthy(js::get(arg(0), "cwd"))) sp.cwd = js::toString(js::get(arg(0), "cwd"));
      if (js::get(arg(0), "codexAccount").is_string()) sp.agentAccount = js::get(arg(0), "codexAccount").get<std::string>();   // one of its accounts (2026-12-17)
      takeAgentSession(arg(0), sp);
      reply(c, rid, spawnTile(paneSized(sp, arg(0)), nullptr));
      return;
    }
    // a Grok tile: only when grok is installed here and switched on, and never while it would apply Claude's settings
    if (js::get(arg(0), "kind") == "grok") {
      if (!grokOn()) throw std::runtime_error(grokExePath.empty() ? "Grok is not installed on this machine"
        : !opt.allowClaude ? "starting sessions is switched off in the native local deck (allowClaude)" : "Grok tiles are switched off in Settings");
      SpawnSpec sp; sp.kind = "grok";
      if (js::truthy(js::get(arg(0), "cwd"))) sp.cwd = js::toString(js::get(arg(0), "cwd"));
      if (js::get(arg(0), "grokAccount").is_string()) sp.agentAccount = js::get(arg(0), "grokAccount").get<std::string>();   // one of its accounts (2026-12-17)
      if (js::get(arg(0), "remoteControl") == json(false)) { sp.hasRemote = true; sp.remote = false; }   // "without remote control" (no start option switches it on)
      takeAgentSession(arg(0), sp);
      { std::string note; const bool isWin = sm.env->os() == "win32";
        const std::string where = sp.cwd && !grok::homeOrAbove(*sp.cwd, home, isWin) ? *sp.cwd : grok::startFolder(js::get(settings, "grok"), home, *sm.files, isWin, note);
        const json xa = agentAccountFor("grok", sp.agentAccount ? *sp.agentAccount : std::string());   // (none: spawnTile says why)
        const std::string why = xa.is_null() ? std::string() : grokFenceFor(js::str(xa["home"]), sm.env->resolvePath(where));
        if (!why.empty()) { logEvent("grok", "a new Grok tile refused: " + why); throw std::runtime_error(why); } }
      reply(c, rid, spawnTile(paneSized(sp, arg(0)), nullptr));
      return;
    }
    // a row of a session launch page (launchpages.hpp): { launch: { id, dir }, cols, rows } and nothing else is read - the
    // account, the title and the ask are the row's
    if (js::get(arg(0), "launch").is_object()) { reply(c, rid, launchStart(arg(0))); return; }
    const TileSpec ts = newTileSpec(arg(0));
    SpawnSpec sp; sp.kind = ts.kind;
    if (js::truthy(ts.account)) sp.account = js::toString(ts.account);
    if (js::truthy(ts.sessionId)) sp.sessionId = js::toString(ts.sessionId);
    if (js::truthy(ts.cwd)) sp.cwd = js::toString(ts.cwd);
    if (ts.hasBrowser) { sp.hasBrowser = true; if (ts.browser.is_boolean()) sp.browser = ts.browser.get<bool>(); }
    if (ts.kind == "claude" && js::get(arg(0), "remoteControl").is_boolean()) { sp.hasRemote = true; sp.remote = js::get(arg(0), "remoteControl").get<bool>(); }   // "with / without remote control" (2026-12-17)
    reply(c, rid, spawnTile(paneSized(sp, arg(0)), nullptr));
  } else if (fn == "closeTile") { closeTile(idArg(0), [later] { later(nullptr); });
  } else if (fn == "restartTile") { restartTile(idArg(0)); reply(c, rid, nullptr);
  } else if (fn == "bringHere") { bringHere(idArg(0), [later](bool ok) { later(ok); });
  } else if (fn == "refreshTile") { refreshTile(idArg(0), arg(1), [later] { later(nullptr); });
  } else if (fn == "pauseTile") { std::string why; if (pauseTile(idArg(0), js::truthy(js::get(arg(1), "untilRestart")), why, js::str(js::get(arg(1), "kind")))) reply(c, rid, true); else fail(c, rid, why);
  } else if (fn == "resumeTile") { std::string why; if (resumeTile(idArg(0), why, js::str(js::get(arg(1), "kind")))) reply(c, rid, true); else fail(c, rid, why);
  } else if (fn == "pauseAll") { reply(c, rid, pauseAll(js::truthy(js::get(arg(0), "untilRestart")), js::str(js::get(arg(0), "kind"))));
  } else if (fn == "resumeAll") { reply(c, rid, resumeAll(js::str(js::get(arg(0), "kind")), js::truthy(js::get(arg(0), "all"))));
  } else if (fn == "makeAuditor") { std::string why; const json r = makeAuditor(idArg(0), arg(1), arg(2), why); if (why.empty()) reply(c, rid, r); else fail(c, rid, why);
  } else if (fn == "unmakeAuditor") { std::string why; if (unmakeAuditor(idArg(0), why)) reply(c, rid, true); else fail(c, rid, why);
  } else if (fn == "setAuditorChild") { std::string why; const json r = setAuditorChild(idArg(0), idArg(1), why); if (why.empty()) reply(c, rid, r); else fail(c, rid, why);
  } else if (fn == "unchildTile") { std::string why; if (unchildTile(idArg(0), why)) reply(c, rid, true); else fail(c, rid, why);
  } else if (fn == "auditorSend") { std::string why; if (auditorSend(idArg(0), why)) reply(c, rid, true); else fail(c, rid, why);
  } else if (fn == "auditorDrop") { std::string why; if (auditorDrop(idArg(0), why)) reply(c, rid, true); else fail(c, rid, why);
  } else if (fn == "boardPost") { reply(c, rid, boardPost(js::str(arg(0)), arg(1).is_string() ? js::str(arg(1)) : std::string(), arg(2) == json(true)));   // the person's own line, or reply, on the board
  } else if (fn == "connectTiles") { std::string why; const json r = connectTiles(idArg(0), idArg(1), arg(2).is_string() ? arg(2) : json(""), "user", why); if (why.empty()) reply(c, rid, r); else fail(c, rid, why);
  } else if (fn == "disconnectLink") { std::string why; if (disconnectLink(js::truthy(arg(0)) ? js::toString(arg(0)) : std::string(), "user", std::string(), why)) reply(c, rid, true); else fail(c, rid, why);
  } else if (fn == "sleepTile") { sleepTile(idArg(0), "asked", [later](bool ok) { later(ok); });
  } else if (fn == "wakeTile") { reply(c, rid, wakeTile(idArg(0), "asked"));
  } else if (fn == "renameTile") { renameTile(idArg(0), arg(1)); reply(c, rid, nullptr);
  } else if (fn == "pin") { reply(c, rid, setPinned(idArg(0), js::truthy(arg(1))));
  } else if (fn == "setTileModel") { std::string why; const json r = setTileModel(idArg(0), arg(1), why); if (why.empty()) reply(c, rid, r); else fail(c, rid, why);
  } else if (fn == "reorder") { reorderPinned(arg(0)); reply(c, rid, nullptr);
  } else if (fn == "setGroup") { setTileGroup(idArg(0), arg(1)); reply(c, rid, nullptr);
  } else if (fn == "setGroups") { reply(c, rid, remote ? setGroupsFromRemote(arg(0)) : setGroups(arg(0)));
  } else if (fn == "pasteImage") {
    // a picture pasted on a remote (main.js savePastedImage): saved here, its path answered for the remote to paste
    std::string err; const std::string file = savePastedImage(idArg(0), arg(1), arg(2), err);
    if (file.empty()) fail(c, rid, err); else reply(c, rid, file);
  } else if (fn == "codexAnswer") { std::string why; const json r = codexAnswer(c, idArg(0), arg(1), why); if (why.empty()) reply(c, rid, r); else fail(c, rid, why);   // an option of a Codex tile's question, as typing (deck_keys.cpp)
  } else if (fn == "userInput") { noteDriver(idArg(0), remote ? (opt.driverClaim && c.desk ? "remote" : "phone") : "desktop", kindOf(c)); reply(c, rid, nullptr);
  } else if (fn == "input") {
    const std::string d = arg(1).is_string() ? arg(1).get<std::string>() : (arg(1).is_null() ? std::string() : js::toString(arg(1)));
    if (remote) { noteKeys(idArg(0), d, c.desk ? "remote" : "phone"); writeTile(idArg(0), d); } else windowInput(c, idArg(0), d);
    reply(c, rid, nullptr);
  } else if (fn == "resize") {
    if (remote && !opt.driverClaim) {
      // remember what the remote is showing: the desktop view mirrors it while a remote has the tile
      // (with the claim nothing is remembered: the office mirrors the pty's own size, collectMeta)
      Tile* t = tileById(idArg(0));
      if (t && num(1) > 1 && num(2) > 1) t->s.phoneSize = std::make_pair((int)num(1), (int)num(2));
    }
    resizeTile(idArg(0), num(1), num(2), kindOf(c)); reply(c, rid, nullptr);
  } else if (fn == "nudge") { nudgeTile(idArg(0), num(1), num(2), kindOf(c)); reply(c, rid, nullptr);
  } else if (fn == "setOscTitle") {                             // tile:osc-title: a window read a title off the stream
    if (Tile* t = tileById(idArg(0))) t->s.oscTitle = js::truthy(arg(1)) ? std::optional<std::string>(js::toString(arg(1))) : std::nullopt;
    reply(c, rid, nullptr);
  // (main.js asks its renderer what a tile's screen shows - probeTrust, screen:probe - and a view built for it answers
  // here. The native deck asks no view: it keeps the tile's screen itself while the trust watch runs (trustscreen.hpp,
  // trustLook). An answer that comes anyway - from a page that serves both decks - is taken and dropped.)
  } else if (fn == "screenProbeReply") { reply(c, rid, nullptr);
  } else if (fn == "getSettings") {
    json out = getSettings(!remote || c.desk);
    if (remote) eraseOwnLists(out);                             // this computer's web pages and programs are shown to no remote
    reply(c, rid, out);
  } else if (fn == "saveSettings") {
    json s = arg(0).is_object() ? arg(0) : json::object();
    if (remote) { s.erase("phone"); eraseOwnLists(s); }         // a remote never changes the phone block, nor this computer's web pages and programs
    json out = applySettingsCall(s);
    if (remote) eraseOwnLists(out);
    reply(c, rid, out);
  } else if (fn == "setDriver") { applySettingsCall({ { "driver", arg(0) } }); reply(c, rid, js::get(settings, "driver"));   // old and new words (applySettingsCall)
  } else if (fn == "holdAdd") {
    // main.js holdAddDeclaring: a triggered prompt's trigger is created (off) when it is new
    const json spec = arg(1).is_object() ? arg(1) : json::object();
    json added = held->add(idArg(0), spec);
    if (spec.value("kind", std::string()) == "triggered" && spec.contains("trigger") && spec["trigger"].is_string()) {
      try { triggerDeclare(spec["trigger"].get<std::string>(), remote ? "remote" : "desk"); } catch (...) { /* the prompt stays */ }
    }
    reply(c, rid, added);
  } else if (fn == "holdRemove") {
    const std::string hid = idArg(0);
    if (deliveries.forgetLink(hid)) { logEvent("link", hid.substr(5) + ": a message on its way was forgotten by the person"); pushMeta(); reply(c, rid, true); }
    else reply(c, rid, held->remove(hid));
  } else if (fn == "triggersList") { reply(c, rid, triggersList());
  } else if (fn == "triggersView") { reply(c, rid, triggersView());   // Settings' list of triggers (0.9.17)
  } else if (fn == "triggerDeclare") { reply(c, rid, triggerDeclare(js::truthy(arg(0)) ? js::toString(arg(0)) : std::string(), remote ? "remote" : "desk"));
  } else if (fn == "triggerSet") { reply(c, rid, triggerSet(js::truthy(arg(0)) ? js::toString(arg(0)) : std::string(), js::truthy(arg(1)), remote ? "remote" : "desk"));
  } else if (fn == "triggerRemove") { reply(c, rid, triggerRemove(js::truthy(arg(0)) ? js::toString(arg(0)) : std::string()));
  } else if (fn == "restartWhenQuiet") { reply(c, rid, setQuiet(js::truthy(arg(0)), arg(1) == "update" ? "update" : "manual"));
  } else if (fn == "restartNow") { reply(c, rid, restartDeck(remote ? "asked, from a remote" : "asked"));
  } else if (fn == "updateLater") { dismissUpdate(); reply(c, rid, nullptr);
  } else if (fn == "externalSessions") { externalSessionsLater(later);
  } else if (fn == "pastSessions") { pastSessionsLater(later);
  } else if (fn == "adoptSession") { adoptSession(arg(0), later, laterErr);
  } else if (fn == "moveTile") { moveTile(idArg(0), idArg(1), arg(2), [later] { later(nullptr); }, laterErr);
  } else if (fn == "divergedChoice") { divergedChoice(idArg(0), idArg(1), [later] { later(nullptr); }, laterErr);
  } else if (fn == "moveAll") { moveAll(idArg(0), idArg(1), js::truthy(arg(2)), arg(3), later, laterErr);
  } else if (fn == "saveAccounts") { const json out = saveAccountRows(arg(0)); pushMeta(); reply(c, rid, out);
  } else if (fn == "deckSkills" || fn == "installDeckSkills") {
    // Settings > Providers > "Deck skills" (deck_skills.cpp): files of the accounts of this PC, so a screen with that panel only
    if (remote && !c.desk) throw std::runtime_error("not from the phone: the deck's skills are installed from its Settings on a desk");
    skillsCall(fn == "installDeckSkills", later);
  } else if (fn == "skillDraftRead" || fn == "skillDraftInstall" || fn == "skillDraftDiscard") {
    // a skill a session drafted (deck_skilldrafts.cpp): read and approved by a person at a screen with Settings
    if (remote && !c.desk) throw std::runtime_error("not from the phone: a skill draft is read and approved from the deck's Settings on a desk");
    draftCall(fn, arg(0), later);
  } else if (fn == "transcript") {
    // the conversation itself, straight off disk, paged, for reading (the phone's text view)
    Tile* t = tileById(idArg(0));
    if (!t || !t->s.sessionId || t->s.sessionId->empty()) throw std::runtime_error("no such session");
    const Account* a = acctById(t->s.account);
    const json opts = arg(1).is_object() ? arg(1) : json::object();
    // the whole file is read and every line parsed for each page: on the shell's Worker when it has one, the page answered
    // through the pump (release 39, 2026-12-17: 25 of the office deck's 86 stalls were this read and parse, in this call)
    if (sm.worker && a) { transcriptLater(a->dir, *t->s.sessionId, opts, later, laterErr); return; }
    const std::string file = a ? findTranscript(a->dir, *t->s.sessionId) : std::string();
    std::string text;
    if (file.empty() || !sm.files->read(file, text)) throw std::runtime_error("no transcript on disk for this session yet");
    reply(c, rid, transcriptPage(text, opts));
  // ---- ask pages (lib/asks.js): the same drafts and Done for a window, the phone's ask screen and a desk's ask pane
  } else if (fn == "askDraftGet") { reply(c, rid, asks ? asks->draft(idArg(0)) : json());
  } else if (fn == "askLogState") { reply(c, rid, asks ? asks->logState(idArg(0)) : json());
  } else if (fn == "askDraft") { if (asks && asks->guest()) throw std::runtime_error(kAskGuestReason); if (asks) asks->setDraft(idArg(0), arg(1)); reply(c, rid, true);
  } else if (fn == "askClear") { if (asks && asks->guest()) throw std::runtime_error(kAskGuestReason); if (asks) asks->clearDraft(idArg(0)); reply(c, rid, true);
  } else if (fn == "askDone") { reply(c, rid, doneAsk(idArg(0), arg(1)));
  } else if (fn == "askDismiss") { reply(c, rid, dismissAsk(idArg(0)));
  // ---- session launch pages (launchpages.hpp): a row's ask to copy or show, its tick, the page dismissed
  } else if (fn == "launchAsk") { reply(c, rid, launchAsk(js::str(arg(0)), js::str(arg(1))));
  } else if (fn == "launchSend") { reply(c, rid, launchSend(js::str(arg(0)), js::str(arg(1))));   // a send page's row: its text typed into the session it names
  } else if (fn == "launchApprove") { reply(c, rid, launchApprove(js::str(arg(0)), js::str(arg(1)), js::truthy(arg(2)), js::str(arg(3))));   // a send page's row, approved ahead (0.9.15)
  } else if (fn == "launchTick") { launchTick(js::str(arg(0)), js::str(arg(1)), js::truthy(arg(2))); reply(c, rid, true);
  } else if (fn == "publishedModels") { reply(c, rid, setPublishedModels(arg(0)));   // the shell's, with its update check (never a remote's: not in REMOTE_ACTIONS)
  // ---- a page whose button runs commands (runpage.hpp): this computer's own windows only, never in REMOTE_ACTIONS
  } else if (fn == "runShow") { reply(c, rid, runShow(js::str(arg(0))));
  } else if (fn == "runStart") { reply(c, rid, runStart(js::str(arg(0)), js::str(arg(1)), arg(2)));
  } else if (fn == "runStop") { runStop(js::str(arg(0))); reply(c, rid, true);
  } else if (fn == "launchDismiss") { launchDismiss(js::str(arg(0))); reply(c, rid, true);
  } else if (fn == "askOpenLink") { openAskLink(idArg(0)); reply(c, rid, true);        // ask:open-link (a window's; a browser desk opens links itself)
  // ---- the page viewer (lib/viewer.js)
  } else if (fn == "viewHtml") { reply(c, rid, viewHtml(arg(0)));
  } else if (fn == "sessionHtml") { reply(c, rid, sessionHtml(idArg(0)));
  // ---- a cloud session's page in the default browser. claude.ai links only: no page can open anything else through here.
  } else if (fn == "openExternal") {
    const std::string u = arg(0).is_null() ? std::string() : js::toString(arg(0));
    if (u.compare(0, 18, "https://claude.ai/") != 0) throw std::runtime_error("only claude.ai links open from here");
    reply(c, rid, sm.lifecycle ? json(sm.lifecycle->openExternal(u)) : json(false));
  } else if (fn == "refreshUsage") {
    if (!usage) throw std::runtime_error("not in the native local deck yet: refreshUsage");
    if (!usageLive()) throw std::runtime_error("the live usage bars are off (Settings: Live usage bars)");
    usage->pollAll(accountsFor("usage"), true, [this, later] { usageNote(); pushMeta(); later(nullptr); });
  } else throw std::runtime_error("not in the native local deck yet: " + fn);
}

void D::handle(ClientId cid, const json& m) {
  if (!m.is_object() || down) return;
  Client* cp = clientById(cid);
  if (!cp) return;
  Client& c = *cp;
  const std::string t = js::str(js::get(m, "t"));
  const std::string id = js::str(js::get(m, "id"));
  const bool windowLike = c.remote ? c.desk : true;          // carries several panes (attachedSet)
  // a remote's frame about a tile that never leaves this computer (deck_own.cpp): as if there were no such tile
  if (c.remote && (t == "attach" || t == "input" || t == "resize") && localOnlyId(id)) return;
  if (t == "call") {
    const json rid = js::get(m, "rid");
    const std::string fn = js::str(js::get(m, "fn"));
    { const std::string what = realChangeOf(fn); if (!what.empty()) noteReal(what); }   // a user action (onedeck.hpp realChange)
    try { call(c, rid, fn, js::get(m, "args")); }
    catch (const std::exception& e) { if (Client* again = clientById(cid)) fail(*again, rid, e.what()); }
  } else if (t == "attach") {
    // A desk (and a window) attaches to every pane it shows; a phone to one. Either way the attach carries the
    // replay: mode prefix + the window (`since`: only what was written since the pty last changed size).
    if (windowLike) {
      if (id.empty()) return;
      c.attachedSet.insert(id);                // before the tile is looked up: a tile still in the restore queue is carried once it starts
      Tile* tile = tileById(id); if (!tile) return;
      bool any = false;
      const std::string d = session::replayFor(tile->replay, tile->s.modes, js::truthy(js::get(m, "since")), &any);
      if (any) send(cid, { { "t", "data" }, { "id", id }, { "d", d }, { "replay", true } });
      return;
    }
    c.hasAttached = !id.empty(); c.attached = id;
    if (c.hasAttached) if (Tile* tile = tileById(id)) {
      bool any = false;
      const std::string d = session::replayFor(tile->replay, tile->s.modes, false, &any);
      if (any) send(cid, { { "t", "data" }, { "id", id }, { "d", d }, { "replay", true } });
    }
  } else if (t == "detach") {
    if (windowLike) { if (!id.empty()) c.attachedSet.erase(id); else c.attachedSet.clear(); }
    else { c.hasAttached = false; c.attached.clear(); }
  } else if (t == "input") {
    const json& dj = js::get(m, "d");
    const std::string d = dj.is_string() ? dj.get<std::string>() : (dj.is_null() ? std::string() : js::toString(dj));
    if (c.remote) { noteKeys(id, d, c.desk ? "remote" : "phone"); writeTile(id, d); } else windowInput(c, id, d);
  } else if (t == "resize") {
    const json& cj = js::get(m, "cols"); const json& rj = js::get(m, "rows");
    if (!cj.is_number() || !rj.is_number()) return;
    if (c.remote && !opt.driverClaim) { Tile* tile = tileById(id); if (tile && cj.get<double>() > 1 && rj.get<double>() > 1) tile->s.phoneSize = std::make_pair(cj.get<int>(), rj.get<int>()); }
    resizeTile(id, cj.get<double>(), rj.get<double>(), kindOf(c));
  } else if (t == "shown") {
    if (c.remote ? !c.desk : !c.inited) return;
    std::vector<std::string> ids;
    const json& list = js::get(m, "ids");
    if (list.is_array()) for (const json& x : list) if (x.is_string() && !(c.remote && localOnlyId(x.get<std::string>()))) ids.push_back(x.get<std::string>());
    const bool hidden = js::truthy(js::get(m, "hidden"));
    if (c.remote) { c.shownSet = std::set<std::string>(ids.begin(), ids.end()); c.hidden = hidden; }
    if (c.entry) entryShown(c.entry, ids, hidden);
  } else if (t == "layout") {
    if ((c.remote ? !c.desk : !c.inited) || !c.entry) return;
    const json before = layoutJson(c.entry->layout);
    const json asked = js::get(m, "layout").is_object() ? js::get(m, "layout") : json::object();
    takeLayout(c.entry, c.remote ? remoteLayout(asked) : asked);
    if (!c.remote && layoutJson(c.entry->layout) != before) noteReal("changed the layout");   // a remote desk's layout is not shared
  } else if (t == "leaving") {
    // a stepping walk has a session another window holds shown here, uncommitted: that window wears the mark
    if ((c.remote ? !c.desk : !c.inited) || !c.entry) return;
    // The remote-desk rule: among the deck's own windows only. A walk on a remote takes nothing from a window here, so there
    // is no pane here to mark as being left (an older page may still send it; it tells nobody), and a window's
    // walk marks nothing on a remote.
    if (!opt.remoteDeskIsAWindow && c.remote) return;
    for (Entry* other : (opt.remoteDeskIsAWindow ? allEntries() : winEntries())) if (other != c.entry && !(other->remote && localOnlyId(id))) sendToEntry(other, "layout:leaving", { { "id", js::get(m, "id") }, { "on", js::truthy(js::get(m, "on")) } });
  }
}

// ---------------------------------------------------------------- one deck at a time: the marker (onedeck.hpp)
// tiles with a session this deck runs or will run: running, starting, waking, asleep, or still queued for the restore
int D::liveSessionCount() const {
  int n = restorePending;
  for (const auto& t : tiles) {
    if (t->s.kind == "claude" && t->s.sessionId && !t->s.sessionId->empty() && (t->pty || t->s.asleep || t->s.waking)) n++;
    else if (agentKind(t->s.kind) && t->pty) n++;     // a Gemini tile that runs is a live session too (2026-12-09), and a Codex tile
  }
  return n;
}
// the marker as this deck is now, written (writeDeckMarker decides whether it may)
static void putDeckMarker(D& d, bool running) {
  const json& od = d.opt.oneDeck;
  const std::string dir = js::str(js::get(od, "sharedDir"));
  const double at = d.now();
  onedeck::Marker m;
  m.deck = "native"; m.running = running; m.pid = (double)d.sm.env->pid(); m.exe = js::str(js::get(od, "exe"));
  if (js::get(od, "args").is_array()) for (const json& a : js::get(od, "args")) if (a.is_string()) m.args.push_back(a.get<std::string>());
  m.stateDir = d.stateDir; m.startedAt = d.oneDeckStartedAt; m.heartbeatAt = isoTime(at); m.liveSessions = running ? d.liveSessionCount() : 0;
  d.sm.files->makeDirs(dir);
  if (!d.sm.files->writeAtomic(joinPath(dir, onedeck::MARKER), onedeck::markerJson(m).dump(2))) d.logEvent("onedeck", "the marker could not be written in " + dir);
}
// The heartbeat and the quit: only while no other live deck holds the marker (a deck that started later, beside this
// one while it had no sessions, is the active one). At start the deck has just passed the guard: putDeckMarker outright.
void D::writeDeckMarker(bool running) {
  if (!oneDeckOn) return;
  const std::string dir = js::str(js::get(opt.oneDeck, "sharedDir"));
  writeDeckMarkerWith(running, onedeck::readJson(*sm.files, joinPath(dir, onedeck::MARKER)));
}
// ...with the marker as it was read (`raw`: readJson's answer), by this thread or beside it
void D::writeDeckMarkerWith(bool running, const json& raw) {
  if (!oneDeckOn) return;
  const json cur = onedeck::parseMarker(raw);
  ProcessList* procs = sm.procs;
  const std::string curExe = js::str(js::get(cur, "exe"));
  if (!onedeck::mayWriteMarker(cur, "native", (double)sm.env->pid(), [procs, curExe](double pid) { return pid > 0 && procs && procs->alive(pid) ? curExe : std::string(); }, now())) return;
  putDeckMarker(*this, running);
}

// ---------------------------------------------------------------- the shared layout (onedeck.hpp Sharer)
json D::ownLayoutFiles() {
  return { { "tilesJson", tilesStore->read() }, { "held", onedeck::readJson(*sm.files, joinPath(stateDir, "held-prompts.json")) },
    { "triggers", onedeck::readJson(*sm.files, joinPath(stateDir, "triggers.json")) }, { "settings", onedeck::readJson(*sm.files, settingsFile()) } };
}
// The heartbeat (every 30 s): the marker read beside the main thread, then decided and written here; the shared layout
// likewise (publishShared). Release 39 on a busy disk, 2026-12-17: four of 86 stalls were these reads (the shared layout,
// tiles.json, held-prompts.json) and two more lines of longer ones (settings.json). The WRITES stay on this thread: the
// order of writes to one file, and the last state on disk at a clean quit, are kept by the one thread that writes.
void D::heartbeatTick() {
  if (oneDeckOn && !oneDeckStopped && !markerLookOut) {
    const std::string file = joinPath(js::str(js::get(opt.oneDeck, "sharedDir")), onedeck::MARKER);
    const std::shared_ptr<json> raw = std::make_shared<json>();
    Files* files = sm.files;
    const double asked = now();
    markerLookOut = liveQuick && lookBeside([files, file, raw] { *raw = onedeck::readJson(*files, file); },
      [this, raw, asked](bool ran) { markerLookOut = false; slowLookSaid("the deck marker", asked); if (ran && !down && !oneDeckStopped) writeDeckMarkerWith(true, *raw); });
    if (!markerLookOut) writeDeckMarker(true);
  }
  publishShared();
}
// The shared layout follows this deck's own files (after every saveState and saveSettings, and at the heartbeat): they and
// the shared file are read beside the main thread, the decision and any write are made here. One read out at a time; a
// publish asked while one is out runs again after it, so the last state is the one published. At the quit (quitting),
// and without a quick worker, in place, as before.
void D::publishShared() {
  if (!sharer || down) return;
  if (quitting || !liveQuick) { sharer->publish(); return; }
  if (publishOut) { publishAgain = true; return; }
  struct Read { json shared, own; };
  const std::shared_ptr<Read> r = std::make_shared<Read>();
  Files* files = sm.files;
  const std::string sharedFile = sharer->file(), held = joinPath(stateDir, "held-prompts.json"), triggers = joinPath(stateDir, "triggers.json"), settingsPath = settingsFile();
  const std::shared_ptr<const StateFile> tilesFile = std::make_shared<const StateFile>(*tilesStore);   // a copy: its read() touches only Files
  const double asked = now();
  publishOut = lookBeside([r, files, sharedFile, held, triggers, settingsPath, tilesFile] {
      r->shared = onedeck::readJson(*files, sharedFile);
      r->own = { { "tilesJson", tilesFile->read() }, { "held", onedeck::readJson(*files, held) }, { "triggers", onedeck::readJson(*files, triggers) }, { "settings", onedeck::readJson(*files, settingsPath) } };
    },
    [this, r, asked](bool ran) {
      publishOut = false;
      slowLookSaid("the shared layout's files", asked);
      if (down || !sharer) return;
      if (ran) sharer->publishWith(r->shared, r->own);
      if (publishAgain) { publishAgain = false; publishShared(); }
    });
  if (!publishOut) sharer->publish();
}
// a user action: the next write counts it, soon (a change saved elsewhere - held prompts, triggers - is on disk first)
void D::noteReal(const std::string& what) {
  if (!sharer || down) return;
  sharer->noteReal(what);
  setTimer(300, [this] { publishShared(); });
}
std::string D::realChangeOf(const std::string& fn) {
  static const std::map<std::string, std::string> real = {
    { "newTile", "a new tile" }, { "closeTile", "closed a tile" }, { "moveTile", "moved a tile to another account" }, { "divergedChoice", "decided a refused account move" }, { "renameTile", "renamed a tile" },
    { "pin", "pinned a tile" }, { "setTileModel", "changed a tile's model or effort" }, { "reorder", "reordered the tiles" }, { "setGroup", "changed a tile's group" }, { "setGroups", "changed the groups" },
    { "saveSettings", "changed the settings" }, { "setDriver", "changed the settings" }, { "holdAdd", "a held prompt" }, { "codexAnswer", "a held prompt" }, { "holdRemove", "removed a held prompt" },
    { "triggerDeclare", "a trigger" }, { "triggerSet", "set a trigger" }, { "triggerRemove", "removed a trigger" },
    { "pauseTile", "paused a tile" }, { "resumeTile", "resumed a tile" }, { "pauseAll", "paused every session" }, { "resumeAll", "resumed every session" },
    { "makeAuditor", "made an auditor" }, { "unmakeAuditor", "unmade an auditor" }, { "setAuditorChild", "set an auditor's child" }, { "unchildTile", "ended an auditor's child" },
    { "connectTiles", "connected two sessions" }, { "disconnectLink", "closed a connection" }, { "boardPost", "wrote on the board" },
    { "adoptSession", "brought a session here" }, { "moveAll", "moved every session" }, { "bringHere", "brought a session here" }, { "openWindow", "opened a window" } };
  auto it = real.find(fn);
  return it == real.end() ? std::string() : it->second;
}

// ---------------------------------------------------------------- the same-session guard (onedeck.hpp holderOf)
// Who else holds this session right now: a live Claude process that is not one of this deck's, or the other deck's tile
// while that deck runs with sessions (its tiles.json: a tile there that is not asleep).
onedeck::Holder D::sessionHolder(const std::string& sessionId) {
  std::set<double> own = ownPids;
  for (const auto& t : tiles) { if (t->pid) own.insert((double)t->pid); if (t->claudePid) own.insert(t->claudePid); }
  std::vector<onedeck::Record> recs;
  const session::LiveMap live = readLive();
  for (const auto& kv : live.all()) recs.push_back({ kv.first, kv.second.alive, kv.second.pid.is_number() ? kv.second.pid.get<double>() : 0 });
  json otherTiles = json::array();
  if (opt.oneDeck.is_object()) {
    const json m = onedeck::parseMarker(onedeck::readJson(*sm.files, joinPath(js::str(js::get(opt.oneDeck, "sharedDir")), onedeck::MARKER)));
    ProcessList* procs = sm.procs; const std::string exe = js::str(js::get(m, "exe"));
    if (js::str(js::get(m, "deck")) == "electron" && js::get(m, "liveSessions").is_number() && js::get(m, "liveSessions").get<double>() > 0
        && onedeck::markerRunning(m, [procs, exe](double pid) { return pid > 0 && procs->alive(pid) ? exe : std::string(); }, now())) {
      const json j = onedeck::readJson(*sm.files, joinPath(js::str(js::get(m, "stateDir")), "tiles.json"));
      if (js::get(j, "tiles").is_array()) otherTiles = js::get(j, "tiles");
    }
  }
  return onedeck::holderOf(sessionId, recs, own, otherTiles);
}

// The last window closing (removeClient), or the deck ending with its windows still open (the Windows shell's last
// window, a quit with several open): the file gets every window open now AND every one closed in the 2 minutes before,
// each with its layout and bounds, in window order; a tile placed in more than one is kept in the window that closed
// last (main.js `closed`). Only when that is more than one window: one is what the file already says.
void D::keepWindowsAtQuit() {
  static constexpr double QUIT_SEQUENCE_MS = 2 * 60000.0;
  const double t = now();
  std::vector<ClosedWin> kept;
  for (const ClosedWin& c : closedWins) if (t - c.at <= QUIT_SEQUENCE_MS) kept.push_back(c);
  for (Entry* e : winEntries()) kept.push_back({ e->index, e->bounds, e->layout, t });
  if (kept.size() < 2) return;
  std::vector<size_t> newestFirst(kept.size());
  for (size_t i = 0; i < kept.size(); i++) newestFirst[i] = i;
  std::stable_sort(newestFirst.begin(), newestFirst.end(), [&](size_t a, size_t b) { return kept[a].at > kept[b].at; });
  std::set<std::string> placed;
  for (size_t i : newestFirst) {
    layout::LayoutMap l;
    for (const auto& kv : kept[i].layout) if (placed.insert(kv.first).second) l.push_back(kv);
    kept[i].layout = l;
  }
  std::stable_sort(kept.begin(), kept.end(), [](const ClosedWin& a, const ClosedWin& b) { return a.index < b.index; });
  json ws = json::array();
  for (const ClosedWin& c : kept) ws.push_back({ { "bounds", c.bounds }, { "layout", layoutJson(c.layout) } });
  saveState({ { "windows", ws } });
  logEvent("windows", "the quit keeps " + std::to_string(ws.size()) + " windows' layouts");
}

void D::shutdown() {
  if (down) return;
  quitting = true;                            // from here the shared layout is published in place (publishShared)
  if (started && !restarting && !winEntries().empty()) keepWindowsAtQuit();   // before `down`: the shared file follows
  // a publish whose files were still being read beside the main thread: in place now, so the last state is the one shared
  if (sharer && (publishOut || publishAgain)) { publishAgain = false; sharer->publish(); }
  boardQuit();                                // the board's lines and record that are not on the disk yet (deck_board.cpp)
  down = true;
  *agyAlive = false;                          // a quota poll answering after this is dropped
  *tailAlive = false;                         // ...and a transcript read
  if (oneDeckOn && !oneDeckStopped) { oneDeckStopped = true; writeDeckMarker(false); }   // active.json: running:false (never deleted)
  if (started) sm.files->remove(joinPath(stateDir, "running.json"));     // markRunning(false): this is a quit, not a crash
  if (started) sm.files->remove(joinPath(stateDir, "restart-blockers.json"));   // (blockersFileTick: no file = no deck running)
  // main.js window-all-closed: no desk is opened by a deck on its way out; the skill opens its browser window
  // again once the deck is gone (deck.json removed, when it is ours); then the watchdog, then killAll
  tileModelInbox.reset();
  linksInbox.reset();
  deskInbox.reset();
  if (asks) { asks->flushDrafts(); asks->removeDeckFile(); }
  if (started) armExitWatchdog();
  timers.clear(); spawnQueue.clear();
  for (auto& t : tiles) if (t->pty) t->pty->kill();            // killAll
  for (auto& x : dying) if (x.pty) x.pty->kill();
  for (auto& t : tiles) t->pty.reset();                        // a shell's Pty joins here: nothing of ours is running after this
  dying.clear();
}

// ---------------------------------------------------------------- the public face
Deck::Deck(DeckOptions options, Seams seams, Sink sink) : d(new Impl) {
  d->opt = std::move(options); d->sm = seams; d->sink = std::move(sink);
  d->home = d->opt.home; d->stateDir = d->opt.stateDir; d->aliasFile = d->opt.aliasFile;
  d->defaults = defaultSettings(d->home, d->opt.cwdOverride);
  d->settings = d->defaults;
  d->tilesStore.reset(new StateFile(*d->sm.files, *d->sm.clock, joinPath(d->stateDir, "tiles.json"),
    [](const json& v) { const json& t = js::get(v, "tiles"); return t.is_array() ? t.size() : (size_t)0; }, json{ { "tiles", json::array() } }));
}
Deck::~Deck() { shutdown(); }

void Deck::start() {
  if (d->started) return;
  d->sm.files->makeDirs(d->stateDir);
  d->loadAccounts();
  d->loadSettings();
  d->initModels();                             // the deck's own Claude model list, before any tile is restored (its pin is checked against it)
  // The four programs (deck_programs.cpp), after the settings: a path typed in Settings > Providers is looked at first.
  // agy (agy.hpp): found once here (a stat a place: its install, then the PATH), and looked for again when Settings
  // opens (agyRecheck). "" = no button, no palette entry, no settings section, no poller: the deck as it was before
  // agy tiles. codex (codex.hpp) and grok (grok.hpp): the same. Claude: only when the shell asked (opt.claudeLookup).
  d->agyExePath = d->lookFor("agy").path;
  d->codexExePath = d->lookFor("codex").path;
  d->grokExePath = d->lookFor("grok").path;
  if (d->opt.claudeLookup) { d->claudeExePath = d->lookFor("claude").path; if (d->claudeExePath.empty()) d->logEvent("claude", "Claude Code is not on this computer: no Claude squares (looked again every minute)"); d->loadAccounts(); }
  d->explicitAccounts();                      // (before any tile is restored: their accounts are rows now)
  d->refreshAccounts();
  d->promptsStart();                           // the prompts' reference copies, and the user's own files (prompts.hpp)
  d->initMore();                               // triggers and held prompts exist before the first meta
  d->initParity();                             // the ask feed (it needs the held prompts) and the cloud poller
  d->claudeWatch();                            // every minute while Claude is missing (deck_programs.cpp)
  d->startPresence();                          // deck-state.json, before any tile is spawned: their environment names it
  d->started = true;
  d->deckStartedAt = d->now();                 // RESUME's {restartedAt}
  // running.json: present while the deck runs, removed on a normal quit — a supervisor outside the deck
  // relaunches it when the file is there and no deck process is (main.js markRunning)
  d->sm.files->write(joinPath(d->stateDir, "running.json"), json{ { "pid", d->sm.env->pid() }, { "at", isoTime(d->now()) } }.dump());
  d->restore();
  // the marker (onedeck.hpp), with the sessions queued above counted as live; its heartbeat every 30 s
  if (d->opt.oneDeck.is_object() && !js::str(js::get(d->opt.oneDeck, "sharedDir")).empty()) {
    d->oneDeckOn = true; d->oneDeckStartedAt = isoTime(d->now());
    putDeckMarker(*d, true);
    // the shared layout's writer; this deck's first write when it is the newest (the shell decided before start():
    // publishAtStart "write", or the start-up question's "kept this deck's own layout" as a real change)
    Impl* impl = d.get();
    d->sharer.reset(new onedeck::Sharer(*d->sm.files, "native", d->stateDir, js::str(js::get(d->opt.oneDeck, "sharedDir")),
      [impl] { return impl->ownLayoutFiles(); }, [impl] { return impl->now(); }, [impl](const std::string& l) { impl->logEvent("onedeck", l.compare(0, 10, "[onedeck] ") == 0 ? l.substr(10) : l); }));
    const std::string pub = js::str(js::get(d->opt.oneDeck, "publishAtStart"));
    if (pub == "write") d->sharer->publish(true);
    else if (!pub.empty()) { d->sharer->noteReal(pub); d->sharer->publish(true); }
    d->setTimer(onedeck::HEARTBEAT_MS, [this] { d->heartbeatTick(); }, onedeck::HEARTBEAT_MS);
  }
  d->startTileModelInbox();
  d->initBoard();                              // before the links' inbox: a request for the board comes in through it
  d->startLinksInbox();
  d->startDeskInbox();                         // after the windows exist: a desk is placed in one
  d->skillsStart();                            // an installed deck's own skills, brought to this version (deck_skills.cpp)
  d->draftsStart();                            // the skill drafts a session left for the person (deck_skilldrafts.cpp)
  if (d->sm.phone) d->sm.phone->sync(js::get(d->settings, "phone"));      // syncPhone()
  d->setTimer(META_INTERVAL_MS, [this] { d->pushMeta(); }, META_INTERVAL_MS);
  d->setTimer(1000, [this] { d->sizeHealTick(); }, 1000);   // a pty off its pane's size is put back (and said)
  d->setTimer(ACCOUNT_REFRESH_MS, [this] { d->refreshAccountsTick(); }, ACCOUNT_REFRESH_MS);
  // the hello, to the windows the shell already made
  const json hello = { { "t", "init" }, { "meta", d->collectMeta() }, { "home", d->home }, { "platform", d->publicPlatform() }, { "build", nullptr }, { "assets", "" } };
  d->toWindows(hello);
}

ClientId Deck::addWindow(const json& bounds) {
  std::unique_ptr<Entry> e(new Entry());
  e->index = d->nextWindowIndex++;
  e->bounds = bounds;
  if (d->started && !d->down && d->hadWindow && d->winEntries().empty()) {
    // main.js `activate` (the Mac: every window was closed, the deck lives on, the Dock icon is clicked): the new
    // window is the state file's first entry as it is now — what the last window to close looked like.
    const json st = d->tilesStore->read();
    const json& ws = js::get(st, "windows");
    const json first = (ws.is_array() && !ws.empty() && js::truthy(ws[0])) ? ws[0] : json{ { "bounds", js::get(st, "bounds") }, { "layout", js::get(st, "layout") } };
    if (js::truthy(js::get(first, "bounds"))) e->bounds = js::get(first, "bounds");
    e->layout = d->cleanLayout(js::get(first, "layout"));
  } else if (d->started && d->savedTaken < d->savedWindows.size()) {
    const json& sw = d->savedWindows[d->savedTaken++];
    if (js::truthy(js::get(sw, "bounds"))) e->bounds = js::get(sw, "bounds");
    e->layout = d->cleanLayout(js::get(sw, "layout"));
  }
  d->hadWindow = true;
  std::unique_ptr<Client> c(new Client());
  c->id = d->nextClient++; c->entry = e.get(); e->client = c->id;
  const ClientId id = c->id;
  d->entries.push_back(std::move(e));
  d->clients.push_back(std::move(c));
  if (d->started && !d->down)
    d->send(id, { { "t", "init" }, { "meta", d->collectMeta() }, { "home", d->home }, { "platform", d->publicPlatform() }, { "build", nullptr }, { "assets", "" } });
  return id;
}
ClientId Deck::nextClientId() const { return d->nextClient; }
ClientId Deck::openWindow(const std::string& tileId, const json& bounds) {
  if (!d->tileById(tileId)) return 0;
  std::unique_ptr<Entry> e(new Entry());
  e->index = d->nextWindowIndex++; e->bounds = bounds;
  d->hadWindow = true;
  std::unique_ptr<Client> c(new Client());
  c->id = d->nextClient++; c->entry = e.get(); e->client = c->id;
  const ClientId id = c->id; Entry* raw = e.get();
  d->entries.push_back(std::move(e));
  d->clients.push_back(std::move(c));
  layout::LayoutMap l; l.emplace_back(tileId, layout::fullSet(d->grid()));
  d->takeLayoutMap(raw, l);                    // evicts the tile from wherever it was, persists, publishes
  if (!d->down) d->send(id, { { "t", "init" }, { "meta", d->collectMeta() }, { "home", d->home }, { "platform", d->publicPlatform() }, { "build", nullptr }, { "assets", "" } });
  return id;
}
void Deck::windowState(ClientId window, bool visible, bool focused) {
  Client* c = d->clientById(window); if (!c || c->remote || !c->entry) return;
  const bool was = c->entry->visible;
  c->entry->visible = visible; c->entry->focused = focused;
  if (visible && !was) { for (const std::string& id : c->entry->shown) { Tile* t = d->tileById(id); if (t && t->s.asleep) d->wakeTile(id, "on screen"); } }
  if (visible != was) d->pushMeta();
}
void Deck::windowBounds(ClientId window, const json& bounds) {
  Client* c = d->clientById(window); if (!c || c->remote || !c->entry) return;
  c->entry->bounds = bounds;
  d->saveWindows();
}
void Deck::windowKey(ClientId window) { Client* c = d->clientById(window); if (c && !c->remote && !d->down) d->sawInput("office"); }
ClientId Deck::addRemote(bool viaDesk) {
  std::unique_ptr<Client> c(new Client());
  c->id = d->nextClient++; c->remote = true; c->viaDesk = viaDesk;
  const ClientId id = c->id;
  d->clients.push_back(std::move(c));
  // lib/phone.js onSocket: the hello carries a whole meta, so the tick right after it need not repeat it
  const json ex = d->extras();
  // (a desk may need the board: its page is given the whole of it; a phone is not)
  const json whole = d->forRemotes(d->collectMeta());
  const json meta = viaDesk ? remoteMeta(whole, false) : phoneMeta(whole);
  json hello = { { "t", "init" }, { "home", d->home }, { "meta", meta }, { "platform", d->publicPlatform() } };
  for (auto it = ex.begin(); it != ex.end(); ++it) hello[it.key()] = it.value();
  if (d->send(id, hello)) if (Client* again = d->clientById(id)) { again->hasMetaKey = true; again->metaKey = metaKey(meta, js::get(ex, "assets"), js::get(ex, "build")); again->metaAt = d->now(); }
  return id;
}
void Deck::removeClient(ClientId client) {
  Client* c = d->clientById(client); if (!c) return;
  const bool remote = c->remote;
  if (remote) d->deskGone(*c);
  else if (c->entry) {
    Entry* e = c->entry;
    const std::vector<Entry*> open = d->winEntries();
    const bool last = open.size() == 1 && open[0] == e;
    // Closing ONE window of several drops it from the file, but it is remembered for a moment: the usual way to quit is
    // to close the windows one by one, and the last one closing would otherwise leave only ITS layout in the file
    // (main.js `closed`, 11bf1ab). A restart closes them all and has saved them already.
    if (!d->restarting && !last && !e->remote) d->closedWins.push_back({ e->index, e->bounds, e->layout, d->now() });
    if (!d->restarting && last) d->keepWindowsAtQuit();
    d->removeEntry(e);
    if (!d->winEntries().empty() && !d->restarting) d->saveWindows();
  }
  d->clients.erase(std::remove_if(d->clients.begin(), d->clients.end(), [&](const std::unique_ptr<Client>& x) { return x->id == client; }), d->clients.end());
  if (!remote) d->pushMeta();
}
int Deck::windowIndex(ClientId client) const { Client* c = d->clientById(client); return c && c->entry ? c->entry->index : -1; }
json Deck::savedWindows() const { return d->savedWindows; }

void Deck::handle(ClientId client, const json& frame) { d->handle(client, frame); }
void Deck::onPtyData(uint64_t token, const char* bytes, size_t n) {
  if (d->down) return;
  Tile* t = d->tileByGen(token);
  if (!t) return;                                              // `if (tile.pty !== p) return`
  const std::string s = t->decoder.write(bytes, n);
  if (s.empty()) return;
  t->replay.push(s);
  t->s.modes.track(s);
  const std::string id = t->s.id;
  const json frame = { { "t", "data" }, { "id", id }, { "d", s } };
  const bool local = d->localOnly(*t);                         // (a program tile that never leaves this computer: its windows only)
  for (size_t i = 0; i < d->clients.size(); i++) {
    Client* c = d->clients[i].get();
    if (local && c->remote) continue;
    if (c->attachedSet.count(id) || (c->remote && c->hasAttached && c->attached == id)) d->send(c->id, frame);
  }
  if (Tile* again = d->tileByGen(token)) d->watchStartup(*again, token, s);
  if (Tile* again = d->tileByGen(token)) if (again->s.kind == "agy") d->agyWatch(*again, s);   // its permission prompt: waiting for its person
  if (Tile* again = d->tileByGen(token)) if (again->s.kind == "codex") d->codexWatch(*again, s);   // its setup screen
  if (Tile* again = d->tileByGen(token)) if (again->s.kind == "grok") d->grokWatch(*again, s);     // its first-run screens, its window title
  if (Tile* again = d->tileByGen(token)) if (again->s.kind == "program") d->programWatch(*again, s);   // its title and its bell, also while no window shows it
}
void Deck::onPtyExit(uint64_t token, uint32_t exitCode) {
  if (d->down) return;
  Tile* t = d->tileByGen(token);
  if (t) {
    d->dying.push_back({ std::move(t->pty), token, true, nullptr });
    t->s.running = false; t->s.exited = true; t->s.exitCode = (int)(int32_t)exitCode;
    // main.js onExit: a move that failed at once (userswitch refused) - the tile goes back to the account its session is in
    const std::optional<std::string> mvFrom = t->movePendingFrom; const double mvAt = t->movePendingAt;
    const std::string mvTo = t->movePendingTo;
    t->movePendingFrom.reset(); t->movePendingAt = 0; t->movePendingTo.clear();
    bool recovered = false;
    if (mvFrom && *t->s.exitCode != 0 && d->now() - mvAt < 120000 && !accountById(d->accounts, *mvFrom)) {
      // (away from an account that is not in Settings: the tile is on it again, as it was, and says so)
      t->s.account = mvFrom; t->accountGone = true; d->saveState();
    } else if (mvFrom && *t->s.exitCode != 0 && d->now() - mvAt < 120000 && accountById(d->accounts, *mvFrom)) {
      t->s.account = mvFrom; d->saveState();
      // never a dead tile (2026-11-27): the refused move's session is whole on the source account; the tile starts
      // it again there, and a DIVERGED refusal also shows both copies in a strip
      try { d->recoverRefusedMove(*t, *mvFrom, mvTo, t->replay.all()); recovered = true; } catch (const std::exception& e) { d->logEvent("move", std::string("recovery failed: ") + e.what()); }
    }
    if (t->s.kind == "agy" && *t->s.exitCode != 0) d->agyShowStderr(*t);   // an agy that ended with an error says why (its stderr is in a file)
    d->runEnded(*t, *t->s.exitCode);                          // a page's commands are done, or one failed (deck_run.cpp)
    if (t->s.kind == "program") d->programEnded(*t);          // said in the tile, with Enter to start it again: no exit frame
    else if (!recovered) d->toAll({ { "t", "exit" }, { "id", t->s.id }, { "exitCode", *t->s.exitCode } });
    if (t->s.kind == "cloud") d->cloudCreated(*t);            // `claude --cloud "<task>"` has exited: did it make a session?
    if (t->s.kind == "agy") d->syncAgyUsage();               // the last running Gemini tile: its quota poller stops
    d->pushMeta();
  } else d->finishKill(token);                                 // a process the deck was ending: whoever waited continues
  d->reapDying();
}
void Deck::tick() { if (d->down) return; d->runTimers(); d->reapDying(); d->liveTick(); }
int Deck::nextDueMs() const {
  double best = 2000; const double at = d->now();
  for (const auto& t : d->timers) best = std::min(best, t.due - at);
  return (int)std::max(0.0, best);
}
void Deck::shutdown() { d->shutdown(); }

int Deck::remoteCount() const { int n = 0; for (const auto& c : d->clients) if (c->remote) n++; return n; }
int Deck::deskCount() const { int n = 0; for (const auto& c : d->clients) if (c->remote && c->desk) n++; return n; }
const json& Deck::settings() const { return d->settings; }
json Deck::collectMeta() { return d->collectMeta(); }
ClaudeLaunch Deck::lastClaudeLaunch(const std::string& tileId) const { Tile* t = d->tileById(tileId); return t ? t->lastLaunch : ClaudeLaunch(); }
std::vector<uint32_t> Deck::livePids() const {
  std::vector<uint32_t> out;
  for (const auto& t : d->tiles) if (t->pty) for (uint32_t p : t->pty->processTree()) out.push_back(p);
  for (const auto& x : d->dying) if (x.pty) for (uint32_t p : x.pty->processTree()) out.push_back(p);
  return out;
}
// what a quit stops, by what happens to it at the next start: first = the tiles that come back (Claude, Gemini, Codex; a
// terminal only with persistShells), second = the terminals that do not. Tiles, not processes: a shell with vim in it is one.
std::pair<int, int> Deck::liveTiles() const {
  std::pair<int, int> n{ 0, 0 };
  for (const auto& t : d->tiles) if (t->pty) (t->s.kind != "shell" || d->opt.persistShells ? n.first : n.second)++;
  return n;
}
std::pair<int, int> Deck::ptySize(const std::string& tileId) const { Tile* t = d->tileById(tileId); return t && t->pty ? std::make_pair(t->pty->cols(), t->pty->rows()) : std::make_pair(0, 0); }
const std::string& Deck::stateDir() const { return d->stateDir; }
bool Deck::restoring() const { return d->restoring(d->now()); }

// main.js saveUpload: kept under the deck's data folder, dated, the name made safe; a cap on the folder
std::string Deck::saveUpload(const std::string& name, const std::string& bytes) {
  const std::string dir = joinPath(d->stateDir, "uploads");
  d->sm.files->makeDirs(dir);
  // String(name).replace(/[^\w.\-]+/g, '_').replace(/^_+|_+$/g, '').slice(0, 80) || 'file'
  std::string safe; bool run = false;
  for (unsigned char ch : name) { const bool ok = js::isWordChar(ch) || ch == '.' || ch == '-'; if (ok) { safe += (char)ch; run = false; } else if (!run) { safe += '_'; run = true; } }
  while (!safe.empty() && safe.front() == '_') safe.erase(0, 1);
  while (!safe.empty() && safe.back() == '_') safe.pop_back();
  if (safe.size() > 80) safe.resize(80);
  if (safe.empty()) safe = "file";
  // new Date().toISOString() -> 20261118-031502
  const std::string iso = isoTime(d->now());
  std::string stamp;
  for (char ch : iso.substr(0, 19)) { if (ch == '-' || ch == ':') continue; stamp += ch == 'T' ? '-' : ch; }
  const std::string p = joinPath(dir, stamp + "-" + safe);
  if (!d->sm.files->write(p, bytes)) throw std::runtime_error("could not save the file");
  // the newest 200 stay, and nothing older than 30 days
  std::vector<std::string> names;
  for (const std::string& n : d->sm.files->list(dir)) {
    bool dated = n.size() > 16 && n[8] == '-' && n[15] == '-';
    for (size_t k : { 0, 1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14 }) if (dated && !(n[k] >= '0' && n[k] <= '9')) dated = false;
    if (dated) names.push_back(n);
  }
  std::sort(names.begin(), names.end());
  const double cutoff = d->now() - 30 * 86400000.0;
  for (size_t i = 0; i < names.size(); i++) {
    const std::string f = joinPath(dir, names[i]);
    const bool old = (names.size() > 200 && i < names.size() - 200) || d->sm.files->stat(f).mtimeMs < cutoff;
    if (old && f != p) d->sm.files->remove(f);
  }
  return p;
}

}}  // namespace deck::core
