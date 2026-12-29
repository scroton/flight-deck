// core/input/zoomtwice.hpp — the zoom key pressed twice in quick succession (2026-12-28: "if a user presses
// fullscreen (either) in quick succession and it has moved from one fullscreen item to another (like from the board,
// the ask page, a session) that is also in fullscreen, instead of going to the fullscreen item, it goes to the main
// pane display"). The rule, and nothing else: no window, no clock.
//
// Two things can fill the whole terminal area: an ask screen (the asks, one session's questions, the board, a launch
// page) and a zoomed pane. One can lie over the other, and the zoom key then steps between them: with an ask screen
// open over a zoomed pane it closes the screen and shows the pane; with the asks tile selected over a zoomed pane it
// opens the screen. A second press right behind such a step would step again (back to the screen, or on to the pane),
// so two presses could go from one full-screen thing to another and never reach the grid. With this rule the second
// press of such a pair closes the screen AND takes the zoom off. A press that comes later works as it always did.
//
// The shell tells it what filled the area before and after each press ("" = the grid; any two different words = two
// different things). `home` is asked first; when it says true the shell goes to the grid and calls nothing else.
#pragma once
#include <cstdint>
#include <string>

namespace deck { namespace input {

struct ZoomTwice {
  static constexpr int64_t QUICK_MS = 800;   // "in quick succession": the second press at most this long after the first
  bool moved = false;                        // the last press went from one full-screen thing to another
  int64_t at = 0;                            // when that press was
  // a press at time t (ms), asked before anything is done: true = go to the grid. A pair is used up by its answer.
  bool home(int64_t t, int64_t quick = QUICK_MS) {
    const bool yes = moved && t >= at && t - at <= quick;
    moved = false;
    return yes;
  }
  // a press that was not `home`, after it acted: what filled the area before it, and what fills it now
  void pressed(int64_t t, const std::string& before, const std::string& after) {
    moved = !before.empty() && !after.empty() && before != after;
    at = t;
  }
};

}}  // namespace deck::input
