// core/deck/deck_run.cpp — a page whose button runs commands, on Deck::Impl (runpage.hpp says what it is and what guards it).
//
//   runShow    the page as it is on the disk now: every command in full, its look, the fingerprint of it all
//   runStart   the press. Only a window of this computer gets here (none of the three is in REMOTE_ACTIONS, and a phone or a
//              remote desk is not sent such a page at all); deck-ctl, a link and the board lead nowhere near it
//   runStop    the press taken back, while it still waits
//
// THE ORDER (2026-12-31: "and close themselves"). A page that says "close": the deck waits until the session that made
// it has finished its turn, asks nothing and has nothing held for it, closes its tile, and only then runs: the session may
// stand in the very folder that goes, and Windows then refuses to remove it. It can be opened again from the past sessions.
// One press, one run. The tile that runs it is a plain terminal that is not kept over a restart and never runs it twice.
#include "deck_impl.hpp"
#include "owntiles.hpp"
#include "runpage.hpp"

#include <algorithm>
#include <stdexcept>

namespace deck { namespace core {

using D = Deck::Impl;

static const double kRunLookMs = 500, kRunIdleMs = 1500;   // the maker is idle when it was so for this long

static std::string runShort(const std::string& id) { return id.substr(0, 8); }

// Python for the clean-up tool, and the arguments that go before its own: python.exe on the PATH; the Microsoft Store's (on the
// PATH it is a 0-byte link, the same as the link that only opens the Store: an installed one has a folder of its own beside
// it); the launcher py.exe. "" = none. Which version it is, the tool looks at itself.
static std::string findPython(Env& env, Files& files, std::vector<std::string>& first) {
  const std::string onPath = owntiles::findProgram("python", env, files).path;
  if (!onPath.empty() || env.os() != "win32") return onPath;
  std::string local = env.get("LOCALAPPDATA");
  if (local.empty()) local = joinPath(joinPath(env.home(), "AppData"), "Local");
  const std::string apps = joinPath(joinPath(local, "Microsoft"), "WindowsApps"), lead = "PythonSoftwareFoundation.Python.3.";
  std::string best; int newest = -1;
  for (const std::string& name : files.list(apps)) {
    if (name.compare(0, lead.size(), lead) != 0) continue;
    int minor = 0; size_t i = lead.size();
    for (; i < name.size() && name[i] >= '0' && name[i] <= '9' && minor < 1000; i++) minor = minor * 10 + (name[i] - '0');
    const std::string exe = joinPath(joinPath(apps, name), "python.exe");
    if (minor > newest && files.stat(exe).exists) { newest = minor; best = exe; }
  }
  if (!best.empty()) return best;
  const std::string py = owntiles::findProgram("py", env, files).path;
  if (!py.empty()) first = { "-3" };
  return py;
}

// the tile of the session that made the page. The record may say which session that was: then a tile that holds another one by
// now is not it, and that session, opened again in another tile, is found there
Tile* D::runMaker(const LaunchPage& p) const {
  if (p.by.empty()) return nullptr;
  auto sid = [&](const Tile& t) { return lowerAscii(t.s.sessionId ? *t.s.sessionId : agentKind(t.s.kind) ? pauseSidOf(t) : std::string()); };
  for (const auto& t : tiles) if (lowerAscii(t->s.id) == p.by) { if (p.bySession.empty() || sid(*t).empty() || sid(*t) == p.bySession) return &*t; break; }
  if (!p.bySession.empty()) for (const auto& t : tiles) if (sid(*t) == p.bySession) return &*t;
  return nullptr;
}
// is the session that made the page done, so that closing its tile loses nothing? "" = yes, else what is still there, in words
std::string D::runMakerBusy(Tile& t) {
  if (held) for (const json& h : held->forTile(t.s.id)) {          // (also of one that sleeps: closing it drops them)
    const std::string s = js::str(js::get(h, "state")); if (s != "sent" && s != "failed") return "a text still waits to be typed into it";
  }
  if (!t.pty) return std::string();
  const std::string st = boardState(t);
  if (st == "waiting") return "it has a question open";
  if (st != "idle" && st != "shell") return "it is working";
  const HView v = hibernateView(t, now());
  if (v.background > 0) return "a background task of it still runs";
  if (v.composer) return "text is typed into its prompt and not sent";
  return std::string();
}
// the clean-up tool takes none from the record: it starts in the home folder
std::string D::runFolder(const LaunchPage& p) const { return p.tool || p.cwd.empty() ? home : p.cwd; }

json D::runShow(const std::string& id) {
  const LaunchPage* p = launches ? launches->page(id) : nullptr;
  if (!p || !p->run_) throw std::runtime_error("that page is not there any more");
  if (launches->runOf(id)) { const auto it = runShown.find(id); if (it != runShown.end()) return it->second; }   // pressed: what was read, whatever its files say by now
  const runpage::Shown s = runpage::read(*sm.files, *p, sm.env->os() == "win32");
  json rows = json::array();
  for (const auto& r : s.rows) rows.push_back({ { "dir", r.dir }, { "what", r.what }, { "does", r.does }, { "changes", r.changes }, { "undo", r.undo }, { "checked", r.checked }, { "command", r.command } });
  std::string problem = s.problem;
  if (js::get(settings, "sessionsMayRunPages") == json(false)) problem = "pages that run commands are switched off in Settings > Tiles";
  return { { "look", s.look }, { "sha", s.sha }, { "problem", problem.empty() ? json() : json(problem) }, { "rows", rows }, { "cwd", s.tool ? json() : json(runpage::plainWords(runFolder(*p))) } };
}

json D::runStart(const std::string& id, const std::string& sha, const json& readRows) {
  if (js::get(settings, "sessionsMayRunPages") == json(false)) throw std::runtime_error("pages that run commands are switched off in Settings > Tiles");
  const LaunchPage* p = launches ? launches->page(id) : nullptr;
  if (!p || !p->run_) throw std::runtime_error("that page is not there any more");
  if (launches->runOf(id)) throw std::runtime_error("that page was run already: one press, one run. To run it again the session makes a new page");
  const bool win = sm.env->os() == "win32";
  const json shown = runShow(id);
  const runpage::Shown s = runpage::read(*sm.files, *p, win);
  if (!s.problem.empty()) throw std::runtime_error(s.problem);
  if (sha.empty() || sha != s.sha || js::str(js::get(shown, "sha")) != sha) throw std::runtime_error("the page changed since you opened it, so nothing was run. Read it again");
  if (s.look != "cleanup") for (const auto& r : s.rows) {
    bool ticked = false; if (readRows.is_array()) for (const json& x : readRows) if (js::str(x) == r.dir) ticked = true;
    if (!ticked) throw std::runtime_error("row " + r.dir + " is not ticked as read");
  }
  RunPlan plan; plan.rows = s.rows.size(); plan.tool = s.tool; plan.page = p->title;
  plan.title = plainTitle(std::string(s.look == "cleanup" ? "Clean up: " : "Run: ") + runpage::plainWords(p->title));
  plan.cwd = runFolder(*p);
  if (!sm.files->isDir(plan.cwd)) throw std::runtime_error("the folder they start in is not there: " + plan.cwd);
  if (s.tool) {
    const std::string script = joinPath(joinPath(joinPath(joinPath(opt.skillsRoot, "skills"), "end-session"), "scripts"), "clean_up.py");
    if (opt.skillsRoot.empty() || !sm.files->isFile(script)) throw std::runtime_error("this deck was installed without the clean-up tool (skills/end-session/scripts/clean_up.py)");
    const std::string py = findPython(*sm.env, *sm.files, plan.args);
    if (py.empty()) throw std::runtime_error("Python was not found on this computer, and the clean-up tool needs it");
    const runpage::Launch l = runpage::toolLaunch(py, script, *p);
    plan.file = l.file; plan.args.insert(plan.args.end(), l.args.begin(), l.args.end());
  } else {
    const runpage::Launch l = runpage::launch(s.rows, plan.cwd, win);
    plan.file = l.file; plan.args = l.args;
  }
  Tile* maker = p->close ? runMaker(*p) : nullptr;
  logEvent("run", "the page \"" + p->title + "\" (" + id + ", " + std::to_string(s.rows.size()) + " command" + (s.rows.size() == 1 ? "" : "s") + ", look " + s.look + ", " + s.sha.substr(0, 16)
    + "), made by " + (p->by.empty() ? std::string("a session it does not name") : runShort(p->by)) + ": the person pressed Run" + (maker ? "; its session is closed first" : ""));
  LaunchRun run; run.at = now();
  runShown[id] = shown;
  if (maker) {
    run.state = "wait"; run.note = runMakerBusy(*maker);
    launches->setRun(id, run); runWait[id] = plan;
    if (!runTimer) runTimer = setTimer(kRunLookMs, [this] { runTick(); }, kRunLookMs);
    pushMeta();
    return { { "state", "wait" }, { "tile", nullptr } };
  }
  run.state = "closing";                               // (pressed, with nothing to close: the next line starts it)
  launches->setRun(id, run);
  const std::string tid = runSpawn(id, plan);
  return { { "state", "running" }, { "tile", tid } };
}

void D::runStop(const std::string& id) {
  const LaunchRun* r = launches ? launches->runOf(id) : nullptr;
  if (!r || r->state != "wait" || !runWait.count(id)) throw std::runtime_error("it does not wait any more: it cannot be taken back");
  runWait.erase(id); runShown.erase(id); launches->clearRun(id);
  logEvent("run", "the page " + id + ": the press was taken back; nothing was run");
  pushMeta();
}

void D::runTick() {
  if (!launches || runWait.empty()) { if (runTimer) { clearTimer(runTimer); runTimer = 0; } return; }
  std::vector<std::string> ids; for (const auto& kv : runWait) ids.push_back(kv.first);
  for (const std::string& id : ids) {
    const auto it = runWait.find(id);
    if (it == runWait.end() || it->second.closing) continue;
    const LaunchPage* p = launches->page(id);
    if (!p) { runWait.erase(it); launches->clearRun(id); logEvent("run", "the page " + id + " was taken away while it waited; nothing was run"); pushMeta(); continue; }
    if (!launches->runOf(id)) { runWait.erase(it); runShown.erase(id); logEvent("run", "the page " + id + " was made again while it waited: the press is taken back, nothing was run"); pushMeta(); continue; }
    Tile* t = runMaker(*p);
    if (t) {
      const std::string busy = runMakerBusy(*t);
      LaunchRun r = *launches->runOf(id);
      if (r.note != busy) { r.note = busy; launches->setRun(id, r); pushMeta(); }
      if (!busy.empty()) { it->second.idleAt = 0; continue; }
      if (!it->second.idleAt) { it->second.idleAt = now(); continue; }
      if (now() - it->second.idleAt < kRunIdleMs) continue;
      it->second.closing = true;
      r.state = "closing"; launches->setRun(id, r);
      logEvent("run", "the page " + id + ": its session " + runShort(t->s.id) + " is idle, its tile is closed");
      closeTile(t->s.id, [this, id] { runClosed(id); });
      continue;
    }
    runClosed(id);                                     // (closed by hand meanwhile)
  }
}
void D::runClosed(const std::string& id) {
  const auto it = runWait.find(id);
  if (down || it == runWait.end()) return;
  const RunPlan plan = it->second;
  runWait.erase(it);
  try { runSpawn(id, plan); } catch (const std::exception& e) { logEvent("run", "the page " + id + ": " + e.what()); }
}

std::string D::runSpawn(const std::string& id, const RunPlan& plan) {
  LaunchRun r; if (const LaunchRun* had = launches->runOf(id)) r = *had;
  auto failed = [&](const std::string& why) { r.state = "failed"; r.note = "nothing was run: " + why; r.endedAt = now(); launches->setRun(id, r); pushMeta(); throw std::runtime_error(why); };
  SpawnSpec sp; sp.kind = "shell"; sp.cwd = plan.cwd; sp.runFile = plan.file; sp.runArgs = plan.args;
  std::string tid;
  try { tid = spawnTile(sp, nullptr); } catch (const std::exception& e) { failed(e.what()); }
  Tile* t = tileById(tid);
  if (!t || !t->pty) failed("its terminal did not start");
  t->s.userTitle = plan.title; t->oneRun = true; t->runPage = id; t->runRows = plan.rows; t->runTool = plan.tool;
  r.state = "running"; r.note.clear(); r.tile = tid;
  launches->setRun(id, r);
  logEvent("run", "the page \"" + plan.page + "\" (" + id + ") runs in tile " + id8(tid));
  pushMeta();
  return tid;
}
// its process has ended by itself
void D::runEnded(Tile& t, int code) {
  if (t.runPage.empty() || !launches) return;
  const std::string id = t.runPage; t.runPage.clear();
  const runpage::End e = runpage::ended(code, t.runRows, t.runTool);
  LaunchRun r; if (const LaunchRun* had = launches->runOf(id)) r = *had;
  r.state = e.ok ? "done" : "failed"; r.note = e.text; r.endedAt = now();
  t.runOk = e.ok; t.runWord = e.word;
  launches->setRun(id, r);
  logEvent("run", "the page " + id + ": " + e.text + " (exit code " + std::to_string(code) + ")");
}
// its tile was closed, or started again as a plain terminal, while it ran
void D::runCut(Tile& t) {
  if (t.runPage.empty() || !launches) return;
  const std::string id = t.runPage; t.runPage.clear();
  LaunchRun r; if (const LaunchRun* had = launches->runOf(id)) r = *had;
  r.state = "stopped"; r.note = "its tile was closed while it ran: how far it got is not known"; r.endedAt = now();
  launches->setRun(id, r);
  logEvent("run", "the page " + id + ": its tile was closed while it ran");
}

// meta.launches, a run page: the look and the maker as they are now (the record only asked)
void D::runMeta(json& page) const {
  const LaunchPage* p = launches->page(js::str(js::get(page, "id")));
  if (!p) return;
  const Tile* t = runMaker(*p);
  page["maker"] = t ? json(boardTitle(*t)) : json();
  page["off"] = js::get(settings, "sessionsMayRunPages") == json(false);
  page["look"] = p->calm && sm.env->os() == "win32" ? "cleanup" : "any";   // (the asks tile's row; the pane goes by runShow, which reads the files now)
}
std::string D::plainTitle(const std::string& s) { std::string o = s; for (char& c : o) if ((unsigned char)c < 0x20) c = ' '; if (o.size() > 120) { size_t n = 120; while (n > 0 && ((unsigned char)o[n] & 0xC0) == 0x80) n--; o.resize(n); } return o; }

}}  // namespace deck::core
