// core/deck/deck_grok.cpp - Grok tiles on Deck::Impl (2026-12-17): which session a tile holds (the deck names it; a
// /new inside the tile moves it, read off ~/.grok/active_sessions.json), what its files say each pass, what it drew
// (its first-run screens, its window title), and how a prompt is typed into it. The rules themselves are grok.cpp.
//
// Everything here runs only while a Grok tile exists. A deck that found no grok (grokExePath "") calls none of it and
// offers nothing. No process is started here and nothing is polled over the network.
#include "deck_impl.hpp"
#include "platform.hpp"

namespace deck { namespace core {

using D = Deck::Impl;

// installed here, switched on in Settings, and this deck may start sessions at all (a --no-claude deck starts none)
bool D::grokOn() const { return !grokExePath.empty() && opt.allowClaude && js::get(grok::settingsOf(js::get(settings, "grok")), "enabled") == json(true); }

// Settings opened: look for grok again, so installing (or removing) it shows without a restart
bool D::grokRecheck() {
  const std::string found = lookFor("grok").path;   // its install, the path typed in Settings, the PATH (deck_programs.cpp)
  if (found != grokExePath) {
    grokExePath = found;
    logEvent("grok", found.empty() ? std::string("grok is gone: no Grok tiles") : "found " + found);
    pushMetaSoon();
  }
  return !grokExePath.empty();
}

// Each pass: active_sessions.json (one stat every 2 s, read when it moved) says which session each running grok has
// open - each Grok account its own (its GROK_HOME, 2026-12-17). A tile's own process opening its session = its first-run
// screens are past (grokOpen); its process opening ANOTHER session after its start = a /new (or /resume) inside the tile,
// and the tile follows it. Then what is new in its session's files is read.
void D::grokTileTick() {
  const double at = now();
  if (grokUnsaved && !restoring(at)) { grokUnsaved = false; saveState(); }
  bool any = false;
  for (auto& tp : tiles) if (tp->s.kind == "grok" && !tp->grokSession.empty()) any = true;
  if (!any) return;
  // With a quick worker (2026-12-17, agyLook's rule): the files are looked at beside the main thread (grokLook), and the
  // tiles follow what active_sessions.json last said
  if (liveQuick) { grokLook(); grokFollow(at); return; }
  std::set<std::string> homes;                           // (each Grok account's own active_sessions.json)
  for (auto& tp : tiles) if (tp->s.kind == "grok" && !tp->grokSession.empty()) homes.insert(grokHomeOf(*tp));
  for (const std::string& gh : homes) {
    GrokActive& ga = grokActives[gh];
    if (at - ga.at < grok::SCAN_MS) continue;
    ga.at = at;
    const std::string f = joinPath(gh, "active_sessions.json");
    const FileStat st = sm.files->stat(f);
    if (!st.exists) { ga.list.clear(); ga.size = 0; ga.mtime = 0; }
    else if (st.size != ga.size || st.mtimeMs != ga.mtime) {
      std::string text;
      if (sm.files->read(f, text)) { ga.list = grok::activeOf(text); ga.size = st.size; ga.mtime = st.mtimeMs; }
    }
  }
  grokFollow(at);
  for (auto& tp : tiles) {
    Tile& t = *tp;
    if (t.s.kind != "grok" || t.grokSession.empty()) continue;
    if (!t.pty && t.grokHasView) continue;                // its grok is gone: nothing new is written
    const std::string dir = joinPath(grokHomeOf(t), "sessions");
    if (t.grokDir.empty()) {
      // its folder: looked for every 2 s until it is there. A session this start named appears once Grok's first-run
      // screens are past (lifecycle.rs:1045-1062): its process has it open from then on.
      if (at - t.grokScanAt < 2000 && t.grokScanAt != 0) continue;
      t.grokScanAt = at;
      t.grokDir = grok::sessionFolder(dir, t.grokSession, sm.env->resolvePath(t.s.cwd), *sm.files);
      t.grokLooked = true;
      if (t.grokDir.empty()) continue;
      if (t.pty) grokOpened(t);
    }
    t.grokView = grok::readView(t.grokDir, t.grokHasView ? &t.grokView : nullptr, *sm.files);
    t.grokHasView = true; t.grokLooked = true;
    // a turn this process runs, or the folder of the session it was started to make: its session is open
    if (t.pty && t.grokView.busy && t.grokView.turnAt >= t.s.startedAt - 1000) grokOpened(t);
  }
}
// active_sessions.json as last read: a tile's own process opening its session = its first-run screens are past; its
// process opening ANOTHER session after its start = a /new (or /resume) inside the tile, and the tile follows it (its
// new session not looked at yet: not known)
void D::grokFollow(double at) {
  bool moved = false;
  for (auto& tp : tiles) {
    Tile& t = *tp;
    if (t.s.kind != "grok" || t.grokSession.empty()) continue;
    if (!t.pty && t.grokHasView) continue;
    if (!t.pty || !t.pid) continue;
    const std::vector<grok::Active>& grokActive = grokActives[grokHomeOf(t)].list;   // (its account's)
    for (const grok::Active& a : grokActive) if (a.pid == t.pid && a.openedAt >= t.s.startedAt - 5000) grokOpened(t);
    const std::string to = grok::followOf(grokActive, t.pid, t.grokSession, t.s.startedAt);
    if (to.empty()) continue;
    Tile* holder = nullptr;
    for (auto& x : tiles) if (x.get() != &t && x->s.kind == "grok" && x->grokSession == to) holder = x.get();
    if (holder) { if (t.grokRefused != to) logEvent("grok", "tile " + id8(t.s.id) + ": its process opened session " + to + ", which tile " + id8(holder->s.id) + " holds: kept " + t.grokSession); t.grokRefused = to; }
    else {
      logEvent("grok", "tile " + id8(t.s.id) + ": session " + t.grokSession + " -> " + to + " (/new or /resume inside the tile)");
      t.grokSession = to; t.grokDir.clear(); t.grokHasView = false; t.grokView = grok::View(); t.grokScanAt = 0; t.grokCompactAt = 0; t.grokLooked = false;
      moved = true;
    }
  }
  if (moved) { if (restoring(at)) grokUnsaved = true; else saveState(); }
}
// One look at the Grok tiles' files beside the main thread (lookBeside, as agyLook): active_sessions.json every SCAN_MS,
// each tile's session folder found (every 2 s while it is not there) and what is new in its files read, from a COPY of
// what the tile had read. Applied here to a tile that is still the same start with the same session and folder and whose
// reading did not move meanwhile (grokReadNow reads in place: a look planned before it is older, and dropped).
namespace {
struct GrokWant {
  std::string id, session, cwd, dir, sessions; uint64_t start = 0; bool find = false;   // sessions: its account's folder
  bool hasView = false; grok::View view;
  std::string dirOut; bool read = false; grok::View viewOut;
};
bool sameReading(const grok::View& a, const grok::View& b) {
  return a.evOffset == b.evOffset && a.upOffset == b.upOffset && a.sumSize == b.sumSize && a.sumMtime == b.sumMtime && a.sigSize == b.sigSize && a.sigMtime == b.sigMtime && a.evStarted == b.evStarted && a.upStarted == b.upStarted;
}
bool sameShown(const grok::View& a, const grok::View& b) {
  return a.busy == b.busy && a.perms == b.perms && a.tools == b.tools && a.title == b.title && a.firstPrompt == b.firstPrompt && a.lastText == b.lastText && a.model == b.model && a.effort == b.effort
    && a.ctxTokens == b.ctxTokens && a.jobs.size() == b.jobs.size() && a.compactedAt == b.compactedAt;
}
}  // namespace
void D::grokLook() {
  const double at = now();
  if (grokLookOut || at < grokNextAt || down) return;
  // (each Grok account's own active_sessions.json, 2026-12-17)
  struct Active { std::string home, file; uint64_t size = 0; double mtime = 0; bool gone = false, read = false; std::string text; uint64_t sizeOut = 0; double mtimeOut = 0; };
  const std::shared_ptr<std::vector<Active>> acs = std::make_shared<std::vector<Active>>();
  { std::set<std::string> seen;
    for (auto& tp : tiles) if (tp->s.kind == "grok" && !tp->grokSession.empty()) {
      const std::string gh = grokHomeOf(*tp);
      GrokActive& ga = grokActives[gh];
      if (!seen.insert(gh).second || at - ga.at < grok::SCAN_MS) continue;
      ga.at = at; Active a; a.home = gh; a.file = joinPath(gh, "active_sessions.json"); a.size = ga.size; a.mtime = ga.mtime; acs->push_back(a);
    } }
  const std::shared_ptr<std::vector<GrokWant>> wants = std::make_shared<std::vector<GrokWant>>();
  for (auto& tp : tiles) {
    Tile& t = *tp;
    if (t.s.kind != "grok" || t.grokSession.empty()) continue;
    if (!t.pty && t.grokHasView) continue;                // its grok is gone: nothing new is written
    GrokWant w; w.id = t.s.id; w.session = t.grokSession; w.cwd = sm.env->resolvePath(t.s.cwd); w.dir = t.grokDir; w.start = t.grokStart; w.sessions = joinPath(grokHomeOf(t), "sessions");
    if (t.grokDir.empty()) {
      // (every 2 s until it is there; at once for a start, or a followed session, no look has come back for yet)
      if (t.grokLooked && at - t.grokScanAt < 2000 && t.grokScanAt != 0) continue;
      t.grokScanAt = at; w.find = true;
    }
    w.hasView = t.grokHasView; if (t.grokHasView) w.view = t.grokView;
    wants->push_back(std::move(w));
  }
  if (acs->empty() && wants->empty()) return;
  grokNextAt = at + 250;
  Files* files = sm.files;
  grokLookOut = lookBeside([files, acs, wants] {
      for (Active& a : *acs) {
        const FileStat st = files->stat(a.file);
        if (!st.exists) a.gone = true;
        else if ((st.size != a.size || st.mtimeMs != a.mtime) && files->read(a.file, a.text)) { a.read = true; a.sizeOut = st.size; a.mtimeOut = st.mtimeMs; }
      }
      for (GrokWant& w : *wants) {
        if (w.find) { w.dirOut = grok::sessionFolder(w.sessions, w.session, w.cwd, *files); w.dir = w.dirOut; }
        if (w.dir.empty()) continue;
        w.viewOut = grok::readView(w.dir, w.hasView ? &w.view : nullptr, *files); w.read = true;
      }
    },
    [this, acs, wants, at](bool ran) {
      grokLookOut = false;
      slowLookSaid("the Grok tiles' files", at);
      if (!ran || down) return;
      for (Active& a : *acs) {
        GrokActive& ga = grokActives[a.home];
        if (a.gone) { ga.list.clear(); ga.size = 0; ga.mtime = 0; }
        else if (a.read) { ga.list = grok::activeOf(a.text); ga.size = a.sizeOut; ga.mtime = a.mtimeOut; }
      }
      bool changed = false;
      for (GrokWant& w : *wants) {
        Tile* t = tileById(w.id);
        if (!t || t->s.kind != "grok" || t->grokStart != w.start || t->grokSession != w.session) continue;   // started again, or it followed another session: the next look
        if (w.find && t->grokDir.empty() && !w.dirOut.empty()) { t->grokDir = w.dirOut; if (t->pty) grokOpened(*t); changed = true; }
        if (w.read && t->grokDir == w.dir && (t->pty || !t->grokHasView) && t->grokHasView == w.hasView && (!w.hasView || sameReading(t->grokView, w.view))) {
          if (!t->grokHasView || !sameShown(t->grokView, w.viewOut)) changed = true;
          t->grokView = std::move(w.viewOut); t->grokHasView = true;
          if (t->pty && t->grokView.busy && t->grokView.turnAt >= t->s.startedAt - 1000) grokOpened(*t);
        }
        if (!t->grokLooked) changed = true;
        t->grokLooked = true;
      }
      grokFollow(now());
      if (changed) pushMetaSoon();
    });
}

// What a Grok tile's session says NOW (Pause measures "it has answered" against the answer it ends on at the click, and
// nothing is typed after a check made on the last pass's reading)
void D::grokReadNow(Tile& t) {
  if (t.s.kind != "grok" || t.grokSession.empty()) return;
  if (t.grokDir.empty()) { t.grokDir = grok::sessionFolder(joinPath(grokHomeOf(t), "sessions"), t.grokSession, sm.env->resolvePath(t.s.cwd), *sm.files); t.grokLooked = true; if (t.grokDir.empty()) return; }
  if (!t.pty && t.grokHasView) return;
  t.grokView = grok::readView(t.grokDir, t.grokHasView ? &t.grokView : nullptr, *sm.files);
  t.grokHasView = true; t.grokLooked = true;
  if (t.pty && t.grokView.busy && t.grokView.turnAt >= t.s.startedAt - 1000) grokOpened(t);
}

// Its own files say its session is open: the first-run screens it drew until now are past, whatever it drew after them.
// (Grok 1.0.112's composer has no "Build anything" any more: the words of the sign-in screen stayed the newest known ones
// and the tile said "setup" with the composer up. A screen drawn from here on - a sign-in that ran out - still counts.)
void D::grokOpened(Tile& t) {
  if (t.grokOpen) return;
  t.grokOpen = true; t.grokRecent.clear(); pushMetaSoon();
}

bool D::grokApprovalNow(const Tile& t) const { return grok::limitVisible(t.grokRecent) || t.grokApproval || (t.grokApprovalAt > 0 && now() - t.grokApprovalAt < grok::TITLE_HOLD_MS); }

// what a Grok tile last drew (64 KB at most): its first-run screens (grok.hpp gateVisible), and its window title for a
// permission that waits (actionRequired: the title may come in two pieces, so the end of what came before is read again)
void D::grokWatch(Tile& t, const std::string& d) {
  const bool was = grok::gateVisible(t.grokRecent, t.grokOpen);
  const bool before = grokApprovalNow(t);
  const size_t from = t.grokRecent.size() > 1024 ? t.grokRecent.size() - 1024 : 0;
  t.grokRecent += d;
  const int said = grok::actionRequired(t.grokRecent.substr(from));
  if (said == 1) { t.grokApproval = true; t.grokApprovalAt = now(); }
  else if (said == 0) t.grokApproval = false;
  if (said == 1 && !before) { logEvent("grok", id8(t.s.id) + ": it asks for a yes or no: nothing is typed into it"); pushMetaSoon(); }
  if (said == 0 && before) pushMetaSoon();
  // its session's composer drawn: its session is open, whatever active_sessions.json says yet
  if (!t.grokOpen && grok::composerVisible(t.grokRecent)) { t.grokOpen = true; pushMetaSoon(); }
  grokWeekWatch(t);                                      // its footer's "Weekly limit left: N%" (2.6)
  if (t.grokRecent.size() > 131072) t.grokRecent.erase(0, t.grokRecent.size() - 65536);
  if (grok::gateVisible(t.grokRecent, t.grokOpen) != was) pushMetaSoon();
  if (grokApprovalNow(t) != before && said < 0) { if (!before) logEvent("grok", id8(t.s.id) + ": its usage limit card is up: nothing is typed into it"); pushMetaSoon(); }
}

std::string D::grokTurn(Tile& t) {
  if (grokUnread(t)) return "busy";                      // its session's files not looked at yet: not known, never idle
  const double at = now();
  const grok::View* v = t.grokHasView ? &t.grokView : nullptr;
  // a /compact the deck typed runs until its end is written (auto_compact_*), or for COMPACT_WAIT_MS at most
  const bool compacting = !!t.pty && t.grokCompactAt > 0 && (!v || v->compactedAt < t.grokCompactAt) && at - t.grokCompactAt < grok::COMPACT_WAIT_MS;
  return grok::turnOf(!!t.pty, t.s.startedAt, at, v, !!t.pty && grok::gateVisible(t.grokRecent, t.grokOpen), !!t.pty && grokApprovalNow(t), t.grokOpen, compacting);
}

// The folder of a Grok tile's pause file, made as the PAUSE goes in (as a Codex tile's: <start folder>/.flight-deck/pause
// with a .gitignore of `*` beside it)
void D::grokPauseFolder(const Tile& t, const std::string& file) {
  const std::string dir = dirName(file), ignore = joinPath(dirName(dir), ".gitignore");
  if (!sm.files->makeDirs(dir) && !sm.files->isDir(dir)) { logEvent("pause", id8(t.s.id) + " (grok): the folder of its pause file could not be made: " + dir); return; }
  if (!sm.files->isFile(ignore) && !sm.files->write(ignore, "*\n")) logEvent("pause", id8(t.s.id) + " (grok): " + ignore + " could not be written");
}

std::string D::pasteFor(const Tile& t, const std::string& text) const {
  if (t.s.kind == "grok") return grok::typed(text, sm.env->os() == "win32");
  return "\x1b[200~" + text + "\x1b[201~";
}
void D::grokNoteTyped(Tile& t, const std::string& text) {
  if (t.s.kind != "grok" || js::trim(text) != "/compact") return;
  t.grokCompactAt = now();
  logEvent("grok", id8(t.s.id) + ": /compact typed: nothing more goes in until it is done");
}

}}  // namespace deck::core
