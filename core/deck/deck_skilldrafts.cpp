// core/deck/deck_skilldrafts.cpp - the deck's side of SKILL DRAFTS (skilldrafts.hpp; 0.9.12, 2026-12-27: "Stay
// read-only, and the deck gets an approve step in the next version"). Where the drafts are looked for, the look that
// marks a tile, and the three calls of Settings > Providers > Deck skills:
//   skillDraftRead({ kind, name, dir })              the text to read, written into the deck's own folder
//   skillDraftInstall({ kind, name, dir, hash })     the person's Install: only the draft as it was shown
//   skillDraftDiscard({ kind, name, dir, hash })     the person's Discard
// The list itself comes with deckSkills() (deck_skills.cpp: `drafts`), and all of them run where that runs: one at a
// time, on the shell's Worker where there is one. No session can make any of these calls: they are a screen's, with the
// Settings panel (a window of this deck, or a remote desk), never a phone's and never a tile's command.
//
// WHERE: the start folder of every Codex, Gemini and Grok tile of this deck (running or asleep), and the standard start
// folder of Codex and of Gemini where the program is found or its own folder (~/.codex, ~/.gemini) is there, so a draft
// outlives the tile that wrote it. A Claude session is not read: it writes its own skills folder already, under the
// person's own permission rules.
#include "deck_impl.hpp"
#include "agy.hpp"
#include "codex.hpp"
#include "skilldrafts.hpp"

namespace deck { namespace core {

using D = Deck::Impl;

const char* const kSkillDraftsEnv = "CLAUDE_DECK_SKILL_DRAFTS";
namespace {
const double kDraftsEveryMs = 20000;
// the kind of skills a tile's session reads ("" = not one whose drafts the deck takes)
std::string draftKind(const std::string& tileKind) { return tileKind == "agy" ? "gemini" : tileKind == "codex" || tileKind == "grok" ? tileKind : std::string(); }
}

std::string D::draftsDirOf(const std::string& cwd) { return joinPath(joinPath(sm.env->resolvePath(cwd), ".flight-deck"), skilldrafts::kFolder); }

// The tiles' folders are taken now (the deck's own thread); the standard folders are looked up when the answer is
// called, which is beside the main thread wherever there is a worker (two stats a kind).
std::function<std::vector<skilldrafts::Source>(Files&)> D::draftSources() {
  std::vector<skilldrafts::Source> fromTiles;
  for (const auto& tp : tiles) {
    const Tile& t = *tp;
    const std::string kind = draftKind(t.s.kind);
    if (kind.empty() || t.s.cwd.empty()) continue;
    const std::string dir = draftsDirOf(t.s.cwd);
    skilldrafts::Source* at = nullptr;
    for (skilldrafts::Source& s : fromTiles) if (s.kind == kind && lowerAscii(s.dir) == lowerAscii(dir)) at = &s;
    if (!at) { fromTiles.push_back({ dir, kind, {} }); at = &fromTiles.back(); }
    at->tiles.push_back({ t.s.id, boardTitle(t) });
  }
  const bool agyFound = !agyExePath.empty(), codexFound = !codexExePath.empty();
  const json agyS = agy::settingsOf(js::get(settings, "agy")), codexS = js::get(settings, "codex");
  const std::string homeDir = home, agyOwn = joinPath(home, ".gemini"), codexOwn = codexHomeFor(std::string());
  return [fromTiles, agyFound, codexFound, agyS, codexS, homeDir, agyOwn, codexOwn](Files& files) {
    const bool agyOn = agyFound || files.isDir(agyOwn), codexOn = codexFound || files.isDir(codexOwn);
    std::vector<skilldrafts::Source> out = fromTiles;
    const auto add = [&out](const std::string& kind, const std::string& folder) {
      if (folder.empty()) return;
      const std::string dir = joinPath(joinPath(folder, ".flight-deck"), skilldrafts::kFolder);
      for (const skilldrafts::Source& s : out) if (s.kind == kind && lowerAscii(s.dir) == lowerAscii(dir)) return;
      out.push_back({ dir, kind, {} });
    };
    if (agyOn) add("gemini", agy::startFolder(agyS, homeDir, files));
    if (codexOn) add("codex", codex::startFolder(codexS, homeDir, files));
    return out;
  };
}

void D::draftsTook(const skilldrafts::Waiting& got) {
  if (got.tiles == draftsByTile && got.total == draftsTotal) return;
  if (got.total > draftsTotal) logEvent("skills", std::to_string(got.total) + (got.total == 1 ? " skill draft waits" : " skill drafts wait") + " for you: Settings > Providers > Deck skills");
  draftsByTile = got.tiles; draftsTotal = got.total;
  pushMetaSoon();
}

void D::draftsTick() {
  if (draftsLookOut || down) return;
  const std::function<std::vector<skilldrafts::Source>(Files&)> sources = draftSources();
  Files* files = sm.files;
  const std::shared_ptr<skilldrafts::Waiting> got = std::make_shared<skilldrafts::Waiting>();
  const double asked = now();
  draftsLookOut = lookBeside([sources, files, got] { *got = skilldrafts::waiting(sources(*files), *files); },
    [this, got, asked](bool ran) { draftsLookOut = false; slowLookSaid("the skill drafts' folders", asked); if (ran) draftsTook(*got); });
  if (!draftsLookOut) draftsTook(skilldrafts::waiting(sources(*files), *files));   // no quick worker: in place (a few listings)
}

void D::draftsStart() {
  setTimer(6000, [this] { draftsTick(); });
  setTimer(kDraftsEveryMs, [this] { draftsTick(); }, kDraftsEveryMs);
}

void D::draftCall(const std::string& fn, const json& args, std::function<void(const json&)> done) {
  const std::string what = fn == "skillDraftRead" ? "draft-read" : fn == "skillDraftInstall" ? "draft-install" : "draft-discard";
  // (a deck on a scratch state folder - a test's, a second one's - changes no skills folder and no tile's folder)
  if (what != "draft-read" && !opt.skillsInstall) throw std::runtime_error("this deck runs on a scratch state folder: it installs no skills");
  skillsRun(what, std::move(done), args.is_object() ? args : json::object());
}

}}  // namespace deck::core
