// core/deck/agentsleep.hpp - what sleep needs to know of a Gemini, Codex or Grok tile that the program does not write
// down (2026-12-17, release 41, row 3.7: "an idle Codex, Grok or Gemini tile can sleep as a Claude tile does"). Pure,
// header-only, no OS call.
//
// THE COMPOSER. A sleeping tile's process is ended, so text its person typed into the program's prompt and did not send
// would be lost. None of the three writes a draft where the deck can read it, but every key a person types goes through
// the deck (Deck::Impl::writeTile): text typed since the last Enter is known from the keys themselves. The rule is
// one-sided on purpose: a Backspace may have emptied the prompt, which the keys cannot tell, so the tile keeps counting
// as "text typed" until its next Enter, its next Ctrl+C (all three clear the prompt with it) or its next start.
#pragma once
#include <string>

namespace deck { namespace core { namespace agentsleep {

// `had`: text stood in the prompt before these keys; the answer: does it after them
inline bool typedAfter(bool had, const std::string& d) {
  bool t = had;
  const size_t n = d.size();
  size_t i = 0;
  // the end of a string sequence (OSC, DCS, APC, PM): BEL or ESC backslash; npos = it runs past these keys
  auto stringEnd = [&](size_t from) -> size_t {
    for (size_t j = from; j < n; j++) { if (d[j] == '\x07') return j + 1; if (d[j] == '\x1b' && j + 1 < n && d[j + 1] == '\\') return j + 2; }
    return std::string::npos;
  };
  while (i < n) {
    const unsigned char c = (unsigned char)d[i];
    if (c == 0x1b) {
      if (i + 1 >= n) { i++; continue; }                                   // a lone Esc: a key, no text
      const char k = d[i + 1];
      if (d.compare(i, 6, "\x1b[200~") == 0) {                             // a bracketed paste: its text is text
        const size_t e = d.find("\x1b[201~", i + 6);
        if (e == std::string::npos) { if (i + 6 < n) t = true; break; }
        if (e > i + 6) t = true;
        i = e + 6; continue;
      }
      if (k == '\r') { t = true; i += 2; continue; }                       // Shift+Enter (ESC CR): a new line IN the prompt
      if (k == '[') {                                                      // CSI: a key, a mouse or focus report, no text
        size_t j = i + 2;
        while (j < n && (unsigned char)d[j] >= 0x20 && (unsigned char)d[j] <= 0x3f) j++;
        if (j >= n) break;
        if (d[j] == 'M' && j == i + 2) { i = j + 4; continue; }            // an X10 / normal mouse report: ESC [ M and three bytes
        i = j + 1; continue;
      }
      if (k == ']' || k == 'P' || k == '_' || k == '^') {                  // a string sequence (a terminal's answer): no text
        const size_t e = stringEnd(i + 2);
        if (e == std::string::npos) break;
        i = e; continue;
      }
      if (k == 'O') { i += 3; continue; }                                  // SS3: an arrow or function key
      i += 2; continue;                                                    // Alt + a key: no text
    }
    if (c == '\r') { t = false; i++; continue; }                           // Enter: the prompt went (or a question was answered)
    if (c == 0x03) { t = false; i++; continue; }                           // Ctrl+C: the prompt is cleared
    if (c < 0x20 || c == 0x7f) { i++; continue; }                          // another control key: nothing added
    t = true; i++;
  }
  return t;
}

}}}  // namespace deck::core::agentsleep
