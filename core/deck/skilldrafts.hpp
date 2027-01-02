// core/deck/skilldrafts.hpp - SKILL DRAFTS: a skill a session wrote, read and approved by the person before it is
// installed (0.9.12; 2026-12-27, ask page r70: "Stay read-only, and the deck gets an approve step in the next
// version").
//
// WHY. A Codex, Gemini or Grok session behind a sandbox cannot write its own skills folder, and should not: a skill is a
// standing instruction every later session of that kind follows, so text nobody has read would stay for good. Until now
// such a session left a draft somewhere in its own folder and said so, and the draft waited for somebody to notice it.
//
// WHAT. A session writes its draft into ONE place inside its own start folder, which it may write already:
//     <start folder>/.flight-deck/skill-drafts/<name>/SKILL.md      (and the skill's other files beside it)
// The deck finds it (deck_skilldrafts.cpp: the folders of its Codex, Gemini and Grok tiles), names it in Settings >
// Providers > Deck skills, writes a text the person reads (review), and on Install copies it into every skills folder of
// that kind as the deck writes its own skills (skills.hpp: the marker file, a link never written through), keeping the
// copy it replaces. Discard keeps a copy and removes the draft. No session installs anything: both are a person's click.
//
// THE RULES, for one draft:
//   new        no skill of that name is installed for the kind            -> Install copies it
//   changes    one is installed and differs                                -> Install keeps the old one, then writes
//   same       the installed one is this text already                      -> nothing to install; Discard clears the draft
//   refused    it cannot be installed, and `why` says so:
//                - the folder's name is not a plain skill name, or is not the name its SKILL.md gives
//                - its SKILL.md has no name and description at its top
//                - the deck ships a skill of that name for the kind (a draft never replaces the deck's own)
//                - it is a link, holds a link, or the installed copy is one
//                - it is larger than a skill is (files, bytes, depth)
//                - there is no skills folder for the kind on this computer
// A Gemini session reads its start folder's own <folder>/.agents/skills/<name> before the installed skill of that name. Where
// there is such a copy, an install changes nothing for the sessions of that folder, so the list, the text to read and the answer
// to Install all say so and name the file (`own`; 2027-01-02). The deck does not write that file: it belongs to the folder.
// A folder without a SKILL.md is not a draft yet (a session may be writing it) and is not named at all.
//
// PURE: files through the Files seam only, so it may run beside the deck's thread (seams.hpp Worker).
#pragma once
#include "seams.hpp"
#include "skills.hpp"
#include <map>
#include <string>
#include <vector>

namespace deck { namespace core { namespace skilldrafts {

constexpr const char* kFolder = "skill-drafts";                        // in <start folder>/.flight-deck/
constexpr size_t kMaxDrafts = 20;                                      // looked at in one folder
constexpr size_t kMaxFiles = 40;                                       // in one draft
constexpr size_t kMaxFileBytes = 256 * 1024;                           // one file
constexpr size_t kMaxBytes = 1024 * 1024;                              // one draft
constexpr int kMaxDepth = 4;                                           // folders inside a draft

struct TileRef { std::string id, title; };
// one drafts folder, with the tiles that start in the folder above it
struct Source { std::string dir, kind; std::vector<TileRef> tiles; };

struct Draft {
  std::string kind, name, dir;                                         // dir: the draft's own folder
  std::string state, why;                                              // new | changes | same | refused; why: for refused
  std::string hash;                                                    // of all its files: what the person read is what gets installed
  std::map<std::string, skills::File> files;                           // by its path in the draft, '/' between folders
  std::vector<TileRef> tiles;
  size_t bytes = 0;
  std::string own;                                                     // a Gemini draft: the start folder's own copy of this skill (.agents/skills), which a session there reads first; "" = none
};

bool nameOk(const std::string& name);                                  // a plain skill name: a letter or digit, then letters, digits, - and _ (64 at most)

// every draft in the sources' folders, in their order, then by name
std::vector<Draft> find(const std::vector<Source>& sources, const skills::Shipped& shipped, const std::vector<skills::Target>& targets, Files& files);
// for the shells: [{ kind, name, dir, state, why, hash, files: n, bytes, tiles: [{ id, title }], line }]
json listOf(const std::vector<Draft>& drafts);
// how many drafts wait (a listing only, nothing is read): in each tile's folder, and in all the sources together
struct Waiting { std::map<std::string, size_t> tiles; size_t total = 0; };
Waiting waiting(const std::vector<Source>& sources, Files& files);

// The text a person reads before deciding: what it is, where it would go, each file whole, and for a change what
// differs from the installed copy.
std::string review(const Draft& d, const std::vector<skills::Target>& targets, Files& files);

// Install: into every skills folder of the draft's kind (a folder several accounts share is written once). A copy it
// replaces is kept under <keep>/replaced/ first. Then the draft is removed from the session's folder.
// { ok, installed: [paths], kept: [paths], failed: [paths], cleared: bool, said }
json install(const Draft& d, const std::vector<skills::Target>& targets, const std::string& keep, const std::string& stamp, Files& files);
// Discard: a copy under <keep>/discarded/, then the draft is removed. { ok, kept: path, cleared, said }
json discard(const Draft& d, const std::string& keep, const std::string& stamp, Files& files);

// One of the person's three actions on a draft the list named: what = "read" | "install" | "discard", args = { kind,
// name, dir, hash } as the list gave them. The drafts are found afresh; one that is gone is said so.
//   read      the review written to <keep>/review/<kind>-<name>.txt: { ok, path, hash, text, said }
//   install   only the draft as it was shown (its hash; otherwise "read it again"): install()'s answer
//   discard   the same check, then discard()'s answer
json act(const std::string& what, const json& args, const std::vector<Source>& sources, const skills::Shipped& shipped,
  const std::vector<skills::Target>& targets, const std::string& keep, const std::string& stamp, Files& files);

}}}  // namespace deck::core::skilldrafts
