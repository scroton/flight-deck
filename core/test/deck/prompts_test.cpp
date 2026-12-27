// core/test/deck/prompts_test.cpp - core/deck/prompts (the table of every prompt the deck sends, and the user's own
// files over it; 2026-12-16), checked directly on fake files: the 96 ids and their order, every built-in against
// the text it wraps (never a second wording), the Store's file rules one by one, the meta's `prompts`, and the
// reference copies; then the three lists (templates, what a changed or an empty list does to each text). The deck around it is deck_scenarios.cpp "prompts from files".
#include "t.hpp"
#include "fakes.hpp"
#include "../../deck/codex_prompts.hpp"
#include "../../deck/edition.hpp"
#include "../../deck/gemini_prompts.hpp"
#include "../../deck/grok_prompts.hpp"
#include "../../deck/pause.hpp"
#include "../../deck/prompts.hpp"
#include "../../session/jsutil.hpp"
#include "../../session/replay.hpp"

void testPrompts(const std::string& fixtures);

namespace {
using namespace deck::core;
using fake::P;

// Claude's own texts as the native shell held them at commit 333bbaa (windows/src/app.cpp prepCompactTexts,
// prepCompactBusyText, endSessionSpecs, endSessionBusyText): what a session is sent must not move by one character
const char* const kCompact = "/compact Lead the summary with the CHECKPOINT block from your last reply, verbatim, and open its Read first file before acting; keep the user's rulings, numbers, holds, open IDs, and exact next step in full, and summarise finished work to one line each.";
const char* const kCarryOn = "Carry on: open the \"Read first\" file named in the CHECKPOINT block at the top of your summary, then continue with its Next step. If you are a long-running desk, take up your standing duties again.";
std::string prepBusy(const std::string& v) { return "Asked while you are working: run the prep-compact skill now with the argument \"" + v + "\" (the same as /prep-compact " + v + "). Do what it says, then end your turn."; }
const char* const kEndBusy = "Asked while you are working: run the end-session skill now (the same as /end-session). Do what it says, then end your turn.";

// the file calls a look made, by kind ("list", "stat", "read"), and those under one folder
size_t calls(const fake::MemFiles& f, const std::string& what) { size_t n = 0; for (const std::string& c : f.own) if (c.compare(0, what.size() + 1, what + " ") == 0) n++; return n; }
std::string repeat(const std::string& s, size_t n) { std::string o; o.reserve(s.size() * n); for (size_t i = 0; i < n; i++) o += s; return o; }
}

void testPrompts(const std::string&) {
  if (!want("prompts")) return;
  const std::vector<std::string> kinds = { "deck", "pc", "account", "wifi" }, variants = { "continue", "park", "desk", "quick" };

  // ---------------------------------------------------------------- the ids
  { const std::vector<std::string>& all = prompts::ids();
    const std::vector<std::string> one = { "pause.deck", "pause.pc", "pause.account", "pause.wifi", "resume.deck", "resume.pc", "resume.account", "resume.wifi",
      "prep.continue", "prep.park", "prep.desk", "prep.quick", "prep-busy.continue", "prep-busy.park", "prep-busy.desk", "prep-busy.quick", "compact", "carry-on", "end", "end-busy", "compact-nudge", "list.stop", "list.note", "list.restore" };
    std::vector<std::string> wanted;
    for (const char* p : { "claude", "gemini", "codex", "grok" }) for (const std::string& s : one) wanted.push_back(std::string(p) + "." + s);
    // (the contract's table: 4 + 4 + 4 + 4 + 5 and the three lists = 24 a provider, 96 in all; lib/prompts.js has the same)
    check("prompts ids: 96 of them, 24 a provider, in the documented order (claude, gemini, codex, grok; pause, resume, prep, prep-busy, compact, carry-on, end, end-busy, compact-nudge, the three lists)",
      all.size() == 96 && one.size() == 24 && all == wanted && all[0] == "claude.pause.deck" && all[24] == "gemini.pause.deck" && all[48] == "codex.pause.deck" && all[72] == "grok.pause.deck" && all[95] == "grok.list.restore", json(all).dump());
    size_t lists = 0; for (const std::string& id : all) if (prompts::isList(id)) lists++;
    check("prompts isList: the twelve list ids, nothing else", lists == 12 && prompts::isList("codex.list.note") && !prompts::isList("codex.end") && !prompts::isList("codex.list.x") && !prompts::isList("list.stop") && !prompts::isList(""));
    check("prompts ids: the same list at every call, no id twice", &prompts::ids() == &all && std::set<std::string>(all.begin(), all.end()).size() == all.size());
    bool everyKnown = true; for (const std::string& id : all) if (!prompts::known(id)) everyKnown = false;
    check("prompts known: every id of the list", everyKnown);
    bool noneKnown = true;
    for (const char* id : { "", "claude", "claude.", "claude.pause", "claude.pause.", "claude.pause.nonsense", "Claude.pause.deck", "claude.PAUSE.deck", "claude.end.deck", "claude.compact.x", "claude.prep", "claude.prep.deck",
        "claude.pause.continue", "cloud.pause.deck", "agy.pause.deck", "openai.end", "claude.pause.deck.txt", " claude.end", "claude.end ", "claude.prep_busy.park", "claude.carryon", "claude.list", "claude.list.", "claude.list.deck", "claude.lists.stop", "list.stop" })
      if (prompts::known(id) || !prompts::builtin(id).empty() || !prompts::builtinTemplate(id).empty()) noneKnown = false;
    check("prompts known: nothing else, and an id that is not known has no built-in", noneKnown);
    check("prompts: the parts the list is made of", prompts::providers() == std::vector<std::string>{ "claude", "gemini", "codex", "grok" } && prompts::prepVariants() == variants && pauseKinds() == kinds
      && prompts::listNames() == std::vector<std::string>{ "stop", "note", "restore" });
  }
  check("prompts providerOf: a tile's kind -> its provider (claude and cloud: claude; agy: gemini; codex: codex; anything else: none)",
    prompts::providerOf("claude") == "claude" && prompts::providerOf("cloud") == "claude" && prompts::providerOf("agy") == "gemini" && prompts::providerOf("codex") == "codex" && prompts::providerOf("grok") == "grok"
    && prompts::providerOf("shell").empty() && prompts::providerOf("").empty() && prompts::providerOf("gemini").empty() && prompts::providerOf("Claude").empty());

  // ---------------------------------------------------------------- every built-in is the text it wraps
  const bool pub = deck::edition::kPublic;
  // (Codex's table holds templates: its built-in text is the table's with the table's lists in it)
  auto cx = [&](const char* t) { return prompts::fillLists(t, { codexprompts::list("stop"), codexprompts::list("note"), codexprompts::list("restore") }); };
  for (const std::string& k : kinds) {
    check("prompts builtin: claude.pause." + k + " and claude.resume." + k + " are pause.hpp's", prompts::builtin("claude.pause." + k) == pausePromptText(k) && prompts::builtin("claude.resume." + k) == resumePromptText(k));
    check("prompts builtin: gemini.pause." + k + " and gemini.resume." + k + " are what a Gemini tile is sent (its own text, else Claude's with its phrases swapped)",
      prompts::builtin("gemini.pause." + k) == pauseGeminiText(k) && prompts::builtin("gemini.resume." + k) == resumeGeminiText(k)
      && (pub ? prompts::builtin("gemini.pause." + k) == pauseForGemini(pausePromptText(k)) : prompts::builtin("gemini.pause." + k) == geminiprompts::pause(k) && prompts::builtin("gemini.resume." + k) == geminiprompts::resume(k)));
    check("prompts builtin: codex.pause." + k + " and codex.resume." + k + " are codex_prompts.hpp's, its lists filled in",
      prompts::builtin("codex.pause." + k) == cx(codexprompts::pause(k)) && prompts::builtin("codex.resume." + k) == cx(codexprompts::resume(k))
      && !prompts::builtin("codex.pause." + k).empty() && !prompts::builtin("codex.resume." + k).empty());
  }
  for (const std::string& v : variants) {
    check("prompts builtin: claude.prep." + v + " is the slash command, claude.prep-busy." + v + " the words for a busy session (as the native shell sent them)",
      prompts::builtin("claude.prep." + v) == "/prep-compact " + v && prompts::builtin("claude.prep-busy." + v) == prepBusy(v), prompts::builtin("claude.prep-busy." + v));
    check("prompts builtin: gemini.prep." + v + " is gemini_prompts.hpp's; a Gemini tile has no words for a busy session",
      prompts::builtin("gemini.prep." + v) == geminiprompts::prep(v) && prompts::builtin("gemini.prep-busy." + v).empty() && !prompts::builtin("gemini.prep." + v).empty());
    check("prompts builtin: codex.prep." + v + " is codex_prompts.hpp's; a Codex tile has no words for a busy session",
      prompts::builtin("codex.prep." + v) == cx(codexprompts::prep(v)) && prompts::builtin("codex.prep-busy." + v).empty() && !prompts::builtin("codex.prep." + v).empty());
  }
  check("prompts builtin: claude.compact, claude.carry-on, claude.end and claude.end-busy, byte for byte what the native shell sent",
    prompts::builtin("claude.compact") == kCompact && prompts::builtin("claude.carry-on") == kCarryOn && prompts::builtin("claude.end") == "/end-session" && prompts::builtin("claude.end-busy") == kEndBusy,
    prompts::builtin("claude.compact") + "\n" + prompts::builtin("claude.carry-on") + "\n" + prompts::builtin("claude.end-busy"));
  { const std::string n = prompts::builtin("claude.compact-nudge");
    check("prompts builtin: claude.compact-nudge is a note from the deck with the place of the context in it and the command to ask with; Gemini and Codex have theirs, Grok none",
      n.rfind("A note from the deck, not from your user:", 0) == 0 && n.find("{context} tokens") != std::string::npos && n.find("`deck-ctl compact`") != std::string::npos && n.find("choose the moment yourself") != std::string::npos
        && n.find('\n') == std::string::npos && n == prompts::builtinTemplate("claude.compact-nudge")
        && prompts::builtin("gemini.compact-nudge").rfind("A note from the deck, not from your user:", 0) == 0 && prompts::builtin("gemini.compact-nudge").find("{context} tokens") != std::string::npos
        && prompts::builtin("gemini.compact-nudge").find("`deck-ctl compact`") != std::string::npos && prompts::builtin("codex.compact-nudge") == prompts::builtin("gemini.compact-nudge")
        && prompts::builtin("grok.compact-nudge").empty(), n + "\n" + prompts::builtin("codex.compact-nudge")); }
  check("prompts builtin: gemini.compact and gemini.carry-on are Claude's; gemini.end its own; no gemini.end-busy",
    prompts::builtin("gemini.compact") == kCompact && prompts::builtin("gemini.carry-on") == kCarryOn && prompts::builtin("gemini.end") == geminiprompts::end() && prompts::builtin("gemini.end-busy").empty()
    && !prompts::builtin("gemini.end").empty());
  check("prompts builtin: codex.compact, codex.carry-on and codex.end are codex_prompts.hpp's; no codex.end-busy",
    prompts::builtin("codex.compact") == codexprompts::compact() && prompts::builtin("codex.carry-on") == codexprompts::carryOn() && prompts::builtin("codex.end") == cx(codexprompts::end())
    && prompts::builtin("codex.end-busy").empty() && prompts::builtin("codex.compact") == "/compact" && !prompts::builtin("codex.carry-on").empty() && !prompts::builtin("codex.end").empty());
  { // (Grok's table holds templates, as Codex's: its built-in text is the table's with the table's lists in it)
    auto gk = [&](const char* t) { return prompts::fillLists(t, { grokprompts::list("stop"), grokprompts::list("note"), grokprompts::list("restore") }); };
    bool same = prompts::builtin("grok.compact") == grokprompts::compact() && prompts::builtin("grok.carry-on") == gk(grokprompts::carryOn()) && prompts::builtin("grok.end") == gk(grokprompts::end())
      && prompts::builtin("grok.end-busy").empty() && prompts::builtin("grok.compact") == "/compact";
    for (const std::string& k : kinds) same = same && prompts::builtin("grok.pause." + k) == gk(grokprompts::pause(k)) && prompts::builtin("grok.resume." + k) == gk(grokprompts::resume(k)) && !prompts::builtin("grok.pause." + k).empty();
    for (const std::string& v : variants) same = same && prompts::builtin("grok.prep." + v) == gk(grokprompts::prep(v)) && prompts::builtin("grok.prep-busy." + v).empty() && !prompts::builtin("grok.prep." + v).empty();
    for (const char* n : { "stop", "note", "restore" }) same = same && prompts::builtin(std::string("grok.list.") + n) == grokprompts::list(n) && !prompts::builtin(std::string("grok.list.") + n).empty();
    check("prompts builtin: every grok.* is grok_prompts.hpp's, its lists filled in; no words for a busy session (nothing is typed into a busy Grok tile)", same); }
  { bool claudeAll = true, fits = true, clean = true; std::string bad;
    for (const std::string& id : prompts::ids()) {
      const std::string t = prompts::builtin(id);
      if (id.compare(0, 7, "claude.") == 0 && t.empty()) claudeAll = false;
      if (deck::session::utf16Length(t) > prompts::kMaxUnits) { fits = false; bad += id + " "; }
      if (t != deck::session::js::trim(t) || t.find('\r') != std::string::npos) { clean = false; bad += id + " "; }
    }
    check("prompts builtin: Claude has all 24; every built-in fits the cap a user's file has, and is as a file of it would be read (trimmed, no CR)", claudeAll && fits && clean && prompts::kMaxUnits == 20000, bad); }

  // ---------------------------------------------------------------- the user's files: the rules, one by one
  const std::string DIR = P("C:\\state\\prompts"), S = std::string(1, fake::sep());
  auto at = [&](const std::string& name) { return DIR + S + name; };
  { fake::Clock clock; fake::MemFiles files; files.clock = &clock; fake::Log log; prompts::Store st;
    double now = clock.t;
    auto look = [&] { now += prompts::kLookEveryMs; clock.t = now; st.look(DIR, files, now, &log); };
    // no folder at all
    st.look(DIR, files, now, &log);
    check("prompts store: no folder = no file: every id is its built-in, the meta's prompts is {} (an object)",
      st.overrides() == json::object() && st.overrides().is_object() && st.text("claude.pause.deck") == pausePromptText("deck") && st.text("gemini.end-busy").empty() && st.text("nonsense").empty() && !st.has("claude.pause.deck") && log.lines.empty(), st.overrides().dump());
    // BOM, CR LF, trimmed
    files.put(at("claude.pause.deck.txt"), "\xEF\xBB\xBF\r\n  \t PAUSE: mine.\r\nWrite {pauseFile} now.\r\n\r\nSecond part.  \r\n\r\n");
    st.look(DIR, files, now + 100, &log);
    check("prompts store: looked at again at most every 5 s: a call sooner does nothing", st.looks() == 1 && !st.has("claude.pause.deck") && st.overrides().empty(), std::to_string(st.looks()));
    look();
    const std::string mine = "PAUSE: mine.\nWrite {pauseFile} now.\n\nSecond part.";
    check("prompts store: a user's file wins - UTF-8, its BOM dropped, CR LF read as LF, trimmed; the placeholders are left for the deck to fill",
      st.looks() == 2 && st.has("claude.pause.deck") && st.text("claude.pause.deck") == mine, json(st.text("claude.pause.deck")).dump());
    check("prompts store: the meta's prompts holds ONLY the ids with a file in force; every other id is still its built-in",
      st.overrides() == json{ { "claude.pause.deck", mine } } && st.text("claude.pause.pc") == pausePromptText("pc") && st.text("gemini.pause.deck") == pauseGeminiText("deck"), st.overrides().dump());
    check("prompts store: the log says a file is used, once", log.count("claude.pause.deck.txt found: the user's own text is used for claude.pause.deck (" + std::to_string(mine.size()) + " characters)") == 1 && log.lines.size() == 1, log.all());
    // JavaScript's trim (a no-break space, a line separator), a lone CR kept inside, LF kept
    files.put(at("claude.end.txt"), "\xC2\xA0\xE2\x80\xA8 /my-end\rsame line\nnext \xE2\x80\xA9\xEF\xBB\xBF\n");
    // empty, and only white space = no file
    files.put(at("claude.compact.txt"), "");
    files.put(at("claude.carry-on.txt"), "\xEF\xBB\xBF \r\n\t\r\n");
    // a provider with no built-in for a prompt gets one from a file
    files.put(at("gemini.end-busy.txt"), "Close out now.");
    // names that are not <a known id>.txt
    files.put(at("notes.txt"), "not a prompt");
    files.put(at("README.txt"), "the deck's own");
    files.put(at("claude.pause.deck.md"), "wrong ending");
    files.put(at("claude.pause.deck.txt.bak"), "a backup");
    files.put(at("claude.pause.nonsense.txt"), "no such reason");
    files.put(at("Claude.Pause.PC.txt"), "ids are lower case");
    files.put(at("claude.resume.deck.TXT"), "the ending too");
    files.put(at("codex.end"), "no ending");
    files.put(at(".txt"), "no name");
    files.put(at("defaults") + S + "claude.resume.pc.txt", "a reference copy is never read");
    files.put(at("sub") + S + "claude.resume.wifi.txt", "no subfolders");
    files.dirs.insert(fake::norm(at("claude.resume.account.txt")));   // a FOLDER named like a prompt
    look();
    check("prompts store: trimmed as JavaScript trims (a no-break space, U+2028, U+2029, a BOM at the end); what is inside stays",
      st.text("claude.end") == "/my-end\rsame line\nnext", json(st.text("claude.end")).dump());
    check("prompts store: empty after that = no file (an empty one, one of white space only)", !st.has("claude.compact") && st.text("claude.compact") == kCompact && !st.has("claude.carry-on") && st.text("claude.carry-on") == kCarryOn);
    check("prompts store: a user's file gives a provider a prompt it has no built-in for", prompts::builtin("gemini.end-busy").empty() && st.text("gemini.end-busy") == "Close out now." && st.overrides()["gemini.end-busy"] == "Close out now.");
    check("prompts store: a name that is not <a known id>.txt is ignored, never an error - other names, other endings, another case, a subfolder, the defaults folder, a folder named like a prompt",
      st.overrides() == json{ { "claude.pause.deck", mine }, { "claude.end", "/my-end\rsame line\nnext" }, { "gemini.end-busy", "Close out now." } }
      && st.text("claude.resume.pc") == resumePromptText("pc") && st.text("claude.resume.wifi") == resumePromptText("wifi") && st.text("claude.resume.account") == resumePromptText("account")
      && st.text("claude.resume.deck") == resumePromptText("deck") && st.text("claude.pause.pc") == pausePromptText("pc"), st.overrides().dump());

    // one listing a look; a file is read again only when its size or its time changed
    files.own.clear(); files.watch = true;
    look();
    check("prompts store: a look is ONE listing, and a stat for each <known id>.txt in it - nothing else is touched (not README.txt, not defaults, not the other names)",
      calls(files, "list") == 1 && files.own[0] == "list " + fake::norm(DIR) && calls(files, "stat") == 6 && files.ownIn(at("defaults")) == 0 && files.ownIn(at("README.txt")) == 0 && files.ownIn(at("notes.txt")) == 0 && files.ownIn(at("sub")) == 0,
      json(files.own).dump());
    check("prompts store: ...and a file whose size and time are as they were is not read again", calls(files, "read") == 0, json(files.own).dump());
    const double t0 = files.files[fake::norm(at("claude.end.txt"))].mtime;
    files.files[fake::norm(at("claude.end.txt"))].data = "\xC2\xA0\xE2\x80\xA8 /MY-END\rsame line\nnext \xE2\x80\xA9\xEF\xBB\xBF\n";   // the same size, the same time
    files.own.clear(); look();
    check("prompts store: (the same size and the same time: taken as unchanged)", calls(files, "read") == 0 && st.text("claude.end") == "/my-end\rsame line\nnext");
    files.files[fake::norm(at("claude.end.txt"))].mtime = t0 + 1;                                  // its time moved
    files.own.clear(); look();
    check("prompts store: its time changed -> that file alone is read again", calls(files, "read") == 1 && std::count(files.own.begin(), files.own.end(), "read " + fake::norm(at("claude.end.txt"))) == 1 && st.text("claude.end") == "/MY-END\rsame line\nnext", json(files.own).dump());
    files.put(at("claude.end.txt"), "/other", t0 + 1);                                             // its size changed, the time did not
    files.own.clear(); look();
    check("prompts store: its size changed -> read again", calls(files, "read") == 1 && st.text("claude.end") == "/other" && log.count("claude.end.txt changed: the user's own text is used for claude.end (6 characters)") == 1, log.all());
    files.watch = false;

    // a removed file stops counting at the next look
    files.remove(at("claude.end.txt"));
    check("prompts store: a removed file still counts until the next look", st.text("claude.end") == "/other");
    look();
    check("prompts store: ...and stops counting at it: the built-in again; the log says so", !st.has("claude.end") && st.text("claude.end") == "/end-session" && !st.overrides().contains("claude.end") && log.count("claude.end.txt is gone: the built-in text is used") == 1, log.all());
    files.remove(at("gemini.end-busy.txt")); look();
    check("prompts store: ...a prompt that only the file gave is off again", st.text("gemini.end-busy").empty() && log.count("gemini.end-busy.txt is gone: this prompt has no built-in text: it stays off") == 1, log.all());
    files.put(at("claude.pause.deck.txt"), "  \r\n"); look();
    check("prompts store: a file emptied is no file", !st.has("claude.pause.deck") && st.text("claude.pause.deck") == pausePromptText("deck") && st.overrides().empty() && log.count("claude.pause.deck.txt is empty now: the built-in text is used") == 1, log.all());

    // the cap: 20,000 UTF-16 units, counted after the trim; over it = ignored, said once per change of the file
    const size_t lines0 = log.lines.size();
    files.put(at("claude.compact.txt"), "  " + std::string(20000, 'x') + "\r\n");
    files.put(at("claude.carry-on.txt"), std::string(20001, 'x'));
    files.put(at("claude.end.txt"), repeat("\xF0\x9F\x98\x80", 10000));           // 10,000 characters outside the BMP: 20,000 units
    files.put(at("claude.end-busy.txt"), repeat("\xF0\x9F\x98\x80", 10000) + "x");  // 20,001
    look();
    check("prompts store: exactly 20,000 units is taken (counted after the trim; a character outside the BMP counts two)",
      st.text("claude.compact") == std::string(20000, 'x') && st.text("claude.end") == repeat("\xF0\x9F\x98\x80", 10000));
    check("prompts store: over 20,000 = ignored: the built-in is used, and the file is not in the meta",
      !st.has("claude.carry-on") && st.text("claude.carry-on") == kCarryOn && !st.has("claude.end-busy") && st.text("claude.end-busy") == kEndBusy && st.overrides().size() == 2);
    const std::string tooLong = "claude.carry-on.txt is too long (20001 characters; 20000 at most): ignored, the built-in text is used";
    check("prompts store: ...and the log says so", log.count(tooLong) == 1 && log.count("claude.end-busy.txt is too long (20001 characters; 20000 at most)") == 1 && log.lines.size() == lines0 + 4, log.all().substr(log.all().size() > 800 ? log.all().size() - 800 : 0));
    look(); look(); look();
    check("prompts store: ...ONCE: the looks after it, the file unchanged, say nothing", log.count(tooLong) == 1 && log.lines.size() == lines0 + 4);
    files.put(at("claude.carry-on.txt"), std::string(20002, 'y')); look(); look();
    check("prompts store: ...and once more when that file changes and is still too long", log.count("claude.carry-on.txt is too long (20002 characters; 20000 at most)") == 1 && log.count("claude.carry-on.txt is too long") == 2 && log.lines.size() == lines0 + 5, log.all().substr(log.all().size() > 600 ? log.all().size() - 600 : 0));
    files.put(at("claude.carry-on.txt"), "Carry on, in my words."); look();
    check("prompts store: ...shortened: taken", st.text("claude.carry-on") == "Carry on, in my words.");
    files.put(at("gemini.prep-busy.park.txt"), std::string(30000, 'z')); look();
    check("prompts store: a file too long for a prompt with no built-in: said as that", log.count("gemini.prep-busy.park.txt is too long (30000 characters; 20000 at most): ignored, this prompt has no built-in text: it stays off") == 1 && st.text("gemini.prep-busy.park").empty(), log.all().substr(log.all().size() > 300 ? log.all().size() - 300 : 0));

    // a file over 1 MB is over the cap whatever it holds: never read (and never read again), said once
    { const std::string big = std::string(1024 * 1024 + 1, ' ') + "x"; files.put(at("claude.prep.park.txt"), big); const size_t l = log.lines.size(); look(); look();
      check("prompts store: a file over 1 MB is ignored unread, said once", !st.has("claude.prep.park") && st.text("claude.prep.park") == prompts::builtin("claude.prep.park") && log.lines.size() == l + 1 && log.count("claude.prep.park.txt is too long (1048578 bytes; 20000 characters at most): ignored, the built-in text is used") == 1, log.lines.back());
      files.remove(at("claude.prep.park.txt")); look(); }

    // a pause or resume text the deck could not follow (it reads PAUSE: / RESUME: off the session's transcript): said in the log
    files.put(at("gemini.pause.wifi.txt"), "Stop now, the network drops."); files.put(at("gemini.resume.wifi.txt"), "RESUME: the network is back."); look();
    check("prompts store: a pause text that does not start with PAUSE: is used, and the log warns; one that starts right has no warning",
      st.text("gemini.pause.wifi") == "Stop now, the network drops." && log.count("gemini.pause.wifi.txt found: the user's own text is used for gemini.pause.wifi (28 characters). It does not start with \"PAUSE:\": the deck will not see it as a PAUSE prompt") == 1
      && log.count("gemini.resume.wifi.txt found: the user's own text is used for gemini.resume.wifi (28 characters)") == 1 && log.count("as a RESUME prompt") == 0, log.all().substr(log.all().size() > 400 ? log.all().size() - 400 : 0));
    // bytes that are not UTF-8: read as Node reads them, and the meta can still be written
    files.put(at("codex.end.txt"), std::string("End \xFF it \xC3") + "\n"); look();
    std::string dumped; bool threw = false;
    try { dumped = st.overrides().dump(); } catch (const std::exception&) { threw = true; }
    check("prompts store: bytes that are not UTF-8 become U+FFFD (the meta stays writable)", !threw && st.text("codex.end") == "End \xEF\xBF\xBD it \xEF\xBF\xBD", json(st.text("codex.end")).dump());

    // without a log nothing is said and nothing breaks; another folder is another set of files
    prompts::Store quiet; quiet.look(DIR, files, now, nullptr);
    check("prompts store: with no log it reads the same", quiet.overrides() == st.overrides());
    const std::string OTHER = P("C:\\other\\prompts");
    files.put(OTHER + S + "claude.end.txt", "/elsewhere");
    quiet.look(OTHER, files, now, nullptr);
    check("prompts store: another folder is looked at at once, and only its files count", quiet.overrides() == json{ { "claude.end", "/elsewhere" } }, quiet.overrides().dump());
    // a file that cannot be read this time keeps what was read before
    struct Locked : fake::MemFiles { std::string locked; bool read(const std::string& p, std::string& out) override { if (fake::norm(p) == locked) { out.clear(); return false; } return fake::MemFiles::read(p, out); } } lf;
    lf.clock = &clock; lf.put(at("claude.end.txt"), "/first");
    prompts::Store ls; ls.look(DIR, lf, now, nullptr);
    lf.put(at("claude.end.txt"), "/second, longer"); lf.locked = fake::norm(at("claude.end.txt"));
    ls.look(DIR, lf, now + 5000, nullptr);
    const bool kept = ls.text("claude.end") == "/first";
    lf.locked.clear(); ls.look(DIR, lf, now + 10000, nullptr);
    check("prompts store: a file that cannot be read at one look stays as it was last read, and is read at the next", kept && ls.text("claude.end") == "/second, longer", ls.text("claude.end"));
  }

  // ---------------------------------------------------------------- the reference copies
  { fake::Clock clock; fake::MemFiles files; files.clock = &clock; prompts::Store st;
    const std::string DEF = at("defaults");
    files.put(at("claude.pause.deck.txt"), "PAUSE: mine.", 5);
    files.put(at("notes.txt"), "my notes", 6);
    st.writeDefaults(DIR, files);
    size_t wrote = 0, blank = 0; bool exact = true, noneBlank = true;
    for (const std::string& id : prompts::ids()) {
      const std::string f = DEF + S + id + ".txt", b = prompts::builtin(id);
      if (b.empty() || prompts::builtinTemplate(id).empty()) { blank++; if (files.has(f)) noneBlank = false; continue; }
      wrote++; if (files.get(f) != prompts::builtinTemplate(id)) exact = false;
    }
    check("prompts defaults: prompts/defaults/<id>.txt for every id whose built-in is not blank, holding exactly its TEMPLATE; none for a blank one",
      exact && noneBlank && wrote + blank == 96 && files.list(DEF).size() == wrote && ((wrote == 24 + 19 + 19 + 18 && files.get(DEF + S + "grok.list.stop.txt") == grokprompts::list("stop") && files.get(DEF + S + "codex.list.note.txt") == codexprompts::list("note") && files.get(DEF + S + "codex.list.stop.txt") == codexprompts::list("stop")
        && files.get(DEF + S + "codex.pause.deck.txt").find("{stopList}") != std::string::npos))
      && files.get(DEF + S + "claude.pause.deck.txt").find("({stopList})") != std::string::npos, std::to_string(wrote) + " written, " + std::to_string(blank) + " blank");
    check("prompts defaults: README.txt beside them - the ids, the two placeholders, how to change a prompt and how to go back",
      files.get(at("README.txt")) == prompts::readme() && prompts::readme().find("{pauseFile}") != std::string::npos && prompts::readme().find("{restartedAt}") != std::string::npos
      && prompts::readme().find("copy the file from defaults" + S + " up one level") != std::string::npos && prompts::readme().find("Delete your file to go back") != std::string::npos
      && prompts::readme().find("  * claude.pause.deck\n") != std::string::npos && prompts::readme().find("    gemini.end-busy\n") != std::string::npos && prompts::readme().find("codex.end-busy\n") != std::string::npos
      && prompts::readme().find("{stopList}") != std::string::npos && prompts::readme().find("{noteList}") != std::string::npos && prompts::readme().find("{restoreList}") != std::string::npos
      && prompts::readme().find("codex.list.stop.txt      at the end: , Slack watches\n") != std::string::npos && prompts::readme().find("  * codex.list.note\n") != std::string::npos, prompts::readme().substr(0, 300));
    check("prompts defaults: nothing else is written directly under prompts/, and a file of the user's is not touched",
      files.list(DIR) == std::vector<std::string>{ "README.txt", "claude.pause.deck.txt", "defaults", "notes.txt" } && files.get(at("claude.pause.deck.txt")) == "PAUSE: mine." && files.files[fake::norm(at("claude.pause.deck.txt"))].mtime == 5
      && files.files[fake::norm(at("notes.txt"))].mtime == 6, json(files.list(DIR)).dump());
    // the same content is not written again
    const double first = clock.t; clock.t += 60000;
    st.writeDefaults(DIR, files);
    bool untouched = files.files[fake::norm(at("README.txt"))].mtime == first;
    for (const std::string& name : files.list(DEF)) if (files.files[fake::norm(DEF + S + name)].mtime != first) untouched = false;
    check("prompts defaults: a second start writes nothing (each file only when its content differs)", untouched);
    // ...a copy that was edited or deleted, and a README that is another build's, are put back
    files.put(DEF + S + "claude.end.txt", "/edited"); files.remove(DEF + S + "claude.compact.txt"); files.put(at("README.txt"), "old words");
    clock.t += 60000;
    st.writeDefaults(DIR, files);
    check("prompts defaults: a reference copy that differs or is missing is written again, and only that one",
      files.get(DEF + S + "claude.end.txt") == "/end-session" && files.get(DEF + S + "claude.compact.txt") == kCompact && files.get(at("README.txt")) == prompts::readme()
      && files.files[fake::norm(DEF + S + "claude.end.txt")].mtime == clock.t && files.files[fake::norm(DEF + S + "claude.carry-on.txt")].mtime == first
      && files.get(at("claude.pause.deck.txt")) == "PAUSE: mine." && files.files[fake::norm(at("claude.pause.deck.txt"))].mtime == 5);
    // the store never reads the reference copies: with every default in place, only the user's file counts
    files.own.clear(); files.watch = true;
    st.look(DIR, files, clock.t, nullptr);
    check("prompts defaults: a look never reads them - only the user's own file counts", st.overrides() == json{ { "claude.pause.deck", "PAUSE: mine." } } && files.ownIn(DEF) == 0 && calls(files, "list") == 1 && calls(files, "read") == 1, json(files.own).dump());
    files.watch = false;
  }

  // ---------------------------------------------------------------- the three lists
  auto has = [](const std::string& s, const std::string& what) { return s.find(what) != std::string::npos; };
  auto stray = [&](const std::string& s) { return has(s, "{stopList}") || has(s, "{noteList}") || has(s, "{restoreList}"); };
  auto countOf = [](const std::string& s, const std::string& what) { size_t n = 0; for (size_t i = s.find(what); i != std::string::npos; i = s.find(what, i + what.size())) n++; return n; };
  auto lineCount = [&](const std::string& s) { return countOf(s, "\n") + 1; };
  // ---- a template filled in: one pass, a line of an empty list left out, nothing else touched
  { const prompts::Lists l = { "A {noteList} $1", "", "R\nR2" };
    check("prompts fillLists: each placeholder is its list, in one pass (a placeholder inside a list stays as it is; a list may have two lines)",
      prompts::fillLists("x {stopList}, {stopList} y\n{restoreList}", l) == "x A {noteList} $1, A {noteList} $1 y\nR\nR2", json(prompts::fillLists("x {stopList}, {stopList} y\n{restoreList}", l)).dump());
    check("prompts fillLists: a line with the placeholder of an EMPTY list is left out whole, with its line break - the first, one inside, the last, also beside a list that is not empty",
      prompts::fillLists("{noteList}\na\n2. {stopList} and {noteList}\n\nb\n{noteList}", l) == "a\n\nb" && prompts::fillLists("only {noteList}", l).empty(), json(prompts::fillLists("{noteList}\na\n2. {stopList} and {noteList}\n\nb\n{noteList}", l)).dump());
    check("prompts fillLists: nothing else is changed - the steps keep their numbers, the other placeholders and braces, empty lines, spaces and a line break at the end stay",
      prompts::fillLists("1. a \n2. {noteList}\n3. {pauseFile} {restartedAt} {StopList} {stopList {} \n\n", l) == "1. a \n3. {pauseFile} {restartedAt} {StopList} {stopList {} \n\n" && prompts::fillLists("", l).empty() && prompts::fillLists("\n", l) == "\n"); }
  // ---- the built-in templates
  { std::string bad; bool trip = true, clean = true, listed = true;
    for (const std::string& id : prompts::ids()) {
      const std::string p = id.substr(0, id.find('.')), b = prompts::builtin(id), t = prompts::builtinTemplate(id);
      const prompts::Lists l = { prompts::builtin(p + ".list.stop"), prompts::builtin(p + ".list.note"), prompts::builtin(p + ".list.restore") };
      if (prompts::isList(id)) { if (t != b) listed = false; continue; }
      if (prompts::fillLists(t, l) != b) { trip = false; bad += id + " "; }
      if (stray(b)) { clean = false; bad += id + " "; }
    }
    check("prompts templates: every one of them, filled with its provider's built-in lists, is the built-in text again, byte for byte", trip, bad);
    check("prompts templates: no built-in TEXT has a list placeholder left in it (Codex's table holds templates: none is sent unfilled)", clean, bad);
    check("prompts templates: a list's template is the list", listed); }
  { // Claude's: where its lists stand. The computed template is the text with the phrase replaced and nothing else
    const std::string stop = "background shell tasks, watchers, Monitors, loops, scheduled wakeups", note = std::string(DECK_PAUSE_CLAIMS) + "; " + DECK_PAUSE_SLACK_TS, restore = "Slack: for each channel listed, read only messages after the recorded ts, and handle them as you would have.";
    check("prompts lists: Claude's built-in ones, the phrases of its pause and resume texts", prompts::builtin("claude.list.stop") == stop && prompts::builtin("claude.list.note") == note && prompts::builtin("claude.list.restore") == restore, prompts::builtin("claude.list.note"));
    bool right = true; std::string bad;
    for (const std::string& k : kinds) {
      const std::string tp = prompts::builtinTemplate("claude.pause." + k), tr = prompts::builtinTemplate("claude.resume." + k);
      if (countOf(tp, "{stopList}") != (k == "wifi" ? 0u : 1u) || countOf(tp, "{noteList}") != 1 || countOf(tp, "{restoreList}") != 0 || countOf(tr, "{restoreList}") != 1 || countOf(tr, "{stopList}") + countOf(tr, "{noteList}") != 0
        || has(tp, stop) || has(tp, note) || has(tr, restore) || !has(tp, "{pauseFile}")) { right = false; bad += k + " "; }
    }
    check("prompts lists: Claude's pause templates have {stopList} and {noteList} (the wifi one, whose stop step names network jobs only, no {stopList}), its resume templates {restoreList} - once each", right, bad);
    check("prompts lists: ...in their places, the pc text's longer list too", has(prompts::builtinTemplate("claude.pause.deck"), "you started ({stopList}). Touch") && has(prompts::builtinTemplate("claude.pause.pc"), "({stopList}, servers or jobs you launched on their own)")
      && has(prompts::builtinTemplate("claude.pause.deck"), "start it again; {noteList}; uncommitted") && has(prompts::builtinTemplate("claude.resume.deck"), "\n3. {restoreList}\n4. "), prompts::builtinTemplate("claude.pause.deck"));
    bool none = true; for (const std::string& id : prompts::ids()) if (id.compare(0, 7, "claude.") == 0 && !has(id, ".pause.") && !has(id, ".resume.") && stray(prompts::builtinTemplate(id))) none = false;
    check("prompts lists: no other text of Claude's has one", none); }
  { // Gemini's: with its own texts its own phrases, else (the public edition) Claude's with the words swapped
    bool right = true; std::string bad;
    for (const std::string& k : kinds) {
      const std::string tp = prompts::builtinTemplate("gemini.pause." + k), tr = prompts::builtinTemplate("gemini.resume." + k);
      if (countOf(tp, "{stopList}") != (k == "wifi" ? 0u : 1u) || countOf(tp, "{noteList}") != 1) { right = false; bad += "pause." + k + " "; }
      if (countOf(tr, "{restoreList}") != (k == "account" && !pub ? 0u : 1u)) { right = false; bad += "resume." + k + " "; }
    }
    check("prompts lists: Gemini's pause templates have {stopList} (not the wifi one) and {noteList}, its resume templates {restoreList} (not its own account text, which says it in other words)", right, bad);
    check("prompts lists: Gemini's built-in ones - its own phrases with its own texts, Claude's with the words swapped without them",
      pub ? prompts::builtin("gemini.list.stop") == "background tasks, watchers, loops" && prompts::builtin("gemini.list.note") == pauseForGemini(prompts::builtin("claude.list.note")) && prompts::builtin("gemini.list.restore") == prompts::builtin("claude.list.restore")
          : has(geminiprompts::pause("deck"), prompts::builtin("gemini.list.stop")) && has(geminiprompts::pause("deck"), prompts::builtin("gemini.list.note")) && has(geminiprompts::resume("deck"), prompts::builtin("gemini.list.restore")) && prompts::builtin("gemini.list.stop") != prompts::builtin("claude.list.stop"),
      prompts::builtin("gemini.list.stop")); }
  check("prompts lists: Codex's are its table's", prompts::builtin("codex.list.stop") == codexprompts::list("stop") && prompts::builtin("codex.list.note") == codexprompts::list("note")
    && prompts::builtin("codex.list.restore") == codexprompts::list("restore") && !prompts::builtin("codex.list.stop").empty() && !prompts::builtin("codex.list.note").empty() && !prompts::builtin("codex.list.restore").empty());
  { bool out = true; std::string bad;
    for (const std::string& k : kinds) {
      const std::string p = prompts::builtin("codex.pause." + k), tp = prompts::builtinTemplate("codex.pause." + k), q = prompts::builtin("codex.resume." + k), tq = prompts::builtinTemplate("codex.resume." + k);
      if (!has(p, "\n" + prompts::builtin("codex.list.note") + "\n") || lineCount(p) != lineCount(tp) || !has(q, "\n" + prompts::builtin("codex.list.restore") + "\n") || lineCount(q) != lineCount(tq) || !has(p, "Stop only " + prompts::builtin("codex.list.stop") + " still owned here.")) { out = false; bad += k + " "; }
    }
    check("prompts lists: Codex's three lists stand in its built-in texts, note and restore each on a line of its own", out, bad); }

  // ---- the user's own lists
  { fake::Clock clock; fake::MemFiles files; files.clock = &clock; fake::Log log; prompts::Store st;
    auto look = [&] { clock.t += prompts::kLookEveryMs; st.look(DIR, files, clock.t, &log); };
    // Slack for Codex, the README's example: three files, one line each
    const std::string stop = "jobs, watchers, delegated work and Slack watches", note = "for each Slack channel you were watching, the timestamp of the newest message you had read", restore = "for each Slack channel listed, read only the messages after its timestamp";
    files.put(at("codex.list.stop.txt"), stop + "\r\n"); files.put(at("codex.list.note.txt"), note); files.put(at("codex.list.restore.txt"), restore);
    look();
    bool right = true, meta = true; std::string bad;
    for (const std::string& k : kinds) {
      const std::string pid = "codex.pause." + k, rid = "codex.resume." + k, p = st.text(pid), q = st.text(rid);
      if (!has(p, "Stop only " + stop + " still owned here.") || !has(p, "\n" + note + "\n") || !has(q, "\n" + restore + "\n") || stray(p) || stray(q)) { right = false; bad += k + " "; }
      if (st.overrides().value(pid, std::string()) != p || st.overrides().value(rid, std::string()) != q) meta = false;
    }
    check("prompts lists: Slack for Codex - three list files change EVERY Codex pause and resume text", right, bad);
    check("prompts lists: ...and the meta's prompts carries each of them as finished text, and the two others the stop list stands in (park, end) - never a list id, nothing of the other providers",
      meta && st.overrides().size() == 10 && has(st.overrides()["codex.prep.park"], "Stop and verify only " + stop + " still owned here.") && has(st.overrides()["codex.end"], "Stop only " + stop + " this session still owns."), json(st.overrides()).dump().substr(0, 200));
    check("prompts lists: a list id's own text is the list; has() says whose it is", st.text("codex.list.note") == note && st.has("codex.list.note") && !st.has("codex.pause.deck") && st.text("claude.list.note") == prompts::builtin("claude.list.note"));
    check("prompts lists: the log names a list as any file", log.count("codex.list.stop.txt found: the user's own text is used for codex.list.stop (" + std::to_string(stop.size()) + " characters)") == 1, log.all());
    // the user's own prompt beside his lists: filled in where he wrote a placeholder, only there
    files.put(at("codex.pause.deck.txt"), "PAUSE: stop {stopList}.\nWrite {pauseFile}.\n- {noteList}"); files.put(at("codex.end.txt"), "Close now."); files.put(at("codex.prep-busy.park.txt"), "{restoreList}");
    look();
    check("prompts lists: a prompt of the user's has a list where he wrote its placeholder, and only there; {pauseFile} stays for the deck",
      st.text("codex.pause.deck") == "PAUSE: stop " + stop + ".\nWrite {pauseFile}.\n- " + note && st.text("codex.end") == "Close now." && st.text("codex.prep-busy.park") == restore && st.overrides()["codex.pause.deck"] == st.text("codex.pause.deck"), st.text("codex.pause.deck"));
    // the lists gone: the lines of the empty ones go from the user's prompt too
    files.remove(at("codex.list.note.txt")); files.remove(at("codex.list.restore.txt")); files.remove(at("codex.list.stop.txt"));
    look();
    check("prompts lists: the files gone -> the built-in lists again (the log says so)",
      st.text("codex.pause.deck") == "PAUSE: stop " + prompts::builtin("codex.list.stop") + ".\nWrite {pauseFile}.\n- " + prompts::builtin("codex.list.note") && st.text("codex.prep-busy.park") == prompts::builtin("codex.list.restore") && st.overrides().size() == 3
      && log.count("codex.list.stop.txt is gone: the built-in list is used") == 1, json(st.overrides()).dump() + log.all());
  }
  { // Claude's: one changed list reaches the four pause texts; the built-in list in a file changes nothing
    fake::Clock clock; fake::MemFiles files; files.clock = &clock; fake::Log log; prompts::Store st;
    auto look = [&] { clock.t += prompts::kLookEveryMs; st.look(DIR, files, clock.t, &log); };
    files.put(at("claude.list.note.txt"), "each Teams chat you were reading, and how far"); look();
    bool right = true; for (const std::string& k : kinds) { const std::string t = st.text("claude.pause." + k); if (!has(t, "; each Teams chat you were reading, and how far; ") || has(t, "role or claim you hold") || st.overrides().value("claude.pause." + k, std::string()) != t) right = false; }
    check("prompts lists: a user's claude.list.note changes the four Claude pause texts, and only those", right && st.overrides().size() == 4 && st.text("claude.resume.deck") == resumePromptText("deck") && st.text("gemini.pause.deck") == pauseGeminiText("deck"), json(st.overrides()).dump().substr(0, 300));
    files.put(at("claude.list.note.txt"), prompts::builtin("claude.list.note")); files.put(at("claude.pause.pc.txt"), prompts::builtinTemplate("claude.pause.pc") + "\n"); files.put(at("claude.end.txt"), "/end-session"); look();
    check("prompts lists: a file that says what the built-in says (a copy of defaults/) changes nothing: the meta's prompts is {}", st.overrides() == json::object() && st.has("claude.pause.pc") && st.text("claude.pause.pc") == pausePromptText("pc"), json(st.overrides()).dump().substr(0, 200));
    // the cap holds for the filled text as well: the built-in is used, said once
    files.put(at("claude.list.note.txt"), std::string(19900, 'n')); look();
    const std::string units = std::to_string(deck::session::utf16Length(prompts::builtin("claude.pause.deck")) - deck::session::utf16Length(prompts::builtin("claude.list.note")) + 19900);
    check("prompts lists: a text over 20,000 only once its lists are in = the built-in text, and the log says so",
      st.text("claude.pause.deck") == pausePromptText("deck") && st.overrides().empty() && log.count("claude.pause.deck is too long with its lists filled in (" + units + " characters; 20000 at most): ignored, the built-in text is used") == 1, log.all().substr(0, 900));
    const size_t n0 = log.lines.size(); look(); look();
    files.put(at("claude.end.txt"), "/mine"); look();
    check("prompts lists: ...once, however many looks follow, another file's change among them", log.lines.size() == n0 + 1 && st.overrides() == json{ { "claude.end", "/mine" } }, log.all().substr(0, 900));
  }
  { // an empty list in every prompt: none of the 96 keeps a line of it, or a placeholder
    bool right = true; std::string bad;
    for (const std::string& id : prompts::ids()) {
      if (prompts::isList(id)) continue;
      const std::string t = prompts::builtinTemplate(id), e = prompts::fillLists(t, prompts::Lists());
      std::string wantText; bool any = false;                          // the template's lines that have no placeholder, joined
      for (size_t i = 0; i <= t.size();) { size_t j = t.find('\n', i); if (j == std::string::npos) j = t.size(); const std::string l = t.substr(i, j - i); if (!stray(l)) { if (any) wantText += "\n"; wantText += l; any = true; } i = j + 1; }
      if (stray(e) || e != wantText) { right = false; bad += id + " "; }
    }
    check("prompts lists: every list empty - in none of the 96 is a line of one left, or a stray placeholder; every other line is as it was", right, bad); }
}
