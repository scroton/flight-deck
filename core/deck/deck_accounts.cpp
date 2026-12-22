// core/deck/deck_accounts.cpp - Codex and Grok accounts on Deck::Impl (2026-12-17; docs/PROVIDERS.md "Codex and Grok
// accounts"). 2026-12-17 (release 41, "any AI"): a person can have two Codex logins or two Grok logins, as they can
// two Claude or two Gemini accounts. An account is a folder the program is told by ONE variable - CODEX_HOME for Codex
// (`codex --help`: "-p Layer $CODEX_HOME/<name>.config.toml"), GROK_HOME for Grok (its guide, 05-configuration: "Override
// config directory (default: ~/.grok)"); its sign-in, its configuration and its sessions are in that folder.
//
// The rows are settings.codexAccounts / settings.grokAccounts, [{ id, label, home }] (providers.hpp agentAccounts): home
// "" = the program's own default folder, the environment as the deck has it. No row is the main one: the one every
// earlier deck had becomes the first row at the first start of this one (agentAccountsFirstStart), under the provider's
// own id, and is a row like the others - reordered, relabelled, removed.
#include "deck_impl.hpp"
#include "agentlists.hpp"

namespace deck { namespace core {

using D = Deck::Impl;

json D::agentAccounts(const std::string& provider) const { return providers::agentAccounts(settings, provider); }

json D::agentStandard(const std::string& provider) const {
  for (const json& a : agentAccounts(provider)) if (js::str(a["home"]).empty()) return a;
  return json();
}

json D::agentAccountFor(const std::string& provider, const std::string& want) const {
  const json list = agentAccounts(provider);
  for (const json& a : list) if (a["id"] == want) return a;
  if (!want.empty()) return json();
  if (list.size() == 1) return list[0];
  return agentStandard(provider);
}

std::string D::agentLabel(const std::string& provider, const std::string& id) const {
  for (const json& a : agentAccounts(provider)) if (a["id"] == id) return js::str(a["label"]);
  return std::string();
}

json D::agentAccountsView(const std::string& provider) const {
  json out = json::array();
  for (const json& a : agentAccounts(provider)) out.push_back({ { "id", a["id"] }, { "label", a["label"] } });
  return out;
}

// The first start of a deck with Codex and Grok accounts: the list is made from what an earlier deck had - its one
// account in the program's standard place, its square's label (providers.hpp agentAccounts) - and kept from then on, so
// the row's id stays when its label changes. Nothing behaves differently on that day: the tiles of before name no
// account, and restore gives them this row's id (the same folder they always ran in).
bool D::agentAccountsFirstStart() {
  bool changed = false;
  for (const char* p : { "codex", "grok" }) {
    const std::string key = js::str(providers::byId(p)["account"]["stored"]);
    if (js::get(settings, key.c_str()).is_array()) continue;
    const json list = providers::agentAccounts(settings, p);
    settings[key] = list;
    changed = true;
    const std::string name = js::str(providers::byId(p)["name"]);
    logEvent("accounts", name + ": the account every earlier deck used is the account row \"" + js::str(list[0]["id"]) + "\" now (label " + js::str(list[0]["label"]) +
      ", its folder " + (std::string(p) == "codex" ? "CODEX_HOME as the deck has it, else ~/.codex" : "GROK_HOME as the deck has it, else ~/.grok") + ")");
  }
  // (in memory, as Gemini's first row: the file takes it at the next save of any setting - the ids are the providers' own
  // and the labels an earlier deck's, so the rows are the same at every start until then; the driver's word likewise)
  (void)changed;
  return false;
}

// the folder its session lives in: the one its last start was given (tiles.json keeps it, so a tile whose row is gone, or
// whose row's folder was changed in Settings since, is still read where it ran), else its row's
std::string D::agentOwnHome(const Tile& t) const {
  if (t.agentHomeKnown) return t.agentHome;
  const json row = agentAccountFor(t.s.kind, t.agentAccount);
  return row.is_null() ? std::string() : js::str(row["home"]);
}

bool D::restoreAgentAccount(Tile& b, const json& saved, SpawnSpec& sp) {
  const std::string k = b.s.kind, name = k == "codex" ? "Codex" : "Grok";
  if (js::get(saved, (k + "Account").c_str()).is_string()) b.agentAccount = js::get(saved, (k + "Account").c_str()).get<std::string>();
  if (js::get(saved, (k + "Home").c_str()).is_string()) { b.agentHome = js::get(saved, (k + "Home").c_str()).get<std::string>(); b.agentHomeKnown = true; }
  if (b.agentAccount.empty()) {
    // an earlier deck's tile: it ran in the program's default folder, so it is the row there (2026-12-08: every
    // tile stores an explicit account id), saved as soon as the restore is over
    b.agentHome.clear(); b.agentHomeKnown = true;
    const json st = agentStandard(k);
    if (!st.is_null()) {
      b.agentAccount = js::str(st["id"]);
      (k == "codex" ? codexUnsaved : grokUnsaved) = true;
      logEvent("accounts", "tile " + id8(b.s.id) + ": it named no " + name + " account (an earlier deck's one): now \"" + b.agentAccount + "\", the same folder");
    }
  }
  if (!b.agentAccount.empty() && !agentAccountFor(k, b.agentAccount).is_null()) { sp.agentAccount = b.agentAccount; return true; }
  // its account is not in Settings: the tile stays, not started, and says so. Never another account's.
  b.accountGone = true; b.s.exited = true; b.s.cwd = sp.cwd ? *sp.cwd : home; b.s.startedAt = b.createdAt; b.s.lastStoppedAt = b.createdAt;
  logEvent("accounts", "tile " + id8(b.s.id) + ": its " + name + " account \"" + b.agentAccount + "\" is not in Settings > Accounts: kept, not started");
  return false;
}

std::string D::codexHomeFor(const std::string& own) const { return own.empty() ? codex::homeDir(*sm.env, home) : own; }
// (the account in the default folder keeps CLAUDE_DECK_CODEX_SESSIONS, a test's folder, as before)
std::string D::codexSessionsFor(const std::string& own) const { return own.empty() ? codex::sessionsDir(*sm.env, home) : joinPath(own, "sessions"); }
std::string D::codexIndexFor(const std::string& own) const { return joinPath(dirName(codexSessionsFor(own)), "session_index.jsonl"); }
std::string D::grokHomeFor(const std::string& own) const { return own.empty() ? grok::homeDir(*sm.env, home) : own; }

std::string D::grokFenceFor(const std::string& own, const std::string& cwd) const { return grok::fence(*sm.env, home, cwd, *sm.files, own); }

// Who is signed in on a Gemini, Codex or Grok row of Settings > Accounts (2026-12-22): the email the program's own sign-in
// file names (providers::signInName), "signed in" when the file is there and names nobody the deck can read, "" when
// there is none. The file is read when Settings opens, its text is not kept, and nothing of it is logged or sent.
// own: the row's folder ("" = the program's own place).
std::string D::agentSignedIn(const std::string& provider, const std::string& own) const {
  std::string file;
  if (provider == "codex") file = joinPath(codexHomeFor(own), "auth.json");
  else if (provider == "grok") file = joinPath(grokHomeFor(own), "auth.json");
  else if (provider == "gemini") file = joinPath(joinPath(joinPath(own.empty() ? home : own, ".gemini"), "antigravity-cli"), "antigravity-oauth-token");
  else return std::string();
  std::string text;
  if (!sm.files->read(sm.env->resolvePath(file), text) || js::trim(text).empty()) return std::string();
  const std::string name = providers::signInName(text);
  return name.empty() ? std::string("signed in") : name;
}

// A session moved to another account brings its file along, and the last limits in that file are the OLD account's:
// a reading from before the tile came to its account (agentSince) is not this account's, so it is not shown for it.
// 2026-12-22: "why do they both incorrectly use the cm usage".
bool D::codexUsageIsOwn(const Tile& t) const {
  if (!t.codexHasView || !t.codexView.usage.is_object()) return false;
  const json& a = js::get(t.codexView.usage, "at");
  return !(t.agentSince > 0 && a.is_number() && a.get<double>() < t.agentSince);
}

// one Codex account's limits: the newest any of its tiles read (null = none read, or a rule hides its usage)
json D::codexUsageFor(const std::string& account) const {
  json best; double at = -1;
  for (const auto& t : tiles) {
    if (t->s.kind != "codex" || t->agentAccount != account || !codexUsageIsOwn(*t)) continue;
    if (featureRuleOf(*t, "usage") >= 0) return json();
    const json& a = js::get(t->codexView.usage, "at");
    const double v = a.is_number() ? a.get<double>() : 0;
    if (v > at) { at = v; best = t->codexView.usage; }
  }
  return best;
}

// ---------------------------------------------------------------- Grok's weekly limit (2.6)
// Grok 1.0.112 draws "Weekly limit left: 5%" in its composer's footer; nothing on disk says it, and `grok usage` needs
// its background service and a sign-in, with an answer not seen yet (so nothing is built on it). What the footer said is
// the bar, dated by when it was seen; the account's newest reading stands in for a tile of it that has drawn none yet.
void D::grokWeekWatch(Tile& t) {
  double left = 0;
  if (!grok::weeklyLeft(t.grokRecent, left)) return;
  const bool moved = left != t.grokWeekLeft;
  t.grokWeekLeft = left; t.grokWeekAt = now();
  if (moved) pushMetaSoon();
}
json D::grokUsageOf(const Tile& t) const {
  if (featureRuleOf(t, "usage") >= 0) return json();            // a rule hides its account's usage: not shown
  const Tile* best = t.grokWeekLeft >= 0 ? &t : nullptr;
  for (const auto& x : tiles) if (x->s.kind == "grok" && x->agentAccount == t.agentAccount && x->grokWeekLeft >= 0 && (!best || x->grokWeekAt > best->grokWeekAt)) best = x.get();
  return best ? grok::weeklyUsage(best->grokWeekLeft, best->grokWeekAt) : json();
}

// ---------------------------------------------------------------- remote control, per account and per tile
std::string D::accountRemote(const std::string& provider, const std::string& id) const {
  const json& v = js::get(js::get(settings, "accountRemote"), (provider + ":" + id).c_str());
  if (v == json("on") && provider != "codex" && provider != "grok") return "on";
  if (v == json("off") && provider != "codex") return "off";
  // a Gemini account with no value of its own: the earlier switch (Settings > Providers > Gemini), which earlier decks read
  if (provider == "gemini" && agy::settingsOf(js::get(settings, "agy"))["remoteControl"] == json(true)) return "on";
  return std::string();
}
static std::string providerOfKind(const std::string& kind) { return kind == "agy" ? "gemini" : kind == "cloud" ? "claude" : kind; }
std::optional<bool> D::remoteFor(const Tile& t) const {
  const std::string k = t.s.kind;
  if (k != "claude" && k != "agy" && k != "grok") return std::nullopt;   // (Codex: a service for the whole computer, not a start option)
  if (t.agyRemote) { if (k == "grok" && *t.agyRemote) return std::nullopt; return t.agyRemote; }   // the tile's own (Grok: no "on" at a start)
  const std::string id = k == "agy" ? t.agyAccount : k == "grok" ? t.agentAccount : (t.s.account ? *t.s.account : std::string());
  const std::string v = accountRemote(providerOfKind(k), id);
  if (v == "on") return true;
  if (v == "off") return false;
  return std::nullopt;
}
json D::remoteView(const Tile& t) const {
  const std::string k = t.s.kind;
  if (k == "codex") return { { "can", json::array() }, { "own", nullptr }, { "account", "" }, { "next", nullptr }, { "why", "Codex's remote control is a service for the whole computer (codex remote-control start), not a choice per session" } };
  if (k != "claude" && k != "agy" && k != "grok") return json();
  const std::string id = k == "agy" ? t.agyAccount : k == "grok" ? t.agentAccount : (t.s.account ? *t.s.account : std::string());
  const std::optional<bool> next = remoteFor(t);
  return { { "can", k == "grok" ? json::array({ "off" }) : json::array({ "on", "off" }) }, { "own", t.agyRemote ? json(*t.agyRemote) : json() },
    { "account", accountRemote(providerOfKind(k), id) }, { "next", next ? json(*next) : json() } };
}

// ---------------------------------------------------------------- a move to another account of the same provider (3.8)
// As a Gemini tile's move (deck_agy.cpp moveAgyTile): its program stops, its session is COPIED into the other account's
// folder (the source is never deleted), and it resumes there. Only session files are copied - Codex's rollout file, Grok's
// session folder - never a sign-in, a configuration or any other file of either account. Refused, with nothing changed:
//   - while the session works or waits for its person (its turn: busy / waiting);
//   - while it is open elsewhere: another tile here holds it, or a program outside the deck has it open (Elsewhere's rule:
//     Codex's lock file held, Grok's active_sessions.json with a running grok's pid);
//   - when the other account already has a DIFFERENT copy (diverged: its copy is not the start of this one, so it has
//     turns this one lacks). A copy there that is the same, or the start of this one, is brought up to date.
namespace {
bool copyTree(Files& files, const std::string& from, const std::string& to) {
  if (files.isFile(from)) return files.copy(from, to);
  if (!files.makeDirs(to)) return false;
  bool ok = true;
  for (const std::string& n : files.list(from)) ok = copyTree(files, joinPath(from, n), joinPath(to, n)) && ok;
  return ok;
}
// "" = the target may take the source's copy (none there, the same, or the start of it); else why not
std::string divergedWhy(Files& files, const std::string& source, const std::string& target) {
  std::string a, b;
  if (!files.read(target, b)) return std::string();
  if (!files.read(source, a)) return "its file could not be read: " + source;
  if (b.size() <= a.size() && a.compare(0, b.size(), b) == 0) return std::string();
  return "DIVERGED";
}
}  // namespace

// The checks that read the disk (who has it open, which files, are the copies the same) and the copying itself run beside
// the main thread (a long Codex file would stall the deck); meanwhile the tile says it is being moved (meta `moving`).
namespace {
struct MovePlan {
  std::string k, session, toLabel, fromDir, toDir, cwd, grokDir;
  std::vector<agentlists::Source> srcs; std::set<uint32_t> ours;
  std::string error; std::vector<std::pair<std::string, std::string>> copies;   // { from, to }: a file, or a whole folder (Grok's)
  std::string copyError;
};
void planMove(Files& files, ProcessList& procs, MovePlan& p) {
  for (const agentlists::Live& l : agentlists::live(files, procs, p.srcs, p.ours))
    if (lowerAscii(l.id) == lowerAscii(p.session)) { p.error = "the session is open elsewhere (process " + std::to_string(l.pid) + "): end it there first"; return; }
  if (p.k == "codex") {
    const std::string src = codex::findRollout(p.fromDir, p.session, files);
    if (src.empty()) return;
    std::string dst = codex::findRollout(p.toDir, p.session, files);
    if (!dst.empty() && divergedWhy(files, src, dst) == "DIVERGED") { p.error = "the session " + p.session + " is already in " + p.toLabel + " and has DIVERGED from this one (" + dst + " has turns this copy lacks): nothing was copied"; return; }
    if (dst.empty()) dst = joinPath(p.toDir, src.substr(std::min(src.size(), p.fromDir.size() + 1)));   // the same day folder and name
    p.copies.push_back({ src, dst });
    return;
  }
  const std::string src = !p.grokDir.empty() ? p.grokDir : grok::sessionFolder(p.fromDir, p.session, p.cwd, files);
  if (src.empty()) return;
  // its folder's name is its working folder's (a long one's: a hash, with a .cwd file beside it): the same there
  const std::string group = baseName(dirName(src));
  std::string dst = grok::sessionFolder(p.toDir, p.session, p.cwd, files);
  if (!dst.empty() && divergedWhy(files, joinPath(src, "updates.jsonl"), joinPath(dst, "updates.jsonl")) == "DIVERGED") { p.error = "the session " + p.session + " is already in " + p.toLabel + " and has DIVERGED from this one (" + dst + " has turns this copy lacks): nothing was copied"; return; }
  if (dst.empty()) dst = joinPath(joinPath(p.toDir, group), baseName(src));
  const std::string cwdFile = joinPath(dirName(src), ".cwd"), cwdTo = joinPath(dirName(dst), ".cwd");
  if (files.isFile(cwdFile) && !files.isFile(cwdTo)) p.copies.push_back({ cwdFile, cwdTo });
  p.copies.push_back({ src, dst });
}
void copyMove(Files& files, MovePlan& p) {
  for (const auto& c : p.copies) {
    files.makeDirs(dirName(c.second));
    if (!copyTree(files, c.first, c.second)) { p.copyError = "could not copy " + c.first + " to " + c.second + "; the session is back on its account"; return; }
  }
}
}  // namespace

// A ROW'S FOLDER WAS CHANGED IN SETTINGS since this tile last ran: its session goes with it. 2026-12-22: he gave
// his one Codex row a new folder (instead of adding a row and moving the tiles); at their next start the tiles would have
// been told the new folder and found no session there. Before that start the session is COPIED into the row's folder by
// the move's own rules (planMove: the same day folder and name; a copy there that is the same or the start of this one is
// brought up to date; one that has DIVERGED is left alone and said so). The old folder keeps its copy. Done here, at the
// start, and not when Settings is saved: a running session goes on writing where it runs until then.
void D::carrySession(Tile& t, const std::string& fromOwn, const std::string& toOwn) {
  const std::string k = t.s.kind, session = k == "codex" ? t.codexSession : t.grokSession;
  if (session.empty()) return;
  MovePlan p;
  p.k = k; p.session = session; p.toLabel = "its account's folder"; p.cwd = sm.env->resolvePath(t.s.cwd); p.grokDir = t.grokDir;
  if (k == "codex") { p.fromDir = codexSessionsFor(fromOwn); p.toDir = codexSessionsFor(toOwn); }
  else { p.fromDir = joinPath(grokHomeFor(fromOwn), "sessions"); p.toDir = joinPath(grokHomeFor(toOwn), "sessions"); }
  planMove(*sm.files, *sm.procs, p);                       // (no sources named: nobody is asked who has it open - it is this tile's own)
  const std::string what = "tile " + id8(t.s.id) + ": its account's folder was changed in Settings (" + (fromOwn.empty() ? std::string("the program's own") : fromOwn) + " -> " + (toOwn.empty() ? std::string("the program's own") : toOwn) + "): ";
  if (!p.error.empty()) { logEvent("accounts", what + p.error); return; }
  if (p.copies.empty()) { logEvent("accounts", what + "no session file to take along"); return; }
  copyMove(*sm.files, p);
  if (!p.copyError.empty()) { logEvent("accounts", what + p.copyError); return; }
  logEvent("accounts", what + "its session " + session + " was copied there");
  if (restoring(now())) (k == "codex" ? codexUnsaved : grokUnsaved) = true;   // (a save during the restore is skipped: the tick saves the new folder once it is over)
  // what was read of its file is the copy's now: read again from there
  t.codexFile.clear(); t.codexHasView = false; t.codexView = codex::View(); t.grokDir.clear(); t.grokHasView = false; t.grokView = grok::View();
}

void D::besideOrHere(std::function<void()> work, std::function<void()> then) {
  if (lookBeside(work, [then](bool ran) { if (ran) then(); })) return;
  work(); then();
}

void D::moveAgentTile(Tile& tile, const std::string& targetId, std::function<void()> ok, std::function<void(const std::string&)> err) {
  const std::string k = tile.s.kind, name = k == "codex" ? "Codex" : "Grok";
  if (!tile.movingTo.empty()) throw std::runtime_error("the session is being moved to " + tile.movingTo + " already");
  const json to = targetId.empty() ? json() : agentAccountFor(k, targetId);
  if (to.is_null()) throw std::runtime_error("unknown " + name + " account: " + targetId);
  if (to["id"] == tile.agentAccount) throw std::runtime_error("the session is already in that " + name + " account");
  const std::string session = k == "codex" ? tile.codexSession : tile.grokSession;
  const std::string toLabel = js::str(to["label"]), toOwn = js::str(to["home"]), fromOwn = agentOwnHome(tile);
  // its turn (what its files said at the last look): a session that works or waits is never stopped for a move
  auto turnNow = [this, k](Tile& t) { return k == "codex" ? codex::shownTurn(codexTurn(t), t.codexHasView ? &t.codexView : nullptr) : grokTurn(t); };
  if (tile.pty) { const std::string turn = turnNow(tile); if (turn == "busy" || turn == "waiting") throw std::runtime_error(std::string("the session is ") + (turn == "busy" ? "working" : "waiting for you") + ": move it once it is idle"); }
  if (!session.empty()) for (const auto& t : tiles) if (t.get() != &tile && t->s.kind == k && lowerAscii(k == "codex" ? t->codexSession : t->grokSession) == lowerAscii(session))
    throw std::runtime_error("the session is open in another tile here (" + id8(t->s.id) + "): close it there first");
  const std::shared_ptr<MovePlan> plan = std::make_shared<MovePlan>();
  plan->k = k; plan->session = session; plan->toLabel = toLabel; plan->cwd = sm.env->resolvePath(tile.s.cwd); plan->grokDir = tile.grokDir; plan->ours = ownPidsNow();
  if (k == "codex") { plan->fromDir = codexSessionsFor(fromOwn); plan->toDir = codexSessionsFor(toOwn); }
  else { plan->fromDir = joinPath(grokHomeFor(fromOwn), "sessions"); plan->toDir = joinPath(grokHomeFor(toOwn), "sessions"); }
  for (const std::string& own : { fromOwn, toOwn }) {        // (who has it open: in either account, agentlists.hpp live)
    agentlists::Source s; s.kind = k; s.account = own;
    if (k == "codex") { s.dir = codexSessionsFor(own); s.index = codexIndexFor(own); }
    else { const std::string gh = grokHomeFor(own); s.dir = joinPath(gh, "sessions"); s.index = joinPath(gh, "active_sessions.json"); }
    plan->srcs.push_back(s);
  }
  const std::string id = tile.s.id, from = tile.agentAccount, toId = js::str(to["id"]);
  tile.movingTo = toLabel; pushMetaSoon();
  auto fail = [this, id, err](const std::string& why) { Tile* t = tileById(id); if (t) t->movingTo.clear(); pushMeta(); err(why); };
  Files* files = sm.files; ProcessList* procs = sm.procs;
  besideOrHere([files, procs, plan] { if (!plan->session.empty()) planMove(*files, *procs, *plan); },
    [this, id, k, name, from, toId, plan, ok, err, fail, turnNow] {
      Tile* tp = tileById(id);
      if (!tp) { ok(); return; }
      if (!plan->error.empty()) { fail(plan->error); return; }
      // (its turn again: it may have started working while the files were looked at)
      if (tp->pty) { const std::string turn = turnNow(*tp); if (turn == "busy" || turn == "waiting") { fail(std::string("the session is ") + (turn == "busy" ? "working" : "waiting for you") + ": move it once it is idle"); return; } }
      killPty(*tp, [this, id, k, name, from, toId, plan, ok, err, fail] {
        Files* fs = sm.files;
        besideOrHere([fs, plan] { copyMove(*fs, *plan); }, [this, id, k, name, from, toId, plan, ok, err, fail] {
          Tile* t = tileById(id);
          if (!t) { ok(); return; }
          if (!plan->copyError.empty()) {                    // nothing more is copied: the tile resumes where it was
            SpawnSpec back = respawnSpec(*t); back.agentAccount = from;
            try { spawnTile(back, t); } catch (...) { /* the error below says what happened */ }
            fail(plan->copyError);
            return;
          }
          std::string said = plan->session.empty() ? std::string("no session yet: starts afresh there") : plan->copies.empty() ? std::string("no session file yet: starts afresh there") : std::string("copied");
          for (const auto& c : plan->copies) said += " " + c.first;
          logEvent("move", lowerAscii(name) + " " + id8(id) + " " + from + " -> " + toId + ": " + said);
          t->tail.reset();
          resetTile(id);
          // what was read of its file is the other account's copy's now: read again from there
          t->codexFile.clear(); t->codexHasView = false; t->codexView = codex::View(); t->grokDir.clear(); t->grokHasView = false; t->grokView = grok::View();
          t->agentHomeKnown = false; t->movingTo.clear(); t->agentSince = now();   // (what its file says of limits up to now is the account it left)
          SpawnSpec sp = respawnSpec(*t); sp.agentAccount = toId;
          try { spawnTile(sp, t); pushMeta(); ok(); } catch (const std::exception& e) { pushMeta(); err(e.what()); }
        });
      });
    });
}

}}  // namespace deck::core
