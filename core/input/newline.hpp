// core/input/newline.hpp — the new-line keys of each kind of AI (2026-12-17: "codex uses shift+enter, gemini and claude
// code both use \+enter, can either of these be changed one way or the other in the deck, or allow users to specify one or
// the other or both as being newline?"). Settings, per kind (Claude, Gemini, Codex, Grok), two boxes, both on by default:
//
//   "Shift+Enter makes a new line"   on: the deck sends ESC CR for Shift+Enter (as it always did, to every tile; xterm's
//                                    Alt+Enter); off: a plain Enter (CR). A terminal tile (a shell) keeps ESC CR.
//   "\ then Enter makes a new line"  what Enter does right after a "\" the person TYPED into the tile:
//     Codex   does not do it itself: the DECK does. On: Backspace (the "\" goes) and the new line (ESC CR) instead of the
//             Enter. Off: the Enter as it is.
//     Grok    does it itself, and its rule is the character before the cursor (grok.hpp `typed`: the deck's own prompts put
//             a blank after a last backslash for exactly that). On: the Enter as it is (Grok makes the line). Off: a
//             blank, then the Enter: Grok sends the prompt, which ends "\ ".
//     Claude, Gemini (agy)   do it themselves, and how they decide is not known well enough to defeat it reliably: the deck
//             cannot switch it off, so their box is not shown (a sentence says so) and Enter goes as it is.
// Only ever right after a "\" that was the person's own last key into that tile: never after a paste, never when the deck
// itself typed since, never when anything else was typed since; and only at the program's own prompt (the shell says
// so: never at an approval prompt, a question of its own, a picker, its setup screen).
//
// PURE: no OS header, no JSON, no clock. The settings are read by core/deck/rules.hpp newlineKeysFor; the core deck holds
// one BackslashEnter per tile and passes every write into it (deck_keys.cpp); a shell's key handler uses tileKeyBytes.
// The Mac shell, the pages and the Electron deck follow the same rule (docs/work/active/2026-12-17-feat-keys-and-questions.md).
#pragma once
#include "keys.hpp"
#include <string>

namespace deck { namespace input {

struct NewlineKeys { bool shiftEnter = true, backslashEnter = true; };

// the kinds that have the boxes; anything else (a shell, a cloud tile) keeps today's keys
inline bool newlineKind(const std::string& kind) { return kind == "claude" || kind == "agy" || kind == "codex" || kind == "grok"; }

// who makes a new line of "\" then Enter, and whether the deck can change it
enum class BackslashRule {
  None,          // not an AI's prompt: nothing is changed
  Deck,          // the program does not: the deck does (Codex)
  ProgramStops,  // the program does, and a blank before the Enter stops it (Grok)
  Program        // the program does, and the deck cannot stop it reliably (Claude, Gemini): no box
};
inline BackslashRule backslashRuleOf(const std::string& kind) {
  if (kind == "codex") return BackslashRule::Deck;
  if (kind == "grok") return BackslashRule::ProgramStops;
  if (kind == "claude" || kind == "agy") return BackslashRule::Program;
  return BackslashRule::None;
}
// whether Settings shows the "\ then Enter" box for this kind (else one sentence: the program does it, always)
inline bool backslashBoxShown(const std::string& kind) { const BackslashRule r = backslashRuleOf(kind); return r == BackslashRule::Deck || r == BackslashRule::ProgramStops; }

constexpr const char* kNewLine = "\x1b\r";      // the deck's new line in a prompt: ESC CR (xterm's Alt+Enter)

// What Shift+Enter sends to a tile of `kind`.
inline std::string shiftEnterBytes(const std::string& kind, const NewlineKeys& k) { return newlineKind(kind) && !k.shiftEnter ? std::string("\r") : std::string(kNewLine); }

// keyToBytes for a tile: the same table, with Shift+Enter as the tile's kind's box says.
inline bool tileKeyBytes(Key key, const Mods& m, bool appCursor, const std::string& kind, const NewlineKeys& k, std::string& out) {
  if (!keyToBytes(key, m, appCursor, out)) return false;
  if (key == Key::Enter && m.shift && !m.ctrl && !m.alt) out = shiftEnterBytes(kind, k);
  return true;
}

// What an Enter right after a typed "\" sends, by the rule and the box.
inline std::string enterAfterBackslash(BackslashRule rule, bool on) {
  if (rule == BackslashRule::Deck && on) return std::string("\x7f") + kNewLine;   // Backspace takes the "\", then the new line
  if (rule == BackslashRule::ProgramStops && !on) return " \r";                  // a blank: the character before the cursor is no "\" now
  return "\r";
}

// One tile's memory of its last write, for "\ then Enter". Every write into the tile goes through it:
//   person(bytes, ...)  what the person typed (one key's bytes, as a view sends a key) -> the bytes to write instead
//   other()             any other write: the deck's own typing, a prompt it sends, its answers to startup dialogs
// A terminal's own replies (focus, a cursor report, a mouse report) are neither: they leave the memory as it was.
class BackslashEnter {
 public:
  // `atPrompt`: the tile stands at its program's own prompt (idle or working), not at an approval prompt, a question of
  // its own, a picker or its setup screen
  std::string person(const std::string& bytes, BackslashRule rule, bool on, bool atPrompt) {
    std::string out = bytes;
    if (bytes == "\r" && armed_ && atPrompt) out = enterAfterBackslash(rule, on);
    armed_ = bytes == "\\";
    return out;
  }
  void other() { armed_ = false; }
  bool armed() const { return armed_; }
 private:
  bool armed_ = false;
};

}}  // namespace deck::input
