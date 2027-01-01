// core/test/deck/accounts_scenarios.cpp - Codex and Grok accounts on the fakes (2026-12-17; core/deck/deck_accounts.cpp,
// docs/PROVIDERS.md "Codex and Grok accounts"): the first start after the update (what an earlier deck had becomes the
// first row, nobody loses a tile, a label, a model, a profile or a kept-out list), two accounts each (CODEX_HOME /
// GROK_HOME, the squares, the claim, Past and Elsewhere, Grok's fence per account). No real Codex or Grok runs.
#include "t.hpp"
#include "fakes.hpp"
#include "rig.hpp"
#include "../../deck/deck.hpp"
#include "../../deck/codex.hpp"
#include "../../deck/grok.hpp"
#include "../../deck/providers.hpp"
#include "../../deck/hash.hpp"
#include "../../session/jsutil.hpp"


namespace {
namespace js = deck::session::js;
using namespace deck::core;

const char* const CA = "01a280aa-56ef-7611-a979-192c5aa24d2e";   // a Codex session
const char* const CB = "01a280ab-56ef-7611-a979-192c5aa24d2f";
const char* const GA = "019b2f6e-1c4a-7d21-9e3b-5a1c2d3e4f51";   // a Grok session
std::string S() { return std::string(1, fake::sep()); }

// ---- Codex: the default account's sessions under CLAUDE_DECK_CODEX_SESSIONS (a test's folder), another under its own CODEX_HOME
std::string cxExe() { return P("C:\\fake\\codex.exe"); }
std::string cxDefault() { return P("C:\\cx\\sessions"); }
std::string cxWorkHome() { return P("C:\\accts\\cx-work"); }
std::string cxRollout(const std::string& sessions, const std::string& id) { return sessions + P("\\2026\\12\\16\\rollout-2026-12-16T16-02-56-") + id + ".jsonl"; }
std::string cxMetaLine(const std::string& id, const std::string& cwd) {
  return "{\"timestamp\":\"" + isoTime(0) + "\",\"type\":\"session_meta\",\"payload\":{\"id\":\"" + id + "\",\"cwd\":" + json(cwd).dump() + ",\"source\":\"cli\"}}\n";
}
void cxBorn(Rig& r, const std::string& sessions, const std::string& id, const std::string& cwd, double born) {
  const std::string f = cxRollout(sessions, id); r.files.put(f, cxMetaLine(id, cwd), born); r.files.files[fake::norm(f)].birth = born;
}
void cxInstall(Rig& r) {
  r.env.env.emplace_back("CLAUDE_DECK_CODEX", cxExe());
  r.env.env.emplace_back("CLAUDE_DECK_CODEX_SESSIONS", cxDefault());
  r.env.env.emplace_back("SLACK_MCP_TOKEN", "secret-x"); r.env.env.emplace_back("KEEP", "k");
  r.files.put(cxExe(), "MZ");
}
json cxTile(const std::string& id, const std::string& session, const json& more = json::object()) {
  json t = { { "id", id }, { "kind", "codex" }, { "account", nullptr }, { "sessionId", nullptr }, { "cwd", P("C:\\home\\codex") }, { "pinned", false }, { "group", nullptr },
    { "createdAt", 1 }, { "title", nullptr }, { "userTitle", nullptr }, { "codexSession", session.empty() ? json() : json(session) } };
  for (auto it = more.begin(); it != more.end(); ++it) t[it.key()] = it.value();
  return t;
}

// ---- Grok: the default account is ~/.grok, another its own GROK_HOME
std::string gkExe() { return P("C:\\fake\\grok.exe"); }
std::string gkDefault() { return P("C:\\home\\.grok"); }
std::string gkLabHome() { return P("C:\\accts\\gk-lab"); }
std::string gkCwd() { return P("C:\\home\\grok"); }
std::string gkDir(const std::string& gh, const std::string& id, const std::string& cwd = gkCwd()) { return gh + P("\\sessions\\") + grok::encodeCwd(cwd) + S() + id; }
void gkInstall(Rig& r) {
  r.env.env.emplace_back("CLAUDE_DECK_GROK", gkExe());
  r.files.put(gkExe(), "MZ");
}
void gkMake(Rig& r, const std::string& gh, const std::string& id, const std::string& title, const std::string& cwd = gkCwd()) {
  json s = { { "info", { { "id", id }, { "cwd", cwd } } }, { "session_summary", "" }, { "num_messages", title.empty() ? 0 : 2 }, { "current_model_id", "grok-4.5" } };
  if (!title.empty()) s["generated_title"] = title;
  r.files.put(gkDir(gh, id, cwd) + S() + "summary.json", s.dump(2));
  r.files.put(gkDir(gh, id, cwd) + S() + "events.jsonl", "");
  r.files.put(gkDir(gh, id, cwd) + S() + "updates.jsonl", "");
}
json gkTile(const std::string& id, const std::string& session, const json& more = json::object()) {
  json t = { { "id", id }, { "kind", "grok" }, { "account", nullptr }, { "sessionId", nullptr }, { "cwd", gkCwd() }, { "pinned", false }, { "group", nullptr }, { "createdAt", 1 },
    { "title", nullptr }, { "userTitle", nullptr }, { "grokSession", session.empty() ? json() : json(session) } };
  for (auto it = more.begin(); it != more.end(); ++it) t[it.key()] = it.value();
  return t;
}
const char* const BOTH_BLOCKS = "[claude_compat]\nimported = true\n\n[compat.claude]\nskills = false\nrules = false\nagents = false\nmcps = false\nhooks = false\nsessions = false\n";

json find(const json& rows, const std::string& key, const std::string& v) { if (rows.is_array()) for (const json& x : rows) if (x.is_object() && x.value(key, json()) == v) return x; return json(); }
std::string envOf(const EnvList& env, const std::string& k) { for (const auto& kv : env) if (kv.first == k) return kv.second; return std::string("<unset>"); }

template <class F> void scenario(const char* name, F f) {
  began(name);
  try { f(); } catch (const std::exception& e) { const std::string after = lastCheck; check(std::string(name) + ": ran to its end", false, std::string(e.what()) + " - after: " + after); }
}

// ---------------------------------------------------------------- the first start after the update, with old settings
void testFirstStart() {
  Rig r; r.opt.allowClaude = true; cxInstall(r); gkInstall(r);
  const std::string CWD = P("C:\\home\\codex");
  r.files.dirs.insert(fake::norm(CWD));
  cxBorn(r, cxDefault(), CA, CWD, 1000);
  r.files.put(gkDefault() + P("\\config.toml"), "[claude_compat]\nimported = true\n");
  gkMake(r, gkDefault(), GA, "Earlier work");
  // what a deck of release 40 kept: no account lists, each provider's own settings, tiles that name no account
  const json oldCodex = { { "enabled", true }, { "label", "mx" }, { "cwd", "" }, { "profile", "vine" }, { "stripEnv", json::array({ "SLACK_MCP_TOKEN", "MINE" }) } };
  const json oldGrok = { { "enabled", true }, { "label", "gq" }, { "cwd", "" }, { "model", "grok-4.5" }, { "stripEnv", json::array({ "SLACK_MCP_TOKEN" }) } };
  r.files.put(P("C:\\state\\settings.json"), json{ { "codex", oldCodex }, { "grok", oldGrok } }.dump());
  r.files.put(P("C:\\state\\tiles.json"), json{ { "tiles", json::array({ cxTile("c1", CA), gkTile("g1", GA) }) } }.dump());
  const ClientId w = r.boot();
  r.advance(6000);
  // (in memory first, as Gemini's first row: the file takes them at the next save of any setting - the ids are the
  // providers' own, so they are the same at every start until then)
  check("first start: nothing is written at the start itself (settings.json as an earlier deck left it)", !r.files.getJson(P("C:\\state\\settings.json")).contains("codexAccounts"));
  { const json g = r.res(w, "getSettings");
    check("first start: ...but the rows are there at once (Settings, the squares)", g["codexAccounts"] == json::array({ { { "id", "codex" }, { "label", "mx" }, { "home", "" } } }) && find(g["allAccountRows"], "provider", "grok")["id"] == "grok", g.value("codexAccounts", json()).dump()); }
  r.res(w, "saveSettings", json::array({ { { "stepEscape", true } } }));
  const json st = r.files.getJson(P("C:\\state\\settings.json"));
  check("first start: the one Codex account of before is the first row - the provider's id, its square's label, its default folder",
    st["codexAccounts"] == json::array({ { { "id", "codex" }, { "label", "mx" }, { "home", "" } } }), st.value("codexAccounts", json()).dump());
  check("first start: ...and Grok's", st["grokAccounts"] == json::array({ { { "id", "grok" }, { "label", "gq" }, { "home", "" } } }), st.value("grokAccounts", json()).dump());
  check("first start: nobody loses a label, a model, a profile or a kept-out list: settings.codex and settings.grok are as an earlier deck wrote them (it still reads them)",
    st["codex"] == oldCodex && st["grok"] == oldGrok, st["codex"].dump() + " " + st["grok"].dump());
  check("first start: said once in the log, per provider", r.log.count("Codex: the account every earlier deck used is the account row \"codex\" now (label mx") == 1 && r.log.count("Grok: the account every earlier deck used is the account row \"grok\" now (label gq") == 1, r.log.all().substr(0, 600));
  check("first start: nobody loses a tile - both come back, on the same folders, with the same flags", r.ptys.spawned.size() == 2
    && r.ptys.spawned[0].args == std::vector<std::string>({ "resume", CA, "--no-daemon", "-p", "vine", "-C", CWD }) && envOf(r.ptys.spawned[0].env, "CODEX_HOME") == "<unset>" && envOf(r.ptys.spawned[1].env, "GROK_HOME") == "<unset>"
    && noEnv(r.ptys.spawned[0].env, "MINE"), r.ptys.spawned.empty() ? std::string("none") : js::toString(json(r.ptys.spawned[0].args)));
  { const json tf = r.tilesFile()["tiles"];
    check("first start: the tiles name their account from now on (tiles.json codexAccount / grokAccount and the folder, \"\" = the default)",
      find(tf, "id", "c1")["codexAccount"] == "codex" && find(tf, "id", "c1")["codexHome"] == "" && find(tf, "id", "g1")["grokAccount"] == "grok" && find(tf, "id", "g1")["codexSession"] == json() && find(tf, "id", "c1")["codexSession"] == CA, tf.dump().substr(0, 700)); }
  const json m = r.fresh();
  check("first start: the squares - one per account, the Codex one with its label, after the Claude accounts", find(m["allAccounts"], "provider", "codex")["id"] == "codex" && find(m["allAccounts"], "provider", "codex")["label"] == "mx"
    && find(m["allAccounts"], "provider", "grok")["label"] == "gq" && m["codexAccounts"] == json::array({ { { "id", "codex" }, { "label", "mx" } } }) && m["codexOption"] == true && m["codexLabel"] == "mx", m["allAccounts"].dump());
  check("first start: each tile's meta names its account", r.tile("c1")["codexAccount"] == "codex" && r.tile("g1")["grokAccount"] == "grok");
  // a later start reads the same rows (nothing is made twice), and a deck of an earlier build that runs in between saves its
  // own settings.codex without the rows: they are beside it, untouched
  json later = st; later["codex"]["label"] = "mx";   // (what that deck writes back: its settingsOf of settings.codex)
  { Rig b; b.opt.allowClaude = true; cxInstall(b); gkInstall(b); b.files.files = r.files.files; b.files.dirs = r.files.dirs; b.clock.t = r.clock.t + 60000;
    b.files.put(P("C:\\state\\settings.json"), later.dump());
    b.boot(); b.advance(6000);
    const json st2 = b.files.getJson(P("C:\\state\\settings.json"));
    check("first start: a later start finds the rows as they are (saved once) and says nothing", st2["codexAccounts"] == st["codexAccounts"] && b.log.count("the account every earlier deck used") == 0 && b.ptys.spawned.size() == 2, st2.value("codexAccounts", json()).dump());
    b.deck->shutdown(); }
  r.deck->shutdown();
}

// ---------------------------------------------------------------- two accounts each
void testTwoAccounts() {
  Rig r; r.opt.allowClaude = true; cxInstall(r); gkInstall(r);
  const std::string CWD = P("C:\\home\\codex");
  r.files.dirs.insert(fake::norm(CWD)); r.files.dirs.insert(fake::norm(cxWorkHome())); r.files.dirs.insert(fake::norm(gkLabHome()));
  r.files.put(gkDefault() + P("\\config.toml"), "[claude_compat]\nimported = true\n");
  r.files.put(P("C:\\state\\settings.json"), json{
    { "codexAccounts", json::array({ { { "id", "codex" }, { "label", "cx" }, { "home", "" } }, { { "id", "work" }, { "label", "cw" }, { "home", cxWorkHome() } } }) },
    { "grokAccounts", json::array({ { { "id", "grok" }, { "label", "gk" }, { "home", "" } }, { { "id", "lab" }, { "label", "gl" }, { "home", gkLabHome() } } }) },
    { "accountOrder", json::array({ "codex:work", "grok:lab" }) } }.dump());
  const ClientId w = r.boot();
  json m = r.fresh();
  { std::vector<std::string> sq; for (const json& a : m["allAccounts"]) sq.push_back(str(a["provider"]) + ":" + str(a["id"]));
    check("two each: a square per account, in the user's order (Settings > Accounts' arrows), the rest after them",
      sq.size() >= 6 && sq[0] == "codex:work" && sq[1] == "grok:lab" && std::find(sq.begin(), sq.end(), "codex:codex") != sq.end() && std::find(sq.begin(), sq.end(), "grok:grok") != sq.end()
      && find(m["allAccounts"], "id", "work")["title"] == "New Codex session in cw", m["allAccounts"].dump()); }
  { const json s = r.res(w, "getSettings");
    const json rows = s["allAccountRows"];
    check("two each: Settings > Accounts has a row per Codex and Grok account - its folder, its label, no command, removable",
      find(rows, "id", "work")["provider"] == "codex" && find(rows, "id", "work")["dir"] == cxWorkHome() && find(rows, "id", "work")["command"] == "" && find(rows, "id", "lab")["provider"] == "grok"
      && find(rows, "id", "lab")["fixed"] == false && s["codexAccounts"].size() == 2, rows.dump().substr(0, 800)); }

  // ---- a Codex tile on each account: its own CODEX_HOME, its own sessions folder
  const std::string c1 = str(r.res(w, "newTile", json::array({ { { "kind", "codex" }, { "codexAccount", "work" } } })));
  const PtySpawn s1 = r.ptys.spawned.back();
  check("two each: a Codex tile of the second account runs with CODEX_HOME = its folder", envOf(s1.env, "CODEX_HOME") == cxWorkHome() && r.tile(c1)["codexAccount"] == "work", envOf(s1.env, "CODEX_HOME"));
  const std::string c0 = str(r.res(w, "newTile", json::array({ { { "kind", "codex" } } })));
  const PtySpawn s0 = r.ptys.spawned.back();
  check("two each: a request that names none (a view of an earlier build) means the account in Codex's default folder - CODEX_HOME left as the deck has it",
    envOf(s0.env, "CODEX_HOME") == "<unset>" && r.tile(c0)["codexAccount"] == "codex", envOf(s0.env, "CODEX_HOME"));
  // each tile takes the session born in ITS account's folder, though both run in one folder and start together
  const double born = r.clock.t + 500;
  r.advance(1000);
  cxBorn(r, cxWorkHome() + P("\\sessions"), CA, CWD, born);
  r.advance(2500);
  check("two each: the session file in the work account's folder is the work tile's, never the other's", r.tile(c1)["codexSession"] == CA && r.tile(c0)["codexSession"].is_null(), r.tile(c1).dump().substr(0, 300));
  cxBorn(r, cxDefault(), CB, CWD, r.clock.t);
  r.advance(2500);
  check("two each: ...and the default account's file is the other tile's", r.tile(c0)["codexSession"] == CB);
  // ---- Past: per account, each row naming it
  r.files.put(cxRollout(cxWorkHome() + P("\\sessions"), "01a280ac-56ef-7611-a979-192c5aa24d30"), cxMetaLine("01a280ac-56ef-7611-a979-192c5aa24d30", CWD), 500);
  r.files.put(cxRollout(cxDefault(), "01a280ad-56ef-7611-a979-192c5aa24d31"), cxMetaLine("01a280ad-56ef-7611-a979-192c5aa24d31", CWD), 500);
  { const json past = r.res(w, "pastSessions");
    const json a = find(past, "sessionId", "01a280ac-56ef-7611-a979-192c5aa24d30"), b = find(past, "sessionId", "01a280ad-56ef-7611-a979-192c5aa24d31");
    check("two each: Past lists each Codex account's sessions, each row with its account and label", a["account"] == "work" && a["label"] == "cw" && b["account"] == "codex" && b["label"] == "cx", past.dump().substr(0, 600));
    // opening one resumes it on ITS account
    const std::string id = str(r.res(w, "newTile", json::array({ { { "kind", "codex" }, { "account", "work" }, { "sessionId", "01a280ac-56ef-7611-a979-192c5aa24d30" }, { "cwd", CWD } } })));
    check("two each: a Past row opens on the account it is kept under", envOf(r.ptys.spawned.back().env, "CODEX_HOME") == cxWorkHome() && r.tile(id)["codexAccount"] == "work"); }

  // ---- Grok: the lab account's fence reads ITS config.toml, and wants both blocks
  r.files.put(P("C:\\home\\.claude\\settings.json"), "{\"permissions\":{\"allow\":[\"Bash(*)\"]}}");
  r.files.put(gkLabHome() + P("\\config.toml"), "[claude_compat]\nimported = true\n");
  { const json e = r.call(w, "newTile", json::array({ { { "kind", "grok" }, { "grokAccount", "lab" } } }));
    const std::string why = str(e["error"]);
    check("two each: a Grok account of its own with only the one line is refused, and the words say what to add and where: [compat.claude] all false, in ITS config.toml",
      e["t"] == "err" && why.find(gkLabHome() + S() + "config.toml") != std::string::npos && why.find("[compat.claude]") != std::string::npos && why.find("sessions = false") != std::string::npos
      && why.find("[claude_compat]") == std::string::npos && !r.files.get(gkLabHome() + P("\\config.toml")).empty() && r.files.get(gkLabHome() + P("\\config.toml")).find("compat.claude") == std::string::npos, why); }
  r.files.remove(gkLabHome() + P("\\config.toml"));
  { const std::string why = str(r.call(w, "newTile", json::array({ { { "kind", "grok" }, { "grokAccount", "lab" } } }))["error"]);
    check("two each: ...with neither, both blocks are named", why.find("[claude_compat]") != std::string::npos && why.find("[compat.claude]") != std::string::npos && !r.files.has(gkLabHome() + P("\\config.toml")), why); }
  const size_t before = r.ptys.spawned.size();
  const std::string g0 = str(r.res(w, "newTile", json::array({ { { "kind", "grok" }, { "grokAccount", "grok" } } })));
  check("two each: the default Grok account keeps today's rule (the one line in ~/.grok/config.toml), and runs with GROK_HOME as the deck has it",
    !g0.empty() && r.ptys.spawned.size() == before + 1 && envOf(r.ptys.spawned.back().env, "GROK_HOME") == "<unset>");
  r.files.put(gkLabHome() + P("\\config.toml"), BOTH_BLOCKS);
  const std::string g1 = str(r.res(w, "newTile", json::array({ { { "kind", "grok" }, { "grokAccount", "lab" } } })));
  check("two each: with both blocks the lab account starts, GROK_HOME = its folder", !g1.empty() && envOf(r.ptys.spawned.back().env, "GROK_HOME") == gkLabHome() && r.tile(g1)["grokAccount"] == "lab");
  // its session's folder is looked for under ITS sessions, and its own active_sessions.json says its process has it open
  const std::string gsid = r.ptys.spawned.back().args[3];
  fake::Pty* gp = r.ptys.last();
  gkMake(r, gkLabHome(), gsid, "Lab work");
  r.files.put(gkLabHome() + P("\\active_sessions.json"), json::array({ { { "session_id", gsid }, { "pid", gp->pid() }, { "cwd", gkCwd() }, { "opened_at", isoTime(r.clock.t) } } }).dump());
  r.advance(4100);
  check("two each: the lab tile reads its session from the lab folder (title), and is open (its own active_sessions.json)", r.tile(g1)["title"] == "Lab work" && r.tile(g1)["grokState"] == "idle", r.tile(g1).dump().substr(0, 400));
  // Elsewhere: a grok outside the deck that has a lab session open, listed under the lab account
  const std::string GX = "019b0000-0000-7000-8000-0000000000aa";
  gkMake(r, gkLabHome(), GX, "In a terminal");
  r.procs.snap = { { 905, 1, "grok.exe", "" } }; r.procs.alivePids.insert(905);
  r.files.put(gkLabHome() + P("\\active_sessions.json"), json::array({ { { "session_id", gsid }, { "pid", gp->pid() }, { "cwd", gkCwd() }, { "opened_at", isoTime(r.clock.t) } },
    { { "session_id", GX }, { "pid", 905 }, { "cwd", gkCwd() }, { "opened_at", isoTime(r.clock.t) } } }).dump());
  { const json out = r.res(w, "externalSessions");
    check("two each: Elsewhere finds what a grok outside the deck has open in the lab account, under that account", find(out, "sessionId", GX)["account"] == "lab" && find(out, "sessionId", GX)["label"] == "gl", out.dump().substr(0, 400)); }

  // ---- the rows saved from Settings: cleaned, the default row's label is the square an earlier deck draws
  r.res(w, "saveSettings", json::array({ { { "codexAccounts", json::array({ { { "id", "codex" }, { "label", "c0" }, { "home", "" } }, { { "id", "WORK" }, { "label", "x" }, { "home", "dup" } }, { { "id", "work" }, { "label", "cw" }, { "home", cxWorkHome() } } }) },
    { "accountOrder", json::array({ { { "provider", "grok" }, { "key", "lab" } }, { { "provider", "codex" }, { "key", "work" } } }) } } }));
  { const json st = r.files.getJson(P("C:\\state\\settings.json"));
    check("two each: saved rows are cleaned (one per id), the default row's label becomes settings.codex.label, the order names Codex and Grok rows by id",
      st["codexAccounts"].size() == 2 && st["codexAccounts"][1]["home"] == "dup" && st["codex"]["label"] == "c0" && st["accountOrder"] == json::array({ "grok:lab", "codex:work" }), st.dump().substr(0, 600)); }
  // ---- a row removed: its tile is kept, says so, and is never started on another account
  r.res(w, "saveSettings", json::array({ { { "codexAccounts", json::array({ { { "id", "codex" }, { "label", "cx" }, { "home", "" } } }) } } }));
  { const size_t n = r.ptys.spawned.size();
    const json e = r.call(w, "refreshTile", json::array({ c1, json::object() }), 8000);
    r.advance(3000);
    check("two each: a tile whose Codex account was removed is not started on another one: it says so (accountGone, the folder it ran in)",
      r.ptys.spawned.size() == n && r.tile(c1)["accountGone"]["id"] == "work" && r.tile(c1)["accountGone"]["where"] == cxWorkHome(), r.tile(c1).value("accountGone", json()).dump() + " " + e.dump()); }
  r.deck->shutdown();
  // ...and after a restart it stays, not started
  { Rig b; b.opt.allowClaude = true; cxInstall(b); gkInstall(b); b.files.files = r.files.files; b.files.dirs = r.files.dirs; b.clock.t = r.clock.t + 60000;
    b.boot(); b.advance(8000);
    bool none = true; for (const PtySpawn& p : b.ptys.spawned) if (envOf(p.env, "CODEX_HOME") == cxWorkHome()) none = false;
    const json bt = b.tile(c1);
    check("two each: restored, the tiles of a removed account are kept, not started, and say so", none && bt["exited"] == true && bt["accountGone"]["id"] == "work" && b.log.count("its Codex account \"work\" is not in Settings > Accounts: kept, not started") == 2,   // (its two tiles: this one, and the one opened from Past)
      std::string(none ? "" : "started; ") + "exited " + bt.value("exited", json()).dump() + " gone " + bt.value("accountGone", json()).dump() + " log " + [&] { std::string o; for (const auto& l : b.log.lines) if (l.find("is not in Settings") != std::string::npos) o += l + " | "; return o; }());
    b.deck->shutdown(); }
}

// ---------------------------------------------------------------- the account rules reach them (2.5)
void testRules() {
  Rig r; r.opt.allowClaude = true; cxInstall(r); gkInstall(r);
  const std::string CWD = P("C:\\home\\codex");
  r.files.dirs.insert(fake::norm(CWD)); r.files.dirs.insert(fake::norm(cxWorkHome())); r.files.dirs.insert(fake::norm(gkLabHome()));
  r.files.put(gkDefault() + P("\\config.toml"), "[claude_compat]\nimported = true\n");
  r.files.put(P("C:\\state\\settings.json"), json{
    { "codexAccounts", json::array({ { { "id", "codex" }, { "label", "cx" }, { "home", "" } }, { { "id", "work" }, { "label", "cw" }, { "home", cxWorkHome() } } }) },
    { "grokAccounts", json::array({ { { "id", "grok" }, { "label", "gk" }, { "home", "" } }, { { "id", "lab" }, { "label", "gl" }, { "home", gkLabHome() } } }) },
    { "accountRules", json::array({
      { { "kind", "variable" }, { "name", "KEEP" }, { "way", "hide" }, { "who", json::array({ "account:codex:work" }) }, { "note", "work only" } },
      { { "kind", "variable" }, { "name", "*_HOME*" }, { "way", "hide" }, { "who", json::array({ "provider:codex" }) } },
      { { "kind", "feature" }, { "name", "past" }, { "way", "hide" }, { "who", json::array({ "account:grok:lab" }) } },
      { { "kind", "feature" }, { "name", "usage" }, { "way", "hide" }, { "who", json::array({ "account:codex:work" }) } },
      { { "kind", "feature" }, { "name", "send" }, { "way", "hide" }, { "who", json::array({ "provider:grok" }) } } }) } }.dump());
  r.env.env.emplace_back("CODEX_HOME_X", "x");
  const ClientId w = r.boot();
  const std::string c1 = str(r.res(w, "newTile", json::array({ { { "kind", "codex" }, { "codexAccount", "work" } } })));
  const PtySpawn s1 = r.ptys.spawned.back();
  const std::string c0 = str(r.res(w, "newTile", json::array({ { { "kind", "codex" }, { "codexAccount", "codex" } } })));
  const PtySpawn s0 = r.ptys.spawned.back();
  check("rules: a variable hidden from one Codex account (account:codex:work) is not in its sessions, and is in the other's", noEnv(s1.env, "KEEP") && hasEnv(s0.env, "KEEP", "k"));
  check("rules: a pattern over the provider (provider:codex, *_HOME*) takes what it names, never CODEX_HOME (the account's folder)", noEnv(s1.env, "CODEX_HOME_X") && noEnv(s0.env, "CODEX_HOME_X") && envOf(s1.env, "CODEX_HOME") == cxWorkHome());
  // usage: hidden from the work account - not shown on its tile, the other's still is
  for (const std::pair<std::string, std::string>& f : { std::make_pair(cxWorkHome() + P("\\sessions"), std::string(CA)), std::make_pair(cxDefault(), std::string(CB)) }) {
    const double born = r.clock.t + 300; r.advance(500);
    r.files.put(cxRollout(f.first, f.second), cxMetaLine(f.second, CWD) + json{ { "timestamp", isoTime(r.clock.t) }, { "type", "event_msg" }, { "payload", { { "type", "token_count" },
      { "rate_limits", { { "primary", { { "used_percent", 3.0 }, { "resets_at", 1800470059 } } }, { "secondary", { { "used_percent", 12.5 }, { "resets_at", 1801056859 } } } } } } } }.dump() + "\n", born);
    r.files.files[fake::norm(cxRollout(f.first, f.second))].birth = born;
    r.advance(2500);
  }
  r.advance(2500);
  check("rules: Codex's limits are shown on the tile of an account that may see them, never on one a rule hides them from", r.tile(c0)["codexUsage"].is_object() && r.tile(c1)["codexUsage"].is_null()
    && !r.fresh()["codexUsageByAccount"].contains("work") && r.fresh()["codexUsageByAccount"].contains("codex"), r.tile(c1).value("codexUsage", json()).dump() + " " + r.tile(c0).value("codexUsage", json()).dump());
  // THE LIMITS ARE THE ACCOUNT'S (2026-12-21: "codex limits don't update across tiles"): a second tile of the default
  // account reads newer ones; the first tile, whose own file still says 3 %, shows the newer ones too
  { const char* const CC = "01a280ac-56ef-7611-a979-192c5aa24d30";
    const std::string c2 = str(r.res(w, "newTile", json::array({ { { "kind", "codex" }, { "codexAccount", "codex" } } })));
    const double born = r.clock.t + 300; r.advance(500);
    r.files.put(cxRollout(cxDefault(), CC), cxMetaLine(CC, CWD) + json{ { "timestamp", isoTime(r.clock.t) }, { "type", "event_msg" }, { "payload", { { "type", "token_count" },
      { "rate_limits", { { "primary", { { "used_percent", 41.0 }, { "resets_at", 1800470059 } } }, { "secondary", { { "used_percent", 20.0 }, { "resets_at", 1801056859 } } } } } } } }.dump() + "\n", born);
    r.files.files[fake::norm(cxRollout(cxDefault(), CC))].birth = born;
    r.advance(5000);
    check("codex limits: a tile shows its ACCOUNT's newest limits, not its own older reading (two tiles of one account agree; a hidden account still shows none)",
      r.tile(c2)["codexSession"] == CC && r.tile(c2)["codexUsage"]["session"]["used"] == 41.0 && r.tile(c0)["codexUsage"]["session"]["used"] == 41.0
      && r.tile(c0)["codexUsage"] == r.tile(c2)["codexUsage"] && r.tile(c1)["codexUsage"].is_null() && r.fresh()["codexUsageByAccount"]["codex"]["session"]["used"] == 41.0,
      r.tile(c2).value("codexSession", json()).dump() + " " + r.tile(c0).value("codexUsage", json()).dump() + " " + r.tile(c2).value("codexUsage", json()).dump()); }
  // send: the views leave a Grok tile out of "Send to several"
  const std::string g0 = str(r.res(w, "newTile", json::array({ { { "kind", "grok" } } })));
  check("rules: a feature hidden from provider grok is in its tiles' meta (hiddenFeatures: send)", r.tile(g0)["hiddenFeatures"] == json::array({ "send" }), r.tile(g0).value("hiddenFeatures", json()).dump());
  // past: hidden from the lab account only
  gkMake(r, gkLabHome(), "019b0000-0000-7000-8000-0000000000b1", "Lab past");
  gkMake(r, gkDefault(), "019b0000-0000-7000-8000-0000000000b2", "Default past");
  { const json past = r.res(w, "pastSessions");
    check("rules: Past leaves out the sessions of the account a rule hides them from (account:grok:lab), and keeps the other's", find(past, "sessionId", "019b0000-0000-7000-8000-0000000000b1").is_null() && !find(past, "sessionId", "019b0000-0000-7000-8000-0000000000b2").is_null(), past.dump().substr(0, 400)); }
  // the "why" view of a Codex account
  { const json why = r.res(w, "getSettings")["accountWhy"];
    check("rules: Settings' \"why\" view has each Codex and Grok account, with the rows that hide something from it", why.contains("codex:work") && why["codex:work"]["hidden"].size() == 3 && why.contains("grok:lab") && why["grok:lab"]["hidden"].size() == 2 && why.contains("codex:codex"),
      why.value("codex:work", json()).dump().substr(0, 400)); }
  // a rule typed as "account work" finds the Codex account when no other has that id
  r.res(w, "saveSettings", json::array({ { { "accountRules", json::array({ { { "kind", "variable" }, { "name", "X" }, { "way", "hide" }, { "who", "account lab" } } }) } } }));
  check("rules: a rule typed \"account lab\" is the Grok account of that id", r.files.getJson(P("C:\\state\\settings.json"))["accountRules"][0]["who"] == json::array({ "account:grok:lab" }), r.files.getJson(P("C:\\state\\settings.json"))["accountRules"].dump());
  r.deck->shutdown();
}

// ---------------------------------------------------------------- a move to another account, and each refusal (3.8)
void testMoves() {
  Rig r; r.opt.allowClaude = true; cxInstall(r); gkInstall(r);
  const std::string CWD = P("C:\\home\\codex");
  const std::string WS = cxWorkHome() + P("\\sessions");
  r.files.dirs.insert(fake::norm(CWD)); r.files.dirs.insert(fake::norm(cxWorkHome())); r.files.dirs.insert(fake::norm(gkLabHome()));
  r.files.put(gkDefault() + P("\\config.toml"), "[claude_compat]\nimported = true\n");
  r.files.put(gkLabHome() + P("\\config.toml"), BOTH_BLOCKS);
  r.files.put(gkLabHome() + P("\\auth.json"), "LAB-SIGN-IN");                 // (a sign-in: never copied, never read)
  r.files.put(gkDefault() + P("\\auth.json"), "DEFAULT-SIGN-IN");
  cxBorn(r, cxDefault(), CA, CWD, 1000);
  cxBorn(r, cxDefault(), CB, CWD, 1000);
  gkMake(r, gkDefault(), GA, "Grok work");
  r.files.put(gkDir(gkDefault(), GA) + P("\\compaction_checkpoints\\1.json"), "{}");
  r.files.put(P("C:\\state\\settings.json"), json{
    { "codexAccounts", json::array({ { { "id", "codex" }, { "label", "cx" }, { "home", "" } }, { { "id", "work" }, { "label", "cw" }, { "home", cxWorkHome() } } }) },
    { "grokAccounts", json::array({ { { "id", "grok" }, { "label", "gk" }, { "home", "" } }, { { "id", "lab" }, { "label", "gl" }, { "home", gkLabHome() } } }) } }.dump());
  r.files.put(P("C:\\state\\tiles.json"), json{ { "tiles", json::array({ cxTile("c1", CA, { { "codexAccount", "codex" }, { "codexHome", "" } }), cxTile("c2", CB, { { "codexAccount", "codex" }, { "codexHome", "" } }),
    gkTile("g1", GA, { { "grokAccount", "grok" }, { "grokHome", "" } }) }) } }.dump());
  const ClientId w = r.boot();
  r.advance(6000);
  const std::string src = cxRollout(cxDefault(), CA), dst = cxRollout(WS, CA);
  // ---- busy: refused, nothing stops, nothing is copied
  { const std::string f = cxRollout(cxDefault(), CB);
    r.files.put(f, r.files.get(f) + json{ { "timestamp", isoTime(r.clock.t) }, { "type", "event_msg" }, { "payload", { { "type", "task_started" } } } }.dump() + "\n");
    r.advance(2500);
    const size_t n = r.ptys.spawned.size();
    const json e = r.call(w, "moveTile", json::array({ "c2", "work" }), 8000);
    check("move refused: a Codex session that is working is not moved (its process left running, nothing copied)", e["t"] == "err" && str(e["error"]).find("working") != std::string::npos && r.ptys.spawned.size() == n && !r.files.has(cxRollout(WS, CB)) && r.tile("c2")["exited"] != true, e.dump()); }
  // ---- open elsewhere: a codex outside the deck holds its lock file
  { const std::string lock = P("C:\\cx\\thread-writer-locks\\") + CA + ".lock";
    r.files.put(lock, "");
    r.procs.snap = { { 931, 1, "codex.exe", "" } }; r.procs.alivePids.insert(931); r.procs.heldBy[lock] = 931;
    const json e = r.call(w, "moveTile", json::array({ "c1", "work" }), 8000);
    check("move refused: a Codex session open in a program outside the deck is not moved (that program named)", e["t"] == "err" && str(e["error"]).find("open elsewhere (process 931)") != std::string::npos && !r.files.has(dst), e.dump());
    r.procs.heldBy.clear(); r.procs.alivePids.erase(931); r.procs.snap.clear(); }
  // ---- diverged: the other account has a different copy
  r.files.put(dst, cxMetaLine(CA, CWD) + "{\"type\":\"event_msg\",\"payload\":{\"type\":\"task_started\"},\"timestamp\":\"x\"}\n");
  { const json e = r.call(w, "moveTile", json::array({ "c1", "work" }), 8000);
    check("move refused: the other account already has a DIFFERENT copy (turns this one lacks) - refused as DIVERGED, both copies untouched", e["t"] == "err" && str(e["error"]).find("DIVERGED") != std::string::npos
      && r.files.get(dst).find("task_started") != std::string::npos && r.files.get(src) == cxMetaLine(CA, CWD), e.dump()); }
  // ---- a copy there that is the start of this one: brought up to date, and the move goes through
  r.files.put(dst, cxMetaLine(CA, CWD).substr(0, 40));
  // (its file carries limits the DEFAULT account read: they go along in the copy, and are not the work account's)
  auto cxLimits = [&](double used) { return json{ { "timestamp", isoTime(r.clock.t) }, { "type", "event_msg" }, { "payload", { { "type", "token_count" },
    { "rate_limits", { { "primary", { { "used_percent", used }, { "resets_at", 1800470059 } } }, { "secondary", { { "used_percent", 20.0 }, { "resets_at", 1801056859 } } } } } } } }.dump() + "\n"; };
  r.files.put(src, r.files.get(src) + cxLimits(7.0)); r.advance(2500);
  { const size_t n = r.ptys.spawned.size();
    const json e = r.call(w, "moveTile", json::array({ "c1", "work" }), 8000);
    r.advance(3000);
    const PtySpawn sp = r.ptys.spawned.back();
    check("move: a Codex session goes to the other account - its file copied there (the same day folder), the source kept, resumed with CODEX_HOME = that account",
      e["t"] == "ok" && r.ptys.spawned.size() == n + 1 && r.files.get(dst) == r.files.get(src) && r.files.has(src) && envOf(sp.env, "CODEX_HOME") == cxWorkHome()
      && sp.args.size() > 1 && sp.args[0] == "resume" && sp.args[1] == CA && r.tile("c1")["codexAccount"] == "work", e.dump() + " " + js::toString(json(sp.args)));
    check("move: said in the log; tiles.json keeps the new account and its folder", r.log.count("codex c1 codex -> work: copied") == 1 && find(r.tilesFile()["tiles"], "id", "c1")["codexHome"] == cxWorkHome(), r.log.all().substr(0, 300)); }
  // 2026-12-22: "why do they both incorrectly use the cm usage" - the limits a moved session read before the move
  // are the account it left; the account it came to shows none until a session of it reads its own
  check("move: the limits its file carries from the account it left are not shown for the account it came to (none read there yet: no bars)",
    r.files.get(dst).find("used_percent") != std::string::npos && r.tile("c1")["codexUsage"].is_null() && !r.fresh()["codexUsageByAccount"].contains("work"), r.tile("c1").value("codexUsage", json()).dump());
  r.advance(1000); r.files.put(dst, r.files.get(dst) + cxLimits(55.0)); r.advance(5000);
  check("move: ...and the first limits it reads THERE are that account's", r.tile("c1")["codexUsage"]["session"]["used"] == 55.0 && r.fresh()["codexUsageByAccount"]["work"]["session"]["used"] == 55.0, r.tile("c1").value("codexUsage", json()).dump());
  check("move: the same account again is refused", r.call(w, "moveTile", json::array({ "c1", "work" }))["error"] == "the session is already in that Codex account");
  // ---- Grok: its session's folder (every file in it, nothing else) to the lab account
  { const std::string to = gkDir(gkLabHome(), GA);
    const json e = r.call(w, "moveTile", json::array({ "g1", "lab" }), 8000);
    r.advance(3000);
    const PtySpawn sp = r.ptys.spawned.back();
    check("move: a Grok session goes to the other account - its whole folder copied (summary, updates, a checkpoint), the source kept, the sign-ins untouched",
      e["t"] == "ok" && r.files.has(to + P("\\summary.json")) && r.files.has(to + P("\\updates.jsonl")) && r.files.has(to + P("\\compaction_checkpoints\\1.json")) && r.files.has(gkDir(gkDefault(), GA) + P("\\summary.json"))
      && r.files.get(gkLabHome() + P("\\auth.json")) == "LAB-SIGN-IN" && r.files.get(gkDefault() + P("\\auth.json")) == "DEFAULT-SIGN-IN", e.dump());
    check("move: ...resumed there (--resume, GROK_HOME = the lab folder)", envOf(sp.env, "GROK_HOME") == gkLabHome() && std::find(sp.args.begin(), sp.args.end(), "--resume") != sp.args.end() && r.tile("g1")["grokAccount"] == "lab", js::toString(json(sp.args))); }
  // ---- Grok diverged: back to the default account, which has another copy now
  r.files.put(gkDir(gkDefault(), GA) + P("\\updates.jsonl"), "{\"other\":1}\n");
  r.files.put(gkDir(gkLabHome(), GA) + P("\\updates.jsonl"), "{\"mine\":1}\n");
  { const json e = r.call(w, "moveTile", json::array({ "g1", "grok" }), 8000);
    check("move refused: a Grok session whose other copy has DIVERGED (its updates.jsonl is not the start of this one)", e["t"] == "err" && str(e["error"]).find("DIVERGED") != std::string::npos && r.files.get(gkDir(gkDefault(), GA) + P("\\updates.jsonl")) == "{\"other\":1}\n", e.dump()); }
  r.deck->shutdown();
}

// ---------------------------------------------------------------- the move beside the main thread
// A long Codex file would stall the deck: who has it open, which files, whether the copies are the same, and the copy
// itself are done by the quick worker; meanwhile the tile says it is being moved, and a second move is refused.
void testMoveBeside() {
  Rig r; r.opt.allowClaude = true; r.offThread = true; r.worker.quickOn = true; r.worker.beside = &r.files.beside;
  cxInstall(r);
  const std::string CWD = P("C:\\home\\codex"), WS = cxWorkHome() + P("\\sessions");
  r.files.dirs.insert(fake::norm(CWD)); r.files.dirs.insert(fake::norm(cxWorkHome()));
  cxBorn(r, cxDefault(), CA, CWD, 1000);
  r.files.put(cxRollout(cxDefault(), CA), r.files.get(cxRollout(cxDefault(), CA)) + std::string(300000, ' ') + "\n");   // a long one
  r.files.put(P("C:\\state\\settings.json"), json{ { "codexAccounts", json::array({ { { "id", "codex" }, { "label", "cx" }, { "home", "" } }, { { "id", "work" }, { "label", "cw" }, { "home", cxWorkHome() } } }) } }.dump());
  r.files.put(P("C:\\state\\tiles.json"), json{ { "tiles", json::array({ cxTile("c1", CA, { { "codexAccount", "codex" }, { "codexHome", "" } }) }) } }.dump());
  const ClientId w = r.boot();
  for (int i = 0; i < 8; i++) { r.advance(1000); r.worker.finishQuick(); }
  r.files.own.clear(); r.files.watch = true;
  const size_t n = r.ptys.spawned.size();
  r.send(w, { { "t", "call" }, { "rid", 77 }, { "fn", "moveTile" }, { "args", json::array({ "c1", "work" }) } });
  check("move beside: the move is out - the tile says so (meta moving: the account's label), nothing is stopped or copied yet", r.tile("c1")["moving"] == "cw" && r.worker.quickWaiting() >= 1 && !r.files.has(cxRollout(WS, CA)) && r.ptys.spawned.size() == n, r.tile("c1").value("moving", json()).dump());
  { const json e = r.call(w, "moveTile", json::array({ "c1", "codex" }));
    check("move beside: a second move meanwhile is refused", e["t"] == "err" && str(e["error"]).find("being moved") != std::string::npos, e.dump()); }
  for (int i = 0; i < 10; i++) { r.worker.finishQuick(); r.advance(500); }
  check("move beside: done - the file copied (by the worker), the tile resumed on the other account, no longer \"moving\"", r.files.get(cxRollout(WS, CA)) == r.files.get(cxRollout(cxDefault(), CA)) && r.ptys.spawned.size() == n + 1
    && envOf(r.ptys.spawned.back().env, "CODEX_HOME") == cxWorkHome() && !r.tile("c1").contains("moving") && r.tile("c1")["codexAccount"] == "work", r.tile("c1").dump().substr(0, 300));
  check("move beside: the deck's own thread made no file call in either account's sessions folder for it", r.files.ownIn(cxDefault()) == 0 && r.files.ownIn(WS) == 0,
    std::to_string(r.files.ownIn(cxDefault())) + " " + std::to_string(r.files.ownIn(WS)));
  r.deck->shutdown();
}

// ---------------------------------------------------------------- Grok's weekly limit, off its footer (2.6)
void testGrokWeekly() {
  check("grok weekly: the footer's words, plain", [] { double l = -1; return grok::weeklyLeft("  Shift+Tab:mode   Weekly limit left: 5%  ", l) && l == 5; }());
  check("grok weekly: colour escapes between the words and the number, a decimal, the newest one wins", [] { double l = -1; return grok::weeklyLeft("Weekly limit left: 40%\r\n...\x1b[2mWeekly limit left:\x1b[0m \x1b[33m12.5\x1b[0m%", l) && l == 12.5; }());
  check("grok weekly: no number, no percent sign, out of range: nothing read", [] { double l = -1; return !grok::weeklyLeft("Weekly limit left: soon", l) && !grok::weeklyLeft("Weekly limit left: 5 ", l) && !grok::weeklyLeft("Weekly limit left: 150%", l) && !grok::weeklyLeft("", l) && l == -1; }());
  check("grok weekly: a half-drawn newest one falls back to the whole one before it", [] { double l = -1; return grok::weeklyLeft("Weekly limit left: 7%\r\nWeekly limit left: ", l) && l == 7; }());
  check("grok weekly: the bar - the week used, dated by when it was seen, no reset time", grok::weeklyUsage(5, 1000) == json{ { "session", nullptr }, { "week", { { "used", 95.0 }, { "left", 5.0 }, { "resetsAt", nullptr } } }, { "at", 1000.0 }, { "seen", true } }, grok::weeklyUsage(5, 1000).dump());
  Rig r; r.opt.allowClaude = true; gkInstall(r);
  r.files.put(gkDefault() + P("\\config.toml"), "[claude_compat]\nimported = true\n");
  r.files.put(P("C:\\state\\settings.json"), json{ { "grokAccounts", json::array({ { { "id", "grok" }, { "label", "gk" }, { "home", "" } }, { { "id", "lab" }, { "label", "gl" }, { "home", gkLabHome() } } }) } }.dump());
  r.files.put(gkLabHome() + P("\\config.toml"), BOTH_BLOCKS);
  const ClientId w = r.boot();
  const std::string a = str(r.res(w, "newTile", json::array({ { { "kind", "grok" } } })));
  fake::Pty* pa = r.ptys.last();
  const std::string b = str(r.res(w, "newTile", json::array({ { { "kind", "grok" } } })));
  const std::string c = str(r.res(w, "newTile", json::array({ { { "kind", "grok" }, { "grokAccount", "lab" } } })));
  check("grok weekly: none drawn yet - no bar (as before)", !r.tile(a).contains("grokUsage"));
  const double seen = r.clock.t;
  r.feed(pa, "\x1b[24;1H  Shift+Tab:mode  \x1b[2mWeekly limit left: 5%\x1b[0m");
  r.advance(100);
  { const json u = r.tile(a)["grokUsage"];
    check("grok weekly: the tile that drew it shows it: 95 % of the week used, dated when seen", u.is_object() && u["week"]["used"] == 95.0 && u["week"]["left"] == 5.0 && u["at"].get<double>() >= seen && u["session"].is_null(), u.dump()); }
  check("grok weekly: another tile of the same account shows the account's newest reading; one of another account none", r.tile(b)["grokUsage"] == r.tile(a)["grokUsage"] && !r.tile(c).contains("grokUsage"), r.tile(c).value("grokUsage", json()).dump());
  r.deck->shutdown();
}

// ---------------------------------------------------------------- remote control, per account and per tile
void testRemote() {
  Rig r; r.opt.allowClaude = true; gkInstall(r);
  r.files.put(gkDefault() + P("\\config.toml"), "[claude_compat]\nimported = true\n");
  const ClientId w = r.boot();
  auto has = [](const PtySpawn& p, const std::string& a) { return std::find(p.args.begin(), p.args.end(), a) != p.args.end(); };
  // nothing chosen: no flag at all (as the program decides) - today's launch
  const std::string t0 = r.claude(w);
  check("remote: nothing chosen - a Claude start has no remote-control flag and no --settings (the account's own settings decide)", !has(r.ptys.spawned.back(), "--remote-control") && !has(r.ptys.spawned.back(), "--settings")
    && r.tile(t0)["remote"]["next"].is_null() && r.tile(t0)["remote"]["account"] == "", r.tile(t0).value("remote", json()).dump());
  // per account: on for claudet, off for claudeu
  r.res(w, "saveSettings", json::array({ { { "accountRemote", { { "claude:claudet", "on" }, { "claude:claudeu", "off" }, { "codex:codex", "on" }, { "grok:grok", "on" }, { "claude:x", "maybe" } } } } }));
  check("remote: the per-account values are cleaned - what a program cannot do at a start is dropped (Codex: none; Grok: no on)", r.files.getJson(P("C:\\state\\settings.json"))["accountRemote"] == json{ { "claude:claudet", "on" }, { "claude:claudeu", "off" } }, r.files.getJson(P("C:\\state\\settings.json"))["accountRemote"].dump());
  const std::string t1 = r.claude(w, "claudet");
  check("remote: an account set on - its sessions start with --remote-control", has(r.ptys.spawned.back(), "--remote-control") && r.tile(t1)["remote"]["next"] == true);
  const std::string t2 = r.claude(w, "claudeu");
  { const PtySpawn sp = r.ptys.spawned.back(); auto at = std::find(sp.args.begin(), sp.args.end(), "--settings");
    check("remote: an account set off - `--settings {\"remoteControlAtStartup\":false}` for that start only (the account's settings.json is never touched)", at != sp.args.end() && at + 1 != sp.args.end() && *(at + 1) == "{\"remoteControlAtStartup\":false}" && !has(sp, "--remote-control"), js::toString(json(sp.args))); }
  // per tile, as the browser choice: a new session without it on an account that has it on; kept over a refresh and a restart
  const std::string t3 = str(r.res(w, "newTile", json::array({ { { "kind", "claude" }, { "account", "claudet" }, { "remoteControl", false } } })));
  check("remote: \"New ... session without remote control\" on an account that has it on - off for that tile (its own choice)", has(r.ptys.spawned.back(), "--settings") && r.tile(t3)["remote"]["own"] == false && r.tile(t3)["remote"]["account"] == "on");
  r.call(w, "refreshTile", json::array({ t3, json::object() }), 8000); r.advance(2000);
  check("remote: a plain refresh keeps the tile's own choice", has(r.ptys.spawned.back(), "--settings") && r.tile(t3)["remote"]["own"] == false);
  r.call(w, "refreshTile", json::array({ t3, { { "remoteControl", true } } }), 8000); r.advance(2000);
  check("remote: \"Refresh session with remote control\" - on, and kept", has(r.ptys.spawned.back(), "--remote-control") && r.tile(t3)["remote"]["own"] == true);
  check("remote: saved with the tile (tiles.json remoteControl)", find(r.tilesFile()["tiles"], "id", t3)["remoteControl"] == true);
  // Grok: off by GROK_REMOTE_CONTROL=0; never an "on"
  const std::string g = str(r.res(w, "newTile", json::array({ { { "kind", "grok" }, { "remoteControl", false } } })));
  check("remote: a Grok session without remote control - GROK_REMOTE_CONTROL=0 (Grok Build 2.0 and later); it can be off, never on at a start", envOf(r.ptys.spawned.back().env, "GROK_REMOTE_CONTROL") == "0"
    && r.tile(g)["remote"]["can"] == json::array({ "off" }), r.tile(g).value("remote", json()).dump());
  const std::string g2 = str(r.res(w, "newTile", json::array({ { { "kind", "grok" }, { "remoteControl", true } } })));
  check("remote: \"on\" asked for a Grok tile changes nothing (no start option for it)", envOf(r.ptys.spawned.back().env, "GROK_REMOTE_CONTROL") == "<unset>" && r.tile(g2)["remote"]["next"].is_null());
  r.deck->shutdown();
  { Rig b; b.opt.allowClaude = true; gkInstall(b); b.files.files = r.files.files; b.files.dirs = r.files.dirs; b.clock.t = r.clock.t + 60000;
    b.files.put(gkDefault() + P("\\config.toml"), "[claude_compat]\nimported = true\n");
    b.boot(); b.advance(8000);
    check("remote: after a deck restart each tile keeps its own choice", b.tile(t3)["remote"]["own"] == true && b.tile(g)["remote"]["own"] == false, b.tile(t3).value("remote", json()).dump());
    b.deck->shutdown(); }
}

// ---------------------------------------------------------------- every row removed: no square, a clear refusal
void testNoRows() {
  Rig r; r.opt.allowClaude = true; cxInstall(r);
  r.files.put(P("C:\\state\\settings.json"), json{ { "codexAccounts", json::array() } }.dump());
  const ClientId w = r.boot();
  const json m = r.fresh();
  check("no rows: every Codex row removed - no square, codexOption false (a view of an earlier build draws none either)", m["codexOption"] == false && find(m["allAccounts"], "provider", "codex").is_null() && m["codexAccounts"] == json::array());
  const json e = r.call(w, "newTile", json::array({ { { "kind", "codex" } } }));
  check("no rows: a request for a Codex tile is refused with the reason", e["t"] == "err" && str(e["error"]).find("Settings > Accounts lists none") != std::string::npos && r.ptys.spawned.empty(), e.dump());
  r.deck->shutdown();
}

// ---------------------------------------------------------------- a row's folder changed in Settings; who is signed in (2026-12-22)
// the user gave his one Codex row a folder of its own (instead of adding a row and moving its tiles): the tiles would have
// started in the new folder with no session there. And "I have signed in and none of them reflect that".
void testFolderChangeAndSignedIn() {
  Rig r; r.opt.allowClaude = true; cxInstall(r);
  const std::string CWD = P("C:\\home\\codex");
  const std::string NEW = cxWorkHome(), WS = NEW + P("\\sessions");
  r.files.dirs.insert(fake::norm(CWD)); r.files.dirs.insert(fake::norm(NEW));
  cxBorn(r, cxDefault(), CA, CWD, 1000);
  r.files.put(P("C:\\state\\settings.json"), json{ { "codexAccounts", json::array({ { { "id", "codex" }, { "label", "ct" }, { "home", NEW } }, { { "id", "other" }, { "label", "co" }, { "home", P("C:\\accts\\cx-other") } } }) } }.dump());
  r.files.put(P("C:\\state\\tiles.json"), json{ { "tiles", json::array({ cxTile("c1", CA, { { "codexAccount", "codex" }, { "codexHome", "" } }) }) } }.dump());   // (it last ran in the program's own folder)
  const ClientId w = r.boot();
  r.advance(6000);
  const std::string src = cxRollout(cxDefault(), CA), dst = cxRollout(WS, CA);
  { const PtySpawn sp = r.ptys.spawned.empty() ? PtySpawn() : r.ptys.spawned.back();
    check("folder change: the row was given a new folder since the tile last ran - its session file is copied there (the same day folder), the source kept, and it resumes with CODEX_HOME = the new folder",
      r.files.has(dst) && r.files.get(dst) == r.files.get(src) && r.files.has(src) && envOf(sp.env, "CODEX_HOME") == NEW && sp.args.size() > 1 && sp.args[0] == "resume" && sp.args[1] == CA, js::toString(json(sp.args)) + " " + envOf(sp.env, "CODEX_HOME"));
    check("folder change: said in the log, once; tiles.json keeps the new folder", r.log.count(std::string("its session ") + CA + " was copied there") == 1 && find(r.tilesFile()["tiles"], "id", "c1")["codexHome"] == NEW, std::to_string(r.log.count("was copied there")) + " copied line(s), " + std::to_string(r.log.count("folder was changed in Settings")) + " folder line(s); saved: " + find(r.tilesFile()["tiles"], "id", "c1").dump()); }
  { const size_t n = r.log.count("was copied there");
    r.call(w, "refreshTile", json::array({ "c1", json::object() }), 8000); r.advance(3000);
    check("folder change: the next start in the same folder copies nothing more", r.log.count("was copied there") == n); }
  // ---- who is signed in: the name out of the program's own sign-in file, never the rest of it
  { const std::string payload = base64(json{ { "email", "pat@example.com" }, { "sub", "x" } }.dump());
    const std::string token = "eyJhbGciOiJSUzI1NiJ9." + payload + ".c2lnbmF0dXJl";
    check("signed in (the reader): an entry named email", providers::signInName("{\"user\":{\"email\":\"pat@example.com\"},\"token\":\"t\"}") == "pat@example.com");
    check("signed in (the reader): the email inside an id token", providers::signInName(json{ { "OPENAI_API_KEY", nullptr }, { "tokens", { { "id_token", token }, { "refresh_token", "r" } } } }.dump()) == "pat@example.com", providers::signInName(json{ { "tokens", { { "id_token", token } } } }.dump()));
    check("signed in (the reader): a file that names nobody, a text that is no JSON, an empty one: no name", providers::signInName("{\"access\":\"abc\"}").empty() && providers::signInName("not json at all").empty() && providers::signInName("").empty());
    r.files.put(NEW + P("\\auth.json"), json{ { "tokens", { { "id_token", token } } } }.dump());
    r.files.put(P("C:\\accts\\cx-other") + P("\\auth.json"), "{\"access\":\"abc\"}");
    json rows = r.res(w, "getSettings")["allAccountRows"];
    const json a = find(rows, "id", "codex"), o = find(rows, "id", "other");
    check("signed in (Settings > Accounts): a Codex row says who its folder is signed in as; a sign-in that names nobody reads \"signed in\"", a["signed"] == "pat@example.com" && o["signed"] == "signed in", rows.dump().substr(0, 500));
    r.files.files.erase(fake::norm(P("C:\\accts\\cx-other") + P("\\auth.json")));
    rows = r.res(w, "getSettings")["allAccountRows"];
    check("signed in: no sign-in file = nothing said (the row offers \"sign in\")", find(rows, "id", "other")["signed"].is_null(), find(rows, "id", "other").dump()); }
  r.deck->shutdown();
}
}  // namespace

void testAgentAccountScenarios() {
  scenario("agent accounts first start", testFirstStart); scenario("agent accounts two each", testTwoAccounts); scenario("agent accounts no rows", testNoRows);
  scenario("agent account rules", testRules); scenario("agent account moves", testMoves); scenario("agent account move beside", testMoveBeside); scenario("grok weekly", testGrokWeekly); scenario("remote control", testRemote);
  scenario("agent account folder change, signed in", testFolderChangeAndSignedIn);
}
