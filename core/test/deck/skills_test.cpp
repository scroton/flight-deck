// core/test/deck/skills_test.cpp - core/deck/skills (the deck's skills, installed for each kind of session; the user
// 2026-12-16), on fake files that know links: what counts as shipped, the state of a skill in a folder rule by rule, what
// Install and Refresh do and never do, the words - then the deck's two calls around it (deck_skills.cpp), its targets, its
// start, and what the options builder lets a deck do. test/skills-unit.js checks the same rules of lib/skills.js on a real
// disk with real junctions. Both path modes (section `skills`, and inside `deck`'s POSIX pass).
#include "t.hpp"
#include "fakes.hpp"
#include "rig.hpp"
#include "../../deck/options.hpp"
#include "../../deck/skills.hpp"

namespace {
using namespace deck::core;
namespace sk = deck::core::skills;

// files in memory with links: `links` maps a link's own path to what it points to
struct LinkFiles : fake::MemFiles {
  std::map<std::string, std::string> links; std::set<std::string> made; std::string failOn, noList; int writes = 0;
  bool mayRemove = false; std::vector<std::string> removed;            // (only the test of the retired skills lets it remove)
  void link(const std::string& at, const std::string& to) { links[fake::norm(at)] = fake::norm(to); }
  std::string through(const std::string& pathIn, bool last = true) const {
    std::string p = fake::norm(pathIn);
    for (int n = 0; n < 8; n++) {
      bool any = false;
      for (const auto& l : links) {
        if (p == l.first ? !last : p.compare(0, l.first.size() + 1, l.first + fake::sep()) != 0) continue;
        p = l.second + p.substr(l.first.size()); any = true; break;
      }
      if (!any) break;
    }
    return p;
  }
  bool read(const std::string& p, std::string& o) override { return MemFiles::read(through(p), o); }
  FileStat stat(const std::string& p) override { return MemFiles::stat(through(p)); }
  std::vector<std::string> list(const std::string& d) override { if (!noList.empty() && fake::norm(d) == fake::norm(noList)) return {}; return MemFiles::list(through(d)); }
  bool makeDirs(const std::string& p) override { return MemFiles::makeDirs(through(p)); }
  bool writeAtomic(const std::string& p, const std::string& t) override { if (!failOn.empty() && p.find(failOn) != std::string::npos) return false; writes++; return MemFiles::writeAtomic(through(p), t); }
  bool remove(const std::string& p) override { if (!mayRemove) check("skills: nothing is ever deleted", false, p); removed.push_back(p); return MemFiles::remove(through(p)); }
  bool removeDir(const std::string& p) override { if (!mayRemove) check("skills: no folder is ever removed", false, p); return MemFiles::removeDir(through(p)); }
  bool isLink(const std::string& p) override { return links.count(through(p, false)) > 0; }
  std::string realPath(const std::string& p) override { const std::string r = through(p); return MemFiles::stat(r).exists ? r : std::string(); }
  bool makeExecutable(const std::string& p) override { made.insert(fake::norm(p)); return true; }
};

const std::string ROOT = "C:\\deck";
std::string at(const std::string& win) { return P(win); }
// what a deck of version `v` ships: the skill "one" (two files), "two", a Codex skill, the two commands
void ship(fake::MemFiles& f, int v, const std::string& text) {
  f.put(at(ROOT + "\\skills\\shipped.json"), json{ { "version", v }, { "digest", "x" } }.dump());
  f.put(at(ROOT + "\\skills\\one\\SKILL.md"), "one " + text + "\r\nline two\r\n");
  f.put(at(ROOT + "\\skills\\one\\scripts\\run.js"), "run " + text + "\n");
  f.put(at(ROOT + "\\skills\\two\\SKILL.md"), "two, the same in every version\n");
  f.put(at(ROOT + "\\skills-codex\\one\\SKILL.md"), "codex one " + text + "\n");
  f.put(at(ROOT + "\\bin\\deck-link"), "#!/usr/bin/env node\r\n// " + text + "\r\n");
  f.put(at(ROOT + "\\bin\\deck-tile-model"), "#!/usr/bin/env node\n// model\n");
}
std::string stateIn(const std::vector<sk::Item>& items, const std::string& name, const std::string& label = "", const std::string& kind = "claude") {
  for (const sk::Item& i : items) if (i.name == name && i.label == label && i.kind == kind) return i.state;
  return "(none)";
}
std::string states(const std::vector<sk::Item>& items) { std::string s; for (const sk::Item& i : items) s += i.kind + " " + i.name + " " + i.label + " " + i.state + (i.shared ? " shared" : "") + "; "; return s; }

void testShipped() {
  fake::MemFiles f; ship(f, 3, "v3");
  f.put(at(ROOT + "\\skills\\one\\scripts\\tests\\fixtures\\t.json"), "{}");
  f.put(at(ROOT + "\\skills\\one\\scripts\\__pycache__\\a.pyc"), "x");
  f.put(at(ROOT + "\\skills\\one\\scripts\\b.pyc"), "x");
  f.put(at(ROOT + "\\skills\\one\\.DS_Store"), "x");
  f.put(at(ROOT + "\\skills\\one\\settings.json"), "{\"mine\":1}");
  f.put(at(ROOT + "\\skills\\one\\templates\\settings.json"), "{}");
  f.put(at(ROOT + "\\skills\\notes\\README.md"), "no skill: it has no SKILL.md");
  const sk::Shipped s = sk::shipped(at(ROOT), f);
  std::string files; if (s.kinds.count("claude")) for (const auto& x : s.kinds.at("claude")[0].files) files += x.first + " ";
  check("skills shipped: every folder with a SKILL.md, by listing; its files whole, without tests, caches, dot files and the settings.json of its use",
    s.version == 3 && s.any() && s.kinds.at("claude").size() == 2 && s.kinds.at("claude")[0].name == "one" && s.kinds.at("claude")[1].name == "two" && files == "SKILL.md scripts/run.js templates/settings.json ", files);
  check("skills shipped: Codex's own folder; no skills-gemini folder = no Gemini skills; the two commands", s.kinds.at("codex").size() == 1 && !s.kinds.count("gemini") && s.kinds.at("command").size() == 2);
  fake::MemFiles none;
  check("skills shipped: a deck with none beside it - not available, no line", !sk::shipped(at(ROOT), none).any() && !sk::shipped("", none).any() && sk::view(sk::shipped(at(ROOT), none), {}, none)["available"] == false);
  check("skills: line ends are not a difference", sk::hashOf("a\r\nb\r\n") == sk::hashOf("a\nb\n") && sk::hashOf("a\rb") != sk::hashOf("a\nb") && sk::hashOf("a\n") == hexOf(sha256("a\n")));
  check("skills packaged: shipped.json and no source tree around it", sk::packaged(at(ROOT), f));
  { fake::MemFiles g; ship(g, 3, "v3"); g.put(at(ROOT + "\\.git"), "gitdir: x"); check("skills packaged: not a worktree (.git is a file there)", !sk::packaged(at(ROOT), g)); }
  { fake::MemFiles g; ship(g, 3, "v3"); g.put(at(ROOT + "\\core\\deck\\deck.cpp"), ""); check("skills packaged: not an exported source tree", !sk::packaged(at(ROOT), g)); }
  check("skills packaged: not a folder without skills", !sk::packaged(at(ROOT), none) && !sk::packaged("", none));
}

void testStatesAndInstall() {
  LinkFiles f; ship(f, 1, "v1");
  const std::string A = at("C:\\home\\.claude-a\\skills"), B = at("C:\\home\\.claude-b\\skills"), BIN = at("C:\\home\\.local\\bin"), CX = at("C:\\home\\.codex\\skills"), S(1, fake::sep());
  const std::vector<sk::Target> t = { { "claude", "a", A }, { "claude", "b", B }, { "codex", "", CX }, { "command", "", BIN } };
  sk::Shipped s = sk::shipped(at(ROOT), f);
  { const json v = sk::view(s, t, f);
    check("skills view: nothing there yet - a line for each kind of session, in words", v["available"] == true && v["missing"] == 7 && v["older"] == 0
      && v["lines"] == json::array({ "Claude: 0 of 4 installed (2 skills, 2 accounts)", "Codex: 0 of 1 installed (1 skill)", "Commands in ~/.local/bin: 0 of 2 installed" }), v.dump());
    check("skills view: asking writes nothing", f.writes == 0); }
  // the person's own skill of one name, in one account
  f.put(A + S + "two" + S + "SKILL.md", "my own two\n");
  json r = sk::apply(s, t, f, sk::Mode::Refresh);
  check("skills refresh: a missing one is never installed by it", r["installed"] == 0 && r["updated"] == 0 && f.writes == 0);
  r = sk::apply(s, t, f, sk::Mode::Install);
  check("skills install: the missing ones copied whole, the person's own left alone and named",
    r["installed"] == 6 && r["updated"] == 0 && r["failed"].empty() && r["left"].size() == 1 && r["left"][0]["name"] == "two" && r["left"][0]["label"] == "a" && r["left"][0]["state"] == "different"
    && r["said"] == "Installed 6. Left alone, not the deck's copy: two (Claude a)." && f.get(A + S + "two" + S + "SKILL.md") == "my own two\n" && !f.has(A + S + "two" + S + sk::kMarker)
    && f.get(B + S + "one" + S + "scripts" + S + "run.js") == "run v1\n" && f.get(A + S + "one" + S + "SKILL.md") == "one v1\r\nline two\r\n", r.dump());
  check("skills install: the view after it", r["missing"] == 0 && r["lines"][0] == "Claude: 4 of 4 installed (2 skills, 2 accounts), 1 of them not the deck's copy", r["lines"].dump());
  { const json m = f.getJson(B + S + "one" + S + sk::kMarker);
    check("skills marker: the version and the sha256 of each file as installed", m["version"] == 1 && m["kind"] == "claude" && !m.contains("next") && m["files"].size() == 2 && m["files"]["scripts/run.js"] == sk::hashOf("run v1\n"), m.dump());
    const json c = f.getJson(BIN + S + sk::kMarker);
    check("skills commands: in ~/.local/bin with LF ends, to be run by name, one marker for both", f.get(BIN + S + "deck-link") == "#!/usr/bin/env node\n// v1\n" && f.made.size() == 2 && c["commands"].size() == 2
      && c["commands"]["deck-link"]["files"]["deck-link"] == sk::hashOf("#!/usr/bin/env node\n// v1\n"), c.dump()); }
  { const int before = f.writes; r = sk::apply(s, t, f, sk::Mode::Install);
    check("skills install: again - nothing to do, nothing written", f.writes == before && r["installed"] == 0 && r["updated"] == 0 && str(r["said"]).compare(0, 19, "Nothing to install.") == 0, str(r["said"])); }

  // a newer deck
  ship(f, 2, "v2"); s = sk::shipped(at(ROOT), f);
  f.put(B + S + "one" + S + "settings.json", "{\"mine\":1}");                                    // a file the person's use of it ADDED
  f.put(CX + S + "one" + S + "SKILL.md", f.get(CX + S + "one" + S + "SKILL.md") + "my line\n");  // one he changed
  { const std::vector<sk::Item> p = sk::plan(s, t, f);
    check("skills plan: ours and older; a file he added does not count, a file he changed does", stateIn(p, "one", "a") == "ours" && stateIn(p, "one", "b") == "ours" && stateIn(p, "two", "b") == "same"
      && stateIn(p, "two", "a") == "different" && stateIn(p, "one", "", "codex") == "different" && stateIn(p, "deck-link", "", "command") == "ours" && stateIn(p, "deck-tile-model", "", "command") == "same", states(p));
    const json v = sk::view(s, t, f);
    check("skills view: an older version is said", v["older"] == 3 && v["lines"][0] == "Claude: 4 of 4 installed (2 skills, 2 accounts), 2 of them an older version, 1 of them not the deck's copy", v["lines"].dump()); }
  r = sk::apply(s, t, f, sk::Mode::Refresh);
  check("skills refresh: ours and unchanged become the new version, without a click; what he changed or added stays", r["updated"] == 3 && r["installed"] == 0 && f.get(A + S + "one" + S + "SKILL.md") == "one v2\r\nline two\r\n"
    && f.get(B + S + "one" + S + "settings.json") == "{\"mine\":1}" && f.get(CX + S + "one" + S + "SKILL.md") == "codex one v1\nmy line\n" && f.getJson(A + S + "one" + S + sk::kMarker)["version"] == 2
    && f.get(BIN + S + "deck-link") == "#!/usr/bin/env node\n// v2\n", r.dump());

  // an OLDER deck on the same PC never turns it back
  ship(f, 1, "v1"); s = sk::shipped(at(ROOT), f);
  { const int before = f.writes; const json a = sk::apply(s, t, f, sk::Mode::Refresh), b = sk::apply(s, t, f, sk::Mode::Install);
    check("skills: an older deck turns nothing back, at its start or on a click", f.writes == before && a["updated"] == 0 && b["updated"] == 0 && stateIn(sk::plan(s, t, f), "one", "a") == "same", b.dump()); }
  // the same version with another text (somebody forgot to raise it): a click may, a start does not
  ship(f, 2, "v2b"); s = sk::shipped(at(ROOT), f);
  { const json a = sk::apply(s, t, f, sk::Mode::Refresh);
    check("skills refresh: only a HIGHER version", a["updated"] == 0);
    check("skills install: the same version's other text, on a click", sk::apply(s, t, f, sk::Mode::Install)["updated"] == 3 && f.get(A + S + "one" + S + "scripts" + S + "run.js") == "run v2b\n"); }

  // he deleted one of its files: changed, so left alone; the whole skill: missing, and back only on a click
  f.files.erase(fake::norm(A + S + "one" + S + "scripts" + S + "run.js"));
  ship(f, 3, "v3"); s = sk::shipped(at(ROOT), f);
  check("skills plan: a file of it deleted is a change of his", stateIn(sk::plan(s, t, f), "one", "a") == "different");
  for (const char* n : { "SKILL.md", sk::kMarker }) f.files.erase(fake::norm(A + S + "one" + S + n));
  f.dirs.erase(fake::norm(A + S + "one")); f.dirs.erase(fake::norm(A + S + "one" + S + "scripts"));
  check("skills plan: the whole folder deleted is missing", stateIn(sk::plan(s, t, f), "one", "a") == "missing");
  // the new version has a file the person made under that very name
  f.put(at(ROOT + "\\skills\\one\\NEW.md"), "shipped\n"); s = sk::shipped(at(ROOT), f);
  f.put(B + S + "one" + S + "NEW.md", "mine\n");
  check("skills plan: a new file's name is taken by one of his: left alone", stateIn(sk::plan(s, t, f), "one", "b") == "different");
  f.files.erase(fake::norm(B + S + "one" + S + "NEW.md"));
  r = sk::apply(s, t, f, sk::Mode::Refresh);
  check("skills refresh: a file new in this version comes along", f.get(B + S + "one" + S + "NEW.md") == "shipped\n" && r["updated"] == 2, r.dump());
  // a later version drops it: it stays on disk, and the skill stays the deck's
  f.files.erase(fake::norm(at(ROOT + "\\skills\\one\\NEW.md"))); ship(f, 4, "v4"); s = sk::shipped(at(ROOT), f);
  sk::apply(s, t, f, sk::Mode::Refresh); ship(f, 5, "v5"); s = sk::shipped(at(ROOT), f);
  check("skills: a file no longer shipped is not deleted, and does not make the skill his", f.get(B + S + "one" + S + "NEW.md") == "shipped\n" && stateIn(sk::plan(s, t, f), "one", "b") == "ours");
  // markers that are not one
  f.put(B + S + "one" + S + sk::kMarker, "{ not json");
  check("skills plan: an unreadable marker proves nothing", stateIn(sk::plan(s, t, f), "one", "b") == "different");
  f.put(B + S + "one" + S + sk::kMarker, json{ { "kind", "codex" }, { "version", 1 }, { "files", json::object() } }.dump());
  check("skills plan: another kind of session's marker neither", stateIn(sk::plan(s, t, f), "one", "b") == "different");
  f.put(at("C:\\home\\.claude-c\\skills\\one"), "a file");
  check("skills plan: a file where the folder should be", stateIn(sk::plan(s, { { "claude", "c", at("C:\\home\\.claude-c\\skills") } }, f), "one", "c") == "different");
  f.makeDirs(at("C:\\home\\.claude-d\\skills\\one"));
  check("skills plan: an empty folder is missing", stateIn(sk::plan(s, { { "claude", "d", at("C:\\home\\.claude-d\\skills") } }, f), "one", "d") == "missing");
  // a folder that cannot be listed (denied, a share that does not answer) looks empty too: what is in it still counts
  { const std::string D = at("C:\\home\\.claude-n\\skills"); const std::vector<sk::Target> tn = { { "claude", "n", D } };
    f.put(D + S + "one" + S + "SKILL.md", "my own one\n"); f.noList = D + S + "one";
    const json n = sk::apply(s, tn, f, sk::Mode::Install);
    check("skills plan: his skill in a folder that cannot be listed is not \"missing\", and nothing is written over it", f.get(D + S + "one" + S + "SKILL.md") == "my own one\n" && !f.has(D + S + "one" + S + sk::kMarker) && n["left"].size() == 1 && n["installed"] == 1, n.dump());
    f.noList = D + S + "two";
    check("skills plan: ...and the deck's own there is still its own", stateIn(sk::plan(s, tn, f), "two", "n") == "same"); f.noList.clear(); }
}

// RETIRED (skills.hpp): the one skill `deck` replaces deck-link, deck-board, deck-tile-model and deck-triggers. The deck
// removes its OWN unchanged copies of those, only where `deck` is its installed copy; the start's refresh installs
// `deck` where it replaces one of the deck's own.
void testRetired() {
  LinkFiles f; const std::string S(1, fake::sep());
  const std::string A = at("C:\\home\\.claude-a\\skills"), B = at("C:\\home\\.claude-b\\skills"), C = at("C:\\home\\.claude-c\\skills"), CX = at("C:\\home\\.codex\\skills");
  const std::vector<sk::Target> t = { { "claude", "a", A }, { "claude", "b", B }, { "claude", "c", C }, { "codex", "", CX } };
  // an earlier deck: the four, one of them with a script
  f.put(at(ROOT + "\\skills\\shipped.json"), json{ { "version", 14 }, { "digest", "x" } }.dump());
  for (const char* n : { "deck-link", "deck-board", "deck-tile-model", "deck-triggers" }) f.put(at(ROOT + "\\skills\\" + n + "\\SKILL.md"), std::string(n) + " as shipped\n");
  f.put(at(ROOT + "\\skills\\deck-triggers\\scripts\\deck-trigger.js"), "// the trigger script\n");
  f.put(at(ROOT + "\\skills-codex\\deck-link\\SKILL.md"), "codex deck-link as shipped\n");
  sk::Shipped s = sk::shipped(at(ROOT), f);
  json r = sk::apply(s, t, f, sk::Mode::Install);
  check("skills retired: (an earlier deck installs the four in every account, and Codex's one)", r["installed"] == 13 && r["retired"] == 0, r.dump());
  // what the person did since: changed one, added a file to another, and made a `deck` skill of their own in account c
  f.put(B + S + "deck-link" + S + "SKILL.md", "deck-link as shipped\nmy own line\n");
  f.put(B + S + "deck-triggers" + S + "notes.txt", "mine\n");
  f.put(C + S + "deck" + S + "SKILL.md", "my own deck\n");
  // this deck: the four are gone from what it ships, `deck` is in their place
  for (const char* n : { "deck-link", "deck-board", "deck-tile-model", "deck-triggers" }) f.files.erase(fake::norm(at(ROOT + "\\skills\\" + n + "\\SKILL.md")));
  f.files.erase(fake::norm(at(ROOT + "\\skills\\deck-triggers\\scripts\\deck-trigger.js"))); f.files.erase(fake::norm(at(ROOT + "\\skills-codex\\deck-link\\SKILL.md")));
  f.put(at(ROOT + "\\skills\\shipped.json"), json{ { "version", 15 }, { "digest", "y" } }.dump());
  f.put(at(ROOT + "\\skills\\deck\\SKILL.md"), "the one deck skill\n"); f.put(at(ROOT + "\\skills\\deck\\scripts\\deck-trigger.js"), "// the trigger script\n");
  f.put(at(ROOT + "\\skills-codex\\deck\\SKILL.md"), "codex: the one deck skill\n");
  s = sk::shipped(at(ROOT), f);
  check("skills retired: the view counts the new one as missing, and no old one at all", sk::view(s, t, f)["lines"][0] == "Claude: 1 of 3 installed (1 skill, 3 accounts), 1 of them not the deck's copy" && sk::view(s, t, f)["missing"] == 3, sk::view(s, t, f).dump());
  f.mayRemove = true;
  r = sk::apply(s, t, f, sk::Mode::Refresh);
  check("skills retired: the start's refresh installs `deck` where it replaces the deck's own, and nowhere over the person's", r["installed"] == 3 && r["updated"] == 0
    && f.get(A + S + "deck" + S + "SKILL.md") == "the one deck skill\n" && f.get(B + S + "deck" + S + "scripts" + S + "deck-trigger.js") == "// the trigger script\n"
    && f.get(CX + S + "deck" + S + "SKILL.md") == "codex: the one deck skill\n" && f.get(C + S + "deck" + S + "SKILL.md") == "my own deck\n" && !f.has(C + S + "deck" + S + sk::kMarker), r.dump());
  check("skills retired: the deck's own unchanged copies are removed whole: files, marker, emptied folders", r["retired"] == 8 && r["gone"].size() == 8
    && !f.stat(A + S + "deck-link").exists && !f.stat(A + S + "deck-board").exists && !f.stat(A + S + "deck-tile-model").exists && !f.stat(A + S + "deck-triggers").exists && !f.stat(CX + S + "deck-link").exists
    && !f.stat(B + S + "deck-board").exists, r.dump() + " " + std::to_string(f.removed.size()));
  check("skills retired: a copy the person changed stays as it is, marker and all", f.get(B + S + "deck-link" + S + "SKILL.md") == "deck-link as shipped\nmy own line\n" && f.has(B + S + "deck-link" + S + sk::kMarker));
  check("skills retired: a file the person added stays, and its folder with it; the deck's files around it go", f.get(B + S + "deck-triggers" + S + "notes.txt") == "mine\n" && !f.has(B + S + "deck-triggers" + S + "SKILL.md")
    && !f.has(B + S + "deck-triggers" + S + sk::kMarker) && !f.stat(B + S + "deck-triggers" + S + "scripts").exists);
  check("skills retired: where the person has a `deck` of their own nothing is removed: the old ones still say what to run", f.get(C + S + "deck-link" + S + "SKILL.md") == "deck-link as shipped\n"
    && f.has(C + S + "deck-triggers" + S + "scripts" + S + "deck-trigger.js") && f.has(C + S + "deck-board" + S + sk::kMarker));
  check("skills retired: it is said", str(r["said"]) == "Installed 3. Left alone, not the deck's copy: deck (Claude c). Removed 8 of the deck's own older copies that this version replaces.", str(r["said"]));
  { const size_t before = f.removed.size(); const int writes = f.writes;
    const json again = sk::apply(s, t, f, sk::Mode::Refresh), click = sk::apply(s, t, f, sk::Mode::Install);
    check("skills retired: again, at a start or on a click: nothing more is removed or written", again["retired"] == 0 && click["retired"] == 0 && f.removed.size() == before && f.writes == writes && click["installed"] == 0, click.dump()); }
  // a folder of that name that the deck did not install (no marker): never touched, and no reason for a refresh to install
  { const std::string D = at("C:\\home\\.claude-d\\skills"); const std::vector<sk::Target> td = { { "claude", "d", D } };
    f.put(D + S + "deck-link" + S + "SKILL.md", "deck-link as shipped\n");
    const size_t before = f.removed.size();
    json d = sk::apply(s, td, f, sk::Mode::Refresh);
    check("skills retired: a refresh installs nothing where the old one is not the deck's own", d["installed"] == 0 && d["retired"] == 0 && !f.stat(D + S + "deck").exists);
    d = sk::apply(s, td, f, sk::Mode::Install);
    check("skills retired: ...and a click installs `deck` beside it and leaves it alone", d["installed"] == 1 && d["retired"] == 0 && f.get(D + S + "deck-link" + S + "SKILL.md") == "deck-link as shipped\n" && f.removed.size() == before, d.dump()); }
  // a link is never followed to remove
  { const std::string E = at("C:\\home\\.claude-e\\skills"), elsewhere = at("C:\\elsewhere\\deck-link"); const std::vector<sk::Target> te = { { "claude", "e", E } };
    f.put(elsewhere + S + "SKILL.md", "deck-link as shipped\n");
    f.put(elsewhere + S + sk::kMarker, json{ { "by", "Flight Deck" }, { "kind", "claude" }, { "version", 14 }, { "files", { { "SKILL.md", sk::hashOf("deck-link as shipped\n") } } } }.dump());
    f.link(E + S + "deck-link", elsewhere);
    const json e = sk::apply(s, te, f, sk::Mode::Install);
    check("skills retired: an old one that is a link stays, and what it points at too", e["retired"] == 0 && f.get(elsewhere + S + "SKILL.md") == "deck-link as shipped\n", e.dump()); }
}

void testCutOff() {
  LinkFiles f; ship(f, 1, "v1");
  const std::string A = at("C:\\home\\.claude-a\\skills"), S(1, fake::sep());
  const std::vector<sk::Target> t = { { "claude", "", A } };
  f.failOn = "run.js";
  json r = sk::apply(sk::shipped(at(ROOT), f), t, f, sk::Mode::Install);
  check("skills: a file that cannot be written - named as failed, the others go on", r["failed"].size() == 1 && r["failed"][0]["name"] == "one" && r["installed"] == 1 && r["said"] == "Installed 1. Could not be written: one (Claude)." && f.has(A + S + "one" + S + "SKILL.md"), r.dump());
  check("skills: what was cut off half way is still the deck's", stateIn(sk::plan(sk::shipped(at(ROOT), f), t, f), "one") == "ours");
  f.failOn.clear();
  r = sk::apply(sk::shipped(at(ROOT), f), t, f, sk::Mode::Install);
  check("skills: the next click finishes it", r["updated"] == 1 && f.get(A + S + "one" + S + "scripts" + S + "run.js") == "run v1\n" && !f.getJson(A + S + "one" + S + sk::kMarker).contains("next"), r.dump());
  // the same in an update: old and new files side by side, then a still newer version
  ship(f, 2, "v2"); f.failOn = "run.js"; sk::apply(sk::shipped(at(ROOT), f), t, f, sk::Mode::Refresh);
  check("skills: an update cut off - one file new, one old", f.get(A + S + "one" + S + "SKILL.md") == "one v2\r\nline two\r\n" && f.get(A + S + "one" + S + "scripts" + S + "run.js") == "run v1\n");
  f.failOn.clear(); ship(f, 3, "v3"); r = sk::apply(sk::shipped(at(ROOT), f), t, f, sk::Mode::Refresh);
  check("skills: the next start finishes it with the version it has", r["updated"] == 1 && f.get(A + S + "one" + S + "scripts" + S + "run.js") == "run v3\n" && f.getJson(A + S + "one" + S + sk::kMarker)["version"] == 3, r.dump());
  // a marker in ~/.local/bin that is not ours
  const std::string BIN = at("C:\\home\\.local\\bin");
  f.put(BIN + S + sk::kMarker, "something else");
  r = sk::apply(sk::shipped(at(ROOT), f), { { "command", "", BIN } }, f, sk::Mode::Install);
  check("skills commands: a file of the marker's name that is not one is not written over: nothing goes in", r["installed"] == 0 && r["failed"].size() == 2 && f.get(BIN + S + sk::kMarker) == "something else" && !f.has(BIN + S + "deck-link")
    && r["said"] == "Nothing was installed. Could not be written: deck-link (~/.local/bin), deck-tile-model (~/.local/bin).", r.dump());
}

void testLinks() {
  LinkFiles f; ship(f, 1, "v1");
  const std::string A = at("C:\\home\\.claude-a\\skills"), B = at("C:\\home\\.claude-b\\skills"), C = at("C:\\home\\.claude-c\\skills"), REPO = at("C:\\repo\\skills\\one"), S(1, fake::sep());
  // b's whole skills folder is a's; a's "one" is a link into somebody's checkout
  f.makeDirs(A); f.link(B, A); f.link(A + S + "one", REPO); f.put(REPO + S + "SKILL.md", "another text\n");
  const std::vector<sk::Target> t = { { "claude", "a", A }, { "claude", "b", B } };
  sk::Shipped s = sk::shipped(at(ROOT), f);
  { const std::vector<sk::Item> p = sk::plan(s, t, f);
    check("skills links: a linked skill is linked; a linked skills folder is the same folder, counted and shared", stateIn(p, "one", "a") == "linked" && stateIn(p, "two", "a") == "missing" && stateIn(p, "two", "b") == "missing" && !p[1].shared && p[3].shared, states(p));
    check("skills links: what is missing is counted once", sk::view(s, t, f)["missing"] == 1); }
  json r = sk::apply(s, t, f, sk::Mode::Install);
  check("skills links: the folder two accounts share is written ONCE, the linked skill not at all, and it is named", r["installed"] == 1 && r["done"] == json::array({ A + S + "two" }) && f.get(REPO + S + "SKILL.md") == "another text\n" && !f.has(REPO + S + sk::kMarker)
    && r["said"] == "Installed 1. Linked, left as they are: one (Claude a)." && r["lines"][0] == "Claude: 4 of 4 installed (2 skills, 2 accounts)", r.dump());
  // the account folder itself is a link, and its skills folder is not there yet
  f.makeDirs(at("C:\\home\\.claude-c")); f.link(at("C:\\home\\.claude-e"), at("C:\\home\\.claude-c"));
  { const std::vector<sk::Item> p = sk::plan(s, { { "claude", "c", C }, { "claude", "e", at("C:\\home\\.claude-e\\skills") } }, f);
    check("skills links: two ways to a folder that does not exist yet are one folder", p.size() == 4 && !p[0].shared && p[2].shared, states(p)); }
  // Codex's folder linked to Claude's: Claude's texts stay there
  f.link(at("C:\\home\\.codex\\skills"), A);
  { const std::vector<sk::Target> both = { { "claude", "a", A }, { "codex", "", at("C:\\home\\.codex\\skills") } };
    const std::string was = f.get(A + S + "two" + S + "SKILL.md");
    r = sk::apply(s, both, f, sk::Mode::Install);
    check("skills links: a folder that is another kind of session's is not written by the second", r["installed"] == 0 && f.get(A + S + "two" + S + "SKILL.md") == was && stateIn(sk::plan(s, both, f), "one", "", "codex") == "linked", r.dump()); }
  // a file of an installed skill turned into a link, and a skills folder that points nowhere
  f.link(A + S + "two" + S + "SKILL.md", at("C:\\elsewhere\\two.md")); f.put(at("C:\\elsewhere\\two.md"), "his\n");
  check("skills links: a link inside a skill makes it linked", stateIn(sk::plan(s, t, f), "two", "a") == "linked");
  f.link(at("C:\\home\\.claude-f\\skills"), at("C:\\gone\\skills"));
  { const int before = f.writes; r = sk::apply(s, { { "claude", "", at("C:\\home\\.claude-f\\skills") } }, f, sk::Mode::Install);
    check("skills links: a skills folder that is a link to nowhere: nothing is made behind it", f.writes == before && r["left"].size() == 2 && r["installed"] == 0, r.dump()); }
}

// ---------------------------------------------------------------- the deck's calls
void testDeckSkills() {
  const std::string S(1, fake::sep());
  Rig r; ship(r.files, 2, "v2"); r.files.makeDirs(P("C:\\home\\.codex")); r.files.makeDirs(U_DIR);
  r.opt.skillsRoot = P(ROOT);
  const ClientId w = r.boot();
  json v = r.res(w, "deckSkills");
  check("deck skills: the accounts of this PC (the folders that are there), Codex's home, the commands", v["available"] == true && v["lines"] == json::array({ "Claude: 0 of 4 installed (2 skills, 2 accounts)", "Codex: 0 of 1 installed (1 skill)", "Commands in ~/.local/bin: 0 of 2 installed" }), v.dump());
  { const json a = r.call(w, "installDeckSkills");
    check("deck skills: a deck on a scratch state folder installs nothing, and says so", a["t"] == "err" && a["error"] == "this deck runs on a scratch state folder: it installs no skills" && !r.files.has(std::string(T_DIR) + P("\\skills\\one\\SKILL.md")), a.dump()); }
  const ClientId ph = r.deck->addRemote();
  check("deck skills: refused for a phone, both calls", r.call(ph, "deckSkills")["t"] == "err" && str(r.call(ph, "installDeckSkills")["error"]).compare(0, 18, "not from the phone") == 0);
  r.advance(10000);
  check("deck skills: its start touched nothing", !r.files.has(std::string(T_DIR) + P("\\skills\\one\\SKILL.md")));

  Rig e; e.files = r.files; e.files.clock = &e.clock; e.opt.skillsRoot = P(ROOT); e.opt.skillsInstall = true;
  const ClientId ew = e.boot();
  const json done = e.res(ew, "installDeckSkills");
  check("deck skills: the button's call installs and answers with the new lines", done["installed"] == 7 && done["said"] == "Installed 7." && done["missing"] == 0 && done["lines"][1] == "Codex: 1 of 1 installed (1 skill)"
    && e.files.get(std::string(U_DIR) + P("\\skills\\one\\SKILL.md")) == "one v2\r\nline two\r\n" && e.files.has(P("C:\\home\\.codex\\skills\\one\\SKILL.md")) && e.files.has(P("C:\\home\\.local\\bin\\deck-link")), done.dump());
  check("deck skills: the log says what went where", e.log.count("[skills] Installed 7.") == 1 && e.log.count("[skills] " + std::string(T_DIR) + P("\\skills\\one") + ": installed, version 2") == 1, e.log.all().substr(0, 600));
  { const ClientId dk = e.deck->addRemote(); e.call(dk, "deskInit");
    check("deck skills: a remote desk has the Settings panel, so it may ask", e.call(dk, "deckSkills")["t"] == "ok"); }

  // the next version, on an installed deck: refreshed at its start, off the deck's thread where there is a worker
  Rig n; n.files = e.files; n.files.clock = &n.clock; ship(n.files, 3, "v3"); n.opt.skillsRoot = P(ROOT); n.opt.skillsInstall = n.opt.skillsRefresh = true; n.offThread = true;
  n.files.put(std::string(U_DIR) + P("\\skills\\one\\SKILL.md"), "his own words\n");
  n.boot(); n.advance(4000);
  const size_t calls = n.worker.waiting();
  check("deck skills: the start's refresh is the worker's", calls >= 1 && n.files.get(std::string(T_DIR) + P("\\skills\\one\\SKILL.md")) == "one v2\r\nline two\r\n", std::to_string(calls));
  n.worker.finishAll(); n.advance(100);
  check("deck skills: after an update the deck's own become its version, the changed one stays", n.files.get(std::string(T_DIR) + P("\\skills\\one\\SKILL.md")) == "one v3\r\nline two\r\n"
    && n.files.get(std::string(U_DIR) + P("\\skills\\one\\SKILL.md")) == "his own words\n" && n.log.count("[skills] " + std::string(T_DIR) + P("\\skills\\one") + ": updated, version 3") == 1, n.log.all().substr(0, 600));

  // an account folder, and ~/.codex, that are links to nowhere (their drive is gone): left out, as lib/skills.js targetsOf does
  Rig d; ship(d.files, 1, "v1"); d.files.makeDirs(U_DIR); d.files.makeDirs(P("C:\\home\\.codex")); d.files.dead = { fake::norm(U_DIR), fake::norm(P("C:\\home\\.codex")) }; d.opt.skillsRoot = P(ROOT); d.opt.skillsInstall = true;
  { const ClientId dw = d.boot(); const json x = d.res(dw, "installDeckSkills");
    check("deck skills: an account folder or ~/.codex that is a link to nowhere is no target", x["failed"].empty() && x["lines"] == json::array({ "Claude: 2 of 2 installed (2 skills)", "Commands in ~/.local/bin: 2 of 2 installed" }), x.dump()); }

  // nothing shipped beside it
  Rig z; const ClientId zw = z.boot();
  check("deck skills: a deck with none beside it says so", z.res(zw, "deckSkills")["available"] == false);

  // Gemini: each install's own home, only where agy is and its .gemini folder is there
  Rig g; ship(g.files, 1, "v1"); g.files.put(P(ROOT + "\\skills-gemini\\one\\SKILL.md"), "gemini one\n"); g.files.put(P("C:\\agy\\agy.exe"), ""); g.env.env.emplace_back("CLAUDE_DECK_AGY", P("C:\\agy\\agy.exe"));
  g.files.makeDirs(P("C:\\home\\.gemini")); g.files.makeDirs(P("D:\\second\\.gemini"));
  g.files.put(P("C:\\state\\settings.json"), json{ { "agy", { { "listed", true }, { "accounts", json::array({ { { "id", "gm" }, { "label", "gm" }, { "exe", "" }, { "home", "" } }, { { "id", "g2" }, { "label", "g2" }, { "exe", "" }, { "home", P("D:\\second") } } }) } } } }.dump());
  g.opt.skillsRoot = P(ROOT); g.opt.skillsInstall = true;
  const ClientId gw = g.boot();
  const json gd = g.res(gw, "installDeckSkills");
  check("deck skills: Gemini's go into .gemini/config/skills of each install's own home", g.files.get(P("C:\\home\\.gemini\\config\\skills\\one\\SKILL.md")) == "gemini one\n" && g.files.get(P("D:\\second\\.gemini\\config\\skills\\one\\SKILL.md")) == "gemini one\n"
    && gd["lines"][1] == "Gemini: 2 of 2 installed (1 skill, 2 accounts)", gd.dump());
}

void testOptions() {
  fake::MemFiles f; fake::Env env; ship(f, 1, "v1"); f.put(P(ROOT + "\\renderer\\phone\\index.html"), "<html>");
  HostOptions h; h.exeDir = P(ROOT); h.stateDir = P("C:\\state");
  { const DeckOptions o = buildDeckOptions(h, env, f).options;
    check("builder: the skills come from the asset root; a throwaway deck neither installs nor refreshes", o.skillsRoot == P(ROOT) && !o.skillsInstall && !o.skillsRefresh); }
  h.installSkills = true;
  { const DeckOptions o = buildDeckOptions(h, env, f).options; check("builder: the app itself, from a package: both", o.skillsInstall && o.skillsRefresh); }
  f.put(P(ROOT + "\\.git"), "gitdir: x");
  { const DeckOptions o = buildDeckOptions(h, env, f).options; check("builder: ...from a source checkout: on a click only", o.skillsInstall && !o.skillsRefresh); }
}
// (0.9.14) a folder's own skill of the same name hides the deck's in a Gemini session started there: Settings says so
void testHidden() {
  fake::MemFiles f;
  sk::Shipped s; s.version = 3;
  for (const char* n : { "deck", "end-session", "ask-page" }) {
    sk::Skill k; k.name = n; const std::string text = std::string(n) + " as shipped\n";
    k.files["SKILL.md"] = { text, sk::hashOf(text) }; s.kinds["gemini"].push_back(k);
  }
  { sk::Skill k; k.name = "deck"; k.files["SKILL.md"] = { "another kind's\n", sk::hashOf("another kind's\n") }; s.kinds["codex"].push_back(k); }
  const std::string a = joinPath("W", "north"), b = joinPath("W", "south"), c = joinPath("W", "east");
  const auto at = [](const std::string& folder, const char* name) { return joinPath(joinPath(joinPath(joinPath(folder, ".agents"), "skills"), name), "SKILL.md"); };
  f.put(at(a, "deck"), "the folder's own deck skill\n");
  f.put(at(a, "end-session"), "end-session as shipped\r\n");          // the deck's own text (line ends apart): it hides nothing
  f.put(at(a, "night-notes"), "a skill the deck does not ship\n");
  f.put(at(b, "deck"), "another\n"); f.put(at(b, "ask-page"), "another\n");
  const std::vector<std::string> l = sk::hiddenLines(s, { a, b, c, a, "" }, f);
  check("skills hidden: a folder's own skill of a deck skill's name is said, once a folder; the deck's own text and other names are not", l.size() == 2
    && l[0] == "Gemini: in " + a + ", the folder's own deck (.agents/skills) is read in place of the deck's. A Gemini session takes a folder's skill before yours of the same name: rename or remove the folder's copy to get the deck's."
    && l[1].find("Gemini: in " + b + ", the folder's own deck, ask-page (.agents/skills) are read in place of the deck's.") == 0, json(l).dump());
  sk::Shipped none; none.version = 3;
  check("skills hidden: a deck that ships no Gemini skill says nothing", sk::hiddenLines(none, { a }, f).empty());
}
}  // namespace

void testSkills() {
  testShipped(); testStatesAndInstall(); testRetired(); testCutOff(); testLinks(); testDeckSkills(); testOptions(); testHidden();
}
