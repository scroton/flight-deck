// core/test/deck/anyai_scenarios.cpp - release 41, "any AI" (2026-12-17; the user: "someone might download this and ...
// never actually use Claude"): the deck on a computer with no Claude Code, the four programs found on the PATH or by a
// path typed in Settings, an unknown tile kind refused. Section deck (Windows and POSIX).
#include "t.hpp"
#include <functional>
#include "fakes.hpp"
#include "rig.hpp"
#include "../../deck/deck.hpp"
#include "../../deck/platform.hpp"
#include "../../deck/agy.hpp"
#include "../../deck/agybridge.hpp"
#include "../../deck/rules.hpp"
#include "../../deck/agentmodel.hpp"
#include "../../deck/version.hpp"
#include "../../deck/skills.hpp"
#include "../../session/jsutil.hpp"

void testAnyAiScenarios(const std::string& root);

namespace {
namespace js = deck::session::js;

template <class F> void scenario(const char* name, F f) {
  began(name);
  try { f(); } catch (const std::exception& e) { const std::string after = lastCheck; check(std::string(name) + ": ran to its end", false, std::string(e.what()) + " — after: " + after); }
}
bool win() { return !fake::posix(); }
std::string exeName(const char* n) { return std::string(n) + (win() ? ".exe" : ""); }
std::string pathSep() { return win() ? ";" : ":"; }
std::string ASKS() { return P("C:\\home\\.local\\state\\ask-pages"); }
// a deck whose shell asks it to look for Claude (buildDeckOptions does), with the owner's switches on
void looking(Rig& r) { r.opt.claudeLookup = true; r.opt.allowClaude = true; r.opt.allowAccountEdit = true; r.opt.askStateDir = ASKS(); }
bool hasClaudeSquare(const json& m) { for (const json& a : m["allAccounts"]) if (a["provider"] == "claude") return true; return false; }

// ---- the search itself (platform.hpp findProgram): pure over Env and Files
void testFind() {
  fake::Env e; fake::MemFiles f;
  e.env = { { win() ? "Path" : "PATH", P("C:\\stub") + pathSep() + P("C:\\tools") } };
  if (win()) e.env.emplace_back("LOCALAPPDATA", P("C:\\home\\AppData\\Local"));
  platform::Found x = platform::findClaude(e, f, "", "");
  check("find: nothing anywhere = not found; it says where it looked (its place, then the PATH and its folders)", x.path.empty() && x.looked.size() == (win() ? 2u : 6u)
    && x.looked.front() == P("C:\\home\\.local\\bin\\") + exeName("claude") && x.looked.back() == "the PATH (2 folders)", json(x.looked).dump());
  f.put(P("C:\\tools\\") + exeName("claude"), "MZ");
  x = platform::findClaude(e, f, "", "");
  check("find: Claude on the PATH, a real file", x.path == P("C:\\tools\\") + exeName("claude"), x.path);
  if (win()) {
    f.put(P("C:\\stub\\claude.exe"), "");
    x = platform::findClaude(e, f, "", "");
    check("find (Windows): a 0-byte App Execution Alias earlier on the PATH is passed over (it only opens the Store)", x.path == P("C:\\tools\\claude.exe"), x.path);
    check("find (Windows): realProgram says no to a 0-byte file, yes to a real one", !platform::realProgram(e, f, P("C:\\stub\\claude.exe")) && platform::realProgram(e, f, P("C:\\tools\\claude.exe")));
  }
  f.put(P("C:\\home\\.local\\bin\\") + exeName("claude"), "MZ");
  x = platform::findClaude(e, f, "", "");
  check("find: its own install place comes before the PATH", x.path == P("C:\\home\\.local\\bin\\") + exeName("claude"), x.path);
  f.put(P("D:\\mine\\") + exeName("claude"), "MZ");
  x = platform::findClaude(e, f, "", P("D:\\mine\\") + exeName("claude"));
  check("find: a path typed in Settings is looked at first", x.path == P("D:\\mine\\") + exeName("claude") && x.looked.size() == 1, x.path);
  x = platform::findClaude(e, f, "", P("D:\\nope\\") + exeName("claude"));
  check("find: a typed path that is no program is said (typedMissing) and the search goes on", x.typedMissing && x.path == P("C:\\home\\.local\\bin\\") + exeName("claude") && x.looked.front() == P("D:\\nope\\") + exeName("claude"), json(x.looked).dump());
  x = platform::findClaude(e, f, P("D:\\gone\\") + exeName("claude"), P("D:\\mine\\") + exeName("claude"));
  check("find: an override (a test's) is taken as it is: a path that is not a file = not found, nothing else looked at", x.path.empty() && x.looked.size() == 1, json(x.looked).dump());
  x = platform::findClaude(e, f, exeName("claude"), "");
  check("find: an override that is a bare name is looked up on the PATH", x.path == P("C:\\tools\\") + exeName("claude"), x.path);
  // the other three: their own places first, then the PATH
  check("find: agy, codex, grok not anywhere = not found", platform::findAgy(e, f, "", "").path.empty() && platform::findCodex(e, f, "", "").path.empty() && platform::findGrok(e, f, "", "").path.empty());
  f.put(P("C:\\tools\\") + exeName("agy"), "MZ"); f.put(P("C:\\tools\\") + exeName("grok"), "MZ");
  check("find: agy and grok on the PATH", platform::findAgy(e, f, "", "").path == P("C:\\tools\\") + exeName("agy") && platform::findGrok(e, f, "", "").path == P("C:\\tools\\") + exeName("grok"));
  if (win()) {
    // an npm with another prefix: codex.cmd on the PATH, its program in that npm's layout
    f.put(P("C:\\npm2\\codex.cmd"), "@echo off");
    const std::string vend = P("C:\\npm2\\node_modules\\@openai\\codex\\node_modules\\@openai\\codex-win32-x64\\vendor\\x86_64-pc-windows-msvc\\bin\\codex.exe");
    e.env = { { "Path", P("C:\\stub") + ";" + P("C:\\npm2") } };
    check("find (Windows): a codex.cmd alone on the PATH is no program", platform::findCodex(e, f, "", "").path.empty());
    f.put(vend, "MZ");
    check("find (Windows): a codex.cmd on the PATH leads to the npm install's own program beside it", platform::findCodex(e, f, "", "").path == vend, platform::findCodex(e, f, "", "").path);
    e.env.emplace_back("LOCALAPPDATA", P("C:\\home\\AppData\\Local"));
    const std::string own = P("C:\\home\\AppData\\Local\\Programs\\OpenAI\\Codex\\bin\\codex.exe");
    f.put(own, "MZ");
    check("find (Windows): OpenAI's own install script's place (%LOCALAPPDATA%\\Programs\\OpenAI\\Codex\\bin), before the PATH", platform::findCodex(e, f, "", "").path == own, platform::findCodex(e, f, "", "").path);
  } else {
    f.put(P("C:\\tools\\codex"), "x");
    check("find (POSIX): codex on the PATH", platform::findCodex(e, f, "", "").path == P("C:\\tools\\codex"));
  }
  check("find: an unknown kind finds nothing and looks nowhere", platform::findProgram("zeta", e, f, "", "").path.empty() && platform::findProgram("zeta", e, f, "", "").looked.empty());
}

// ---- no Claude Code on this computer: nothing of Claude's offered, nothing of Claude's written; a later install shows
void testNoClaude() {
  Rig r; looking(r);
  r.files.remove(ALIAS);                       // a person who never had Claude: no keyword file
  const ClientId w = r.boot();
  json m = r.fresh();
  check("no claude: meta claudeFound false; no Claude square; Claude not offered in the registry view", m["claudeFound"] == false && !hasClaudeSquare(m)
    && m["providers"][0]["id"] == "claude" && m["providers"][0]["offered"] == false, m["allAccounts"].dump());
  check("no claude: no cloud session offered", m["cloudOption"] == false);
  check("no claude: the keyword file is not written, ~/.claude not made, nothing seeded", !r.files.has(ALIAS) && !r.files.isDir(P("C:\\home\\.claude"))
    && r.files.getJson(P("C:\\state\\settings.json")).value("accountsSeeded", false) == false);
  check("no claude: the ask pages' folder is not made (no kind here can use it)", !r.files.isDir(ASKS()) && !r.files.has(ASKS() + P("\\deck.json")));
  json e = r.call(w, "newTile", json::array({ { { "kind", "claude" }, { "account", "claude" } } }));
  check("no claude: a new Claude tile is refused, saying so; nothing started", e["t"] == "err" && str(e["error"]).find("Claude Code is not installed") != std::string::npos && r.ptys.spawned.empty(), e.dump());
  e = r.call(w, "newTile", json::array({ { { "kind", "zeta" } } }));
  check("no claude: an unknown kind is refused by name, never started as Claude", e["t"] == "err" && str(e["error"]) == "unknown tile kind: zeta" && r.ptys.spawned.empty(), e.dump());
  e = r.call(w, "moveAll", json::array({ "a", "b", false, nullptr }));
  check("no claude: move every session is refused", e["t"] == "err" && (deck::edition::kPublic || str(e["error"]).find("Claude Code is not installed") != std::string::npos), e.dump());
  // Settings saved with no Claude row: still nothing of Claude's written
  r.res(w, "saveAccounts", json::array({ json::array() }));
  r.res(w, "saveSettings", json::array({ { { "fontSize", 15 } } }));
  r.advance(31000);
  check("no claude: saving Settings with no Claude account writes no keyword file and no ask folder", !r.files.has(ALIAS) && !r.files.isDir(ASKS()), json(r.files.get(ALIAS)).dump());
  const json s = r.res(w, "getSettings");
  check("no claude: getSettings says claudeFound false and where it looked (programs.claude)", s["claudeFound"] == false && s["programs"]["claude"]["found"] == false
    && s["programs"]["claude"]["looked"].size() >= 2 && str(s["programs"]["claude"]["looked"].back()).find("the PATH") == 0, s["programs"].dump());
  check("getSettings carries the number people see and the shell's build (release 41: Settings' last line)", s["deckVersion"] == std::string(deck::core::kNativeDeckNumber) && s.contains("deckBuild") && s["deckBuild"].is_string(),
    s.value("deckVersion", json()).dump());
  // Claude installed while the deck runs: within a minute it is found, the keyword file gets its first row, the square shows
  r.files.put(P("C:\\home\\.local\\bin\\") + exeName("claude"), "MZ");
  r.advance(61000);
  m = r.fresh();
  check("no claude -> installed: found within a minute (meta claudeFound true, a Claude square)", m["claudeFound"] == true && hasClaudeSquare(m), m["allAccounts"].dump());
  check("no claude -> installed: the keyword file is seeded then, as at a first start", r.files.get(ALIAS).find("alias claude='claude'") != std::string::npos
    && r.files.getJson(P("C:\\state\\settings.json")).value("accountsSeeded", false) == true, r.files.get(ALIAS));
  r.advance(31000);
  check("no claude -> installed: the ask feed writes its folder now", r.files.has(ASKS() + P("\\deck.json")));
  const std::string id = r.claude(w, "claude");
  check("no claude -> installed: a Claude tile starts the program found", !id.empty() && !r.ptys.spawned.empty() && r.ptys.spawned.back().file == P("C:\\home\\.local\\bin\\") + exeName("claude"), r.ptys.spawned.empty() ? std::string() : r.ptys.spawned.back().file);
  r.deck->shutdown();
}

// ---- a setup that marked the accounts seeded for a person without Claude (the installer, release 41): "seeded once"
// is not "never" - Claude installed later still gets its row, as there is no keyword file at all
void testSeededByTheSetup() {
  Rig r; looking(r);
  r.files.remove(ALIAS);
  r.files.put(P("C:\\state\\settings.json"), "{\"accountsSeeded\":true}");
  r.boot();
  check("setup-seeded: no Claude, nothing written", !r.files.has(ALIAS) && r.fresh()["claudeFound"] == false);
  r.files.put(P("C:\\home\\.local\\bin\\") + exeName("claude"), "MZ");
  r.advance(61000);
  check("setup-seeded: Claude installed later still gets its account row", r.files.get(ALIAS).find("alias claude='claude'") != std::string::npos && hasClaudeSquare(r.fresh()), r.files.get(ALIAS));
  r.deck->shutdown();
  // ...but a keyword file the person emptied in Settings stays empty
  Rig q; looking(q);
  q.files.put(ALIAS, "# the keyword file, every row removed in Settings\n");
  q.files.put(P("C:\\home\\.local\\bin\\") + exeName("claude"), "MZ");
  q.files.put(P("C:\\state\\settings.json"), "{\"accountsSeeded\":true}");
  q.boot();
  check("setup-seeded: a keyword file emptied by the person is left as it is", q.files.get(ALIAS) == "# the keyword file, every row removed in Settings\n" && !hasClaudeSquare(q.fresh()));
  q.deck->shutdown();
}

// ---- a deck that may not write the keyword file (a test's, a host without the owner's switch) shows the standard
// folder's account only while Claude is here: no phantom Claude row in Settings > Accounts without it
void testNoPhantomAccount() {
  Rig r; looking(r); r.opt.allowAccountEdit = false;
  r.files.remove(ALIAS);
  const ClientId w = r.boot();
  check("no phantom: no Claude, no account at all (the standard folder's row is Claude's)", r.fresh()["accounts"].empty() && r.res(w, "getSettings")["accountRows"].empty(), r.fresh()["accounts"].dump());
  r.files.put(P("C:\\home\\.local\\bin\\") + exeName("claude"), "MZ");
  r.advance(61000);
  check("no phantom: Claude installed - the standard folder's row is there, nothing written", r.fresh()["accounts"].size() == 1 && !r.files.has(ALIAS), r.fresh()["accounts"].dump());
  r.deck->shutdown();
}

// ---- an existing Claude user: nothing changes (the keyword file as it was, the squares, the program started)
void testClaudeUser() {
  Rig r; looking(r);
  r.files.put(P("C:\\home\\.local\\bin\\") + exeName("claude"), "MZ");
  const std::string before = r.files.get(ALIAS);
  const ClientId w = r.boot();
  const json m = r.fresh();
  check("claude user: found, the two account squares as before", m["claudeFound"] == true && m["allAccounts"].size() == 2 && m["allAccounts"][0]["provider"] == "claude", m["allAccounts"].dump());
  check("claude user: the keyword file is not touched", r.files.get(ALIAS) == before);
  r.claude(w, "claudet");
  check("claude user: the session starts the program found", !r.ptys.spawned.empty() && r.ptys.spawned.back().file == P("C:\\home\\.local\\bin\\") + exeName("claude"));
  r.deck->shutdown();
}

// ---- Claude only on the PATH, or only at a path typed in Settings > Providers
void testClaudeElsewhere() {
  { Rig r; looking(r);
    r.env.env.emplace_back(win() ? "PATH" : "PATH", P("C:\\tools"));
    for (auto& kv : r.env.env) if (kv.first == "Path") kv.second = P("C:\\tools");
    r.files.put(P("C:\\tools\\") + exeName("claude"), "MZ");
    const ClientId w = r.boot();
    check("claude on the PATH: found", r.fresh()["claudeFound"] == true);
    r.claude(w, "claudet");
    check("claude on the PATH: its full path is started", !r.ptys.spawned.empty() && r.ptys.spawned.back().file == P("C:\\tools\\") + exeName("claude"));
    r.deck->shutdown(); }
  { Rig r; looking(r);
    const ClientId w = r.boot();
    check("claude typed: not found before", r.fresh()["claudeFound"] == false);
    r.files.put(P("D:\\apps\\cc\\") + exeName("claude"), "MZ");
    const json saved = r.res(w, "saveSettings", json::array({ { { "programs", { { "claude", "  " + P("D:\\apps\\cc\\") + exeName("claude") + " " }, { "zeta", "x" } } } } }));
    r.advance(200);
    check("claude typed: the path is kept trimmed, an unknown key dropped", saved["programs"]["claude"] == P("D:\\apps\\cc\\") + exeName("claude") && !saved["programs"].contains("zeta"), saved["programs"].dump());
    check("claude typed: found at once by the path typed (no minute's wait)", r.fresh()["claudeFound"] == true);
    r.claude(w, "claudet");
    check("claude typed: that program is started", !r.ptys.spawned.empty() && r.ptys.spawned.back().file == P("D:\\apps\\cc\\") + exeName("claude"));
    const json s = r.res(w, "getSettings");
    check("claude typed: getSettings shows the typed path and where it was found", s["programs"]["claude"]["typed"] == P("D:\\apps\\cc\\") + exeName("claude") && s["programs"]["claude"]["path"] == P("D:\\apps\\cc\\") + exeName("claude"), s["programs"].dump());
    r.deck->shutdown(); }
  { Rig r; looking(r);
    r.files.put(P("D:\\g\\") + exeName("grok"), "MZ");
    r.files.put(P("C:\\state\\settings.json"), json{ { "programs", { { "grok", P("D:\\g\\") + exeName("grok") } } } }.dump());
    r.boot();
    check("grok typed: found at the start by the path in settings.json", r.fresh()["grokFound"] == true);
    r.deck->shutdown(); }
}

// ---- a tile of a kind this deck does not know (a later build saved it) is never started as a Claude session
void testUnknownKind() {
  Rig r; r.opt.allowClaude = true;
  r.files.put(P("C:\\state\\tiles.json"), json{ { "tiles", json::array({ { { "id", "z1" }, { "kind", "zeta" }, { "account", "claudet" }, { "sessionId", "11111111-2222-3333-4444-555555555555" }, { "cwd", P("C:\\work") } } }) } }.dump());
  r.boot();
  check("unknown kind: a saved tile of kind \"zeta\" is not started (no process, said in the log)", r.ptys.spawned.empty() && r.tile("z1").is_null() && r.log.count("kind \"zeta\" is not this deck's") == 1, r.log.all().substr(0, 400));
  r.deck->shutdown();
}

// ---- the deck's own Gemini status bridge (agybridge.hpp): what it writes, where, and what agy is given
const char* const CONV = "cccccccc-0000-4000-8000-00000000000c";
// a payload in the shape agy's statusLine sends (the owner's script reads these keys; 1.5.22)
json payloadOf(const char* agentState, const std::string& conv) {
  return { { "agent_state", agentState }, { "conversation_id", conv }, { "session_id", "ignored" }, { "email", "someone@example.com" }, { "transcript_path", "C:\\x" },
    { "model", { { "id", "gemini-4-neon-high" }, { "display_name", "Gemini 4 Neon (High)" }, { "effort", "high" } } }, { "context_window", { { "used_percentage", 40.64 } } },
    { "quota", { { "gemini-5h", { { "remaining_fraction", 0.25 }, { "reset_in_seconds", 3600 }, { "reset_time", "2026-12-17T20:00:00Z" } } },
                 { "gemini-old", { { "remaining_fraction", 1 }, { "reset_time", "1970-01-01T00:00:00Z" } } } } } };
}
void testBridgePure() {
  const json s = agy::bridgeStatus(payloadOf("working", CONV), "t1", "2026-12-17T12:00:00.000Z");
  check("bridge: the status file is the owner's script's, key for key (busy from working; the untouched bucket left out; no e-mail or path)",
    s == json{ { "v", 1 }, { "conversationId", CONV }, { "tile", "t1" }, { "state", "busy" }, { "agentState", "working" }, { "model", "gemini-4-neon-high" }, { "effort", "high" }, { "contextPct", 40.6 },
      { "quota", { { "gemini-5h", { { "remaining", 0.25 }, { "resetInSec", 3600 } } } } }, { "at", "2026-12-17T12:00:00.000Z" } }, s.dump());
  check("bridge: idle, authenticating = starting, tool_use = busy, nothing = starting, another word = busy",
    agy::bridgeStatus(payloadOf("idle", CONV), "", "x")["state"] == "idle" && agy::bridgeStatus(payloadOf("authenticating", CONV), "", "x")["state"] == "starting"
    && agy::bridgeStatus(payloadOf("tool_use", CONV), "", "x")["state"] == "busy" && agy::bridgeStatus(json::object(), "", "x")["state"] == "starting"
    && agy::bridgeStatus(payloadOf("thinking", CONV), "", "x")["state"] == "busy");
  const agy::Status rd = agy::statusOf(s);
  check("bridge: what the deck reads back from it (statusOf): the conversation, busy, the model, effort, context", rd.conversationId == CONV && rd.state == "busy" && rd.model && *rd.model == "gemini-4-neon-high" && rd.effort && *rd.effort == "high" && rd.contextPct && *rd.contextPct == 40.6);
  const std::string D = P("C:\\st");
  check("bridge: the file is <dir>/<conversation>.json; before a conversation, tile-<id>.json (unsafe characters as _)",
    agy::bridgeFile(D, s, fake::sep()) == D + fake::sep() + CONV + ".json" && agy::bridgeFile(D, agy::bridgeStatus(json::object(), "a/b:c", "x"), fake::sep()) == D + fake::sep() + "tile-a_b_c.json");
  check("bridge: a conversation id that is no id never names a file (no path out of the folder)", agy::bridgeFile(D, agy::bridgeStatus(payloadOf("idle", "..\\..\\x"), "t2", "x"), fake::sep()) == D + fake::sep() + "tile-t2.json");
  check("bridge: the person's own statusLine command, as agy would run it", agy::personalStatusCommand({ { "enabled", true }, { "type", "command" }, { "command", "  node  C:/x/mine.js " } }) == "node C:/x/mine.js"
    && agy::personalStatusCommand({ { "enabled", false }, { "command", "node x" } }).empty() && agy::personalStatusCommand({ { "type", "text" }, { "command", "node x" } }).empty()
    && agy::personalStatusCommand(json()).empty() && agy::personalStatusCommand({ { "command", "C:\\d\\FlightDeck.exe --agy-status" } }).empty());
  json args = { };
  std::vector<std::string> a = { "--remote-control", "--settings", "{\"altScreenMode\":\"always\"}", "--add-dir", "D" };
  agy::withBridge(a, agy::bridgeSetting("X --agy-status", { { "command", "node y" }, { "stack_with_default", false }, { "padding", 1 } }));
  const json set = json::parse(a[2], nullptr, false);
  check("bridge: merged into the --settings agy already gets (full screen kept); the person's other keys kept, the command the deck's",
    a.size() == 5 && set["altScreenMode"] == "always" && set["statusLine"] == json{ { "command", "X --agy-status" }, { "enabled", true }, { "type", "command" }, { "stack_with_default", false }, { "padding", 1 } }, a[2]);
  std::vector<std::string> b2 = { "--add-dir", "D" };
  agy::withBridge(b2, agy::bridgeSetting("X --agy-status", json()));
  check("bridge: no --settings yet = one added; with no statusLine of the person's, agy's own line stays (stack_with_default true)",
    b2.size() == 4 && b2[2] == "--settings" && json::parse(b2[3])["statusLine"] == json{ { "command", "X --agy-status" }, { "enabled", true }, { "type", "command" }, { "stack_with_default", true } }, js::toString(json(b2)));
  check("bridge: a command is split on blanks only, as agy splits it", agy::splitCommand(" a  \"b c\"\td ") == std::vector<std::string>{ "a", "\"b", "c\"", "d" });
}
// the deck passes it to every Gemini tile it starts: --settings with its statusLine, the folder it reads, the person's own
void testBridgeLaunch() {
  auto rig = [](Rig& r) {
    r.opt.allowClaude = true;
    r.env.env.emplace_back("CLAUDE_DECK_AGY", P("C:\\L\\agy\\bin\\agy.exe")); r.files.put(P("C:\\L\\agy\\bin\\agy.exe"), "MZ");
    r.env.env.emplace_back("CLAUDE_DECK_AGY_STATUS", P("C:\\agy\\deck-status"));
    r.env.env.emplace_back("DECK_AGY_STATUS_NEXT", "left over from the deck's own start");
  };
  auto statusLineOf = [](const PtySpawn& sp) { for (size_t i = 0; i + 1 < sp.args.size(); i++) if (sp.args[i] == "--settings") { const json o = json::parse(sp.args[i + 1], nullptr, false); if (o.is_object() && o.contains("statusLine")) return o["statusLine"]; } return json(); };
  auto envOf = [](const PtySpawn& sp, const char* k) { for (const auto& kv : sp.env) if (kv.first == k) return kv.second; return std::string("<none>"); };
  { Rig r; rig(r); r.opt.agyStatusCommand = P("C:\\deck\\FlightDeck.exe") + " --agy-status";
    r.files.put(P("C:\\home\\.gemini\\antigravity-cli\\settings.json"), "{ // the person's own\n \"statusLine\": { \"enabled\": true, \"type\": \"command\", \"stack_with_default\": false, \"command\": \"node C:/x/mine.js\" } }");
    const ClientId w = r.boot();
    r.res(w, "newTile", json::array({ { { "kind", "agy" } } }));
    const PtySpawn sp = r.ptys.spawned.back();
    const json sl = statusLineOf(sp);
    check("bridge launch: the Gemini tile's agy gets the deck's statusLine for this session (--settings), the full-screen setting beside it",
      sl["command"] == P("C:\\deck\\FlightDeck.exe") + " --agy-status" && sl["enabled"] == true && sl["type"] == "command" && sl["stack_with_default"] == false, js::toString(json(sp.args)));
    check("bridge launch: the folder the deck reads, and the person's own command to run after (theirs goes on working)",
      envOf(sp, agy::kStatusDirEnv) == P("C:\\agy\\deck-status") && envOf(sp, agy::kStatusNextEnv) == "node C:/x/mine.js" && !envOf(sp, "DECK_TILE_ID").empty());
    check("bridge launch: the person's agy settings.json is read, never written", r.files.get(P("C:\\home\\.gemini\\antigravity-cli\\settings.json")).find("// the person's own") != std::string::npos);
    r.deck->shutdown(); }
  { Rig r; rig(r); r.opt.agyStatusCommand = P("C:\\deck\\FlightDeck.exe") + " --agy-status";
    const ClientId w = r.boot();
    r.res(w, "newTile", json::array({ { { "kind", "agy" } } }));
    const PtySpawn sp = r.ptys.spawned.back();
    check("bridge launch: no statusLine of the person's: agy's own line stays (stack_with_default true), nothing to run after (a stray one taken out)",
      statusLineOf(sp)["stack_with_default"] == true && envOf(sp, agy::kStatusNextEnv) == "<none>");
    // the status mode (a stand-in: what it writes for this tile) -> the tile is busy, then idle, as with the owner's script
    const std::string id = str(r.fresh()["tiles"][0]["id"]);
    const json st = agy::bridgeStatus(payloadOf("working", ""), id, isoTime(r.clock.t));
    r.files.put(agy::bridgeFile(P("C:\\agy\\deck-status"), st, fake::sep()), st.dump(), r.clock.t);
    r.advance(1500);
    check("bridge launch (stand-in): what the status mode writes before a conversation makes the tile busy", r.tile(id)["agyState"] == "busy", r.tile(id).dump().substr(0, 300));
    r.deck->shutdown(); }
  { Rig r; rig(r);
    const ClientId w = r.boot();
    r.res(w, "newTile", json::array({ { { "kind", "agy" } } }));
    check("bridge launch: a shell that has no status mode (agyStatusCommand \"\") passes nothing: as before", statusLineOf(r.ptys.spawned.back()).is_null());
    r.deck->shutdown(); }
}

// ---- each effort level's own look (rules.hpp effortLook; 2026-12-17: "can we move more granular display of effort
// levels to user settings?")
void testEffortLook() {
  const json in = { { "low", { { "show", "both" }, { "color", "#A0B0C0" }, { "motion", true } } }, { "max", { { "show", "sideways" }, { "color", "red" }, { "motion", false } } },
    { "ultracode", { { "show", "none" } } }, { "turbo", { { "show", "tag" } } }, { "high", { { "show", "" }, { "color", "" } } }, { "xhigh", "tag" } };
  check("effort look: what is stored - the six levels only, unknown words and bad colours dropped, a colour lower-cased, a default motion left out, an empty level left out",
    cleanEffortLook(in) == json{ { "low", { { "show", "both" }, { "color", "#a0b0c0" } } }, { "max", { { "motion", false } } }, { "ultracode", { { "show", "none" } } } }, cleanEffortLook(in).dump());
  check("effort look: not an object = nothing", cleanEffortLook(json("x")) == json::object() && cleanEffortLook(json()) == json::object());
  json s = { { "effortStyle", "color" } };
  EffortLook l = effortLookFor(s, "high", false);
  check("effort look: no effortLook = exactly effortStyle (colour here), the built-in colour, motion on", !l.tag && l.color && l.colour.empty() && l.motion && l.key == "high");
  check("effort look: effortStyle tag / none / missing", effortLookFor({ { "effortStyle", "tag" } }, "low", false).tag && !effortLookFor({ { "effortStyle", "none" } }, "low", false).tag
    && !effortLookFor({ { "effortStyle", "none" } }, "low", false).color && effortLookFor(json::object(), "low", false).tag);
  s["effortLook"] = cleanEffortLook(in);
  l = effortLookFor(s, "LOW", false);
  check("effort look: a level's own row wins - both, its colour (any case of the level's word)", l.tag && l.color && l.colour == "#a0b0c0" && l.key == "low");
  l = effortLookFor(s, "max", false);
  check("effort look: max with motion off keeps effortStyle for the rest", !l.tag && l.color && !l.motion && l.colour.empty());
  l = effortLookFor(s, "max", true);
  check("effort look: ultracode takes its own row whatever the level (here: shown as nothing)", l.key == "ultracode" && !l.tag && !l.color);
  check("effort look: a word no row names (a program's own) looks as high does; no level at all = effortStyle alone",
    effortLookFor(s, "turbo", false).key == "high" && effortLookFor(s, "", false).key.empty() && effortLookFor(s, "", false).color);
  // through the deck: saveSettings cleans what a view sends (every view's save goes through it)
  Rig r; const ClientId w = r.boot();
  const json saved = r.res(w, "saveSettings", json::array({ { { "effortLook", in } } }));
  check("effort look: saveSettings stores it cleaned", saved["effortLook"] == cleanEffortLook(in), saved.value("effortLook", json()).dump());
  check("effort look: the meta's settings carry it to every view", r.fresh()["settings"]["effortLook"] == cleanEffortLook(in));
  const json back = r.res(w, "saveSettings", json::array({ { { "effortLook", json::object() } } }));
  check("effort look: {} puts every level back to the built-in look", back["effortLook"] == json::object());
  r.deck->shutdown();
}

// ---- a Gemini, Codex or Grok tile's own model and effort (agentmodel.hpp; row 3.2)
void testAgentModelPure() {
  json p = agentmodel::plan("grok", "", "", { { "model", " grok-4.5 " }, { "effort", "HIGH" } });
  check("agent model: Grok takes a model as typed and its own efforts", p["ok"] == true && p["model"] == "grok-4.5" && p["effort"] == "high" && p["changed"] == true, p.dump());
  check("agent model: Grok's efforts are none, minimal, low, medium, high, xhigh, max; agy's none, low..max; Codex none",
    agentmodel::efforts("grok") == std::vector<std::string>{ "none", "minimal", "low", "medium", "high", "xhigh", "max" } && agentmodel::efforts("agy") == std::vector<std::string>{ "none", "low", "medium", "high", "xhigh", "max" } && agentmodel::efforts("codex").empty());
  check("agent model: a word no program takes is refused, naming the levels", agentmodel::plan("grok", "", "", { { "effort", "turbo" } })["ok"] == false && str(agentmodel::plan("grok", "", "", { { "effort", "turbo" } })["error"]).find("minimal") != std::string::npos);
  check("agent model: Codex has no effort the deck can set (only -c, deprecated)", agentmodel::plan("codex", "", "", { { "effort", "high" } })["ok"] == false);
  check("agent model: a model that looks like a flag or carries a blank is refused", agentmodel::plan("codex", "", "", { { "model", "--yolo" } })["ok"] == false && agentmodel::plan("grok", "", "", { { "model", "a b" } })["ok"] == false);
  check("agent model: default clears both; null clears one", agentmodel::plan("grok", "m", "low", { { "default", true } })["model"].is_null() && agentmodel::plan("grok", "m", "low", { { "effort", nullptr } })["effort"].is_null() && agentmodel::plan("grok", "m", "low", { { "effort", nullptr } })["model"] == "m");
  check("agent model: Gemini's model goes through agy's own rule (an id), its effort is --effort", agentmodel::plan("agy", "", "", { { "model", "not an id!" } })["ok"] == false && agentmodel::plan("agy", "", "", { { "effort", "max" } })["effort"] == "max");
  std::vector<std::string> g = { "--cwd", "C", "-m", "from-settings" }; agentmodel::apply("grok", g, "mine", "xhigh");
  check("agent model: Grok's -m replaces the one Settings gave; --reasoning-effort added", g == std::vector<std::string>{ "--cwd", "C", "-m", "mine", "--reasoning-effort", "xhigh" }, js::toString(json(g)));
  std::vector<std::string> c = { "resume", "x", "--no-daemon" }; agentmodel::apply("codex", c, "gpt-x", "high");
  std::vector<std::string> a = { "--settings", "{}" }; agentmodel::apply("agy", a, "ignored", "low");
  check("agent model: Codex gets -m (no effort); agy gets --effort (its --model is agy::launch's)", c == std::vector<std::string>{ "resume", "x", "--no-daemon", "-m", "gpt-x" } && a == std::vector<std::string>{ "--settings", "{}", "--effort", "low" });
}
// the deck: set on a tile, saved, passed at its next start (here a refresh), kept through a restore
void testAgentModelDeck() {
  auto argsHave = [](const PtySpawn& sp, const std::vector<std::string>& seq) { for (size_t i = 0; i + seq.size() <= sp.args.size(); i++) { bool ok = true; for (size_t k = 0; k < seq.size(); k++) if (sp.args[i + k] != seq[k]) ok = false; if (ok) return true; } return false; };
  Rig r; r.opt.allowClaude = true;
  r.env.env.emplace_back("CLAUDE_DECK_GROK", P("C:\\fake\\grok.exe")); r.files.put(P("C:\\fake\\grok.exe"), "MZ");
  r.env.env.emplace_back("CLAUDE_DECK_CODEX", P("C:\\fake\\codex.exe")); r.files.put(P("C:\\fake\\codex.exe"), "MZ");
  r.env.env.emplace_back("CLAUDE_DECK_AGY", P("C:\\fake\\agy.exe")); r.files.put(P("C:\\fake\\agy.exe"), "MZ");
  const ClientId w = r.boot();
  const std::string gk = str(r.res(w, "newTile", json::array({ { { "kind", "grok" } } })));
  const std::string cx = str(r.res(w, "newTile", json::array({ { { "kind", "codex" } } })));
  const std::string ag = str(r.res(w, "newTile", json::array({ { { "kind", "agy" } } })));
  json e = r.call(w, "setTileModel", json::array({ gk, { { "model", "grok-4.5" }, { "effort", "high" } } }));
  check("agent model (deck): a Grok tile takes a model and an effort; it restarts at its next idle, never mid-turn", e["t"] == "ok" && e["result"]["model"] == "grok-4.5" && e["result"]["effort"] == "high" && e["result"]["applies"] == "at the next idle (never mid-turn)", e.dump());
  check("agent model (deck): the meta shows the tile's own (modelPin, effortPin)", r.tile(gk)["modelPin"] == "grok-4.5" && r.tile(gk)["effortPin"] == "high");
  e = r.call(w, "setTileModel", json::array({ cx, { { "effort", "high" } } }));
  check("agent model (deck): a Codex tile refuses an effort", e["t"] == "err", e.dump());
  e = r.call(w, "setTileModel", json::array({ cx, { { "model", "gpt-7" } } }));
  check("agent model (deck): ...and takes a model", e["t"] == "ok" && r.tile(cx)["modelPin"] == "gpt-7", e.dump());
  e = r.call(w, "setTileModel", json::array({ ag, { { "effort", "xhigh" } } }));
  check("agent model (deck): a Gemini tile takes an effort now (agy --effort)", e["t"] == "ok" && r.tile(ag)["effortPin"] == "xhigh", e.dump());
  r.advance(1500);
  const json tf = r.tilesFile(); json saved; for (const json& t : tf["tiles"]) if (t["id"] == gk) saved = t;
  check("agent model (deck): tiles.json keeps the Grok tile's model and effort", saved["model"] == "grok-4.5" && saved["effort"] == "high", saved.dump());
  const size_t before = r.ptys.spawned.size();
  for (const std::string& id : { gk, cx, ag }) r.call(w, "refreshTile", json::array({ id, json() }), 3000);
  bool g2 = false, c2 = false, a2 = false;
  for (size_t i = before; i < r.ptys.spawned.size(); i++) {
    const PtySpawn& sp = r.ptys.spawned[i];
    if (sp.file == P("C:\\fake\\grok.exe")) g2 = argsHave(sp, { "-m", "grok-4.5" }) && argsHave(sp, { "--reasoning-effort", "high" });
    if (sp.file == P("C:\\fake\\codex.exe")) c2 = argsHave(sp, { "-m", "gpt-7" });
    if (sp.file == P("C:\\fake\\agy.exe")) a2 = argsHave(sp, { "--effort", "xhigh" });
  }
  check("agent model (deck): the next start passes them - Grok -m / --reasoning-effort, Codex -m, agy --effort", g2 && c2 && a2, std::to_string(r.ptys.spawned.size() - before));
  r.deck->shutdown();
  // a restore keeps them
  Rig q; q.opt.allowClaude = true;
  q.env.env.emplace_back("CLAUDE_DECK_GROK", P("C:\\fake\\grok.exe")); q.files.put(P("C:\\fake\\grok.exe"), "MZ");
  q.files.put(P("C:\\state\\tiles.json"), json{ { "tiles", json::array({ { { "id", "g9" }, { "kind", "grok" }, { "cwd", P("C:\\home\\grok") }, { "model", "grok-4.5" }, { "effort", "low" }, { "grokSession", nullptr } } }) } }.dump());
  q.boot();
  check("agent model (deck): a restored Grok tile starts with its own model and effort", !q.ptys.spawned.empty() && argsHave(q.ptys.spawned.back(), { "-m", "grok-4.5" }) && argsHave(q.ptys.spawned.back(), { "--reasoning-effort", "low" }),
    q.ptys.spawned.empty() ? std::string() : js::toString(json(q.ptys.spawned.back().args)));
  q.deck->shutdown();
}

// ---- row 2.1: the trigger script ships for Codex too, in its `deck` skill since 0.9.11 (the repo's own skills-codex/; release 41)
void testCodexSkills(const std::string& root) {
  // (the test's disk reader lists no folders: the skill's two files are read by name, as skills::shipped finds them -
  // a folder of skills-codex/ with a SKILL.md)
  fake::DiskFiles d;
  const std::string dir = root + "/skills-codex/deck";
  std::string text, script;
  const bool has = d.read(dir + "/SKILL.md", text) && d.read(dir + "/scripts/deck-trigger.js", script) && (text.find("\nname: deck\n") != std::string::npos || text.find("\nname: deck\r\n") != std::string::npos);
  check("codex skills: the deck skill ships for Codex, with the trigger script", has && !script.empty());
  check("codex skills: it asks the user's approval for that one command, never a wider sandbox", text.find("CLAUDE_DECK_USERDATA") != std::string::npos && text.find("never for a wider sandbox") != std::string::npos);
}

// ---- row 3.3: ask pages from Codex and Grok tiles - their skill writes into <the tile's start folder>/.flight-deck/asks
// (CLAUDE_DECK_ASKS), the state names the tile (CLAUDE_DECK_TILE); the deck files it under that tile's session
const char* const AP1 = "ask_q_8cc87e28_r1_1217-1411_f97b";
const char* const AP2 = "ask_q_9dd98f39_r1_1217-1412_a1b2";
const char* const AP3 = "ask_q_aee0a04a_r1_1217-1413_c3d4";
json agentState(const std::string& tile, const std::string& name, const std::string& page, const std::string& id) {
  json s = { { "session_id", "made-up" }, { "session_name", name }, { "account", "someone" }, { "answers", json::object() },
    { "rounds", json::array({ { { "round", 1 }, { "id", id }, { "page", page }, { "created", "2026-12-17T14:11:00-05:00" }, { "title", "Pick" }, { "status", "open" }, { "source", "page" },
      { "items", json::array({ { { "key", "r1-Q1" }, { "qid", "Q1" }, { "title", "Color" }, { "question", "Which colour?" } } }) } } }) } };
  if (!tile.empty()) s["deck_tile"] = tile;
  return s;
}
const json* askEntry(const json& meta, const std::string& sid) { for (const json& s : meta["asks"]) if (s["sessionId"] == sid) return &s; return nullptr; }
void testAgentAsks() {
  Rig r; r.opt.allowClaude = true; r.opt.askStateDir = ASKS();
  r.env.env.emplace_back("CLAUDE_DECK_GROK", P("C:\\fake\\grok.exe")); r.files.put(P("C:\\fake\\grok.exe"), "MZ");
  r.env.env.emplace_back("CLAUDE_DECK_CODEX", P("C:\\fake\\codex.exe")); r.files.put(P("C:\\fake\\codex.exe"), "MZ");
  const ClientId w = r.boot();
  const std::string g1 = str(r.res(w, "newTile", json::array({ { { "kind", "grok" }, { "cwd", P("C:\\work\\proj") } } })));
  const PtySpawn sg = r.ptys.spawned.back();
  const std::string g2 = str(r.res(w, "newTile", json::array({ { { "kind", "grok" }, { "cwd", P("C:\\work\\proj") } } })));
  const std::string cx = str(r.res(w, "newTile", json::array({ { { "kind", "codex" }, { "cwd", P("C:\\work\\cx") } } })));
  const PtySpawn sc = r.ptys.spawned.back();
  const std::string D = P("C:\\work\\proj\\.flight-deck\\asks"), S = std::string(1, fake::sep());
  check("agent asks: a Grok and a Codex tile are told their own ask folder and their tile (CLAUDE_DECK_ASKS, CLAUDE_DECK_TILE)",
    hasEnv(sg.env, "CLAUDE_DECK_ASKS", D) && hasEnv(sg.env, "CLAUDE_DECK_TILE", g1) && hasEnv(sc.env, "CLAUDE_DECK_ASKS", P("C:\\work\\cx\\.flight-deck\\asks")) && hasEnv(sc.env, "CLAUDE_DECK_TILE", cx));
  r.advance(4500);
  check("agent asks: the deck makes nothing in a tile's folder", !r.files.isDir(D));
  // the skill's files: tile 1's page, tile 2's page (the same folder), one with no tile, one whose page is outside the folder
  r.files.put(D + S + AP1 + ".html", "<html>1</html>"); r.files.put(D + S + "s1.json", agentState(g1, "first", D + S + AP1 + ".html", AP1).dump());
  r.files.put(D + S + AP2 + ".html", "<html>2</html>"); r.files.put(D + S + "s2.json", agentState(g2, "second", D + S + AP2 + ".html", AP2).dump());
  r.files.put(D + S + AP3 + ".html", "<html>3</html>"); r.files.put(D + S + "s3.json", agentState("", "lost", D + S + AP3 + ".html", AP3).dump());
  r.files.put(P("C:\\elsewhere\\ask_q_aee0a04a_r2_1217-1413_c3d4.html"), "x");
  r.files.put(D + S + "s4.json", agentState(g1, "outside", D + S + ".." + S + ".." + S + ".." + S + "elsewhere" + S + "ask_q_aee0a04a_r2_1217-1413_c3d4.html", "ask_q_aee0a04a_r2_1217-1413_c3d4").dump());
  r.advance(4500);
  const json m = r.fresh();
  const json t1 = r.tile(g1), t2 = r.tile(g2);
  const json* e1 = askEntry(m, str(t1["grokSession"])); const json* e2 = askEntry(m, str(t2["grokSession"]));
  check("agent asks: a page is filed under the session of the tile its state names (its kind as the account)", e1 && (*e1)["name"] == "first" && (*e1)["account"] == "grok" && (*e1)["rounds"].size() == 1 && (*e1)["rounds"][0]["id"] == AP1, m["asks"].dump().substr(0, 600));
  check("agent asks: two tiles in one folder never get each other's pages", e2 && (*e2)["rounds"].size() == 1 && (*e2)["rounds"][0]["id"] == AP2);
  bool lost = false, outside = false;
  for (const json& s : m["asks"]) { if (str(s["name"]).find("no tile - lost") == 0 && s["ended"] == true) lost = true; for (const json& rd : s["rounds"]) if (str(rd["id"]).find("_r2_") != std::string::npos) outside = true; }
  check("agent asks: a page with no tile is nobody's: listed as such, ended, never given to a tile", lost);
  check("agent asks: a round whose page is out of the folder (\"..\") is left out", !outside);
  // Done: the answers beside the page, one line through the tile's own held prompt
  const json ans = { { "kind", "ask-page-answers" }, { "id", AP1 }, { "answered", 1 }, { "total", 1 }, { "later", 0 }, { "lines", { "Q1 (Color): Blue" } }, { "state", json::object() } };
  const json done = r.call(w, "askDone", json::array({ str(t1["grokSession"]), json::array({ { { "id", AP1 }, { "answers", ans } } }) }));
  check("agent asks: Done saves the answers beside the page, in the tile's folder", done["t"] == "ok" && r.files.has(D + S + AP1 + ".answers.json") && done["result"]["tileId"] == g1, done.dump().substr(0, 400));
  bool line = false; const json th = r.tile(g1)["held"]; if (th.is_array()) for (const json& h : th) if (str(h["text"]).find("your ask-page skill") != std::string::npos && str(h["text"]).find(AP1) != std::string::npos) line = true;
  check("agent asks: ...and one line for the tile, through its own held prompt: the page and how to read it", line, th.dump().substr(0, 400));
  // the tile closed: its folder is not read, its pages leave the feed
  r.call(w, "closeTile", json::array({ g1 }), 3000); r.call(w, "closeTile", json::array({ g2 }), 3000);
  r.advance(4500);
  { const json after = r.fresh(); check("agent asks: with no tile running there, the folder is not read (its pages leave the list)", !askEntry(after, str(t1["grokSession"]))); }
  r.deck->shutdown();
}

// ---- Grok's own skills (skills-grok, row 3.3): offered only where Grok is found and its folder is there; installed
// into <GROK_HOME or ~/.grok>/skills only by the button
void testGrokSkills() {
  auto rig = [](Rig& r, bool grok) {
    r.opt.allowClaude = true; r.opt.skillsRoot = P("C:\\pkg"); r.opt.skillsInstall = true;
    r.files.put(P("C:\\pkg\\skills-grok\\ask-page\\SKILL.md"), "---\nname: ask-page\n---\n");
    r.files.put(P("C:\\pkg\\skills-grok\\deck-triggers\\SKILL.md"), "---\nname: deck-triggers\n---\n");
    r.files.put(P("C:\\pkg\\skills\\shipped.json"), "{\"version\":4}");
    if (grok) { r.env.env.emplace_back("CLAUDE_DECK_GROK", P("C:\\fake\\grok.exe")); r.files.put(P("C:\\fake\\grok.exe"), "MZ"); r.files.dirs.insert(fake::norm(P("C:\\home\\.grok"))); }
  };
  { Rig r; rig(r, true); const ClientId w = r.boot();
    const json v = r.call(w, "deckSkills", json::array(), 500);
    bool line = false; for (const json& l : v["result"]["lines"]) if (str(l).rfind("Grok: 0 of 2 installed", 0) == 0) line = true;
    check("grok skills: Grok found - a line for its two skills, none installed by the deck's start", line && !r.files.isDir(P("C:\\home\\.grok\\skills")), v.dump().substr(0, 400));
    const json i = r.call(w, "installDeckSkills", json::array(), 500);
    check("grok skills: the button installs them into ~/.grok/skills", r.files.has(P("C:\\home\\.grok\\skills\\ask-page\\SKILL.md")) && r.files.has(P("C:\\home\\.grok\\skills\\deck-triggers\\SKILL.md")), i.dump().substr(0, 400));
    r.deck->shutdown(); }
  { Rig r; rig(r, false); const ClientId w = r.boot();
    const json v = r.call(w, "deckSkills", json::array(), 500);
    bool line = false; for (const json& l : v["result"]["lines"]) if (str(l).find("Grok") != std::string::npos) line = true;
    check("grok skills: no Grok on the computer - no line, nothing written", !line && !r.files.isDir(P("C:\\home\\.grok")), v.dump().substr(0, 300));
    r.deck->shutdown(); }
}

// the bounds of a project folder (anyone's): a state over 1 MB is not read, a folder past 200 names is not read further,
// and .flight-deck may not be a link
void testAgentAsksLimits() {
  auto run = [](const std::function<void(Rig&, const std::string&, const std::string&)>& fill) {
    Rig r; r.opt.allowClaude = true; r.opt.askStateDir = ASKS();
    r.env.env.emplace_back("CLAUDE_DECK_GROK", P("C:\\fake\\grok.exe")); r.files.put(P("C:\\fake\\grok.exe"), "MZ");
    const ClientId w = r.boot();
    const std::string g = str(r.res(w, "newTile", json::array({ { { "kind", "grok" }, { "cwd", P("C:\\work\\lim") } } })));
    fill(r, P("C:\\work\\lim\\.flight-deck\\asks"), g);
    r.advance(4500);
    const json m = r.fresh(), t = r.tile(g);
    const json* e = t.is_object() ? askEntry(m, str(t["grokSession"])) : nullptr;
    const bool shown = e && !(*e)["rounds"].empty();
    r.deck->shutdown();
    return shown;
  };
  const std::string S = std::string(1, fake::sep());
  auto page = [&](Rig& r, const std::string& D, const std::string& g, const std::string& file, size_t pad) {
    r.files.put(D + S + AP1 + ".html", "<html/>");
    json st = agentState(g, "q", D + S + AP1 + ".html", AP1); if (pad) st["pad"] = std::string(pad, 'x');
    r.files.put(D + S + file, st.dump());
  };
  check("agent asks limits: a plain state is read (the rig works)", run([&](Rig& r, const std::string& D, const std::string& g) { page(r, D, g, "s.json", 0); }));
  check("agent asks limits: a state over 1 MB is not read", !run([&](Rig& r, const std::string& D, const std::string& g) { page(r, D, g, "s.json", (1u << 20) + 10); }));
  check("agent asks limits: past 200 names the folder is not read further", !run([&](Rig& r, const std::string& D, const std::string& g) {
    for (int i = 0; i < 205; i++) { char n[32]; std::snprintf(n, sizeof n, "a%03d.txt", i); r.files.put(D + S + n, "x"); }
    page(r, D, g, "zz.json", 0); }));
  check("agent asks limits: .flight-deck as a link is refused", !run([&](Rig& r, const std::string& D, const std::string& g) {
    page(r, D, g, "s.json", 0); r.files.dead.insert(fake::norm(P("C:\\work\\lim\\.flight-deck"))); }));
}

}  // namespace

void testAnyAiScenarios(const std::string& root) {
  if (!want("deck")) return;
  scenario("any ai: codex skills", [&] { testCodexSkills(root); }); scenario("any ai: agent asks", testAgentAsks); scenario("any ai: agent asks limits", testAgentAsksLimits); scenario("any ai: grok skills", testGrokSkills);
  scenario("any ai: find", testFind); scenario("any ai: no claude", testNoClaude); scenario("any ai: claude user", testClaudeUser); scenario("any ai: seeded by the setup", testSeededByTheSetup); scenario("any ai: no phantom account", testNoPhantomAccount);
  scenario("any ai: claude elsewhere", testClaudeElsewhere); scenario("any ai: unknown kind", testUnknownKind);
  scenario("any ai: effort look", testEffortLook); scenario("any ai: agent model", testAgentModelPure); scenario("any ai: agent model (deck)", testAgentModelDeck);
  scenario("any ai: gemini bridge", testBridgePure); scenario("any ai: gemini bridge launch", testBridgeLaunch);
}
