// core/deck/prompts.hpp - THE PROMPTS THE DECK SENDS, in one table (2026-12-16: "the prompts are read from a file
// rather than hardcoded, in case people want to use different prompts"). lib/prompts.js is the same table for the
// Electron deck; docs/work/.../2026-12-16-feat-prompts-from-files.md "THE CONTRACT" is what both are written against.
//
// An ID names one prompt: <provider>.<name>[.<variant>], lower case.
//   provider   claude | gemini | codex | grok
//   pause.<kind>, resume.<kind>          kind = deck | pc | account | wifi          (pause.hpp pauseKinds)
//   prep.<variant>, prep-busy.<variant>  variant = continue | park | desk | quick   (Prepare for compaction's first prompt:
//                                        at an idle prompt, and the words typed into a BUSY session in its place)
//   compact, carry-on                    the /compact line, and the prompt after the compaction
//   end, end-busy                        End session: at an idle prompt, and typed into a busy session
//   compact-nudge                        the note "think about compacting" typed once into a working session whose context
//                                        passed settings.compactNudgeTokens (Claude, Gemini and Codex have it, a Grok tile none; {context} = its tokens then)
//   list.stop, list.note, list.restore   THE THREE LISTS (below): never sent by themselves, never a menu row
// 24 ids a provider, 96 in all (ids(), in the order above, provider by provider; lib/prompts.js has the same 96).
//
// builtin(id) is what the deck sends when the user has no file for that id: exactly what it sent before there were
// files. It CALLS the texts where they live (pause.hpp, gemini_prompts.hpp, codex_prompts.hpp, grok_prompts.hpp) and holds only the ones
// that lived in the native shell alone (Claude's prep / prep-busy / compact / carry-on / end / end-busy / compact-nudge). "" = this
// provider has no such prompt: a view shows no menu row for it.
//
// THE THREE LISTS (2026-12-16: "can the prompts be structured for each model so that 'stop all {things you might
// be doing} ...' and it can define {things you might be doing} elsewhere ... so that its easy to add slack to codex"):
//   <p>.list.stop     {stopList}      what a session of this provider may have running, to be stopped
//   <p>.list.note     {noteList}      what to write down about it, beyond the prompt's own words
//   <p>.list.restore  {restoreList}   what to take up again after a resume, beyond the prompt's own words
// The TEMPLATE of an id is its text with those placeholders in it; its TEXT is the template with the three lists of ITS
// provider filled in (each list = the user's file, else the built-in list). A line that holds the placeholder of an
// empty list is left out whole; nothing else of a text changes, and a list's own text is not searched for them.
// {pauseFile} and {restartedAt} stay in a text: they are filled when it is typed (pause.hpp pauseFill).
// builtin(id) is the built-in TEXT; builtinTemplate(id) the built-in template. For Claude and Gemini the template is
// COMPUTED (each built-in list phrase, wherever it stands word for word, turned back into its placeholder), so no
// prompt is typed twice and the text cannot drift; codex_prompts.hpp and grok_prompts.hpp hold their templates themselves:
// nothing but this table may read those headers (a text of them sent as it stands would carry a raw {stopList}).
//
// Store holds THE USER'S OWN texts: one file a prompt, <state folder>/prompts/<id>.txt. THE RULE, everywhere:
// the text of an id = the user's file when there is one, else the built-in (its lists filled in either way).
#pragma once
#include "seams.hpp"
#include <map>
#include <string>
#include <vector>

namespace deck { namespace core { namespace prompts {

// every id, in a fixed order: claude, gemini, codex, grok; in each: pause.deck pause.pc pause.account pause.wifi,
// resume.<the same four>, prep.continue prep.park prep.desk prep.quick, prep-busy.<the same four>, compact, carry-on,
// end, end-busy, compact-nudge, list.stop, list.note, list.restore
const std::vector<std::string>& ids();
bool known(const std::string& id);
bool isList(const std::string& id);               // one of the three lists of a provider (a known id)
// the built-in text of an id, its built-in lists filled in; "" for an id that is not known, and for a prompt its
// provider does not have (a list: the built-in list, "" = an empty one)
std::string builtin(const std::string& id);
// the same with {stopList}, {noteList}, {restoreList} still in it (a list: the list)
std::string builtinTemplate(const std::string& id);
// the three lists of one provider, and a template with them filled in: ONE pass (what a list holds is not searched),
// each line that holds the placeholder of an empty list left out with its line break
struct Lists { std::string stop, note, restore; };
std::string fillLists(const std::string& text, const Lists& lists);
// a tile's kind -> its provider: "claude" / "cloud" -> "claude", "agy" -> "gemini", "codex" -> "codex", "grok" -> "grok", else ""
std::string providerOf(const std::string& kind);
// the parts ids() is made of, in its order
const std::vector<std::string>& providers();      // claude, gemini, codex, grok
const std::vector<std::string>& prepVariants();   // continue, park, desk, quick
const std::vector<std::string>& listNames();      // stop, note, restore
// <dir>/README.txt as writeDefaults writes it (what the folder is, the ids, the placeholders, the three lists, how to
// change one); lib/prompts.js readme() is the same text, word for word (test/prompts-unit.js)
std::string readme();

// the longest text a user's file may hold, and the longest a text may be with its lists filled in, in UTF-16 units
// (the held prompts' own cap, held.cpp TEXT_MAX)
constexpr size_t kMaxUnits = 20000;
constexpr uint64_t kMaxBytes = 1024 * 1024;   // a file over this is over kMaxUnits without being read
// how often look() reads the folder again, at most
constexpr double kLookEveryMs = 5000;

// The user's own prompts: <dir>/<id>.txt, flat. A file is UTF-8 (a BOM is dropped; bytes that are not UTF-8 become
// U+FFFD, as Node reads them), CR LF is read as LF, then it is trimmed (JavaScript's trim). Empty after that = no file.
// Over kMaxUnits = ignored, and the log says so once per change of that file. A name that is not <a known id>.txt -
// README.txt, the defaults folder, anything else - is ignored, never an error.
// A look's file half (2026-12-17: the deck lists the folder every 5 s; on a busy disk that held its main thread): what
// the store knew of each file (plan), and what the look found - each <known id>.txt with its stat, and its bytes when
// it changed and is not too long to read. promptsLookAt does the file calls and touches nothing else: any thread may.
struct LookPlan { std::string dir; std::map<std::string, std::pair<uint64_t, double>> known; };   // id -> (size, mtimeMs)
struct LookFile { std::string id, name; uint64_t size = 0; double mtimeMs = 0; bool same = false, big = false, read = false; std::string bytes; };
struct Look { std::string dir; std::vector<LookFile> files; };
Look promptsLookAt(Files& files, const LookPlan& plan);

struct Store {
  // Read the folder: ONE listing, a stat for each <known id>.txt in it, and a file is read again only when its size
  // or its time changed; a file that is gone stops counting. Looks at most every kLookEveryMs (by `now`): a call
  // sooner than that after the last look of the same folder does nothing, so the deck may call it at every meta
  // pass. No folder = no file. `log`: one line for a file over the cap, and one when a file starts or stops counting;
  // one for a text that is over the cap only with its lists filled in (the built-in text is used).
  void look(const std::string& dir, Files& files, double now, Log* log = nullptr);
  // The same in two halves: due() = look() would read the folder now; plan() for promptsLookAt (beside the deck's
  // thread); lookWith() applies what it found (on the deck's thread), as look() would have.
  bool due(const std::string& dir, double now) const { return !(looked_ && dir == dir_ && now >= lookedAt_ && now - lookedAt_ < kLookEveryMs); }
  LookPlan plan(const std::string& dir) const;
  void lookWith(Look& look, double now, Log* log = nullptr);
  // THE RULE: the user's file when there is one in force, else the built-in - the provider's lists filled in. Of a
  // list id: the list in force.
  std::string text(const std::string& id) const;
  // the meta's `prompts`: { "<id>": "<finished text>" } of ONLY the ids whose text is not builtin(id) ({} = none): a
  // prompt with a file of the user's, and every prompt a changed list stands in. Never a list: a view needs none.
  json overrides() const;
  // The reference copies, written at the deck's start: <dir>/defaults/<id>.txt, the TEMPLATE of every id whose built-in
  // is not blank, and <dir>/README.txt; each only when its content differs. Never a file <dir>/<id>.txt: those are the user's.
  void writeDefaults(const std::string& dir, Files& files);

  bool has(const std::string& id) const;            // a user's file is in force for this id
  size_t looks() const { return looks_; }           // how many times the folder was really read (the tests' count)

 private:
  // one <id>.txt as last read: its size and time then, and its text when it is in force (ok)
  struct Seen { uint64_t size = 0; double mtimeMs = 0; bool ok = false; std::string text; };
  std::map<std::string, Seen> seen_;                // by id
  std::string own(const std::string& id) const;     // the user's file as it stands (its placeholders in it), "" = none in force
  void refill(Log* log);                            // filled_ again, after a look that changed something
  std::map<std::string, std::string> filled_;       // id -> its finished text, for ONLY the ids where that is not builtin(id)
  std::map<std::string, size_t> over_;              // id -> the length of a finished text over the cap (said once)
  std::string dir_; bool looked_ = false; double lookedAt_ = 0; size_t looks_ = 0;
};

}}}  // namespace deck::core::prompts
