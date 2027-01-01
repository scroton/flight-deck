// core/test/deck/grok_scenarios.cpp - Grok tiles on the fakes (2026-12-17; core/deck/grok.hpp, deck_grok.cpp), the
// deck around grok_test.cpp's rules: found by CLAUDE_DECK_GROK (a fake file), its sessions under ~/.grok in the shape
// Grok's source writes them (grok_test.cpp names each place). No real Grok has been seen. What is checked hardest is
// what is NEVER typed: nothing into a permission, a question, a plan review or a first-run screen, nothing while it
// works, never a second Enter, never Esc or Ctrl+C - and the fence: no Grok while it would apply Claude's settings.
#include "t.hpp"
#include "fakes.hpp"
#include "rig.hpp"
#include "../../deck/deck.hpp"
#include "../../deck/grok.hpp"
#include "../../deck/links.hpp"
#include "../../deck/pause.hpp"
#include "../../deck/prompts.hpp"
#include "../../session/jsutil.hpp"

void testGrokScenarios();

namespace {
namespace js = deck::session::js;

const char* const GK_B = "019b2f6e-1c4a-7d21-9e3b-5a1c2d3e4f51";
std::string gkExe() { return P("C:\\fake\\grok.exe"); }
std::string gkHome() { return P("C:\\home\\.grok"); }
std::string gkCwd() { return P("C:\\home\\grok"); }
std::string S() { return std::string(1, fake::sep()); }
std::string gkDir(const std::string& id, const std::string& cwd = gkCwd()) { return gkHome() + P("\\sessions\\") + grok::encodeCwd(cwd) + S() + id; }
void gkInstall(Rig& r) {
  r.env.env.emplace_back("CLAUDE_DECK_GROK", gkExe());
  r.env.env.emplace_back("SLACK_MCP_TOKEN", "secret-x"); r.env.env.emplace_back("KEEP", "k");
  r.files.put(gkExe(), "MZ");
}
// events.jsonl / updates.jsonl rows, as grok_test.cpp spells them (log.rs:12-17; storage/mod.rs:727-740), at the rig's time
std::string gkEv(Rig& r, const char* type, const json& more = json::object()) {
  json o = { { "ts", isoTime(r.clock.t) }, { "type", type } };
  for (auto it = more.begin(); it != more.end(); ++it) o[it.key()] = it.value();
  return o.dump() + "\n";
}
std::string gkUp(Rig& r, const std::string& id, const json& update, bool xai = false) {
  json params = { { "sessionId", id }, { "update", update } };
  if (xai) params["_meta"] = { { "eventId", "e" }, { "agentTimestampMs", (int64_t)r.clock.t } };
  return json{ { "timestamp", (int64_t)(r.clock.t / 1000) }, { "method", xai ? "_x.ai/session/update" : "session/update" }, { "params", params } }.dump() + "\n";
}
std::string gkUser(Rig& r, const std::string& id, const std::string& text, int index) { return gkUp(r, id, { { "sessionUpdate", "user_message_chunk" }, { "content", { { "type", "text" }, { "text", text } } }, { "_meta", { { "promptIndex", index } } } }); }
std::string gkSaid(Rig& r, const std::string& id, const std::string& text) { return gkUp(r, id, { { "sessionUpdate", "agent_message_chunk" }, { "content", { { "type", "text" }, { "text", text } } } }); }
void gkAdd(Rig& r, const std::string& file, const std::string& text) { r.files.put(file, r.files.get(file) + text); }
// the session's folder as Grok makes it once its first-run screens are past (summary.json first: persistence.rs:2914)
void gkMake(Rig& r, const std::string& id, const std::string& cwd = gkCwd(), const std::string& title = "") {
  json s = { { "info", { { "id", id }, { "cwd", cwd } } }, { "session_summary", "" }, { "created_at", isoTime(r.clock.t) }, { "updated_at", isoTime(r.clock.t) }, { "num_messages", title.empty() ? 0 : 2 },
    { "num_chat_messages", 0 }, { "current_model_id", "grok-4.5" }, { "next_trace_turn", 0 }, { "chat_format_version", 1 }, { "reasoning_effort", "high" } };
  if (!title.empty()) s["generated_title"] = title;
  r.files.put(gkDir(id, cwd) + S() + "summary.json", s.dump(2));
  r.files.put(gkDir(id, cwd) + S() + "events.jsonl", "");
}
// ~/.grok/active_sessions.json, pretty as serde writes it (active-sessions/src/lib.rs:124-131)
void gkActive(Rig& r, const std::vector<std::pair<std::string, uint32_t>>& open, const std::string& cwd = gkCwd()) {
  json a = json::array();
  double at = r.clock.t - 1000;
  for (const auto& o : open) { a.push_back({ { "session_id", o.first }, { "pid", o.second }, { "cwd", cwd }, { "opened_at", isoTime(at) } }); at += 500; }
  r.files.put(gkHome() + P("\\active_sessions.json"), a.dump(2));
}
size_t enters(const std::string& s) { return (size_t)std::count(s.begin(), s.end(), '\r'); }
bool win() { return !fake::posix(); }
// what a prompt looks like typed into a Grok tile: on Windows one line, no escape; on a Mac a bracketed paste
std::string as(const std::string& text) { return grok::typed(text, win()); }
std::vector<std::string> newArgs(const std::string& id, const std::string& cwd = gkCwd()) {
  std::vector<std::string> a = { "--cwd", cwd, "-s", id, "--permission-mode", "default", "--no-leader", "--no-auto-update" };
  if (!win()) { a.push_back("--sandbox"); a.push_back("workspace"); }
  return a;
}
std::vector<std::string> resumeArgs(const std::string& id, const std::string& cwd = gkCwd()) {
  std::vector<std::string> a = { "--cwd", cwd, "--resume", id, "--permission-mode", "default", "--no-leader", "--no-auto-update" };   // (never --sandbox: it keeps its own)
  return a;
}
json gkTileJson(const std::string& id, const std::string& session, const std::string& cwd = gkCwd()) {
  return { { "id", id }, { "kind", "grok" }, { "account", nullptr }, { "sessionId", nullptr }, { "cwd", cwd }, { "pinned", false }, { "group", nullptr }, { "createdAt", 1 }, { "title", nullptr }, { "userTitle", nullptr },
    { "grokSession", session.empty() ? json() : json(session) } };
}
// a Grok tile started, its session open, idle: the tile's id, its session, its pty
struct Up { std::string id, sid; fake::Pty* p = nullptr; };
Up upTile(Rig& r, ClientId w) {
  Up u; u.id = str(r.res(w, "newTile", json::array({ { { "kind", "grok" } } })));
  u.p = r.ptys.last(); u.sid = r.ptys.spawned.back().args.size() > 3 ? r.ptys.spawned.back().args[3] : std::string();
  gkMake(r, u.sid); gkActive(r, { { u.sid, u.p->pid() } });
  r.feed(u.p, "\x1b[2J\x1b[H> Build anything\r\n");
  r.advance(4100);
  return u;
}

template <class F> void scenario(const char* name, F f) {
  began(name);
  try { f(); } catch (const std::exception& e) { const std::string after = lastCheck; check(std::string(name) + ": ran to its end", false, std::string(e.what()) + " - after: " + after); }
}

// ---------------------------------------------------------------- its files looked at beside the main thread (2026-12-17)
// active_sessions.json, the session's folder and its files: looked at by the shell's quick worker (agyLook's rule); what
// decides whether a key goes in NOW (grokReadNow: Pause, held prompts, the Enter check) is read in place; a start, or a
// session the tile followed, not looked at yet is busy - never idle, never open
void settleQuick(Rig& r, int rounds = 6) { for (int i = 0; i < rounds; i++) { r.advance(300); r.worker.finishQuick(); } r.advance(300); }
void testGrokLooksBeside() {
  Rig r; r.opt.allowClaude = true; r.offThread = true; r.worker.quickOn = true; r.worker.beside = &r.files.beside; gkInstall(r);
  const ClientId w = r.boot();
  settleQuick(r);
  const std::string id = str(r.res(w, "newTile", json::array({ { { "kind", "grok" } } })));
  fake::Pty* p = r.ptys.last(); const std::string sid = r.ptys.spawned.back().args.size() > 3 ? r.ptys.spawned.back().args[3] : std::string();
  gkMake(r, sid); gkActive(r, { { sid, p->pid() } });
  r.feed(p, "\x1b[2J\x1b[H> Build anything\r\n");
  r.advance(4100);
  const json early = r.tile(id)["grokState"];
  settleQuick(r);
  check("grok beside: its composer is drawn, but until the look of its files comes back it is not known: busy, never idle", early == "busy" && r.tile(id)["grokState"] == "idle", early.dump() + " " + r.tile(id).value("grokState", json()).dump());
  const std::string EV = gkDir(sid) + S() + "events.jsonl", UP = gkDir(sid) + S() + "updates.jsonl";
  // a quiet minute: nothing of ~/.grok on the deck's own thread
  r.files.own.clear(); r.files.watch = true;
  settleQuick(r, 200);
  check("grok beside: in a quiet minute the deck's own thread reads nothing under ~/.grok", r.files.ownIn(gkHome()) == 0, std::to_string(r.files.ownIn(gkHome())));
  r.files.watch = false;
  // a turn: seen when the look comes back, not before
  gkAdd(r, UP, gkUser(r, sid, "Work on it", 0)); gkAdd(r, EV, gkEv(r, "turn_started", { { "session_id", sid } }));
  r.advance(1000);
  const json before = r.tile(id)["grokState"];
  r.worker.finishQuick(); r.advance(200);
  check("grok beside: a turn is seen when the look comes back, not before, and the views are told", before == "idle" && r.tile(id)["grokState"] == "busy"
    && Rig::tileIn(r.lastOf(w, "meta").value("meta", json()), id)["grokState"] == "busy", before.dump());
  // its turn ends while a look is out: Pause reads the files in place and decides on them
  gkAdd(r, UP, gkSaid(r, sid, "Done.")); gkAdd(r, EV, gkEv(r, "turn_ended", { { "outcome", "completed" } }));
  r.advance(300);
  r.files.own.clear(); r.files.watch = true;
  const json took = r.res(w, "pauseTile", json::array({ id, json::object() }));
  const size_t readHere = r.files.ownIn(gkHome());
  r.files.watch = false;
  check("grok beside: Pause reads its files in place (the turn that just ended), not the last look's", took == true && readHere >= 1, std::to_string(readHere) + " " + took.dump());
  r.res(w, "resumeTile", json::array({ id }));
  settleQuick(r);
  // a /new inside the tile: it follows its process to the other session, which is not known until a look of it comes back
  const std::string other = "019b2f6e-1c4a-7d21-9e3b-5a1c2d3e4f52";
  gkMake(r, other); gkAdd(r, gkDir(other) + S() + "events.jsonl", gkEv(r, "turn_started", { { "session_id", other } }));
  gkActive(r, { { sid, p->pid() }, { other, p->pid() } });
  r.advance(2100); r.worker.finishQuick(); r.advance(100);   // (active_sessions.json read: the tile follows)
  r.files.own.clear(); r.files.watch = true;
  r.advance(61000);                                    // (by now each kind of look is out once, the slowest every minute)
  const size_t asked = r.worker.quick.size();
  r.advance(60000);
  check("grok beside: after a /new the tile follows; its new session not looked at yet is busy, and stays so while no look comes back", r.tile(id)["grokSession"] == other && r.tile(id)["grokState"] == "busy"
    && r.worker.quick.size() == asked && r.files.ownIn(gkHome()) == 0, r.tile(id).value("grokSession", json()).dump() + " " + r.tile(id).value("grokState", json()).dump());
  r.files.watch = false;
  settleQuick(r);
  check("grok beside: ...its new session's files known once the looks come back (a turn runs there)", r.tile(id)["grokState"] == "busy" && r.tile(id)["grokSession"] == other, r.tile(id).value("grokState", json()).dump());
  gkAdd(r, gkDir(other) + S() + "events.jsonl", gkEv(r, "turn_ended", { { "outcome", "completed" } }));
  settleQuick(r);
  check("grok beside: ...and idle when that turn ends", r.tile(id)["grokState"] == "idle", r.tile(id).value("grokState", json()).dump());
  r.deck->shutdown(); r.worker.finishQuick();
}

// ---------------------------------------------------------------- the tile: start, its session, its turn, what is typed
void testGrokPresent() {
  Rig r; r.opt.allowClaude = true; gkInstall(r);
  const ClientId w = r.boot();
  json m = r.fresh();
  check("grok: found -> the meta offers it (grokFound, grokOption, grokLabel gk), and has no limits key", m["grokFound"] == true && m["grokOption"] == true && m["grokLabel"] == "gk" && !m.contains("grokUsage"), m.value("grokLabel", json()).dump());
  check("grok: no Grok tile = no process, nothing read", r.ptys.spawned.empty() && r.runner.calls.empty());

  const std::string id = str(r.res(w, "newTile", json::array({ { { "kind", "grok" } } })));
  const PtySpawn sp = r.ptys.spawned.back();
  const std::string sid = sp.args.size() > 3 ? sp.args[3] : std::string();
  fake::Pty* p = r.ptys.last();
  check("grok: newTile {kind:'grok'} starts grok itself with a session id the DECK names: `grok --cwd ~/grok -s <id> --permission-mode default --no-leader --no-auto-update`",
    r.ptys.spawned.size() == 1 && sp.file == gkExe() && grok::isSessionId(sid) && sp.args == newArgs(sid) && sp.cwd == gkCwd(), js::toString(json(sp.args)));
  check("grok: its folder ~/grok is made (never the home folder)", r.files.isDir(gkCwd()) && sp.cwd != P("C:\\home"));
  check("grok: its environment - the deck's tile and state names; the secret variables gone; Claude's, Cursor's and Codex's files, telemetry and trace upload off; no Claude account",
    hasEnv(sp.env, "CLAUDE_DECK_TILE", id) && hasEnv(sp.env, "CLAUDE_DECK_USERDATA", P("C:\\state")) && noEnv(sp.env, "SLACK_MCP_TOKEN") && hasEnv(sp.env, "KEEP", "k") && noEnv(sp.env, "CLAUDE_CONFIG_DIR") && noEnv(sp.env, "CLAUDECODE")
    && hasEnv(sp.env, "GROK_CLAUDE_SKILLS_ENABLED", "false") && hasEnv(sp.env, "GROK_CLAUDE_HOOKS_ENABLED", "false") && hasEnv(sp.env, "GROK_CURSOR_RULES_ENABLED", "false") && hasEnv(sp.env, "GROK_CODEX_SESSIONS_ENABLED", "false")
    && hasEnv(sp.env, "GROK_TELEMETRY_ENABLED", "false") && hasEnv(sp.env, "GROK_TELEMETRY_TRACE_UPLOAD", "false"));
  json t = r.tile(id);
  check("grok: its meta - kind grok, status shell (it never sleeps), title Grok, its session named, starting; no limits", t["kind"] == "grok" && t["status"] == "shell" && t["title"] == "Grok" && t["grokSession"] == sid
    && t["grokState"] == "starting" && t["account"].is_null() && !t.contains("grokUsage") && t["grokTasks"] == json::array() && t["grokWaitingFor"].is_null(), t.dump().substr(0, 500));
  { const json tf = r.tilesFile()["tiles"];
    check("grok: saved in tiles.json at once with its session", tf.size() == 1 && tf[0]["kind"] == "grok" && tf[0]["grokSession"] == sid && tf[0]["cwd"] == gkCwd(), tf.dump()); }
  check("grok: the start is logged", r.log.count("new session " + sid + " in " + gkCwd()) == 1, r.log.all().substr(0, 400));

  // ---- its first-run screens: nothing is typed, a held prompt waits
  const size_t w0 = p->writes.size();
  { const json item = r.res(w, "holdAdd", { id, { { "kind", "next" }, { "text", "hello there" } } });
    check("grok: a special prompt is accepted on a Grok tile", item.is_object() && item["kind"] == "next", item.dump()); }
  r.advance(4100);
  check("grok: up four seconds, its session not open yet (no folder, not in active_sessions.json) = its first-run screen: setup; nothing typed", r.tile(id)["grokState"] == "setup" && p->writes.size() == w0, r.tile(id).value("grokState", json()).dump());
  r.feed(p, "\r\n         Do you trust the contents of this directory?\r\n         " + gkCwd() + "\r\n  y  Yes, proceed\r\n  n  No, quit\r\n");
  r.advance(12000);
  check("grok: the folder-trust question on its screen - still setup, still nothing typed (its y / n would be the answer)", r.tile(id)["grokState"] == "setup" && p->writes.size() == w0);
  // the person answers it; Grok makes the session's folder and registers it with its pid (lifecycle.rs:1045-1062; effects/mod.rs:133-143)
  gkMake(r, sid); gkActive(r, { { sid, p->pid() } });
  r.feed(p, "\x1b[2J\x1b[H> Build anything\r\n");
  r.advance(4100);
  { const std::string typed = p->typed().substr(0);
    check("grok: its session open, idle -> the held prompt is typed: " + std::string(win() ? "as plain keys on one line, no escape at all" : "a bracketed paste") + ", then ONE Enter on its own",
      r.tile(id)["grokState"] != "setup" && p->writes.size() == w0 + 2 && p->writes[w0] == as("hello there") && p->writes[w0 + 1] == "\r" && (!win() || typed.find('\x1b') == std::string::npos), json(p->writes).dump().substr(0, 300)); }
  r.advance(20000);
  check("grok: the tile did not turn busy (no turn written) - and still no second Enter (on its empty composer mid-turn an Enter sends the queue and cancels the turn)", enters(p->typed()) == 1, json(p->typed()).dump());

  // ---- a turn: busy, its permission (events.jsonl), its title
  const std::string EV = gkDir(sid) + S() + "events.jsonl", UP = gkDir(sid) + S() + "updates.jsonl";
  gkAdd(r, UP, gkUser(r, sid, "hello there", 0));
  gkAdd(r, EV, gkEv(r, "turn_started", { { "session_id", sid }, { "turn_number", 1 }, { "model_id", "grok-4.5" }, { "yolo_mode", false } }));
  r.advance(2100);
  t = r.tile(id);
  check("grok: a turn runs - grokState busy, its model and effort from summary.json, the title the prompt's first line until it has one of its own", t["grokState"] == "busy" && t["grokModel"] == "grok-4.5" && t["effort"] == "high" && t["title"] == "hello there", t.dump().substr(0, 400));
  const size_t w1 = p->writes.size();
  r.res(w, "holdAdd", { id, { { "kind", "typed" }, { "text", "and this" } } });
  r.advance(6000);
  check("grok: a prompt \"as if typed\" waits while a Grok tile works (keys mid-turn could meet a permission card)", p->writes.size() == w1, json(p->writes).dump().substr(0, 200));
  gkAdd(r, EV, gkEv(r, "tool_started", { { "tool_name", "run_terminal_command" } }) + gkEv(r, "phase_changed", { { "phase", "permission_prompt" } }) + gkEv(r, "permission_requested", { { "tool_name", "run_terminal_command" } }));
  r.feed(p, "\x1b]0;\xE2\x9A\xA0 Action Required - \xE2\xA0\x8B - Waiting - hello there - grok\x07");
  r.advance(2100);
  t = r.tile(id);
  check("grok: a permission waits - grokState waiting, grokWaitingFor permission; logged once", t["grokState"] == "waiting" && t["grokWaitingFor"] == "permission" && r.log.count("it asks for a yes or no: nothing is typed into it") == 1, t.dump().substr(0, 300));
  check("grok: its raw window title is never its name", t["title"] == "hello there");
  r.advance(15000);
  check("grok: nothing typed while it asks", p->writes.size() == w1);
  { const json e = r.call(w, "pauseTile", json::array({ id, json::object() }));
    check("grok: Pause refused while it asks (a key typed now would be the answer)", e["t"] == "err" && str(e["error"]).find("a key typed now would be the answer") != std::string::npos && p->writes.size() == w1, e.dump()); }
  gkAdd(r, EV, gkEv(r, "permission_resolved", { { "tool_name", "run_terminal_command" }, { "decision", "allow" }, { "wait_ms", 9000 } }) + gkEv(r, "phase_changed", { { "phase", "tool_execution" } }));
  r.feed(p, "\x1b]0;\xE2\xA0\x8B - Running: dir - hello there - grok\x07");
  r.advance(2100);
  check("grok: answered - busy again (the title's blink is waited out)", r.tile(id)["grokState"] == "busy" && r.tile(id)["grokWaitingFor"].is_null(), r.tile(id).dump().substr(0, 300));
  gkAdd(r, EV, gkEv(r, "tool_completed", { { "tool_name", "run_terminal_command" }, { "duration_ms", 900 }, { "outcome", "success" }, { "tool_call_id", "c1" } }) + gkEv(r, "tool_started", { { "tool_name", "ask_user_question" } }));
  r.advance(2100);
  check("grok: an open ask_user_question - waiting for its question; nothing typed", r.tile(id)["grokState"] == "waiting" && r.tile(id)["grokWaitingFor"] == "question" && p->writes.size() == w1);
  gkAdd(r, EV, gkEv(r, "tool_completed", { { "tool_name", "ask_user_question" }, { "duration_ms", 900 }, { "outcome", "success" }, { "tool_call_id", "c2" } }) + gkEv(r, "tool_started", { { "tool_name", "exit_plan_mode" } }));
  r.advance(2100);
  check("grok: an open exit_plan_mode - waiting for its plan review; nothing typed", r.tile(id)["grokState"] == "waiting" && r.tile(id)["grokWaitingFor"] == "plan" && p->writes.size() == w1);
  gkAdd(r, EV, gkEv(r, "tool_completed", { { "tool_name", "exit_plan_mode" }, { "duration_ms", 900 }, { "outcome", "success" }, { "tool_call_id", "c3" } }));
  gkAdd(r, UP, gkSaid(r, sid, "Two files are there.") + gkUp(r, sid, { { "sessionUpdate", "task_backgrounded" }, { "tool_call_id", "c9" }, { "task_id", "t-9" }, { "command", "ping" }, { "cwd", gkCwd() }, { "output_file", "o" } }, true));
  gkAdd(r, EV, gkEv(r, "turn_ended", { { "outcome", "completed" } }));
  r.files.put(gkDir(sid) + S() + "signals.json", json{ { "turnCount", 1 }, { "contextWindowUsage", 72 }, { "contextTokensUsed", 185000 }, { "contextWindowTokens", 256000 } }.dump());
  r.files.put(gkDir(sid) + S() + "summary.json", json{ { "info", { { "id", sid }, { "cwd", gkCwd() } } }, { "session_summary", "" }, { "generated_title", "List the folder" }, { "current_model_id", "grok-4.5" }, { "reasoning_effort", "high" } }.dump());
  r.advance(2100);
  t = r.tile(id);
  check("grok: the turn ended - idle, its last answer, its own title, its context (percent used, Codex's levels), the job it left running",
    t["grokState"] == "idle" && t["lastText"] == "Two files are there." && t["title"] == "List the folder" && t["context"] == 72.0 && t["grokContext"]["level"] == "yellow" && t["grokTasks"] == json::array({ "t-9" }), t.dump().substr(0, 600));
  r.advance(6000);
  check("grok: idle -> the waiting prompt goes in, ONE Enter", p->writes.size() == w1 + 2 && p->writes[w1] == as("and this") && p->writes[w1 + 1] == "\r", json(p->writes).dump().substr(0, 300));
  r.advance(30000);
  check("grok: no second Enter, ever", enters(p->typed()) == 2);

  // ---- refresh: its session resumed; the old process ended without a key
  { const size_t before = p->writes.size(); const uint64_t tok = p->token;
    r.send(w, { { "t", "call" }, { "rid", 9001 }, { "fn", "refreshTile" }, { "args", { id, json::object() } } });
    check("grok: a refresh ends the old process with no key - no Ctrl+C (it cancels its turn or clears what is typed), no Esc", r.ptys.wasKilled(tok) && p->writes.size() == before, json(p->writes).dump().substr(0, 200)); }
  r.advance(9000);
  { const PtySpawn s2 = r.ptys.spawned.back();
    check("grok: a refresh starts it again with its session: `--resume <id>` (its folder is there)", r.ptys.spawned.size() == 2 && s2.args == resumeArgs(sid), js::toString(json(s2.args))); }
  t = r.tile(id);
  check("grok: after the refresh it keeps its session and its last answer", t["grokSession"] == sid && t["lastText"] == "Two files are there.", t.dump().substr(0, 300));

  // ---- /new inside the tile: its process opens another session; the tile follows it (active_sessions.json, its pid)
  fake::Pty* p2 = r.ptys.last();
  gkActive(r, { { sid, p2->pid() } });
  r.feed(p2, "\x1b[2J\x1b[H> Build anything\r\n");
  r.advance(4100);
  gkMake(r, GK_B); r.clock.t += 1000;
  gkActive(r, { { sid, p2->pid() }, { GK_B, p2->pid() } });
  r.advance(2100);
  check("grok: /new inside it - the tile follows its process to the newer session, says so, saves it", r.tile(id)["grokSession"] == GK_B && r.log.count("session " + sid + " -> " + std::string(GK_B)) == 1
    && r.tilesFile()["tiles"][0]["grokSession"] == GK_B, r.log.all().substr(0, 600));
  gkActive(r, { { "019b2f6e-0000-7000-8000-0000000000aa", 99 } });
  r.advance(2100);
  check("grok: another process's session is never followed", r.tile(id)["grokSession"] == GK_B);

  // ---- switched off in Settings: not offered, a new one refused, the running one stays
  r.call(w, "saveSettings", json::array({ { { "grok", { { "enabled", false }, { "model", "grok-4.5" } } } } }));
  m = r.fresh();
  { const json e = r.call(w, "newTile", json::array({ { { "kind", "grok" } } }));
    check("grok: switched off - found, not offered, a new tile refused by name; the running one stays", m["grokFound"] == true && m["grokOption"] == false && e["t"] == "err" && str(e["error"]) == "Grok tiles are switched off in Settings"
      && r.ptys.spawned.size() == 2 && r.tile(id)["kind"] == "grok", e.dump()); }
  { const json s = r.res(w, "getSettings");
    check("grok: getSettings says grokFound and its settings as they apply", s["grokFound"] == true && s["grok"]["enabled"] == false && s["grok"]["model"] == "grok-4.5" && s["grok"]["label"] == "gk", s.value("grok", json()).dump()); }
  r.deck->shutdown();
}

// ---------------------------------------------------------------- THE FENCE
void testGrokFence() {
  Rig r; r.opt.allowClaude = true; gkInstall(r);
  r.files.put(P("C:\\home\\.claude\\settings.json"), "{\"permissions\":{\"allow\":[\"Bash(*)\"]},\"env\":{\"SECRET\":\"x\"}}");
  r.files.put(P("C:\\state\\tiles.json"), json{ { "tiles", json::array({ gkTileJson("g1", GK_B) }) } }.dump());
  const ClientId w = r.boot();
  r.send(w, { { "t", "attach" }, { "id", "g1" } });
  r.advance(1000);
  check("grok fence: a restored Grok tile is not started while ~/.claude/settings.json exists and config.toml lacks the line - its pane says why and what to add",
    r.ptys.spawned.empty() && r.tile("g1")["exited"] == true && r.data(w, "g1").find("imported = true") != std::string::npos && r.data(w, "g1").find("[claude_compat]") != std::string::npos, r.data(w, "g1").substr(0, 300));
  const json e = r.call(w, "newTile", json::array({ { { "kind", "grok" } } }));
  check("grok fence: a new Grok tile is refused with the same words, nothing started, the deck writes nothing of Grok's", e["t"] == "err" && str(e["error"]).find("Claude's own settings") != std::string::npos
    && str(e["error"]).find(grok::configFile(r.env, P("C:\\home"))) != std::string::npos && r.ptys.spawned.empty() && !r.files.has(gkHome() + P("\\config.toml")) && r.log.count("a new Grok tile refused") == 1, e.dump());
  r.files.put(gkHome() + P("\\config.toml"), "[claude_compat]\nimported = true\n");
  const std::string id = str(r.res(w, "newTile", json::array({ { { "kind", "grok" } } })));
  check("grok fence: with [claude_compat] imported = true in Grok's config.toml it starts", !id.empty() && r.ptys.spawned.size() == 1, id);
  r.deck->shutdown();
}

// ---------------------------------------------------------------- the first real sign-in (Grok 1.0.112, 2026-12-17)
// Its composer has no placeholder: the sign-in screen's words were the newest known ones and the tile stayed at "setup".
void testGrokSignIn() {
  Rig r; r.opt.allowClaude = true; gkInstall(r);
  const ClientId w = r.boot();
  const std::string id = str(r.res(w, "newTile", json::array({ { { "kind", "grok" } } })));
  fake::Pty* p = r.ptys.last(); const std::string sid = r.ptys.spawned.back().args[3];
  r.feed(p, "\x1b[2J\x1b[HApprove in your browser to finish signing in.\r\n\r\n  TP6P-79Z7\r\n\r\nWaiting for approval\r\n");
  r.advance(20000);
  check("grok sign-in: its sign-in screen is up = setup, however long", r.tile(id)["grokState"] == "setup", r.tile(id).dump().substr(0, 300));
  r.feed(p, "\x1b[2J\x1b[H~/grok\r\n\xE2\x9D\xAF \r\n Grok 4.7 (high)\r\n");      // (no placeholder, the footer not drawn yet)
  r.advance(2100);
  check("grok sign-in: a composer it does not know, nothing in Grok's own files = still setup (nothing is typed on a guess)", r.tile(id)["grokState"] == "setup", r.tile(id).dump().substr(0, 300));
  gkMake(r, sid); gkActive(r, { { sid, p->pid() } });
  r.advance(4100);
  check("grok sign-in: active_sessions.json names its session with its pid = the first-run screens are past: idle", r.tile(id)["grokState"] == "idle", r.tile(id).dump().substr(0, 300));
  r.feed(p, "\x1b[2J\x1b[HApprove in your browser to finish signing in.\r\n");
  r.advance(2100);
  check("grok sign-in: a sign-in screen drawn later is setup again", r.tile(id)["grokState"] == "setup", r.tile(id).dump().substr(0, 300));
  r.feed(p, "\x1b[2J\x1b[H\xE2\x9D\xAF \r\n\x1b[1mShift+Tab\x1b[0m:mode\r\n");
  r.advance(2100);
  check("grok sign-in: ...until the composer's footer is drawn after it", r.tile(id)["grokState"] == "idle", r.tile(id).dump().substr(0, 300));
  r.deck->shutdown();
}
// The usage limit (the first real Grok hit it, 2026-12-17): its turn ends with an error and a card asks what to do. Enter there
// chooses "Upgrade tier", a digit any row: nothing of the deck may be typed while it is up.
void testGrokLimit() {
  Rig r; r.opt.allowClaude = true; gkInstall(r);
  const ClientId w = r.boot();
  const Up u = upTile(r, w);
  r.feed(u.p, "\x1b[2J\x1b[H  You hit your weekly limit.\r\n 1 ( ) Upgrade tier\r\n 2 ( ) Buy more credits\r\n 3 ( ) Try Again\r\n Tab:next answer\r\n");
  r.advance(2100);
  check("grok limit: the card is up = waiting, for its limit, though its files say the turn is over", r.tile(u.id)["grokState"] == "waiting" && r.tile(u.id)["grokWaitingFor"] == "limit", r.tile(u.id).dump().substr(0, 300));
  const size_t before = u.p->typed().size();
  r.res(w, "holdAdd", { u.id, { { "kind", "next" }, { "text", "1 more thing" } } });
  const json e = r.call(w, "pauseTile", json::array({ u.id, json::object() }));
  r.advance(30000);
  check("grok limit: a queued prompt waits and Pause is refused: not one key goes in", u.p->typed().size() == before && e["t"] == "err", e.dump().substr(0, 200));
  r.feed(u.p, "\x1b[2J\x1b[H\xE2\x9D\xAF \r\n\x1b[1mShift+Tab\x1b[0m:mode\r\n");
  r.advance(30000);
  check("grok limit: the card is gone (the composer's footer is back) = the queued prompt goes in", u.p->typed().find("1 more thing") != std::string::npos, u.p->typed().substr(0, 200));
  r.deck->shutdown();
}
// A RESUMED session (1.0.112) is named in active_sessions.json only once its first prompt goes in: its footer opens it. And a
// prompt answered within the 2.5 s the deck waits to confirm it is sent, not "typed?".
void testGrokResumed() {
  Rig r; r.opt.allowClaude = true; gkInstall(r);
  const std::string A = "019b2f6e-1c4a-7d21-9e3b-5a1c2d3e4f50";
  gkMake(r, A, gkCwd(), "Old work");
  r.clock.t += 600000;
  r.files.put(P("C:\\state\\tiles.json"), json{ { "tiles", json::array({ gkTileJson("g1", A) }) } }.dump());
  const ClientId w = r.boot();
  r.advance(20000);
  check("grok resumed: nothing drawn, nothing in its files = not open yet", r.tile("g1")["grokState"] == "setup", r.tile("g1").dump().substr(0, 300));
  fake::Pty* p = r.ptys.last();
  r.feed(p, "\x1b[2J\x1b[H\xE2\x9D\xAF \r\n\x1b[1mShift+Tab\x1b[0m:mode\r\n");
  r.advance(2100);
  check("grok resumed: its composer's footer = open: idle, with active_sessions.json silent", r.tile("g1")["grokState"] == "idle", r.tile("g1").dump().substr(0, 300));
  r.feed(p, "Login with the admin account, then...\r\n");
  r.advance(2100);
  check("grok resumed: an answer with the words of a welcome screen does not make it setup", r.tile("g1")["grokState"] == "idle", r.tile("g1").dump().substr(0, 300));
  const json item = r.res(w, "holdAdd", { "g1", { { "kind", "next" }, { "text", "say pong" } } });
  for (int i = 0; i < 400 && p->typed().find("say pong") == std::string::npos; i++) r.advance(100);
  r.advance(500);                                          // the text, then its Enter
  gkAdd(r, gkDir(A) + S() + "events.jsonl", gkEv(r, "turn_started", { { "session_id", A } })); r.advance(200);
  gkAdd(r, gkDir(A) + S() + "events.jsonl", gkEv(r, "turn_ended", { { "outcome", "completed" } }));
  r.advance(9000);
  std::string text; r.files.read(P("C:\\state\\held-prompts.json"), text);
  check("grok resumed: a held prompt whose turn was over before the deck looked is sent, with no doubt", text.find("\"sent\"") != std::string::npos && text.find("did not turn busy") == std::string::npos, text.substr(0, 500));
  r.deck->shutdown();
}
// ---------------------------------------------------------------- restore, the home folder, absent, no-claude
void testGrokRestore() {
  Rig r; r.opt.allowClaude = true; gkInstall(r);
  const std::string A = "019b2f6e-1c4a-7d21-9e3b-5a1c2d3e4f50";
  gkMake(r, A, gkCwd(), "Old work");
  gkAdd(r, gkDir(A) + S() + "events.jsonl", gkEv(r, "turn_started", { { "session_id", A } }));    // a turn its last process left open
  r.clock.t += 600000;
  r.files.put(P("C:\\state\\tiles.json"), json{ { "tiles", json::array({ gkTileJson("g1", A), gkTileJson("g2", GK_B), gkTileJson("g3", "", P("C:\\home")) }) } }.dump());
  r.boot();
  r.advance(6000);
  check("grok restore: three tiles come back", r.ptys.spawned.size() == 3, std::to_string(r.ptys.spawned.size()));
  if (r.ptys.spawned.size() == 3) {
    check("grok restore: one whose session has its folder resumes it", r.ptys.spawned[0].args == resumeArgs(A), js::toString(json(r.ptys.spawned[0].args)));
    const std::vector<std::string>& b = r.ptys.spawned[1].args;
    check("grok restore: one whose session never made its folder (its first start never got past Grok's first-run screens) gets a NEW id, said in the log",
      b.size() > 3 && b[2] == "-s" && b[3] != GK_B && grok::isSessionId(b[3]) && r.log.count(std::string("its session ") + GK_B + " never made its folder") == 1 && r.tile("g2")["grokSession"] == b[3], js::toString(json(b)));
    check("grok restore: one saved in the home folder starts in ~/grok instead, said in the log (never the home folder)", r.ptys.spawned[2].cwd == gkCwd() && r.ptys.spawned[2].args[1] == gkCwd()
      && r.log.count("is the home folder or holds it: never a Grok tile's folder") == 1, r.ptys.spawned[2].cwd);
  }
  // (the first real Grok, 2026-12-17: the id a restored tile was started with was never written, so every start made another session)
  if (r.ptys.spawned.size() == 3) {
    r.advance(90000);
    std::string text; r.files.read(P("C:\\state\\tiles.json"), text); const json saved = json::parse(text, nullptr, false);
    std::string g2; if (saved.is_object()) for (const json& x : saved["tiles"]) if (x["id"] == "g2" && x["grokSession"].is_string()) g2 = x["grokSession"].get<std::string>();
    check("grok restore: the new id is in tiles.json once the deck has restored, with nothing else happening", g2 == r.ptys.spawned[1].args[3], text.substr(0, 400));
  }
  json t = r.tile("g1");
  check("grok restore: its title from its summary.json; a turn the LAST process left open is not busy now; its session not seen open yet = setup", t["title"] == "Old work" && t["grokState"] == "setup", t.dump().substr(0, 300));
  fake::Pty* p1 = nullptr; for (const auto& kv : r.ptys.live) if (kv.second->spec.args == resumeArgs(A)) p1 = kv.second;
  if (p1) r.feed(p1, "\x1b[2J\x1b[H> Build anything\r\n");
  r.advance(2100);
  t = r.tile("g1");
  check("grok restore: its session's composer drawn (active_sessions.json not written yet) = open: idle", p1 && t["grokState"] == "idle", t.dump().substr(0, 300));
  r.deck->shutdown();
}
void testGrokAbsent() {
  Rig r; r.opt.allowClaude = true;
  r.files.put(P("C:\\state\\tiles.json"), json{ { "tiles", json::array({ gkTileJson("g1", GK_B) }) } }.dump());
  const ClientId w = r.boot();
  const json m = r.fresh();
  check("grok absent: the meta has none of its keys", !m.contains("grokFound") && !m.contains("grokOption") && !m.contains("grokLabel"));
  check("grok absent: a saved Grok tile is not started", r.ptys.spawned.empty() && r.tile("g1").is_null());
  const json e = r.call(w, "newTile", json::array({ { { "kind", "grok" } } }));
  check("grok absent: newTile {kind:'grok'} is refused by name", e["t"] == "err" && str(e["error"]) == "Grok is not installed on this machine" && r.ptys.spawned.empty(), e.dump());
  const json s = r.res(w, "getSettings");
  check("grok absent: getSettings says grokFound false; the settings keep the defaults", s["grokFound"] == false && s["grok"] == grok::settingsOf(json()), s.value("grok", json()).dump());
  r.deck->shutdown();
}
void testGrokNoClaude() {
  Rig r; gkInstall(r);
  r.files.put(P("C:\\state\\tiles.json"), json{ { "tiles", json::array({ gkTileJson("g1", GK_B) }) } }.dump());
  const ClientId w = r.boot();
  const json m = r.fresh();
  check("grok (no-claude deck): found, not offered", m["grokFound"] == true && m["grokOption"] == false);
  r.send(w, { { "t", "attach" }, { "id", "g1" } });
  check("grok (no-claude deck): a saved Grok tile is not started: its pane says why, the tile is kept", r.ptys.spawned.empty() && r.tile("g1")["exited"] == true && r.data(w, "g1").find("allowClaude") != std::string::npos);
  const json e = r.call(w, "newTile", json::array({ { { "kind", "grok" } } }));
  check("grok (no-claude deck): newTile refused", e["t"] == "err" && str(e["error"]).find("allowClaude") != std::string::npos && r.ptys.spawned.empty(), e.dump());
  r.deck->shutdown();
}

// ---------------------------------------------------------------- Pause / Resume: only at its idle prompt, never an Esc
void testGrokPause() {
  Rig r; r.opt.allowClaude = true; gkInstall(r);
  const ClientId w = r.boot();
  const Up u = upTile(r, w);
  const std::string EV = gkDir(u.sid) + S() + "events.jsonl", UP = gkDir(u.sid) + S() + "updates.jsonl";
  const std::string PD = gkCwd() + P("\\.flight-deck\\pause"), file = PD + S() + u.sid + ".md", IGN = gkCwd() + P("\\.flight-deck\\.gitignore");
  check("grok pause: the tile is up and idle", r.tile(u.id)["grokState"] == "idle", r.tile(u.id).dump().substr(0, 300));
  // busy: refused, nothing typed
  gkAdd(r, UP, gkUser(r, u.sid, "Work on it", 0)); gkAdd(r, EV, gkEv(r, "turn_started", { { "session_id", u.sid } }));
  r.advance(2100);
  size_t n0 = u.p->writes.size();
  { const json e = r.call(w, "pauseTile", json::array({ u.id, json::object() }));
    check("grok pause: refused while it works, with when to try again - no Esc, no Ctrl+C, no queued line", e["t"] == "err" && str(e["error"]).find("Grok is working") != std::string::npos && u.p->writes.size() == n0 && r.tile(u.id)["pause"].is_null(), e.dump()); }
  check("grok pause: Pause all skips it and says why in the log", r.res(w, "pauseAll", json::array({ json::object() })) == 0 && r.log.count("not paused with the others: Grok is working") == 1 && u.p->writes.size() == n0, r.log.all().substr(0, 400));
  gkAdd(r, UP, gkSaid(r, u.sid, "Done.")); gkAdd(r, EV, gkEv(r, "turn_ended", { { "outcome", "completed" } }));
  r.advance(2100);
  // idle: the PAUSE goes in, as plain keys on Windows, its file in its own folder
  const std::string textP = prompts::builtin("grok.pause.deck");
  check("grok pause: idle -> Pause is taken", r.res(w, "pauseTile", json::array({ u.id, json::object() })) == true && r.tile(u.id)["pause"]["state"] == "pausing", r.tile(u.id)["pause"].dump());
  r.advance(1000);
  check("grok pause: the grok.pause.deck text, its file <start folder>/.flight-deck/pause/<session>.md filled in, " + std::string(win() ? "one line of plain keys, no escape" : "a bracketed paste") + ", then one Enter; no Esc first",
    u.p->writes.size() == n0 + 2 && u.p->writes[n0] == as(pauseFill(textP, file, "")) && u.p->writes[n0 + 1] == "\r" && u.p->writes[n0].find("PAUSED Grok - " + file) != std::string::npos,
    json(u.p->writes.size() > n0 ? u.p->writes[n0].substr(0, 120) : std::string()).dump());
  check("grok pause: the deck made that folder and a .gitignore beside it", r.files.isDir(PD) && r.files.get(IGN) == "*\n");
  gkAdd(r, UP, gkUser(r, u.sid, pauseFill(textP, file, ""), 1)); gkAdd(r, EV, gkEv(r, "turn_started", { { "session_id", u.sid } }));
  r.advance(2100);
  gkAdd(r, UP, gkSaid(r, u.sid, "Wrote it.\nPAUSED Grok - " + file)); gkAdd(r, EV, gkEv(r, "turn_ended", { { "outcome", "completed" } }));
  r.advance(4100);
  check("grok pause: its answer's line \"PAUSED Grok - <file>\", its turn over -> paused; logged as a Grok tile's", r.tile(u.id)["pause"]["state"] == "paused" && r.log.count("(grok): PAUSE sent (" + file + ")") == 1, r.tile(u.id)["pause"].dump());
  n0 = u.p->writes.size();
  check("grok resume: Resume is taken", r.res(w, "resumeTile", json::array({ u.id })) == true);
  r.advance(1000);
  check("grok resume: the grok.resume.deck text at its idle prompt, no Esc, then one Enter", u.p->writes.size() == n0 + 2 && u.p->writes[n0].find("RESUME:") != std::string::npos && u.p->writes[n0].find("\"" + file + "\"") != std::string::npos
    && u.p->writes[n0].find("{restartedAt}") == std::string::npos && u.p->writes[n0 + 1] == "\r" && (win() ? u.p->writes[n0].find('\x1b') == std::string::npos : u.p->writes[n0].compare(0, 6, "\x1b[200~") == 0), json(u.p->writes).dump().substr(0, 300));
  r.deck->shutdown();
}

// ---------------------------------------------------------------- 0.9.14: a background task holds a Grok tile at "pausing" (as a Gemini tile's open tasks do)
void testGrokPauseJobs() {
  Rig r; r.opt.allowClaude = true; gkInstall(r);
  const ClientId w = r.boot();
  const Up u = upTile(r, w);
  const std::string EV = gkDir(u.sid) + S() + "events.jsonl", UP = gkDir(u.sid) + S() + "updates.jsonl";
  const std::string file = gkCwd() + P("\\.flight-deck\\pause") + S() + u.sid + ".md";
  const std::string textP = prompts::builtin("grok.pause.deck");
  gkAdd(r, UP, gkUser(r, u.sid, "Start the watcher", 0)); gkAdd(r, EV, gkEv(r, "turn_started", { { "session_id", u.sid } }));
  r.advance(2100);
  gkAdd(r, UP, gkUp(r, u.sid, { { "sessionUpdate", "task_backgrounded" }, { "tool_call_id", "c9" }, { "task_id", "t-9" }, { "command", "ping" }, { "cwd", gkCwd() }, { "output_file", "o" } }, true) + gkSaid(r, u.sid, "It runs."));
  gkAdd(r, EV, gkEv(r, "turn_ended", { { "outcome", "completed" } }));
  r.advance(2100);
  check("grok pause, a task in the background: Pause is taken at its idle prompt", r.res(w, "pauseTile", json::array({ u.id, json::object() })) == true && r.tile(u.id)["pause"]["state"] == "pausing", r.tile(u.id).dump().substr(0, 300));
  r.advance(1000);
  gkAdd(r, UP, gkUser(r, u.sid, pauseFill(textP, file, ""), 1)); gkAdd(r, EV, gkEv(r, "turn_started", { { "session_id", u.sid } }));
  r.advance(2100);
  gkAdd(r, UP, gkSaid(r, u.sid, "Wrote it.\nPAUSED Grok - " + file)); gkAdd(r, EV, gkEv(r, "turn_ended", { { "outcome", "completed" } }));
  r.advance(4100);
  check("grok pause, a task in the background: its PAUSED line while the task still runs -> still pausing", r.tile(u.id)["pause"]["state"] == "pausing", r.tile(u.id)["pause"].dump());
  gkAdd(r, UP, gkUp(r, u.sid, { { "sessionUpdate", "task_completed" }, { "task_snapshot", { { "task_id", "t-9" }, { "tool_call_id", "c9" }, { "command", "ping" } } }, { "will_wake", false } }, true));
  r.advance(4100);
  check("grok pause, a task in the background: the task ended -> paused", r.tile(u.id)["pause"]["state"] == "paused", r.tile(u.id)["pause"].dump());
  r.deck->shutdown();
}

// ---------------------------------------------------------------- 0.9.14: deck-ctl compact from a Grok tile, and a Start sessions row for a Grok session
void testGrokCtlCompact() {
  Rig r; r.opt.allowClaude = true; gkInstall(r);
  const ClientId w = r.boot();
  const Up u = upTile(r, w);
  const std::string EV = gkDir(u.sid) + S() + "events.jsonl", UP = gkDir(u.sid) + S() + "updates.jsonl";
  gkAdd(r, UP, gkUser(r, u.sid, "Work on it", 0)); gkAdd(r, EV, gkEv(r, "turn_started", { { "session_id", u.sid } }));
  r.advance(2100);
  std::string key; for (const auto& kv : u.p->spec.env) if (kv.first == "CLAUDE_DECK_TILE_KEY") key = kv.second;
  const std::string base = P("C:\\state\\links\\") + u.id + ".1764795610000-c0c0c0";
  const size_t n0 = u.p->writes.size();
  r.files.put(base + ".request.json", json{ { "op", "ctl.compact" }, { "tile", u.id }, { "key", key }, { "at", r.clock.t } }.dump());
  r.advance(kLinksPollMs + 500);
  const json ans = r.files.getJson(base + ".result.json");
  r.advance(2500);
  size_t compacts = 0, others = 0; std::string seen;
  const json heldNow = r.tile(u.id)["held"];           // (a copy: the tile's own json is gone when the statement ends)
  for (const json& h : heldNow) { seen += str(h["kind"]) + "/" + str(h["state"]) + ": " + str(h["text"]).substr(0, 40) + " | "; if (str(h["text"]) == "/compact") compacts++; else others++; }
  check("grok ctl compact: from its own tile the deck holds Grok's bare /compact and the carry-on; nothing is typed while it works",
    ans.is_object() && ans.value("ok", false) && str(ans["note"]).find("the deck holds /compact for this tile, and the carry-on after it") == 0 && compacts == 1 && others == 1 && u.p->writes.size() == n0, ans.dump() + " " + seen);
  gkAdd(r, UP, gkSaid(r, u.sid, "Saved my state.")); gkAdd(r, EV, gkEv(r, "turn_ended", { { "outcome", "completed" } }));
  r.advance(6100);
  bool typed = false; for (size_t i = n0; i < u.p->writes.size(); i++) if (u.p->writes[i] == as("/compact")) typed = true;
  check("grok ctl compact: its turn over -> the /compact line is typed at its idle prompt", typed, json(std::vector<std::string>(u.p->writes.begin() + (long long)n0, u.p->writes.end())).dump().substr(0, 300));
  r.deck->shutdown();
}
void testGrokLaunchRow() {
  Rig a; a.opt.allowClaude = true; a.opt.launchStateDir = P("C:\\launch"); gkInstall(a);
  a.files.makeDirs(P("C:\\launch"));
  const ClientId w = a.boot();
  const std::string run = P("C:\\runs\\SHELF RUN 5"), id = "lp-ffff4444aaaa", k = "SHELF5 \xC2\xB7 6 Grok count", m = "SHELF5 \xC2\xB7 7 Grok words";
  a.files.put(run + P("\\6\\ASK.md"), "Count the shelf labels.\n");
  a.files.put(run + P("\\7\\ASK.md"), "Read the shelf labels.\n");
  a.files.put(P("C:\\launch\\") + id + ".json", json{ { "v", 1 }, { "id", id }, { "run", run }, { "title", "SHELF RUN 5" }, { "built", a.clock.t - 60000 },
    { "sessions", json::array({ { { "order", 1 }, { "dir", "6" }, { "tile", k }, { "ai", "grok" }, { "model", "grok-4.5 \xC2\xB7 high" }, { "does", "counts" } },
      { { "order", 2 }, { "dir", "7" }, { "tile", m }, { "ai", "Grok" }, { "model", "the strong one" } } }) } }.dump());
  a.advance(4500);
  const json L = a.fresh()["launches"];
  const bool listed = L.size() == 1 && L[0]["rows"].size() == 2;
  check("launch pages, a Grok row: listed with the Grok account its tile would start on, no /rename to copy, and what Start hands Grok (-m, its effort)", listed && L[0]["rows"][0]["ai"] == "grok" && L[0]["rows"][0]["acct"].is_object()
    && L[0]["rows"][0]["acct"]["ai"] == "grok" && str(L[0]["rows"][0]["acct"]["label"]).find("Grok") == 0 && L[0]["rows"][0]["why"].is_null() && L[0]["rows"][0]["rename"] == ""
    && L[0]["rows"][0]["modelId"] == "grok-4.5" && L[0]["rows"][0]["effort"] == "high", L.dump().substr(0, 600));
  if (!listed) return;
  check("launch pages, a Grok row: words that are no model name set nothing", L[0]["rows"][1]["modelId"].is_null() && L[0]["rows"][1]["effort"].is_null() && L[0]["rows"][1]["why"].is_null(), L[0]["rows"][1].dump());
  const size_t before = a.ptys.spawned.size();
  const std::string x = str(a.res(w, "newTile", json::array({ { { "kind", "claude" }, { "launch", { { "id", id }, { "dir", "6" } } } } })));
  check("launch pages, a Grok row: Start answers with its tile", !x.empty(), x);
  if (x.empty()) return;
  { const json t = a.tile(x);
    const PtySpawn sp = a.ptys.spawned.back();
    bool mo = false, ef = false;
    for (size_t i = 0; i + 1 < sp.args.size(); i++) { if (sp.args[i] == "-m" && sp.args[i + 1] == "grok-4.5") mo = true; if (sp.args[i] == "--reasoning-effort" && sp.args[i + 1] == "high") ef = true; }
    check("launch pages, a Grok row: Start opens a GROK tile (0.9.14), named for the row, on the row's model and effort, its ask held for its first prompt", a.ptys.spawned.size() == before + 1 && sp.file == gkExe() && t["kind"] == "grok" && t["title"] == k
      && mo && ef && t["held"].size() == 1 && t["held"][0]["kind"] == "next" && t["held"][0]["text"] == "Count the shelf labels.", json(sp.args).dump() + " " + t.dump().substr(0, 400)); }
  const std::string y = str(a.res(w, "newTile", json::array({ { { "kind", "claude" }, { "launch", { { "id", id }, { "dir", "7" } } } } })));
  { const PtySpawn sp = a.ptys.spawned.back();
    bool mo = false; for (const std::string& s : sp.args) if (s == "-m" || s == "--reasoning-effort") mo = true;
    check("launch pages, a Grok row: a row whose words are no name starts on Grok's own model", !y.empty() && !mo && a.tile(y)["kind"] == "grok", json(sp.args).dump()); }
  const json L2 = a.fresh()["launches"];
  check("launch pages, a Grok row: ...both rows are started, and the page stays while their asks are not in", L2.size() == 1 && L2[0]["waiting"] == 0 && L2[0]["rows"][0]["started"]["wait"] == true && L2[0]["rows"][1]["started"]["wait"] == true, L2.dump().substr(0, 300));
  a.deck->shutdown();
}

// ---------------------------------------------------------------- Prepare for compaction: the checkpoint, the bare /compact, the carry-on after it
void testGrokCheckpoint() {
  Rig r; r.opt.allowClaude = true; gkInstall(r);
  const ClientId w = r.boot();
  const Up u = upTile(r, w);
  const std::string EV = gkDir(u.sid) + S() + "events.jsonl", UP = gkDir(u.sid) + S() + "updates.jsonl";
  const std::string prep = prompts::builtin("grok.prep.continue"), line = prompts::builtin("grok.compact"), on = prompts::builtin("grok.carry-on");
  const size_t n0 = u.p->writes.size();
  r.res(w, "holdAdd", json::array({ u.id, { { "kind", "next" }, { "text", prep }, { "checkpoint", "ask" } } }));
  r.res(w, "holdAdd", json::array({ u.id, { { "kind", "next" }, { "text", line }, { "checkpoint", "need" } } }));
  r.res(w, "holdAdd", json::array({ u.id, { { "kind", "next" }, { "text", on }, { "checkpoint", "need" } } }));
  auto went = [&](const std::string& text) { for (size_t i = n0; i < u.p->writes.size(); i++) if (u.p->writes[i] == as(text)) return true; return false; };
  auto until = [&](const std::string& text) { for (int i = 0; i < 80 && !went(text); i++) r.advance(250); r.advance(400); return went(text); };
  const bool first = until(prep) && !went(line);
  gkAdd(r, UP, gkUser(r, u.sid, prep, 0)); gkAdd(r, EV, gkEv(r, "turn_started", { { "session_id", u.sid } }));
  r.advance(30000);
  check("grok prep: the checkpoint prompt goes first; while its turn runs the /compact is held", first && !went(line), json(u.p->writes).dump().substr(0, 200));
  gkAdd(r, UP, gkSaid(r, u.sid, "CHECKPOINT 2027-01-15 08:00:00 UTC\nRead first: /x\nNext step: none\nHolds: none\nKeep: continue, x\nCHECKPOINT READY")); r.clock.t += 1500;
  gkAdd(r, EV, gkEv(r, "turn_ended", { { "outcome", "completed" } }));
  check("grok prep: CHECKPOINT READY -> the bare /compact, alone", until(line) && !went(on) && line == "/compact", json(u.p->writes).dump().substr(0, 300));
  r.advance(30000);
  check("grok prep: the /compact the deck typed counts as running until its end is written: the carry-on waits; the tile says busy", !went(on) && r.tile(u.id)["grokState"] == "busy" && enters(u.p->typed()) == 2, r.tile(u.id).dump().substr(0, 200));
  gkAdd(r, UP, gkUp(r, u.sid, { { "sessionUpdate", "auto_compact_completed" }, { "tokens_before", 180000 }, { "tokens_after", 20000 } }, true));
  check("grok prep: the compaction's end (auto_compact_completed) -> the carry-on goes in, then one Enter", until(on) && enters(u.p->typed()) == 3, json(u.p->writes).dump().substr(0, 300));
  r.advance(30000);
  check("grok prep: no Enter was ever pressed a second time", enters(u.p->typed()) == 3);

  // a CHECKPOINT BLOCKED answer drops the series: nothing behind it is typed
  const size_t n1 = u.p->writes.size();
  r.res(w, "holdAdd", json::array({ u.id, { { "kind", "next" }, { "text", prep }, { "checkpoint", "ask" } } }));
  r.res(w, "holdAdd", json::array({ u.id, { { "kind", "next" }, { "text", line }, { "checkpoint", "need" } } }));
  for (int i = 0; i < 80 && u.p->writes.size() == n1; i++) r.advance(250);
  r.advance(400);
  gkAdd(r, UP, gkUser(r, u.sid, prep, 1)); gkAdd(r, EV, gkEv(r, "turn_started", { { "session_id", u.sid } }));
  r.advance(2100);
  gkAdd(r, UP, gkSaid(r, u.sid, "CHECKPOINT BLOCKED: no task record")); r.clock.t += 1500;
  gkAdd(r, EV, gkEv(r, "turn_ended", { { "outcome", "completed" } }));
  r.advance(20000);
  bool again = false; for (size_t i = n1 + 2; i < u.p->writes.size(); i++) if (u.p->writes[i] == as(line)) again = true;
  check("grok prep: CHECKPOINT BLOCKED -> the /compact behind it is never typed", !again && r.log.count("no checkpoint: the session answered \"CHECKPOINT BLOCKED: no task record\"") == 1, r.log.all().substr(0, 400));
  r.deck->shutdown();
}

// ---------------------------------------------------------------- closing: no key into it, the process is ended
void testGrokClose() {
  Rig r; r.opt.allowClaude = true; gkInstall(r);
  const ClientId w = r.boot();
  const Up u = upTile(r, w);
  const uint64_t tok = u.p->token;
  const size_t n0 = u.p->writes.size();
  r.send(w, { { "t", "call" }, { "rid", 9002 }, { "fn", "closeTile" }, { "args", { u.id } } });
  const bool noKey = r.ptys.wasKilled(tok) && u.p->writes.size() == n0;
  r.advance(8000);
  check("grok close: ended without a key - no Ctrl+C (it cancels its turn or clears what is typed), no Esc; the process is killed at once; the tile is gone", noKey && r.tile(u.id).is_null());
  r.deck->shutdown();
}

// ---------------------------------------------------------------- Past and Elsewhere
void testGrokLists() {
  Rig r; r.opt.allowClaude = true; gkInstall(r);
  r.files.put(gkHome() + P("\\config.toml"), "[claude_compat]\nimported = true\n");
  const std::string X1 = "019b0000-0000-7000-8000-000000000001", X2 = "019b0000-0000-7000-8000-000000000002", X3 = "019b0000-0000-7000-8000-000000000003", X4 = "019b0000-0000-7000-8000-000000000004";
  const std::string WORK = P("C:\\my work");
  r.files.dirs.insert(fake::norm(WORK));
  gkMake(r, X1, WORK, "Check the workspace");                               // a person's, closed
  gkMake(r, X3, WORK, "Runs in a terminal");                                // running outside the deck
  r.files.put(gkDir(X2, WORK) + S() + "summary.json", json{ { "info", { { "id", X2 }, { "cwd", WORK } } }, { "session_kind", "subagent" }, { "generated_title", "A subagent's" }, { "num_messages", 3 } }.dump());
  r.files.put(gkDir(X4, WORK) + S() + "summary.json", json{ { "info", { { "id", X4 }, { "cwd", WORK } } }, { "session_summary", "" }, { "num_messages", 0 } }.dump());   // an unused start
  const ClientId w = r.boot();
  auto find = [](const json& rows, const std::string& id) { for (const json& x : rows) if (x["sessionId"] == id) return x; return json(); };
  json past = r.res(w, "pastSessions");
  check("grok lists: Past has a Grok session - its label, title and folder from its summary.json; a subagent's and an unused start are left out",
    find(past, X1)["kind"] == "grok" && find(past, X1)["label"] == "gk" && find(past, X1)["title"] == "Check the workspace" && find(past, X1)["cwd"] == WORK && find(past, X2).is_null() && find(past, X4).is_null(), past.dump().substr(0, 600));
  // one runs in a terminal: active_sessions.json names it with its pid, and that pid is a running grok
  r.procs.snap = { { 901, 1, "grok.exe", "" } }; r.procs.alivePids.insert(901);
  gkActive(r, { { X3, 901 }, { X1, 777 } }, WORK);                          // (777: a crashed grok's leftover entry)
  json out = r.res(w, "externalSessions");
  check("grok lists: Elsewhere finds the one a running grok has open, with its pid (no lock file asked about); a leftover entry is not", find(out, X3)["pid"] == 901 && find(out, X3)["title"] == "Runs in a terminal" && find(out, X1).is_null() && r.procs.asked == 0, out.dump().substr(0, 400));
  past = r.res(w, "pastSessions");
  check("grok lists: what runs elsewhere is not past", find(past, X3).is_null() && !find(past, X1).is_null());
  const std::string id = str(r.res(w, "newTile", json::array({ { { "kind", "grok" }, { "account", "grok" }, { "sessionId", X1 }, { "cwd", WORK } } })));
  check("grok lists: a past Grok session opens with `--resume <id>` in its folder", r.ptys.spawned.size() == 1 && r.ptys.spawned[0].args == resumeArgs(X1, WORK) && r.tile(id)["grokSession"] == X1, js::toString(json(r.ptys.spawned.empty() ? json() : json(r.ptys.spawned[0].args))));
  check("grok lists: an open one is not opened twice", r.call(w, "newTile", json::array({ { { "kind", "grok" }, { "sessionId", X1 } } }))["error"] == "already open here");
  // taking one over: the fence first (nothing is ended when it could not start here), then the process that holds it
  r.files.put(P("C:\\home\\.claude\\settings.json"), "{}"); r.files.remove(gkHome() + P("\\config.toml"));
  { const json got = r.call(w, "adoptSession", { find(out, X3) }, 8000);
    check("grok lists: Bring it here is refused by the fence BEFORE the process there is ended", got["t"] == "err" && r.procs.killedTrees.empty(), got.dump()); }
  r.files.put(gkHome() + P("\\config.toml"), "[claude_compat]\nimported = true\n");
  { const json got = r.call(w, "adoptSession", { find(out, X3) }, 8000);
    check("grok lists: ...and with the line, the process that holds the session is ended and it resumes here", got["t"] == "ok" && r.procs.killedTrees == std::vector<uint32_t>{ 901 } && r.ptys.spawned.back().args == resumeArgs(X3, WORK), got.dump()); }
  r.deck->shutdown();
}

}  // namespace

void testGrokScenarios() {
  scenario("grok present", testGrokPresent); scenario("grok fence", testGrokFence); scenario("grok sign-in", testGrokSignIn); scenario("grok resumed", testGrokResumed); scenario("grok limit", testGrokLimit); scenario("grok restore", testGrokRestore); scenario("grok absent", testGrokAbsent);
  scenario("grok no-claude", testGrokNoClaude); scenario("grok pause", testGrokPause); scenario("grok pause, a background task", testGrokPauseJobs); scenario("grok ctl compact", testGrokCtlCompact); scenario("grok launch row", testGrokLaunchRow); scenario("grok checkpoint", testGrokCheckpoint); scenario("grok close", testGrokClose); scenario("grok lists", testGrokLists); scenario("grok looks beside", testGrokLooksBeside);
}
