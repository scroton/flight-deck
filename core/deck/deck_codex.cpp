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
  const std::string found = lookFor("codex").path;   // its install, the path typed in Settings, the PATH (deck_programs.cpp)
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
// the newest day folders every 2 s, and only while a running Codex tile holds no session). Each Codex account has its
// own sessions folder (its CODEX_HOME, 2026-12-17): a tile claims only from its own account's, among that account's tiles.
namespace {
struct CodexDir { std::string dir; codex::FileTimes known, files; std::vector<codex::ClaimTile> views; std::vector<codex::Claim> claims; };
}
void D::codexClaimTick() {
  const double at = now();
  if (codexUnsaved && !restoring(at)) { codexUnsaved = false; saveState(); }
  std::vector<Tile*> waiting;
  for (auto& t : tiles) if (t->s.kind == "codex" && t->pty && t->codexSession.empty()) waiting.push_back(t.get());
  if (waiting.empty()) return;
  bool due = false; for (Tile* t : waiting) if (at - t->codexScanAt >= codex::SCAN_MS) due = true;
  if (!due) return;
  if (codexClaimOut) return;                             // (a look of the folders is out: its answer comes first)
  for (Tile* t : waiting) t->codexScanAt = at;
  const std::shared_ptr<std::vector<CodexDir>> dirs = std::make_shared<std::vector<CodexDir>>();
  { std::set<std::string> seen;
    for (Tile* t : waiting) { const std::string d = codexSessionsOf(*t); if (seen.insert(d).second) { CodexDir x; x.dir = d; x.known = codexKnown[d]; dirs->push_back(std::move(x)); } } }
  for (CodexDir& x : *dirs) for (auto& t : tiles) {
    if (t->s.kind != "codex" || codexSessionsOf(*t) != x.dir) continue;
    codex::ClaimTile v; v.id = t->s.id; v.session = t->codexSession; v.cwd = sm.env->resolvePath(t->s.cwd); v.startedAt = t->s.startedAt;
    v.hasSeen = t->codexHasSeen && !!t->pty; v.seen = t->codexSeen; v.enters = t->codexEnters;
    x.views.push_back(v);
  }
  const bool isWin = sm.env->os() == "win32";
  const auto work = [dirs, at, isWin](Files& fs) { for (CodexDir& x : *dirs) { x.files = codex::listRollouts(x.dir, x.known, fs); x.claims = codex::claimSessions(x.views, x.files, at, isWin, fs); } };
  // the claims, as the listing (and each new file's first lines) says them: taken here
  const auto take = [this, at, dirs] {
    bool claimed = false;
    for (CodexDir& x : *dirs) {
      codexKnown[x.dir] = x.files;
      for (const codex::Claim& c : x.claims) {
        Tile* t = tileById(c.id);
        if (!t || !t->codexSession.empty()) continue;
        t->codexSession = c.session; t->codexFile = c.file; t->codexHasView = false; t->codexView = codex::View(); t->codexEnters.clear();
        claimed = true;
        logEvent("codex", "tile " + id8(t->s.id) + " holds session " + c.session);
      }
    }
    if (claimed) { if (restoring(at)) codexUnsaved = true; else saveState(); pushMetaSoon(); }
  };
  // With a quick worker the listing and the reads are beside the main thread (2026-12-17). A claim planned before an Enter
  // typed here, a start or a claim is dropped (the next look, 2 s later, sees them): which file is whose depends on them.
  if (liveQuick) {
    Files* fs = sm.files; const std::string sig = codexClaimSig();
    codexClaimOut = lookBeside([fs, work] { work(*fs); },
      [this, dirs, sig, at, take](bool ran) {
        codexClaimOut = false;
        slowLookSaid("the Codex session files", at);
        if (!ran || down) return;
        if (codexClaimSig() != sig) { for (CodexDir& x : *dirs) codexKnown[x.dir] = x.files; return; }
        take();
      });
    if (codexClaimOut) return;
  }
  work(*sm.files);
  take();
}
// what a claim depends on: each Codex tile, its start, whether it holds a session, and the Enters typed into it
std::string D::codexClaimSig() const {
  std::string s;
  for (const auto& t : tiles) if (t->s.kind == "codex") s += t->s.id + ":" + std::to_string(t->codexStart) + ":" + (t->codexSession.empty() ? "-" : "+") + ":" + std::to_string(t->codexEnters.size()) + ";";
  return s;
}

// A Codex tile's turn, title, last answer, model and limits, from its session file: what is new in the file is read
// each pass (Windows does not move an open file's time, so a stat cannot say whether it grew). A tile whose Codex has
// exited keeps what was last read. The session's own name comes from its account's session index, read when it changed.
void D::codexTileTick() {
  const double at = now();
  bool any = false;
  for (auto& tp : tiles) if (tp->s.kind == "codex" && !tp->codexSession.empty()) any = true;
  if (!any) return;
  const auto names = [this, at] {
    for (auto& tp : tiles) { Tile& t = *tp; if (t.s.kind == "codex" && !t.codexSession.empty() && at - t.codexNameAt >= 2000) { t.codexNameAt = at; const std::string n = codex::threadName(codexIndexes[codexIndexFor(agentOwnHome(t))].text, t.codexSession); if (!n.empty()) t.codexName = n; } }
  };
  if (liveQuick) { codexLook(); names(); return; }       // beside the main thread (codexLook); the names from the index as last read
  // each account's index: one stat every 2 s, read when its size or time moved (it is appended to, and small)
  std::set<std::string> indexes;
  for (auto& tp : tiles) if (tp->s.kind == "codex" && !tp->codexSession.empty()) indexes.insert(codexIndexFor(agentOwnHome(*tp)));
  for (const std::string& f : indexes) {
    CodexIndex& ix = codexIndexes[f];
    if (at - ix.at < 2000) continue;
    ix.at = at;
    const FileStat st = sm.files->stat(f);
    if (st.exists && (st.size != ix.size || st.mtimeMs != ix.mtime)) {
      std::string text;
      if (sm.files->read(f, text)) { ix.text = text; ix.size = st.size; ix.mtime = st.mtimeMs; }
    }
  }
  for (auto& tp : tiles) {
    Tile& t = *tp;
    if (t.s.kind != "codex" || t.codexSession.empty()) continue;
    if (!t.pty && t.codexHasView) continue;               // its Codex is gone: nothing new is written
    if (t.codexFile.empty()) {
      // a restored tile: its file is found once (and again every 10 s while there is none: a session never prompted)
      if (at - t.codexScanAt < 10000 && t.codexScanAt != 0) continue;
      t.codexScanAt = at;
      t.codexFile = codex::findRollout(codexSessionsOf(t), t.codexSession, *sm.files);
      t.codexLooked = true;
      if (t.codexFile.empty()) continue;
    }
    codexReadFile(t);
    t.codexLooked = true;
  }
  names();
}

// What is new in the file. Of a long one only the end is read after a start of the deck, so a question asked before that
// comes from tiles.json - unless the part that was read has the person's answer to it.
void D::codexReadFile(Tile& t) {
  const bool first = !t.codexHasView;
  codexTakeView(t, codex::rolloutView(t.codexFile, first ? nullptr : &t.codexView, *sm.files), first);
}
void D::codexTakeView(Tile& t, codex::View view, bool first) {
  t.codexView = std::move(view);
  t.codexHasView = true;
  codex::View& v = t.codexView;
  if (first && !v.asked && t.codexAskAt > 0 && v.answeredAt < t.codexAskAt) { v.asked = true; v.askedAt = t.codexAskAt; v.question = t.codexAskText; v.options = t.codexAskOptions; }
  const double open = v.asked ? v.askedAt : 0;
  if (open != t.codexAskAt) { t.codexAskAt = open; t.codexAskText = v.asked ? v.question : std::string(); t.codexAskOptions = v.asked ? v.options : std::vector<std::string>(); codexUnsaved = true; }
}

// What a Codex tile's session file says NOW, read in place: only what is new in it (codexTileTick's own step, between
// two meta passes). Pause measures "it has answered" against the answer the session ends on at the click, and the
// Enter check a moment after a prompt was typed must not see the last pass's turn (deck_more.cpp pauseTile / typePrompt).
void D::codexReadNow(Tile& t) {
  if (t.s.kind != "codex" || t.codexSession.empty() || t.codexFile.empty()) return;
  if (!t.pty && t.codexHasView) return;                   // its Codex is gone: nothing new is written
  codexReadFile(t);
  t.codexLooked = true;
}

// One look at the Codex tiles' files beside the main thread (lookBeside, as agyLook): the session index when 2 s have
// passed, each tile's session file found (a restored one, every 10 s while there is none) and what is new in it read,
// from a COPY of what the tile had read. Applied here to a tile that is still the same start with the same session and
// file and whose reading did not move meanwhile (codexReadNow reads in place: a look planned before it is older, dropped).
namespace {
struct CodexWant {
  std::string id, session, file, dir; uint64_t start = 0; bool find = false;   // dir: its account's sessions folder
  bool hasView = false; codex::View view; uint64_t offset = 0;
  std::string fileOut; bool read = false; codex::View viewOut;
};
bool sameTurn(const codex::View& a, const codex::View& b) {
  return a.busy == b.busy && a.waiting == b.waiting && a.asked == b.asked && a.lastText == b.lastText && a.title == b.title && a.model == b.model && a.effort == b.effort && a.jobs.size() == b.jobs.size();
}
}  // namespace
void D::codexLook() {
  const double at = now();
  if (codexLookOut || at < codexNextAt || down) return;
  // (each Codex account's own session index, 2026-12-17)
  struct Index { std::string file; uint64_t size = 0; double mtime = 0; bool read = false; std::string text; uint64_t sizeOut = 0; double mtimeOut = 0; };
  const std::shared_ptr<std::vector<Index>> ixs = std::make_shared<std::vector<Index>>();
  { std::set<std::string> seen;
    for (auto& tp : tiles) if (tp->s.kind == "codex" && !tp->codexSession.empty()) {
      const std::string f = codexIndexFor(agentOwnHome(*tp));
      CodexIndex& c = codexIndexes[f];
      if (!seen.insert(f).second || at - c.at < 2000) continue;
      c.at = at; Index x; x.file = f; x.size = c.size; x.mtime = c.mtime; ixs->push_back(x);
    } }
  const std::shared_ptr<std::vector<CodexWant>> wants = std::make_shared<std::vector<CodexWant>>();
  for (auto& tp : tiles) {
    Tile& t = *tp;
    if (t.s.kind != "codex" || t.codexSession.empty()) continue;
    if (!t.pty && t.codexHasView) continue;               // its Codex is gone: nothing new is written
    CodexWant w; w.id = t.s.id; w.session = t.codexSession; w.file = t.codexFile; w.start = t.codexStart; w.dir = codexSessionsOf(t);
    if (t.codexFile.empty()) {
      // (every 10 s while there is none; at once for a start no look has come back for yet)
      if (t.codexLooked && at - t.codexScanAt < 10000 && t.codexScanAt != 0) continue;
      t.codexScanAt = at; w.find = true;
    }
    w.hasView = t.codexHasView; if (t.codexHasView) { w.view = t.codexView; w.offset = t.codexView.offset; }
    wants->push_back(std::move(w));
  }
  if (ixs->empty() && wants->empty()) return;
  codexNextAt = at + 250;
  Files* files = sm.files;
  codexLookOut = lookBeside([files, ixs, wants] {
      for (Index& ix : *ixs) {
        const FileStat st = files->stat(ix.file);
        if (st.exists && (st.size != ix.size || st.mtimeMs != ix.mtime) && files->read(ix.file, ix.text)) { ix.read = true; ix.sizeOut = st.size; ix.mtimeOut = st.mtimeMs; }
      }
      for (CodexWant& w : *wants) {
        if (w.find) { w.fileOut = codex::findRollout(w.dir, w.session, *files); w.file = w.fileOut; }
        if (w.file.empty()) continue;
        w.viewOut = codex::rolloutView(w.file, w.hasView ? &w.view : nullptr, *files); w.read = true;
      }
    },
    [this, ixs, wants, at](bool ran) {
      codexLookOut = false;
      slowLookSaid("the Codex tiles' files", at);
      if (!ran || down) return;
      for (Index& ix : *ixs) if (ix.read) { CodexIndex& c = codexIndexes[ix.file]; c.text = std::move(ix.text); c.size = ix.sizeOut; c.mtime = ix.mtimeOut; }
      bool changed = false;
      for (CodexWant& w : *wants) {
        Tile* t = tileById(w.id);
        if (!t || t->s.kind != "codex" || t->codexStart != w.start || t->codexSession != w.session) continue;   // started again, or another session: the next look
        if (w.find && t->codexFile.empty() && !w.fileOut.empty()) t->codexFile = w.fileOut;
        if (w.read && t->codexFile == w.file && (t->pty || !t->codexHasView) && t->codexHasView == w.hasView && (!w.hasView || t->codexView.offset == w.offset)) {
          if (!t->codexHasView || !sameTurn(t->codexView, w.viewOut)) changed = true;
          codexTakeView(*t, std::move(w.viewOut), !w.hasView);
        }
        if (!t->codexLooked) changed = true;
        t->codexLooked = true;
      }
      if (changed) pushMetaSoon();
    });
}

// The folder of a Codex tile's pause file, made as the PAUSE goes in (codex.hpp pauseFolder), and beside it a .gitignore
// that keeps it out of the repository the session works in (one that is there already is left as it is). What cannot
// be made is said in the log and the PAUSE goes in all the same: Codex can make the folder itself, or answers BLOCKED.
void D::codexPauseFolder(const Tile& t, const std::string& file) {
  const std::string dir = dirName(file), ignore = joinPath(dirName(dir), ".gitignore");
  if (!sm.files->makeDirs(dir) && !sm.files->isDir(dir)) { logEvent("pause", id8(t.s.id) + " (codex): the folder of its pause file could not be made: " + dir); return; }
  if (!sm.files->isFile(ignore) && !sm.files->write(ignore, "*\n")) logEvent("pause", id8(t.s.id) + " (codex): " + ignore + " could not be written");
}

// ---- Codex's own queue (release 41, row 3.9), OFF unless settings.codex.queueWhenBusy. A prompt for a BUSY Codex tile
// (Prepare for compaction's first, End session's, a connection's message) goes to `codex queue --thread <session>
// --message <text>` ("Queue a message for an existing session", its --help; documented at learn.chatgpt.com "codex queue")
// instead of waiting for its idle prompt: no key is typed, so none can meet its approval prompt. Only for a tile whose
// session file is found, in a turn, with no approval prompt and no question of its own open; the text one argument of a
// hidden process (core::Runner), no shell between, its profile named as the tile's start names it, the variables Settings
// keeps out of Codex sessions removed. NOT SEEN WITH A REAL SESSION, which is why it is off: whether the message reaches a
// session open in a tile started with --no-daemon, whether it waits for the turn to end, and when Codex writes it into
// the session file (a Prepare's checkpoint is read after it). A refusal or an error = the typed way at its next idle.
bool D::codexQueueOn() const { return js::get(codex::settingsOf(js::get(settings, "codex")), "queueWhenBusy") == json(true); }
bool D::codexQueue(Tile& t, const std::string& text, const std::string& what, std::function<void(bool, const std::string&)> done) {
  if (!codexQueueOn() || !sm.runner || !opt.allowClaude || codexExePath.empty()) return false;
  if (t.s.kind != "codex" || !t.pty || t.codexSession.empty() || t.codexFile.empty() || t.codexApproval || beingMoved(t)) return false;
  const codex::View* cv = t.codexHasView ? &t.codexView : nullptr;
  if (codexTurn(t) != "busy" || (cv && cv->asked)) return false;   // (a question of its own open: the queued text would answer it)
  if (text.empty() || text.size() > 24000) return false;          // (one argument of a Windows command line: 32,767 characters in all)
  const json set = js::get(settings, "codex");
  RunSpec rs; rs.file = codexExePath;
  rs.args = { "queue", "--thread", t.codexSession, "--message", text };
  const std::string profile = js::str(js::get(codex::settingsOf(set), "profile"));
  if (!profile.empty()) { rs.args.push_back("-p"); rs.args.push_back(profile); }
  // its account's environment, as its start had it (deck.cpp spawnTile): CODEX_HOME = the account's folder (codexHomeFor:
  // the row's own, else as the deck has it), then what the account rules hide - so the queue is that account's
  const bool isWin = sm.env->os() == "win32";
  const EnvList cenv = ruleEnv("codex", t.agentAccount, providers::accountEnv("codex", baseEnv(sm.env->environment()), json{ { "dir", t.agentHome } }, isWin));
  rs.env = codex::launch(codexExePath, std::string(), cenv, set, isWin, std::string()).env;
  { const std::string ch = codexHomeFor(t.agentHome); bool put = false;
    for (auto& kv : rs.env) if (kv.first == "CODEX_HOME") { kv.second = ch; put = true; }
    if (!put) rs.env.emplace_back("CODEX_HOME", ch); }
  rs.cwd = sm.env->resolvePath(t.s.cwd); rs.timeoutMs = 20000; rs.maxOut = 65536;
  const std::string id = t.s.id, sid = t.codexSession; const std::shared_ptr<bool> alive = tailAlive;
  logEvent("codex", id8(id) + ": " + what + " handed to codex queue for session " + sid + " (its turn runs; nothing typed)");
  sm.runner->run(rs, [this, alive, id, sid, what, done](const RunResult& r) {
    if (!*alive || down) return;
    if (r.ok && r.code == 0) { logEvent("codex", id8(id) + ": codex queue took " + what + " for session " + sid); done(true, std::string()); return; }
    std::string why = !r.error.empty() ? r.error : "it ended with code " + std::to_string(r.code);
    if (why.size() > 200) why.resize(200);
    logEvent("codex", id8(id) + ": codex queue did not take " + what + " (" + why + "): it goes in at the next idle prompt");
    done(false, why);
  });
  return true;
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
  if (codexUnread(t)) return "busy";                     // its files not looked at yet since this start: not known, never idle
  return codex::turnOf(!!t.pty, t.s.startedAt, now(), t.codexHasView ? &t.codexView : nullptr, !!t.pty && codex::setupVisible(t.codexRecent), !!t.pty && t.codexApproval);
}

// the limits are the account's, the same in every Codex session of it: the newest any tile's file carries, of the accounts
// whose usage no rule hides (codexUsageFor: one account's)
json D::codexUsageView() const {
  json best; double at = -1;
  for (const auto& t : tiles) {
    if (t->s.kind != "codex" || !t->codexHasView || !t->codexView.usage.is_object()) continue;
    if (featureRuleOf(*t, "usage") >= 0) continue;
    const json& a = js::get(t->codexView.usage, "at");
    const double v = a.is_number() ? a.get<double>() : 0;
    if (v > at) { at = v; best = t->codexView.usage; }
  }
  return best;
}

}}  // namespace deck::core
