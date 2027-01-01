// core/test/deck/keys_scenarios.cpp - feat/keys-and-questions (release 41, 2026-12-17): a plain `claude` login (the
// standard folder's sign-in is in ~/.claude.json), the new-line keys of each kind of AI (settings.newlineKeys; the
// deck's own "\ then Enter" for Codex), and the options of a question Codex asked as buttons. Section deck (Windows
// and POSIX).
#include "t.hpp"
#include "fakes.hpp"
#include "rig.hpp"
#include "../../deck/deck.hpp"
#include "../../deck/rules.hpp"
#include "../../deck/util.hpp"
#include "../../deck/codex.hpp"
#include "../../session/jsutil.hpp"

void testKeysScenarios();

namespace {

template <class F> void scenario(const char* name, F f) {
  began(name);
  try { f(); } catch (const std::exception& e) { const std::string after = lastCheck; check(std::string(name) + ": ran to its end", false, std::string(e.what()) + " - after: " + after); }
}
bool win() { return !fake::posix(); }

// ---- 1. a plain `claude` login: Claude Code keeps the standard folder's state file in the HOME folder
void testPlainLoginPure() {
  const std::string home = P("C:\\home");
  std::vector<Account> std1 = parseAccounts("alias claude='claude'\n", home, win());
  check("plain login (pure): the standard folder's row is the home file first, then its own folder's",
    std1.size() == 1 && std1[0].standard && accountStateFiles(std1[0], home, win()) == std::vector<std::string>({ P("C:\\home\\.claude.json"), P("C:\\home\\.claude\\.claude.json") }),
    std1.empty() ? "none" : json(accountStateFiles(std1[0], home, win())).dump());
  std::vector<Account> other = parseAccounts("alias claudet='CLAUDE_CONFIG_DIR=\"$HOME/.claude-t\" claude'\n", home, win());
  check("plain login (pure): any other folder's row is its own file only",
    other.size() == 1 && accountStateFiles(other[0], home, win()) == std::vector<std::string>({ P("C:\\home\\.claude-t\\.claude.json") }));
  if (win()) {
    // the standard folder by another spelling: started WITH the variable (its own file first), the home file after it
    std::vector<Account> cased = parseAccounts("alias cc='CLAUDE_CONFIG_DIR=\"C:/HOME/.Claude\" claude'\n", home, true);
    check("plain login (pure, Windows): the standard folder spelled in another case - its own file, then the home file",
      cased.size() == 1 && !cased[0].standard && accountStateFiles(cased[0], home, true) == std::vector<std::string>({ "C:\\HOME\\.Claude\\.claude.json", "C:\\home\\.claude.json" }),
      cased.empty() ? "none" : json(accountStateFiles(cased[0], home, true)).dump());
  }
}
void testPlainLoginDeck() {
  auto emailOf = [](Rig& r, const char* id) { const json m = r.fresh(); for (const json& a : m["accounts"]) if (a["id"] == id) return a["email"]; return json("no such row"); };
  const std::string HOMEFILE = P("C:\\home\\.claude.json"), OWN = P("C:\\home\\.claude\\.claude.json");
  { Rig r; r.opt.allowClaude = true;
    r.files.put(ALIAS, "alias claude='claude'\nalias claudet='CLAUDE_CONFIG_DIR=\"$HOME/.claude-t\" claude'\n");
    r.files.put(HOMEFILE, "{\"oauthAccount\":{\"emailAddress\":\"plain@example.com\"}}");
    r.boot();
    check("plain login: `claude` signed in with no CLAUDE_CONFIG_DIR shows its e-mail (~/.claude.json)", emailOf(r, "claude") == "plain@example.com", emailOf(r, "claude").dump());
    check("plain login: ...and another account still reads its own folder's file", emailOf(r, "claudet") == "t@example.com", emailOf(r, "claudet").dump());
    // the home file wins over a stale one in the folder; signed out there, the folder's file still counts
    r.files.put(OWN, "{\"oauthAccount\":{\"emailAddress\":\"old@example.com\"}}");
    r.advance(61000);
    check("plain login: the home file comes first", emailOf(r, "claude") == "plain@example.com", emailOf(r, "claude").dump());
    r.files.put(HOMEFILE, "{\"numStartups\":3}");
    r.advance(61000);
    check("plain login: a home file with no sign-in in it: the folder's own file is read next", emailOf(r, "claude") == "old@example.com", emailOf(r, "claude").dump());
    r.deck->shutdown(); }
  // the minute's refresh beside the main thread reads the same files
  { Rig r; r.opt.allowClaude = true; r.offThread = true; r.worker.quickOn = true; r.worker.beside = &r.files.beside;
    r.files.put(ALIAS, "alias claude='claude'\n");
    r.boot();
    check("plain login (beside): not signed in yet", emailOf(r, "claude").is_null(), emailOf(r, "claude").dump());
    r.files.put(HOMEFILE, "{\"oauthAccount\":{\"emailAddress\":\"later@example.com\"}}");
    r.advance(61000); r.worker.finishQuick(); r.advance(200);
    check("plain login (beside): a sign-in made while the deck runs arrives with the minute's look", emailOf(r, "claude") == "later@example.com", emailOf(r, "claude").dump());
    r.deck->shutdown(); r.worker.finishQuick(); }
}

// ---- 2. the new-line keys of each kind of AI (core/input/newline.hpp; settings.newlineKeys)
void testNewlineSettings() {
  const json in = { { "codex", { { "shiftEnter", false }, { "backslashEnter", false } } }, { "claude", { { "shiftEnter", true }, { "backslashEnter", false } } },
    { "grok", { { "shiftEnter", "no" }, { "backslashEnter", false } } }, { "agy", "off" }, { "shell", { { "shiftEnter", false } } } };
  const json clean = cleanNewlineKeys(in, json());
  check("new-line keys: what is stored - the four kinds, `false` only, no \\ box where Settings shows none (Claude Code, agy), not a boolean = left out",
    clean == json{ { "codex", { { "shiftEnter", false }, { "backslashEnter", false } } }, { "grok", { { "backslashEnter", false } } } }, clean.dump());
  check("new-line keys: a save carries the kinds it shows - the others are kept",
    cleanNewlineKeys({ { "grok", json::object() } }, clean) == json{ { "codex", { { "shiftEnter", false }, { "backslashEnter", false } } } }, cleanNewlineKeys({ { "grok", json::object() } }, clean).dump());
  json s = { { "newlineKeys", clean } };
  check("new-line keys: Codex off, off", !newlineKeysFor(s, "codex").shiftEnter && !newlineKeysFor(s, "codex").backslashEnter);
  check("new-line keys: a kind with no entry, a missing field: on", newlineKeysFor(s, "claude").shiftEnter && newlineKeysFor(s, "claude").backslashEnter && newlineKeysFor(s, "grok").shiftEnter && newlineKeysFor(json::object(), "agy").shiftEnter);
  check("new-line keys: a hand-written false for Claude Code's \\ box changes nothing (the deck cannot honour it)", newlineKeysFor({ { "newlineKeys", { { "claude", { { "backslashEnter", false } } } } } }, "claude").backslashEnter);
  check("new-line keys: a terminal tile has none (today's keys)", newlineKeysFor({ { "newlineKeys", { { "shell", { { "shiftEnter", false } } } } } }, "shell").shiftEnter);
  Rig r; const ClientId w = r.boot();
  check("new-line keys: no key in a deck's settings until one is saved (every box on)", !r.fresh()["settings"].contains("newlineKeys"));
  const json saved = r.res(w, "saveSettings", json::array({ { { "newlineKeys", in } } }));
  check("new-line keys: saveSettings stores them cleaned", saved["newlineKeys"] == clean, saved.value("newlineKeys", json()).dump());
  check("new-line keys: the meta's settings carry them to every view (the Shift+Enter of the shells and the pages)", r.fresh()["settings"]["newlineKeys"] == clean, r.fresh()["settings"].value("newlineKeys", json()).dump());
  const json again = r.res(w, "saveSettings", json::array({ { { "newlineKeys", { { "codex", { { "shiftEnter", true }, { "backslashEnter", true } } } } } } }));
  check("new-line keys: Codex back on, Grok's kept", again["newlineKeys"] == json{ { "grok", { { "backslashEnter", false } } } }, again.value("newlineKeys", json()).dump());
  r.deck->shutdown();
}

// a Codex tile on the fakes (deck_scenarios.cpp's helpers, the few these need)
const char* const CXK = "01a280aa-56ef-7611-a979-192c5aa24d2f";
std::string cxExe() { return P("C:\\fake\\codex.exe"); }
std::string cxDir() { return P("C:\\cx\\sessions"); }
std::string cxFile(const std::string& id) { return cxDir() + P("\\2026\\12\\16\\rollout-2026-12-16T16-02-56-") + id + ".jsonl"; }
std::string cxEv(Rig& r, const json& payload) { return json{ { "timestamp", isoTime(r.clock.t) }, { "type", "event_msg" }, { "payload", payload } }.dump() + "\n"; }
std::string cxItem(Rig& r, const json& payload) { return json{ { "timestamp", isoTime(r.clock.t) }, { "type", "response_item" }, { "payload", payload } }.dump() + "\n"; }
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
  r.files.put(cxExe(), "MZ");
  r.files.dirs.insert(fake::norm(P("C:\\home\\codex")));
}
// a Codex tile that holds session CXK, up and idle; its pty
std::string codexTile(Rig& r, ClientId w, fake::Pty*& p) {
  const std::string id = str(r.res(w, "newTile", json::array({ { { "kind", "codex" } } })));
  p = r.ptys.last();
  r.send(w, { { "t", "input" }, { "id", id }, { "d", "First\r" } });
  cxBorn(r, CXK, P("C:\\home\\codex"), r.clock.t + 500);
  r.advance(4100);
  cxAppend(r, CXK, cxEv(r, { { "type", "task_started" } }) + cxUser(r, "First") + cxEv(r, { { "type", "task_complete" }, { "last_agent_message", "Done." } }));
  r.advance(2500);
  return id;
}
void testBackslashEnterCodex() {
  Rig r; r.opt.allowClaude = true; cxInstall(r);
  const ClientId w = r.boot();
  fake::Pty* p = nullptr;
  const std::string id = codexTile(r, w, p);
  check("\\ + Enter (codex): the tile holds its session and is idle", r.tile(id)["codexSession"] == CXK && r.tile(id)["codexState"] == "idle", r.tile(id).value("codexState", json()).dump());
  auto key = [&](const std::string& d) { r.send(w, { { "t", "input" }, { "id", id }, { "d", d } }); };
  size_t n0 = p->typed().size();
  key("a"); key("\\"); key("\r");
  check("\\ + Enter (codex, box on): the \\ goes, and a new line in its place: Backspace + ESC CR; no Enter", p->typed().substr(n0) == "a\\\x7f\x1b\r", json(p->typed().substr(n0)).dump());
  n0 = p->typed().size(); key("\r");
  check("...the next Enter sends the prompt", p->typed().substr(n0) == "\r", json(p->typed().substr(n0)).dump());
  // never after a paste, never after anything else typed, never when the deck typed in between
  n0 = p->typed().size(); key("\x1b[200~ends with \\\x1b[201~"); key("\r");
  check("\\ + Enter (codex): a paste that ends in \\ - the Enter as it is", p->typed().substr(n0).substr(p->typed().size() - n0 - 1) == "\r" && p->typed().find("\x7f", n0) == std::string::npos, json(p->typed().substr(n0)).dump());
  n0 = p->typed().size(); key("\\"); key("\x1b[I"); key("\r");
  check("\\ + Enter (codex): a terminal's focus report between them is not a key: still a new line", p->typed().substr(n0) == "\\\x1b[I\x7f\x1b\r", json(p->typed().substr(n0)).dump());
  n0 = p->typed().size(); key("\\");
  r.res(w, "holdAdd", json::array({ id, { { "kind", "typed" }, { "text", "from the deck" } } })); r.advance(6500);   // (past TYPING_QUIET: the deck's line waits for a pause in the person's typing)
  const size_t n1 = p->typed().size(); key("\r");
  check("\\ + Enter (codex): the deck typed after the \\ - the person's Enter goes as it is", p->typed().find("from the deck", n0) != std::string::npos && p->typed().substr(n1) == "\r", json(p->typed().substr(n0)).dump());
  r.advance(6000);
  // at its approval prompt: its keys are the answer
  r.feed(p, "\x1b]0;[ ! ] Action Required | Codex\x07"); r.advance(200);
  n0 = p->typed().size(); key("\\"); key("\r");
  check("\\ + Enter (codex): at its approval prompt the Enter goes as it is", p->typed().substr(n0) == "\\\r", json(p->typed().substr(n0)).dump());
  r.feed(p, "\x1b]0;Codex\x07"); r.advance(200);
  // the box off
  r.res(w, "saveSettings", json::array({ { { "newlineKeys", { { "codex", { { "backslashEnter", false } } } } } } }));
  n0 = p->typed().size(); key("\\"); key("\r");
  check("\\ + Enter (codex, box off): the Enter as it is", p->typed().substr(n0) == "\\\r", json(p->typed().substr(n0)).dump());
  check("\\ + Enter (codex): the log says when the deck made the line", r.log.count("\\ then Enter made a new line") == 2, r.log.all().substr(0, 300));
  r.deck->shutdown();
}
// a terminal tile and a Claude tile: never changed (the deck's shells, Claude Code's own rule)
void testBackslashEnterOthers() {
  Rig r; r.opt.allowClaude = true;
  const ClientId w = r.boot();
  const std::string sh = str(r.res(w, "newTile", json::array({ { { "kind", "shell" } } })));
  fake::Pty* p = r.ptys.last();
  size_t n0 = p->typed().size();
  r.send(w, { { "t", "input" }, { "id", sh }, { "d", "\\" } }); r.send(w, { { "t", "input" }, { "id", sh }, { "d", "\r" } });
  check("\\ + Enter: a terminal tile gets them as typed", p->typed().substr(n0) == "\\\r", json(p->typed().substr(n0)).dump());
  const std::string cl = str(r.res(w, "newTile", json::array({ { { "kind", "claude" }, { "account", "claudet" } } })));
  fake::Pty* q = r.ptys.last(); r.advance(500);
  n0 = q->typed().size();
  r.send(w, { { "t", "input" }, { "id", cl }, { "d", "\\" } }); r.send(w, { { "t", "input" }, { "id", cl }, { "d", "\r" } });
  check("\\ + Enter: a Claude tile gets them as typed (Claude Code makes its own new line)", q != p && q->typed().substr(n0) == "\\\r", json(q->typed().substr(n0)).dump());
  r.deck->shutdown();
}

// ---- 3. a question Codex asked while it works on, its options as buttons
std::string askCall(const std::string& at, const json& questions, const char* callId = "q1") {
  return json{ { "timestamp", at }, { "type", "response_item" }, { "payload", { { "type", "function_call" }, { "name", "request_user_input_async" }, { "call_id", callId },
    { "arguments", json{ { "questions", questions } }.dump() } } } }.dump();
}
void testCodexOptionsPure() {
  codex::View v;
  codex::applyLine(v, askCall("2026-12-17T10:00:00.000Z", json::array({ { { "title", "Which scope?" }, { "options", { "This project only", "Everything" } } } })));
  check("codex options (pure): one question - its options, in order", v.asked && v.question == "Which scope?" && v.options == std::vector<std::string>({ "This project only", "Everything" }), json(v.options).dump());
  codex::applyLine(v, askCall("2026-12-17T10:01:00.000Z", json::array({ { { "question", "Keep the file?" }, { "options", json::array({ { { "label", "Yes" }, { "description", "keep it" } }, { { "label", "No" } } }) } } })));
  check("codex options (pure): { label, description } options (Codex's protocol) - their labels; a new call replaces the last", v.question == "Keep the file?" && v.options == std::vector<std::string>({ "Yes", "No" }), json(v.options).dump());
  codex::applyLine(v, askCall("2026-12-17T10:02:00.000Z", json::array({ { { "title", "Pick" }, { "options", json::array({ "A", "", 3, "A", "two\nlines", json::object() }) } } })));
  check("codex options (pure): blank, not text, twice: left out; a label of two lines: its first", v.options == std::vector<std::string>({ "A", "two" }), json(v.options).dump());
  codex::applyLine(v, askCall("2026-12-17T10:03:00.000Z", json::array({ { { "title", "First?" }, { "options", { "a", "b" } } }, { { "title", "Second?" }, { "options", { "c", "d" } } } })));
  check("codex options (pure): two questions in one call - no one-line answer, so no options; the question says there is more", v.asked && v.options.empty() && v.question == "First? (and 1 more question)", v.question);
  codex::applyLine(v, askCall("2026-12-17T10:04:00.000Z", json::array({ { { "title", "Free text?" } } })));
  check("codex options (pure): a question with no options - none", v.asked && v.options.empty() && v.question == "Free text?");
  codex::applyLine(v, askCall("2026-12-17T10:05:00.000Z", json::array({ { { "title", "Again?" }, { "options", { "y", "n" } } } })));
  codex::applyLine(v, json{ { "timestamp", "2026-12-17T10:06:00.000Z" }, { "type", "event_msg" }, { "payload", { { "type", "item_completed" }, { "item", { { "type", "UserMessage" }, { "content", json::array({ { { "type", "text" }, { "text", "y" } } }) } } } } } }.dump());
  check("codex options (pure): the person's next prompt answers it - question and options gone", !v.asked && v.options.empty() && v.question.empty());
}
void testCodexAnswerDeck() {
  Rig r; r.opt.allowClaude = true; cxInstall(r);
  const ClientId w = r.boot();
  fake::Pty* p = nullptr;
  const std::string id = codexTile(r, w, p);
  auto ask = [&](const json& questions, const char* callId) {
    cxAppend(r, CXK, cxEv(r, { { "type", "task_started" } }) + askCall(isoTime(r.clock.t), questions, callId) + "\n"
      + cxItem(r, { { "type", "function_call_output" }, { "call_id", callId }, { "output", "{\"accepted\":true}" } }));
    r.advance(2500);
  };
  auto answersHeld = [&]() { int n = 0; const json held = r.tile(id)["held"]; for (const json& h : held) if (h.contains("answers") && h["state"] != "sent" && h["state"] != "failed") n++; return n; };
  check("codex answer: no question, no options (an empty list), no answer", r.tile(id)["codexOptions"] == json::array() && r.tile(id)["codexAnswer"].is_null(), r.tile(id).value("codexOptions", json()).dump());
  { const json e = r.call(w, "codexAnswer", json::array({ id, 0 }));
    check("codex answer: refused while no question is open", e["t"] == "err" && str(e["error"]).find("no question open") != std::string::npos, e.dump()); }
  ask(json::array({ { { "title", "Which scope?" }, { "options", { "This project only", "Everything" } } } }), "q1");
  json t = r.tile(id);
  check("codex answer: the question asked while it works - meta codexOptions", t["codexState"] == "busy" && t["codexQuestion"] == "Which scope?" && t["codexOptions"] == json::array({ "This project only", "Everything" }), t.value("codexOptions", json()).dump());
  check("codex answer: kept with the tile (tiles.json codexAsked.options)", r.tilesFile()["tiles"][0]["codexAsked"]["options"] == json::array({ "This project only", "Everything" }), r.tilesFile()["tiles"][0].value("codexAsked", json()).dump());
  { const json e = r.call(w, "codexAnswer", json::array({ id, 2 }));
    check("codex answer: an index that is not an option is refused", e["t"] == "err" && str(e["error"]).find("not one of") != std::string::npos, e.dump()); }
  // busy: the answer waits on the held path, and the tile says so
  size_t n0 = p->typed().size();
  check("codex answer: clicked while it works - taken", r.call(w, "codexAnswer", json::array({ id, 1 }))["t"] == "ok");
  r.advance(4000);
  t = r.tile(id);
  check("codex answer: ...nothing is typed while it works", p->typed().size() == n0, json(p->typed().substr(n0)).dump());
  check("codex answer: ...the tile says which answer waits (codexAnswer) and its held row why", t["codexAnswer"].is_object() && t["codexAnswer"]["text"] == "Everything" && str(t["codexAnswer"]["note"]).find("busy") != std::string::npos, t.value("codexAnswer", json()).dump());
  r.res(w, "codexAnswer", json::array({ id, 0 }));
  check("codex answer: a second click replaces the first while it waits (one answer a question)", answersHeld() == 1 && r.tile(id)["codexAnswer"]["text"] == "This project only", r.tile(id)["held"].dump().substr(0, 400));
  // the turn ends: at its idle prompt with nothing in it, the answer goes in - pasted, Enter
  cxAppend(r, CXK, cxEv(r, { { "type", "task_complete" }, { "last_agent_message", "I asked you one thing." } }));
  for (int i = 0; i < 100 && p->typed().find("This project only", n0) == std::string::npos; i++) r.advance(100);
  r.advance(400);
  const std::string sent = p->typed().substr(n0);
  check("codex answer: idle - the option's words go in as the person's answer, then Enter", sent.find("This project only") != std::string::npos && sent.find("Everything") == std::string::npos && sent.find('\r', sent.find("This project only")) != std::string::npos, json(sent).dump());
  cxAppend(r, CXK, cxEv(r, { { "type", "task_started" } }) + cxUser(r, "This project only")); r.advance(2500);
  t = r.tile(id);
  check("codex answer: answered - the question, its options and the waiting answer are gone", t["codexQuestion"].is_null() && t["codexOptions"] == json::array() && t["codexAnswer"].is_null(), t.dump().substr(0, 300));
  cxAppend(r, CXK, cxEv(r, { { "type", "task_complete" }, { "last_agent_message", "Done." } })); r.advance(6000);
  // only at an EMPTY composer: text the person left in it is never glued to
  ask(json::array({ { { "title", "Go on?" }, { "options", { "Yes", "No" } } } }), "q2");
  cxAppend(r, CXK, cxEv(r, { { "type", "task_complete" }, { "last_agent_message", "Asked." } })); r.advance(2500);
  for (const char* k : { "h", "a", "l", "f" }) r.send(w, { { "t", "input" }, { "id", id }, { "d", k } });
  n0 = p->typed().size();
  r.res(w, "codexAnswer", json::array({ id, 0 })); r.advance(6000);
  t = r.tile(id);
  check("codex answer: idle, but the person's own text is in its prompt - nothing is typed, and the tile says why", p->typed().size() == n0 && str(t["codexAnswer"]["note"]).find("text is in its prompt") != std::string::npos, json(p->typed().substr(n0)).dump() + t.value("codexAnswer", json()).dump());
  r.send(w, { { "t", "input" }, { "id", id }, { "d", "\x03" } });   // Ctrl+C clears it
  n0 = p->typed().size();
  for (int i = 0; i < 60 && p->typed().find("Yes", n0) == std::string::npos; i++) r.advance(100);
  check("codex answer: the prompt cleared (Ctrl+C) - the answer goes in", p->typed().find("Yes", n0) != std::string::npos, json(p->typed().substr(n0)).dump());
  cxAppend(r, CXK, cxEv(r, { { "type", "task_started" } }) + cxUser(r, "Yes") + cxEv(r, { { "type", "task_complete" }, { "last_agent_message", "Ok." } })); r.advance(6000);
  // asked anew before the answer went in: never typed into the new question
  ask(json::array({ { { "title", "Old one?" }, { "options", { "Old A", "Old B" } } } }), "q3");
  r.res(w, "codexAnswer", json::array({ id, 0 }));
  ask(json::array({ { { "title", "New one?" }, { "options", { "New A" } } } }), "q4");
  n0 = p->typed().size();
  cxAppend(r, CXK, cxEv(r, { { "type", "task_complete" }, { "last_agent_message", "Two questions." } })); r.advance(6000);
  { bool dropped = false; const json held = r.tile(id)["held"]; for (const json& h : held) if (h["text"] == "Old A" && h["state"] == "failed" && str(h["note"]).find("asked anew") != std::string::npos) dropped = true;
    check("codex answer: the question asked anew before it went in - the answer is dropped, said, never typed", dropped && p->typed().find("Old A", n0) == std::string::npos && r.tile(id)["codexOptions"] == json::array({ "New A" }), r.tile(id)["held"].dump().substr(0, 500)); }
  // the same permission as typing: a phone may; a deck window is refused while a remote drives the tile only (R10)
  const ClientId ph = r.deck->addRemote();
  r.send(ph, { { "t", "call" }, { "rid", 9 }, { "fn", "codexAnswer" }, { "args", { id, 0 } } });
  check("codex answer: a phone may answer (a remote action, as typing)", r.out[ph].back()["t"] == "ok" && r.out[ph].back()["rid"] == 9, r.out[ph].back().dump().substr(0, 200));
  { const std::string sh = str(r.res(w, "newTile", json::array({ { { "kind", "shell" } } })));
    const json e = r.call(w, "codexAnswer", json::array({ sh, 0 }));
    check("codex answer: a tile that is not Codex's is refused", e["t"] == "err" && str(e["error"]).find("no such Codex") != std::string::npos, e.dump()); }
  // a deck restart with a long session file (its beginning is not read again): the question and its options come back
  // from tiles.json
  r.deck->shutdown();
  Rig b; b.opt.allowClaude = true; cxInstall(b); b.files.files = r.files.files; b.files.dirs = r.files.dirs; b.clock.t = r.clock.t + 60000;
  { const std::string pad = cxEv(b, { { "type", "token_count" }, { "pad", std::string(60000, 'x') } }); std::string big; for (int i = 0; i < 75; i++) big += pad; cxAppend(b, CXK, big); }
  b.boot(); b.advance(14000);
  check("codex answer: after a deck restart (a long file) the open question has its options again, from tiles.json", b.tile(id)["codexQuestion"] == "New one?" && b.tile(id)["codexOptions"] == json::array({ "New A" }), b.tile(id).value("codexOptions", json()).dump());
  b.deck->shutdown();
  // an answer still waiting when the deck stops, and a start that has not read Codex's file (here: the file is gone, so it
  // never is): the question saved with the tile is the open one, so the answer waits on - never dropped for that
  { Rig c; c.opt.allowClaude = true; cxInstall(c); c.files.files = r.files.files; c.files.dirs = r.files.dirs; c.clock.t = r.clock.t + 60000;
    c.files.remove(cxFile(CXK));
    c.boot(); c.advance(6000);
    bool kept = false; const json held = c.tile(id)["held"]; for (const json& h : held) if (h["text"] == "New A" && h["state"] != "failed") kept = true;
    check("codex answer: a waiting answer outlives a deck restart before Codex's file is read", kept, held.dump().substr(0, 600));
    c.deck->shutdown(); }
}

// a click on an option is a user action of the shared layout (onedeck.hpp realChange): its answer is a held prompt,
// as holdAdd's is, and the shared file follows
void testCodexAnswerShared() {
  Rig r; r.opt.allowClaude = true; cxInstall(r);
  r.opt.oneDeck = { { "deck", "native" }, { "sharedDir", P("C:\\shared") }, { "exe", P("C:\\bin\\ClaudeDeckNative.exe") }, { "args", json::array({ "--local" }) }, { "defaultDeck", true }, { "publishAtStart", "write" } };
  const ClientId w = r.boot();
  fake::Pty* p = nullptr;
  const std::string id = codexTile(r, w, p);
  cxAppend(r, CXK, cxEv(r, { { "type", "task_started" } }) + askCall(isoTime(r.clock.t), json::array({ { { "title", "Which?" }, { "options", { "A", "B" } } } }), "s1") + "\n");
  r.advance(2500);
  auto realN = [&]() { const json s = r.files.getJson(P("C:\\state\\onedeck.json")); const json& n = s["local"]["n"]; return n.is_number() ? n.get<int>() : 0; };
  const int before = realN();
  check("codex answer (shared): the question is open", r.tile(id)["codexOptions"] == json::array({ "A", "B" }), r.tile(id).value("codexOptions", json()).dump());
  r.res(w, "codexAnswer", json::array({ id, 1 })); r.advance(400);
  check("codex answer (shared): a real change of the shared layout (a held prompt), as holdAdd is", realN() == before + 1, std::to_string(before) + " -> " + std::to_string(realN()));
  r.deck->shutdown();
}

}  // namespace

void testKeysScenarios() {
  scenario("plain login (pure)", testPlainLoginPure);
  scenario("plain login", testPlainLoginDeck);
  scenario("new-line keys settings", testNewlineSettings);
  scenario("\\ + Enter codex", testBackslashEnterCodex);
  scenario("\\ + Enter others", testBackslashEnterOthers);
  scenario("codex options (pure)", testCodexOptionsPure);
  scenario("codex answer", testCodexAnswerDeck);
  scenario("codex answer shared", testCodexAnswerShared);
}
