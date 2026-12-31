// core/input/zoomtwice.hpp — two quick presses between the things that fill the terminal area (2026-12-28: "if a
// user presses fullscreen (either) in quick succession and it has moved from one fullscreen item to another (like from
// the board, the ask page, a session) that is also in fullscreen, instead of going to the fullscreen item, it goes to
// the main pane display"). The rule, and nothing else: no window, no clock.
//
// Two things can fill the whole terminal area: an ask screen (the asks, one session's questions, the board, a launch
// or send page) and a zoomed pane. One can lie over the other, and three presses step between them: the zoom key,
// the asks key and a click on the asks tile (the last two since 0.9.18). With an ask screen open over a zoomed pane a
// press closes the screen and shows the pane; with the asks tile selected over a zoomed pane it opens the screen. A
// second press right behind such a step would step back, so two presses could go from one full-screen thing to
// another and back and never reach the grid.
//
// The rule in the user's exact words (2026-12-30, ask page r82): "its in cases where (from any quick press) it would go
// ABA where A and B are both fullscreen views, and A and B are both either one particular sesson fullscreen or the
// asks/send tile, then instead it goes AB then the full unzoomed view of the tiles". So the second press of such a
// pair is judged by what it DID: when it brought back what the first press left, the shell goes on to the grid (the
// screen shut AND the zoom off). A quick second press that went anywhere else (another session's ask, the grid) is a
// press of its own. A press that comes later works as it always did.
//
// The shell tells it what fills the area ("" = the grid; any two different words = two different things): `armed`
// before a press acts, then `back` with what fills the area after it; when `back` says true the shell goes to the
// grid, else it calls `pressed`.
#pragma once
#include <cstdint>
#include <string>

namespace deck { namespace input {

struct ZoomTwice {
  static constexpr int64_t QUICK_MS = 800;   // "in quick succession": the second press at most this long after the first
  bool moved = false;                        // the last press went from one full-screen thing to another
  int64_t at = 0;                            // when that press was
  std::string from;                          // what that press left (the A of A, B, A); "" unless moved
  // a press at time t (ms), asked BEFORE it acts: is it right behind a press that went from one such thing to another?
  bool armed(int64_t t, int64_t quick = QUICK_MS) const { return moved && t >= at && t - at <= quick; }
  // the same press AFTER it acted (`was` = what `armed` said, `after` = what fills the area now): true = it brought
  // back what the first press left, and the shell goes to the grid instead. The pair is used up.
  bool back(bool was, const std::string& after) {
    const bool yes = was && !from.empty() && after == from;
    if (yes) { moved = false; from.clear(); }
    return yes;
  }
  // a press that was not `back`, after it acted: what filled the area before it, and what fills it now
  void pressed(int64_t t, const std::string& before, const std::string& after) {
    moved = !before.empty() && !after.empty() && before != after;
    at = t;
    from = moved ? before : std::string();
  }
};

}}  // namespace deck::input
