// core/deck/prompts.cpp - see prompts.hpp.
#include "prompts.hpp"
#include "codex_prompts.hpp"
#include "edition.hpp"
#include "gemini_prompts.hpp"
#include "grok_prompts.hpp"
#include "pause.hpp"
#include "util.hpp"
#include "viewer.hpp"                  // viewerUtf8: bytes -> text the way Node reads a file as 'utf8'
#include "../session/jsutil.hpp"       // js::trim
#include "../session/replay.hpp"       // utf16Length
#include <set>

namespace deck { namespace core { namespace prompts {

namespace js = deck::session::js;

// ---------------------------------------------------------------- Claude's own texts
// The ones that lived only in the native shell (windows/src/app.cpp prepCompactTexts / prepCompactBusyText /
// endSessionSpecs / endSessionBusyText until 2026-12-16) and in the renderer (35-groups.js): moved here byte for byte.
// The pause and resume texts stay in pause.hpp.
//
// Prepare for compaction (2026-12-02, 2026-12-07 "it doesn't resume on its own"): the prep-compact skill with a
// variant, then the /compact line, and - for every variant but park, which stays stopped - a carry-on that makes the
// session pick its work up again.
static const char* const kClaudeCompact = "/compact Lead the summary with the CHECKPOINT block from your last reply, verbatim, and open its Read first file before acting; keep the user's rulings, numbers, holds, open IDs, and exact next step in full, and summarise finished work to one line each.";
static const char* const kClaudeCarryOn = "Carry on: open the \"Read first\" file named in the CHECKPOINT block at the top of your summary, then continue with its Next step. If you are a long-running desk, take up your standing duties again.";
static std::string claudePrep(const std::string& variant) { return "/prep-compact " + variant; }
// a session BUSY at the click gets plain words (a slash command typed mid-turn is not expanded until the turn ends)
static std::string claudePrepBusy(const std::string& variant) {
  return "Asked while you are working: run the prep-compact skill now with the argument \"" + variant + "\" (the same as /prep-compact " + variant + "). Do what it says, then end your turn.";
}
// End session (2026-12-08): the end-session skill, one prompt
static const char* const kClaudeEnd = "/end-session";
static const char* const kClaudeEndBusy = "Asked while you are working: run the end-session skill now (the same as /end-session). Do what it says, then end your turn.";
// The note "think about compacting" (2026-12-23: "send them something like 'think about compacting' after 400 and then
// it can do that when it's convenient for the session"): typed once into a working Claude session whose context has
// passed settings.compactNudgeTokens (deck_more.cpp compactNudgeTick, which fills {context}). lib/prompts.js CLAUDE_COMPACT_NUDGE.
static const char* const kClaudeCompactNudge = "A note from the deck, not from your user: this session's context is now about {context} tokens, past the size the deck is set to mention. Think about compacting. Nothing is forced and it is not urgent: choose the moment yourself, at a point that suits the work (a step finished, nothing half-written). Then save your state to a file as the prep-compact skill says, run `deck-ctl compact`, and end your turn: the deck types /compact once the turn has ended, and the carry-on after the compaction. If your user is working with you right now, tell them in one line and go on. No answer to this note is needed: carry on with what you were doing.";

// ...and a Gemini or Codex tile's (0.9.11; 2026-12-27: "this needs to be for all agent types"): the same note; the
// command is named as their deck skill teaches it. A Grok tile has none: the deck types into Grok only at its idle
// prompt, where a note would begin a turn nobody asked for.
static const char* const kAgentCompactNudge = "A note from the deck, not from your user: this session's context is now about {context} tokens, past the size the deck is set to mention. Think about compacting. Nothing is forced and it is not urgent: choose the moment yourself, at a point that suits the work (a step finished, nothing half-written). Then save your state to a file as the prep-compact skill says, run the deck's command `deck-ctl compact` (through node, as the deck skill says), and end your turn: the deck types /compact once the turn has ended, and the carry-on after the compaction. If your user is working with you right now, tell them in one line and go on. No answer to this note is needed: carry on with what you were doing.";

// ---------------------------------------------------------------- Gemini's three lists, for its OWN texts
// Each phrase stands word for word in gemini_prompts.hpp (prompts_test.cpp: every pause and resume text but the ones
// that say it in other words has its placeholder). Without those texts (the public edition) a Gemini tile's lists are
// Claude's with the words swapped, as its texts are. lib/prompts.js GEMINI_LISTS.
static const char* const kGeminiListStop = "background commands, schedule timers/crons, workflows, and open ask.py waits";
static const char* const kGeminiListNote = "for each Slack channel or DM monitored read-only, the newest message timestamp (ts) read";
static const char* const kGeminiListRestore = "Slack (read-only): for each channel or DM listed, read only messages after the recorded ts (slack-ro MCP or oncall_read.py); hand any needed reply to a Claude session via deck-link or handoffs/to-claude/.";

// ---------------------------------------------------------------- the ids
const std::vector<std::string>& providers() { static const std::vector<std::string> p = { "claude", "gemini", "codex", "grok" }; return p; }
const std::vector<std::string>& prepVariants() { static const std::vector<std::string> v = { "continue", "park", "desk", "quick" }; return v; }

const std::vector<std::string>& listNames() { static const std::vector<std::string> l = { "stop", "note", "restore" }; return l; }

const std::vector<std::string>& ids() {
  static const std::vector<std::string> all = [] {
    std::vector<std::string> o;
    for (const std::string& p : providers()) {
      for (const char* name : { "pause", "resume" }) for (const std::string& k : pauseKinds()) o.push_back(p + "." + name + "." + k);
      for (const char* name : { "prep", "prep-busy" }) for (const std::string& v : prepVariants()) o.push_back(p + "." + name + "." + v);
      for (const char* name : { "compact", "carry-on", "end", "end-busy", "compact-nudge" }) o.push_back(p + "." + name);
      for (const std::string& l : listNames()) o.push_back(p + ".list." + l);
    }
    return o;
  }();
  return all;
}
bool known(const std::string& id) {
  static const std::set<std::string> all(ids().begin(), ids().end());
  return all.count(id) > 0;
}
static std::string providerPart(const std::string& id) { return id.substr(0, id.find('.')); }
bool isList(const std::string& id) { return known(id) && id.compare(id.find('.'), 6, ".list.") == 0; }
std::string providerOf(const std::string& kind) {
  if (kind == "claude" || kind == "cloud") return "claude";
  if (kind == "agy") return "gemini";
  if (kind == "codex") return "codex";
  if (kind == "grok") return "grok";
  return std::string();
}

// ---------------------------------------------------------------- the three lists
static const std::string& listOf(const Lists& l, const std::string& name) { return name == "stop" ? l.stop : name == "note" ? l.note : l.restore; }
static std::string placeholder(const std::string& name) { return "{" + name + "List}"; }
// the list placeholder that stands at s[at], "" = none does
static std::string placeholderAt(const std::string& s, size_t at) {
  for (const std::string& n : listNames()) if (s.compare(at, n.size() + 6, placeholder(n)) == 0) return n;
  return std::string();
}
std::string fillLists(const std::string& text, const Lists& lists) {
  std::string out; bool any = false;
  for (size_t at = 0; at <= text.size();) {
    size_t end = text.find('\n', at); if (end == std::string::npos) end = text.size();
    std::string line; bool drop = false;
    for (size_t i = at; i < end;) {
      const std::string name = text[i] == '{' ? placeholderAt(text, i) : std::string();
      if (name.empty()) { line += text[i++]; continue; }
      const std::string& with = listOf(lists, name);
      if (with.empty()) drop = true;
      line += with; i += name.size() + 6;
    }
    if (!drop) { if (any) out += '\n'; out += line; any = true; }
    at = end + 1;
  }
  return out;
}
// a finished text with its list phrases turned back into their placeholders
static std::string unfillLists(std::string s, const Lists& lists) {
  for (const std::string& n : listNames()) {
    const std::string& phrase = listOf(lists, n); if (phrase.empty()) continue;
    const std::string with = placeholder(n);
    for (size_t at = s.find(phrase); at != std::string::npos; at = s.find(phrase, at + with.size())) s.replace(at, phrase.size(), with);
  }
  return s;
}
static Lists builtinLists(const std::string& p) {
  const Lists claude = { DECK_PAUSE_STOP_LIST, DECK_PAUSE_CLAIMS "; " DECK_PAUSE_SLACK_TS, DECK_RESUME_SLACK };
  if (p == "claude") return claude;
  if (p == "gemini") {
    const bool own = !edition::kPublic && *geminiprompts::pause("deck") && *geminiprompts::resume("deck");
    return own ? Lists{ kGeminiListStop, kGeminiListNote, kGeminiListRestore } : Lists{ pauseForGemini(claude.stop), pauseForGemini(claude.note), pauseForGemini(claude.restore) };
  }
  if (p == "codex") return { codexprompts::list("stop"), codexprompts::list("note"), codexprompts::list("restore") };
  if (p == "grok") return { grokprompts::list("stop"), grokprompts::list("note"), grokprompts::list("restore") };
  return Lists();
}

// ---------------------------------------------------------------- the built-ins
// an id's text as its own table holds it: Claude's and Gemini's finished, CODEX'S AND GROK'S A TEMPLATE
static std::string sourceOf(const std::string& id) {
  const size_t d1 = id.find('.'), d2 = id.find('.', d1 + 1);
  const std::string p = id.substr(0, d1), name = id.substr(d1 + 1, d2 == std::string::npos ? std::string::npos : d2 - d1 - 1), v = d2 == std::string::npos ? std::string() : id.substr(d2 + 1);
  if (name == "list") return listOf(builtinLists(p), v);
  if (p == "claude") {
    if (name == "pause") return pausePromptText(v);
    if (name == "resume") return resumePromptText(v);
    if (name == "prep") return claudePrep(v);
    if (name == "prep-busy") return claudePrepBusy(v);
    if (name == "compact") return kClaudeCompact;
    if (name == "carry-on") return kClaudeCarryOn;
    if (name == "end") return kClaudeEnd;
    if (name == "end-busy") return kClaudeEndBusy;
    if (name == "compact-nudge") return kClaudeCompactNudge;
  }
  // A Gemini (agy) tile: its own texts (gemini_prompts.hpp; the public edition's holds only neutral prep / end texts). Where it has none of its
  // own, what such a tile is sent today: pause / resume fall back to Claude's with its phrases swapped (pause.hpp
  // pauseGeminiText), the /compact line and the carry-on are Claude's. Every prompt of a Gemini tile is held for its
  // next turn, so it has no words for a busy session.
  if (p == "gemini") {
    if (name == "pause") return pauseGeminiText(v);
    if (name == "resume") return resumeGeminiText(v);
    if (name == "prep") return geminiprompts::prep(v);
    if (name == "compact") return kClaudeCompact;
    if (name == "carry-on") return kClaudeCarryOn;
    if (name == "end") return geminiprompts::end();
    if (name == "compact-nudge") return kAgentCompactNudge;
  }
  // A Codex tile: Codex's own words (codex_prompts.hpp, the same in both editions), held for its next turn as well.
  // These are templates: builtin() fills them
  if (p == "codex") {
    if (name == "pause") return codexprompts::pause(v);
    if (name == "resume") return codexprompts::resume(v);
    if (name == "prep") return codexprompts::prep(v);
    if (name == "compact") return codexprompts::compact();
    if (name == "carry-on") return codexprompts::carryOn();
    if (name == "end") return codexprompts::end();
    if (name == "compact-nudge") return kAgentCompactNudge;
  }
  // A Grok tile: Grok's texts (grok_prompts.hpp, written from Codex's; the same in both editions), templates as Codex's
  if (p == "grok") {
    if (name == "pause") return grokprompts::pause(v);
    if (name == "resume") return grokprompts::resume(v);
    if (name == "prep") return grokprompts::prep(v);
    if (name == "compact") return grokprompts::compact();
    if (name == "carry-on") return grokprompts::carryOn();
    if (name == "end") return grokprompts::end();
  }
  return std::string();
}
// both forms of every built-in, made once
struct Both { std::string text, tmpl; };
static const std::map<std::string, Both>& table() {
  static const std::map<std::string, Both> all = [] {
    std::map<std::string, Both> o;
    for (const std::string& p : providers()) {
      const Lists lists = builtinLists(p);
      for (const std::string& id : ids()) {
        if (providerPart(id) != p) continue;
        const std::string src = sourceOf(id);
        Both b; b.text = b.tmpl = src;
        if (!isList(id)) { if (p == "codex" || p == "grok") b.text = fillLists(src, lists); else b.tmpl = unfillLists(src, lists); }
        o[id] = b;
      }
    }
    return o;
  }();
  return all;
}
std::string builtin(const std::string& id) { const auto it = table().find(id); return it == table().end() ? std::string() : it->second.text; }
std::string builtinTemplate(const std::string& id) { const auto it = table().find(id); return it == table().end() ? std::string() : it->second.tmpl; }

// ---------------------------------------------------------------- the user's files
static const char kTxt[] = ".txt";
// "<a known id>.txt" -> the id; "" for any other name
static std::string idOfName(const std::string& name) {
  if (name.size() <= 4 || name.compare(name.size() - 4, 4, kTxt) != 0) return std::string();
  const std::string id = name.substr(0, name.size() - 4);
  return known(id) ? id : std::string();
}
// a file's bytes -> the prompt's text: the BOM dropped, UTF-8 as Node reads it, CR LF as LF, trimmed
static std::string cleanText(const std::string& bytes) {
  const std::string s = viewerUtf8(bytes.compare(0, 3, "\xEF\xBB\xBF") == 0 ? bytes.substr(3) : bytes);
  std::string n; n.reserve(s.size());
  for (size_t k = 0; k < s.size(); k++) { if (s[k] == '\r' && k + 1 < s.size() && s[k + 1] == '\n') continue; n += s[k]; }
  return js::trim(n);
}
// what an id falls back to without a user's file, for the log
static std::string back(const std::string& id) {
  if (isList(id)) return builtin(id).empty() ? "this list is empty: its lines are left out" : "the built-in list is used";
  return builtin(id).empty() ? "this prompt has no built-in text: it stays off" : "the built-in text is used";
}

Look promptsLookAt(Files& files, const LookPlan& plan) {
  Look look; look.dir = plan.dir;
  for (const std::string& name : files.list(plan.dir)) {
    const std::string id = idOfName(name);
    if (id.empty()) continue;                                   // README.txt, defaults, a name that is no id: not ours
    const std::string path = joinPath(plan.dir, name);
    const FileStat st = files.stat(path);
    if (!st.exists || st.isDir) continue;
    LookFile f; f.id = id; f.name = name; f.size = st.size; f.mtimeMs = st.mtimeMs;
    const auto it = plan.known.find(id);
    f.same = it != plan.known.end() && it->second.first == st.size && it->second.second == st.mtimeMs;   // as it was: not read again
    f.big = !f.same && st.size > kMaxBytes;                     // too long whatever it holds: never read whole
    // (a file that cannot be read this time - an editor holds it - stays as it was last read, and is tried again)
    if (!f.same && !f.big) f.read = files.read(path, f.bytes);
    look.files.push_back(std::move(f));
  }
  return look;
}
LookPlan Store::plan(const std::string& dir) const {
  LookPlan p; p.dir = dir;
  if (dir == dir_) for (const auto& kv : seen_) p.known[kv.first] = { kv.second.size, kv.second.mtimeMs };
  return p;
}
void Store::look(const std::string& dir, Files& files, double now, Log* log) {
  if (!due(dir, now)) return;
  Look l = promptsLookAt(files, plan(dir));
  lookWith(l, now, log);
}
void Store::lookWith(Look& look, double now, Log* log) {
  const std::string& dir = look.dir;
  bool moved = false;
  if (dir != dir_) { moved = !seen_.empty(); seen_.clear(); }
  dir_ = dir; looked_ = true; lookedAt_ = now; looks_++;
  std::set<std::string> there;
  for (LookFile& f : look.files) {
    const std::string& id = f.id; const std::string& name = f.name;
    there.insert(id);
    auto it = seen_.find(id);
    if (it != seen_.end() && it->second.size == f.size && it->second.mtimeMs == f.mtimeMs) continue;   // as it was: not read again
    if (f.same) continue;               // (the plan's copy said so: a look from before a change here is not read into it)
    if (f.big) {
      if (log) log->line(name + " is too long (" + std::to_string(f.size) + " bytes; " + std::to_string(kMaxUnits) + " characters at most): ignored, " + back(id));
      Seen big; big.size = f.size; big.mtimeMs = f.mtimeMs;
      seen_[id] = big; moved = true; continue;
    }
    if (!f.read) continue;
    const std::string& bytes = f.bytes;
    const bool was = it != seen_.end() && it->second.ok;
    Seen s; s.size = f.size; s.mtimeMs = f.mtimeMs;
    const std::string text = cleanText(bytes);
    const size_t units = deck::session::utf16Length(text);
    if (units > kMaxUnits) {            // said ONCE per change of the file: it is read again only when it changed
      if (log) log->line(name + " is too long (" + std::to_string(units) + " characters; " + std::to_string(kMaxUnits) + " at most): ignored, " + back(id));
    } else if (text.empty()) {
      if (was && log) log->line(name + " is empty now: " + back(id));
    } else {
      s.ok = true; s.text = text;
      // (what the deck reads off a session's own transcript, session/transcript.cpp promptKind: a pause prompt that
      // does not start with PAUSE: is taken for another prompt, and ends the pause it began)
      const std::string head = id.find(".pause.") != std::string::npos ? "PAUSE:" : id.find(".resume.") != std::string::npos ? "RESUME:" : "";
      if (log) log->line(name + (was ? " changed" : " found") + ": the user's own text is used for " + id + " (" + std::to_string(units) + " characters)"
        + (!head.empty() && text.compare(0, head.size(), head) != 0 ? ". It does not start with \"" + head + "\": the deck will not see it as a " + head.substr(0, head.size() - 1) + " prompt" : ""));
    }
    seen_[id] = s; moved = true;
  }
  for (auto it = seen_.begin(); it != seen_.end();) {
    if (there.count(it->first)) { ++it; continue; }
    if (it->second.ok && log) log->line(it->first + kTxt + " is gone: " + back(it->first));
    it = seen_.erase(it); moved = true;
  }
  if (moved) refill(log);
}
// The finished texts again: every prompt's template (the user's file, else the built-in one) with its provider's lists
// (each the user's file, else the built-in one) filled in. Kept only where that is not the built-in text.
void Store::refill(Log* log) {
  filled_.clear();
  for (const std::string& p : providers()) {
    bool any = false;
    for (const auto& kv : seen_) if (kv.second.ok && providerPart(kv.first) == p) any = true;
    auto list = [&](const std::string& n) { const std::string id = p + ".list." + n, mine = own(id); return mine.empty() ? builtin(id) : mine; };
    const Lists lists = any ? Lists{ list("stop"), list("note"), list("restore") } : Lists();
    for (const std::string& id : ids()) {
      if (providerPart(id) != p || isList(id)) continue;
      if (!any) { over_.erase(id); continue; }          // no file of this provider's: every text is the built-in
      const std::string mine = own(id), text = fillLists(mine.empty() ? builtinTemplate(id) : mine, lists);
      const size_t units = deck::session::utf16Length(text);
      if (units > kMaxUnits) {                          // said once, and again only when its length changes
        const auto was = over_.find(id);
        if ((was == over_.end() || was->second != units) && log) log->line(id + " is too long with its lists filled in (" + std::to_string(units) + " characters; " + std::to_string(kMaxUnits) + " at most): ignored, " + back(id));
        over_[id] = units; continue;
      }
      over_.erase(id);
      if (!js::trim(text).empty() && text != builtin(id)) filled_[id] = text;   // (a text whose every line held an empty list is none)
    }
  }
}
std::string Store::own(const std::string& id) const { auto it = seen_.find(id); return it != seen_.end() && it->second.ok ? it->second.text : std::string(); }
bool Store::has(const std::string& id) const { auto it = seen_.find(id); return it != seen_.end() && it->second.ok; }
std::string Store::text(const std::string& id) const {
  if (isList(id)) return has(id) ? own(id) : builtin(id);
  auto it = filled_.find(id);
  return it != filled_.end() ? it->second : builtin(id);
}
json Store::overrides() const {
  json o = json::object();
  for (const auto& kv : filled_) o[kv.first] = kv.second;
  return o;
}

std::string readme() {
  const std::string sep(1, pathSep());
  std::string o = std::string(DECK_EDITION_PRODUCT) + ": the prompts it sends\n"
    "\n"
    "Pause, Resume, Prepare for compaction and End session each send a session a prompt. The deck has a built-in\n"
    "text for each one. To use your own words for one of them, put a text file in THIS folder, named for the prompt:\n"
    "\n"
    "    <id>.txt        for example  claude.pause.deck.txt\n"
    "\n"
    "The easy way: copy the file from defaults" + sep + " up one level (into this folder) and edit the copy.\n"
    "Delete your file to go back to the built-in text. Nothing needs restarting: the deck looks at this folder\n"
    "every few seconds, and the next prompt it sends uses what is here.\n"
    "\n"
    "The rules\n"
    "  - A file is plain text, UTF-8. Its text is trimmed; a file that is empty counts as no file.\n"
    "  - At most 20,000 characters. A longer file is ignored (the deck's log says so) and the built-in is used.\n"
    "  - The name must be exactly <id>.txt, lower case, in this folder (no subfolders). Any other file is ignored.\n"
    "  - Two placeholders are filled in when the prompt is sent, in the pause and resume prompts:\n"
    "      {pauseFile}     the full path of the file the session writes its state to when it pauses\n"
    "      {restartedAt}   when the deck started (the resume prompts)\n"
    "    And one in compact-nudge: {context}, the session's context in tokens at that moment.\n"
    "    The three lists below are filled in too, in every prompt. Nothing else is.\n"
    "  - A provider with no built-in for a prompt (no file in defaults" + sep + ") gets that prompt, and its menu row, once\n"
    "    you write a file for it.\n"
    "  - The deck never changes a file of yours here. It rewrites defaults" + sep + " and this README at its start: do not\n"
    "    edit those, your changes would be lost.\n"
    "\n"
    "The three lists\n"
    "  What a session may have running is written once for each provider, not in every prompt. The deck puts each\n"
    "  list where its placeholder stands in that provider's prompts:\n"
    "      <provider>.list.stop      {stopList}      what a session may have running, to be stopped\n"
    "      <provider>.list.note      {noteList}      what to write down about it\n"
    "      <provider>.list.restore   {restoreList}   what to take up again when it resumes\n"
    "  - Change a list as you change a prompt: a file <id>.txt in this folder. It reaches every prompt of that\n"
    "    provider that has the placeholder. The files in defaults" + sep + " show where the placeholders stand.\n"
    "  - Your list takes the place of the built-in one: keep the words of it you still want.\n"
    "  - A line of a prompt that holds the placeholder of an empty list is left out.\n"
    "  - A list fits its place: words, or whole sentences. It is never sent by itself, and the place of a list ({stopList}, {noteList},\n"
    "    {restoreList}) written inside a list is not filled in.\n"
    "  - A prompt of your own has a list only where you write its placeholder.\n"
    "  For example, a Codex session that watches Slack. Copy the three files up from defaults and add to each:\n"
    "      codex.list.stop.txt      at the end: , Slack watches\n"
    "      codex.list.note.txt      at the end: For each Slack channel you watch, record the time of the newest message read.\n"
    "      codex.list.restore.txt   at the end: For each Slack channel recorded, read only the messages after that time.\n"
    "\n"
    "Keep these when you write your own text: the deck reads them to follow the session\n"
    "  - a pause prompt starts with the word PAUSE: and asks for an answer with a line that starts with PAUSED\n"
    "  - a resume prompt starts with the word RESUME: and asks for an answer with a line that starts with RESUMED\n"
    "  - a codex.prep.<variant> or grok.prep.<variant> prompt asks for an answer whose last line is CHECKPOINT READY:\n"
    "    after any other answer the compaction behind it is not sent\n"
    "\n"
    "The ids: <provider>.<name>[.<variant>]\n"
    "  provider   claude, gemini, codex, grok\n"
    "  pause.<reason>, resume.<reason>        reason = deck (the deck restarts), pc (this computer restarts),\n"
    "                                         account (the session moves to another account), wifi (the network drops)\n"
    "  prep.<variant>                         Prepare for compaction's first prompt; variant = continue, park, desk, quick\n"
    "  prep-busy.<variant>                    the words typed into a session that is BUSY, in place of prep.<variant>\n"
    "  compact                                the /compact line that follows it\n"
    "  carry-on                               the prompt after the compaction (not sent for park)\n"
    "  end                                    End session's prompt\n"
    "  end-busy                               the words typed into a session that is BUSY, in place of end\n"
    "  compact-nudge                          the note typed once into a WORKING session whose context has passed the size\n"
    "                                         set in Settings, Tiles: think about compacting (the session chooses when)\n"
    "  list.stop, list.note, list.restore     the three lists\n"
    "\n"
    "Every id (those marked * have a built-in text, in defaults" + sep + "):\n";
  for (const std::string& id : ids()) o += std::string(builtin(id).empty() ? "    " : "  * ") + id + "\n";
  return o;
}

// written only when what is there differs (a start that changes nothing writes nothing)
static void putIfDiffers(Files& files, const std::string& path, const std::string& text) {
  std::string now;
  if (files.isFile(path) && files.read(path, now) && now == text) return;
  files.write(path, text);
}
void Store::writeDefaults(const std::string& dir, Files& files) {
  const std::string defaults = joinPath(dir, "defaults");
  files.makeDirs(defaults);
  for (const std::string& id : ids()) {
    const std::string text = builtinTemplate(id);
    if (!text.empty()) putIfDiffers(files, joinPath(defaults, id + kTxt), text);
  }
  putIfDiffers(files, joinPath(dir, "README.txt"), readme());
}

}}}  // namespace deck::core::prompts
