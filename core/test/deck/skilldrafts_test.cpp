// core/test/deck/skilldrafts_test.cpp - core/deck/skilldrafts (0.9.12: a skill a session drafted, read and approved by
// the person before the deck installs it), on fake files: what is a draft and what is not yet, each rule that refuses
// one, the text a person reads, what Install writes, keeps and removes, what Discard keeps, and that nothing of the
// deck's own or of a link is ever written. Both path modes (section `skills`, and inside `deck`'s POSIX pass).
#include "t.hpp"
#include "fakes.hpp"
#include "rig.hpp"
#include "../../deck/skilldrafts.hpp"

namespace {
using namespace deck::core;
namespace sd = deck::core::skilldrafts;
namespace sk = deck::core::skills;

struct F : fake::MemFiles {
  std::set<std::string> links; std::string failCopy;
  void link(const std::string& at) { links.insert(fake::norm(at)); }
  bool isLink(const std::string& p) override { return links.count(fake::norm(p)) > 0; }
  bool copy(const std::string& from, const std::string& to) override { if (!failCopy.empty() && to.find(failCopy) != std::string::npos) return false; return MemFiles::copy(from, to); }
};

const std::string ROOT = "C:\\deck", HOME = "C:\\home", WORK = "C:\\home\\codex", KEEP = "C:\\state\\skill-drafts";
std::string at(const std::string& win) { return P(win); }
std::string draftsDir() { return at(WORK + "\\.flight-deck\\skill-drafts"); }
std::string md(const std::string& name, const std::string& body = "Do the thing.\n") { return "---\nname: " + name + "\ndescription: \"What it is for.\"\n---\n\n" + body; }

void ship(fake::MemFiles& f) {
  f.put(at(ROOT + "\\skills\\shipped.json"), json{ { "version", 18 }, { "digest", "x" } }.dump());
  f.put(at(ROOT + "\\skills-codex\\deck\\SKILL.md"), md("deck"));
  f.put(at(ROOT + "\\skills-codex\\end-session\\SKILL.md"), md("end-session"));
  f.put(at(ROOT + "\\skills-gemini\\deck\\SKILL.md"), md("deck"));
}
std::vector<sk::Target> targets() {
  return { { "codex", "one", at(HOME + "\\.codex\\skills") }, { "codex", "two", at(HOME + "\\.codex-two\\skills") }, { "gemini", "", at(HOME + "\\.gemini\\config\\skills") } };
}
std::vector<sd::Source> sources() { return { { draftsDir(), "codex", { { "t1", "Night run" } } } }; }
const sd::Draft* named(const std::vector<sd::Draft>& ds, const std::string& name) { for (const sd::Draft& d : ds) if (d.name == name) return &d; return nullptr; }
std::string stateOf(const std::vector<sd::Draft>& ds, const std::string& name) { const sd::Draft* d = named(ds, name); return d ? d->state + (d->why.empty() ? "" : ": " + d->why) : "(none)"; }
bool has(const std::string& s, const std::string& part) { return s.find(part) != std::string::npos; }

// A Gemini start folder with a copy of its own of the drafted skill (.agents/skills): a session there reads that one first, so
// the list, the text to read and the answer to Install say so; the folder's file is never written
void testFolderCopy() {
  F f; ship(f); f.makeDirs(at(HOME + "\\.gemini\\config\\skills"));
  const std::string root = at(HOME + "\\gem"), D = at(HOME + "\\gem\\.flight-deck\\skill-drafts"), mine = at(HOME + "\\gem\\.agents\\skills\\counts\\SKILL.md");
  f.put(joinPath(joinPath(D, "counts"), "SKILL.md"), md("counts", "New.\n"));
  f.put(joinPath(joinPath(D, "plain"), "SKILL.md"), md("plain"));
  f.put(mine, md("counts", "Old.\n"));
  const std::vector<sd::Source> src = { { D, "gemini", { { "t3", "Counts" } } } };
  const sk::Shipped s = sk::shipped(at(ROOT), f);
  std::vector<sd::Draft> ds = sd::find(src, s, targets(), f);
  const sd::Draft* c = named(ds, "counts"); const sd::Draft* o = named(ds, "plain");
  check("drafts: a folder's own copy of a Gemini skill is named with the draft, and only there", c && o && c->state == "new" && c->own == mine && o->own.empty(), c ? c->own : "(none)");
  if (!c || !o) return;
  const json l = sd::listOf(ds);
  std::string lc, lo; for (const json& x : l) (x["name"] == "counts" ? lc : lo) = x["line"].get<std::string>();
  check("drafts: ...its line says which copy the folder's sessions go on with", has(lc, "go on with the folder's own copy: " + mine) && !has(lo, "own copy"), lc + " | " + lo);
  check("drafts: ...and the text to read says that Install does not change it", has(sd::review(*c, targets(), f), "THE FOLDER HAS A COPY OF ITS OWN: " + mine) && !has(sd::review(*o, targets(), f), "COPY OF ITS OWN"));
  const json r = sd::install(*c, targets(), at(KEEP), "20270102-020000", f);
  check("drafts: ...Install writes the installed folder, not the folder's own file, and says what that means", r["ok"] == true && has(r["said"].get<std::string>(), "does not see it: it reads " + mine) && f.get(mine) == md("counts", "Old.\n")
    && f.get(at(HOME + "\\.gemini\\config\\skills\\counts\\SKILL.md")) == md("counts", "New.\n"), r.dump());
  f.put(joinPath(joinPath(D, "counts"), "SKILL.md"), md("counts", "Old.\n"));
  ds = sd::find(src, s, targets(), f);
  check("drafts: a folder's copy that is the draft's text already needs no word", named(ds, "counts") && named(ds, "counts")->own.empty());
}

void testFind() {
  F f; ship(f);
  f.makeDirs(at(HOME + "\\.codex\\skills")); f.makeDirs(at(HOME + "\\.codex-two\\skills"));
  const std::string D = draftsDir();
  f.put(D + fake::sep() + "run-worker" + fake::sep() + "SKILL.md", md("run-worker"));
  f.put(joinPath(joinPath(joinPath(D, "run-worker"), "scripts"), "go.py"), "print(1)\n");
  f.put(joinPath(joinPath(D, "run-worker"), ".hidden"), "x");
  f.put(joinPath(joinPath(joinPath(D, "run-worker"), "__pycache__"), "a.pyc"), "x");
  f.put(joinPath(joinPath(D, "half-written"), "notes.txt"), "no SKILL.md yet");
  f.put(joinPath(joinPath(D, "deck"), "SKILL.md"), md("deck", "Mine now.\n"));
  f.put(joinPath(joinPath(D, "deck-link"), "SKILL.md"), md("deck-link"));
  f.put(joinPath(joinPath(D, "bad name"), "SKILL.md"), md("bad name"));
  f.put(joinPath(joinPath(D, "other"), "SKILL.md"), md("deck"));
  f.put(joinPath(joinPath(D, "bare"), "SKILL.md"), "Just words, no top block.\n");
  f.put(joinPath(joinPath(D, "nodesc"), "SKILL.md"), "---\nname: nodesc\n---\nx\n");
  f.put(joinPath(joinPath(D, "big"), "SKILL.md"), md("big"));
  f.put(joinPath(joinPath(D, "big"), "blob.bin"), std::string(sd::kMaxFileBytes + 1, 'x'));
  f.put(joinPath(joinPath(D, "linky"), "SKILL.md"), md("linky"));
  f.put(joinPath(joinPath(D, "linky"), "secrets"), "x"); f.link(joinPath(joinPath(D, "linky"), "secrets"));
  f.makeDirs(joinPath(D, "alias")); f.link(joinPath(D, "alias"));
  f.put(joinPath(joinPath(D, ".dot"), "SKILL.md"), md("dot"));
  const sk::Shipped s = sk::shipped(at(ROOT), f);
  const std::vector<sd::Draft> ds = sd::find(sources(), s, targets(), f);
  const sd::Draft* rw = named(ds, "run-worker");
  std::string files; if (rw) for (const auto& x : rw->files) files += x.first + " ";
  check("drafts: a folder with a SKILL.md in the tile's skill-drafts folder is a draft: new, its files without dot files and caches, the tile it came from",
    rw && rw->state == "new" && files == "SKILL.md scripts/go.py " && rw->kind == "codex" && rw->tiles.size() == 1 && rw->tiles[0].title == "Night run" && rw->hash.size() == 64, stateOf(ds, "run-worker") + " | " + files);
  check("drafts: a folder without a SKILL.md is not a draft yet, and a dot folder never", !named(ds, "half-written") && !named(ds, ".dot") && !named(ds, "dot"));
  check("drafts: never one of the deck's own: a shipped name is refused", has(stateOf(ds, "deck"), "refused") && has(stateOf(ds, "deck"), "deck ships a skill of this name"), stateOf(ds, "deck"));
  check("drafts: ...and a name the deck shipped before (a retired one)", has(stateOf(ds, "deck-link"), "deck ships a skill of this name"), stateOf(ds, "deck-link"));
  check("drafts: a name that is not a plain skill name is refused", has(stateOf(ds, "bad name"), "not a plain skill name"), stateOf(ds, "bad name"));
  check("drafts: a SKILL.md that names another skill than its folder is refused (no taking a shipped name from inside)", has(stateOf(ds, "other"), "names the skill \"deck\", not \"other\""), stateOf(ds, "other"));
  check("drafts: a SKILL.md without the name and description at its top is refused", has(stateOf(ds, "bare"), "does not start with a name and a description") && has(stateOf(ds, "nodesc"), "does not start with a name and a description"), stateOf(ds, "bare") + " | " + stateOf(ds, "nodesc"));
  check("drafts: a file larger than a skill's is refused", has(stateOf(ds, "big"), "blob.bin is larger than"), stateOf(ds, "big"));
  check("drafts: a link in a draft, and a draft that is a link, are refused", has(stateOf(ds, "linky"), "holds a link (secrets)") && has(stateOf(ds, "alias"), "it is a link"), stateOf(ds, "linky") + " | " + stateOf(ds, "alias"));
  const sd::Waiting w = sd::waiting(sources(), f);
  check("drafts: the count for a tile's mark is a listing: every folder with a SKILL.md, and a link", w.tiles.count("t1") && w.tiles.at("t1") == ds.size() && w.total == ds.size(), std::to_string(w.total) + " of " + std::to_string(ds.size()));
  const json l = sd::listOf(ds);
  std::string line; for (const json& x : l) if (x["name"] == "run-worker") line = x["line"].get<std::string>();
  check("drafts: the line for Settings names the skill, the kind, the tile and what it is", line == "run-worker (Codex, from \"Night run\"): a new skill, 2 files, " + std::to_string(md("run-worker").size() + 9) + " bytes", line);
  // no skills folder of that kind on this computer
  { const std::vector<sd::Draft> none = sd::find({ { draftsDir(), "grok", {} } }, s, targets(), f);
    check("drafts: no skills folder for the kind: refused, and said", has(stateOf(none, "run-worker"), "no Grok skills folder"), stateOf(none, "run-worker")); }
  // a drafts folder reached through a link is not read at all
  { F g; ship(g); g.put(joinPath(joinPath(draftsDir(), "x"), "SKILL.md"), md("x")); g.link(draftsDir());
    check("drafts: a skill-drafts folder that is a link is not read", sd::find(sources(), s, targets(), g).empty() && sd::waiting(sources(), g).total == 0); }
  { F g; ship(g); g.makeDirs(at(HOME + "\\.codex\\skills"));
    for (size_t n = 0; n < sd::kMaxDrafts + 5; n++) g.put(joinPath(joinPath(draftsDir(), "d" + std::to_string(100 + n)), "SKILL.md"), md("d" + std::to_string(100 + n)));
    check("drafts: no more than the limit are looked at in one folder", sd::find(sources(), s, targets(), g).size() == sd::kMaxDrafts); }
}

void testInstall() {
  F f; ship(f);
  const std::string one = at(HOME + "\\.codex\\skills"), two = at(HOME + "\\.codex-two\\skills"), D = draftsDir();
  f.makeDirs(one); f.makeDirs(two);
  f.put(joinPath(joinPath(D, "run-worker"), "SKILL.md"), md("run-worker", "Line one.\nLine two.\nLine three.\n"));
  f.put(joinPath(joinPath(joinPath(D, "run-worker"), "scripts"), "go.py"), "print(1)\n");
  const sk::Shipped s = sk::shipped(at(ROOT), f);
  std::vector<sd::Draft> ds = sd::find(sources(), s, targets(), f);
  const std::string text = sd::review(ds[0], targets(), f);
  check("drafts review: says it is new, where it would go, that nothing is installed yet, and gives every file whole",
    has(text, "SKILL DRAFT: run-worker  (for Codex)") && has(text, "\"Night run\"") && has(text, "It is a NEW skill") && has(text, "It would go to: " + joinPath(one, "run-worker")) && has(text, "It would go to: " + joinPath(two, "run-worker"))
      && has(text, "Nothing is installed until you press Install") && has(text, "==================== SKILL.md ====================") && has(text, "Line two.") && has(text, "==================== scripts/go.py ====================") && has(text, "print(1)"), text);
  json r = sd::install(ds[0], targets(), at(KEEP), "20261227-1200", f);
  check("drafts install: written into every skills folder of the kind, with the marker saying it came from a draft; the draft is gone from the tile's folder",
    r["ok"] == true && r["installed"].size() == 2 && r["kept"].empty() && r["cleared"] == true
      && f.get(joinPath(joinPath(one, "run-worker"), "SKILL.md")) == md("run-worker", "Line one.\nLine two.\nLine three.\n") && f.get(joinPath(joinPath(joinPath(two, "run-worker"), "scripts"), "go.py")) == "print(1)\n"
      && f.getJson(joinPath(joinPath(one, "run-worker"), sk::kMarker))["draft"]["hash"] == ds[0].hash && f.getJson(joinPath(joinPath(one, "run-worker"), sk::kMarker))["by"] == "Flight Deck"
      && !f.has(joinPath(joinPath(D, "run-worker"), "SKILL.md")) && !f.stat(joinPath(D, "run-worker")).exists, r.dump());
  check("drafts install: the sentence for the person", r["said"] == "Installed run-worker for Codex in 2 folders. A session of that kind sees it from its next start.", r["said"].dump());
  check("drafts install: the gemini folder is not touched by a codex draft", !f.stat(at(HOME + "\\.gemini\\config\\skills\\run-worker")).exists);
  // the deck's own install afterwards leaves it alone, and counts nothing of it
  { const json v = sk::apply(s, targets(), f, sk::Mode::Install);
    check("drafts: the deck's own Install leaves an approved skill as it is", f.get(joinPath(joinPath(one, "run-worker"), "SKILL.md")) == md("run-worker", "Line one.\nLine two.\nLine three.\n") && f.getJson(joinPath(joinPath(one, "run-worker"), sk::kMarker)).contains("draft"), v.dump()); }

  // a second draft of the same name: a change. The installed copy is kept first.
  f.put(joinPath(joinPath(D, "run-worker"), "SKILL.md"), md("run-worker", "Line one.\nLine two, corrected.\nLine three.\n"));
  ds = sd::find(sources(), s, targets(), f);
  check("drafts: a draft of an installed name with other text is a change", stateOf(ds, "run-worker") == "changes", stateOf(ds, "run-worker"));
  const std::string change = sd::review(ds[0], targets(), f);
  check("drafts review: a change shows what differs, - for the installed line and + for the draft's, and names a file only the installed copy has",
    has(change, "It CHANGES a skill that is installed") && has(change, "(replaces what is there; that copy is kept)") && has(change, "- Line two.\n+ Line two, corrected.\n") && has(change, "  Line one.\n") && has(change, "scripts/go.py: only in the installed copy; it stays"), change);
  r = sd::install(ds[0], targets(), at(KEEP), "20261227-1300", f);
  const std::string kept = r["kept"].empty() ? std::string() : r["kept"][0].get<std::string>();
  check("drafts install: a change keeps the copy it replaces, whole, in the deck's own folder, then writes the new one",
    r["ok"] == true && r["kept"].size() == 2 && kept == joinPath(joinPath(at(KEEP), "replaced"), "codex-run-worker-20261227-1300") && has(f.get(joinPath(kept, "SKILL.md")), "Line two.") && f.get(joinPath(joinPath(kept, "scripts"), "go.py")) == "print(1)\n"
      && has(f.get(joinPath(joinPath(one, "run-worker"), "SKILL.md")), "Line two, corrected.") && f.has(joinPath(joinPath(joinPath(one, "run-worker"), "scripts"), "go.py")), r.dump());
  check("drafts install: ...and says where the old copy is", has(r["said"].get<std::string>(), "The copy it replaced is kept in " + kept + " (and 1 more beside it)."), r["said"].dump());

  // the same text again: nothing to install; Discard clears it and keeps a copy
  f.put(joinPath(joinPath(D, "run-worker"), "SKILL.md"), md("run-worker", "Line one.\nLine two, corrected.\nLine three.\n"));
  ds = sd::find(sources(), s, targets(), f);
  check("drafts: the installed text again is `same`", stateOf(ds, "run-worker") == "same", stateOf(ds, "run-worker"));
  r = sd::install(ds[0], targets(), at(KEEP), "20261227-1400", f);
  check("drafts install: `same` installs nothing and leaves the draft", r["ok"] == false && r["said"] == "Nothing to install: the installed skill is this text already." && f.has(joinPath(joinPath(D, "run-worker"), "SKILL.md")), r.dump());
  r = sd::discard(ds[0], at(KEEP), "20261227-1400", f);
  check("drafts discard: a copy is kept, the draft is removed", r["ok"] == true && f.has(joinPath(joinPath(joinPath(at(KEEP), "discarded"), "codex-run-worker-20261227-1400"), "SKILL.md")) && !f.stat(joinPath(D, "run-worker")).exists, r.dump());

  // a refused draft is never written, whatever is asked
  f.put(joinPath(joinPath(D, "deck"), "SKILL.md"), md("deck", "Mine now.\n"));
  ds = sd::find(sources(), s, targets(), f);
  r = sd::install(*named(ds, "deck"), targets(), at(KEEP), "20261227-1500", f);
  // (the deck's own `deck` skill is there since its Install above: it must still be the shipped text)
  check("drafts install: a refused draft writes nothing", r["ok"] == false && has(r["said"].get<std::string>(), "Not installed: the deck ships a skill of this name") && f.get(joinPath(joinPath(one, "deck"), "SKILL.md")) == md("deck") && f.has(joinPath(joinPath(D, "deck"), "SKILL.md")), r.dump());
}

void testNeverThrough() {
  // the installed copy is a link: refused, nothing written
  { F f; ship(f);
    const std::string one = at(HOME + "\\.codex\\skills");
    f.put(joinPath(joinPath(one, "mine"), "SKILL.md"), md("mine", "The linked one.\n")); f.link(joinPath(one, "mine"));
    f.put(joinPath(joinPath(draftsDir(), "mine"), "SKILL.md"), md("mine", "New.\n"));
    const sk::Shipped s = sk::shipped(at(ROOT), f);
    const std::vector<sd::Draft> ds = sd::find(sources(), s, { { "codex", "", one } }, f);
    const json r = sd::install(ds[0], { { "codex", "", one } }, at(KEEP), "t", f);
    check("drafts: an installed copy that is a link is never written through", has(stateOf(ds, "mine"), "is a link") && r["ok"] == false && has(f.get(joinPath(joinPath(one, "mine"), "SKILL.md")), "The linked one."), stateOf(ds, "mine") + " | " + r.dump()); }
  // a skill the deck itself installed under that name for the kind (an older deck's): refused
  { F f; ship(f);
    const std::string one = at(HOME + "\\.codex\\skills");
    f.put(joinPath(joinPath(one, "old-one"), "SKILL.md"), md("old-one"));
    f.put(joinPath(joinPath(one, "old-one"), sk::kMarker), json{ { "by", "Flight Deck" }, { "kind", "codex" }, { "version", 9 }, { "files", { { "SKILL.md", "x" } } } }.dump());
    f.put(joinPath(joinPath(draftsDir(), "old-one"), "SKILL.md"), md("old-one", "New.\n"));
    const sk::Shipped s = sk::shipped(at(ROOT), f);
    const std::vector<sd::Draft> ds = sd::find(sources(), s, { { "codex", "", one } }, f);
    check("drafts: a skill the deck installed there is not replaced by a draft", has(stateOf(ds, "old-one"), "the deck installed a skill of this name there"), stateOf(ds, "old-one")); }
  // the person's own skill of that name, no marker: a change; kept, then replaced on the click
  { F f; ship(f);
    const std::string one = at(HOME + "\\.codex\\skills");
    f.put(joinPath(joinPath(one, "own"), "SKILL.md"), md("own", "Hand made.\n"));
    f.put(joinPath(joinPath(one, "own"), "extra.txt"), "stays");
    f.put(joinPath(joinPath(draftsDir(), "own"), "SKILL.md"), md("own", "Drafted.\n"));
    const sk::Shipped s = sk::shipped(at(ROOT), f);
    const std::vector<sd::Draft> ds = sd::find(sources(), s, { { "codex", "", one } }, f);
    const json r = sd::install(ds[0], { { "codex", "", one } }, at(KEEP), "t", f);
    check("drafts: a hand-made skill of that name is a change: kept whole first, then written; a file only it had stays",
      stateOf(ds, "own") == "changes" && r["ok"] == true && has(f.get(joinPath(joinPath(joinPath(at(KEEP), "replaced"), "codex-own-t"), "SKILL.md")), "Hand made.")
        && has(f.get(joinPath(joinPath(one, "own"), "SKILL.md")), "Drafted.") && f.get(joinPath(joinPath(one, "own"), "extra.txt")) == "stays", stateOf(ds, "own") + " | " + r.dump()); }
  // the copy to keep cannot be made: nothing is written, the draft stays
  { F f; ship(f);
    const std::string one = at(HOME + "\\.codex\\skills");
    f.put(joinPath(joinPath(one, "own"), "SKILL.md"), md("own", "Hand made.\n"));
    f.put(joinPath(joinPath(draftsDir(), "own"), "SKILL.md"), md("own", "Drafted.\n"));
    f.failCopy = "replaced";
    const sk::Shipped s = sk::shipped(at(ROOT), f);
    const std::vector<sd::Draft> ds = sd::find(sources(), s, { { "codex", "", one } }, f);
    const json r = sd::install(ds[0], { { "codex", "", one } }, at(KEEP), "t", f);
    check("drafts: when the old copy cannot be kept, nothing is written and the draft stays", r["ok"] == false && has(f.get(joinPath(joinPath(one, "own"), "SKILL.md")), "Hand made.") && f.has(joinPath(joinPath(draftsDir(), "own"), "SKILL.md")) && has(r["said"].get<std::string>(), "The draft stays."), r.dump()); }
  // two accounts sharing one folder: written once
  { F f; ship(f);
    const std::string one = at(HOME + "\\.codex\\skills");
    f.makeDirs(one);
    f.put(joinPath(joinPath(draftsDir(), "solo"), "SKILL.md"), md("solo"));
    const sk::Shipped s = sk::shipped(at(ROOT), f);
    const std::vector<sk::Target> same = { { "codex", "a", one }, { "codex", "b", one } };
    const std::vector<sd::Draft> ds = sd::find(sources(), s, same, f);
    const json r = sd::install(ds[0], same, at(KEEP), "t", f);
    check("drafts: a folder two accounts share is written once", r["ok"] == true && r["installed"].size() == 1, r.dump()); }
  check("drafts: what a plain skill name is", sd::nameOk("run-worker") && sd::nameOk("a_1") && !sd::nameOk("") && !sd::nameOk("-x") && !sd::nameOk("a/b") && !sd::nameOk("a..b") && !sd::nameOk("a b") && !sd::nameOk(std::string(65, 'a')));
}

// ---------------------------------------------------------------- the deck's calls (deck_skilldrafts.cpp)
// (every answer is kept as a plain `json`, not a const one: a missing key then reads as null instead of being undefined)
void testDeckDrafts() {
  const std::string draft = P("C:\\home\\codex\\.flight-deck\\skill-drafts\\run-worker"), S(1, fake::sep());
  Rig r; ship(r.files);
  r.env.env.emplace_back("CLAUDE_DECK_CODEX", P("C:\\fake\\codex.exe")); r.files.put(P("C:\\fake\\codex.exe"), "MZ");
  r.files.makeDirs(P("C:\\home\\.codex")); r.files.makeDirs(P("C:\\home\\.codex\\skills")); r.files.makeDirs(P("C:\\home\\codex"));
  r.opt.skillsRoot = P(ROOT);
  const ClientId w = r.boot();
  check("deck drafts: none waiting, none listed, nothing said in the live state", r.res(w, "deckSkills")["drafts"] == json::array() && !r.fresh().contains("skillDrafts"));
  r.files.put(draft + S + "SKILL.md", md("run-worker"));
  json v = r.res(w, "deckSkills");
  json d0 = v["drafts"].empty() ? json::object() : v["drafts"][0];
  check("deck drafts: a draft in Codex's standard start folder is listed with what Settings already asks (no tile needs to be open)",
    v["drafts"].size() == 1 && d0["kind"] == "codex" && d0["name"] == "run-worker" && d0["state"] == "new" && d0["dir"] == draft && d0["tiles"].empty() && d0["line"] == "run-worker (Codex): a new skill, 1 file, " + std::to_string(md("run-worker").size()) + " bytes", v.dump());
  json pick = json::array({ { { "kind", "codex" }, { "name", "run-worker" }, { "dir", draft }, { "hash", d0.value("hash", "") } } });
  json rd = r.res(w, "skillDraftRead", pick);
  const std::string text = r.files.get(P("C:\\state\\skill-drafts\\review\\codex-run-worker.txt"));
  check("deck drafts: Read writes the text into the deck's own folder and names it", rd["ok"] == true && rd["path"] == P("C:\\state\\skill-drafts\\review\\codex-run-worker.txt") && text.find("SKILL DRAFT: run-worker  (for Codex)") == 0 && rd["text"] == text && rd["hash"] == d0["hash"], rd.dump().substr(0, 400));
  { json a = r.call(w, "skillDraftInstall", pick), b = r.call(w, "skillDraftDiscard", pick);
    check("deck drafts: a deck on a scratch state folder installs and discards nothing, and says so", a["t"] == "err" && a["error"] == "this deck runs on a scratch state folder: it installs no skills" && b["t"] == "err"
      && r.files.has(draft + S + "SKILL.md") && !r.files.stat(P("C:\\home\\.codex\\skills\\run-worker")).exists, a.dump() + b.dump()); }
  { const ClientId ph = r.deck->addRemote();
    check("deck drafts: refused for a phone, all three calls", str(r.call(ph, "skillDraftRead", pick)["error"]).compare(0, 18, "not from the phone") == 0 && r.call(ph, "skillDraftInstall", pick)["t"] == "err" && r.call(ph, "skillDraftDiscard", pick)["t"] == "err"); }
  r.advance(30000);
  check("deck drafts: the look finds it: the live state counts it and the log says where to go", r.fresh().value("skillDrafts", 0) == 1 && r.log.count("[skills] 1 skill draft waits for you: Settings > Providers > Deck skills") == 1, r.log.all().substr(0, 500));

  // a deck that may install: only the draft as it was shown
  Rig e; e.files = r.files; e.files.clock = &e.clock; e.opt.skillsRoot = P(ROOT); e.opt.skillsInstall = true; e.opt.allowClaude = true;
  e.env.env.emplace_back("CLAUDE_DECK_CODEX", P("C:\\fake\\codex.exe"));
  const ClientId ew = e.boot();
  const std::string cx = str(e.res(ew, "newTile", json::array({ { { "kind", "codex" }, { "cwd", P("C:\\work\\cx") } } })));
  check("deck drafts: a Codex tile is told where a draft goes (CLAUDE_DECK_SKILL_DRAFTS, in its own start folder)", !e.ptys.spawned.empty() && hasEnv(e.ptys.spawned.back().env, "CLAUDE_DECK_SKILL_DRAFTS", P("C:\\work\\cx\\.flight-deck\\skill-drafts")), cx);
  e.files.put(P("C:\\work\\cx\\.flight-deck\\skill-drafts\\mine\\SKILL.md"), md("mine"));
  e.advance(30000);
  check("deck drafts: a tile with a draft in its folder is marked, and the deck made nothing there", e.tile(cx).value("skillDrafts", 0) == 1 && e.fresh().value("skillDrafts", 0) == 2, e.tile(cx).dump().substr(0, 300));
  { json stale = pick; stale[0]["hash"] = "0000";
    json no = e.res(ew, "skillDraftInstall", stale);
    check("deck drafts: Install with another hash than the draft's own is refused: read it again", no["ok"] == false && no["said"] == "The draft changed since you read it. Read it again first." && !e.files.stat(P("C:\\home\\.codex\\skills\\run-worker")).exists, no.dump()); }
  json done = e.res(ew, "skillDraftInstall", pick);
  check("deck drafts: Install writes it into Codex's skills folder, removes the draft, and answers with the drafts that are left",
    done["ok"] == true && e.files.get(P("C:\\home\\.codex\\skills\\run-worker\\SKILL.md")) == md("run-worker") && !e.files.has(draft + S + "SKILL.md") && done["drafts"].size() == 1 && done["drafts"][0]["name"] == "mine"
      && done["drafts"][0]["tiles"].size() == 1 && done["drafts"][0]["tiles"][0]["id"] == cx, done.dump().substr(0, 600));
  check("deck drafts: the log says what was installed", e.log.count("[skills] skill draft run-worker (codex): Installed run-worker for Codex.") == 1, e.log.all().substr(0, 700));
  { json m = done["drafts"][0];
    json gone = e.res(ew, "skillDraftDiscard", json::array({ { { "kind", "codex" }, { "name", "mine" }, { "dir", m["dir"] }, { "hash", m["hash"] } } }));
    check("deck drafts: Discard keeps a copy in the deck's folder, removes the draft, and the tile's mark goes", gone["ok"] == true && gone["drafts"].empty() && !e.files.has(P("C:\\work\\cx\\.flight-deck\\skill-drafts\\mine\\SKILL.md"))
      && str(gone["kept"]).find(P("C:\\state\\skill-drafts\\discarded\\codex-mine-")) == 0 && e.files.has(str(gone["kept"]) + S + "SKILL.md") && !e.tile(cx).contains("skillDrafts") && !e.fresh().contains("skillDrafts"), gone.dump().substr(0, 500)); }
  { json again = e.res(ew, "skillDraftRead", pick);
    check("deck drafts: a draft that is gone is said so", again["ok"] == false && again["said"] == "That draft is no longer there.", again.dump()); }
}
}  // namespace

void testSkillDrafts() {
  testFolderCopy(); testFind(); testInstall(); testNeverThrough(); testDeckDrafts();
}
