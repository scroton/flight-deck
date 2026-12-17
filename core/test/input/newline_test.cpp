// core/test/input/newline_test.cpp — core/input/newline.hpp (each kind of AI's new-line keys) and core/input/composer.hpp
// (the guess at what a prompt holds), press for press. No JavaScript twin: the rule is the native deck's (the pages and
// the Electron deck follow it; docs/work/active/2026-12-17-feat-keys-and-questions.md).
#include "../../input/newline.hpp"
#include "../../input/composer.hpp"
#include <cstdio>
#include <string>
using namespace deck::input;

static int pass = 0, fail = 0;
static std::string esc(const std::string& s) { std::string o; char b[8]; for (unsigned char c : s) { if (c < 0x20 || c == 0x7f) { snprintf(b, sizeof b, "\\x%02x", c); o += b; } else o.push_back((char)c); } return o; }
static void check(bool ok, const std::string& what, const std::string& got = "") { if (ok) pass++; else { fail++; printf("FAIL %s%s%s\n", what.c_str(), got.empty() ? "" : "  got: ", esc(got).c_str()); } }

int main() {
  // ---- which kinds have which box
  check(backslashRuleOf("codex") == BackslashRule::Deck, "Codex: the deck makes \\ then Enter a new line");
  check(backslashRuleOf("grok") == BackslashRule::ProgramStops, "Grok: does it itself, and a blank stops it");
  check(backslashRuleOf("claude") == BackslashRule::Program && backslashRuleOf("agy") == BackslashRule::Program, "Claude Code and agy: do it themselves, the deck cannot stop it");
  check(backslashRuleOf("shell") == BackslashRule::None && backslashRuleOf("cloud") == BackslashRule::None && backslashRuleOf("") == BackslashRule::None, "a terminal tile, a cloud tile: nothing");
  check(backslashBoxShown("codex") && backslashBoxShown("grok") && !backslashBoxShown("claude") && !backslashBoxShown("agy") && !backslashBoxShown("shell"), "the \\ box is shown for Codex and Grok only");

  // ---- Shift+Enter
  Mods shift; shift.shift = true;
  NewlineKeys on, off; off.shiftEnter = false; off.backslashEnter = false;
  std::string out;
  for (const char* k : { "claude", "agy", "codex", "grok" }) {
    check(tileKeyBytes(Key::Enter, shift, false, k, on, out) && out == "\x1b\r", std::string(k) + ": Shift+Enter, box on: ESC CR (as always)", out);
    check(tileKeyBytes(Key::Enter, shift, false, k, off, out) && out == "\r", std::string(k) + ": Shift+Enter, box off: a plain Enter", out);
  }
  check(tileKeyBytes(Key::Enter, shift, false, "shell", off, out) && out == "\x1b\r", "a terminal tile keeps ESC CR whatever a box says", out);
  Mods plain; Mods alt; alt.alt = true; Mods ctrlShift; ctrlShift.ctrl = true; ctrlShift.shift = true;
  check(tileKeyBytes(Key::Enter, plain, false, "codex", off, out) && out == "\r", "Enter alone is Enter", out);
  check(tileKeyBytes(Key::Enter, alt, false, "codex", off, out) && out == "\x1b\r", "Alt+Enter is xterm's ESC CR (no box is about it)", out);
  check(tileKeyBytes(Key::Enter, ctrlShift, false, "codex", off, out) && out == "\r", "Ctrl+Shift+Enter is not Shift+Enter", out);
  check(tileKeyBytes(Key::Up, plain, true, "codex", off, out) && out == "\x1bOA", "any other key: the table as it is", out);

  // ---- \ then Enter
  { BackslashEnter b;   // Codex, box on, at its prompt
    check(b.person("\\", BackslashRule::Deck, true, true) == "\\", "Codex: the \\ goes in as typed");
    check(b.armed(), "...and is the last key");
    check(b.person("\r", BackslashRule::Deck, true, true) == "\x7f\x1b\r", "Codex, box on: Enter after it = Backspace, then the new line");
    check(!b.armed() && b.person("\r", BackslashRule::Deck, true, true) == "\r", "...and the next Enter sends the prompt"); }
  { BackslashEnter b; b.person("\\", BackslashRule::Deck, false, true);
    check(b.person("\r", BackslashRule::Deck, false, true) == "\r", "Codex, box off: the Enter as it is"); }
  { BackslashEnter b; b.person("\\", BackslashRule::Deck, true, false);
    check(b.person("\r", BackslashRule::Deck, true, false) == "\r", "Codex not at its prompt (an approval, a question, its setup): the Enter as it is"); }
  { BackslashEnter b; b.person("\\", BackslashRule::Deck, true, true); b.person("x", BackslashRule::Deck, true, true);
    check(b.person("\r", BackslashRule::Deck, true, true) == "\r", "a key after the \\: not the last key any more"); }
  { BackslashEnter b; b.person("\\", BackslashRule::Deck, true, true); b.other();
    check(b.person("\r", BackslashRule::Deck, true, true) == "\r", "the deck typed after the \\: not the person's last key"); }
  { BackslashEnter b; b.person("\x1b[200~foo\\\x1b[201~", BackslashRule::Deck, true, true);
    check(b.person("\r", BackslashRule::Deck, true, true) == "\r", "a paste that ends in \\: never"); }
  { BackslashEnter b; b.person("foo\\", BackslashRule::Deck, true, true);
    check(b.person("\r", BackslashRule::Deck, true, true) == "\r", "a \\ that came with other text in one piece (not a key): never"); }
  { BackslashEnter b; b.person("\\", BackslashRule::Deck, true, true);
    check(b.person("\\\r", BackslashRule::Deck, true, true) == "\\\r", "\\ and Enter in one piece: as it came"); }
  { BackslashEnter b; b.person("\\", BackslashRule::ProgramStops, true, true);
    check(b.person("\r", BackslashRule::ProgramStops, true, true) == "\r", "Grok, box on: the Enter as it is (Grok makes the line)"); }
  { BackslashEnter b; b.person("\\", BackslashRule::ProgramStops, false, true);
    check(b.person("\r", BackslashRule::ProgramStops, false, true) == " \r", "Grok, box off: a blank, then the Enter"); }
  { BackslashEnter b; b.person("\\", BackslashRule::Program, false, true);
    check(b.person("\r", BackslashRule::Program, false, true) == "\r", "Claude Code / agy: never changed, whatever the box"); }
  { BackslashEnter b; b.person("\\", BackslashRule::None, true, true);
    check(b.person("\r", BackslashRule::None, true, true) == "\r", "a terminal tile: never changed"); }

  // ---- the composer guess
  { ComposerGuess g; check(g.empty(), "a new prompt is empty");
    g.wrote("a"); g.wrote("b"); check(!g.empty() && g.chars == 2, "two keys: two characters");
    g.wrote("\x7f"); g.wrote("\x7f"); check(g.empty(), "two Backspaces: empty again");
    g.wrote("\x7f"); check(g.empty() && g.chars == 0, "a Backspace on nothing stays at nothing");
    g.wrote("abc"); g.wrote("\r"); check(g.empty(), "Enter sends it: empty");
    g.wrote("x"); g.wrote("\x03"); check(g.empty(), "Ctrl+C clears it");
    g.wrote("\x1b[200~two\nlines\x1b[201~"); check(!g.empty() && g.lines, "a paste: its characters, its lines");
    g.wrote("\r"); g.wrote("\xC3\xA9t\xC3\xA9"); check(g.chars == 3, "UTF-8: characters, not bytes");
    g.wrote("\x1b[D\x1b[A\x1bOH"); check(g.chars == 3, "arrows and Home move, never count");
    g.wrote("\x1b[3~"); check(g.chars == 2, "Delete takes one");
    g.wrote("\x15"); check(g.empty(), "Ctrl+U on one line clears it");
    g.wrote("abc"); g.wrote("\x17"); check(!g.empty() && g.unsure, "Ctrl+W: a word, not counted: it may hold text");
    g.wrote("\x7f\x7f\x7f"); check(!g.empty(), "...and stays unsure until it is sent or cleared");
    g.wrote("\x03"); check(g.empty(), "Ctrl+C: empty");
    g.wrote("a"); g.wrote("\x1b\r"); g.wrote("b"); g.wrote("\x15"); check(!g.empty(), "Ctrl+U after a new line: the line above may still be there");
    g.wrote("\r"); g.wrote("\x7f\x1b\r"); check(g.chars == 1 && g.lines, "Backspace + ESC CR (the deck's \\ then Enter): one new line");
    g.wrote("\r"); g.wrote("\x1b"); check(g.empty(), "Esc alone: nothing in it");
    g.wrote("\x1b\x7f"); check(g.empty(), "Alt+Backspace on nothing: still nothing"); }

  printf("\n%d passed, %d failed\n", pass, fail);
  return fail ? 1 : 0;
}
