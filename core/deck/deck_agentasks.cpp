// core/deck/deck_agentasks.cpp - ask pages from Codex and Grok tiles (row 3.3, 2026-12-17; decided for the user: the deck
// also scans the tile's own folder). A Codex session may write only inside its own folders, and a Grok session asks
// before each write outside them, so their ask-page skill (skills-codex/ask-page, skills-grok/ask-page) writes its page
// and its state into <the tile's start folder>/.flight-deck/asks/ - the folder CLAUDE_DECK_ASKS names, set at every
// start - with the tile's id (CLAUDE_DECK_TILE) in the state. The feed reads each running tile's folder with the state
// folder, beside the main thread (asks.hpp AskAgentDir); the deck makes nothing there. A page is filed under the
// session of the tile its state names, so the ask mark, F7, the asks tile and Done work as for a Claude or Gemini tile;
// Done saves the answers beside the page and types one line through the kind's own held-prompt path.
#include "deck_impl.hpp"

namespace deck { namespace core {

using D = Deck::Impl;

const char* const kAgentAsksEnv = "CLAUDE_DECK_ASKS";
const char* const kAgentAsksReader = "your ask-page skill (it is the JSON file beside the page)";

std::string D::agentAsksDir(const std::string& cwd) { return joinPath(joinPath(sm.env->resolvePath(cwd), ".flight-deck"), "asks"); }

std::string D::agentAskSession(const Tile& t) const {
  if (t.s.kind == "codex") return lowerAscii(t.codexSession);
  if (t.s.kind == "grok") return lowerAscii(t.grokSession);
  return std::string();
}

// The folders of the RUNNING Codex and Grok tiles, one entry a folder with every tile that runs in it (each tile by its
// id, to its session): set before each look. A closed tile's folder is not read; its pages leave the feed.
void D::syncAgentAsks() {
  if (!asks) return;
  std::vector<AskAgentDir> dirs;
  for (const auto& tp : tiles) {
    const Tile& t = *tp;
    if ((t.s.kind != "codex" && t.s.kind != "grok") || !t.pty) continue;
    const std::string dir = agentAsksDir(t.s.cwd);
    AskAgentDir* at = nullptr;
    for (AskAgentDir& d : dirs) if (lowerAscii(d.dir) == lowerAscii(dir)) at = &d;
    if (!at) { dirs.push_back({ dir, t.s.kind, {} }); at = &dirs.back(); }
    at->tiles[t.s.id] = agentAskSession(t);
  }
  asks->setAgentDirs(std::move(dirs));
}

}}  // namespace deck::core
