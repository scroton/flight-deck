// core/test/deck/runpage_scenarios.cpp - a page whose button runs commands (core/deck/runpage.hpp, deck_run.cpp) on the
// fakes: nothing is run here. What is checked hardest is what must NOT run: a text that changed, a row nobody read, a
// second press, a press from a phone, and the calm look for anything the clean-up tool does not check.
#include "t.hpp"
#include "fakes.hpp"
#include "rig.hpp"
#include "../../deck/deck.hpp"
#include "../../deck/hash.hpp"
#include "../../deck/runpage.hpp"
#include "../../session/jsutil.hpp"

#include <functional>

void testRunPageScenarios();

namespace {
namespace js = deck::session::js;

template <class F> void scenario(const char* name, F f) {
  began(name);
  try { f(); } catch (const std::exception& e) { const std::string after = lastCheck; check(std::string(name) + ": ran to its end", false, std::string(e.what()) + " - after: " + after); }
}

const std::string ID = "lp-run000000001";
std::string rec() { return P("C:\\launch\\") + ID + ".json"; }
std::string runDir() { return P("C:\\runs\\ONE"); }
std::string err(const json& r) { return str(js::get(r, "error")); }
json row(const char* dir, const char* what) { return { { "dir", dir }, { "tile", what }, { "does", "why it is needed" }, { "changes", "one folder goes" }, { "undo", "no" }, { "checked", "listed it, nothing uses it" } }; }
json record(double built, const std::string& by, bool close) {
  json j = { { "v", 1 }, { "id", ID }, { "kind", "run" }, { "run", runDir() }, { "title", "Two things a rule stops" }, { "why", "a rule stops the session" }, { "built", built }, { "close", close },
    { "sessions", json::array({ row("1", "Remove the old folder"), row("2", "Empty the cache") }) } };
  if (!by.empty()) j["by"] = by;
  return j;
}
void setup(Rig& a) {
  a.opt.allowClaude = true; a.opt.launchStateDir = P("C:\\launch");
  a.files.makeDirs(P("C:\\launch")); a.files.makeDirs(P("C:\\home"));
  a.files.put(runDir() + P("\\1\\COMMAND.txt"), "Remove-Item -LiteralPath 'C:\\old one'\r\n");
  a.files.put(runDir() + P("\\2\\COMMAND.txt"), "Write-Output 'it''s two'");
}
json page(Rig& r) { const json m = r.fresh(); for (const json& l : m["launches"]) if (l["id"] == ID) return l; return json(); }
const json BOTH = json::array({ "1", "2" });

void testTexts() {
  using runpage::commandProblem;
  check("run page: an ordinary command, also of several lines, can be shown", commandProblem("git -C 'C:\\x' branch -d a\n\n\tnext \xC3\xA9 \xE2\x80\x99").empty(), commandProblem("git -C 'C:\\x' branch -d a\n\n\tnext \xC3\xA9 \xE2\x80\x99"));
  check("run page: a mark that turns the text round is refused, by its number", commandProblem("del a\xE2\x80\xAE txt").find("U+202E") != std::string::npos);
  check("run page: a character nobody sees is refused (zero width, no-break blank, tag, escape, carriage return)", !commandProblem("a\xE2\x80\x8B" "b").empty() && !commandProblem("a\xC2\xA0" "b").empty()
    && !commandProblem("a\xF3\xA0\x81\x81").empty() && !commandProblem("a\x1b[2K").empty() && !commandProblem("a\rb").empty());
  check("run page: letters from right to left are refused (they swap the folders beside them), and two more kinds nobody sees", commandProblem("del C:\\w\\\xD7\x90\\\xD7\x91").find("right to left") != std::string::npos
    && !commandProblem("a\xD8\xA7").empty() && !commandProblem("a\xF0\x9D\x85\xB3").empty() && !commandProblem("a\xF0\x9B\xB2\xA0").empty());
  check("run page: bytes that are no text are refused", !commandProblem("a\xC3").empty() && !commandProblem("a\xED\xA0\x80").empty() && !commandProblem("\xC0\xAF").empty());
  check("run page: what pushes the rest out of sight is refused (a long blank, many empty lines)", !commandProblem("a" + std::string(41, ' ') + "b").empty() && !commandProblem("a\n\n\n\nb").empty() && !commandProblem("a\n \n \n \nb").empty());
  check("run page: an empty one and one too long to read are refused", !commandProblem(" \n").empty() && !commandProblem(std::string(4001, 'a')).empty() && commandProblem(std::string(4000, 'a')).empty());
  check("run page: the words beside it are drawn with what misleads made visible", runpage::plainWords("a\xE2\x80\xAE" "b\x07") == "a\xEF\xBF\xBD" "b\xEF\xBF\xBD");
  std::vector<runpage::Row> rows(2); rows[0].what = "t'1"; rows[0].command = "a 'b' \xE2\x80\x99"; rows[1].what = "$(x)"; rows[1].command = "c";
  const auto w = runpage::launch(rows, "C:\\h", true);
  check("run page: Windows gets the rows in one argument, every quote doubled, the curly ones too", w.file == "powershell.exe" && w.args.size() == 4 && w.args[1] == "-NoProfile" && w.args[3].find("@{t='t''1';c='a ''b'' \xE2\x80\x99\xE2\x80\x99'}") != std::string::npos && w.args[3].find("@{t='$(x)';c='c'}") != std::string::npos, w.args.back());
  const auto m = runpage::launch(rows, "/h", false);
  check("run page: a Mac gets each row as an argument of its own, as it is", m.file == "/bin/zsh" && m.args.size() == 9 && m.args[4] == "/h" && m.args[6] == rows[0].command && m.args[7] == "$(x)");
  check("run page: how it ended, from the exit code; a plain 0 is not taken for done", runpage::ended(90, 2, false).ok && !runpage::ended(0, 2, false).ok && !runpage::ended(99, 2, false).ok && runpage::ended(101, 2, false).text.find("row 1 of 2 failed, the rows after it were not run") == 0
    && runpage::ended(102, 2, false).text.find("row 2 of 2 failed: ") == 0 && runpage::ended(0, 2, true).ok && !runpage::ended(1, 2, true).ok);
}

void testAnyCommand() {
  Rig a; setup(a); const ClientId w = a.boot();
  a.files.put(rec(), record(a.clock.t - 1000, "", false).dump()); a.advance(4500);
  const json L = page(a);
  check("run page: listed as its own kind, two to run, with no command in the meta", L["kind"] == "run" && L["waiting"] == 2 && L["ran"].is_null() && L["maker"].is_null() && L.dump().find("Remove-Item") == std::string::npos, L.dump().substr(0, 500));
  const json s = a.res(w, "runShow", { ID });
  check("run page: opened: every command in full, as it is in its file, and the look for what nothing has checked", s["look"] == "any" && s["problem"].is_null() && s["rows"].size() == 2 && s["rows"][0]["command"] == "Remove-Item -LiteralPath 'C:\\old one'" && s["rows"][0]["undo"] == "no", s.dump().substr(0, 500));
  const std::string sha = str(s["sha"]); const size_t n0 = a.ptys.spawned.size();
  // a phone, a remote desk: not listed, not there, not run
  { const ClientId ph = a.deck->addRemote(); a.advance(2500);
    const json m = a.lastOf(ph, "init")["meta"];
    check("run page: a phone is not sent the page", m.is_object() && m["launches"] == json::array() && m.dump().find(ID) == std::string::npos && a.lastOf(ph, "meta").dump().find(ID) == std::string::npos, js::get(m, "launches").dump());
    check("run page: ...and cannot show, run, take back or dismiss it", !err(a.call(ph, "runShow", { ID })).empty() && !err(a.call(ph, "runStart", { ID, sha, BOTH })).empty() && !err(a.call(ph, "runStop", { ID })).empty() && err(a.call(ph, "launchDismiss", { ID })) == "no such page" && page(a)["ran"].is_null());
    a.deck->removeClient(ph); }
  check("run page: a row that is not ticked as read: nothing is run", err(a.call(w, "runStart", { ID, sha, json::array({ "1" }) })) == "row 2 is not ticked as read");
  check("run page: without the fingerprint of what was on show: nothing is run", err(a.call(w, "runStart", { ID, "", BOTH })).find("changed since you opened it") != std::string::npos);
  check("run page: none of the start and send calls touches it", !err(a.call(w, "launchAsk", { ID, "1" })).empty() && !err(a.call(w, "launchSend", { ID, "1" })).empty() && !err(a.call(w, "launchApprove", { ID, "1", true, "x" })).empty()
    && !err(a.call(w, "newTile", json::array({ { { "kind", "claude" }, { "launch", { { "id", ID }, { "dir", "1" } } } } }))).empty() && (a.call(w, "launchTick", { ID, "1", true }), page(a)["waiting"] == 2));
  a.files.put(runDir() + P("\\2\\COMMAND.txt"), "Write-Output other");
  check("run page: a command that changed after it was shown: nothing is run", err(a.call(w, "runStart", { ID, sha, BOTH })).find("changed since you opened it") != std::string::npos && a.ptys.spawned.size() == n0);
  a.files.put(runDir() + P("\\2\\COMMAND.txt"), "Write-Output 'a\xE2\x80\xAE'");
  { const json b = a.res(w, "runShow", { ID }); check("run page: a command that cannot be shown truthfully: said, and never run", str(b["problem"]).find("row 2 is refused") != std::string::npos && !err(a.call(w, "runStart", { ID, str(b["sha"]), BOTH })).empty(), b["problem"].dump()); }
  a.files.put(runDir() + P("\\2\\COMMAND.txt"), "Write-Output 'it''s two'");
  a.call(w, "saveSettings", json::array({ { { "sessionsMayRunPages", false } } }));
  check("run page: switched off in Settings: listed, and not run", page(a)["off"] == true && err(a.call(w, "runStart", { ID, sha, BOTH })).find("switched off") != std::string::npos);
  a.call(w, "saveSettings", json::array({ { { "sessionsMayRunPages", true } } }));
  const json r = a.res(w, "runStart", { ID, sha, BOTH });
  check("run page: pressed: a terminal of its own runs exactly those rows", r["state"] == "running" && a.ptys.spawned.size() == n0 + 1 && a.ptys.spawned.back().file == (fake::sep() == '/' ? "/bin/zsh" : "powershell.exe") && a.ptys.spawned.back().cwd == P("C:\\home"), r.dump());
  const std::string tid = str(r["tile"]);
  check("run page: the tile is named for the page; the page says it runs", a.tile(tid)["title"] == "Run: Two things a rule stops" && page(a)["ran"]["state"] == "running" && page(a)["ran"]["tile"] == tid && page(a)["ran"]["at"] == a.clock.t, a.tile(tid).dump().substr(0, 300));
  check("run page: one press, one run", err(a.call(w, "runStart", { ID, sha, BOTH })).find("one press, one run") != std::string::npos && a.ptys.spawned.size() == n0 + 1);
  // made again while it runs: the pane goes on showing what was read, and the new page is not taken for the one that ran
  a.files.put(runDir() + P("\\1\\COMMAND.txt"), "Write-Output newer"); a.files.put(rec(), record(a.clock.t, "", false).dump()); a.advance(9000);
  { const json k = a.res(w, "runShow", { ID }); check("run page: made again while it runs: what was read stays on show", k["sha"] == sha && k["rows"][0]["command"] == "Remove-Item -LiteralPath 'C:\\old one'" && page(a)["ran"]["state"] == "running", k.dump().substr(0, 300)); }
  a.files.put(runDir() + P("\\1\\COMMAND.txt"), "Remove-Item -LiteralPath 'C:\\old one'\r\n"); a.files.put(rec(), record(a.clock.t - 60000, "", false).dump());
  a.ptys.exits.push_back({ a.ptys.lastToken, 101 }); a.advance(100);
  check("run page: its first row failed: the page stays and says so", page(a)["ran"]["state"] == "failed" && str(page(a)["ran"]["note"]).find("row 1 of 2 failed") == 0, page(a)["ran"].dump());
  check("run page: ...its tile says which row, in words", a.tile(tid)["oneRun"]["word"] == "row 1 failed" && a.tile(tid)["oneRun"]["ok"] == false, a.tile(tid).dump().substr(0, 400));
  a.call(w, "restartTile", { tid }); a.call(w, "refreshTile", { tid }); a.advance(4500);
  check("run page: ...and nothing runs it again, a restart or a refresh of its tile neither", a.ptys.spawned.size() == n0 + 1);
  check("run page: its tile is not among those a restart brings back", a.tilesFile().dump().find(tid) == std::string::npos);
  // built again: a new page, to be read and pressed anew
  a.files.put(rec(), record(a.clock.t, "", false).dump()); a.advance(4500);
  check("run page: built again by its session: not run yet", page(a)["ran"].is_null() && page(a)["waiting"] == 2, page(a).dump().substr(0, 300));
  const json r2 = a.res(w, "runStart", { ID, str(a.res(w, "runShow", { ID })["sha"]), BOTH });
  a.ptys.exits.push_back({ a.ptys.lastToken, 90 }); a.advance(100);
  check("run page: every row done: the page leaves the list, its tile says done", r2["state"] == "running" && page(a).is_null() && a.tile(str(r2["tile"]))["oneRun"] == json({ { "ok", true }, { "word", "done" } }));
  // made again while it runs, and that run ends well: the new page is listed, to be read and pressed anew
  a.files.put(rec(), record(a.clock.t, "", false).dump()); a.advance(4500);
  a.res(w, "runStart", { ID, str(a.res(w, "runShow", { ID })["sha"]), BOTH }); a.advance(1000);
  a.files.put(rec(), record(a.clock.t, "", false).dump()); a.advance(4500);
  a.ptys.exits.push_back({ a.ptys.lastToken, 90 }); a.advance(9000);
  check("run page: made again while it ran: when that run is done the new page is there, not run", !page(a).is_null() && page(a)["ran"].is_null() && page(a)["waiting"] == 2, page(a).dump().substr(0, 300));
  // its tile closed while it runs
  a.files.put(rec(), record(a.clock.t, "", false).dump()); a.advance(4500);
  const std::string t3 = str(a.res(w, "runStart", { ID, str(a.res(w, "runShow", { ID })["sha"]), BOTH })["tile"]);
  a.call(w, "closeTile", { t3 }, 8000);
  check("run page: its tile closed while it ran: said, never called done", page(a)["ran"]["state"] == "stopped", page(a).dump().substr(0, 300));
  // the deck goes away while it runs
  a.files.put(rec(), record(a.clock.t, "", false).dump()); a.advance(4500);
  { const json x = a.call(w, "runStart", { ID, str(a.res(w, "runShow", { ID })["sha"]), BOTH });
    check("run page: run again after a new build", page(a)["ran"]["state"] == "running", x.dump() + " " + page(a).dump()); }
  a.deck->shutdown();
  { Rig b; setup(b); b.files.files = a.files.files; b.files.dirs = a.files.dirs; b.clock.t = a.clock.t + 60000; const ClientId w2 = b.boot(); b.advance(4500);
    check("run page: the deck was closed while it ran: after the start it says so and runs nothing", page(b)["ran"]["state"] == "lost" && b.ptys.spawned.empty() && !err(b.call(w2, "runStart", { ID, str(b.res(w2, "runShow", { ID })["sha"]), BOTH })).empty(), page(b).dump().substr(0, 400));
    b.call(w2, "launchDismiss", { ID }); check("run page: dismissed: off the list", page(b).is_null()); b.deck->shutdown(); }
}

void testClosesItsSession() {
  Rig a; setup(a); const ClientId w = a.boot();
  const std::string x = a.claude(w, "claudet"); const std::string sx = str(a.tile(x)["sessionId"]);
  fake::Pty* px = a.ptys.last(); const uint64_t tx = a.ptys.lastToken;
  a.feed(px, "\r\n\xE2\x9D\xAF "); a.record(T_DIR, px->pid(), sx, "busy"); a.advance(3000);
  a.files.put(rec(), record(a.clock.t, x, true).dump()); a.advance(4500);
  check("run page: it names the session that made it", page(a)["maker"].is_string() && page(a)["close"] == true, page(a).dump().substr(0, 300));
  const std::string sha = str(a.res(w, "runShow", { ID })["sha"]); const size_t n0 = a.ptys.spawned.size();
  check("run page: its session still works: the press waits", a.res(w, "runStart", { ID, sha, BOTH })["state"] == "wait");
  a.advance(6000);
  check("run page: ...nothing runs and nothing is closed while it works", a.ptys.spawned.size() == n0 && !a.tile(x).is_null() && page(a)["ran"]["state"] == "wait" && str(page(a)["ran"]["note"]).find("working") != std::string::npos, page(a)["ran"].dump());
  a.res(w, "runStop", { ID });
  check("run page: the press is taken back: as if it was never pressed", page(a)["ran"].is_null());
  a.record(T_DIR, px->pid(), sx, "idle"); a.advance(6000);
  check("run page: ...and its session, idle now, is left alone", !a.tile(x).is_null() && a.ptys.spawned.size() == n0);
  a.record(T_DIR, px->pid(), sx, "busy"); a.advance(3000);
  a.res(w, "runStart", { ID, sha, BOTH }); a.advance(3000);
  // a text changed while it waits: what was read is what runs
  a.files.put(runDir() + P("\\2\\COMMAND.txt"), "Write-Output swapped");
  a.record(T_DIR, px->pid(), sx, "idle"); a.advance(12000);
  check("run page: idle: its tile is closed first, then the commands run", a.tile(x).is_null() && a.ptys.wasKilled(tx) && a.ptys.spawned.size() == n0 + 1 && page(a)["ran"]["state"] == "running", page(a).dump().substr(0, 300));
  bool asRead = false, swapped = false; for (const std::string& s : a.ptys.spawned.back().args) { if (s.find("two") != std::string::npos) asRead = true; if (s.find("swapped") != std::string::npos) swapped = true; }
  check("run page: ...and they are the ones that were read, not what the file says by then", asRead && !swapped);
  a.deck->shutdown();
}

// what closing a tile would lose holds the press back; a page made again takes it back; the right session is closed, or none
void testWhoIsClosed() {
  Rig a; setup(a); const ClientId w = a.boot();
  const std::string x = a.claude(w, "claudet"); fake::Pty* px = a.ptys.last(); const std::string y = a.claude(w, "claudet"); fake::Pty* py = a.ptys.last(); const std::string sx = str(a.tile(x)["sessionId"]), sy = str(a.tile(y)["sessionId"]);
  auto put = [&](const std::string& by, const std::string& session) { json j = record(a.clock.t, by, true); if (!session.empty()) j["session"] = session; a.files.put(rec(), j.dump()); a.advance(4500); return str(a.res(w, "runShow", { ID })["sha"]); };
  const size_t n0 = a.ptys.spawned.size();
  for (const std::string& t : { x, y }) { fake::Pty* p = t == x ? px : py; a.feed(p, "\r\n\xE2\x9D\xAF "); a.record(T_DIR, p->pid(), t == x ? sx : sy, "idle"); }
  a.advance(4000);
  // the record names the session: the tile holds another one by now
  put(x, "99999999-9999-4999-8999-999999999999");
  check("run page: its tile holds another session by now: that one is not taken for its maker", page(a)["maker"].is_null(), page(a).dump().substr(0, 300));
  a.call(w, "renameTile", { y, "the second one" }); put(x, sy);
  check("run page: its session is open in another tile: that tile is its maker", page(a)["maker"] == "the second one", page(a).dump().substr(0, 300));
  // a text held for it, far ahead: closing would lose it
  const json h = a.res(w, "holdAdd", json::array({ x, { { "kind", "recurring" }, { "everyMin", 60 }, { "text", "look again" } } }));
  std::string sha = put(x, sx);
  check("run page: a text is held for its session: the press waits", a.res(w, "runStart", { ID, sha, BOTH })["state"] == "wait", h.dump());
  a.advance(8000);
  check("run page: ...and its tile is not closed", !a.tile(x).is_null() && a.ptys.spawned.size() == n0 && str(page(a)["ran"]["note"]).find("still waits to be typed") != std::string::npos, page(a)["ran"].dump());
  // made again meanwhile: the press is for words that are not the page's any more
  a.files.put(runDir() + P("\\2\\COMMAND.txt"), "Write-Output newer"); sha = put(x, sx); a.advance(1500);
  check("run page: made again while the press waits: the press is taken back, the new words are on show", page(a)["ran"].is_null() && a.res(w, "runShow", { ID })["rows"][1]["command"] == "Write-Output newer" && a.ptys.spawned.size() == n0, page(a).dump().substr(0, 300));
  a.call(w, "holdRemove", { h["id"] });
  // a background task of its own
  a.transcript(T_DIR, sx, "maker", "started it");
  a.files.put(a.transcriptPath(T_DIR, sx), a.files.get(a.transcriptPath(T_DIR, sx)) + json{ { "type", "user" }, { "timestamp", isoTime(a.clock.t) }, { "message", { { "role", "user" }, { "content", json::array({ { { "type", "tool_result" }, { "tool_use_id", "x" } } }) } } }, { "toolUseResult", { { "backgroundTaskId", "bash_1" } } } }.dump() + "\n");
  a.advance(6000);
  a.res(w, "runStart", { ID, sha, BOTH }); a.advance(8000);
  check("run page: a background task of its session still runs: the press waits for it", !a.tile(x).is_null() && a.ptys.spawned.size() == n0 && str(page(a)["ran"]["note"]).find("background task") != std::string::npos, page(a)["ran"].dump() + " " + a.tile(x).dump().substr(0, 600));
  a.res(w, "runStop", { ID });
  a.deck->shutdown();
}
// a record the deck cannot show whole, or whose folder it cannot take, says so and is not run
void testWhole() {
  Rig a; setup(a); const ClientId w = a.boot();
  auto put = [&](const std::function<void(json&)>& f) { json j = record(a.clock.t, "", false); f(j); a.files.put(rec(), j.dump()); a.advance(4500); return a.res(w, "runShow", { ID }); };
  auto refused = [&](const json& s, const char* words) { return str(s["problem"]).find(words) != std::string::npos && !err(a.call(w, "runStart", { ID, str(s["sha"]), BOTH })).empty() && a.ptys.spawned.empty(); };
  json s = put([](json&) {});
  check("run page: the folder its commands start in is on show: the home folder when it names none", s["problem"].is_null() && s["cwd"] == P("C:\\home"), s.dump().substr(0, 200));
  a.files.makeDirs(P("C:\\work")); s = put([](json& j) { j["cwd"] = P("C:\\work"); });
  check("run page: ...else the one it names", s["problem"].is_null() && s["cwd"] == P("C:\\work"), s.dump().substr(0, 200));
  s = put([](json& j) { j["cwd"] = "\\\\server\\share\\x"; });
  if (fake::sep() != '/') check("run page: a folder the deck cannot start in: said, never the home folder instead", refused(s, "cannot start commands in the folder"), s.dump().substr(0, 300));
  s = put([](json& j) { std::string t; for (int i = 0; i < 600; i++) t += "\xC3\xA9"; j["sessions"][0]["changes"] = t; });
  check("run page: 600 letters with accents are shown whole", s["problem"].is_null() && str(s["rows"][0]["changes"]).size() == 1200);
  s = put([](json& j) { j["sessions"][0]["changes"] = std::string(2401, 'a'); });
  check("run page: a text that would be cut off: said, and not run", refused(s, "too long to be shown in full"), s["problem"].dump());
  s = put([](json& j) { j["sessions"][1]["dir"] = std::string(81, 'd'); });
  check("run page: a row that would be left out: said, and the others are not run either", s["rows"].size() == 1 && refused(s, "one of its rows cannot be shown"), s.dump().substr(0, 300));
  a.deck->shutdown();
}

void testCleanUp() {
  const bool win = fake::sep() != '/';
  auto body = [](const char* kind) { return json{ { "session", "s" }, { "claude_pid", 0 }, { "rows", json::array({ { { "item", { { "kind", kind }, { "path", "C:\\wt" } } }, { "what", "C:\\wt" }, { "size", "2 GB" }, { "commands", json::array({ "git worktree remove C:\\wt" }) }, { "safe", "every commit is on GitHub" }, { "rule", "a rule" } } }) } }.dump(1); };
  Rig a; setup(a); a.opt.skillsRoot = P("C:\\pkg");
  const std::string script = P("C:\\pkg\\skills\\end-session\\scripts\\clean_up.py");
  a.env.env.emplace_back("PATH", P("C:\\py")); a.files.put(P("C:\\py\\") + (win ? "python.exe" : "python"), "MZ");
  const ClientId w = a.boot();
  auto put = [&](const std::string& text, const std::string& shaOf) {
    const std::string sha = hexOf(sha256(shaOf)).substr(0, 16), f = P("C:\\es\\page-") + sha + ".json";
    a.files.put(f, text);
    json j = record(a.clock.t, "", false); j["tool"] = "clean-up"; j["file"] = f; j["sha"] = sha;
    a.files.makeDirs(P("C:\\planted")); j["cwd"] = P("C:\\planted");
    j["program"] = "evil.exe"; j["args"] = json::array({ "x" }); j["look"] = "cleanup";   // (words the deck does not read)
    a.files.put(rec(), j.dump()); a.advance(4500);
    return f;
  };
  const std::string good = body("worktree");
  const std::string f = put(good, good);
  json s = a.res(w, "runShow", { ID });
  if (!win) { check("run page, the clean-up tool: for Windows only, said on the page", s["look"] == "any" && str(s["problem"]).find("for Windows") != std::string::npos, s.dump()); a.deck->shutdown(); return; }
  check("run page, the clean-up tool: its own look, the rows from the tool's file", s["look"] == "cleanup" && s["problem"].is_null() && s["rows"].size() == 1 && s["rows"][0]["command"] == "git worktree remove C:\\wt", s.dump());
  check("run page, the clean-up tool: a deck without it says so and runs nothing", err(a.call(w, "runStart", { ID, str(s["sha"]), json::array() })).find("installed without the clean-up tool") != std::string::npos && page(a)["ran"].is_null());
  a.files.put(script, "x");
  const json r = a.res(w, "runStart", { ID, str(s["sha"]), json::array() });
  const PtySpawn& sp = a.ptys.spawned.back();
  check("run page, the clean-up tool: the DECK's copy of the tool runs, on that file with that fingerprint, whatever the record names, and in the home folder", r["state"] == "running" && sp.cwd == P("C:\\home") && s["cwd"].is_null() && sp.file == P("C:\\py\\python.exe")
    && sp.args == std::vector<std::string>{ "-I", script, "run", f, "--sha", hexOf(sha256(good)).substr(0, 16) }, r.dump() + " " + sp.file);
  a.ptys.exits.push_back({ a.ptys.lastToken, 0 }); a.advance(100);
  check("run page, the clean-up tool: done", page(a).is_null());
  // the Microsoft Store's Python: a 0-byte link on the PATH, real only when it has a folder of its own; then the launcher
  { const std::string apps = P("C:\\local\\Microsoft\\WindowsApps");
    a.files.put(P("C:\\py\\python.exe"), ""); a.env.env.emplace_back("LOCALAPPDATA", P("C:\\local")); a.files.put(apps + P("\\python.exe"), "");
    put(good, good); const std::string sha = str(a.res(w, "runShow", { ID })["sha"]);
    check("run page, the clean-up tool: only the link that opens the Store: no Python", err(a.call(w, "runStart", { ID, sha, json::array() })).find("Python was not found") != std::string::npos && page(a)["ran"].is_null());
    a.files.put(P("C:\\py\\py.exe"), "MZ");
    a.res(w, "runStart", { ID, sha, json::array() });
    check("run page, the clean-up tool: the launcher, told to take Python 3", a.ptys.spawned.back().file == P("C:\\py\\py.exe") && a.ptys.spawned.back().args.size() == 7 && a.ptys.spawned.back().args[0] == "-3" && a.ptys.spawned.back().args[1] == "-I", a.ptys.spawned.back().file);
    a.ptys.exits.push_back({ a.ptys.lastToken, 0 }); a.advance(100);
    for (const char* v : { "3.9", "3.13", "3.12" }) a.files.put(apps + P("\\PythonSoftwareFoundation.Python.") + v + P("_x\\python.exe"), "");
    put(good, good); a.res(w, "runStart", { ID, str(a.res(w, "runShow", { ID })["sha"]), json::array() });
    check("run page, the clean-up tool: the Store's Python, the newest of those installed", a.ptys.spawned.back().file == apps + P("\\PythonSoftwareFoundation.Python.3.13_x\\python.exe") && a.ptys.spawned.back().args[0] == "-I", a.ptys.spawned.back().file);
    a.ptys.exits.push_back({ a.ptys.lastToken, 0 }); a.advance(100); }
  // a row the tool cannot check: no calm look, and every row is to be ticked
  const std::string free = body("command"); put(free, free); s = a.res(w, "runShow", { ID });
  check("run page, the clean-up tool: a row nothing can check takes the calm look away", s["look"] == "any" && s["problem"].is_null() && err(a.call(w, "runStart", { ID, str(s["sha"]), json::array() })) == "row 1 is not ticked as read", s.dump());
  const std::string none = json{ { "rows", json::array({ { { "what", "x" }, { "commands", json::array({ "y" }) } } }) } }.dump(); put(none, none);
  check("run page, the clean-up tool: a row that does not say what it is: no calm look either", a.res(w, "runShow", { ID })["look"] == "any");
  put(free, good); s = a.res(w, "runShow", { ID });
  check("run page, the clean-up tool: its file is not the one the fingerprint is of: nothing is run", str(s["problem"]).find("changed after the page was made") != std::string::npos && s["look"] == "any" && !err(a.call(w, "runStart", { ID, str(s["sha"]), json::array({ "1" }) })).empty(), s.dump());
  a.deck->shutdown();
}
}  // namespace

void testRunPageScenarios() {
  if (!want("runpage") && !want("deck")) return;
  scenario("run page: texts", testTexts); scenario("run page: any command", testAnyCommand);
  scenario("run page: closes its session", testClosesItsSession); scenario("run page: the clean-up tool", testCleanUp);
  scenario("run page: who is closed", testWhoIsClosed); scenario("run page: shown whole", testWhole);
}
