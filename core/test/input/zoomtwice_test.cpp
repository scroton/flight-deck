// core/test/input/zoomtwice_test.cpp — core/input/zoomtwice.hpp: the zoom key twice in quick succession.
#include "../../input/zoomtwice.hpp"
#include <cstdio>
#include <string>
using namespace deck;

static int pass = 0, fail = 0;
static void check(bool ok, const std::string& what) { if (ok) pass++; else { fail++; printf("FAIL %s\n", what.c_str()); } }

int main() {
  const int64_t Q = input::ZoomTwice::QUICK_MS;
  check(Q == 800, "quick is 800 ms");
  { input::ZoomTwice z; check(!z.home(1000), "the first press ever is no pair"); }
  // an ask screen closed over a zoomed pane: the next press, right behind it, goes to the grid
  { input::ZoomTwice z; check(!z.home(1000), "press 1 acts as always"); z.pressed(1000, "page", "pane:a");
    check(z.home(1000 + 300), "a screen closed onto a zoomed pane, then a press 300 ms later: the grid"); }
  { input::ZoomTwice z; z.pressed(1000, "page", "pane:a"); check(z.home(1000 + Q), "exactly at the limit: still quick"); }
  { input::ZoomTwice z; z.pressed(1000, "page", "pane:a"); check(!z.home(1000 + Q + 1), "one ms past the limit: a press of its own"); }
  // the asks opened over a zoomed pane (the asks tile is the selection): the same
  { input::ZoomTwice z; z.pressed(5000, "pane:a", "page"); check(z.home(5200), "a zoomed pane to a screen, then a quick press: the grid"); }
  // from one zoomed pane to another counts too (two different things)
  { input::ZoomTwice z; z.pressed(5000, "pane:a", "pane:b"); check(z.home(5200), "one zoomed pane to another, then a quick press: the grid"); }
  // presses that did not go from one full-screen thing to another: never a pair
  { input::ZoomTwice z; z.pressed(1000, "", "pane:a"); check(!z.home(1100), "the grid to a zoomed pane: the next press takes the zoom off as always"); }
  { input::ZoomTwice z; z.pressed(1000, "pane:a", ""); check(!z.home(1100), "a zoomed pane to the grid: the next press zooms as always"); }
  { input::ZoomTwice z; z.pressed(1000, "page", ""); check(!z.home(1100), "a screen closed onto the grid: no pair"); }
  { input::ZoomTwice z; z.pressed(1000, "", "page"); check(!z.home(1100), "a screen opened over the grid: no pair"); }
  { input::ZoomTwice z; z.pressed(1000, "", ""); check(!z.home(1100), "a press that did nothing: no pair"); }
  { input::ZoomTwice z; z.pressed(1000, "pane:a", "pane:a"); check(!z.home(1100), "the same thing before and after: no pair"); }
  // a pair is used up by its answer, whichever it was
  { input::ZoomTwice z; z.pressed(1000, "page", "pane:a"); check(z.home(1200), "pair"); check(!z.home(1300), "the press after the grid is a press of its own"); }
  { input::ZoomTwice z; z.pressed(1000, "page", "pane:a"); check(!z.home(3000), "late"); check(!z.home(3100), "and the one after a late press is not paired with the old one"); }
  // a clock that went backwards (a test's, a remote's) is never quick
  { input::ZoomTwice z; z.pressed(1000, "page", "pane:a"); check(!z.home(900), "a time before the first press: no pair"); }
  // a limit of the caller's own
  { input::ZoomTwice z; z.pressed(1000, "page", "pane:a"); check(!z.home(1300, 200), "the caller's limit is honoured"); }
  printf("zoomtwice: %d passed, %d failed\n", pass, fail);
  return fail ? 1 : 0;
}
