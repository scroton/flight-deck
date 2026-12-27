// core/test/deck/grok_test.cpp - core/deck/grok.cpp, the rules of a Grok tile (2026-12-17). Written for the core first,
// as Codex's were: the launch line, the settings, the start folder, THE FENCE, which folder is a session's, what its files
// say, its screen, and what is typed. No real Grok has been seen: every record below is shaped as Grok's public source
// (github.com/xai-org/grok-build at 2bdd1d6, 1.0.45; "cg/" = crates/codegen/) writes it, and each names that place.
// The deck around them is deck_scenarios.cpp "grok ...".
#include "t.hpp"
#include "fakes.hpp"
#include "../../deck/grok.hpp"
#include "../../deck/platform.hpp"
#include "../../deck/prompts.hpp"
#include "../../deck/util.hpp"
#include "../../session/jsutil.hpp"

void testGrok(const std::string& fixtures);

namespace {
using namespace deck::core;
using fake::P;

const char* const G_A = "019b2f6e-1c4a-7d21-9e3b-5a1c2d3e4f50";   // a UUIDv7, as Grok mints them (lifecycle.rs:340-348)
const char* const G_B = "019b2f6e-1c4a-7d21-9e3b-5a1c2d3e4f51";

std::string envOf(const EnvList& e, const std::string& k) { for (const auto& kv : e) if (kv.first == k) return kv.second; return "<none>"; }
double ms(const char* iso) { return deck::session::js::dateParse(iso); }

// events.jsonl: { ts, type, ... } - EventEntry { ts: RFC 3339 with milliseconds, #[serde(flatten)] event } and the
// event's tag `type`, snake_case (cg/xai-grok-session-events/src/log.rs:12-17, 62-66; types.rs:6-60)
std::string ev(const char* ts, const char* type, const json& more = json::object()) {
  json o = { { "ts", ts }, { "type", type } };
  for (auto it = more.begin(); it != more.end(); ++it) o[it.key()] = it.value();
  return o.dump() + "\n";
}
std::string turnStarted(const char* ts) {   // types.rs:8-18
  return ev(ts, "turn_started", { { "session_id", G_A }, { "turn_number", 1 }, { "model_id", "grok-4.5" }, { "yolo_mode", false }, { "conversation_message_count", 0 }, { "session_relationship", "primary" }, { "schema_version", "1.0" } });
}
// updates.jsonl: { timestamp (unix seconds), method, params } (cg/xai-grok-shell/src/session/storage/mod.rs:727-740);
// ACP rows are "session/update" with params { sessionId, update: { sessionUpdate, ... } }, xAI rows "_x.ai/session/update"
// with a _meta of their own (notification.rs:517-1190)
std::string up(double secs, const json& update, bool xai = false) {
  json params = { { "sessionId", G_A }, { "update", update } };
  if (xai) params["_meta"] = { { "eventId", "e1" }, { "agentTimestampMs", (int64_t)(secs * 1000) } };
  return json{ { "timestamp", (int64_t)secs }, { "method", xai ? "_x.ai/session/update" : "session/update" }, { "params", params } }.dump() + "\n";
}
// a person's prompt: a user_message_chunk with _meta.promptIndex (storage/mod.rs:1544-1556, 1613-1623)
std::string user(double secs, const std::string& text, int index) { return up(secs, { { "sessionUpdate", "user_message_chunk" }, { "content", { { "type", "text" }, { "text", text } } }, { "_meta", { { "promptIndex", index } } } }); }
std::string said(double secs, const std::string& text) { return up(secs, { { "sessionUpdate", "agent_message_chunk" }, { "content", { { "type", "text" }, { "text", text } } } }); }
const double T0 = 1797537600;                // 2026-12-17T15:00:00Z, in seconds
}  // namespace

void testGrok(const std::string&) {
  if (!want("grok")) return;
  const bool win = !fake::posix();

  // ---- settings
  {
    const json d = grok::settingsOf(json());
    check("grok settings: the defaults (on, label gk, no folder, its own model, the secret names Codex keeps out)", d["enabled"] == true && d["label"] == "gk" && d["cwd"] == "" && d["model"] == ""
      && d["stripEnv"] == json(codex::secretEnv()), d.dump());
    const json s = grok::settingsOf({ { "enabled", false }, { "label", "  grok-build-label " }, { "cwd", "  D:\\x  " }, { "model", " grok-4.5 " }, { "stripEnv", "A_B, c9  9bad , A_B" }, { "junk", 1 } });
    check("grok settings: every field cleaned (label 8 characters, folder and model trimmed, names split, bad and repeated ones dropped, unknown keys gone)",
      s["enabled"] == false && s["label"] == "grok-bui" && s["cwd"] == "D:\\x" && s["model"] == "grok-4.5" && s["stripEnv"] == json::array({ "A_B", "c9" }) && !s.contains("junk"), s.dump());
    check("grok settings: a model is a name's worth of characters, anything else is none (it becomes an argument)", grok::settingsOf({ { "model", "--yolo" } })["model"] == "" && grok::settingsOf({ { "model", "a b" } })["model"] == ""
      && grok::settingsOf({ { "model", "x;rm" } })["model"] == "" && grok::settingsOf({ { "model", "xai/grok-4.5:fast" } })["model"] == "xai/grok-4.5:fast");
  }
  // ---- the folders: never the home folder
  {
    fake::MemFiles f;
    const std::string home = P("C:\\Users\\u");
    std::string note;
    check("grok folder: none set = ~/grok (the deck makes it), nothing to say", grok::startFolder(json(), home, f, win, note) == P("C:\\Users\\u\\grok") && note.empty());
    f.dirs.insert(fake::norm(P("D:\\work")));
    check("grok folder: Settings' folder when it exists", grok::startFolder({ { "cwd", P("D:\\work") } }, home, f, win, note) == P("D:\\work") && note.empty());
    f.dirs.insert(fake::norm(home)); f.dirs.insert(fake::norm(P("C:\\Users")));
    const bool homeRefused = grok::startFolder({ { "cwd", home } }, home, f, win, note) == P("C:\\Users\\u\\grok") && note.find("is the home folder or holds it") != std::string::npos;
    const bool aboveRefused = grok::startFolder({ { "cwd", P("C:\\Users") } }, home, f, win, note) == P("C:\\Users\\u\\grok") && !note.empty();
    check("grok folder: NEVER the home folder, nor a folder that holds it, even when Settings names it: ~/grok instead, and why", homeRefused && aboveRefused, note);
    check("grok folder: Settings' folder that does not exist = ~/grok, and why", grok::startFolder({ { "cwd", P("D:\\gone") } }, home, f, win, note) == P("C:\\Users\\u\\grok") && note.find("does not exist") != std::string::npos);
    check("grok home-or-above: the home folder whatever its slashes and (on Windows) its case, a folder that holds it; not one inside it, not a sibling",
      grok::homeOrAbove(home + P("\\"), home, win) && grok::homeOrAbove(P("C:\\Users"), home, win) && (win ? grok::homeOrAbove("c:/users/U", home, win) : true) && !grok::homeOrAbove(home + P("\\grok"), home, win)
      && !grok::homeOrAbove(P("C:\\Users\\uu"), home, win) && !grok::homeOrAbove("", home, win));
  }
  {
    fake::MemFiles f; const std::string S(1, fake::sep());
    const std::string repo = P("D:\\repo"), deep = repo + S + "a" + S + "b";
    f.dirs.insert(fake::norm(deep)); f.dirs.insert(fake::norm(repo + S + ".git"));
    check("grok instructions: none in the folder or up to its git root", grok::instructionFile(deep, f).empty());
    f.put(P("D:\\CLAUDE.md"), "above the root");
    check("grok instructions: one above the git root is not read (claude_settings.rs:360-390: the walk stops at the root)", grok::instructionFile(deep, f).empty());
    f.put(repo + S + "a" + S + "AGENTS.md", "x");
    check("grok instructions: AGENTS.md in a folder between it and the root is (docs/12-project-rules.md:28-38)", grok::instructionFile(deep, f) == repo + S + "a" + S + "AGENTS.md", grok::instructionFile(deep, f));
    f.put(deep + S + "CLAUDE.md", "x");
    check("grok instructions: CLAUDE.md in the folder itself comes first", grok::instructionFile(deep, f) == deep + S + "CLAUDE.md");
    fake::MemFiles g; g.dirs.insert(fake::norm(P("E:\\loose\\x"))); g.put(P("E:\\loose\\CLAUDE.md"), "x");
    check("grok instructions: with no git root above, only the folder itself is read", grok::instructionFile(P("E:\\loose\\x"), g).empty());
  }
  // ---- where Grok keeps its things, and finding the program
  {
    fake::Env e;
    const std::string home = P("C:\\home");
    check("grok home: ~/.grok, its sessions, its live list and its config.toml", grok::homeDir(e, home) == P("C:\\home\\.grok") && grok::sessionsDir(e, home) == P("C:\\home\\.grok\\sessions")
      && grok::activeFile(e, home) == P("C:\\home\\.grok\\active_sessions.json") && grok::configFile(e, home) == P("C:\\home\\.grok\\config.toml"));
    e.env.emplace_back("GROK_HOME", P("D:\\gk"));
    check("grok home: GROK_HOME moves all of it, as it stands (cg/xai-dirs/src/lib.rs:45-49)", grok::sessionsDir(e, home) == P("D:\\gk\\sessions") && grok::configFile(e, home) == P("D:\\gk\\config.toml"));
    fake::MemFiles f; fake::Env x; x.homeDir = home;
    check("grok exe: none installed = \"\"", platform::grokExe(x, f).empty());
    check("grok exe: an override that does not exist = \"\" (no fallback)", platform::grokExe(x, f, P("C:\\nope\\grok.exe")).empty());
    f.put(P("C:\\fake\\grok.exe"), "MZ");
    check("grok exe: an override that exists is taken as it is", platform::grokExe(x, f, P("C:\\fake\\grok.exe")) == P("C:\\fake\\grok.exe"));
    const std::string own = win ? "C:\\home\\.grok\\bin\\grok.exe" : "/home/.grok/bin/grok";
    f.put(own, "MZ");
    check("grok exe: its installer's place, ~/.grok/bin/grok(.exe) (cg/xai-grok-config/src/paths.rs:11-19)", platform::grokExe(x, f) == own, platform::grokExe(x, f));
    x.env.emplace_back("GROK_HOME", P("D:\\gk"));
    check("grok exe: under GROK_HOME when that is set", platform::grokExe(x, f).empty() && [&] { f.put(P("D:\\gk\\bin\\") + (win ? "grok.exe" : "grok"), "MZ"); return platform::grokExe(x, f) == P("D:\\gk\\bin\\") + (win ? "grok.exe" : "grok"); }());
  }
  // ---- THE FENCE: no Grok while it would apply Claude's own settings
  {
    fake::MemFiles f; fake::Env e; const std::string home = P("C:\\home"), S(1, fake::sep()), cwd = P("C:\\home\\grok"), cfg = P("C:\\home\\.grok\\config.toml");
    f.dirs.insert(fake::norm(cwd));
    check("grok fence: no Claude settings anywhere = it may start", grok::fence(e, home, cwd, f).empty());
    f.put(P("C:\\home\\.claude\\settings.json"), "{\"permissions\":{\"allow\":[\"Bash(*)\"]},\"env\":{\"X\":\"1\"}}");
    const std::string why = grok::fence(e, home, cwd, f);
    check("grok fence: ~/.claude/settings.json and no config.toml = refused, saying which file, why, and the one line to add where (the deck writes nothing of Grok's)",
      why.find(P("C:\\home\\.claude\\settings.json")) != std::string::npos && why.find("permission rules") != std::string::npos && why.find("`imported = true`") != std::string::npos
      && why.find("`[claude_compat]`") != std::string::npos && why.find(cfg) != std::string::npos && !f.has(cfg), why);
    f.put(cfg, "# mine\n[ui]\ntheme = \"dark\"\n\n[claude_compat]\nimported = true   # done\n");
    check("grok fence: config.toml says [claude_compat] imported = true = it may start (claude_import.rs:26-37)", grok::fence(e, home, cwd, f).empty());
    f.put(cfg, "[claude_compat]\nimported = false\n");
    check("grok fence: imported = false = refused", !grok::fence(e, home, cwd, f).empty());
    f.put(P("C:\\home\\.grok\\config.toml"), "[claude_compat]\nimported = true\n");
    f.files.erase(fake::norm(P("C:\\home\\.claude\\settings.json")));
    f.put(P("C:\\home\\.claude\\settings.local.json"), "{}");
    check("grok fence: settings.local.json counts as well (claude_settings.rs:327-338), and the marker answers it", grok::fence(e, home, cwd, f).empty() && [&] { f.remove(cfg); return grok::fence(e, home, cwd, f).find("settings.local.json") != std::string::npos; }());
    f.files.erase(fake::norm(P("C:\\home\\.claude\\settings.local.json")));
    f.put(cwd + S + ".claude" + S + "settings.json", "{}");
    check("grok fence: a project's .claude/settings.json in its start folder counts too", grok::fence(e, home, cwd, f).find(cwd + S + ".claude" + S + "settings.json") != std::string::npos);
    // the TOML forms Grok's parser takes, and what makes it say no
    check("grok fence toml: a heading, a dotted key, an inline table; comments and other tables around it",
      grok::claudeImported("[claude_compat]\nimported = true\n") && grok::claudeImported("claude_compat.imported = true\n[ui]\nx = 1\n") && grok::claudeImported("claude_compat = { imported = true, at = \"x\" }\n")
      && grok::claudeImported("a = [\n  \"x\",\n  \"y\",\n]\n[ claude_compat ]\n\"imported\" = true # yes\n") && grok::claudeImported("[claude_compat]\r\nimported = true\r\n"));
    check("grok fence toml: false, missing, under another table, or a file this reading cannot follow = not imported",
      !grok::claudeImported("") && !grok::claudeImported("[claude_compat]\nimported = false\n") && !grok::claudeImported("[claude_compat.x]\nimported = true\n") && !grok::claudeImported("[ui]\nimported = true\n")
      && !grok::claudeImported("[claude_compat]\nimported = \"true\"\n") && !grok::claudeImported("this is not toml\n[claude_compat]\nimported = true\n") && !grok::claudeImported("[claude_compat\nimported = true\n")
      && !grok::claudeImported("# [claude_compat]\n# imported = true\n") && !grok::claudeImported("x = \"\"\"\n[claude_compat]\nimported = true\n"));
  }
  // ---- the launch line
  {
    const EnvList env = { { "Path", "p" }, { "SLACK_MCP_TOKEN", "s" }, { "slack_mcp_token", "t" }, { "KEEP", "k" }, { "GROK_TELEMETRY_ENABLED", "true" }, { "grok_claude_rules_enabled", "true" } };
    const std::string cwd = P("C:\\home\\grok");
    const grok::Launch a = grok::launch(P("C:\\fake\\grok.exe"), G_A, "", env, json(), win, cwd);
    std::vector<std::string> want = { "--cwd", cwd, "-s", G_A, "--permission-mode", "default", "--no-leader", "--no-auto-update" };
    if (!win) { want.push_back("--sandbox"); want.push_back("workspace"); }
    check(std::string("grok launch: a new session = `grok --cwd <folder> -s <the deck's id> --permission-mode default --no-leader --no-auto-update`") + (win ? " (Windows: no --sandbox, it does nothing there)" : " --sandbox workspace (a Mac)"),
      a.file == P("C:\\fake\\grok.exe") && a.args == want, json(a.args).dump());
    bool offAll = true; for (const std::string& k : grok::offEnv()) if (envOf(a.env, k) != "false") offAll = false;
    check("grok launch: its reading of Claude's, Cursor's and Codex's files, its telemetry, trace upload and feedback asks are switched off (one value each: a variable it had is replaced)",
      offAll && grok::offEnv().size() == 17 && envOf(a.env, "GROK_TELEMETRY_ENABLED") == "false" && (win ? envOf(a.env, "grok_claude_rules_enabled") == "<none>" : envOf(a.env, "grok_claude_rules_enabled") == "true"), json(grok::offEnv()).dump());
    check("grok launch: the secret names are gone (in any case on Windows), the rest stays", envOf(a.env, "SLACK_MCP_TOKEN") == "<none>" && (win ? envOf(a.env, "slack_mcp_token") == "<none>" : envOf(a.env, "slack_mcp_token") == "t") && envOf(a.env, "KEEP") == "k");
    const grok::Launch b = grok::launch(P("C:\\fake\\grok.exe"), G_B, G_A, env, { { "model", "grok-4.5" }, { "stripEnv", json::array() } }, win, cwd);
    std::vector<std::string> wantB = { "--cwd", cwd, "--resume", G_A, "--permission-mode", "default", "--no-leader", "--no-auto-update", "-m", "grok-4.5" };
    check("grok launch: a session resumed = `--resume <id>` in the place of `-s`, a model from Settings as `-m`", b.args == wantB && envOf(b.env, "SLACK_MCP_TOKEN") == "s", json(b.args).dump());
    const grok::Launch c = grok::launch(P("C:\\fake\\grok.exe"), "not-an-id; rm", "../x", env, { { "model", "--yolo" } }, win, "");
    std::vector<std::string> wantC = { "--permission-mode", "default", "--no-leader", "--no-auto-update" };
    if (!win) { wantC.push_back("--sandbox"); wantC.push_back("workspace"); }
    check("grok launch: what is no session id or no model is never passed on; no folder = no --cwd", c.args == wantC, json(c.args).dump());
    bool bad = false;
    for (const grok::Launch* l : { &a, &b, &c }) for (const std::string& x : l->args) if (x.find("yolo") != std::string::npos || x.find("always-approve") != std::string::npos || x.find("dangerously") != std::string::npos
      || x == "acceptEdits" || x == "auto" || x == "bypassPermissions" || x == "dontAsk" || x == "--trust" || x == "--leader" || (win && x == "--sandbox")) bad = true;
    check("grok launch: never --yolo, --always-approve, --dangerously-skip-permissions, acceptEdits, auto, bypassPermissions, dontAsk, --trust or --leader", !bad);
  }
  // ---- which folder is a session's (paths.rs:56-80, urlencoding::encode)
  check("grok folders: the cwd percent-encoded, every byte but A-Z a-z 0-9 - _ . ~", grok::encodeCwd("C:\\Users\\demo") == "C%3A%5CUsers%5Cdemo" && grok::encodeCwd("/Users/x y/a-b_c.d~e") == "%2FUsers%2Fx%20y%2Fa-b_c.d~e"
    && grok::encodeCwd("C:\\\xC3\xA9") == "C%3A%5C%C3%A9", grok::encodeCwd("C:\\Users\\demo"));
  {
    fake::MemFiles f; const std::string S(1, fake::sep()), dir = P("C:\\home\\.grok\\sessions"), cwd = P("C:\\home\\grok");
    const std::string mine = dir + S + grok::encodeCwd(cwd) + S + G_A, hashed = dir + S + "very-long-name-0123456789abcdef" + S + G_B;
    f.put(mine + S + "summary.json", "{}"); f.put(hashed + S + "summary.json", "{}");
    check("grok folders: a session's folder by its folder's name; one under a long path's hashed name by looking (paths.rs:61-80); an unknown id or no id: none",
      grok::sessionFolder(dir, G_A, cwd, f) == mine && grok::sessionFolder(dir, G_B, cwd, f) == hashed && grok::sessionFolder(dir, "019b2f6e-0000-7000-8000-000000000000", cwd, f).empty() && grok::sessionFolder(dir, "../x", cwd, f).empty(), grok::sessionFolder(dir, G_A, cwd, f));
  }
  // ---- the live list: active_sessions.json, written by serde_json::to_string_pretty (cg/xai-grok-active-sessions/src/lib.rs:16-22, 124-131)
  {
    const std::string text = "[\n  {\n    \"session_id\": \"" + std::string(G_A) + "\",\n    \"pid\": 4242,\n    \"cwd\": \"C:\\\\home\\\\grok\",\n    \"opened_at\": \"2026-12-17T15:00:00.050123400Z\"\n  },\n"
      "  {\n    \"session_id\": \"" + std::string(G_B) + "\",\n    \"pid\": 4242,\n    \"cwd\": \"C:\\\\home\\\\grok\",\n    \"opened_at\": \"2026-12-17T15:10:00Z\"\n  },\n  { \"session_id\": \"x\", \"pid\": 1 },\n  { \"pid\": 2 }\n]";
    const std::vector<grok::Active> a = grok::activeOf(text);
    check("grok live list: each entry's session, pid, folder and time (chrono's nine digits of a second taken); what is not a session is passed over",
      a.size() == 2 && a[0].id == G_A && a[0].pid == 4242 && a[0].cwd == "C:\\home\\grok" && a[0].openedAt == ms("2026-12-17T15:00:00.050Z") && a[1].openedAt == ms("2026-12-17T15:10:00.000Z") && grok::activeOf("not json").empty(), std::to_string(a.empty() ? 0 : a[0].openedAt));
    check("grok follow: after a /new the tile's process opened a newer session: that one; its own pid only, opened after its start; nothing new = stay",
      grok::followOf(a, 4242, G_A, ms("2026-12-17T14:59:00Z")) == G_B && grok::followOf(a, 4243, G_A, 0).empty() && grok::followOf(a, 4242, G_B, 0).empty() && grok::followOf(a, 4242, G_A, ms("2026-12-17T15:20:00Z")).empty() && grok::followOf(a, 0, G_A, 0).empty());
  }

  // ---- events.jsonl: its turn, and what it waits for (tracker.rs:179-205, tool_calls.rs:533, 1227)
  {
    grok::View v;
    for (const std::string& l : { turnStarted("2026-12-17T15:00:01.250Z"), ev("2026-12-17T15:00:01.260Z", "phase_changed", { { "phase", "waiting_for_model" } }), ev("2026-12-17T15:00:03.000Z", "first_token") })
      grok::applyEvent(v, l.substr(0, l.size() - 1));
    check("grok events: turn_started = busy, from that time; nothing waits", v.busy && v.turnAt == ms("2026-12-17T15:00:01.250Z") && grok::waitingFor(&v).empty());
    grok::applyEvent(v, ev("2026-12-17T15:00:04.000Z", "tool_started", { { "tool_name", "run_terminal_command" } }));
    grok::applyEvent(v, ev("2026-12-17T15:00:04.100Z", "phase_changed", { { "phase", "permission_prompt" } }));
    grok::applyEvent(v, ev("2026-12-17T15:00:04.100Z", "permission_requested", { { "tool_name", "run_terminal_command" } }));
    const bool perm = grok::waitingFor(&v) == "permission";
    grok::applyEvent(v, ev("2026-12-17T15:00:09.000Z", "permission_resolved", { { "tool_name", "run_terminal_command" }, { "decision", "allow" }, { "wait_ms", 4900 } }));
    grok::applyEvent(v, ev("2026-12-17T15:00:09.000Z", "phase_changed", { { "phase", "tool_execution" } }));
    check("grok events: permission_requested without its permission_resolved = it waits for a permission; resolved = busy again", perm && v.busy && grok::waitingFor(&v).empty());
    grok::applyEvent(v, ev("2026-12-17T15:00:10.000Z", "tool_completed", { { "tool_name", "run_terminal_command" }, { "duration_ms", 900 }, { "outcome", "success" }, { "tool_call_id", "call_1" } }));
    grok::applyEvent(v, ev("2026-12-17T15:00:11.000Z", "tool_started", { { "tool_name", "ask_user_question" } }));
    const bool question = grok::waitingFor(&v) == "question";
    grok::applyEvent(v, ev("2026-12-17T15:01:00.000Z", "tool_completed", { { "tool_name", "ask_user_question" }, { "duration_ms", 49000 }, { "outcome", "success" }, { "tool_call_id", "call_2" } }));
    const bool answered = grok::waitingFor(&v).empty();
    grok::applyEvent(v, ev("2026-12-17T15:01:01.000Z", "tool_started", { { "tool_name", "exit_plan_mode" } }));
    check("grok events: an open ask_user_question = a question, an open exit_plan_mode = a plan review: neither has an event of its own (pending_interaction.rs:1-31)", question && answered && grok::waitingFor(&v) == "plan");
    grok::applyEvent(v, ev("2026-12-17T15:02:00.000Z", "turn_ended", { { "outcome", "cancelled" }, { "cancellation_category", "mid_turn_abort" } }));
    check("grok events: turn_ended (any outcome) = idle, from then; nothing is open after it", !v.busy && v.doneAt == ms("2026-12-17T15:02:00.000Z") && grok::waitingFor(&v).empty() && v.tools.empty() && v.perms == 0);
    grok::applyEvent(v, "not json"); grok::applyEvent(v, "");
    check("grok events: a line that is not JSON changes nothing", !v.busy);
  }
  // ---- updates.jsonl: the prompts, the answer, rewinds, background tasks, compaction
  {
    grok::View v;
    for (const std::string& l : { user(T0 + 1, "Check the folder\nand list it", 0), said(T0 + 3, "Looking."),
        up(T0 + 4, { { "sessionUpdate", "tool_call" }, { "toolCallId", "call_1" }, { "title", "dir" }, { "kind", "execute" }, { "status", "pending" } }),
        up(T0 + 5, { { "sessionUpdate", "agent_thought_chunk" }, { "content", { { "type", "text" }, { "text", "hmm" } } } }),
        said(T0 + 6, "Two files"), said(T0 + 6, " are there.") }) grok::applyUpdate(v, l.substr(0, l.size() - 1));
    check("grok updates: the person's prompt - its time (whole seconds), its kind, the first line kept for a title", v.hasPrompt && v.promptAt == (T0 + 1) * 1000 && v.promptKind == "other" && v.firstPrompt == "Check the folder");
    check("grok updates: the answer is the agent_message_chunk text since that prompt, a piece apart where something else came between (a thought does not)",
      v.lastText == "Looking.\n\nTwo files are there." && v.textAt == (T0 + 6) * 1000 + 999, v.lastText);
    grok::applyUpdate(v, user(T0 + 10, "PAUSE: Flight Deck restart.", 1));
    const bool pauseKept = v.promptKind == "pause" && v.lastText == "Looking.\n\nTwo files are there." && v.promptAt == (T0 + 10) * 1000;
    grok::applyUpdate(v, said(T0 + 12, "Saved.\nPAUSED Grok - C:\\x.md"));
    check("grok updates: a PAUSE prompt; the answer before it stands until its own comes", pauseKept && v.lastText == "Saved.\nPAUSED Grok - C:\\x.md");
    grok::applyUpdate(v, user(T0 + 20, "RESUME: back.", 2)); grok::applyUpdate(v, said(T0 + 21, "RESUMED Grok"));
    grok::applyUpdate(v, up(T0 + 30, { { "sessionUpdate", "rewind_marker" }, { "target_prompt_index", 1 }, { "created_at", "2026-12-17T15:00:30Z" } }, true));
    check("grok updates: a rewind_marker to prompt 1 takes prompts 1 and 2 and their answers away (storage/mod.rs:1572-1594): the newest prompt and answer are prompt 0's again",
      v.prompts.size() == 1 && v.promptKind == "other" && v.promptAt == (T0 + 1) * 1000 && v.lastText == "Looking.\n\nTwo files are there.", std::to_string(v.prompts.size()) + " " + v.lastText);
    grok::applyUpdate(v, up(T0 + 40, { { "sessionUpdate", "user_message_chunk" }, { "content", { { "type", "text" }, { "text", "<task-notification>done</task-notification>" } } }, { "_meta", { { "hostTurn", true } } } }));
    grok::applyUpdate(v, said(T0 + 41, "The ping is done."));
    check("grok updates: a turn the session began by itself (_meta.hostTurn) is no person's prompt; its answer is the newest", v.prompts.size() == 1 && v.promptKind == "other" && v.lastText == "Looking.\n\nTwo files are there.\n\nThe ping is done.", v.lastText);
    grok::applyUpdate(v, up(T0 + 50, { { "sessionUpdate", "task_backgrounded" }, { "tool_call_id", "call_9" }, { "task_id", "t-1" }, { "command", "ping -n 60 127.0.0.1" }, { "cwd", "C:\\home\\grok" }, { "output_file", "C:\\x.log" } }, true));
    grok::applyUpdate(v, up(T0 + 51, { { "sessionUpdate", "task_backgrounded" }, { "tool_call_id", "call_10" }, { "task_id", "t-2" }, { "command", "x" }, { "cwd", "c" }, { "output_file", "o" } }, true));
    const bool two = grok::jobsOf(&v, (T0 + 1) * 1000) == std::vector<std::string>{ "t-1", "t-2" } && grok::jobsOf(&v, (T0 + 100) * 1000).empty();
    grok::applyUpdate(v, up(T0 + 60, { { "sessionUpdate", "task_completed" }, { "task_snapshot", { { "task_id", "t-1" }, { "tool_call_id", "call_9" }, { "command", "ping" } } }, { "will_wake", true } }, true));
    check("grok updates: task_backgrounded without its task_completed = a job still running (notification.rs:729-736, 850-864); one of an earlier process is gone with it",
      two && grok::jobsOf(&v, (T0 + 1) * 1000) == std::vector<std::string>{ "t-2" });
    v.ctxTokens = 200000; v.ctxWindow = 256000;
    grok::applyUpdate(v, up(T0 + 70, { { "sessionUpdate", "auto_compact_completed" }, { "tokens_before", 200000 }, { "tokens_after", 21000 } }, true));
    check("grok updates: a compaction's end (auto_compact_completed, also for /compact: compaction.rs:598-640) - when, and what the context holds now", v.compactedAt == (T0 + 70) * 1000 + 999 && v.ctxTokens == 21000);
    grok::View w; grok::applyUpdate(w, said(T0, "before any prompt"));
    check("grok updates: text before any prompt is no answer", w.lastText.empty() && !w.hasPrompt);
  }
  // ---- summary.json, signals.json, and reading a session's folder as it grows
  {
    grok::View v;
    // summary.json (persistence.rs:1151-1273; Info { id, cwd }: cg/xai-grok-shared/src/session/info.rs)
    grok::applySummary(v, json{ { "info", { { "id", G_A }, { "cwd", "C:\\home\\grok" } } }, { "session_summary", "A summary\nmore" }, { "created_at", "2026-12-17T15:00:00.100Z" }, { "updated_at", "2026-12-17T15:05:00Z" },
      { "num_messages", 4 }, { "num_chat_messages", 4 }, { "current_model_id", "grok-4.5" }, { "next_trace_turn", 2 }, { "chat_format_version", 1 }, { "last_active_at", "2026-12-17T15:04:00Z" }, { "reasoning_effort", "high" }, { "context_window", 256000 } }.dump());
    const bool fallback = v.title == "A summary" && v.cwd == "C:\\home\\grok" && v.model == "grok-4.5" && v.effort == "high" && v.lastActive == ms("2026-12-17T15:04:00Z") && !v.hidden && v.ctxWindow == 256000;
    grok::applySummary(v, json{ { "info", { { "id", G_A }, { "cwd", "C:\\home\\grok" } } }, { "session_summary", "A summary" }, { "generated_title", "Check the folder" }, { "title_is_manual", true }, { "current_model_id", "grok-4.5" } }.dump());
    check("grok summary: its title (generated_title, else session_summary's first line), folder, model, effort, last activity", fallback && v.title == "Check the folder", v.title);
    grok::View s1, s2; grok::applySummary(s1, json{ { "info", { { "id", G_A }, { "cwd", "x" } } }, { "session_kind", "subagent" } }.dump()); grok::applySummary(s2, json{ { "info", { { "id", G_A }, { "cwd", "x" } } }, { "session_kind", "subagent" }, { "hidden", false } }.dump());
    check("grok summary: a subagent's is hidden unless it says otherwise (persistence.rs:1383-1389)", s1.hidden && !s2.hidden);
    // signals.json: camelCase, percent USED (signals.rs:208-245)
    grok::applySignals(v, json{ { "turnCount", 2 }, { "compactionCount", 0 }, { "contextWindowUsage", 70 }, { "contextTokensUsed", 180000 }, { "contextWindowTokens", 256000 }, { "primaryModelId", "grok-4.5" } }.dump());
    check("grok context: percent USED of its window, with Codex's own three levels - the rule is codex::contextFor itself", grok::contextOf(&v) == codex::contextFor(180000, 256000) && grok::contextOf(&v)["used"] == 70.0 && grok::contextOf(&v)["level"] == "yellow"
      && grok::contextOf(nullptr).is_null() && [] { grok::View z; return grok::contextOf(&z).is_null(); }(), grok::contextOf(&v).dump());

    fake::MemFiles f; const std::string S(1, fake::sep()), dir = P("C:\\g\\sessions\\x\\") + G_A;
    std::string evs = turnStarted("2026-12-17T15:00:01.250Z"), ups = user(T0 + 1, "Check the folder", 0) + said(T0 + 3, "Looking.");
    f.put(dir + S + "events.jsonl", evs + "{\"ts\":\"2026-12-17T15:00:0"); f.put(dir + S + "updates.jsonl", ups);
    f.put(dir + S + "summary.json", json{ { "info", { { "id", G_A }, { "cwd", "C:\\home\\grok" } } }, { "session_summary", "" }, { "generated_title", "Check the folder" } }.dump(), 10);
    grok::View r = grok::readView(dir, nullptr, f);
    check("grok read: its files at once - busy, the prompt, the answer so far, the title; a half-written last line is not read yet", r.busy && r.hasPrompt && r.lastText == "Looking." && r.title == "Check the folder" && r.evOffset == evs.size(), std::to_string(r.evOffset));
    evs += ev("2026-12-17T15:00:09.000Z", "turn_ended", { { "outcome", "completed" } }); ups += said(T0 + 8, " Done.");
    f.put(dir + S + "events.jsonl", evs); f.put(dir + S + "updates.jsonl", ups);
    f.put(dir + S + "signals.json", json{ { "contextTokensUsed", 31000 }, { "contextWindowTokens", 256000 } }.dump(), 20);
    r = grok::readView(dir, &r, f);
    check("grok read: only what is new is read - the turn ended, the answer whole, signals.json read at the turn's end", !r.busy && r.lastText == "Looking. Done." && r.ctxTokens == 31000 && r.upOffset == ups.size(), r.lastText);
    f.put(dir + S + "updates.jsonl", user(T0 + 100, "fresh", 0));
    r = grok::readView(dir, &r, f);
    check("grok read: a file that was replaced (shorter) is read again from its start", r.prompts.size() == 1 && r.prompts[0].text == "fresh" && r.lastText.empty());
    const std::string big = P("C:\\g\\sessions\\x\\") + G_B;
    std::string bt; const std::string pad = up(T0, { { "sessionUpdate", "tool_call_update" }, { "toolCallId", "c" }, { "pad", std::string(100000, 'p') } }) ;
    while (bt.size() < grok::FIRST_READ_MAX + 300000) bt += pad;
    bt += user(T0 + 9, "the newest", 7) + said(T0 + 9, "ok");
    f.put(big + S + "updates.jsonl", bt);
    const grok::View bv = grok::readView(big, nullptr, f);
    check("grok read: a long session - only its last 4 MB is read at first, from a line's start; its prompts count from the index they carry", bv.upOffset == bt.size() && bv.lastText == "ok" && bv.promptBase == 7, std::to_string(bv.upOffset));
    check("grok read: no folder = nothing read", !grok::readView("", nullptr, f).started);
  }
  // ---- its screen: the window title, the first-run screens
  {
    const std::string bell = "\x07", warn = "\xE2\x9A\xA0 Action Required";
    // title.rs:20-250, config.rs:73-85: items action-required, spinner, activity, session-name, grok, joined by " - "; OSC 0 + BEL (crossterm SetTitle)
    const std::string asks = "\x1b]0;" + warn + " - \xE2\xA0\x8B - Waiting - Check the folder - grok" + bell, blink = "\x1b]0;\xE2\xA0\x8B - Waiting - Check the folder - grok" + bell, idle = "\x1b]0;Check the folder - grok" + bell;
    check("grok title: \"Action Required\" leads the newest whole title while a permission waits; another title says no; none, or half of one, says nothing",
      grok::actionRequired(asks) == 1 && grok::actionRequired(idle + asks) == 1 && grok::actionRequired(asks + blink) == 0 && grok::actionRequired("\x1b]2;" + warn + " - grok\x1b\\") == 1
      && grok::actionRequired("Action Required") == -1 && grok::actionRequired("") == -1 && grok::actionRequired("\x1b]0;" + warn) == -1 && grok::actionRequired("\x1b]0;I read \"" + warn + "\"" + bell) == 0);
    check("grok title: its own name only off an idle title (\"<name> - grok\"); a working one or a bare \"grok\" gives none",
      grok::plainTitle("Check the folder - grok") == "Check the folder" && grok::plainTitle(warn + " - \xE2\xA0\x8B - Waiting - Check - grok").empty() && grok::plainTitle("\xE2\xA0\x99 - Thinking - Check - grok").empty()
      && grok::plainTitle("grok").empty() && grok::plainTitle("vim") .empty());
    // views/welcome/mod.rs:780-850 (sign-in), 1005-1060 (folder trust), 1081-1090; consent.rs:29-80; the composer's
    // placeholder "Build anything" (views/prompt_widget/mod.rs:3344)
    check("grok screen: a first-run screen is up until its composer is drawn after it",
      grok::gateVisible("\r\n   Do you trust the contents of this directory?\r\n   C:\\home\\grok\r\n  y  Yes, proceed\r\n  n  No, quit") && grok::gateVisible("  l  Login with grok.com\r\n  q  Quit") && grok::gateVisible("Waiting for login to complete...")
      && grok::gateVisible("Enlarge the window to read this notice") && grok::gateVisible("Grok Build is not yet available for this account.")
      && !grok::gateVisible("Do you trust the contents of this directory?\x1b[2J\x1b[H> Build anything") && !grok::gateVisible("Build anything") && !grok::gateVisible("")
      && !grok::gateVisible("Approve in your browser to finish signing in.\x1b[2J\x1b[1mShift+Tab\x1b[0m:mode") && grok::gateVisible("Shift+Tab:mode\x1b[2JApprove in your browser to finish signing in."));
    check("grok screen: its session's composer (\"Build anything\") with nothing of a first-run screen after it = its session is open; the home screen's prompt is not",
      grok::composerVisible("x> Build anything") && grok::composerVisible("Do you trust the contents of this directory?\x1b[2J> Build anything") && !grok::composerVisible("> Build anything\x1b[2JDo you trust the contents of this directory?")
      && !grok::composerVisible("> Type a message...") && !grok::composerVisible("")
      && grok::composerVisible("\x1b[1mShift+Tab\x1b[0m:mode") && !grok::composerVisible("Shift+Tab:mode\x1b[2JApprove in your browser to finish signing in."));
  check("grok gateVisible: an open session's answer may say the welcome screens' words; a sign-in that ran out still counts",
      grok::gateVisible("Login with the admin account") && !grok::gateVisible("Login with the admin account", true) && !grok::gateVisible("Do you trust the contents of this directory?", true)
      && grok::gateVisible("Approve in your browser to finish signing in.", true));
  }
  // ---- its turn, as the deck reads it
  {
    grok::View v; v.busy = true; v.turnAt = 10000;
    check("grok turn: off without a process; a first-run screen = setup; up but its session not open = starting, then setup",
      grok::turnOf(false, 0, 99999, nullptr, false, false, true) == "off" && grok::turnOf(true, 9000, 9500, nullptr, true, false, true) == "setup"
      && grok::turnOf(true, 9000, 9500, nullptr, false, false, false) == "starting" && grok::turnOf(true, 9000, 9000 + grok::UP_MS, nullptr, false, false, false) == "setup");
    check("grok turn: open and never prompted - starting for its first seconds, then idle", grok::turnOf(true, 9000, 9500, nullptr, false, false, true) == "starting" && grok::turnOf(true, 9000, 9000 + grok::UP_MS, nullptr, false, false, true) == "idle");
    check("grok turn: busy while a turn of THIS process runs; one the last process left open is over (interrupted_turn.rs:6-62 closes it at the next load)",
      grok::turnOf(true, 9000, 20000, &v, false, false, true) == "busy" && grok::turnOf(true, 50000, 60000, &v, false, false, true) == "idle");
    v.perms = 1;
    check("grok turn: a permission, a question or a plan review = waiting; so is its title's \"Action Required\", whatever the files say", grok::turnOf(true, 9000, 20000, &v, false, false, true) == "waiting"
      && [&] { v.perms = 0; v.tools["exit_plan_mode"] = 1; return grok::turnOf(true, 9000, 20000, &v, false, false, true) == "waiting"; }() && grok::turnOf(true, 9000, 20000, nullptr, false, true, true) == "waiting");
    check("grok turn: a /compact the deck typed counts as busy", grok::turnOf(true, 9000, 20000, nullptr, false, false, true, true) == "busy" && grok::turnOf(true, 9000, 20000, nullptr, true, false, true, true) == "setup");
  }
  // ---- what is typed: never an escape on Windows, one line; a bracketed paste elsewhere
  {
    const std::string text = "PAUSE: stop.\n1. Stop\r\n2. Write\tit\x1b[201~\x03 now\\";
    const std::string w = grok::typed(text, true), m = grok::typed(text, false);
    check("grok typed (Windows): ONE line - its line ends and tabs as blanks, no escape, no control key (Ctrl+C, Ctrl+O...), a last backslash kept from turning Enter into a new line",
      w == "PAUSE: stop. 1. Stop 2. Write it[201~ now\\ " && w.find('\x1b') == std::string::npos && w.find('\r') == std::string::npos && w.find('\n') == std::string::npos, json(w).dump());
    check("grok typed (Mac): a bracketed paste, its lines kept, no escape inside it, the last backslash kept from turning Enter into a new line", m == "\x1b[200~PAUSE: stop.\n1. Stop\r\n2. Write\tit[201~ now\\ \x1b[201~", json(m).dump());
    check("grok typed: a slash command stays as it is", grok::typed("/compact", true) == "/compact" && grok::typed("/compact", false) == "\x1b[200~/compact\x1b[201~");
    check("grok typed: a last word that starts with @ gets a blank after it (its file list would take the Enter); one inside the text does not",
      grok::typed("ask @juan", true) == "ask @juan " && grok::typed("mail a@b.c now", true) == "mail a@b.c now" && grok::typed("see @x", false) == "\x1b[200~see @x \x1b[201~" && grok::typed("@", true) == "@ ");
  }
  // ---- the answer to a checkpoint prompt (codex.hpp's rule; Grok's rows carry whole seconds)
  {
    std::string why; using C = codex::Checkpoint;
    grok::View v; v.hasPrompt = true; v.promptAt = 1000000; v.doneAt = 1004500; v.textAt = 1004999; v.lastText = "CHECKPOINT 2026-12-17\nCHECKPOINT READY";
    check("grok checkpoint: a prompt typed at .5 s is written at the whole second before it - still this prompt's answer: ready", grok::checkpointOf(&v, 1000500, why) == C::Ready && why.empty(), why);
    check("grok checkpoint: an older prompt is not this one's: waiting", grok::checkpointOf(&v, 1002000, why) == C::Waiting);
    v.lastText = "CHECKPOINT BLOCKED: no record";
    check("grok checkpoint: CHECKPOINT BLOCKED = not ready, in its own words", grok::checkpointOf(&v, 1000500, why) == C::NotReady && why.find("CHECKPOINT BLOCKED: no record") != std::string::npos, why);
    v.busy = true; v.doneAt = 0; v.lastText = "CHECKPOINT READY";
    check("grok checkpoint: no view = waiting", grok::checkpointOf(nullptr, 1, why) == C::Waiting);
  }
  // ---- its prompts: their own texts, none of the deck's keys in them
  {
    bool ok = true;
    for (const std::string& id : prompts::ids()) {
      if (id.compare(0, 5, "grok.") != 0) continue;
      const std::string t = prompts::builtin(id);
      const bool blankOk = id.find("-busy") != std::string::npos || id == "grok.compact-nudge";   // (a Grok tile gets no note to think about compacting: prompts.cpp)
      if (blankOk != t.empty()) ok = false;
      for (const char c : t) if ((unsigned char)c < 0x20 && c != '\n') ok = false;
      if (t.find("Codex") != std::string::npos || t.find("codex") != std::string::npos) ok = false;
    }
    check("grok prompts: every grok.* text there but the busy forms; plain lines; none names Codex", ok);
    check("grok prompts: /compact is bare (compact.rs:19-23 refuses words); the answers the deck reads are Grok's", prompts::builtin("grok.compact") == "/compact"
      && prompts::builtin("grok.pause.deck").find("PAUSED Grok - {pauseFile}") != std::string::npos && prompts::builtin("grok.resume.deck").find("RESUMED Grok") != std::string::npos
      && prompts::builtin("grok.prep.continue").find("\nCHECKPOINT READY") != std::string::npos && prompts::builtin("grok.end").find("SAFE TO CLOSE") != std::string::npos
      && prompts::builtin("grok.pause.deck").find("{stopList}") == std::string::npos && prompts::builtin("grok.pause.deck").find("background tasks and monitors") != std::string::npos
      && prompts::builtin("grok.pause.deck").find("Esc") == std::string::npos && prompts::providerOf("grok") == "grok");
  }
}
