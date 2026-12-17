// core/test/deck/pause_test.cpp - core/deck/pause.hpp against what the REAL lib/pause.js answered:
// core/test/fixtures/deck/pause.json, written by core/test/deck/gen-pause.js. The four reasons' PAUSE and RESUME texts
// (2026-12-01; "the Claude Deck" in the JS reads as this build's DECK_EDITION_THE), cleanKind, and every op of the
// scripted runs replayed on Pauses: what it returned, then each tile's view, saved mark, reason, canResume, talking.
#include "t.hpp"
#include "../../deck/pause.hpp"

void testPauseRules(const std::string& fixtures);

namespace {
std::string asEdition(std::string s) {
  const std::string from = "the Claude Deck", to = DECK_EDITION_THE;
  for (size_t at = s.find(from); at != std::string::npos; at = s.find(from, at + to.size())) s.replace(at, from.size(), to);
  return s;
}
deck::core::Pauses::View viewOf(const json& v) {
  deck::core::Pauses::View o;
  o.id = v.value("id", std::string()); o.running = v.value("running", false); o.ready = v.value("ready", false);
  o.status = v.value("status", std::string()); o.statusAt = v.contains("statusAt") && v["statusAt"].is_number() ? v["statusAt"].get<double>() : 0;
  o.hasText = v.contains("lastText") && v["lastText"].is_string(); if (o.hasText) o.lastText = v["lastText"].get<std::string>();
  o.lastAssistantAt = v.contains("lastAssistantAt") && v["lastAssistantAt"].is_number() ? v["lastAssistantAt"].get<double>() : 0;
  if (v.contains("prompt") && v["prompt"].is_object()) { o.hasPrompt = true; o.promptKind = v["prompt"].value("kind", std::string()); o.promptAt = v["prompt"]["at"].get<double>(); }
  o.sid = v.contains("sid") && v["sid"].is_string() ? v["sid"].get<std::string>() : std::string();
  o.hold = v.value("hold", false);
  return o;
}
std::string s(const json& o, const char* k) { return o.contains(k) && o[k].is_string() ? o[k].get<std::string>() : std::string(); }
}

void testPauseRules(const std::string& fixtures) {
  if (!want("pause")) return;
  using namespace deck::core;
  const json f = loadFixture(fixtures, "pause");
  check("pause kinds", json(pauseKinds()) == f["kinds"]);
  for (const json& c : f["clean"]) check("pause cleanKind " + c["k"].dump(), json(pauseCleanKind(c["k"].get<std::string>())) == c["out"]);
  for (const std::string& k : pauseKinds()) {
    const std::string p = pausePromptText(k), r = resumePromptText(k);
    const std::string wp = asEdition(f["prompts"][k]["pause"].get<std::string>()), wr = asEdition(f["prompts"][k]["resume"].get<std::string>());
    size_t dp = 0; while (dp < p.size() && dp < wp.size() && p[dp] == wp[dp]) dp++;
    size_t dr = 0; while (dr < r.size() && dr < wr.size() && r[dr] == wr[dr]) dr++;
    check("pause PAUSE text: " + k, p == wp, "differs at " + std::to_string(dp) + ": " + p.substr(dp, 60) + " | want " + wp.substr(dp, 60));
    check("pause RESUME text: " + k, r == wr, "differs at " + std::to_string(dr) + ": " + r.substr(dr, 60) + " | want " + wr.substr(dr, 60));
  }
  // where a Gemini tile's pause file goes: beside the deck's folder, never in it (a deny on the deck's state must not stop it)
  check("pause Gemini's folder: beside the deck's own, named after it", agyPauseDirFor("C:\\Users\\x\\AppData\\Roaming\\claude-deck-native\\local") == joinPath(joinPath("C:\\Users\\x\\AppData\\Roaming", "flight-deck-pause"), "claude-deck-native"), agyPauseDirFor("C:\\Users\\x\\AppData\\Roaming\\claude-deck-native\\local"));
  check("pause Gemini's folder: not under the deck's folder", agyPauseDirFor("C:\\Users\\x\\AppData\\Roaming\\claude-deck-native\\local").find("claude-deck-native\\") == std::string::npos);
  check("pause Gemini's folder: a state folder too shallow keeps the deck's own", agyPauseDirFor("C:\\state") == joinPath("C:\\state", "pause"));
  check("pause Gemini's folder: a slash at the end of the folder changes nothing", agyPauseDirFor("D:\\x\\deck\\\\local") == agyPauseDirFor("D:\\x\\deck\\local") && agyPauseDirFor("D:\\x\\deck\\local\\") == agyPauseDirFor("D:\\x\\deck\\local")
    && agyPauseDirFor("D:\\x\\deck\\local") == joinPath(joinPath("D:\\x", "flight-deck-pause"), "deck"), agyPauseDirFor("D:\\x\\deck\\\\local"));
  check("pause Gemini's folder: a deck at a drive's root, or at a share's, keeps the deck's own (never the root itself)", agyPauseDirFor("C:\\deck\\local") == joinPath("C:\\deck\\local", "pause")
    && agyPauseDirFor("\\\\srv\\share\\local") == joinPath("\\\\srv\\share\\local", "pause"), agyPauseDirFor("C:\\deck\\local") + " | " + agyPauseDirFor("\\\\srv\\share\\local"));
  // Gemini's OWN texts (2026-12-09): what a Gemini tile is typed, byte for byte the JS's, and what the deck reads back
  // still holds of them. The public edition has none (gemini_prompts.hpp is empty there): the swapped wording below.
  if (!deck::edition::kPublic && f.contains("geminiOwn") && f["geminiOwn"].value("has", false)) {
    const json& g = f["geminiOwn"];
    for (const std::string& k : pauseKinds()) {
      const std::string p = pauseGeminiText(k), r = resumeGeminiText(k);
      check("pause Gemini's own PAUSE text: " + k, p == g["pause"][k].get<std::string>(), p.substr(0, 120));
      check("pause Gemini's own RESUME text: " + k, r == g["resume"][k].get<std::string>(), r.substr(0, 120));
      check("pause Gemini's own texts keep what the deck needs: " + k, p.compare(0, 6, "PAUSE:") == 0 && r.compare(0, 7, "RESUME:") == 0 && p.find("{pauseFile}") != std::string::npos && r.find("{pauseFile}") != std::string::npos
        && pausePausedLine("PAUSED 0deed39d - C:/x/y.md") && p.find("PAUSED <") != std::string::npos && r.find("RESUMED <") != std::string::npos && r.find("not paused") != std::string::npos);
    }
    for (auto it = g["prep"].begin(); it != g["prep"].end(); ++it) check("pause Gemini's Prepare for compaction text: " + it.key(), std::string(geminiprompts::prep(it.key())) == it.value().get<std::string>());
    check("pause Gemini's End session text", std::string(geminiprompts::end()) == g["end"].get<std::string>());
    check("pause Gemini: an unknown reason falls back to the swapped wording", pauseGeminiText("nonsense") == pauseGeminiText("deck") && std::string(geminiprompts::prep("nonsense")).empty());
  }
  // a Gemini tile's wording (2026-12-08): the JS's forGemini over each text, and no word of Claude Code's own left in it
  for (const std::string& k : pauseKinds()) {
    const std::string p = pauseForGemini(pausePromptText(k)), r = pauseForGemini(resumePromptText(k));
    check("pause PAUSE text for Gemini: " + k, p == asEdition(f["gemini"][k]["pause"].get<std::string>()), p.substr(0, 200));
    check("pause RESUME text for Gemini: " + k, r == asEdition(f["gemini"][k]["resume"].get<std::string>()), r.substr(0, 200));
    std::string rest = p + r;
    const std::string ed = DECK_EDITION_THE;
    for (size_t at = rest.find(ed); at != std::string::npos; at = rest.find(ed, at)) rest.erase(at, ed.size());
    check("pause Gemini texts name no Claude tool: " + k, rest.find("Claude") == std::string::npos && rest.find("claude") == std::string::npos && rest.find("Monitors") == std::string::npos, rest.substr(0, 200));
  }
  check("pause: no reason = the deck restart's texts", std::string(pausePromptText()) == pausePromptText("deck") && std::string(resumePromptText()) == resumePromptText("deck"));
  // a Resume that cannot be typed (a blank RESUME text: a Codex tile in the public edition): the tile stays paused, and the
  // PAUSE that is still its newest prompt does not mark it again
  { Pauses ps; ps.pause("c", 1000, true, false, "", "C:/x.md", "sid", "deck"); ps.m["c"].state = "paused"; ps.resume("c", "", 2000, "C:/x.md", "sid");
    Pauses::View v; v.id = "c"; v.running = v.ready = v.hasText = v.hasPrompt = true; v.status = "idle"; v.lastText = "PAUSED Codex - C:/x.md"; v.lastAssistantAt = 1500; v.promptKind = "pause"; v.promptAt = 1000; v.sid = "sid";
    bool changed = false; const size_t first = ps.step({ v }, 3000, nullptr, changed).size(); ps.stay("c");
    const size_t again = ps.step({ v }, 4000, nullptr, changed).size();
    check("pause stay: a Resume that cannot be typed leaves the tile paused, asked once", first == 1 && again == 0 && !changed && ps.seen.empty() && ps.m["c"].state == "paused" && ps.canResume("c") && ps.fileOf("c") == "C:/x.md"); }
  for (const json& run : f["runs"]) {
    Pauses ps;
    const std::string name = run["name"].get<std::string>();
    int i = 0;
    for (const json& row : run["rows"]) {
      const json& op = row["op"];
      const std::string what = op["op"].get<std::string>(), tag = "pause run '" + name + "' op " + std::to_string(i++) + " " + what;
      json res = nullptr;
      if (what == "pause") {
        const bool hasBefore = op.contains("textBefore") && op["textBefore"].is_string();
        ps.pause(s(op, "id"), op["now"].get<double>(), op.value("untilRestart", false), hasBefore, hasBefore ? op["textBefore"].get<std::string>() : std::string(), s(op, "file"), s(op, "sid"), s(op, "kind"));
      } else if (what == "resume") {
        res = ps.resume(s(op, "id"), s(op, "kind"), op["now"].get<double>(), s(op, "file"), s(op, "sid"));
      } else if (what == "load") {
        ps.load(s(op, "id"), op["saved"], op.value("resumeAll", false));
      } else if (what == "step") {
        std::vector<Pauses::View> views; for (const json& v : op["views"]) views.push_back(viewOf(v));
        const bool settled = !(op.contains("settled") && op["settled"] == false);
        bool changed = false;
        const std::vector<std::string> resume = ps.step(views, op["now"].get<double>(), [settled](const std::string&) { return settled; }, changed);
        res = { { "resume", resume }, { "changed", changed }, { "seen", ps.seen }, { "cleared", ps.cleared } };
      }
      check(tag + " answer", res == row["res"], res.dump() + "  want " + row["res"].dump());
      for (const json& idj : run["ids"]) {
        const std::string id = idj.get<std::string>();
        const json got = { { "view", ps.view(id) }, { "saved", ps.saved(id) }, { "kind", ps.kindOf(id) }, { "canResume", ps.canResume(id) }, { "talking", ps.talking(id) } };
        check(tag + " tile " + id, got == row["tiles"][id], got.dump() + "  want " + row["tiles"][id].dump());
      }
    }
  }
}
