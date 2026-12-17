// core/deck/deck_codex.cpp — Codex tiles on Deck::Impl (2026-12-16): which session file is a tile's, what that file
// says each pass, the session's own name, and Codex's setup screen. The rules themselves are core/deck/codex.cpp.
//
// Everything here runs only while a Codex tile exists. A deck that found no codex (codexExePath "") never calls any of
// it (deck.cpp collectMeta), and offers nothing. No process is started here and nothing is polled over the network:
// the limits a Codex tile shows are the ones Codex itself writes into its session file.
#include "deck_impl.hpp"
#include "platform.hpp"

namespace deck { namespace core {

using D = Deck::Impl;

// installed here, switched on in Settings, and this deck may start sessions at all (a --no-claude deck starts none)
bool D::codexOn() const { return !codexExePath.empty() && opt.allowClaude && js::get(codex::settingsOf(js::get(settings, "codex")), "enabled") == json(true); }

// Settings opened: look for codex again, so installing (or removing) it shows without a restart
bool D::codexRecheck() {
  const std::string found = platform::codexExe(*sm.env, *sm.files, sm.env->get("CLAUDE_DECK_CODEX"));
  if (found != codexExePath) {
    codexExePath = found;
    logEvent("codex", found.empty() ? std::string("codex is gone: no Codex tiles") : "found " + found);
    pushMetaSoon();
  }
  return !codexExePath.empty();
}

// an Enter typed into a Codex tile that holds no session yet: with two such tiles in one folder, the session file that
// appears next is the one's whose Enter came just before it (codex.hpp claimSessions)
void D::codexNoteEnter(Tile& t, const std::string& data) {
  if (t.s.kind != "codex" || !t.pty || !t.codexSession.empty() || data.find('\r') == std::string::npos) return;
  t.codexEnters.push_back(now());
  if (t.codexEnters.size() > 8) t.codexEnters.erase(t.codexEnters.begin());
}

// A tile takes the first session file that appears after its start, in its own folder, that no tile holds (one list of
// the newest day folders every 2 s, and only while a running Codex tile holds no session).
void D::codexClaimTick() {
  const double at = now();
  if (codexUnsaved && !restoring(at)) { codexUnsaved = false; saveState(); }
  std::vector<Tile*> waiting;
  for (auto& t : tiles) if (t->s.kind == "codex" && t->pty && t->codexSession.empty()) waiting.push_back(t.get());
  if (waiting.empty()) return;
  bool due = false; for (Tile* t : waiting) if (at - t->codexScanAt >= codex::SCAN_MS) due = true;
  if (!due) return;
  for (Tile* t : waiting) t->codexScanAt = at;
  const std::string dir = codex::sessionsDir(*sm.env, home);
  const codex::FileTimes files = codex::listRollouts(dir, codexKnown, *sm.files);
  codexKnown = files;
  std::vector<codex::ClaimTile> views;
  for (auto& t : tiles) {
    if (t->s.kind != "codex") continue;
    codex::ClaimTile v; v.id = t->s.id; v.session = t->codexSession; v.cwd = sm.env->resolvePath(t->s.cwd); v.startedAt = t->s.startedAt;
    v.hasSeen = t->codexHasSeen && !!t->pty; v.seen = t->codexSeen; v.enters = t->codexEnters;
    views.push_back(v);
  }
  bool claimed = false;
  for (const codex::Claim& c : codex::claimSessions(views, files, at, sm.env->os() == "win32", *sm.files)) {
    Tile* t = tileById(c.id);
    if (!t || !t->codexSession.empty()) continue;
    t->codexSession = c.session; t->codexFile = c.file; t->codexHasView = false; t->codexView = codex::View(); t->codexEnters.clear();
    claimed = true;
    logEvent("codex", "tile " + id8(t->s.id) + " holds session " + c.session);
  }
  if (claimed) { if (restoring(at)) codexUnsaved = true; else saveState(); }
}

// A Codex tile's turn, title, last answer, model and limits, from its session file: what is new in the file is read
// each pass (Windows does not move an open file's time, so a stat cannot say whether it grew). A tile whose Codex has
// exited keeps what was last read. The session's own name comes from Codex's session index, read when it changed.
void D::codexTileTick() {
  const double at = now();
  bool any = false;
  for (auto& tp : tiles) if (tp->s.kind == "codex" && !tp->codexSession.empty()) any = true;
  if (!any) return;
  // the index: one stat every 2 s, read when its size or time moved (it is appended to, and small)
  if (at - codexIndexAt >= 2000) {
    codexIndexAt = at;
    const std::string f = codex::indexFile(*sm.env, home);
    const FileStat st = sm.files->stat(f);
    if (st.exists && (st.size != codexIndexSize || st.mtimeMs != codexIndexMtime)) {
      std::string text;
      if (sm.files->read(f, text)) { codexIndexText = text; codexIndexSize = st.size; codexIndexMtime = st.mtimeMs; }
    }
  }
  const std::string dir = codex::sessionsDir(*sm.env, home);
  for (auto& tp : tiles) {
    Tile& t = *tp;
    if (t.s.kind != "codex" || t.codexSession.empty()) continue;
    if (!t.pty && t.codexHasView) continue;               // its Codex is gone: nothing new is written
    if (t.codexFile.empty()) {
      // a restored tile: its file is found once (and again every 10 s while there is none: a session never prompted)
      if (at - t.codexScanAt < 10000 && t.codexScanAt != 0) continue;
      t.codexScanAt = at;
      t.codexFile = codex::findRollout(dir, t.codexSession, *sm.files);
      if (t.codexFile.empty()) continue;
    }
    codexReadFile(t);
    if (at - t.codexNameAt >= 2000) { t.codexNameAt = at; const std::string n = codex::threadName(codexIndexText, t.codexSession); if (!n.empty()) t.codexName = n; }
  }
}

// What is new in the file. Of a long one only the end is read after a start of the deck, so a question asked before that
// comes from tiles.json - unless the part that was read has the person's answer to it.
void D::codexReadFile(Tile& t) {
  const bool first = !t.codexHasView;
  t.codexView = codex::rolloutView(t.codexFile, first ? nullptr : &t.codexView, *sm.files);
  t.codexHasView = true;
  codex::View& v = t.codexView;
  if (first && !v.asked && t.codexAskAt > 0 && v.answeredAt < t.codexAskAt) { v.asked = true; v.askedAt = t.codexAskAt; v.question = t.codexAskText; }
  const double open = v.asked ? v.askedAt : 0;
  if (open != t.codexAskAt) { t.codexAskAt = open; t.codexAskText = v.asked ? v.question : std::string(); codexUnsaved = true; }
}

// What a Codex tile's session file says NOW, read in place: only what is new in it (codexTileTick's own step, between
// two meta passes). Pause measures "it has answered" against the answer the session ends on at the click, and the
// Enter check a moment after a prompt was typed must not see the last pass's turn (deck_more.cpp pauseTile / typePrompt).
void D::codexReadNow(Tile& t) {
  if (t.s.kind != "codex" || t.codexSession.empty() || t.codexFile.empty()) return;
  if (!t.pty && t.codexHasView) return;                   // its Codex is gone: nothing new is written
  codexReadFile(t);
}

// The folder of a Codex tile's pause file, made as the PAUSE goes in (codex.hpp pauseFolder), and beside it a .gitignore
// that keeps it out of the repository the session works in (one that is there already is left as it is). What cannot
// be made is said in the log and the PAUSE goes in all the same: Codex can make the folder itself, or answers BLOCKED.
void D::codexPauseFolder(const Tile& t, const std::string& file) {
  const std::string dir = dirName(file), ignore = joinPath(dirName(dir), ".gitignore");
  if (!sm.files->makeDirs(dir) && !sm.files->isDir(dir)) { logEvent("pause", id8(t.s.id) + " (codex): the folder of its pause file could not be made: " + dir); return; }
  if (!sm.files->isFile(ignore) && !sm.files->write(ignore, "*\n")) logEvent("pause", id8(t.s.id) + " (codex): " + ignore + " could not be written");
}

// what a Codex tile last drew (64 KB at most): read for its setup screen (codex.hpp setupVisible), and its window title
// for the approval prompt (actionRequired: the title may come in two pieces, so the end of what came before is read again)
void D::codexWatch(Tile& t, const std::string& d) {
  const bool was = codex::setupVisible(t.codexRecent);
  const size_t from = t.codexRecent.size() > 1024 ? t.codexRecent.size() - 1024 : 0;
  t.codexRecent += d;
  const int said = codex::actionRequired(t.codexRecent.substr(from));
  if (said >= 0 && (said == 1) != t.codexApproval) {
    t.codexApproval = said == 1;
    logEvent("codex", id8(t.s.id) + (t.codexApproval ? ": it waits for a yes or no to a command: nothing is typed into it" : ": that prompt is gone"));
    pushMetaSoon();
  }
  if (t.codexRecent.size() > 131072) t.codexRecent.erase(0, t.codexRecent.size() - 65536);
  if (codex::setupVisible(t.codexRecent) != was) pushMetaSoon();
}

std::string D::codexTurn(Tile& t) {
  return codex::turnOf(!!t.pty, t.s.startedAt, now(), t.codexHasView ? &t.codexView : nullptr, !!t.pty && codex::setupVisible(t.codexRecent), !!t.pty && t.codexApproval);
}

// the limits are the account's, the same in every Codex session: the newest any tile's file carries
json D::codexUsageView() const {
  json best; double at = -1;
  for (const auto& t : tiles) {
    if (t->s.kind != "codex" || !t->codexHasView || !t->codexView.usage.is_object()) continue;
    const json& a = js::get(t->codexView.usage, "at");
    const double v = a.is_number() ? a.get<double>() : 0;
    if (v > at) { at = v; best = t->codexView.usage; }
  }
  return best;
}

}}  // namespace deck::core
