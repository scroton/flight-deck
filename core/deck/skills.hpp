// core/deck/skills.hpp - THE DECK'S SKILLS, installed for each kind of session (2026-12-16: "codex needs to see the
// skills that we use in the claude deck, and we need to make sure the skills get shipped (for each model) with both
// versions of the claude deck"). lib/skills.js is the same for the Electron deck, function by function and word for word
// (test/skills-unit.js, core/test/deck/skills_test.cpp); docs/work/.../2026-12-16-feat-prompts-from-files.md "The deck's
// skills, shipped for each kind of session" is what both are written against.
//
// WHAT IS SHIPPED, beside the deck (the package's folder; a source checkout's root has the same):
//   skills/<name>/          Claude's      skills-gemini/<name>/   Gemini's      skills-codex/<name>/   Codex's
//   skills-grok/<name>/     Grok's (into <GROK_HOME or ~/.grok>/skills, only where Grok is found; row 3.3)
//   bin/deck-link, bin/deck-tile-model    the two commands some of them run
//   skills/shipped.json     { "version": n }: goes up with every change of any of them (tools/gen-skills-version.js)
// A skill is a folder with a SKILL.md, found by LISTING: one more folder needs no change here. Its tests, a __pycache__,
// a dot file and the settings.json a person's use of it leaves behind are not part of it.
//
// WHERE IT GOES (the deck says: deck_skills.cpp): each Claude account's skills/, $CODEX_HOME/skills, each Gemini
// install's .gemini/config/skills, and ~/.local/bin for the commands.
//
// THE RULES, for one skill in one folder:
//   missing     not there                                                -> Install copies it
//   same        there, with the deck's own text                          -> nothing
//   ours        the deck put it there, nobody changed it, it is older    -> Install updates it (and so does the start of a
//                                                                           newly installed deck, without a click)
//   different   anything else: the person's own, or one he changed       -> LEFT ALONE, and named in the answer
//   linked      a link (it, or a folder or file in it), or the folder belongs to another kind of session -> the same
// Nothing is ever deleted, a link is never replaced, and a folder that several accounts share through a link is written
// ONCE. How the deck knows its own: a marker file in the installed skill, .flight-deck.json, with the sha256 of each file
// as installed (for the commands: one in ~/.local/bin, an entry each). A file the person ADDED (the ask-page skill's
// settings.json) is not looked at. Line ends do not count: CR LF and LF are the same text.
//
// PURE: files through the Files seam only, so it may run beside the deck's thread (seams.hpp Worker).
#pragma once
#include "seams.hpp"
#include <map>
#include <string>
#include <vector>

namespace deck { namespace core { namespace skills {

constexpr const char* kMarker = ".flight-deck.json";

struct File { std::string bytes, hash; };                              // hash: hashOf(bytes)
struct Skill { std::string name; std::map<std::string, File> files; };  // by its path in the skill, '/' between folders
struct Shipped {
  int version = 0;                                                     // skills/shipped.json; 0 = it has none
  std::map<std::string, std::vector<Skill>> kinds;                     // claude | gemini | codex | grok, and command (one file each)
  bool any() const;                                                    // at least one skill
};
// what stands beside the deck, read whole; nothing there = an empty one
Shipped shipped(const std::string& root, Files& files);
// is `root` a PACKAGE (an installed deck's folder), not a source checkout: it has skills/shipped.json, and neither a .git
// (a checkout's, a worktree's) nor the core/ folder a source tree has. Only a package refreshes anything by itself.
bool packaged(const std::string& root, Files& files);

struct Target { std::string kind, label, dir; };                       // one skills folder; label: whose ("" = the only one)
struct Item {
  std::string kind, name, label, dir, path;                            // dir: the target's folder; path: the skill in it
  std::string state;                                                   // missing | same | ours | different | linked
  bool shared = false;                                                 // the same real folder as a target before it: counted, never written again
};
// the plan: one item per shipped skill and target of its kind, in the order of the targets, then of the names
std::vector<Item> plan(const Shipped& s, const std::vector<Target>& targets, Files& files);

// For Settings: { available, version, lines: [a line per kind of session], missing, older }. `available` false = no
// skills are shipped with this deck (then the rest is empty): a view shows nothing.
json view(const Shipped& s, const std::vector<Target>& targets, Files& files);

// What the plan allows, done. Install: the missing ones copied, ours updated. Refresh (the deck's start): only ours, and
// only when the shipped version is HIGHER than the one installed (two decks of different ages never take turns).
// view() as it is afterwards, with { installed, updated: how many, done: [paths], left: [items left alone], failed:
// [items that could not be written], said: the sentence for the person }.
enum class Mode { Install, Refresh };
json apply(const Shipped& s, const std::vector<Target>& targets, Files& files, Mode mode);

std::string hashOf(const std::string& bytes);                          // sha256 in hex, CR LF read as LF

}}}  // namespace deck::core::skills
