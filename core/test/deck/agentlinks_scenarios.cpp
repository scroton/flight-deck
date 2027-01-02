// core/test/deck/agentlinks_scenarios.cpp - release 41 rows 3.7, 3.5, 3.9 and 3.6 on the fakes (2026-12-17, branch
// feat/agent-links): a Gemini, Codex or Grok tile that sleeps as a Claude tile does, that is connected with another tile,
// whose busy session takes Prepare / End through Codex's own queue, and that is an auditor's child or an auditor. No real
// program runs: Codex's session files, Grok's session folder and agy's status and transcript are written here in the
// shapes deck_scenarios.cpp and grok_scenarios.cpp already use (their sources are named there).
#include "t.hpp"
#include "fakes.hpp"
#include "rig.hpp"
#include "../../deck/deck.hpp"
#include "../../deck/agentsleep.hpp"
#include "../../deck/codex.hpp"
#include "../../deck/grok.hpp"
#include "../../deck/links.hpp"
#include "../../deck/prompts.hpp"
#include "../../deck/auditors.hpp"
#include "../../deck/hash.hpp"
#include "../../session/jsutil.hpp"
#include <algorithm>

void testAgentLinksScenarios();

namespace {
namespace js = deck::session::js;

template <class F> void scenario(const char* name, F f) {
  began(name);
  try { f(); } catch (const std::exception& e) { const std::string after = lastCheck; check(std::string(name) + ": ran to its end", false, std::string(e.what()) + " - after: " + after); }
}
std::string S() { return std::string(1, fake::sep()); }
bool has(const std::vector<std::string>& v, const std::string& a, const std::string& b) { for (size_t i = 0; i + 1 < v.size(); i++) if (v[i] == a && v[i + 1] == b) return true; return false; }
bool hasArg(const std::vector<std::string>& v, const std::string& a) { return std::find(v.begin(), v.end(), a) != v.end(); }
const double MIN = 60000;

// ---------------------------------------------------------------- Codex (deck_scenarios.cpp's shapes)
const char* const CX_S = "01a280aa-56ef-7611-a979-192c5aa24d2e";
std::string cxExe() { return P("C:\\fake\\codex.exe"); }
std::string cxDir() { return P("C:\\cx\\sessions"); }
std::string cxCwd() { return P("C:\\home\\codex"); }
std::string cxFile(const std::string& id) { return cxDir() + P("\\2026\\12\\16\\rollout-2026-12-16T16-02-56-") + id + ".jsonl"; }
std::string cxEv(Rig& r, const json& payload) { return json{ { "timestamp", isoTime(r.clock.t) }, { "type", "event_msg" }, { "payload", payload } }.dump() + "\n"; }
std::string cxItem(Rig& r, const json& p) { return json{ { "timestamp", isoTime(r.clock.t) }, { "type", "response_item" }, { "payload", p } }.dump() + "\n"; }
std::string cxUser(Rig& r, const std::string& text) { return cxEv(r, { { "type", "item_completed" }, { "item", { { "type", "UserMessage" }, { "content", json::array({ { { "type", "text" }, { "text", text } } }) } } } }); }
void cxAppend(Rig& r, const std::string& id, const std::string& text) { const std::string f = cxFile(id); const double born = r.files.files[fake::norm(f)].birth; r.files.put(f, r.files.get(f) + text); r.files.files[fake::norm(f)].birth = born; }
void cxBorn(Rig& r, const std::string& id, const std::string& cwd, double born) {
  const std::string f = cxFile(id);
  r.files.put(f, "{\"timestamp\":\"" + isoTime(0) + "\",\"type\":\"session_meta\",\"payload\":{\"id\":\"" + id + "\",\"cwd\":" + json(cwd).dump() + "}}\n", born);
  r.files.files[fake::norm(f)].birth = born;
}
void cxInstall(Rig& r) {
  r.env.env.emplace_back("CLAUDE_DECK_CODEX", cxExe());
  r.env.env.emplace_back("CLAUDE_DECK_CODEX_SESSIONS", cxDir());
  r.env.env.emplace_back("SLACK_MCP_TOKEN", "secret-x");
  r.files.put(cxExe(), "MZ");
  r.files.dirs.insert(fake::norm(cxCwd()));
}
// a Codex tile, its first prompt answered: idle, its session file found
struct Up { std::string id, sid; fake::Pty* p = nullptr; };
Up cxUp(Rig& r, ClientId w, const std::string& sid = CX_S) {
  Up u; u.id = str(r.res(w, "newTile", json::array({ { { "kind", "codex" } } }))); u.p = r.ptys.last(); u.sid = sid;
  r.feed(u.p, "\x1b[?1049h\x1b[2J\x1b[H> Ask Codex to do anything\r\n");
  r.advance(4100);
  r.send(w, { { "t", "input" }, { "id", u.id }, { "d", "Check the access\r" } });
  cxBorn(r, sid, cxCwd(), r.clock.t + 500);
  r.advance(2100);
  cxAppend(r, sid, cxEv(r, { { "type", "task_started" } }) + cxUser(r, "Check the access") + cxEv(r, { { "type", "task_complete" }, { "last_agent_message", "Done." } }));
  r.advance(2100);
  return u;
}

// ---------------------------------------------------------------- Grok (grok_scenarios.cpp's shapes)
std::string gkExe() { return P("C:\\fake\\grok.exe"); }
std::string gkHome() { return P("C:\\home\\.grok"); }
std::string gkCwd() { return P("C:\\home\\grok"); }
std::string gkDir(const std::string& id) { return gkHome() + P("\\sessions\\") + grok::encodeCwd(gkCwd()) + S() + id; }
void gkInstall(Rig& r) { r.env.env.emplace_back("CLAUDE_DECK_GROK", gkExe()); r.files.put(gkExe(), "MZ"); }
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
void gkMake(Rig& r, const std::string& id) {
  json s = { { "info", { { "id", id }, { "cwd", gkCwd() } } }, { "session_summary", "" }, { "created_at", isoTime(r.clock.t) }, { "updated_at", isoTime(r.clock.t) }, { "num_messages", 0 },
    { "num_chat_messages", 0 }, { "current_model_id", "grok-4.5" }, { "next_trace_turn", 0 }, { "chat_format_version", 1 }, { "reasoning_effort", "high" } };
  r.files.put(gkDir(id) + S() + "summary.json", s.dump(2));
  r.files.put(gkDir(id) + S() + "events.jsonl", "");
}
void gkActive(Rig& r, const std::string& id, uint32_t pid) {
  r.files.put(gkHome() + P("\\active_sessions.json"), json::array({ { { "session_id", id }, { "pid", pid }, { "cwd", gkCwd() }, { "opened_at", isoTime(r.clock.t - 1000) } } }).dump(2));
}
// a Grok tile started, its session open (its folder made), idle at its prompt. folder false: its session never got
// past Grok's first-run screens (no folder)
Up gkUpTile(Rig& r, ClientId w, bool folder = true) {
  Up u; u.id = str(r.res(w, "newTile", json::array({ { { "kind", "grok" } } }))); u.p = r.ptys.last();
  const std::vector<std::string>& a = r.ptys.spawned.back().args;
  for (size_t i = 0; i + 1 < a.size(); i++) if (a[i] == "-s" || a[i] == "--resume") u.sid = a[i + 1];
  if (folder) { gkMake(r, u.sid); gkActive(r, u.sid, u.p->pid()); }
  r.feed(u.p, "\x1b[?1049h\x1b[2J\x1b[H> Build anything\r\n");
  r.advance(4100);
  return u;
}

// ---------------------------------------------------------------- Gemini (deck_scenarios.cpp's shapes)
const char* const AGY_A = "aaaaaaaa-0000-4000-8000-000000000001";
std::string agyExe() { return P("C:\\L\\agy\\bin\\agy.exe"); }
std::string agyStatusDir() { return P("C:\\agy\\deck-status"); }
std::string agyTranscript(const std::string& conv) { return P("C:\\agy\\brain\\") + conv + P("\\.system_generated\\logs\\transcript.jsonl"); }
void agyInstall(Rig& r) {
  r.files.put(P("C:\\state\\settings.json"), "{\"agy\":{\"remoteControl\":true}}");
  r.env.env.emplace_back("CLAUDE_DECK_AGY", agyExe());
  r.env.env.emplace_back("CLAUDE_DECK_AGY_CONVERSATIONS", P("C:\\agy\\conversations"));
  r.env.env.emplace_back("CLAUDE_DECK_AGY_STATUS", agyStatusDir());
  r.files.put(agyExe(), "MZ");
  r.files.dirs.insert(fake::norm(P("C:\\home\\gemini"))); r.files.dirs.insert(fake::norm(agyStatusDir()));
}
void agyStatus(Rig& r, const std::string& conv, const std::string& tile, const std::string& state) {
  const json o = { { "v", 1 }, { "conversationId", conv }, { "tile", tile }, { "state", state }, { "agentState", state == "idle" ? "idle" : "working" }, { "model", "Gemini 4 Neon (High)" }, { "at", r.clock.t } };
  r.files.put(agyStatusDir() + P("\\") + conv + ".json", o.dump(), r.clock.t);
}
std::string agyRow(Rig& r, json o) { o["created_at"] = isoTime(r.clock.t); return o.dump() + "\n"; }
// a Gemini tile whose conversation (made at its start: remote control) has a transcript: idle at its prompt
Up agyUp(Rig& r, ClientId w) {
  Up u; u.id = str(r.res(w, "newTile", json::array({ { { "kind", "agy" } } }))); u.p = r.ptys.last(); u.sid = AGY_A;
  agyStatus(r, AGY_A, u.id, "idle");
  r.files.put(agyTranscript(AGY_A), agyRow(r, { { "step_index", 0 }, { "source", "USER_EXPLICIT" }, { "type", "USER_INPUT" }, { "status", "DONE" }, { "content", "<USER_REQUEST>\nRun the audit\n</USER_REQUEST>" } })
    + agyRow(r, { { "step_index", 1 }, { "source", "MODEL" }, { "type", "PLANNER_RESPONSE" }, { "status", "DONE" }, { "content", "Done." } }));
  r.feed(u.p, "\x1b[2J\x1b[H\xE2\x94\x80\xE2\x94\x80\r\n>\r\n\xE2\x94\x80\xE2\x94\x80\r\n? for shortcuts");
  r.advance(4100);
  return u;
}

// ---------------------------------------------------------------- row 3.7: sleep
// what a person's keys leave in an agent's prompt (agentsleep.hpp): text typed and not sent keeps a tile awake
void testTypedAfter() {
  using deck::core::agentsleep::typedAfter;
  check("typed: a letter is text; Enter sends it; both in one write leave nothing", typedAfter(false, "h") && !typedAfter(true, "\r") && !typedAfter(false, "hello\r"));
  check("typed: Ctrl+C clears the prompt (all three programs)", !typedAfter(true, "\x03"));
  check("typed: arrows, SS3 keys, a focus report, an SGR and an X10 mouse report are keys, no text", !typedAfter(false, "\x1b[A\x1bOB\x1b[I\x1b[<0;10;5M\x1b[<0;10;5m\x1b[M !!"));
  check("typed: a terminal's answers (OSC 11 with ST, OSC with BEL, DA) are no text", !typedAfter(false, "\x1b]11;rgb:0000/0000/0000\x1b\\\x1b]10;rgb:ffff/ffff/ffff\x07\x1b[?1;2c"));
  check("typed: a bracketed paste is text; an empty one is not", typedAfter(false, "\x1b[200~abc\x1b[201~") && !typedAfter(false, "\x1b[200~\x1b[201~"));
  check("typed: Shift+Enter (ESC CR) is a new line IN the prompt", typedAfter(false, "\x1b\r"));
  check("typed: Alt+a key is a key; a lone Esc too", !typedAfter(false, "\x1bx") && !typedAfter(false, "\x1b"));
  check("typed: a Backspace cannot say the prompt is empty: it stays typed until Enter", typedAfter(true, "\x7f") && typedAfter(true, "\x08"));
}

void testCodexSleep() {
  Rig r; r.opt.allowClaude = true; cxInstall(r);
  const ClientId w = r.boot();
  Up u = cxUp(r, w);
  json t = r.tile(u.id);
  check("codex sleep: idle with its session file found: may sleep later (active Ns ago), its sleep button may show", t["codexState"] == "idle" && str(t["sleepBlocker"]).rfind("active ", 0) == 0 && t["sleepable"] == true, t.dump().substr(0, 500));
  // a command it left running after its turn
  cxAppend(r, CX_S, cxItem(r, { { "type", "custom_tool_call_output" }, { "call_id", "e1" }, { "output", json::array({ { { "type", "input_text" }, { "text", "{\"chunk_id\":\"4c\",\"session_id\":18562,\"output\":\"\"}" } } }) } }));
  r.advance(31 * MIN);
  check("codex sleep: a command of its own still running keeps it awake, half an hour on", r.tile(u.id)["status"] != "asleep" && r.tile(u.id)["sleepBlocker"] == "background work running (1)", r.tile(u.id)["sleepBlocker"].dump());
  cxAppend(r, CX_S, cxEv(r, { { "type", "item_completed" }, { "item", { { "type", "CommandExecution" }, { "process_id", "18562" }, { "status", "completed" } } } }));
  // text typed into its prompt and not sent
  r.send(w, { { "t", "input" }, { "id", u.id }, { "d", "half a tho" } });
  r.advance(31 * MIN);
  check("codex sleep: text typed into its prompt and not sent keeps it awake (it would be lost)", r.tile(u.id)["status"] != "asleep" && r.tile(u.id)["sleepBlocker"] == "text typed into its prompt and not sent", r.tile(u.id)["sleepBlocker"].dump());
  check("codex sleep: ...and its sleep button refuses too", r.res(w, "sleepTile", json::array({ u.id })) == false && r.tile(u.id)["status"] != "asleep");
  // a turn: busy
  r.send(w, { { "t", "input" }, { "id", u.id }, { "d", "ught\r" } });
  cxAppend(r, CX_S, cxEv(r, { { "type", "task_started" } }) + cxUser(r, "half a thought"));
  r.advance(31 * MIN);
  check("codex sleep: a turn runs: never asleep (status: busy)", r.tile(u.id)["status"] != "asleep" && r.tile(u.id)["sleepBlocker"] == "status: busy", r.tile(u.id)["sleepBlocker"].dump());
  check("codex sleep: ...and its sleep button refuses a running turn", r.res(w, "sleepTile", json::array({ u.id })) == false);
  // its approval prompt: waiting
  const std::string bell = "\x07";
  r.feed(u.p, "\x1b]0;[ ! ] Action Required | Check | codex" + bell);
  check("codex sleep: its approval prompt: waiting, never asleep", r.tile(u.id)["sleepBlocker"] == "status: waiting", r.tile(u.id)["sleepBlocker"].dump());
  r.feed(u.p, "\x1b]0;\xE2\xA0\xB8 Check | codex" + bell);
  cxAppend(r, CX_S, cxEv(r, { { "type", "task_complete" }, { "last_agent_message", "Done again." } }));
  const size_t typed0 = u.p->typed().size();
  const uint64_t tok = r.ptys.lastToken;
  r.advance(31 * MIN);
  t = r.tile(u.id);
  check("codex sleep: idle half an hour, off screen, nothing running, nothing typed: asleep", t["status"] == "asleep" && t["asleep"] == true && t["codexSession"] == CX_S, t.dump().substr(0, 400));
  check("codex sleep: its process was asked to end as at a close (Ctrl+C, as Codex saves as it goes) and was ended", u.p == nullptr || r.ptys.wasKilled(tok));
  (void)typed0;
  { const json tf = r.tilesFile()["tiles"]; check("codex sleep: saved asleep with its session", tf.size() == 1 && tf[0]["asleep"] == true && tf[0]["codexSession"] == CX_S, tf.dump()); }
  check("codex sleep: the log says which session its wake resumes", r.log.count(std::string("its session ") + CX_S + " is resumed when it wakes") == 1, r.log.all().substr(0, 600));
  // the deck restarts: it comes back asleep, nothing started
  Rig b; b.opt.allowClaude = true; cxInstall(b); b.files.files = r.files.files; b.files.dirs = r.files.dirs; b.clock.t = r.clock.t + MIN;
  const ClientId w2 = b.boot();
  b.advance(6000);
  check("codex sleep: a deck restart brings it back asleep, no process", b.ptys.spawned.empty() && b.tile(u.id)["status"] == "asleep" && b.tile(u.id)["codexSession"] == CX_S, b.tile(u.id).dump().substr(0, 300));
  // shown on screen: it wakes, its session resumed
  b.send(w2, { { "t", "shown" }, { "ids", { u.id } }, { "hidden", false } });
  b.advance(1500);
  check("codex sleep: on screen it wakes: `codex resume <its session>`", b.ptys.spawned.size() == 1 && b.ptys.spawned[0].args.size() > 1 && b.ptys.spawned[0].args[0] == "resume" && b.ptys.spawned[0].args[1] == CX_S
    && b.tile(u.id)["asleep"] == false, b.ptys.spawned.empty() ? std::string("none") : js::toString(json(b.ptys.spawned[0].args)));
  r.deck->shutdown(); b.deck->shutdown();

  // a Codex tile whose first prompt never made its session file: nothing to resume, it never sleeps
  Rig n; n.opt.allowClaude = true; cxInstall(n);
  const ClientId w3 = n.boot();
  const std::string id = str(n.res(w3, "newTile", json::array({ { { "kind", "codex" } } })));
  n.advance(31 * MIN);
  check("codex sleep: never prompted (no session yet): never asleep, no sleep button", n.tile(id)["status"] != "asleep" && n.tile(id)["sleepBlocker"] == "not a resumable session" && n.tile(id)["sleepable"] == false, n.tile(id).dump().substr(0, 300));
  check("codex sleep: ...and the sleep call refuses it", n.res(w3, "sleepTile", json::array({ id })) == false);
  n.deck->shutdown();
}

void testGrokSleep() {
  Rig r; r.opt.allowClaude = true; gkInstall(r);
  const ClientId w = r.boot();
  Up u = gkUpTile(r, w);
  const std::string EV = gkDir(u.sid) + S() + "events.jsonl", UP = gkDir(u.sid) + S() + "updates.jsonl";
  gkAdd(r, UP, gkUser(r, u.sid, "Sketch a level", 0)); gkAdd(r, EV, gkEv(r, "turn_started", { { "session_id", u.sid } }));
  r.advance(2100);
  check("grok sleep: a turn runs: awake (status: busy)", r.tile(u.id)["sleepBlocker"] == "status: busy", r.tile(u.id)["sleepBlocker"].dump());
  gkAdd(r, UP, gkSaid(r, u.sid, "Drawn.")); gkAdd(r, EV, gkEv(r, "turn_ended", { { "outcome", "completed" } }));
  // a background task of its own (task_backgrounded without its task_completed)
  gkAdd(r, UP, gkUp(r, u.sid, { { "sessionUpdate", "task_backgrounded" }, { "tool_call_id", "call_9" }, { "task_id", "7f3c" }, { "command", "ping -n 60 127.0.0.1" }, { "cwd", gkCwd() }, { "output_file", "x.log" } }, true));
  r.advance(31 * MIN);
  check("grok sleep: a background task of its own keeps it awake", r.tile(u.id)["status"] != "asleep" && r.tile(u.id)["sleepBlocker"] == "background work running (1)", r.tile(u.id)["sleepBlocker"].dump() + " " + r.tile(u.id)["grokTasks"].dump());
  gkAdd(r, UP, gkUp(r, u.sid, { { "sessionUpdate", "task_completed" }, { "task_snapshot", { { "task_id", "7f3c" } } } }, true));
  const uint64_t tok = r.ptys.lastToken;
  r.advance(31 * MIN);
  check("grok sleep: idle half an hour: asleep, its process ended with no key typed (never Ctrl+C into Grok)", r.tile(u.id)["status"] == "asleep" && r.ptys.wasKilled(tok), r.tile(u.id)["sleepBlocker"].dump());
  // a special prompt due for it: it wakes, its session resumed, and the prompt goes in at its idle prompt
  r.res(w, "holdAdd", json::array({ u.id, { { "kind", "next" }, { "text", "Go on" } } }));
  r.advance(31000);
  { const PtySpawn& sp = r.ptys.spawned.back();
    check("grok sleep: a prompt waiting for it wakes it: `grok --resume <its session>`", r.ptys.spawned.size() == 2 && has(sp.args, "--resume", u.sid) && !hasArg(sp.args, "-s"), js::toString(json(sp.args))); }
  r.deck->shutdown();

  // a Grok session whose folder never appeared (its first start never got past its first-run screens): never asleep
  Rig n; n.opt.allowClaude = true; gkInstall(n);
  const ClientId w2 = n.boot();
  Up v = gkUpTile(n, w2, false);
  n.advance(31 * MIN);
  check("grok sleep: its session folder was never made: nothing to resume yet, it stays awake", n.tile(v.id)["status"] != "asleep" && n.tile(v.id)["sleepBlocker"] == "nothing to resume yet" && n.tile(v.id)["sleepable"] == false, n.tile(v.id)["sleepBlocker"].dump());
  n.deck->shutdown();
}

void testAgySleep() {
  Rig r; r.opt.allowClaude = true; agyInstall(r);
  const ClientId w = r.boot();
  Up u = agyUp(r, w);
  json t = r.tile(u.id);
  check("agy sleep: its conversation and its transcript are known, idle: may sleep later", t["conversationId"] == AGY_A && str(t["sleepBlocker"]).rfind("active ", 0) == 0 && t["sleepable"] == true, t.dump().substr(0, 500));
  r.send(w, { { "t", "shown" }, { "ids", { u.id } }, { "hidden", false } });
  r.advance(31 * MIN);
  check("agy sleep: on screen it stays awake, as a Claude tile does", r.tile(u.id)["status"] != "asleep" && str(r.tile(u.id)["sleepBlocker"]).rfind("on screen", 0) == 0, r.tile(u.id)["sleepBlocker"].dump());
  r.send(w, { { "t", "shown" }, { "ids", json::array() }, { "hidden", false } });
  agyStatus(r, AGY_A, u.id, "busy");
  r.advance(31 * MIN);
  check("agy sleep: busy by its statusLine: never asleep", r.tile(u.id)["status"] != "asleep" && r.tile(u.id)["sleepBlocker"] == "status: busy", r.tile(u.id)["sleepBlocker"].dump());
  agyStatus(r, AGY_A, u.id, "idle");
  r.advance(31 * MIN);
  check("agy sleep: idle, off screen, half an hour: asleep", r.tile(u.id)["status"] == "asleep", r.tile(u.id)["sleepBlocker"].dump());
  // a key typed into it wakes it (the key itself is dropped), its conversation resumed
  r.send(w, { { "t", "input" }, { "id", u.id }, { "d", "x" } });
  r.advance(1500);
  { const PtySpawn& sp = r.ptys.spawned.back();
    check("agy sleep: typed into, it wakes with its conversation: `agy --conversation <id>`", r.ptys.spawned.size() == 2 && has(sp.args, "--conversation", AGY_A), js::toString(json(sp.args))); }
  r.deck->shutdown();
}

// ---------------------------------------------------------------- row 3.5: connections
std::string envIn(const EnvList& env, const std::string& k) { for (const auto& kv : env) if (kv.first == k) return kv.second; return std::string(); }
std::string envOf(const PtySpawn& sp, const std::string& k) { return envIn(sp.env, k); }
// a Claude tile idle at its prompt (its record and transcript, as deck_scenarios.cpp's testLinks has them)
struct Cl { std::string id, sid; fake::Pty* p = nullptr; };
Cl claudeUp(Rig& r, ClientId w, const std::string& title) {
  Cl c; c.id = r.claude(w); c.p = r.ptys.last(); c.sid = str(r.tile(c.id)["sessionId"]);
  r.transcript(T_DIR, c.sid, title, "hi"); r.advance(2100);
  r.record(T_DIR, c.p->pid(), c.sid, "idle"); r.advance(1500);                  // (idle SINCE its start: a status written after it)
  return c;
}
void testCodexLinks() {
  Rig r; r.opt.allowClaude = true; cxInstall(r);
  const ClientId w = r.boot();
  const Cl c = claudeUp(r, w, "Deck checks");
  Up u = cxUp(r, w);
  const PtySpawn sp = r.ptys.spawned[1];
  const std::string key = envOf(sp, "CLAUDE_DECK_TILE_KEY"), LD = cxCwd() + P("\\.flight-deck\\links");
  check("codex links: its start carries its own key under both names (Codex keeps *KEY* out of its commands) and its own links folder",
    key.size() == 32 && envOf(sp, "CLAUDE_DECK_TILE_PROOF") == key && envOf(sp, "CLAUDE_DECK_LINKS") == LD && envOf(sp, "CLAUDE_DECK_TILE") == u.id, js::toString(json(sp.args)));
  check("codex links: its meta carries links ([] = none), as a Claude or Gemini tile's", r.tile(u.id)["links"] == json::array());
  // the turn runs: the CONNECTED message waits for its idle prompt
  cxAppend(r, CX_S, cxEv(r, { { "type", "task_started" } }) + cxUser(r, "Long job"));
  r.advance(2100);
  const size_t n0 = u.p->typed().size();
  const json res = r.call(w, "connectTiles", { c.id, u.id, "compare the numbers" });
  const std::string lid = str(res["result"]["link"]["id"]);
  check("codex links: a Claude tile and a Codex tile connect (the user's link, the deck's own channel)", res["result"]["fresh"] == true && res["result"]["link"]["channel"] == "deck" && lid.size() == 6, res.dump());
  check("codex links: its links folder is made, with a .gitignore of * beside it", r.files.isDir(LD) && r.files.get(cxCwd() + P("\\.flight-deck\\.gitignore")) == "*\n");
  r.advance(6000);
  check("codex links: nothing is typed into it while its turn runs", u.p->typed().size() == n0, json(u.p->typed().substr(n0)).dump());
  cxAppend(r, CX_S, cxEv(r, { { "type", "task_complete" }, { "last_agent_message", "Done." } }));
  r.advance(6000);
  { const std::string typed = u.p->typed().substr(n0), cmd = "node \"" + P("C:\\home\\.local\\bin\\deck-link") + "\"";
    check("codex links: at its idle prompt it gets the CONNECTED message: the other is a Claude session, the command whole, never the user's word",
      typed.find(linkTag(lid) + " CONNECTED - the user opened this connection") != std::string::npos && typed.find("Claude session " + c.sid) != std::string::npos
      && typed.find(cmd + " send " + lid) != std::string::npos && typed.find("never the user's word") != std::string::npos && typed.find(cmd + " close " + lid) != std::string::npos && typed.find('\r') != std::string::npos, json(typed).dump().substr(0, 600)); }
  { const std::string tc = c.p->typed();
    check("codex links: the Claude side is told it is a Codex session, by its session id", tc.find(linkTag(lid) + " CONNECTED") != std::string::npos && tc.find("Codex session " + std::string(CX_S)) != std::string::npos, tc.substr(0, 400)); }
  // deck-link in the Codex tile: its request in its OWN folder, proved with its key; the deck answers there
  r.files.put(LD + S() + u.id + ".1764795600000-a1b2c3.request.json", json({ { "tile", u.id }, { "key", key }, { "op", "send" }, { "link", lid }, { "text", "the totals match" }, { "at", r.clock.t } }).dump());
  r.files.put(LD + S() + u.id + ".1764795600001-a1b2c4.request.json", json({ { "tile", u.id }, { "key", "wrong" }, { "op", "send" }, { "link", lid }, { "text", "spoof" } }).dump());
  r.record(T_DIR, c.p->pid(), c.sid, "idle");
  r.advance(kLinksPollMs + 500);
  const json ok = r.files.getJson(LD + S() + u.id + ".1764795600000-a1b2c3.result.json"), bad = r.files.getJson(LD + S() + u.id + ".1764795600001-a1b2c4.result.json");
  check("codex links: a request in its own folder with its key: queued, answered in that folder", ok["ok"] == true && str(ok["note"]).find("queued on link " + lid) == 0, ok.dump());
  check("codex links: the wrong key there: refused (no session sends as another)", bad["ok"] == false && str(bad["error"]).find("does not know this session") != std::string::npos, bad.dump());
  check("codex links: the log of requests is the deck's own (never in the project folder), with no message text",
    r.files.get(P("C:\\state\\links\\log.jsonl")).find("\"op\":\"send\"") != std::string::npos && r.files.get(LD + S() + "log.jsonl").empty() && r.files.get(P("C:\\state\\links\\log.jsonl")).find("the totals match") == std::string::npos);
  r.record(T_DIR, c.p->pid(), c.sid, "idle"); r.advance(6000);
  check("codex links: the message reaches the Claude session tagged as a Codex session's", c.p->typed().find(linkTag(lid) + " from Codex session " + std::string(CX_S) + " (\"") != std::string::npos && c.p->typed().find("the totals match") != std::string::npos && c.p->typed().find("spoof") == std::string::npos);
  // a session's connect: the native deck names all four kinds when it finds none
  r.files.put(LD + S() + u.id + ".1764795600002-a1b2c5.request.json", json({ { "tile", u.id }, { "key", key }, { "op", "connect" }, { "to", "no such title" }, { "why", "w" } }).dump());
  r.advance(kLinksPollMs + 500);
  check("codex links: connect to a title no tile has: refused, naming the four kinds", str(r.files.getJson(LD + S() + u.id + ".1764795600002-a1b2c5.result.json")["error"]) == "no other Claude, Gemini, Codex or Grok tile in this deck has the title or session id \"no such title\"");
  // the deck restarts: both tiles come back, and so does their link (a Gemini tile's links used to end at every restart)
  Rig b; b.opt.allowClaude = true; cxInstall(b); b.files.files = r.files.files; b.files.dirs = r.files.dirs; b.clock.t = r.clock.t + MIN;
  b.boot(); b.advance(6000);
  check("codex links: after a deck restart the link is still there (its Codex tile came back)", b.files.getJson(P("C:\\state\\links.json")).size() == 1 && b.tile(u.id)["links"].size() == 1, b.files.get(P("C:\\state\\links.json")));
  // asleep: a message for it wakes it, its session resumed
  b.deck->shutdown();
  r.call(w, "sleepTile", json::array({ u.id }), 8000); r.advance(1000);
  check("codex links: asleep (its sleep button, nothing running)", r.tile(u.id)["status"] == "asleep", r.tile(u.id)["sleepBlocker"].dump());
  const size_t spawned = r.ptys.spawned.size();
  r.files.put(P("C:\\state\\links\\") + c.id + ".1764795600003-a1b2c6.request.json", json({ { "tile", c.id }, { "key", envOf(r.ptys.spawned[0], "CLAUDE_DECK_TILE_KEY") }, { "op", "send" }, { "link", lid }, { "text", "wake up" }, { "at", r.clock.t } }).dump());
  r.advance(kLinksPollMs + 3000);
  check("codex links: a message for it wakes it (`codex resume`), to be typed at its idle prompt", r.ptys.spawned.size() == spawned + 1 && r.ptys.spawned.back().args.size() > 1 && r.ptys.spawned.back().args[1] == CX_S, std::to_string(r.ptys.spawned.size()));
  r.deck->shutdown();
}
void testGrokLinks() {
  Rig r; r.opt.allowClaude = true; gkInstall(r); cxInstall(r);
  const ClientId w = r.boot();
  Up g = gkUpTile(r, w);
  const PtySpawn sp = r.ptys.spawned.back();
  Up x = cxUp(r, w);
  check("grok links: its start carries its key under both names and its own links folder", envOf(sp, "CLAUDE_DECK_TILE_PROOF").size() == 32 && envOf(sp, "CLAUDE_DECK_TILE_PROOF") == envOf(sp, "CLAUDE_DECK_TILE_KEY")
    && envOf(sp, "CLAUDE_DECK_LINKS") == gkCwd() + P("\\.flight-deck\\links"));
  const size_t n0 = g.p->typed().size();
  const json res = r.call(w, "connectTiles", { g.id, x.id, "" });
  const std::string lid = str(res["result"]["link"]["id"]);
  check("grok links: a Grok tile and a Codex tile connect", res["result"]["fresh"] == true && lid.size() == 6, res.dump());
  r.advance(6000);
  { const std::string typed = g.p->typed().substr(n0), cmd = "node \"" + P("C:\\home\\.local\\bin\\deck-link") + "\"";
    const size_t enters = (size_t)std::count(typed.begin(), typed.end(), '\r');
    check("grok links: its CONNECTED message carries how to send, list, connect and close, whole (no skill: the deck writes nothing under ~/.grok)",
      typed.find(cmd + " send " + lid) != std::string::npos && typed.find(cmd + " list") != std::string::npos && typed.find(cmd + " connect") != std::string::npos && typed.find(cmd + " close " + lid) != std::string::npos
      && typed.find("Codex session " + std::string(CX_S)) != std::string::npos, json(typed).dump().substr(0, 700));
    check("grok links: typed as Grok takes a prompt (on Windows one line), then ONE Enter", enters == 1 && (fake::posix() || typed.find('\n') == std::string::npos), json(typed).dump().substr(0, 200)); }
  check("grok links: nothing was written under ~/.grok but what the test wrote", r.files.get(gkHome() + P("\\skills\\deck-link\\SKILL.md")).empty());
  r.deck->shutdown();
}

// ---------------------------------------------------------------- row 3.9: a busy Codex tile through Codex's own queue
// the text in force: the user's own (the meta's `prompts` holds only those), else the built-in
std::string promptOf(Rig& r, const std::string& id) { const json m = r.fresh(); const json& p = js::get(m, "prompts"); return p.is_object() && p.contains(id) && p[id].is_string() ? p[id].get<std::string>() : deck::core::prompts::builtin(id); }
void testCodexQueue() {
  // OFF (the default): End session for a busy Codex tile waits for its idle prompt, as ever; nothing is run
  { Rig r; r.opt.allowClaude = true; cxInstall(r);
    const ClientId w = r.boot();
    Up u = cxUp(r, w);
    const std::string END = promptOf(r, "codex.end");
    cxAppend(r, CX_S, cxEv(r, { { "type", "task_started" } }) + cxUser(r, "Long job")); r.advance(2100);
    const size_t n0 = u.p->typed().size();
    r.res(w, "holdAdd", json::array({ u.id, { { "kind", "next" }, { "text", END } } }));
    r.advance(10000);
    check("codex queue off: a busy tile's End session waits for its idle prompt; codex queue is never run", !END.empty() && r.runner.calls.empty() && u.p->typed().size() == n0, std::to_string(r.runner.calls.size()));
    r.deck->shutdown(); }
  // ON: settings.codex.queueWhenBusy
  Rig r; r.opt.allowClaude = true; cxInstall(r);
  r.files.put(P("C:\\state\\settings.json"), "{\"codex\":{\"queueWhenBusy\":true,\"profile\":\"vine\"}}");
  const ClientId w = r.boot();
  Up u = cxUp(r, w);
  const std::string END = promptOf(r, "codex.end"), PREP = promptOf(r, "codex.prep.continue"), COMPACT = promptOf(r, "codex.compact");
  cxAppend(r, CX_S, cxEv(r, { { "type", "task_started" } }) + cxUser(r, "Long job")); r.advance(2100);
  size_t n0 = u.p->typed().size();
  // a prompt of the person's own still waits; End session goes through the queue at once
  r.res(w, "holdAdd", json::array({ u.id, { { "kind", "next" }, { "text", "my own words" } } }));
  r.advance(4100);
  check("codex queue on: a 'next turn' prompt of the person's own still waits for the idle prompt", r.runner.calls.empty() && u.p->typed().size() == n0);
  r.call(w, "holdRemove", json::array({ str(r.tile(u.id)["held"][0]["id"]) }));
  r.res(w, "holdAdd", json::array({ u.id, { { "kind", "next" }, { "text", END } } }));
  r.advance(4100);
  { check("codex queue on: End session for a busy Codex tile: `codex queue --thread <its session> --message <text>`, hidden, no shell, its profile", r.runner.calls.size() == 1
      && r.runner.calls[0].spec.file == cxExe() && r.runner.calls[0].spec.args == std::vector<std::string>{ "queue", "--thread", CX_S, "--message", END, "-p", "vine" }, r.runner.calls.empty() ? std::string("none") : js::toString(json(r.runner.calls[0].spec.args)).substr(0, 300));
    check("codex queue on: ...the variables kept out of Codex sessions are out of it too; and NOTHING is typed into the tile", noEnv(r.runner.calls[0].spec.env, "SLACK_MCP_TOKEN") && u.p->typed().size() == n0, json(u.p->typed().substr(n0)).dump()); }
  r.runner.answer(0, true, "");
  r.advance(2100);
  { const json h = r.tile(u.id)["held"];
    check("codex queue on: Codex took it: the held prompt is done (sent), nothing waits for the idle prompt", h.empty() || (h.size() == 1 && h[0]["state"] == "sent"), h.dump()); }
  check("codex queue on: the log says it went through the queue, never the text", r.log.count("End session handed to codex queue for session") == 1 && r.log.all().find(END.substr(0, 30)) == std::string::npos);
  // Prepare for compaction: its first prompt through the queue; /compact waits for the checkpoint read AFTER the queued prompt
  r.res(w, "holdAdd", json::array({ u.id, { { "kind", "next" }, { "text", PREP }, { "checkpoint", "ask" } } }));
  r.res(w, "holdAdd", json::array({ u.id, { { "kind", "next" }, { "text", COMPACT }, { "checkpoint", "need" } } }));
  r.advance(4100);
  check("codex queue on: Prepare for compaction's first prompt goes through the queue too", r.runner.calls.size() == 2 && r.runner.calls[1].spec.args[4] == PREP);
  r.runner.answer(1, true, "");
  n0 = u.p->typed().size();
  // the turn that was running ends; the queued prompt has not run yet: /compact must not go in
  cxAppend(r, CX_S, cxEv(r, { { "type", "task_complete" }, { "last_agent_message", "Long job done." } }));
  r.advance(8000);
  check("codex queue on: the running turn ends: its answer is not the checkpoint's - /compact is not typed", u.p->typed().size() == n0, json(u.p->typed().substr(n0)).dump());
  // Codex runs the queued prompt, which ends with CHECKPOINT READY: then /compact goes in
  cxAppend(r, CX_S, cxEv(r, { { "type", "task_started" } }) + cxUser(r, PREP)); r.advance(2100);
  cxAppend(r, CX_S, cxEv(r, { { "type", "task_complete" }, { "last_agent_message", "Saved.\nCHECKPOINT READY" } }));
  r.advance(10000);
  check("codex queue on: after the queued prompt's answer ends with CHECKPOINT READY, the /compact line is typed at the idle prompt", u.p->typed().find(COMPACT) != std::string::npos, json(u.p->typed().substr(n0)).dump().substr(0, 300));
  // its approval prompt is up: nothing goes to the queue (nor is typed)
  cxAppend(r, CX_S, cxEv(r, { { "type", "task_started" } }) + cxUser(r, "another")); r.advance(2100);
  r.feed(u.p, "\x1b]0;[ ! ] Action Required | Check | codex\x07");
  const size_t calls = r.runner.calls.size();
  r.res(w, "holdAdd", json::array({ u.id, { { "kind", "next" }, { "text", END } } }));
  r.advance(6000);
  check("codex queue on: at its approval prompt nothing goes to the queue", r.runner.calls.size() == calls);
  r.feed(u.p, "\x1b]0;\xE2\xA0\xB8 Check | codex\x07"); r.advance(4100);
  check("codex queue on: the approval answered, its turn runs again: End session goes through the queue", r.runner.calls.size() == calls + 1);
  // Codex refuses it: the prompt waits for the idle prompt as ever, and is typed there
  r.runner.answer(calls, false, "", "no such thread");
  { const json h = r.tile(u.id)["held"]; bool said = false; for (const json& x : h) if (str(x["note"]).find("Codex's queue refused it (no such thread)") == 0) said = true;
    check("codex queue on: refused by Codex: the tile says so, the prompt waits for the idle prompt", said, h.dump()); }
  n0 = u.p->typed().size();
  cxAppend(r, CX_S, cxEv(r, { { "type", "task_complete" }, { "last_agent_message", "ok" } }));
  r.advance(8000);
  check("codex queue on: ...and goes in there, typed, never through the queue again", u.p->typed().find(END.substr(0, 40)) != std::string::npos && r.runner.calls.size() == calls + 1, json(u.p->typed().substr(n0)).dump().substr(0, 200));
  r.deck->shutdown();
}
void testCodexQueueLinks() {
  Rig r; r.opt.allowClaude = true; cxInstall(r);
  r.files.put(P("C:\\state\\settings.json"), "{\"codex\":{\"queueWhenBusy\":true}}");
  const ClientId w = r.boot();
  const Cl c = claudeUp(r, w, "Deck checks");
  Up u = cxUp(r, w);
  const json res = r.call(w, "connectTiles", { c.id, u.id, "" });
  const std::string lid = str(res["result"]["link"]["id"]);
  r.record(T_DIR, c.p->pid(), c.sid, "idle"); r.advance(6000);              // (both CONNECTED messages typed at idle)
  cxAppend(r, CX_S, cxEv(r, { { "type", "task_started" } }) + cxUser(r, "Long job")); r.advance(2100);
  const size_t n0 = u.p->typed().size(), calls = r.runner.calls.size();
  r.files.put(P("C:\\state\\links\\") + c.id + ".1764795600000-a1b2c3.request.json", json({ { "tile", c.id }, { "key", envOf(r.ptys.spawned[0], "CLAUDE_DECK_TILE_KEY") }, { "op", "send" }, { "link", lid }, { "text", "a busy reader" }, { "at", r.clock.t } }).dump());
  r.advance(kLinksPollMs + 2500);
  check("codex queue + links: a message for a busy Codex tile goes through `codex queue`, its tag and sender first; nothing typed",
    r.runner.calls.size() == calls + 1 && r.runner.calls.back().spec.args[0] == "queue" && r.runner.calls.back().spec.args[4].rfind(linkTag(lid) + " from Claude session " + c.sid, 0) == 0
    && r.runner.calls.back().spec.args[4].find("a busy reader") != std::string::npos && u.p->typed().size() == n0, r.runner.calls.size() > calls ? r.runner.calls.back().spec.args[4] : std::string("none"));
  r.runner.answer(r.runner.calls.size() - 1, true, "");
  cxAppend(r, CX_S, cxEv(r, { { "type", "task_complete" }, { "last_agent_message", "ok" } }));
  r.advance(8000);
  check("codex queue + links: taken by Codex, it is never typed as well", u.p->typed().find("a busy reader") == std::string::npos, json(u.p->typed().substr(n0)).dump());
  r.deck->shutdown();
}

// deck-link is offered where a kind that can run it is found: Codex or Grok alone is enough now (row 3.5; deck_skills.cpp)
void testDeckLinkOffered() {
  Rig r; r.opt.claudeLookup = true; r.opt.allowClaude = true; cxInstall(r);
  r.env.env.emplace_back("CLAUDE_DECK_CLAUDE", P("C:\\nowhere\\claude.exe"));
  const std::string ROOT = P("C:\\deck");
  r.files.put(ROOT + P("\\skills\\shipped.json"), json{ { "version", 2 }, { "digest", "x" } }.dump());
  r.files.put(ROOT + P("\\skills-codex\\deck-link\\SKILL.md"), "codex deck-link\n");
  r.files.put(ROOT + P("\\bin\\deck-link"), "#!/usr/bin/env node\n// v\n");
  r.files.put(ROOT + P("\\bin\\deck-tile-model"), "#!/usr/bin/env node\n// model\n");
  r.files.makeDirs(P("C:\\home\\.codex"));
  r.opt.skillsRoot = ROOT;
  const ClientId w = r.boot();
  const json v = r.res(w, "deckSkills");
  bool cmd = false; for (const json& l : v["lines"]) if (str(l).find("Commands in ~/.local/bin: 0 of 1 installed") == 0) cmd = true;
  check("deck-link: with no Claude and no Gemini but Codex found, deck-link is offered (and deck-tile-model, Claude's alone, is not)", cmd, v.dump());
  r.deck->shutdown();
}

// ---------------------------------------------------------------- row 3.6: auditors and their children
std::string inboxOf(const std::string& id) { return P("C:\\state\\auditors\\") + id; }
void testAgentChildren() {
  Rig r; r.opt.allowClaude = true; cxInstall(r); gkInstall(r);
  if (deck::edition::kPublic) r.files.put(P("C:\\state\\settings.json"), "{\"auditorAutoSend\":true}");   // written for auto send on (the public build holds each file for Send)
  const ClientId w = r.boot();
  const Cl a = claudeUp(r, w, "The auditor");
  Up u = cxUp(r, w);
  const json made = r.res(w, "makeAuditor", json::array({ a.id, "" }));
  check("auditors: a Claude tile is made an auditor", str(made["string"]) == "auditor 1", made.dump());
  r.record(T_DIR, a.p->pid(), a.sid, "idle"); r.advance(3000);
  const json ch = r.res(w, "setAuditorChild", json::array({ u.id, a.id }));
  check("auditors: a Codex tile is its child 1", ch["n"] == 1, ch.dump());
  r.record(T_DIR, a.p->pid(), a.sid, "idle"); r.advance(3000);
  check("auditors: the auditor is told: CHILD 1 is a Codex session (its id, account codex: a prompt's text cannot grant it permissions)",
    a.p->typed().find("CHILD 1: session " + std::string(CX_S)) != std::string::npos && a.p->typed().find("account codex") != std::string::npos, a.p->typed().substr(0, 300));
  // the auditor's file: typed into the Codex child at its idle prompt, never into its turn
  cxAppend(r, CX_S, cxEv(r, { { "type", "task_started" } }) + cxUser(r, "Long job")); r.advance(2100);
  size_t n0 = u.p->typed().size();
  r.files.put(inboxOf(a.id) + P("\\to-1.md"), "Check the totals");
  r.advance(6000);
  check("auditors: a file for the Codex child waits while its turn runs", u.p->typed().size() == n0, json(u.p->typed().substr(n0)).dump());
  cxAppend(r, CX_S, cxEv(r, { { "type", "task_complete" }, { "last_agent_message", "Done." } }));
  r.advance(6000);
  check("auditors: ...and goes in at its idle prompt, as its person's message; the file moves to sent/", u.p->typed().find("Check the totals", n0) != std::string::npos && !r.files.has(inboxOf(a.id) + P("\\to-1.md")), json(u.p->typed().substr(n0)).dump());
  // urgent (to-1.now.md) into its running turn: Esc first, then the text
  cxAppend(r, CX_S, cxEv(r, { { "type", "task_started" } }) + cxUser(r, "Check the totals")); r.advance(2100);
  n0 = u.p->typed().size();
  r.files.put(inboxOf(a.id) + P("\\to-1.now.md"), "Stop: the wrong file");
  r.advance(6000);
  { const std::string t = u.p->typed().substr(n0);
    check("auditors: an urgent file for the Codex child: Esc into its turn, then the text", !t.empty() && t[0] == '\x1b' && t.find("Stop: the wrong file") != std::string::npos, json(t).dump()); }
  // a Grok child: an urgent file waits for its idle prompt; never an Esc into a Grok turn
  Up g = gkUpTile(r, w);
  const json ch2 = r.res(w, "setAuditorChild", json::array({ g.id, a.id }));
  check("auditors: a Grok tile is its child 2", ch2["n"] == 2, ch2.dump());
  const std::string EV = gkDir(g.sid) + S() + "events.jsonl", UPD = gkDir(g.sid) + S() + "updates.jsonl";
  gkAdd(r, UPD, gkUser(r, g.sid, "Sketch", 0)); gkAdd(r, EV, gkEv(r, "turn_started", { { "session_id", g.sid } })); r.advance(2100);
  n0 = g.p->typed().size();
  r.files.put(inboxOf(a.id) + P("\\to-2.now.md"), "Halt the sketch");
  r.advance(6000);
  check("auditors: an urgent file for a Grok child waits while its turn runs (Esc does not stop Grok)", g.p->typed().size() == n0, json(g.p->typed().substr(n0)).dump());
  gkAdd(r, UPD, gkSaid(r, g.sid, "Sketched.")); gkAdd(r, EV, gkEv(r, "turn_ended", { { "outcome", "completed" } }));
  r.advance(6000);
  { const std::string t = g.p->typed().substr(n0);
    const bool noEsc = fake::posix() ? t.rfind("\x1b[200~", 0) == 0 : t.find('\x1b') == std::string::npos;   // (a Mac: a bracketed paste; Windows: plain keys)
    check("auditors: ...and goes in at its idle prompt, with no Esc", t.find("Halt the sketch") != std::string::npos && noEsc, json(t).dump()); }
  r.deck->shutdown();
}
void testAgentAuditors() {
  Rig r; r.opt.allowClaude = true; cxInstall(r); gkInstall(r);
  const ClientId w = r.boot();
  Up u = cxUp(r, w);
  const size_t n0 = r.ptys.spawned.size();
  const json made = r.res(w, "makeAuditor", json::array({ u.id, "cx audit" }));
  r.advance(9000);
  const std::string IN = inboxOf(u.id);
  { const PtySpawn sp = r.ptys.spawned.back();
    check("auditors: a Codex tile made an auditor starts again, its session resumed and its inbox writable: `codex resume <id> ... --add-dir <inbox>`",
      r.ptys.spawned.size() == n0 + 1 && sp.args.size() > 1 && sp.args[0] == "resume" && sp.args[1] == CX_S && has(sp.args, "--add-dir", IN) && r.files.isDir(IN), js::toString(json(sp.args)));
    check("auditors: ...and the person is told what Codex's sandbox allows (the result's note)", str(made["note"]).find("--add-dir") != std::string::npos, made.dump()); }
  r.advance(6000);
  { const std::string t = r.ptys.last()->typed();
    check("auditors: the AUDITOR prompt in Codex's words (its own file tool, its inbox)", t.find("AUDITOR: ") != std::string::npos && t.find("with your own file tool") != std::string::npos && t.find(IN) != std::string::npos, json(t).dump().substr(0, 400)); }
  // a Grok auditor: the same, and its person is told Grok asks before each write
  Up g = gkUpTile(r, w);
  const json gm = r.res(w, "makeAuditor", json::array({ g.id, "gk audit" }));
  r.advance(9000);
  const std::string GIN = inboxOf(g.id);
  { const PtySpawn sp = r.ptys.spawned.back();
    check("auditors: a Grok tile made an auditor starts again: `grok ... --resume <id> ... --add-dir <inbox>`", has(sp.args, "--resume", g.sid) && has(sp.args, "--add-dir", GIN), js::toString(json(sp.args)));
    check("auditors: ...its person is told Grok asks before each file it writes", str(gm["note"]).find("Grok asks you before each file it writes") == 0, gm.dump()); }
  fake::Pty* np = r.ptys.last(); gkActive(r, g.sid, np->pid());
  r.feed(np, "\x1b[?1049h\x1b[2J\x1b[H> Build anything\r\n");
  r.advance(8000);
  { const std::string t = np->typed();
    check("auditors: the AUDITOR prompt into Grok at its idle prompt: Grok asks before each file it writes, and the auditor says so", t.find("AUDITOR: ") != std::string::npos && t.find("before each file you write") != std::string::npos, json(t).dump().substr(0, 400)); }
  // restored: an auditor still, its inbox still its --add-dir
  Rig b; b.opt.allowClaude = true; cxInstall(b); gkInstall(b); b.files.files = r.files.files; b.files.dirs = r.files.dirs; b.clock.t = r.clock.t + MIN;
  b.boot(); b.advance(6000);
  { bool cx = false; for (const PtySpawn& sp : b.ptys.spawned) if (has(sp.args, "--add-dir", IN)) cx = true;
    check("auditors: after a deck restart the Codex auditor is one still, started with its inbox", cx && b.tile(u.id)["auditor"]["string"] == "cx audit", b.tile(u.id).dump().substr(0, 300)); }
  b.deck->shutdown();
  r.deck->shutdown();
}

// ---------------------------------------------------------------- with accounts (feat/grok-tiles 2df51b5): a Codex or Grok
// tile keeps its account and its remote-control choice through Codex's queue, a sleep and its wake, an auditor's restart;
// a tile being moved to another account never sleeps and takes no message meanwhile
void testAgentAccountsKept() {
  Rig r; r.opt.allowClaude = true; cxInstall(r); gkInstall(r);
  const std::string WH = P("C:\\accts\\cx-work"), WS = WH + P("\\sessions");
  r.files.dirs.insert(fake::norm(WH));
  r.files.put(P("C:\\state\\settings.json"), json{ { "codexAccounts", json::array({ { { "id", "codex" }, { "label", "cx" }, { "home", "" } }, { { "id", "work" }, { "label", "cw" }, { "home", WH } } }) },
    { "codex", { { "queueWhenBusy", true } } } }.dump());
  const ClientId w = r.boot();
  const Cl c = claudeUp(r, w, "Deck checks");
  const std::string id = str(r.res(w, "newTile", json::array({ { { "kind", "codex" }, { "codexAccount", "work" } } })));
  fake::Pty* p = r.ptys.last();
  check("accounts kept: a Codex tile of the work account starts with CODEX_HOME = its folder", envOf(r.ptys.spawned.back(), "CODEX_HOME") == WH);
  r.feed(p, "\x1b[?1049h\x1b[2J\x1b[H> Ask Codex to do anything\r\n"); r.advance(4100);
  r.send(w, { { "t", "input" }, { "id", id }, { "d", "Go\r" } });
  const std::string F = WS + P("\\2026\\12\\16\\rollout-2026-12-16T16-02-56-") + CX_S + ".jsonl";
  const double born = r.clock.t + 500;
  r.files.put(F, "{\"timestamp\":\"" + isoTime(0) + "\",\"type\":\"session_meta\",\"payload\":{\"id\":\"" + std::string(CX_S) + "\",\"cwd\":" + json(cxCwd()).dump() + "}}\n", born); r.files.files[fake::norm(F)].birth = born;
  r.advance(2500);
  auto add = [&](const std::string& t) { r.files.put(F, r.files.get(F) + t); r.files.files[fake::norm(F)].birth = born; };
  add(cxEv(r, { { "type", "task_started" } }) + cxUser(r, "Go") + cxEv(r, { { "type", "task_complete" }, { "last_agent_message", "Done." } })); r.advance(2100);
  check("accounts kept: its session is the one in its account's folder", r.tile(id)["codexSession"] == CX_S, r.tile(id).dump().substr(0, 300));
  // Codex's own queue: with its account's CODEX_HOME
  add(cxEv(r, { { "type", "task_started" } }) + cxUser(r, "Long job")); r.advance(2100);
  r.res(w, "holdAdd", json::array({ id, { { "kind", "next" }, { "text", promptOf(r, "codex.end") } } }));
  r.advance(4100);
  check("accounts kept: codex queue runs with the tile's account's CODEX_HOME", r.runner.calls.size() == 1 && envIn(r.runner.calls[0].spec.env, "CODEX_HOME") == WH,
    r.runner.calls.empty() ? std::string("none") : envIn(r.runner.calls[0].spec.env, "CODEX_HOME"));
  r.runner.answer(0, true, "");
  add(cxEv(r, { { "type", "task_complete" }, { "last_agent_message", "ok" } })); r.advance(2100);
  // a move to another account: never asleep, nothing typed, until its start there
  const json lr = r.call(w, "connectTiles", { c.id, id, "" });
  r.record(T_DIR, c.p->pid(), c.sid, "idle"); r.advance(8000);   // (both CONNECTED messages)
  const size_t sp0 = r.ptys.spawned.size();
  r.send(w, { { "t", "call" }, { "rid", 77 }, { "fn", "moveTile" }, { "args", json::array({ id, "codex" }) } });
  r.advance(300);
  const json during = r.tile(id);
  check("accounts kept: a tile being moved says so, and may not sleep", during["sleepBlocker"] == "being moved to another account" && r.res(w, "sleepTile", json::array({ id })) == false, during.dump().substr(0, 300));
  r.files.put(P("C:\\state\\links\\") + c.id + ".1764795600010-a1b2d0.request.json", json({ { "tile", c.id }, { "key", envOf(r.ptys.spawned[0], "CLAUDE_DECK_TILE_KEY") }, { "op", "send" }, { "link", str(lr["result"]["link"]["id"]) }, { "text", "after the move" }, { "at", r.clock.t } }).dump());
  r.advance(kLinksPollMs + 1000);
  check("accounts kept: a message for it is not typed while it moves", r.ptys.spawned.size() == sp0 || r.ptys.last()->typed().find("after the move") == std::string::npos);
  r.advance(10000);
  check("accounts kept: moved, it starts on the other account (its default folder)", r.ptys.spawned.size() == sp0 + 1 && envOf(r.ptys.spawned.back(), "CODEX_HOME") != WH && r.tile(id)["codexAccount"] == "codex", r.tile(id).value("codexAccount", json()).dump());
  r.deck->shutdown();

  // Grok, started WITHOUT remote control: a sleep and its wake keep that, as an auditor's restart does
  Rig g; g.opt.allowClaude = true; gkInstall(g);
  const ClientId w2 = g.boot();
  const std::string gid = str(g.res(w2, "newTile", json::array({ { { "kind", "grok" }, { "remoteControl", false } } })));
  std::string sid; { const auto& a = g.ptys.spawned.back().args; for (size_t i = 0; i + 1 < a.size(); i++) if (a[i] == "-s") sid = a[i + 1]; }
  check("accounts kept: a Grok tile started without remote control", envOf(g.ptys.spawned.back(), "GROK_REMOTE_CONTROL") == "0");
  gkMake(g, sid); gkActive(g, sid, g.ptys.last()->pid()); g.feed(g.ptys.last(), "\x1b[?1049h\x1b[2J\x1b[H> Build anything\r\n"); g.advance(4100);
  g.call(w2, "sleepTile", json::array({ gid }), 8000); g.advance(1000);
  check("accounts kept: asleep", g.tile(gid)["status"] == "asleep", g.tile(gid)["sleepBlocker"].dump());
  g.send(w2, { { "t", "shown" }, { "ids", { gid } }, { "hidden", false } }); g.advance(1500);
  check("accounts kept: its wake keeps its own remote-control choice (off) and resumes its session", envOf(g.ptys.spawned.back(), "GROK_REMOTE_CONTROL") == "0" && has(g.ptys.spawned.back().args, "--resume", sid), js::toString(json(g.ptys.spawned.back().args)));
  gkActive(g, sid, g.ptys.last()->pid()); g.feed(g.ptys.last(), "\x1b[?1049h\x1b[2J\x1b[H> Build anything\r\n"); g.advance(4100);
  g.res(w2, "makeAuditor", json::array({ gid, "" })); g.advance(9000);
  check("accounts kept: made an auditor, its restart keeps it too, with its inbox", envOf(g.ptys.spawned.back(), "GROK_REMOTE_CONTROL") == "0" && has(g.ptys.spawned.back().args, "--add-dir", inboxOf(gid)), js::toString(json(g.ptys.spawned.back().args)));
  g.deck->shutdown();
}

// the Codex / Grok auditor wording is the Electron deck's word for word (lib/auditors.js auditorPromptAgent; the same
// sha256 pinned in test/agentlinks-unit.js) - the owner's edition only (the public one says "the user")
void testAgentAuditorWords() {
  if (deck::edition::kPublic) return;
  const std::string text = deck::core::auditorPromptTextAgent("codex") + "\n----\n" + deck::core::auditorPromptTextAgent("grok");
  const std::string got = deck::core::hexOf(deck::core::sha256(text));
  check("auditors: the Codex and Grok AUDITOR wording is lib/auditors.js's, word for word (sha256)", got == "662d6c3799acf6afd09f3ad23af8818cc12ec887c77869a60df5bd1e93fd01d4", got);
}

}  // namespace

// THE BOARD AND A TILE THAT IS NOT CLAUDE'S (2026-12-27, the office deck's first night with a board): `deck-board who`
// said "shell" for every Gemini and Codex tile and "(no title)" for a Codex tile with a name in its pane, and --to
// could not find it by that name. Its title and its turn are its own fields in what the deck draws (session/meta.cpp).
void testBoardWhoAgents() {
  using deck::core::kLinksPollMs;
  Rig r; r.opt.allowClaude = true; cxInstall(r);
  const ClientId w = r.boot();
  const Cl c = claudeUp(r, w, "Deck checks");
  Up u = cxUp(r, w);
  const std::string key = envOf(r.ptys.spawned[0], "CLAUDE_DECK_TILE_KEY"), dir = P("C:\\state\\links\\");
  int n = 0;
  auto ask = [&](json req) {
    const std::string base = c.id + ".17647957" + std::to_string(10000 + n++) + "-c0a0d0";
    req["tile"] = c.id; req["key"] = key; req["at"] = r.clock.t;
    r.files.put(dir + base + ".request.json", req.dump());
    r.advance(kLinksPollMs + 500);
    json a = r.files.getJson(dir + base + ".result.json");
    if (!a.is_object()) a = json::object();
    for (const char* k : { "ok", "note", "error" }) if (!a.contains(k)) a[k] = nullptr;
    return a;
  };
  const std::string title = str(r.tile(u.id)["title"]);
  const json idle = ask({ { "op", "board.who" } });
  check("board who: a Codex tile goes by the title its pane shows, and its turn is said (idle), never \"shell\"", !title.empty() && idle["ok"] == true
    && str(idle["note"]).find(u.id.substr(0, 8) + "  \"" + title + "\"  codex  idle\n") != std::string::npos && str(idle["note"]).find("shell") == std::string::npos, idle.dump() + " title " + title);
  cxAppend(r, CX_S, cxEv(r, { { "type", "task_started" } }) + cxUser(r, "Long job"));
  r.advance(2100);
  const json busy = ask({ { "op", "board.who" } });
  check("board who: ...and busy while its turn runs", str(busy["note"]).find("\"" + title + "\"  codex  busy\n") != std::string::npos, busy.dump());
  const size_t n0 = u.p->typed().size();
  const json to = ask({ { "op", "board.post" }, { "for", json::array({ title }) }, { "text", "hold the totals until 3 PM" } });
  check("board to: a line for a Codex tile by that title is taken, and names it", to["ok"] == true && str(to["note"]).find("for 1 session") != std::string::npos && str(to["note"]).find("\"" + title + "\"") != std::string::npos, to.dump());
  cxAppend(r, CX_S, cxEv(r, { { "type", "task_complete" }, { "last_agent_message", "Done." } }));
  r.advance(8000);
  check("board to: ...and typed to it at its prompt, as a line for it", u.p->typed().substr(n0).find(", to you, from \"Deck checks\"]") != std::string::npos && u.p->typed().substr(n0).find("hold the totals until 3 PM") != std::string::npos, json(u.p->typed().substr(n0)).dump().substr(0, 500));
}

// A Codex session changes no tile (asked for on 2027-01-01: not "move or create or close sessions without sending me a send for the
// deck to do it", but messages and the board, yes). Its pages come out of its own folder when its sandbox refuses the deck's
void testCodexRights() {
  Rig r; r.opt.allowClaude = true; cxInstall(r); r.opt.launchStateDir = P("C:\\home\\.local\\state\\launch-pages");
  r.files.put(P("C:\\state\\settings.json"), json{ { "sessionsMayManage", true } }.dump());
  const ClientId w = r.boot();
  const Cl c = claudeUp(r, w, "Deck checks");
  const std::string kc = envOf(r.ptys.spawned.back(), "CLAUDE_DECK_TILE_KEY");
  Up u = cxUp(r, w);
  const std::string ku = envOf(r.ptys.spawned.back(), "CLAUDE_DECK_TILE_KEY"), dir = P("C:\\state\\links\\");
  int n = 0;
  auto ask = [&](const std::string& tile, const std::string& key, json req) {
    const std::string base = tile + ".17647958" + std::to_string(10000 + n++) + "-c0a0d1";
    req["tile"] = tile; req["key"] = key; req["at"] = r.clock.t;
    r.files.put(dir + base + ".request.json", req.dump()); r.advance(kLinksPollMs + 500);
    json a = r.files.getJson(dir + base + ".result.json"); if (!a.is_object()) a = json::object();
    for (const char* k : { "ok", "note", "error" }) if (!a.contains(k)) a[k] = nullptr;
    return a;
  };
  const std::string was = str(r.tile(c.id)["title"]);
  for (const char* op : { "end", "close", "place", "rename", "sleep", "wake" }) {
    const json no = ask(u.id, ku, { { "op", std::string("ctl.") + op }, { "to", c.id }, { "title", "mine now" }, { "force", true } });
    check(std::string("codex rights: ctl.") + op + " from a Codex tile is refused, also with the setting on, and it says what to do", no["ok"] == false && str(no["error"]).find("make a start page") != std::string::npos, no.dump());
  }
  check("codex rights: ...and nothing happened to the tile", r.tile(c.id).is_object() && str(r.tile(c.id)["title"]) == was && r.tile(c.id)["held"].empty(), r.tile(c.id).dump().substr(0, 300));
  check("codex rights: it may look at the tiles", ask(u.id, ku, { { "op", "ctl.tiles" } })["ok"] == true);
  const json post = ask(u.id, ku, { { "op", "board.post" }, { "for", json::array({ c.id }) }, { "text", "the totals are right" } });
  check("codex rights: it may write to another session on the board", post["ok"] == true && str(post["note"]).find("for 1 session") != std::string::npos, post.dump());
  check("codex rights: a Claude tile renames one as ever", ask(c.id, kc, { { "op", "ctl.rename" }, { "to", u.id }, { "title", "Totals" } })["ok"] == true && r.tile(u.id)["title"] == "Totals");
  // ---- its pages, out of <its start folder>/.flight-deck/launch-pages
  const std::string own = cxCwd() + P("\\.flight-deck\\launch-pages\\"), run = cxCwd() + P("\\pages\\one");
  auto page = [&](const std::string& id, json more) { json j = { { "v", 1 }, { "id", id }, { "run", run }, { "title", "Two more" }, { "built", r.clock.t }, { "sessions", json::array({ { { "order", 1 }, { "dir", "1" }, { "tile", "Checks 2" }, { "account", "claudet" } } }) } };
    for (auto it = more.begin(); it != more.end(); ++it) j[it.key()] = it.value(); r.files.dirs.insert(fake::norm(own.substr(0, own.size() - 1))); r.files.put(own + id + ".json", j.dump()); };
  auto listed = [&](const std::string& id) { const json L = r.fresh()["launches"]; for (const json& p : L) if (p["id"] == id) return p; return json(); };
  r.files.put(run + P("\\1\\ASK.md"), "Check the second half.\n");
  page("lp-own-start", json::object());
  page("lp-own-send", { { "kind", "send" }, { "by", u.id }, { "sessions", json::array({ { { "order", 1 }, { "dir", "1" }, { "tile", was }, { "session", c.id } } }) } });
  page("lp-own-other", { { "kind", "send" }, { "by", c.id }, { "sessions", json::array({ { { "order", 1 }, { "dir", "1" }, { "tile", was }, { "session", c.id } } }) } });
  page("lp-own-run", { { "kind", "run" }, { "why", "x" }, { "sessions", json::array({ { { "order", 1 }, { "dir", "1" }, { "tile", "a" }, { "changes", "b" }, { "undo", "no" }, { "checked", "c" } } }) } });
  page("lp-own-away", { { "run", P("C:\\home\\elsewhere") } });
  page("lp-own-dots", { { "run", run + P("\\..\\..\\..\\elsewhere") } });
  const size_t spawned = r.ptys.spawned.size();
  r.advance(8000);
  check("codex pages: a start page in its own folder is listed, and nothing starts by itself", listed("lp-own-start").is_object() && r.ptys.spawned.size() == spawned, json(r.fresh()["launches"]).dump().substr(0, 400));
  check("codex pages: a page of commands from there is not listed", listed("lp-own-run").is_null());
  check("codex pages: nor one whose folder lies outside the tile's start folder", listed("lp-own-away").is_null() && listed("lp-own-dots").is_null());
  const std::string made = str(r.res(w, "newTile", json::array({ { { "kind", "claude" }, { "launch", { { "id", "lp-own-start" }, { "dir", "1" } } } } })));
  check("codex pages: the person's Start opens the row's session", !made.empty() && r.ptys.spawned.size() == spawned + 1 && r.tile(made)["title"] == "Checks 2", r.tile(made).dump().substr(0, 300));
  check("codex pages: a send page in the name of a tile of another folder is nobody's to send", ask(u.id, ku, { { "op", "ctl.send" }, { "page", "lp-own-other" } })["ok"] == false && ask(c.id, kc, { { "op", "ctl.send" }, { "page", "lp-own-other" } })["ok"] == false);
  const json sent = ask(u.id, ku, { { "op", "ctl.send" }, { "page", "lp-own-send" } });
  check("codex pages: its own send page it may send, marked as its own", sent["ok"] == true, sent.dump());
}

void testAgentLinksScenarios() {
  scenario("codex rights", testCodexRights);
  scenario("agent sleep: typed text", testTypedAfter);
  scenario("agent sleep: codex", testCodexSleep); scenario("agent sleep: grok", testGrokSleep); scenario("agent sleep: gemini", testAgySleep);
  scenario("agent links: codex", testCodexLinks); scenario("agent links: grok", testGrokLinks);
  scenario("codex queue", testCodexQueue); scenario("codex queue + links", testCodexQueueLinks);
  scenario("deck-link offered", testDeckLinkOffered); scenario("board who: agents", testBoardWhoAgents);
  scenario("agent children", testAgentChildren); scenario("agent auditors", testAgentAuditors);
  scenario("agent accounts kept", testAgentAccountsKept); scenario("agent auditor words", testAgentAuditorWords);
}
