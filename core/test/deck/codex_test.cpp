// core/test/deck/codex_test.cpp - core/deck/codex.cpp, the rules of a Codex tile (2026-12-16). There is no JavaScript
// twin yet (the tile is written for the native deck first), so these checks are written here and not replayed from a
// fixture: the launch line, the settings, which session file is a tile's, and what a session file says. The record
// shapes are the ones codex-cli 0.178.0 wrote on 2026-12-16. The deck around them is deck_scenarios.cpp "codex".
#include "t.hpp"
#include "fakes.hpp"
#include "../../deck/codex.hpp"
#include "../../deck/platform.hpp"
#include "../../deck/prompts.hpp"
#include "../../deck/util.hpp"
#include "../../session/jsutil.hpp"

void testCodex(const std::string& fixtures);

namespace {
using namespace deck::core;
using fake::P;

const char* const ID_A = "01a280aa-56ef-7611-a979-192c5aa24d2e";
const char* const ID_B = "01a28089-bd59-77d0-9f53-4a4111370607";
const char* const ID_C = "01a2f000-0000-7000-8000-00000000000c";

std::string line(const json& o) { return o.dump() + "\n"; }
std::string metaLine(const std::string& id, const std::string& cwd) {
  // as Codex writes it: the ids first, then cwd, then a long `base_instructions`
  return "{\"timestamp\":\"2026-12-16T21:04:19.240Z\",\"ordinal\":0,\"type\":\"session_meta\",\"payload\":{\"account_scoped\":true,\"session_id\":\"" + id + "\",\"id\":\"" + id
    + "\",\"timestamp\":\"2026-12-16T21:02:56.000Z\",\"cwd\":" + json(cwd).dump() + ",\"originator\":\"codex-tui\",\"cli_version\":\"0.178.0\",\"base_instructions\":\"" + std::string(20000, 'x') + "\"}}\n";
}
json ev(const std::string& ts, const json& payload) { return { { "timestamp", ts }, { "type", "event_msg" }, { "payload", payload } }; }
std::string rollout(const std::string& dir, const std::string& day, const std::string& id) { return dir + P("\\2026\\12\\") + day + P("\\rollout-2026-12-") + day + "T16-02-56-" + id + ".jsonl"; }
bool hasArg(const std::vector<std::string>& a, const std::string& x) { return std::find(a.begin(), a.end(), x) != a.end(); }
std::string envOf(const EnvList& e, const std::string& k) { for (const auto& kv : e) if (kv.first == k) return kv.second; return "<none>"; }
}  // namespace

void testCodex(const std::string&) {
  if (!want("codex")) return;
  const bool win = !fake::posix();

  // ---- settings
  {
    const json d = codex::settingsOf(json());
    check("codex settings: the defaults (on, label cx, no folder, no profile, the secret names)", d["enabled"] == true && d["label"] == "cx" && d["cwd"] == "" && d["profile"] == ""
      && d["stripEnv"].size() == codex::secretEnv().size() && d["stripEnv"][0] == "SLACK_MCP_TOKEN", d.dump());
    const json s = codex::settingsOf({ { "enabled", false }, { "label", "  codex-label-long " }, { "cwd", "  D:\\x  " }, { "profile", " vine " }, { "stripEnv", "A_B, c9  9bad , A_B\nD" }, { "junk", 1 } });
    check("codex settings: every field cleaned (label 8 characters, folder and profile trimmed, names split, bad and repeated ones dropped, unknown keys gone)",
      s["enabled"] == false && s["label"] == "codex-la" && s["cwd"] == "D:\\x" && s["profile"] == "vine" && s["stripEnv"] == json::array({ "A_B", "c9", "D" }) && !s.contains("junk"), s.dump());
    check("codex settings: a profile is a file name's worth of characters, anything else is none", codex::settingsOf({ { "profile", "..\\evil" } })["profile"] == "" && codex::settingsOf({ { "profile", "a b" } })["profile"] == ""
      && codex::settingsOf({ { "profile", "-p" } })["profile"] == "" && codex::settingsOf({ { "profile", "vine_2.test-1" } })["profile"] == "vine_2.test-1");
    check("codex settings: an empty strip list stays empty (the user's own choice)", codex::settingsOf({ { "stripEnv", json::array() } })["stripEnv"].empty());
  }
  // ---- the start folder
  {
    fake::MemFiles f;
    const std::string home = P("C:\\home");
    check("codex folder: no ~/codex and none set = home", codex::startFolder(json(), home, f) == home);
    f.dirs.insert(fake::norm(P("C:\\home\\codex")));
    check("codex folder: ~/codex when it exists", codex::startFolder(json(), home, f) == P("C:\\home\\codex"));
    f.dirs.insert(fake::norm(P("D:\\work")));
    check("codex folder: Settings' folder when it exists", codex::startFolder({ { "cwd", P("D:\\work") } }, home, f) == P("D:\\work"));
    check("codex folder: Settings' folder that does not exist = ~/codex", codex::startFolder({ { "cwd", P("D:\\gone") } }, home, f) == P("C:\\home\\codex"));
  }
  // ---- where Codex keeps its sessions
  {
    fake::Env e;
    check("codex home: ~/.codex, its sessions folder and its index beside it", codex::homeDir(e, P("C:\\home")) == P("C:\\home\\.codex") && codex::sessionsDir(e, P("C:\\home")) == P("C:\\home\\.codex\\sessions")
      && codex::indexFile(e, P("C:\\home")) == P("C:\\home\\.codex\\session_index.jsonl"), codex::indexFile(e, P("C:\\home")));
    e.env.emplace_back("CODEX_HOME", P("D:\\cx"));
    check("codex home: CODEX_HOME moves it", codex::sessionsDir(e, P("C:\\home")) == P("D:\\cx\\sessions"));
    e.env.emplace_back("CLAUDE_DECK_CODEX_SESSIONS", P("C:\\t\\sessions"));
    check("codex home: a test's sessions folder (CLAUDE_DECK_CODEX_SESSIONS), its index beside it", codex::sessionsDir(e, P("C:\\home")) == P("C:\\t\\sessions") && codex::indexFile(e, P("C:\\home")) == P("C:\\t\\session_index.jsonl"));
  }
  // ---- finding the program
  {
    fake::MemFiles f; fake::Env e;
    check("codex exe: none installed = \"\"", platform::codexExe(e, f).empty());
    check("codex exe: an override that does not exist = \"\" (no fallback)", platform::codexExe(e, f, P("C:\\nope\\codex.exe")).empty());
    f.put(P("C:\\fake\\codex.exe"), "MZ");
    check("codex exe: an override that exists is taken as it is", platform::codexExe(e, f, P("C:\\fake\\codex.exe")) == P("C:\\fake\\codex.exe"));
    if (win) {
      e.env.emplace_back("APPDATA", "C:\\Users\\u\\AppData\\Roaming");
      const std::string exe = "C:\\Users\\u\\AppData\\Roaming\\npm\\node_modules\\@openai\\codex\\node_modules\\@openai\\codex-win32-x64\\vendor\\x86_64-pc-windows-msvc\\bin\\codex.exe";
      check("codex exe (Windows): not there yet = \"\"", platform::codexExe(e, f).empty());
      f.put(exe, "MZ");
      check("codex exe (Windows): the npm install's own program, not its .cmd", platform::codexExe(e, f) == exe, platform::codexExe(e, f));
      check("codex package root: the npm package's folder, read off that path", codex::packageRoot(exe) == "C:\\Users\\u\\AppData\\Roaming\\npm\\node_modules\\@openai\\codex", codex::packageRoot(exe));
    } else {
      f.put("/home/.local/bin/codex", "x"); e.homeDir = "/home";
      check("codex exe (POSIX): ~/.local/bin/codex", platform::codexExe(e, f) == "/home/.local/bin/codex", platform::codexExe(e, f));
    }
    check("codex package root: another path has none", codex::packageRoot(P("C:\\fake\\codex.exe")).empty() && codex::packageRoot("/usr/local/lib/node_modules/@openai/codex/node_modules/@openai/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin/codex") == "/usr/local/lib/node_modules/@openai/codex");
  }
  // ---- the launch line
  {
    const EnvList env = { { "Path", "p" }, { "SLACK_MCP_TOKEN", "s" }, { "slack_mcp_token", "t" }, { "KEEP", "k" }, { "CODEX_MANAGED_BY_BUN", "1" } };
    const codex::Launch a = codex::launch(P("C:\\fake\\codex.exe"), "", env, json(), win, P("C:\\home\\codex"));
    check("codex launch: a new session = `codex --no-daemon -C <folder>`", a.file == P("C:\\fake\\codex.exe") && a.args == std::vector<std::string>{ "--no-daemon", "-C", P("C:\\home\\codex") }, json(a.args).dump());
    check("codex launch: the secret names are gone (in any case on Windows), the rest stays; no package variables for a program outside an npm package",
      envOf(a.env, "SLACK_MCP_TOKEN") == "<none>" && (win ? envOf(a.env, "slack_mcp_token") == "<none>" : envOf(a.env, "slack_mcp_token") == "t") && envOf(a.env, "KEEP") == "k"
      && envOf(a.env, "CODEX_MANAGED_PACKAGE_ROOT") == "<none>" && envOf(a.env, "CODEX_MANAGED_BY_BUN") == "1");
    const codex::Launch b = codex::launch(P("C:\\fake\\codex.exe"), ID_A, env, { { "profile", "vine" }, { "stripEnv", json::array() } }, win, P("C:\\home\\codex"));
    check("codex launch: a session resumed with a profile = `codex resume <id> --no-daemon -p vine -C <folder>`",
      b.args == std::vector<std::string>{ "resume", ID_A, "--no-daemon", "-p", "vine", "-C", P("C:\\home\\codex") }, json(b.args).dump());
    check("codex launch: an empty strip list removes nothing", envOf(b.env, "SLACK_MCP_TOKEN") == "s");
    const codex::Launch c = codex::launch(P("C:\\fake\\codex.exe"), "not-an-id; rm -rf", env, json(), win, "");
    check("codex launch: something that is no session id is never passed on, and no folder = no -C", c.args == std::vector<std::string>{ "--no-daemon" }, json(c.args).dump());
    bool bad = false; for (const codex::Launch* l : { &a, &b, &c }) for (const std::string& x : l->args) if (x.find("dangerously") != std::string::npos || x == "--approve-for-me" || x == "-s" || x == "--sandbox" || x == "-a") bad = true;
    check("codex launch: never a flag that lifts Codex's sandbox or its approvals", !bad);
    const std::string npm = "/usr/local/lib/node_modules/@openai/codex/node_modules/@openai/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin/codex";
    const codex::Launch d = codex::launch(npm, "", env, json(), false, "/w");
    check("codex launch: the npm install's program gets what its launcher sets (the package's folder, managed by npm, no other manager's mark)",
      envOf(d.env, "CODEX_MANAGED_PACKAGE_ROOT") == "/usr/local/lib/node_modules/@openai/codex" && envOf(d.env, "CODEX_MANAGED_BY_NPM") == "1" && envOf(d.env, "CODEX_MANAGED_BY_BUN") == "<none>");
  }
  // ---- ids and file names
  check("codex ids: a UUID, nothing else", codex::isSessionId(ID_A) && !codex::isSessionId("01a280aa") && !codex::isSessionId(std::string(ID_A) + "x") && !codex::isSessionId(""));
  check("codex file names: rollout-<time>-<id>.jsonl gives the id (lower case); other names give none",
    codex::rolloutId(std::string("rollout-2026-12-16T16-02-56-") + ID_A + ".jsonl") == ID_A && codex::rolloutId("rollout-2026-12-16T16-02-56-01A280AA-56EF-7611-A979-192C5AA24D2E.jsonl") == ID_A
    && codex::rolloutId(std::string(ID_A) + ".jsonl").empty() && codex::rolloutId("rollout-x.jsonl").empty() && codex::rolloutId(std::string("rollout-2026-12-16T16-02-56-") + ID_A + ".json").empty());
  check("codex folders: the same folder whatever its slashes, its last slash and (on Windows) its case", codex::sameFolder("C:\\work\\codex", "C:/work/codex/", win) == true
    && codex::sameFolder("C:\\Work\\Codex", "c:\\work\\codex", win) == win && !codex::sameFolder("C:\\a", "C:\\ab", win) && !codex::sameFolder("", "", win));

  // ---- which session file is a tile's
  {
    fake::MemFiles f;
    const std::string dir = P("C:\\cx\\sessions"), cwd = P("C:\\home\\codex");
    const std::string old = rollout(dir, "15", ID_B), mine = rollout(dir, "16", ID_A), other = rollout(dir, "16", ID_C);
    f.put(old, metaLine(ID_B, cwd), 1000); f.files[fake::norm(old)].birth = 1000;
    f.put(dir + P("\\2026\\12\\16\\notes.txt"), "x", 1);
    codex::FileTimes known = codex::listRollouts(dir, {}, f);
    check("codex files: the session files of the newest day folders, with when each was born; other files are not listed", known.size() == 1 && known.count(old) && known[old] == 1000, json(known).dump());
    check("codex files: their ids", codex::seenIds(known) == std::set<std::string>{ ID_B });
    check("codex files: a session's file is found by its id, in whichever day folder; an unknown id finds none", codex::findRollout(dir, ID_B, f) == old && codex::findRollout(dir, ID_A, f).empty() && codex::findRollout(dir, "x", f).empty());
    check("codex files: the folder a session runs in, read off the first line (22 KB long: only its start is read)", codex::rolloutCwd(old, f) == cwd && codex::rolloutCwd(P("C:\\nope"), f).empty(), codex::rolloutCwd(old, f));

    codex::ClaimTile t1; t1.id = "t1"; t1.cwd = cwd; t1.startedAt = 50000; t1.hasSeen = true; t1.seen = codex::seenIds(known);
    check("codex claim: nothing new = nothing claimed (the file that was there at its start is never its own)", codex::claimSessions({ t1 }, known, 60000, win, f).empty());
    // its first prompt: Codex makes the file now. First it is empty (the line is not written yet)
    f.put(mine, "", 61000); f.files[fake::norm(mine)].birth = 61000;
    codex::FileTimes now1 = codex::listRollouts(dir, known, f);
    check("codex claim: a file whose first line is not written yet waits", codex::claimSessions({ t1 }, now1, 61500, win, f).empty());
    f.put(mine, metaLine(ID_A, cwd), 61000); f.files[fake::norm(mine)].birth = 61000;
    f.put(other, metaLine(ID_C, P("C:\\elsewhere")), 61200); f.files[fake::norm(other)].birth = 61200;
    now1 = codex::listRollouts(dir, known, f);
    std::vector<codex::Claim> c = codex::claimSessions({ t1 }, now1, 63000, win, f);
    check("codex claim: the tile takes the session file born after its start in ITS folder; one in another folder is another program's", c.size() == 1 && c[0].id == "t1" && c[0].session == ID_A && c[0].file == mine, json(c.size()).dump());
    t1.session = ID_A;
    check("codex claim: a tile that holds a session claims no other, and a held session is never claimed twice", codex::claimSessions({ t1 }, now1, 64000, win, f).empty());
    // two tiles in one folder: the Enter decides
    codex::ClaimTile a; a.id = "a"; a.cwd = cwd; a.startedAt = 50000; a.hasSeen = true; a.seen = codex::seenIds(known);
    codex::ClaimTile b = a; b.id = "b"; b.startedAt = 52000;
    check("codex claim: two tiles in one folder and no Enter known = it waits", codex::claimSessions({ a, b }, now1, 63000, win, f).empty());
    b.enters = { 60500 }; a.enters = { 30000 };
    c = codex::claimSessions({ a, b }, now1, 63000, win, f);
    check("codex claim: two tiles in one folder = the one an Enter was typed into just before the file was born", c.size() == 1 && c[0].id == "b" && c[0].session == ID_A);
    a.enters.clear(); b.enters.clear();
    c = codex::claimSessions({ a, b }, now1, 61000 + codex::CLAIM_ANY_MS + 1, win, f);
    check("codex claim: ...and with no Enter after a minute, the one that started first", c.size() == 1 && c[0].id == "a");
    codex::ClaimTile late = a; late.id = "late"; late.startedAt = 70000;
    check("codex claim: a file born before a tile started is not that tile's", codex::claimSessions({ late }, now1, 80000, win, f).empty());
  }

  // ---- what a session file says
  {
    fake::MemFiles f;
    const std::string file = P("C:\\cx\\sessions\\2026\\12\\16\\rollout-2026-12-16T16-02-56-") + std::string(ID_A) + ".jsonl";
    std::string text = metaLine(ID_A, P("C:\\home\\codex"))
      + line(ev("2026-12-16T21:04:20.000Z", { { "type", "task_started" }, { "turn_id", "t1" } }))
      + line({ { "timestamp", "2026-12-16T21:04:20.100Z" }, { "type", "turn_context" }, { "payload", { { "model", "gpt-6.3-astra" }, { "effort", "high" }, { "cwd", "x" } } } })
      + line(ev("2026-12-16T21:04:20.200Z", { { "type", "item_completed" }, { "item", { { "type", "UserMessage" }, { "content", json::array({ { { "type", "text" }, { "text", "  Check the access\nand then more\n" } } }) } } } }));
    f.put(file, text + "{\"timestamp\":\"2026-12-16T21:04:21");      // (the last line is still being written)
    codex::View v = codex::rolloutView(file, nullptr, f);
    check("codex view: a turn began - busy, the title is the first prompt's first line, the model and effort of the turn",
      v.busy && !v.waiting && v.title == "Check the access" && v.hasPrompt && v.model == "gpt-6.3-astra" && v.effort == "high" && v.turnAt == deck::session::js::dateParse("2026-12-16T21:04:20.000Z") && v.lastText.empty(), v.title);
    check("codex view: a line still being written is not read yet (the offset stays at its start)", v.offset == text.size(), std::to_string(v.offset));
    const std::string more = line(ev("2026-12-16T21:04:25.000Z", { { "type", "token_count" }, { "info", json::object() }, { "rate_limits", { { "primary", { { "used_percent", 3.0 }, { "window_minutes", 300 }, { "resets_at", 1797470059 } } },
        { "secondary", { { "used_percent", 0.04 }, { "window_minutes", 10080 }, { "resets_at", 1798056859 } } }, { "plan_type", "plus" } } } }))
      + line(ev("2026-12-16T21:04:26.000Z", { { "type", "item_completed" }, { "item", { { "type", "AgentMessage" }, { "content", json::array({ { { "type", "Text" }, { "text", "Looking at it." } } }) }, { "phase", "commentary" } } } }))
      + line(ev("2026-12-16T21:04:27.000Z", { { "type", "exec_approval_request" }, { "call_id", "c1" } }));
    text += more; f.put(file, text);
    v = codex::rolloutView(file, &v, f);
    check("codex view: its limits as the bars take them (5 hours and the week, used in tenths, the reset times as ISO text), the plan",
      v.usage["session"]["used"] == 3.0 && v.usage["session"]["resetsAt"] == isoTime(1797470059000.0) && v.usage["week"]["used"] == 0.0 && v.usage["week"]["resetsAt"] == isoTime(1798056859000.0) && v.usage["plan"] == "plus", v.usage.dump());
    check("codex view: a question inside the turn - waiting; the newest answer text so far", v.busy && v.waiting && v.lastText == "Looking at it.", v.lastText);
    text += line({ { "timestamp", "2026-12-16T21:04:28.000Z" }, { "type", "response_item" }, { "payload", { { "type", "custom_tool_call_output" } } } })
      + line(ev("2026-12-16T21:04:40.000Z", { { "type", "task_complete" }, { "last_agent_message", "All requested access checks passed." }, { "duration_ms", 20000 } }))
      + "this line is not JSON\n";
    f.put(file, text);
    v = codex::rolloutView(file, &v, f);
    check("codex view: the turn ended - idle, its last answer, when it ended; a line that is not JSON is passed over",
      !v.busy && !v.waiting && v.lastText == "All requested access checks passed." && v.doneAt == deck::session::js::dateParse("2026-12-16T21:04:40.000Z") && v.offset == text.size() && v.title == "Check the access", v.lastText);
    const codex::View same = codex::rolloutView(file, &v, f);
    check("codex view: nothing new = nothing changes", same.offset == v.offset && same.lastText == v.lastText && same.busy == v.busy);
    text += line(ev("2026-12-16T21:10:00.000Z", { { "type", "task_started" } })) + line(ev("2026-12-16T21:10:05.000Z", { { "type", "context_compacted" } })) + line(ev("2026-12-16T21:10:09.000Z", { { "type", "turn_aborted" }, { "reason", "interrupted" } }));
    f.put(file, text);
    v = codex::rolloutView(file, &v, f);
    check("codex view: a turn that was interrupted ends too; a compaction's time is kept; the answer before it stays",
      !v.busy && v.compactedAt == deck::session::js::dateParse("2026-12-16T21:10:05.000Z") && v.lastText == "All requested access checks passed.");
    // the newest prompt's kind, for Pause / Resume (2026-12-16): a PAUSE, a RESUME, anything else - and when it was sent
    { codex::View k = v;
      const bool first = k.promptKind == "other" && k.promptAt == deck::session::js::dateParse("2026-12-16T21:04:20.200Z");
      auto user = [&](const char* at, const char* said) { codex::applyLine(k, ev(at, { { "type", "item_completed" }, { "item", { { "type", "UserMessage" }, { "content", json::array({ { { "type", "text" }, { "text", said } } }) } } } }).dump()); };
      user("2026-12-16T21:20:00.000Z", "PAUSE: Flight Deck restart. Suspend the active goal now.");
      const bool pause = k.promptKind == "pause" && k.promptAt == deck::session::js::dateParse("2026-12-16T21:20:00.000Z");
      user("2026-12-16T21:30:00.000Z", "RESUME: Flight Deck restart completed.");
      const bool resume = k.promptKind == "resume";
      user("2026-12-16T21:40:00.000Z", "Now pause the render and resume later");
      check("codex view: the newest prompt's kind - a PAUSE: prompt, a RESUME: prompt, any other - and its time; the title stays the first prompt's",
        first && pause && resume && k.promptKind == "other" && k.promptAt == deck::session::js::dateParse("2026-12-16T21:40:00.000Z") && k.title == "Check the access", k.promptKind); }
    check("codex view: a file that is not there changes nothing", codex::rolloutView(P("C:\\nope.jsonl"), nullptr, f).offset == 0 && !codex::rolloutView(P("C:\\nope.jsonl"), nullptr, f).started);
    // a long session resumed: only its end is read at first
    const std::string big = P("C:\\cx\\sessions\\2026\\12\\16\\rollout-2026-12-16T10-00-00-") + std::string(ID_B) + ".jsonl";
    std::string bt = metaLine(ID_B, "x");
    const std::string pad = line({ { "timestamp", "2026-12-16T10:00:01.000Z" }, { "type", "response_item" }, { "payload", { { "type", "message" }, { "pad", std::string(100000, 'p') } } } });
    while (bt.size() < codex::FIRST_READ_MAX + 500000) bt += pad;
    bt += line(ev("2026-12-16T12:00:00.000Z", { { "type", "task_started" } }));
    f.put(big, bt);
    const codex::View bv = codex::rolloutView(big, nullptr, f);
    check("codex view: a long file - only its last 4 MB is read at first (from a line's start), and its end is right", bv.busy && bv.offset == bt.size() && bv.title.empty(), std::to_string(bv.offset));
  }
  // ---- the limits' shape, the thread name, the screen, the turn
  check("codex usage: no limits = null; one window alone still shows", codex::usageOf(json(), 1).is_null() && codex::usageOf(json::object(), 1).is_null()
    && codex::usageOf({ { "primary", { { "used_percent", 150 } } } }, 7) == json({ { "session", { { "used", 100.0 }, { "resetsAt", nullptr } } }, { "week", nullptr }, { "plan", nullptr }, { "at", 7.0 } }), codex::usageOf({ { "primary", { { "used_percent", 150 } } } }, 7).dump());
  {
    const std::string idx = line({ { "id", ID_B }, { "thread_name", "Continue E1M8 composition test" }, { "updated_at", "x" } }) + line({ { "id", ID_A }, { "thread_name", "Check workspace access" } })
      + "garbage " + ID_A + "\n" + line({ { "id", ID_A }, { "thread_name", "Renamed by /rename\nsecond line" } });
    check("codex name: the session's own name is the last line for its id in Codex's index (one line of it); none for an id that is not there",
      codex::threadName(idx, ID_A) == "Renamed by /rename" && codex::threadName(idx, ID_B) == "Continue E1M8 composition test" && codex::threadName(idx, ID_C).empty() && codex::threadName("", ID_A).empty(), codex::threadName(idx, ID_A));
  }
  check("codex screen: its setup screen is up (input disabled) until its composer is drawn after it", codex::setupVisible("x\r\n  Input disabled until setup completes.\r\n") && codex::setupVisible("Set up the Codex agent sandbox to protect your files")
    && !codex::setupVisible("Input disabled until setup completes.\x1b[2J\x1b[H> Ask Codex to do anything\r\n 100% context left") && !codex::setupVisible("Ask Codex to do anything") && !codex::setupVisible(""));
  {
    codex::View v; v.busy = true; v.turnAt = 10000;
    check("codex turn: off without a process; its setup screen; starting for its first seconds; idle when up and never prompted",
      codex::turnOf(false, 0, 99999, nullptr, false) == "off" && codex::turnOf(true, 9000, 9500, nullptr, true) == "setup" && codex::turnOf(true, 9000, 9500, nullptr, false) == "starting" && codex::turnOf(true, 9000, 9000 + codex::UP_MS, nullptr, false) == "idle");
    check("codex turn: busy while a turn of THIS process runs; waiting on a question inside it", codex::turnOf(true, 9000, 20000, &v, false) == "busy" && [&] { v.waiting = true; return codex::turnOf(true, 9000, 20000, &v, false) == "waiting"; }());
    check("codex turn: a turn the last process left unfinished is over (a restart after a crash is not busy for ever)", codex::turnOf(true, 50000, 60000, &v, false) == "idle");
  }
  // ---- waiting for its person, and what it left running (the lines as Codex 0.178.0 wrote them, 2026-12-16)
  {
    const std::string bell = "\x07", req = "\x1b]0;[ ! ] Action Required | Check workspace access | codex" + bell, dot = "\x1b]0;[ . ] Action Required | Check workspace access | codex" + bell, plain = "\x1b]0;Check workspace access | codex" + bell;
    check("codex approval: its window title says so, in both states of its blink; the newest whole title counts; another title, or none, does not",
      codex::actionRequired(req) == 1 && codex::actionRequired("x" + dot + "y") == 1 && codex::actionRequired(plain + req) == 1 && codex::actionRequired(req + plain) == 0 && codex::actionRequired("\x1b]2;[ ! ] Action Required\x1b\\") == 1
      && codex::actionRequired("Action Required") == -1 && codex::actionRequired("") == -1 && codex::actionRequired("\x1b]0;[ ! ] Action Requi") == -1 && codex::actionRequired(plain + "\x1b]0;[ ! ] Action") == 0 && codex::actionRequired("\x1b]8;;http://x" + bell) == -1
      && codex::actionRequired("\x1b]0;I read \"[ ! ] Action Required\"" + bell) == 0);
    check("codex title: without that start and without the working mark", codex::plainTitle("[ ! ] Action Required | Check workspace access | codex") == "Check workspace access | codex" && codex::plainTitle("\xE2\xA0\xB8 Start Flight Deck test | codex") == "Start Flight Deck test | codex"
      && codex::plainTitle("[ . ] Action Required").empty() && codex::plainTitle("[a] plan") == "[a] plan" && codex::plainTitle("codex") == "codex");
    auto line = [](const std::string& ts, const std::string& type, const json& p) { return json{ { "timestamp", "2026-12-16T" + ts + "Z" }, { "type", type }, { "payload", p } }.dump(); };
    const double start = deck::session::js::dateParse("2026-12-16T22:00:00.000Z");
    codex::View v;
    codex::applyLine(v, line("22:16:50.000", "event_msg", { { "type", "task_started" } }));
    codex::applyLine(v, line("22:16:56.000", "response_item", { { "type", "function_call" }, { "name", "request_user_input_async" }, { "call_id", "c1" }, { "arguments", "{\"questions\":[{\"title\":\"If the Deck restarts without a pause file, what then?\",\"options\":[\"a\",\"b\"]}]}" } }));
    codex::applyLine(v, line("22:16:56.100", "response_item", { { "type", "function_call_output" }, { "call_id", "c1" }, { "output", "{\"accepted\":true}" } }));
    check("codex question: asked while it works on - the turn stays busy, the question is kept", v.asked && v.question == "If the Deck restarts without a pause file, what then?" && codex::turnOf(true, start, start + 3600e3, &v, false) == "busy" && codex::shownTurn("busy", &v) == "busy");
    codex::applyLine(v, line("22:17:44.000", "event_msg", { { "type", "task_complete" }, { "last_agent_message", "Reviewed." } }));
    check("codex question: the turn over, the question still open = waiting, as shown; what may be typed goes by idle", v.asked && codex::turnOf(true, start, start + 3600e3, &v, false) == "idle" && codex::shownTurn("idle", &v) == "waiting");
    auto said = [&](const std::string& ts, const std::string& t) { codex::applyLine(v, line(ts, "event_msg", { { "type", "item_completed" }, { "item", { { "type", "UserMessage" }, { "content", json::array({ { { "type", "text" }, { "text", t } } }) } } } })); };
    { said("22:17:50.000", prompts::builtin("codex.prep.continue")); said("22:17:51.000", prompts::builtin("codex.carry-on")); said("22:17:52.000", prompts::builtin("codex.end")); }
    said("22:18:00.000", "PAUSE: Flight Deck restart."); said("22:18:10.000", "RESUME: Flight Deck restart completed.");
    check("codex question: the deck's own prompts are no answer to it - PAUSE, RESUME, Prepare for compaction, the carry-on, End session: it outlives a restart", v.asked);
    said("22:18:51.000", "continue clearly active work"); check("codex question: the person's next prompt is", !v.asked && v.question.empty() && codex::shownTurn("idle", &v) == "idle");
    codex::applyLine(v, line("22:19:00.000", "event_msg", { { "type", "task_started" } }));
    codex::applyLine(v, line("22:19:01.000", "response_item", { { "type", "function_call" }, { "name", "request_user_input" }, { "call_id", "c2" }, { "arguments", "{}" } }));
    codex::applyLine(v, line("22:19:01.100", "response_item", { { "type", "reasoning" } }));
    const bool stands = codex::turnOf(true, start, start + 3600e3, &v, false) == "waiting";
    codex::applyLine(v, line("22:19:30.000", "response_item", { { "type", "function_call_output" }, { "call_id", "c2" }, { "output", "{}" } }));
    check("codex question: one the turn stands still on is waiting until its answer comes, not until the next record", stands && codex::turnOf(true, start, start + 3600e3, &v, false) == "busy");
    check("codex approval: the prompt on the screen is waiting, whatever the file says; not its setup screen, not without a process", codex::turnOf(true, start, start + 3600e3, &v, false, true) == "waiting" && codex::turnOf(true, start, start + 3600e3, &v, true, true) == "setup" && codex::turnOf(false, start, start + 3600e3, &v, false, true) == "off");

    codex::View j;
    auto parts = [](const std::string& inner) { return json::array({ { { "type", "input_text" }, { "text", "Script completed\nWall time 10.2 seconds\nOutput:\n" } }, { { "type", "input_text" }, { "text", inner } } }); };
    auto out = [&](const std::string& ts, const std::string& type, const std::string& call, const json& o) { codex::applyLine(j, line(ts, "response_item", { { "type", type }, { "call_id", call }, { "output", o } })); };
    out("23:24:56.000", "custom_tool_call_output", "e1", parts("{\"chunk_id\":\"4c38f3\",\"wall_time_seconds\":10.0084215,\"session_id\":18562,\"original_token_count\":0,\"output\":\"\"}"));
    out("23:24:57.000", "custom_tool_call_output", "e2", parts("{\"chunk_id\":\"7f4a50\",\"wall_time_seconds\":0.1,\"exit_code\":0,\"output\":\"x\"}"));
    out("23:24:57.500", "custom_tool_call_output", "e3", parts("a file that says \"session_id\": 4 in its text"));
    codex::applyLine(j, line("23:24:58.000", "event_msg", { { "type", "task_complete" } }));
    check("codex jobs: a command that runs on is named by its session_id, after the turn too; one that ended, and a file that only says the word, are none", codex::jobsOf(&j, start) == std::vector<std::string>{ "18562" });
    check("codex jobs: a command of an earlier process is gone with it", codex::jobsOf(&j, start + 7200e3).empty() && codex::jobsOf(nullptr, 0).empty());
    codex::applyLine(j, line("23:25:31.000", "event_msg", { { "type", "item_completed" }, { "item", { { "type", "CommandExecution" }, { "process_id", "18562" }, { "status", "completed" }, { "exit_code", 0 } } } }));
    check("codex jobs: its CommandExecution record ends it", codex::jobsOf(&j, start).empty());
    out("23:26:00.000", "custom_tool_call_output", "e4", "Script running with cell ID 15\nWall time 31.0 seconds\nOutput:\n");
    const bool cell = codex::jobsOf(&j, start) == std::vector<std::string>{ "cell 15" };
    codex::applyLine(j, line("23:26:10.000", "response_item", { { "type", "function_call" }, { "name", "wait" }, { "call_id", "w1" }, { "arguments", "{\"cell_id\":\"15\",\"yield_time_ms\":10000}" } }));
    out("23:26:20.000", "function_call_output", "w1", "Script running with cell ID 15\nWall time 11.0 seconds\nOutput:\n");
    const bool still = codex::jobsOf(&j, start).size() == 1;
    codex::applyLine(j, line("23:26:30.000", "response_item", { { "type", "function_call" }, { "name", "wait" }, { "call_id", "w2" }, { "arguments", "{\"cell_id\":\"15\"}" } }));
    out("23:26:31.000", "function_call_output", "w2", parts("done"));
    { codex::View n; const json o = { { "type", "custom_tool_call_output" }, { "call_id", "x" }, { "output", "Script running with cell ID 3\nWall time 31.0 seconds" } };
      codex::applyLine(n, line("22:00:00.000", "response_item", o)); codex::applyLine(n, line("23:30:00.000", "response_item", o));
      check("codex jobs: a number a later process uses again counts from the later time", codex::jobsOf(&n, deck::session::js::dateParse("2026-12-16T23:00:00.000Z")).size() == 1); }
    check("codex jobs: a script that runs on counts until the wait that says it is done", cell && still && codex::jobsOf(&j, start).empty() && j.waitCells.empty());
  }
  // ---- its context: percent USED of the window the session reports, with Codex's own three levels
  {
    auto ctx = [](double tokens, double window) { codex::View v; codex::applyLine(v, json{ { "timestamp", "2026-12-16T22:00:00.000Z" }, { "type", "event_msg" }, { "payload", { { "type", "token_count" }, { "info", { { "last_token_usage", { { "total_tokens", tokens } } }, { "total_token_usage", { { "total_tokens", 99999999 } } }, { "model_context_window", window } } } } } }.dump()); return codex::contextOf(&v); };
    check("codex context: percent used of the session's own window, from its newest answer (never the sum of all)", ctx(161128, 258400)["used"] == 62.0 && ctx(28637, 258400)["used"] == 11.0 && ctx(161128, 258400)["window"] == 258400.0, ctx(161128, 258400).dump());
    check("codex context: 258k window - green below 70 %, yellow from 70 %, red above 85 %", ctx(180879, 258400)["level"] == "green" && ctx(180880, 258400)["level"] == "yellow" && ctx(219640, 258400)["level"] == "yellow" && ctx(219641, 258400)["level"] == "red", ctx(180880, 258400).dump());
    check("codex context: a 1M window - the token limits come first: yellow from 400k, red above 500k", ctx(399999, 1e6)["level"] == "green" && ctx(400000, 1e6)["level"] == "yellow" && ctx(500000, 1e6)["level"] == "yellow" && ctx(500001, 1e6)["level"] == "red" && ctx(400000, 1e6)["used"] == 40.0);
    codex::View v; check("codex context: unknown before its first answer, and after a compaction until the next one", codex::contextOf(&v).is_null() && codex::contextOf(nullptr).is_null() && [&] { v.ctxTokens = 5; v.ctxWindow = 10; codex::applyLine(v, "{\"timestamp\":\"2026-12-16T22:00:00.000Z\",\"type\":\"compacted\",\"payload\":{}}"); return codex::contextOf(&v).is_null(); }());
    check("codex context: a window that is missing or zero is unknown, never a division by it", ctx(5, 0).is_null());
  }
  // ---- its pause file's folder, and the answer to a checkpoint prompt (Prepare for compaction)
  check("codex pause folder: <start folder>/.flight-deck/pause", codex::pauseFolder(P("C:\\work\\repo")) == P("C:\\work\\repo\\.flight-deck\\pause"), codex::pauseFolder(P("C:\\work\\repo")));
  check("codex checkpoint line: the last line that is not blank is CHECKPOINT READY, the marks around it and the space aside; nothing else is",
    codex::checkpointReadyLine("CHECKPOINT READY") && codex::checkpointReadyLine("a\r\nb\r\nCHECKPOINT READY\r\n\r\n") && codex::checkpointReadyLine("```\nCHECKPOINT x\nCHECKPOINT READY\n```\n") && codex::checkpointReadyLine("> **`CHECKPOINT READY`**  ")
    && !codex::checkpointReadyLine("") && !codex::checkpointReadyLine("\n\n") && !codex::checkpointReadyLine("CHECKPOINT READY\nand more") && !codex::checkpointReadyLine("not CHECKPOINT READY") && !codex::checkpointReadyLine("CHECKPOINT READY now") && !codex::checkpointReadyLine("checkpoint ready") && !codex::checkpointReadyLine("CHECKPOINT BLOCKED"));
  {
    std::string why; codex::View v; v.hasPrompt = true; v.promptAt = 900; v.doneAt = 950; v.textAt = 950; v.lastText = "CHECKPOINT READY";
    using C = codex::Checkpoint;
    check("codex checkpoint: waiting while there is no session file, while the prompt is not in it (an older answer's line is not this one's), while its turn has not ended",
      codex::checkpointOf(nullptr, 1000, why) == C::Waiting && codex::checkpointOf(&v, 1000, why) == C::Waiting && [&] { v.promptAt = 1001; return codex::checkpointOf(&v, 1000, why) == C::Waiting; }() && why.empty(), why);
    v.doneAt = 1500;
    const bool none = codex::checkpointOf(&v, 1000, why) == C::NotReady && why == "its turn ended without an answer";
    v.textAt = 1500;
    check("codex checkpoint: the turn over - no answer of its own: not ready; the line: ready", none && codex::checkpointOf(&v, 1000, why) == C::Ready && why.empty(), why);
    v.lastText = "x\n**CHECKPOINT BLOCKED** - " + std::string(500, 'y');
    const bool blocked = codex::checkpointOf(&v, 1000, why) == C::NotReady && why == "the session answered \"CHECKPOINT BLOCKED - " + std::string(codex::BLOCKED_WHY_MAX - 21, 'y') + "\"";
    check("codex checkpoint: CHECKPOINT BLOCKED - not ready, with the session's own words (cut short)", blocked, why);
    v.lastText = "Saved."; v.busy = true; v.doneAt = 0;
    check("codex checkpoint: any other answer - not ready; a turn the last process left unfinished counts as over (asked only while the tile is idle)", codex::checkpointOf(&v, 1000, why) == C::NotReady && why == "its last answer does not end with the line CHECKPOINT READY", why);
  }
}
