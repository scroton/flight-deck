// core/test/deck/owntiles_scenarios.cpp - the deck around a web tile and a program tile (core/deck/deck_own.cpp): the two
// lists in Settings, a page without a process, a program's start, end, Enter, title and bell, what is saved, and that no
// phone and no remote desk ever gets anything of them. On fake seams: nothing is started. Section deck (Windows, POSIX).
#include "t.hpp"
#include "fakes.hpp"
#include "rig.hpp"
#include "../../deck/deck.hpp"
#include "../../deck/links.hpp"
#include "../../deck/onedeck.hpp"

namespace {

template <class F> void scenario(const char* name, F f) {
  began(name);
  try { f(); } catch (const std::exception& e) { const std::string after = lastCheck; check(std::string(name) + ": ran to its end", false, std::string(e.what()) + " - after: " + after); }
}
std::string nodeExe() { return P("C:\\Windows\\") + (fake::posix() ? "node" : "node.exe"); }
// a computer with one program on its PATH, one folder, and a mark of the session the deck was started from
void prep(Rig& r) {
  r.env.env.emplace_back("PATH", P("C:\\Windows")); r.env.env.emplace_back("CLAUDE_X", "inherited");
  r.files.put(nodeExe(), "MZ"); r.files.dirs.insert(P("C:\\work"));
}
json webRow(const std::string& id, const std::string& name, const std::string& url) { json o = json::object(); o["id"] = id; o["name"] = name; o["url"] = url; return o; }
json progRow(const std::string& id, const std::string& name, const std::vector<std::string>& args, const std::string& command = "node", const std::string& cwd = "", bool remote = false) {
  json o = json::object(); o["id"] = id; o["name"] = name; o["command"] = command; o["args"] = json::array(); for (const std::string& a : args) o["args"].push_back(a);
  o["cwd"] = cwd; o["remote"] = remote; return o;
}
json rowsOf(const std::vector<json>& rows) { json a = json::array(); for (const json& r : rows) a.push_back(r); return a; }
json one(const json& v) { json a = json::array(); a.push_back(v); return a; }                 // a call's arguments: one
json two(const json& v, const json& w) { json a = one(v); a.push_back(w); return a; }
json save(Rig& r, ClientId c, const json& web, const json& programs) {
  json s = json::object(); if (!web.is_null()) s["webTiles"] = web; if (!programs.is_null()) s["programTiles"] = programs;
  return r.call(c, "saveSettings", one(s));
}
json ownSpec(const std::string& kind, const std::string& id) { json s = json::object(); s["kind"] = kind; s["ownId"] = id; return s; }
std::string open(Rig& r, ClientId w, const std::string& kind, const std::string& id) { return str(r.res(w, "newTile", one(ownSpec(kind, id)))); }
void input(Rig& r, ClientId c, const std::string& id, const std::string& d) { json f = json::object(); f["t"] = "input"; f["id"] = id; f["d"] = d; r.send(c, f); }
void attach(Rig& r, ClientId c, const std::string& id) { json f = json::object(); f["t"] = "attach"; f["id"] = id; r.send(c, f); }
void shown(Rig& r, ClientId c, const std::string& id) { json f = json::object(); f["t"] = "shown"; f["ids"] = one(id); f["hidden"] = false; r.send(c, f); }
void layoutOf(Rig& r, ClientId c, const std::string& id) { json f = json::object(); f["t"] = "layout"; f["layout"] = json::object(); f["layout"][id] = one(1); r.send(c, f); }
void resize(Rig& r, ClientId c, const std::string& id, int cols, int rows) { json f = json::object(); f["t"] = "resize"; f["id"] = id; f["cols"] = cols; f["rows"] = rows; r.send(c, f); }
void ends(Rig& r, fake::Pty* p, uint32_t code) { r.ptys.exits.emplace_back(p->token, code); r.pump(); }
size_t times(const std::string& in, const std::string& what) { size_t n = 0; for (size_t at = in.find(what); at != std::string::npos; at = in.find(what, at + what.size())) n++; return n; }
bool has(const std::string& in, const std::string& what) { return in.find(what) != std::string::npos; }
const char* const ENDED3 = "[claude-deck] the program has ended (exit code 3). Press Enter to start it again.";

void testNoLists() {
  Rig r; prep(r); const ClientId w = r.boot();
  const json m = r.fresh();
  check("own tiles: no lists: no key in the meta, none in the settings", !m.contains("webTiles") && !m.contains("programTiles") && !r.res(w, "getSettings").contains("webTiles") && !has(r.files.get(P("C:\\state\\settings.json")), "programTiles"));
  const json a = r.call(w, "newTile", one(ownSpec("web", "x"))), b = r.call(w, "newTile", one(ownSpec("program", "x")));
  check("own tiles: no lists: a new one of either kind is refused, no tile made", a["t"] == "err" && has(str(a["error"]), "is not in Settings") && b["t"] == "err" && has(str(b["error"]), "is not in Settings") && r.fresh()["tiles"].empty() && r.ptys.spawned.empty(), a.dump() + b.dump());
  r.deck->shutdown();
}

void testSaveLists() {
  Rig r; prep(r); const ClientId w = r.boot();
  json a = save(r, w, rowsOf({ webRow("", "Calendar", "https://a.example/app"), webRow("", "Board", "https://b.example/") }), rowsOf({ progRow("", "Chat", { "chat.mjs", "a b" }) }));
  json s = r.res(w, "getSettings");
  const std::string id = str(s["webTiles"][0]["id"]), id2 = str(s["webTiles"][1]["id"]);
  check("own tiles: a save gives each row an id of its own", a["t"] == "ok" && !id.empty() && !id2.empty() && id != id2 && !str(s["programTiles"][0]["id"]).empty(), s["webTiles"].dump());
  check("own tiles: the lists are in settings.json", r.files.getJson(P("C:\\state\\settings.json"))["webTiles"] == s["webTiles"]);
  const json m = r.fresh();
  check("own tiles: the meta has names and ids alone", m["webTiles"].size() == 2 && m["webTiles"][0].size() == 2 && m["webTiles"][0]["id"] == id && m["webTiles"][0]["name"] == "Calendar" && m["programTiles"][0].size() == 2 && !has(m.dump(), "chat.mjs") && !has(m.dump(), "a.example"));
  save(r, w, rowsOf({ webRow(id, "Diary", "https://c.example/"), webRow(id2, "Board", "https://b.example/") }), json());
  s = r.res(w, "getSettings");
  check("own tiles: a renamed row with another address keeps its id; a list that was not sent stays", s["webTiles"][0]["id"] == id && s["webTiles"][0]["name"] == "Diary" && s["programTiles"].size() == 1, s["webTiles"].dump());
  // one row that may not be kept refuses the whole save
  json bad = json::object(); bad["fontSize"] = 21; bad["webTiles"] = rowsOf({ webRow(id, "Diary", "http://c.example/") }); bad["programTiles"] = json::array();
  a = r.call(w, "saveSettings", one(bad));
  const json after = r.res(w, "getSettings");
  check("own tiles: an http address refuses the whole save, by its row's name", a["t"] == "err" && str(a["error"]) == "\"Diary\": the address must start with https://", a.dump());
  check("own tiles: ...and nothing at all was changed", after["fontSize"] == s["fontSize"] && after["webTiles"] == s["webTiles"] && after["programTiles"] == s["programTiles"]);
  save(r, w, json::array(), json::array());
  check("own tiles: both lists emptied: no key is left", !r.res(w, "getSettings").contains("webTiles") && !r.files.getJson(P("C:\\state\\settings.json")).contains("programTiles") && !r.fresh().contains("webTiles"));
  r.deck->shutdown();
}

void testHandEdited() {
  Rig r; prep(r);
  json s = json::object(); s["webTiles"] = rowsOf({ webRow("", "No id", "https://a.example/"), webRow("w1", "Bad", "ftp://a.example/") }); s["programTiles"] = "nonsense";
  r.files.put(P("C:\\state\\settings.json"), s.dump());
  const ClientId w = r.boot();
  const json got = r.res(w, "getSettings");
  check("own tiles: a hand-edited file: a row without an id gets one, saved; what may not be kept is left out and said", got["webTiles"].size() == 1 && !str(got["webTiles"][0]["id"]).empty() && !got.contains("programTiles")
    && r.files.getJson(P("C:\\state\\settings.json"))["webTiles"] == got["webTiles"] && r.log.count("left out") == 2, r.log.all().substr(0, 500));
  r.deck->shutdown();
}

void testWeb() {
  Rig r; prep(r); const ClientId w = r.boot();
  save(r, w, rowsOf({ webRow("w1", "Calendar", "https://a.example/app") }), json());
  const std::string id = open(r, w, "web", "w1");
  json t = r.tile(id);
  check("web tile: made with no process", !id.empty() && r.ptys.spawned.empty() && t["kind"] == "web" && t["ownId"] == "w1" && t["webUrl"] == "https://a.example/app", t.dump().substr(0, 400));
  check("web tile: idle, fresh, named by its row, no folder, nothing wrong", t["status"] == "idle" && t["fresh"] == true && t["title"] == "Calendar" && t["cwd"] == "" && t["exited"] == false && !t.contains("ownProblem"));
  save(r, w, rowsOf({ webRow("w1", "Diary", "https://b.example/") }), json());
  t = r.tile(id);
  check("web tile: a renamed row renames it, and its address follows the row", t["title"] == "Diary" && t["webUrl"] == "https://b.example/");
  r.call(w, "refreshTile", one(id), 300); r.call(w, "restartTile", one(id), 300);
  const json slept = r.call(w, "sleepTile", one(id), 300), woke = r.call(w, "wakeTile", one(id), 600);
  input(r, w, id, "\r"); resize(r, w, id, 80, 24); r.advance(1000);
  t = r.tile(id);
  check("web tile: refresh, restart, sleep, wake, Enter and a size start nothing and change nothing", r.ptys.spawned.empty() && slept["result"] == false && woke["result"] == false && t["status"] == "idle" && t["asleep"] == false && t["fresh"] == true, t.dump().substr(0, 400));
  r.res(w, "renameTile", two(id, "Mine"));
  check("web tile: the person's own name wins", r.tile(id)["title"] == "Mine");
  save(r, w, json::array(), json());
  t = r.tile(id);
  check("web tile: its row removed: it stays, says so, and has no address", t["ownProblem"] == "removed in Settings" && t["webUrl"] == "");
  r.call(w, "closeTile", one(id), 300);
  check("web tile: closed", r.tile(id).is_null());
  r.deck->shutdown();
}

void testProgram() {
  Rig r; prep(r); const ClientId w = r.boot();
  save(r, w, json(), rowsOf({ progRow("p1", "Chat", { "chat.mjs", "two words" }, "node", P("C:\\work")) }));
  json spec = ownSpec("program", "p1"); spec["command"] = "evil"; spec["args"] = one("evil"); spec["cwd"] = P("C:\\evil"); spec["cols"] = 90; spec["rows"] = 25;
  const std::string id = str(r.res(w, "newTile", one(spec)));
  check("program tile: one process started", !id.empty() && r.ptys.spawned.size() == 1);
  const PtySpawn sp = r.ptys.spawned.empty() ? PtySpawn() : r.ptys.spawned.back();
  check("program tile: the program found on the PATH, its arguments as a list, its folder; nothing of the call's own", sp.file == nodeExe() && sp.args == std::vector<std::string>{ "chat.mjs", "two words" } && sp.cwd == P("C:\\work") && sp.cols == 90 && sp.rows == 25, sp.file + " | " + sp.cwd);
  check("program tile: its environment: its tile and the state file", hasEnv(sp.env, "CLAUDE_DECK_TILE", id) && !noEnv(sp.env, "CLAUDE_DECK_STATE"));
  check("program tile: ...and no folder, key or link of the deck's, nor a session's marks", noEnv(sp.env, "CLAUDE_DECK_USERDATA") && noEnv(sp.env, kLinksKeyEnv) && noEnv(sp.env, kLinksProofEnv) && noEnv(sp.env, kLinksDirEnv) && noEnv(sp.env, "CLAUDE_X"));
  json t = r.tile(id);
  check("program tile: status shell, its row's name; no folder, command or argument in the meta", t["kind"] == "program" && t["status"] == "shell" && t["title"] == "Chat" && t["cwd"] == "" && t["ownId"] == "p1" && !t.contains("webUrl") && !has(t.dump(), "chat.mjs") && !has(t.dump(), "work"), t.dump().substr(0, 400));

  // ---- it ends: said in the tile, once, never started again by the deck
  attach(r, w, id);
  fake::Pty* p = r.ptys.last();
  r.feed(p, "READY\x1b[?1049h\x1b[?1000h");
  size_t from = r.out[w].size();
  ends(r, p, 3); r.advance(5000);
  std::string d = r.data(w, id, from);
  t = r.tile(id);
  check("program tile: at its end no exit frame; the line with its code, once, after the terminal was put straight", r.count(w, "exit", id) == 0 && times(d, ENDED3) == 1 && d.find("\x1b[?1049l") < d.find(ENDED3) && d.find("\x1b[?1000l") < d.find(ENDED3), json(d).dump());
  check("program tile: the meta says exited, 3; no alternate screen, no mouse", t["exited"] == true && t["exitCode"] == 3 && t["altScreen"] == false && t["mouseOn"] == false && t["status"] == "off");
  from = r.out[w].size(); attach(r, w, id);
  check("program tile: a later attach has the line in its replay", times(r.data(w, id, from, true), ENDED3) == 1);
  input(r, w, id, "x"); input(r, w, id, "\r\n"); r.advance(500);
  check("program tile: any other key does nothing", r.ptys.spawned.size() == 1);
  save(r, w, json(), rowsOf({ progRow("p1", "Chat", { "other.mjs" }) }));
  input(r, w, id, "\r"); input(r, w, id, "\r"); r.advance(500);
  check("program tile: Enter starts it once, with its row as it is now; a second Enter is typed into it", r.ptys.spawned.size() == 2 && r.ptys.spawned.back().args == std::vector<std::string>{ "other.mjs" } && r.ptys.last()->typed() == "\r" && r.tile(id)["status"] == "shell");
  const std::string shell = r.shell(w);
  check("program tile: a row with no folder starts where a terminal tile starts", r.ptys.spawned[1].cwd == r.ptys.spawned.back().cwd, r.ptys.spawned[1].cwd);
  // refresh: ended and started again; closed: ended at once, no Ctrl+C
  fake::Pty* q = nullptr; for (auto& kv : r.ptys.live) if (kv.second->spec.file == nodeExe()) q = kv.second;
  const uint64_t tok = q ? q->token : 0;
  r.call(w, "refreshTile", one(id), 500);
  check("program tile: refresh ends the program and starts it again", r.ptys.wasKilled(tok) && r.ptys.spawned.size() == 4 && r.ptys.spawned.back().file == nodeExe() && r.tile(id)["status"] == "shell");
  q = r.ptys.last(); const uint64_t tok2 = q->token;
  r.call(w, "closeTile", one(id));
  check("program tile: closed at once, with no Ctrl+C", r.ptys.wasKilled(tok2));
  r.advance(500);
  check("program tile: ...and gone", r.tile(id).is_null() && !r.tile(shell).is_null());
  r.deck->shutdown();
}

void testProgramFails() {
  Rig r; prep(r); r.opt.allowClaude = true; const ClientId w = r.boot();
  save(r, w, json(), rowsOf({ progRow("p1", "Chat", { "SECRETARG" }), progRow("p2", "Gone", { "SECRETARG" }, "nothere"), progRow("p3", "Folder", { "SECRETARG" }, "node", P("C:\\missing")) }));
  auto said = [&](const std::string& id) { const size_t from = r.out[w].size(); attach(r, w, id); return r.data(w, id, from, true); };
  r.ptys.failNext = "boom";
  const std::string a = open(r, w, "program", "p1");
  json t = r.tile(a);
  check("program fails: the system refused it: the tile is there and says so, with Enter to try again", !a.empty() && has(said(a), "could not be started: boom Press Enter to try again.") && t["exited"] == true && t["exitCode"].is_null() && t["ownProblem"] == "not started", json(said(a)).dump());
  input(r, w, a, "\r");
  check("program fails: Enter starts it, and nothing is wrong any more", r.ptys.spawned.size() == 1 && !r.tile(a).contains("ownProblem") && r.tile(a)["status"] == "shell");
  const std::string b = open(r, w, "program", "p2"), c = open(r, w, "program", "p3");
  check("program fails: not on this computer: said by its name", has(said(b), "\"nothere\" was not found on this computer (looked through the PATH)"), json(said(b)).dump());
  check("program fails: its folder is not there: said", has(said(c), "the folder " + P("C:\\missing") + " is not there."), json(said(c)).dump());
  // its row removed while it runs: it runs on; at its next start it says so and is not started
  save(r, w, json(), json::array());
  check("program fails: a removed row: the tile stays and says so", r.tile(a)["ownProblem"] == "removed in Settings" && r.tile(a)["title"] == "Chat" && r.tile(a)["status"] == "shell");
  const json e = r.call(w, "refreshTile", one(a), 500);
  check("program fails: ...a refresh ends it and says why it is not started", e["t"] == "ok" && has(said(a), "this program was removed in Settings. Close the tile.") && !has(said(a), "Press Enter"), json(said(a)).dump());
  input(r, w, a, "\r"); r.advance(500);
  check("program fails: nothing else was ever started, no session either", r.ptys.spawned.size() == 1);
  check("program fails: no argument in the log", !has(r.log.all(), "SECRETARG"), r.log.all());
  r.deck->shutdown();
}

void testProgramQuiet() {
  Rig r; prep(r); const ClientId w = r.boot();
  save(r, w, rowsOf({ webRow("w1", "Page", "https://a.example/") }), rowsOf({ progRow("p1", "Chat", {}) }));
  const std::string id = open(r, w, "program", "p1"), page = open(r, w, "web", "w1");
  const uint64_t tok = r.ptys.lastToken;
  input(r, w, id, "hello"); r.res(w, "userInput", one(id));
  json m = r.fresh();
  check("program tile: typed into, it does not hold up a restart when quiet", m["restart"]["blockers"].empty(), m["restart"].dump());
  check("program tile: a close asks once it was typed into", r.tile(id)["fresh"] == false && r.tile(page)["fresh"] == true);
  check("program tile: a quit counts it with what comes back", r.deck->liveTiles().first == 1 && r.deck->liveTiles().second == 0);
  check("program tile: sleep is refused", r.call(w, "sleepTile", one(id), 300)["result"] == false && r.tile(id)["asleep"] == false);
  r.procs.used = 97; r.procs.limit = 100;
  r.advance(45 * 60000);
  check("program tile: an idle hour under memory pressure puts neither tile to sleep", !r.ptys.wasKilled(tok) && r.tile(id)["status"] == "shell" && r.tile(page)["asleep"] == false);
  r.deck->shutdown();
}

void testTitleAndBell() {
  Rig r; prep(r); const ClientId w = r.boot();
  save(r, w, json(), rowsOf({ progRow("p1", "Chat", {}) }));
  const std::string id = open(r, w, "program", "p1");
  fake::Pty* p = r.ptys.last();
  r.feed(p, "\x1b]0;(3) general\x07");
  check("program title: read by the core while no window shows the tile; no bell in it", r.tile(id)["title"] == "(3) general" && r.tile(id)["attention"] == false);
  r.feed(p, "\x1b]0;\x07");
  check("program title: an empty one gives the row's name back", r.tile(id)["title"] == "Chat");
  r.feed(p, "ding\x07");
  check("program bell: marks the tile", r.tile(id)["attention"] == true && r.notes.toasts.empty());
  r.advance(1000); r.res(w, "userInput", one(id));
  check("program bell: until something is typed", r.tile(id)["attention"] == false);
  shown(r, w, id); r.deck->windowState(w, true, true); r.advance(1000);
  r.feed(p, "ding\x07");
  check("program bell: not while a focused window shows it", r.tile(id)["attention"] == false);
  r.deck->windowState(w, true, false); r.feed(p, "ding\x07");
  check("program bell: that window not focused: marked", r.tile(id)["attention"] == true);
  r.res(w, "renameTile", two(id, "Mine")); r.feed(p, "\x1b]0;other\x07");
  check("program title: the person's own name wins", r.tile(id)["title"] == "Mine");
  r.deck->shutdown();
}

void testKept() {
  Rig r; prep(r); const ClientId w = r.boot();
  save(r, w, rowsOf({ webRow("w1", "Calendar", "https://a.example/app") }), rowsOf({ progRow("p1", "Chat", { "chat.mjs" }, "node", P("C:\\work")) }));
  const std::string page = open(r, w, "web", "w1"), chat = open(r, w, "program", "p1");
  r.res(w, "setGroup", two(page, "mine")); r.res(w, "pin", two(chat, true)); r.res(w, "renameTile", two(chat, "Talk"));
  const std::string file = r.files.get(P("C:\\state\\tiles.json"));
  check("own tiles kept: tiles.json names the rows, and has no address, command, argument or folder", has(file, "\"w1\"") && has(file, "\"p1\"") && !has(file, "a.example") && !has(file, "node") && !has(file, "chat.mjs") && !has(file, "work"), file.substr(0, 600));
  for (const bool rowsThere : { true, false }) {
    Rig n; prep(n); n.files.files = r.files.files; n.files.dirs = r.files.dirs;
    if (!rowsThere) { json s = n.files.getJson(P("C:\\state\\settings.json")); s.erase("webTiles"); s.erase("programTiles"); n.files.put(P("C:\\state\\settings.json"), s.dump()); }
    n.boot(); n.advance(3000);
    const json a = n.tile(page), b = n.tile(chat);
    const std::string say = rowsThere ? "own tiles kept: the next start" : "own tiles kept: the next start with both rows removed";
    check(say + ": both are back, with group, pin and names", a.is_object() && b.is_object() && a["group"] == "mine" && a["title"] == "Calendar" && b["pinned"] == true && b["title"] == "Talk" && a["ownId"] == "w1" && b["ownId"] == "p1", a.dump().substr(0, 300));
    if (rowsThere) check(say + ": the program runs again, the page has its address", n.ptys.spawned.size() == 1 && n.ptys.spawned[0].file == nodeExe() && a["webUrl"] == "https://a.example/app" && b["status"] == "shell");
    else check(say + ": nothing is started, both say why", n.ptys.spawned.empty() && a["ownProblem"] == "removed in Settings" && b["ownProblem"] == "removed in Settings");
    n.deck->shutdown();
  }
  r.deck->shutdown();
}

// THE RULE: nothing of these tiles in any frame a phone or a remote desk is sent (a marker in every name, address,
// argument, group and byte of output; the tiles' ids too)
void testRemotesGetNothing() {
  Rig r; prep(r); const ClientId w = r.boot();
  save(r, w, rowsOf({ webRow("w1", "MARKWEB", "https://markurl.example/") }), rowsOf({ progRow("p1", "MARKPROG", { "MARKARG" }) }));
  const std::string page = open(r, w, "web", "w1"), prog = open(r, w, "program", "p1");
  fake::Pty* p = r.ptys.last();
  const std::string term = r.shell(w);
  r.res(w, "setGroup", two(page, "MARKGROUP")); r.res(w, "setGroup", two(prog, "MARKGROUP")); r.res(w, "setGroup", two(term, "open"));
  { json tf = r.tilesFile(); tf["deskLayout"] = json::object(); tf["deskLayout"][prog] = one(1); tf["deskLayout"][term] = one(2); r.files.put(P("C:\\state\\tiles.json"), tf.dump()); }
  const ClientId ph = r.deck->addRemote(), dk = r.deck->addRemote(true);
  const json init = r.call(dk, "deskInit");
  check("own tiles, remote: a saved desk layout comes back without them", init["t"] == "ok" && init["result"]["layout"].size() == 1 && init["result"]["layout"].contains(term), init["result"]["layout"].dump());
  const size_t before = p->typed().size(), sizes = p->resizes.size();
  for (const ClientId c : { ph, dk }) {
    for (const std::string& id : { page, prog }) {
      attach(r, c, id); input(r, c, id, "from afar"); resize(r, c, id, 44, 22); shown(r, c, id); layoutOf(r, c, id);
      for (const char* fn : { "closeTile", "restartTile", "refreshTile", "sleepTile", "wakeTile", "transcript", "sessionHtml", "pasteImage", "input", "userInput", "resize", "nudge", "holdAdd", "pauseTile" }) {
        const json e = r.call(c, fn, two(id, 80));
        check(std::string("own tiles, remote: ") + fn + ": no such session", e["t"] == "err" && e["error"] == "no such session", e.dump());
      }
      check("own tiles, remote: rename, pin, group: no such session", r.call(c, "renameTile", two(id, "x"))["t"] == "err" && r.call(c, "pin", two(id, true))["t"] == "err" && r.call(c, "setGroup", two(id, "x"))["t"] == "err" && r.call(c, "connectTiles", two(term, id))["error"] == "no such session");
    }
    for (const char* kind : { "web", "program" }) {
      json s = ownSpec(kind, kind[0] == 'w' ? "w1" : "p1"); s["command"] = "evil"; s["url"] = "https://evil.example/";
      const json e = r.call(c, "newTile", one(s));
      check(std::string("own tiles, remote: a new ") + kind + " tile is refused", e["t"] == "err" && str(e["error"]) == "these tiles are opened on the deck's own computer", e.dump());
    }
    const json got = r.res(c, "getSettings");
    check("own tiles, remote: getSettings has neither list", got.is_object() && !got.contains("webTiles") && !got.contains("programTiles"));
    const json saved = save(r, c, rowsOf({ webRow("w1", "theirs", "https://evil.example/") }), json::array());
    check("own tiles, remote: a save with both lists changes neither, and answers neither", saved["t"] == "ok" && !saved["result"].contains("webTiles") && !saved["result"].contains("programTiles")
      && r.res(w, "getSettings")["webTiles"][0]["name"] == "MARKWEB" && r.res(w, "getSettings")["programTiles"].size() == 1);
  }
  r.feed(p, "MARKOUT\x1b]0;MARKTITLE\x07\x07"); r.advance(2500);
  check("own tiles, remote: nothing they typed or sized reached the program", p->typed().size() == before && p->resizes.size() == sizes);
  ends(r, p, 3); r.advance(2500);
  input(r, w, prog, "\r"); r.advance(2500);
  r.call(w, "refreshTile", one(prog), 2500);
  // a desk that saves its groups: the name it was never told stays
  const json groups = r.res(dk, "setGroups", one(rowsOf({ "open", "new" })));
  check("own tiles, remote: a desk's setGroups keeps the group it was not told of, and is not told", groups == rowsOf({ "open", "new" }) && r.tile(page)["group"] == "MARKGROUP" && has(r.fresh()["groups"].dump(), "MARKGROUP"), groups.dump() + r.fresh()["groups"].dump());
  r.advance(2500);
  for (const ClientId c : { ph, dk }) {
    std::string all; for (const json& f : r.out[c]) all += f.dump(-1, ' ', false, json::error_handler_t::replace) + "\n";
    const char* const who = c == ph ? "the phone" : "the desk";
    check(std::string("own tiles, remote: metas did come to ") + who, r.count(c, "meta") > 0 && has(all, term));
    for (const std::string& m : { std::string("MARK"), std::string("markurl"), page, prog, std::string("webTiles"), std::string("programTiles"), std::string("ownId") })
      check(std::string("own tiles, remote: never in a frame to ") + who + ": " + m, !has(all, m), all.substr(all.find(m) == std::string::npos ? 0 : all.find(m) > 200 ? all.find(m) - 200 : 0, 500));
  }
  check("own tiles, remote: this computer's window has them all", !r.tileIn(r.meta(w), page).is_null() && !r.tileIn(r.meta(w), prog).is_null());
  // the group's last tile closed: its name stays this computer's, now and at the next start
  {
    Rig k; prep(k); const ClientId kw = k.boot();
    save(k, kw, rowsOf({ webRow("w1", "Page", "https://a.example/") }), json());
    const std::string only = open(k, kw, "web", "w1");
    k.res(kw, "setGroup", two(only, "MARKGONE")); k.res(kw, "setGroup", two(k.shell(kw), "open"));
    k.call(kw, "closeTile", one(only), 500);
    const ClientId late = k.deck->addRemote();
    const std::string sent = k.lastOf(late, "init")["meta"]["groups"].dump();
    check("own tiles, remote: a group whose only tile was closed is not named", has(sent, "open") && !has(sent, "MARKGONE") && has(k.fresh()["groups"].dump(), "MARKGONE"), sent);
    Rig n; prep(n); n.files.files = k.files.files; n.files.dirs = k.files.dirs;
    n.boot();
    const ClientId first = n.deck->addRemote();
    const std::string again = n.lastOf(first, "init")["meta"]["groups"].dump();
    check("own tiles, remote: nor in the first meta of the next start", has(again, "open") && !has(again, "MARKGONE"), again);
    n.deck->shutdown();
    k.deck->shutdown();
  }
  // "the phone drives": the office is not locked out of a tile no phone can ever see
  r.call(w, "setDriver", one("phone"));
  fake::Pty* q = nullptr; for (auto& kv : r.ptys.live) if (kv.second->spec.file == nodeExe()) q = kv.second;
  if (q) { input(r, w, prog, "typed here"); resize(r, w, prog, 70, 20); r.advance(300); }
  check("own tiles: with \"the phone drives\" the office still types into its own program and sizes it", q && has(q->typed(), "typed here") && q->cols() == 70 && r.events(w, "input:refused").empty());
  r.deck->shutdown();
}

void testTickedProgram() {
  Rig r; prep(r); const ClientId w = r.boot();
  save(r, w, json(), rowsOf({ progRow("p1", "Chat", { "chat.mjs" }, "node", "", true) }));
  const std::string id = open(r, w, "program", "p1");
  r.feed(r.ptys.last(), "READY");
  const ClientId ph = r.deck->addRemote();
  json t = Rig::tileIn(r.lastOf(ph, "init")["meta"], id);
  check("ticked program: a phone has it as a plain terminal, with its name", t["kind"] == "shell" && t["title"] == "Chat" && !t.contains("ownId") && !t.contains("ownProblem"), t.dump().substr(0, 300));
  check("ticked program: the lists stay here, and no phone makes one", !r.lastOf(ph, "init")["meta"].contains("programTiles") && r.call(ph, "newTile", one(ownSpec("program", "p1")))["t"] == "err");
  attach(r, ph, id);
  check("ticked program: attached, it has the replay", has(r.data(ph, id), "READY"));
  input(r, ph, id, "hi");
  check("ticked program: what the phone types arrives", has(r.ptys.last()->typed(), "hi"));
  ends(r, r.ptys.last(), 3);
  check("ticked program: its end is said there too, with no exit frame", has(r.data(ph, id), ENDED3) && r.count(ph, "exit", id) == 0);
  input(r, ph, id, "\r"); r.advance(300);
  check("ticked program: Enter on the phone starts it again", r.ptys.spawned.size() == 2);
  // the tick goes off while the phone has it open
  save(r, w, json(), rowsOf({ progRow("p1", "Chat", { "chat.mjs" }) }));
  const size_t from = r.out[ph].size();
  r.feed(r.ptys.last(), "LATER"); input(r, ph, id, "still?"); input(r, w, id, "mine"); r.advance(2500);
  check("ticked program: the tick off: not a byte more, and nothing of the phone's goes in", r.data(ph, id, from).empty() && !has(r.ptys.last()->typed(), "still?"));
  check("ticked program: ...it is gone from the phone's meta", Rig::tileIn(r.lastOf(ph, "meta")["meta"], id).is_null());
  check("ticked program: ...and the office types at once", has(r.ptys.last()->typed(), "mine") && r.events(w, "input:refused").empty());
  r.deck->shutdown();
}

void testCtlSkips() {
  Rig r; prep(r); r.opt.allowClaude = true; const ClientId w = r.boot();
  const std::string c = r.claude(w);
  fake::Pty* p = r.ptys.last(); std::string key; for (const auto& kv : p->spec.env) if (kv.first == kLinksKeyEnv) key = kv.second;
  const std::string sid = str(r.tile(c)["sessionId"]);
  r.transcript(T_DIR, sid, "the cleaner", "hi"); r.record(T_DIR, p->pid(), sid, "busy"); r.advance(2100);
  json s = json::object(); s["sessionsMayManage"] = true; s["webTiles"] = rowsOf({ webRow("w1", "Calendar", "https://a.example/") }); s["programTiles"] = rowsOf({ progRow("p1", "Chat", {}), progRow("p2", "Clock", {}, "node", "", true) });
  r.call(w, "saveSettings", one(s));
  const std::string page = open(r, w, "web", "w1"), chat = open(r, w, "program", "p1"), clock = open(r, w, "program", "p2");
  int n = 0;
  auto ask = [&](json req) {
    const std::string base = P("C:\\state\\links\\") + c + ".17647956" + std::to_string(10000 + n++) + "-c1c2c3";
    req["tile"] = c; req["key"] = key; req["at"] = r.clock.t;
    r.files.put(base + ".request.json", req.dump()); r.advance(kLinksPollMs + 500);
    return r.files.getJson(base + ".result.json");
  };
  json list = json::object(); list["op"] = "ctl.tiles";
  const json got = ask(list); const std::string note = str(got["note"]);
  check("own tiles, deck-ctl: the list a session gets has neither, but for a ticked program", got["ok"] == true && !has(note, page) && !has(note, chat) && !has(note, "Calendar") && has(note, clock) && has(note, c), got.dump().substr(0, 400));
  json close = json::object(); close["op"] = "ctl.close"; close["to"] = "Chat"; close["force"] = true;
  const json no = ask(close); close["to"] = page; const json no2 = ask(close);
  check("own tiles, deck-ctl: neither is found by its title or its id", no["ok"] == false && no2["ok"] == false && !r.tile(chat).is_null() && !r.tile(page).is_null(), no.dump() + no2.dump());
  r.deck->shutdown();
}

void testSharedLayout() {
  Rig r; prep(r); const ClientId w = r.boot();
  save(r, w, rowsOf({ webRow("w1", "MARKWEB", "https://markurl.example/") }), rowsOf({ progRow("p1", "MARKPROG", { "MARKARG" }) }));
  const std::string page = open(r, w, "web", "w1"), prog = open(r, w, "program", "p1"), term = r.shell(w);
  json f = json::object(); f["t"] = "layout"; f["layout"] = json::object(); f["layout"][page] = one(1); f["layout"][term] = one(2); r.send(w, f);
  r.res(w, "setGroup", two(prog, "mine"));
  const json own = r.tilesFile(), settings = r.files.getJson(P("C:\\state\\settings.json"));
  const json shared = onedeck::toShared(own, json::object(), json::object(), settings, "native", r.clock.t, 1, json());
  const std::string text = shared.dump();
  check("own tiles, shared layout: the file has neither tile, place nor list", !has(text, "MARK") && !has(text, "markurl") && !has(text, page) && !has(text, prog) && !has(text, "webTiles"), text.substr(0, 500));
  json theirs = shared; theirs["groups"] = json::array(); theirs["settings"]["webTiles"] = json::array();   // (a file an earlier deck wrote)
  const onedeck::Own back = onedeck::fromShared(theirs, own, settings);
  const std::string tiles = back.tilesJson.dump();
  check("own tiles, shared layout: an import keeps this deck's own two tiles, the group one is in, and both lists", has(tiles, page) && has(tiles, prog) && has(back.tilesJson["groups"].dump(), "mine") && back.settings["webTiles"] == settings["webTiles"] && back.settings["programTiles"] == settings["programTiles"], tiles.substr(0, 500));
  r.deck->shutdown();
}

}  // namespace

void testOwnTilesScenarios() {
  scenario("own tiles: no lists", testNoLists); scenario("own tiles: save", testSaveLists); scenario("own tiles: hand-edited", testHandEdited);
  scenario("web tile", testWeb); scenario("program tile", testProgram); scenario("program fails", testProgramFails); scenario("program quiet", testProgramQuiet); scenario("program title and bell", testTitleAndBell);
  scenario("own tiles: kept", testKept); scenario("own tiles: remotes get nothing", testRemotesGetNothing); scenario("ticked program", testTickedProgram);
  scenario("own tiles: deck-ctl", testCtlSkips); scenario("own tiles: shared layout", testSharedLayout);
}
