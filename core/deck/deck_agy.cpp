// core/deck/deck_agy.cpp — Gemini (agy) tiles on Deck::Impl: main.js agyFiles / agyClaimTick / agyTileTick / agyWatch /
// agyLive / syncAgyUsage / agyRecheck / agyOn, and lib/agyusage.js's poller (AgyUsage) on the Runner seam. The rules
// themselves (claims, transcript, status file, permission prompt, `agy usage --json`) are core/deck/agy.cpp.
//
// Everything here runs only while an agy tile exists: no agy tile = no list, no poller, no process. A deck that found no
// agy (agyExePath "") never calls any of it (deck.cpp collectMeta), and offers nothing.
#include "deck_impl.hpp"
#include "platform.hpp"

namespace deck { namespace core {

using D = Deck::Impl;

// installed here, switched on in Settings, and this deck may start sessions at all (a --no-claude deck never starts agy:
// its tests run without it, and its meta offers no button)
bool D::agyOn() const { return !agyExePath.empty() && opt.allowClaude && js::get(agy::settingsOf(js::get(settings, "agy")), "enabled") == json(true); }

// Settings opened: look for agy again, so installing (or removing) it shows without a restart. One stat.
bool D::agyRecheck() {
  const std::string found = lookFor("agy").path;   // its install, the path typed in Settings, the PATH (deck_programs.cpp)
  if (found != agyExePath) {
    agyExePath = found;
    if (agyPoll.made) { if (agyPoll.timer) clearTimer(agyPoll.timer); agyPoll = AgyPoll(); agyPoll.gen++; }
    logEvent("agy", found.empty() ? std::string("agy is gone: no Gemini tiles") : "found " + found);
    syncAgyUsage(); pushMetaSoon();
  }
  return !agyExePath.empty();
}

// a Gemini account's conversations folder: name -> born, so each file is stat'ed once (agy.hpp accountDirs)
agy::FileTimes D::agyFiles(const json& acct) {
  const std::string dir = agy::accountDirs(acct, *sm.env, home).conversations;
  agy::FileTimes& known = agyKnown[dir];
  const agy::FileTimes files = agy::listConversations(dir, known, *sm.files);
  for (const auto& kv : files) known[kv.first] = kv.second;
  return files;
}
// (a tile whose account is not in Settings: the home folder it last ran in)
agy::Dirs D::agyDirsOf(const Tile& t) {
  json a = agy::accountOf(js::get(settings, "agy"), t.agyAccount);
  if (a.is_null()) a = { { "id", t.agyAccount }, { "home", t.agyHome } };
  return agy::accountDirs(a, *sm.env, home);
}
// A Gemini tile's turn for what acts on an idle session - special prompts, auditors (main.js agyTurn). `fresh` reads its
// status file again first (a check a few seconds after typing must not see the last tick's).
std::string D::agyTurn(Tile& t, bool fresh) {
  if (fresh && t.pty) t.agyStatus = agy::readStatus(agy::statusFileFor(agyDirsOf(t).status, t.s.id, t.agyConversation), t.agyStatus, *sm.files);
  return agy::turnOf(!!t.pty, t.agyWaiting, agyLive(t));
}
// A Gemini tile that is not ready for its first prompt, though agy says idle and draws its prompt: agy makes its
// conversation by itself 1 to 5 seconds after its start, and a text typed before that is lost, or only its end arrives
// (2026-12-30 and 12-31, held.hpp). It is ready once the tile holds its conversation; AGY_START_MS after its start at the
// latest, for an agy that makes one only at the first prompt.
bool D::agyStarting(const Tile& t) const { return t.s.kind == "agy" && t.pty && t.agyConversation.empty() && now() - t.s.startedAt < AGY_START_MS; }
// Nothing that was typed has reached its session: agy is idle, and its conversation has not one line (its transcript is
// not even there until the first prompt runs). Read now, in place: whether a text is typed again is not decided on an older look.
bool D::agyLost(Tile& t) {
  if (t.s.kind != "agy" || !t.pty || t.agyConversation.empty() || agyTurn(t, true) != "idle") return false;
  const agy::Dirs dirs = agyDirsOf(t);
  if (!sm.files->isDir(dirs.conversations)) return false;
  const agy::View v = agy::transcriptView(agy::transcriptPath(dirs.conversations, t.agyConversation), nullptr, *sm.files);
  return !v.hasPrompt && v.last.empty();
}
bool D::agyAtPrompt(Tile& t) { return agyTurn(t, false) == "idle" && !agyStarting(t) && agy::promptVisible(t.replay.all()); }
// A Gemini tile for the restart check and for Pause (main.js agyQuiet; agy.hpp quiet): its turn - agy's statusLine, else
// its transcript, else its screen - and the background tasks this process started that are still open.
agy::Quiet D::agyQuiet(Tile& t, double at) {
  // its files not looked at yet (beside the main thread: agyLook): its turn and its tasks are not known, so it is not quiet
  if (agyUnread(t)) { agy::Quiet q; q.status = "busy"; return q; }
  const std::string turn = agyTurn(t, false);
  return agy::quiet(turn, t.agyHasView ? &t.agyView : nullptr, t.s.startedAt, at, turn == "nostatus" && agy::busyVisible(t.agyRecent));
}

// A tile holds the first conversation file that appears around its first Enter and that no other tile holds (one list a
// meta tick, and only while an agy tile that was prompted, or has just started (agyStarting), holds none yet). Where agy's statusLine bridge runs (its folder
// exists), the status file that names the tile is the claim, and the only one.
void D::agyClaimTick() {
  const double at = now();
  if (agyUnsaved && !restoring(at)) { agyUnsaved = false; saveState(); }
  std::vector<Tile*> waiting;
  for (auto& t : tiles) if (t->s.kind == "agy" && t->pty && t->agyConversation.empty() && (t->agySubmitAt != 0 || t->agyRc || agyStarting(*t))) waiting.push_back(t.get());
  if (waiting.empty()) return;
  // at most every 2 s (a tile with remote control waits from its start, prompted or not)
  bool due = false; for (Tile* t : waiting) if (at - t->agyScanAt >= agy::SCAN_MS) due = true;
  if (!due) return;
  for (Tile* t : waiting) t->agyScanAt = at;
  // one Gemini account (agy install) at a time: a tile claims only from its own install's folders
  std::map<std::string, std::vector<Tile*>> byAccount;
  for (auto& t : tiles) if (t->s.kind == "agy") byAccount[t->agyAccount].push_back(t.get());
  // With a quick worker (2026-12-17) the folders are listed and the status files read beside the main thread; the claims
  // are taken here, unless something they depend on changed meanwhile (a start, an Enter, a claim): then the next look.
  if (liveQuick) {
    if (agyClaimOut) return;
    struct One { std::string account; agy::Dirs dirs; std::vector<agy::ClaimTile> views; agy::FileTimes known, files; std::vector<agy::Claim> claims; bool bridge = false; };
    const std::shared_ptr<std::vector<One>> plan = std::make_shared<std::vector<One>>();
    for (const auto& kv : byAccount) {
      bool any = false; for (Tile* t : kv.second) if (std::find(waiting.begin(), waiting.end(), t) != waiting.end()) any = true;
      const json acct = agy::accountOf(js::get(settings, "agy"), kv.first);
      if (!any || acct.is_null()) continue;
      One o; o.account = kv.first; o.dirs = agy::accountDirs(acct, *sm.env, home); o.known = agyKnown[o.dirs.conversations];
      for (Tile* t : kv.second) {
        agy::ClaimTile v; v.id = t->s.id; v.conversationId = t->agyConversation; v.startedAt = t->s.startedAt;
        v.hasSeen = t->agyHasSeen; v.seen = t->agySeen; v.submitAt = t->agySubmitAt; v.rc = t->agyRc;
        o.views.push_back(v);
      }
      plan->push_back(std::move(o));
    }
    if (plan->empty()) return;
    Files* files = sm.files; const std::string sig = agyClaimSig();
    agyClaimOut = lookBeside([files, plan] {
        for (One& o : *plan) {
          o.bridge = files->isDir(o.dirs.status);
          if (o.bridge) o.claims = agy::claimByStatus(o.dirs.status, o.views, *files);
          else { o.files = agy::listConversations(o.dirs.conversations, o.known, *files); o.claims = agy::claimConversations(o.views, o.files); }
        }
      },
      [this, plan, sig, at](bool ran) {
        agyClaimOut = false;
        slowLookSaid("the Gemini conversations", at);
        if (!ran || down) return;
        for (const One& o : *plan) if (!o.bridge) { agy::FileTimes& known = agyKnown[o.dirs.conversations]; for (const auto& kv : o.files) known[kv.first] = kv.second; }
        if (agyClaimSig() != sig) return;
        bool claimed = false;
        for (const One& o : *plan) for (const agy::Claim& c : o.claims) {
          Tile* t = tileById(c.id);
          if (!t || !t->agyConversation.empty()) continue;
          t->agyConversation = c.conversationId; claimed = true;
          logEvent("agy", "tile " + id8(t->s.id) + " holds conversation " + c.conversationId);
        }
        if (claimed) { if (restoring(now())) agyUnsaved = true; else saveState(); pushMetaSoon(); }
      });
    if (agyClaimOut) return;
  }
  bool claimed = false;
  for (const auto& kv : byAccount) {
    bool any = false; for (Tile* t : kv.second) if (std::find(waiting.begin(), waiting.end(), t) != waiting.end()) any = true;
    const json acct = agy::accountOf(js::get(settings, "agy"), kv.first);   // (a running tile's account is a row: it was started on it)
    if (any && !acct.is_null() && agyClaimIn(acct, kv.second)) claimed = true;
  }
  if (claimed) { if (restoring(at)) agyUnsaved = true; else saveState(); }
}
// what a claim depends on: each Gemini tile, its start, its conversation (held or not), its first Enter
std::string D::agyClaimSig() const {
  std::string s;
  for (const auto& t : tiles) if (t->s.kind == "agy") s += t->s.id + ":" + std::to_string(t->agyStart) + ":" + (t->agyConversation.empty() ? "-" : "+") + ":" + js::numberText(t->agySubmitAt) + (t->agyRc ? "r" : "") + ";";
  return s;
}
// the claim among one Gemini account's tiles, from its install's folders
bool D::agyClaimIn(const json& acct, const std::vector<Tile*>& list) {
  std::vector<agy::ClaimTile> views;
  for (Tile* t : list) {
    agy::ClaimTile v; v.id = t->s.id; v.conversationId = t->agyConversation; v.startedAt = t->s.startedAt;
    v.hasSeen = t->agyHasSeen; v.seen = t->agySeen; v.submitAt = t->agySubmitAt; v.rc = t->agyRc;
    views.push_back(v);
  }
  const agy::Dirs dirs = agy::accountDirs(acct, *sm.env, home);
  const bool bridge = sm.files->isDir(dirs.status);
  bool claimed = false;
  for (const agy::Claim& c : bridge ? agy::claimByStatus(dirs.status, views, *sm.files) : agy::claimConversations(views, agyFiles(acct))) {
    Tile* t = tileById(c.id);
    if (!t || !t->agyConversation.empty()) continue;
    t->agyConversation = c.conversationId; claimed = true;
    logEvent("agy", "tile " + id8(t->s.id) + " holds conversation " + c.conversationId);
  }
  return claimed;
}

// A Gemini tile's title and last message, from its conversation's transcript, and its turn, effort, context and quota
// from agy's statusLine: a stat or two a tick per running agy tile; a file is read only when it changed. A tile whose
// agy has exited keeps its title and message and has no status.
// Since 2026-12-17 (release 39 on a busy disk: 24 of 86 stalls were these stats and reads, up to 28.6 s) the files are
// looked at beside the main thread when the shell has a quick worker (agyLook); in place, as before, when it has none.
void D::agyTileTick() {
  if (liveQuick) { agyLook(); agyWaitingTick(); return; }   // (this meta is being made: it shows the waiting flag as it is now)
  for (auto& tp : tiles) if (tp->s.kind == "agy") agyTileInPlace(*tp);
  agyWaitingTick();
}
void D::agyTileInPlace(Tile& t) {
  const agy::Dirs dirs = agyDirsOf(t);   // its Gemini account's folders
  const std::string& dir = dirs.status;
  const std::string& convDir = dirs.conversations;
  if (t.pty) { t.agyStatus = agy::readStatus(agy::statusFileFor(dir, t.s.id, t.agyConversation), t.agyStatus, *sm.files); t.agyStatusRead = true; }
  if (t.pty) agyErrTick(t);
  if (t.agyConversation.empty() || (!t.pty && t.agyHasView)) return;
  t.agyView = agy::transcriptView(agy::transcriptPath(convDir, t.agyConversation), t.agyHasView ? &t.agyView : nullptr, *sm.files);
  t.agyHasView = true;
  t.agyOwnTitle = agy::ownTitle(agy::titlePath(convDir, t.agyConversation), &t.agyOwnTitle, *sm.files);   // the name it gave itself, if any
  t.agyRenamed = agy::renamedTitle(agy::renamePath(convDir, t.agyConversation), &t.agyRenamed, *sm.files);   // agy's own name for the conversation (/rename)
  t.agyRenameBy = agy::renameBy(agy::historyPath(convDir), t.agyConversation, t.agyRenamed.title, &t.agyRenameBy, *sm.files);   // ...and whether the person typed it
}
// a permission prompt answered from the phone: agy's statusLine has moved past the tool since the tile began to wait
bool D::agyWaitingTick() {
  bool changed = false;
  for (auto& tp : tiles) {
    Tile& t = *tp;
    if (t.s.kind != "agy" || !t.agyWaiting) continue;
    if (t.agyStatus && t.agyStatus->at > t.agyWaitSince && t.agyStatus->agentState && !t.agyStatus->agentState->empty() && *t.agyStatus->agentState != "tool_use") { t.agyWaiting = false; changed = true; }
  }
  return changed;
}
// One look at every Gemini tile's files, beside the main thread (lookBeside). The job gets copies of what each tile knew
// (the reads go on from there: a file is read only when its time or size moved) and touches nothing of the deck's; the
// answer is applied here, to a tile that is still the same start holding the same conversation (anything else is dropped:
// the next look reads it again). One look at a time, every 250 ms at most; a look of a second or more is logged ([disk]).
namespace {
struct AgyWant {
  std::string id; uint64_t start = 0;
  std::string statusFile; std::optional<agy::Status> status;                 // "" = no status to read (no agy running)
  std::string conv, transcript, titleFile, renameFile; bool hasView = false; agy::View view; agy::OwnTitle own, renamed;   // conv "" = no transcript
  std::string historyFile; agy::RenameBy renameBy, renameByOut;              // whose name `renamed` is (agy.hpp renameBy)
  std::string errFile; uint64_t errRead = 0; bool errLook = false;            // errFile "" = not this look (once a minute)
  // what the job found
  std::optional<agy::Status> statusOut; agy::View viewOut; agy::OwnTitle ownOut, renamedOut;
  bool errSeen = false, errRefused = false; uint64_t errReadOut = 0;
};
// agyErrTick's file side (its stat, the read of what is new, the emptying past its cap), on any thread
void agyErrLook(Files& files, AgyWant& w) {
  const FileStat st = files.stat(w.errFile);
  if (!st.exists) return;
  w.errSeen = true;
  uint64_t read = w.errRead;
  if (st.size < read) read = 0;                                   // emptied by someone else
  if (st.size > read) {
    if (w.errLook) {
      const uint64_t from = st.size - read > 65536 ? st.size - 65536 : read;
      std::string part;
      if (files.readFrom(w.errFile, from, part, nullptr) && agy::stderrShowsRemoteControlRefused(part)) w.errRefused = true;
    }
    read = st.size;
  }
  if (st.size > agy::kStderrFileCap && files.truncate(w.errFile)) read = 0;
  w.errReadOut = read;
}
bool sameStatus(const std::optional<agy::Status>& a, const std::optional<agy::Status>& b) {
  if (!a || !b) return !a && !b;
  return a->file == b->file && a->mtimeMs == b->mtimeMs;
}
}  // namespace
void D::agyLook() {
  const double at = now();
  if (agyLookOut || at < agyNextAt || down) return;
  const std::shared_ptr<std::vector<AgyWant>> wants = std::make_shared<std::vector<AgyWant>>();
  for (auto& tp : tiles) {
    Tile& t = *tp;
    if (t.s.kind != "agy") continue;
    AgyWant w; w.id = t.s.id; w.start = t.agyStart;
    const agy::Dirs dirs = agyDirsOf(t);
    if (t.pty) { w.statusFile = agy::statusFileFor(dirs.status, t.s.id, t.agyConversation); w.status = t.agyStatus; }
    if (t.pty && !t.agyErrFile.empty() && at - t.agyErrCheckedAt >= 60000) {
      t.agyErrCheckedAt = at;
      w.errFile = t.agyErrFile; w.errRead = t.agyErrRead; w.errLook = t.agyRc && !t.agyRcRefused;
    }
    if (!t.agyConversation.empty() && (t.pty || !t.agyHasView)) {
      w.conv = t.agyConversation;
      w.transcript = agy::transcriptPath(dirs.conversations, t.agyConversation); w.titleFile = agy::titlePath(dirs.conversations, t.agyConversation);
      w.hasView = t.agyHasView; if (t.agyHasView) w.view = t.agyView;
      w.own = t.agyOwnTitle;
      w.renameFile = agy::renamePath(dirs.conversations, t.agyConversation); w.renamed = t.agyRenamed;
      w.historyFile = agy::historyPath(dirs.conversations); w.renameBy = t.agyRenameBy;
    }
    if (w.statusFile.empty() && w.conv.empty() && w.errFile.empty()) continue;
    wants->push_back(std::move(w));
  }
  if (wants->empty()) return;
  agyNextAt = at + 250;
  Files* files = sm.files;
  agyLookOut = lookBeside([files, wants] {
      for (AgyWant& w : *wants) {
        if (!w.statusFile.empty()) w.statusOut = agy::readStatus(w.statusFile, w.status, *files);
        if (!w.errFile.empty()) agyErrLook(*files, w);
        if (w.conv.empty()) continue;
        w.viewOut = agy::transcriptView(w.transcript, w.hasView ? &w.view : nullptr, *files);
        w.ownOut = agy::ownTitle(w.titleFile, &w.own, *files);
        w.renamedOut = agy::renamedTitle(w.renameFile, &w.renamed, *files);
        w.renameByOut = agy::renameBy(w.historyFile, w.conv, w.renamedOut.title, &w.renameBy, *files);
      }
    },
    [this, wants, at](bool ran) {
      agyLookOut = false;
      slowLookSaid("the Gemini tiles' files", at);
      if (!ran || down) return;
      bool changed = false;
      for (AgyWant& w : *wants) {
        Tile* t = tileById(w.id);
        if (!t || t->s.kind != "agy" || t->agyStart != w.start) continue;     // gone, or started again since: the next look
        if (!w.statusFile.empty() && t->pty && agy::statusFileFor(agyDirsOf(*t).status, t->s.id, t->agyConversation) == w.statusFile) {
          if (!sameStatus(t->agyStatus, w.statusOut) || !t->agyStatusRead) changed = true;
          t->agyStatus = std::move(w.statusOut); t->agyStatusRead = true;
        }
        if (!w.errFile.empty() && w.errSeen && t->agyErrFile == w.errFile) {
          t->agyErrRead = w.errReadOut;
          if (w.errRefused && !t->agyRcRefused && t->agyRc) {
            t->agyRcRefused = true;
            logEvent("agy", "tile " + id8(t->s.id) + ": its remote-control link is refused (429 RESOURCE_EXHAUSTED: the account's limit of live links); agy keeps retrying, into " + t->agyErrFile);
          }
        }
        if (!w.conv.empty() && t->agyConversation == w.conv && (t->pty || !t->agyHasView)) {
          if (!t->agyHasView || t->agyView.size != w.viewOut.size || t->agyView.title != w.viewOut.title || t->agyOwnTitle.title != w.ownOut.title
            || t->agyRenamed.title != w.renamedOut.title || t->agyRenameBy.person != w.renameByOut.person) changed = true;
          t->agyView = std::move(w.viewOut); t->agyHasView = true; t->agyOwnTitle = std::move(w.ownOut); t->agyRenamed = std::move(w.renamedOut);
          t->agyRenameBy = std::move(w.renameByOut);
        }
      }
      if (agyWaitingTick()) changed = true;
      if (changed) pushMetaSoon();
    });
}

// A running Gemini tile's stderr file (seams.hpp PtySpawn::stderrFile), looked at once a minute: what is new in it is
// read (its last 64 KB at most) for the remote-control refusal, which deck.log then says ONCE for this start; and a
// file past its cap is emptied (an agy that is refused retries every few seconds for as long as it lives).
void D::agyErrTick(Tile& t) {
  if (t.agyErrFile.empty()) return;
  const double at = now();
  if (at - t.agyErrCheckedAt < 60000) return;
  t.agyErrCheckedAt = at;
  const FileStat st = sm.files->stat(t.agyErrFile);
  if (!st.exists) return;
  if (st.size < t.agyErrRead) t.agyErrRead = 0;                 // emptied by someone else
  if (st.size > t.agyErrRead) {
    if (!t.agyRcRefused && t.agyRc) {
      const uint64_t from = st.size - t.agyErrRead > 65536 ? st.size - 65536 : t.agyErrRead;
      std::string part;
      if (sm.files->readFrom(t.agyErrFile, from, part, nullptr) && agy::stderrShowsRemoteControlRefused(part)) {
        t.agyRcRefused = true;
        logEvent("agy", "tile " + id8(t.s.id) + ": its remote-control link is refused (429 RESOURCE_EXHAUSTED: the account's limit of live links); agy keeps retrying, into " + t.agyErrFile);
      }
    }
    t.agyErrRead = st.size;
  }
  if (st.size > agy::kStderrFileCap && sm.files->truncate(t.agyErrFile)) t.agyErrRead = 0;
}
// An agy that ended with an error: the tail of its stderr file is written into its pane, as its own output would be
// (the replay and every viewer), before the exit is announced. Nothing when the file is empty.
void D::agyShowStderr(Tile& t) {
  if (t.agyErrFile.empty()) return;
  const FileStat st = sm.files->stat(t.agyErrFile);
  if (!st.exists || st.size == 0) return;
  std::string text;
  if (!sm.files->readFrom(t.agyErrFile, st.size > 8192 ? st.size - 8192 : 0, text, nullptr)) return;
  const std::string tail = agy::stderrTail(text);
  if (tail.empty()) return;
  const std::string out = "\r\n[claude-deck] agy's error output (" + t.agyErrFile + "):\r\n" + tail + "\r\n";
  t.replay.push(out);
  const json frame = { { "t", "data" }, { "id", t.s.id }, { "d", out } };
  for (size_t i = 0; i < clients.size(); i++) {
    Client* c = clients[i].get();
    if (c->attachedSet.count(t.s.id) || (c->remote && c->hasAttached && c->attached == t.s.id)) send(c->id, frame);
  }
}

// agy's permission prompt in a Gemini tile's output: the tile waits for its person until a key is typed into it
// (writeTile) or agy's statusLine moves past the tool (an answer from the phone; agyTileTick)
void D::agyWatch(Tile& t, const std::string& d) {
  t.agyRecent += d;                          // its screen, for a tile without the statusLine bridge (agyQuiet)
  if (t.agyRecent.size() > 131072) t.agyRecent.erase(0, t.agyRecent.size() - 65536);
  const double at = now();
  if (at < t.agyQuietUntil) { t.agyTail.clear(); return; }
  const agy::Watch r = agy::watchPermission(t.agyTail, d);
  t.agyTail = r.tail;
  if (r.waiting && !t.agyWaiting) { t.agyWaiting = true; t.agyWaitSince = at; pushMetaSoon(); }
}

// the status this tile's running agy wrote (one written before this process started is the last one's: none)
const agy::Status* D::agyLive(const Tile& t) const {
  return (t.pty && t.agyStatus && t.agyStatus->at >= t.s.startedAt - 1000) ? &*t.agyStatus : nullptr;
}

// A Gemini tile to another Gemini account (main.js moveAgyTile): its agy stops gently, its conversation is copied into the
// other install's folders (what was there set aside) and resumed there. Built, not run against a real second install
// (2026-12-03: "build it how we think it would work ... and then leave it in untested").
void D::moveAgyTile(Tile& tile, const std::string& targetId, std::function<void()> ok, std::function<void(const std::string&)> err) {
  const json set = js::get(settings, "agy");
  const json to = agy::accountOf(set, targetId);
  if (to.is_null()) throw std::runtime_error("unknown Gemini account: " + targetId);
  // (a tile whose account is not in Settings any more moves away from the folders it last ran in)
  json from = agy::accountOf(set, tile.agyAccount);
  if (from.is_null()) from = { { "id", tile.agyAccount }, { "label", tile.agyAccount }, { "exe", "" }, { "home", tile.agyHome } };
  if (from["id"] == to["id"]) throw std::runtime_error("the conversation is already in that Gemini account");
  if (js::str(to["exe"]).empty() && agyExePath.empty()) throw std::runtime_error("no agy for the Gemini account " + js::str(to["label"]));
  const std::string id = tile.s.id;
  killPty(tile, [this, id, from, to, ok, err] {
    Tile* t = tileById(id);
    if (!t) { ok(); return; }
    std::string note = "no conversation yet: starts afresh there";
    if (!t->agyConversation.empty()) {
      try {
        const json r = agy::copyConversation(agy::accountDirs(from, *sm.env, home).conversations, agy::accountDirs(to, *sm.env, home).conversations, t->agyConversation, now(), *sm.files);
        note = "copied"; for (const json& n : r["copied"]) note += " " + js::str(n);
        if (!r["setAside"].empty()) note += "; the copy already there set aside";
      } catch (const std::exception& e) {   // nothing copied: the tile resumes where it was
        SpawnSpec back; back.kind = "agy"; back.cwd = t->s.cwd;
        try { spawnTile(back, t); } catch (...) { /* the error below says what happened */ }
        pushMeta();
        err(std::string("could not copy the conversation (") + e.what() + "); it is back on " + js::str(from["label"]));
        return;
      }
    }
    logEvent("move", "gemini " + id8(id) + " " + js::str(from["id"]) + " -> " + js::str(to["id"]) + ": " + note);
    t->tail.reset();
    resetTile(id);
    SpawnSpec sp; sp.kind = "agy"; sp.cwd = t->s.cwd; sp.agyAccount = js::str(to["id"]);
    try { spawnTile(sp, t); pushMeta(); ok(); } catch (const std::exception& e) { err(e.what()); }
  });
}

// ---------------------------------------------------------------- agy's quota (lib/agyusage.js AgyUsage)
// polled while an agy tile runs, stopped when none does: `agy usage --json` every 5 min through the Runner seam (hidden,
// no console window: the host's job). A host without a Runner polls nothing: the bars come from the status file only.
void D::syncAgyUsage() {
  bool want = !agyExePath.empty();
  if (want) { want = false; for (auto& t : tiles) if (t->s.kind == "agy" && t->pty) want = true; }
  if (want) {
    if (!agyPoll.made) {
      const uint64_t gen = agyPoll.gen;
      agyPoll = AgyPoll(); agyPoll.gen = gen; agyPoll.made = true;
      const json a = agy::settingsOf(js::get(settings, "agy"));
      agyPoll.exe = agyExePath;
      agyPoll.cwd = agy::startFolder(a, home, *sm.files);
      // (`agy usage --json` runs the agy the deck found, in this user's own home: the row in agy's standard place, else the first)
      { const json std_ = agy::standardOf(js::get(settings, "agy")); const json first = a["accounts"].empty() ? json() : a["accounts"][0];
        agyPoll.account = js::str(js::get(!std_.is_null() ? std_ : first, "id"));
        agyPoll.env = ruleEnv("gemini", agyPoll.account, baseEnv(sm.env->environment())); }
    }
    if (!agyPoll.running) {
      agyPoll.running = true;
      agyPoll.timer = setTimer(agy::USAGE_EVERY_MS, [this] { agyPollNow(); }, agy::USAGE_EVERY_MS);
      agyPollNow();
    }
  } else if (agyPoll.made && agyPoll.running) {
    if (agyPoll.timer) clearTimer(agyPoll.timer);
    agyPoll.timer = 0; agyPoll.running = false;
  }
}
void D::agyPollNow() {
  if (agyPoll.inFlight || agyPoll.exe.empty() || !sm.runner) return;
  agyPoll.inFlight = true;
  RunSpec rs;
  rs.file = agyPoll.exe; rs.args = { "usage", "--json" }; rs.env = agyPoll.env; rs.cwd = sm.env->resolvePath(agyPoll.cwd);
  rs.timeoutMs = agy::USAGE_TIMEOUT_MS; rs.maxOut = 1 << 20;
  const std::shared_ptr<bool> alive = agyAlive;
  const uint64_t gen = agyPoll.gen;
  sm.runner->run(rs, [this, alive, gen](const RunResult& r) {
    if (!*alive || down || gen != agyPoll.gen || !agyPoll.made) return;   // the deck went, or the poller was remade
    agyPoll.inFlight = false;
    const json v = r.ok ? agy::parseUsage(r.out) : json();
    if (!v.is_null()) { agyPoll.last = v; agyPoll.at = now(); agyPoll.error.clear(); }
    else {
      std::string e = r.ok ? std::string("no usage in its answer") : (r.error.empty() ? "exit code " + std::to_string(r.code) : r.error);
      const size_t nl = e.find('\n'); if (nl != std::string::npos) e = e.substr(0, nl);
      agyPoll.error = e.empty() ? std::string("no usage in its answer") : e;
    }
    pushMetaSoon();
  });
}
// AgyUsage.view(): { ...last, at } once read, { error } after a failed read with none before, else null
json D::agyUsageView() const {
  if (!agyPoll.made) return json();
  if (!agyPoll.last.is_null()) { json v = agyPoll.last; v["at"] = numJ(agyPoll.at); return v; }
  if (!agyPoll.error.empty()) return { { "error", agyPoll.error } };
  return json();
}
// THE QUOTA IS THE ACCOUNT'S: the newest reading there is of one Gemini account, out of what each of its running tiles'
// agy last wrote (agyLive) and the deck's own poll when the poll asked that account. 2026-12-22: "same issue as
// with codex" - a Gemini tile drew its own last status, so one that had sat idle for two days kept the bars of two days
// ago beside a tile of the same account with today's. null = none read.
json D::agyUsageFor(const std::string& account) const {
  json best; double at = -1;
  for (const auto& x : tiles) {
    if (x->s.kind != "agy" || x->agyAccount != account) continue;
    const json u = agy::statusUsage(agyLive(*x));
    if (!u.is_object()) continue;
    const json& a = js::get(u, "at");
    const double v = a.is_number() ? a.get<double>() : 0;
    if (v > at) { at = v; best = u; }
  }
  if (agyPoll.made && agyPoll.account == account && !agyPoll.last.is_null() && agyPoll.at > at) { best = agyPoll.last; best["at"] = numJ(agyPoll.at); }
  return best;
}

}}  // namespace deck::core
