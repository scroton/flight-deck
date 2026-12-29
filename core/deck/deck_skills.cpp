// core/deck/deck_skills.cpp - the deck's side of its skills (skills.hpp; 2026-12-16): which folders they go into on
// this PC, the two calls of Settings > Providers > "Deck skills", and the refresh at the start of a newly installed deck.
// main.js has the same beside its settings (skillsTargets, deckSkills, installDeckSkills).
//
//   deckSkills()          what is installed: skills.hpp view()
//   installDeckSkills()   the button "Install the missing ones": skills.hpp apply(Install)
// Both are for a screen that has the Settings panel - a window of this deck, or a remote desk - and refused for a phone.
// They read (and write) a hundred small files, so they run on the shell's Worker where there is one.
#include "deck_impl.hpp"
#include "agy.hpp"
#include "codex.hpp"
#include "grok.hpp"
#include "skills.hpp"

namespace deck { namespace core {

// lib/skills.js targetsOf. A folder is named only when its owner is there: the deck never makes an account's folder,
// ~/.codex or ~/.gemini. The label is said only where there is more than one of a kind.
std::vector<skills::Target> Deck::Impl::skillsTargets() {
  std::vector<skills::Target> claude, gemini, out;
  // (isDir says yes for a junction whose target is gone; fs.statSync, which follows it, says no)
  const auto there = [this](const std::string& d) { return sm.files->isDir(d) && !(sm.files->isLink(d) && sm.files->realPath(d).empty()); };
  for (const Account& a : accounts) if (!a.dir.empty() && there(a.dir)) claude.push_back({ "claude", a.label.empty() ? a.id : a.label, joinPath(a.dir, "skills") });
  if (!agyExePath.empty()) {
    json rows = agy::settingsOf(js::get(settings, "agy"))["accounts"];
    if (!rows.is_array() || rows.empty()) rows = json::array({ json::object() });      // (no row yet: agy's standard place)
    for (const json& r : rows) {
      const std::string own = js::str(js::get(r, "home")), dir = joinPath(own.empty() ? home : own, ".gemini");
      if (there(dir)) gemini.push_back({ "gemini", js::str(js::get(r, "label")), joinPath(joinPath(dir, "config"), "skills") });
    }
  }
  for (std::vector<skills::Target>* l : { &claude, &gemini }) for (skills::Target& t : *l) { if (l->size() < 2) t.label.clear(); out.push_back(t); }
  // Codex: each account's own CODEX_HOME (2026-12-17), labelled when there are two or more (every row removed: none)
  // Grok (row 3.3, the same day): each account's own GROK_HOME, only where Grok is found and the folder is there - written
  // only by the button, as every other kind's (the start's refresh touches only the deck's own)
  for (const std::string k : { "codex", "grok" }) {
    if (k == "grok" && grokExePath.empty()) continue;
    std::vector<skills::Target> l;
    for (const json& r : agentAccounts(k)) { const std::string own = js::str(r["home"]), dir = k == "codex" ? codexHomeFor(own) : grokHomeFor(own); if (there(dir)) l.push_back({ k, js::str(r["label"]), joinPath(dir, "skills") }); }
    for (skills::Target& t : l) { if (l.size() < 2) t.label.clear(); out.push_back(t); }
  }
  out.push_back({ "command", "", joinPath(joinPath(home, ".local"), "bin") });
  return out;
}

// what: "view" | "install" | "refresh". One at a time: a second one waits for the first (two windows, two clicks).
void Deck::Impl::skillsRun(const std::string& what, std::function<void(const json&)> done, const json& args) {
  skillsWaiting.push_back({ what, std::move(done), args });
  if (!skillsOut) skillsNext();
}
void Deck::Impl::skillsNext() {
  if (skillsWaiting.empty()) return;
  const SkillsJob job = skillsWaiting.front();
  skillsWaiting.erase(skillsWaiting.begin());
  skillsOut = true;
  const std::shared_ptr<json> res = std::make_shared<json>();
  Files* files = sm.files;
  const std::string root = opt.skillsRoot, what = job.what;
  // the skill drafts (skilldrafts.hpp): listed with every answer, and a person's read / install / discard of one
  const std::function<std::vector<skilldrafts::Source>(Files&)> sources = draftSources();
  const json args = job.args;
  const std::string keep = draftsKeep();
  std::string stamp; { const double at = now(); stamp = auditorFileStamp(at, sm.clock->localOffsetMs(at)); for (char& c : stamp) if (c == ' ') c = '_'; }
  const std::vector<skills::Target> targets = skillsTargets();
  // what is offered at all (release 41, "any AI"): a command only where a kind of session that can run it is on this
  // computer (deck-link: Claude, Gemini, Codex or Grok; deck-tile-model: Claude), Claude's skills only where Claude Code is (so a
  // person without it is never told "Claude: no account folder yet")
  std::set<std::string> commands;
  if (claudeFound() || !agyExePath.empty() || !codexExePath.empty() || !grokExePath.empty()) commands.insert("deck-link");   // Codex and Grok tiles connect too (row 3.5)
  if (claudeFound()) commands.insert("deck-tile-model");
  // deck-ctl (0.9.2: a session managing the deck's tiles, deck_more.cpp handleCtlRequest): wherever deck-link is
  if (commands.count("deck-link")) commands.insert("deck-ctl");
  // deck-board (the board every session can post to and read, deck_board.cpp): wherever deck-link is
  if (commands.count("deck-link")) commands.insert("deck-board");
  const bool claude = claudeFound();
  const auto work = [res, files, root, what, targets, commands, claude, sources, args, keep, stamp] {
    skills::Shipped s = skills::shipped(root, *files);
    { std::vector<skills::Skill>& c = s.kinds["command"];
      c.erase(std::remove_if(c.begin(), c.end(), [&commands](const skills::Skill& k) { return !commands.count(k.name); }), c.end()); }
    if (!claude) s.kinds.erase("claude");
    const std::vector<skilldrafts::Source> src = sources(*files);
    if (what.compare(0, 6, "draft-") == 0) *res = skilldrafts::act(what.substr(6), args, src, s, targets, keep, stamp, *files);
    else *res = what == "view" ? skills::view(s, targets, *files) : skills::apply(s, targets, *files, what == "install" ? skills::Mode::Install : skills::Mode::Refresh);
    (*res)["drafts"] = skilldrafts::listOf(skilldrafts::find(src, s, targets, *files));   // as they are afterwards
    // (0.9.14) the folders Gemini tiles start in - the open tiles' and the standard one, which are the folders the drafts
    // are looked for in - whose own skills hide the deck's: a line each, after the lines of the kinds
    if (res->is_object() && res->contains("lines") && (*res)["lines"].is_array()) {
      std::vector<std::string> folders;
      for (const skilldrafts::Source& x : src) if (x.kind == "gemini") folders.push_back(dirName(dirName(x.dir)));
      for (const std::string& l : skills::hiddenLines(s, folders, *files)) (*res)["lines"].push_back(l);
    }
  };
  const std::shared_ptr<bool> alive = tailAlive;
  const auto over = [this, alive, res, what, job] {
    if (!*alive || down) return;
    skillsOut = false;
    if (what == "install" || (what == "refresh" && ((*res)["updated"].get<size_t>() > 0 || (*res)["installed"].get<size_t>() > 0 || (*res)["retired"].get<size_t>() > 0))) {
      for (const json& p : (*res)["done"]) logEvent("skills", js::str(p) + ": " + (what == "install" ? "installed" : "updated") + ", version " + std::to_string((*res)["version"].get<int>()));
      for (const json& p : (*res)["gone"]) logEvent("skills", js::str(p) + ": the deck's own older copy, removed (this version replaces it)");
      if (what == "install") logEvent("skills", js::str((*res)["said"]));
    }
    if (what == "draft-install" || what == "draft-discard") {
      logEvent("skills", "skill draft " + js::str(js::get(job.args, "name")) + " (" + js::str(js::get(job.args, "kind")) + "): " + js::str(js::get(*res, "said")));
      draftsTick();                          // the tiles' marks, at once
    }
    if (job.done) job.done(*res);
    skillsNext();
  };
  if (sm.worker) sm.worker->run([work](const std::atomic<bool>&) { work(); }, over);
  else { work(); over(); }
}

void Deck::Impl::skillsCall(bool install, std::function<void(const json&)> done) {
  if (install && !opt.skillsInstall) throw std::runtime_error("this deck runs on a scratch state folder: it installs no skills");
  skillsRun(install ? "install" : "view", std::move(done));
}
// The start of an installed deck: the skills an earlier version of it put there, and nobody changed, become this
// version's. Nothing else is touched, and nothing is said but a line of the log. (A few seconds in: the tiles go first.)
void Deck::Impl::skillsStart() {
  if (!opt.skillsRefresh || opt.skillsRoot.empty()) return;
  setTimer(5000, [this] { skillsRun("refresh", nullptr); });
}

}}  // namespace deck::core
