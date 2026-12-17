// core/deck/deck_programs.cpp - the four programs on Deck::Impl (2026-12-17, release 41 "any AI"; the user: "someone might
// download this and ... never actually use Claude"). Where Claude Code, agy, Codex and Grok are (platform::find*), what
// Settings > Providers says about where the deck looked, and Claude's own absence: with no Claude on the computer the
// deck offers no Claude square, palette row or "move every session" (meta claudeFound) and writes nothing of Claude's
// (the keyword file, ~/.claude, the ask pages' folder when no other kind can use it) until Claude is there or the person
// adds an account. A later install shows within a minute, or at once when Settings opens.
//
// Nothing here runs a program: a stat a place (platform.hpp). A deck whose shell did not ask it to look for Claude
// (opt.claudeLookup off: a test's deck, a shell of an earlier build) counts Claude as found and starts opt.claudeExe.
#include "deck_impl.hpp"
#include "platform.hpp"

namespace deck { namespace core {

using D = Deck::Impl;

const char* const kNoClaude = "Claude Code is not installed on this computer (Settings > Providers says where the deck looked; a path typed there is looked at first)";

static const char* overrideVar(const std::string& kind) {
  return kind == "claude" ? "CLAUDE_DECK_CLAUDE" : kind == "agy" ? "CLAUDE_DECK_AGY" : kind == "codex" ? "CLAUDE_DECK_CODEX" : kind == "grok" ? "CLAUDE_DECK_GROK" : "";
}

// the override (a test's CLAUDE_DECK_<X>; Claude's also the shell's own --claude), then the path typed in Settings >
// Providers (settings.programs.<kind>), then the program's own places, then the PATH
platform::Found D::lookFor(const std::string& kind) {
  std::string over = sm.env->get(overrideVar(kind));
  if (kind == "claude" && !opt.claudeOverride.empty()) over = opt.claudeOverride;
  const json& typed = js::get(js::get(settings, "programs"), kind.c_str());
  platform::Found f = platform::findProgram(kind, *sm.env, *sm.files, over, typed.is_string() ? typed.get<std::string>() : std::string());
  found[kind] = f;
  return f;
}

// Claude looked for again (Settings opened, the minute's watch, a saved path). Found now where it was not: the keyword
// file gets its first row as at a first start (explicitAccounts), and the views their squares.
bool D::claudeRecheck() {
  if (!opt.claudeLookup) return true;
  const std::string was = claudeExePath;
  claudeExePath = lookFor("claude").path;
  if (claudeExePath != was) {
    logEvent("claude", claudeExePath.empty() ? std::string("Claude Code is gone: no Claude squares") : "found " + claudeExePath);
    loadAccounts();                           // (a deck that may not write the keyword file shows the standard folder's row only while Claude is here)
    if (!claudeExePath.empty()) { explicitAccounts(); refreshAccounts(); if (asks) asks->writeDeckFile(); }
    pushMetaSoon();
  }
  return !claudeExePath.empty();
}

// every minute while Claude is missing: a stat or a few (its places and the PATH's folders), on the main thread like
// the other rechecks; nothing at all while it is there
void D::claudeWatch() {
  if (!opt.claudeLookup) return;
  setTimer(60000, [this] { if (claudeExePath.empty()) claudeRecheck(); }, 60000);
}

// a kind whose sessions can use the ask pages is on this computer: Claude (its skill), Gemini and Codex (theirs).
// None = the ask feed writes nothing (its folder is the ask-page skill's, which no session here can run).
bool D::askKindFound() const { return claudeFound() || !agyExePath.empty() || !codexExePath.empty() || !grokExePath.empty(); }   // (Grok: its own skill, skills-grok, row 3.3)

// getSettings `programs`: each kind as last looked for. found / path / looked (the places in order, in words) /
// typed (what Settings holds) / typedMissing (a typed path that is not a program). A deck that does not look for Claude
// says found true with no places.
json D::programsView() {
  json out = json::object();
  for (const char* k : { "claude", "agy", "codex", "grok" }) {
    const std::string kind = k;
    const json& typed = js::get(js::get(settings, "programs"), k);
    if (kind == "claude" && !opt.claudeLookup) { out[k] = { { "found", true }, { "path", opt.claudeExe }, { "looked", json::array() }, { "typed", typed.is_string() ? typed : json("") }, { "typedMissing", false } }; continue; }
    auto it = found.find(kind);
    const platform::Found f = it != found.end() ? it->second : platform::Found();
    json looked = json::array(); for (const std::string& l : f.looked) looked.push_back(l);
    out[k] = { { "found", !f.path.empty() }, { "path", f.path }, { "looked", looked }, { "typed", typed.is_string() ? typed : json("") }, { "typedMissing", f.typedMissing } };
  }
  return out;
}

}}  // namespace deck::core
