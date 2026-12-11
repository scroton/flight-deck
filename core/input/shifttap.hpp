// core/input/shifttap.hpp — a lone tap of Shift as a key of its own (Settings > Layout: another zoom key; the user
// 2026-12-09). The rule, and nothing else: no window, no clock. It is renderer/js/84-shifttap.js in C++, and both are tested
// against core/test/input/shifttap-vectors.json (written by gen-shifttap.js from the JS, replayed by
// shifttap_test.cpp). The rule itself is described in renderer/js/84-shifttap.js.
#pragma once
#include <cstdint>

namespace deck { namespace input {

struct ShiftTapFlags {
  bool repeat = false;    // a key repeat of a Shift already down (down only)
  bool mods = false;      // Ctrl, Alt or Win / Cmd is down
  bool both = false;      // the other Shift is down too
  bool mouse = false;     // a mouse button is held
  bool blocked = false;   // the place does not allow it: a text box, a panel, a menu, composing, the setting off
  bool bad() const { return mods || both || mouse || blocked; }
};

struct ShiftTap {
  static constexpr int64_t LIMIT_MS = 300;
  static constexpr int64_t SETTLE_MS = 30;   // a tap is acted on after this quiet moment; a key or button down in it drops it (84-shifttap.js)
  bool armed = false;
  int64_t at = 0;
  // Shift went down at time t (ms)
  void down(int64_t t, const ShiftTapFlags& f) {
    if (f.repeat) { if (f.bad()) armed = false; return; }
    armed = !f.bad();
    at = t;
  }
  // anything else happened: another key, a mouse button, the wheel, the keyboard gone elsewhere
  void cancel() { armed = false; }
  // Shift came up at time t. true = it was a tap: act now. `heldMs`: how long it was down (for the log).
  bool up(int64_t t, const ShiftTapFlags& f, int64_t limit = LIMIT_MS, int64_t* heldMs = nullptr) {
    const bool was = armed;
    armed = false;
    const int64_t held = t - at;
    if (heldMs) *heldMs = held;
    return was && !f.bad() && held >= 0 && held <= limit;
  }
};

}}  // namespace deck::input
