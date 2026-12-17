// core/input/composer.hpp — a guess at whether a program's prompt (its composer) holds text, from what was written into the
// tile's terminal since the prompt was last sent or cleared (2026-12-17: an answer the deck types for a person - an option of
// a question Codex asked - goes in only at an EMPTY composer, never glued onto text a person left there). The deck reads
// no screen: it counts what went in, the person's keys and its own typing alike. Nothing that cannot be counted is
// guessed as empty: a word deleted (Ctrl+W, Alt+Backspace), a line cut (Ctrl+K, Ctrl+U across lines) leaves "unsure",
// which counts as holding text until the prompt is next sent (Enter) or cleared (Ctrl+C).
//
// PURE: no OS header, no clock. A terminal's own replies (focus, cursor and mouse reports) are not passed in.
#pragma once
#include <cstddef>
#include <string>

namespace deck { namespace input {

struct ComposerGuess {
  size_t chars = 0;     // characters in it, as counted
  bool lines = false;   // a new line is among them
  bool unsure = false;  // a key whose effect could not be counted came while it held text
  bool empty() const { return chars == 0 && !unsure; }
  void clear() { chars = 0; lines = false; unsure = false; }
  void back() { if (chars) chars--; }
  // bytes written into the terminal, as they went
  void wrote(const std::string& b) {
    for (size_t i = 0; i < b.size();) {
      const unsigned char c = (unsigned char)b[i];
      if (c == 0x1b) {
        if (b.compare(i, 6, "\x1b[200~") == 0) {                       // a bracketed paste: every character of it
          const size_t end = b.find("\x1b[201~", i + 6);
          const size_t stop = end == std::string::npos ? b.size() : end;
          for (size_t k = i + 6; k < stop; k++) {
            const unsigned char d = (unsigned char)b[k];
            if ((d & 0xC0) != 0x80) chars++;
            if (d == '\r' || d == '\n') lines = true;
          }
          i = end == std::string::npos ? b.size() : end + 6;
          continue;
        }
        if (i + 1 < b.size() && b[i + 1] == '\r') { chars++; lines = true; i += 2; continue; }              // ESC CR: a new line
        if (i + 1 < b.size() && b[i + 1] == 0x7f) { if (chars) unsure = true; i += 2; continue; }           // Alt+Backspace: a word
        if (i + 1 < b.size() && (b[i + 1] == '[' || b[i + 1] == 'O')) {                                    // CSI / SS3: a key
          size_t j = i + 2;
          while (j < b.size() && ((unsigned char)b[j] < 0x40 || (unsigned char)b[j] > 0x7e)) j++;
          if (b.compare(i, j + 1 - i, "\x1b[3~") == 0) back();                                             // Delete
          i = j < b.size() ? j + 1 : b.size();
          continue;
        }
        i += i + 1 < b.size() ? 2 : 1;                                                                     // Esc, Alt+key
        continue;
      }
      if (c == '\r') clear();                                     // sent
      else if (c == '\n') { chars++; lines = true; }              // Ctrl+J: a new line
      else if (c == 0x7f || c == 0x08) back();                    // Backspace
      else if (c == 0x03) clear();                                // Ctrl+C clears a prompt that holds text
      else if (c == 0x15) { if (lines) { if (chars) unsure = true; } else chars = 0; }   // Ctrl+U: the line
      else if (c == 0x17 || c == 0x0b) { if (chars) unsure = true; }                    // Ctrl+W, Ctrl+K
      else if (c >= 0x20 && (c & 0xC0) != 0x80) chars++;         // a character (UTF-8: its first byte)
      i++;
    }
  }
};

}}  // namespace deck::input
