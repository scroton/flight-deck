// core/test/input/zoomtwice_test.cpp — core/input/zoomtwice.hpp: two quick presses between the things that fill the
// terminal area. A quick second press that brings back what the first left goes to the grid (0.9.18: judged by what
// the press did; before that every quick second press went there).
#include "../../input/zoomtwice.hpp"
#include <cstdio>
#include <string>
using namespace deck;

static int pass = 0, fail = 0;
static void check(bool ok, const std::string& what) { if (ok) pass++; else { fail++; printf("FAIL %s\n", what.c_str()); } }

static const int64_t Q = input::ZoomTwice::QUICK_MS;
// a second press at time t that left `after` filling the area, as a shell runs it: true = the shell goes to the grid
static bool second(input::ZoomTwice& z, int64_t t, const std::string& before, const std::string& after, int64_t quick = Q) {
  const bool was = z.armed(t, quick);
  if (z.back(was, after)) return true;
  z.pressed(t, before, after);
  return false;
}

int main() {
  check(Q == 800, "quick is 800 ms");
  { input::ZoomTwice z; check(!z.armed(1000) && !second(z, 1000, "", "pane:a"), "the first press ever is no pair"); }
  // A, B, A: an ask screen closed onto a zoomed pane, and a press right behind it that opens the screen again
  { input::ZoomTwice z; z.pressed(1000, "page", "pane:a");
    check(second(z, 1000 + 300, "pane:a", "page"), "a screen closed onto a zoomed pane, then a press 300 ms later that opens it again: the grid"); }
  { input::ZoomTwice z; z.pressed(1000, "page", "pane:a"); check(second(z, 1000 + Q, "pane:a", "page"), "exactly at the limit: still quick"); }
  { input::ZoomTwice z; z.pressed(1000, "page", "pane:a"); check(!second(z, 1000 + Q + 1, "pane:a", "page"), "one ms past the limit: a press of its own"); }
  // the asks opened over a zoomed pane, then shut onto it again: the same
  { input::ZoomTwice z; z.pressed(5000, "pane:a", "page"); check(second(z, 5200, "page", "pane:a"), "a zoomed pane to a screen, then a quick press back to that pane: the grid"); }
  // from one zoomed pane to another and back counts too (two different things)
  { input::ZoomTwice z; z.pressed(5000, "pane:a", "pane:b"); check(second(z, 5200, "pane:b", "pane:a"), "one zoomed pane to another and quickly back: the grid"); }
  // A, B and then anything that is not A: a press of its own (the rule is A, B, A only)
  { input::ZoomTwice z; z.pressed(5000, "pane:a", "page"); check(!second(z, 5200, "page", "page"), "a quick press that leaves the screen open (another session's ask): as always"); }
  { input::ZoomTwice z; z.pressed(5000, "pane:a", "page"); check(!second(z, 5200, "page", ""), "a quick press that goes to the grid by itself: as always"); }
  { input::ZoomTwice z; z.pressed(5000, "pane:a", "page"); check(!second(z, 5200, "page", "pane:b"), "a quick press on to another zoomed pane: as always"); }
  { input::ZoomTwice z; z.pressed(5000, "page", "pane:a"); check(!second(z, 5200, "pane:a", "pane:b"), "a screen shut onto a pane, then quickly on to another pane: as always"); }
  // ...and that press is the first of a new pair: A, B, C, then quickly back to B
  { input::ZoomTwice z; z.pressed(5000, "pane:a", "page"); check(!second(z, 5200, "page", "pane:b"), "(on to another pane)");
    check(second(z, 5400, "pane:b", "page"), "...and a quick press back to the screen it left: the grid"); }
  { input::ZoomTwice z; z.pressed(5000, "pane:a", "page"); check(!second(z, 5200, "page", "page"), "(the screen stays)");
    check(!second(z, 5400, "page", "pane:a"), "...a press that did not move is no first press: the next one acts as always"); }
  // presses that did not go from one full-screen thing to another: never the first of a pair
  { input::ZoomTwice z; z.pressed(1000, "", "pane:a"); check(!z.armed(1100) && !second(z, 1100, "pane:a", ""), "the grid to a zoomed pane: the next press takes the zoom off as always"); }
  { input::ZoomTwice z; z.pressed(1000, "pane:a", ""); check(!z.armed(1100) && !second(z, 1100, "", "pane:a"), "a zoomed pane to the grid: the next press zooms as always"); }
  { input::ZoomTwice z; z.pressed(1000, "page", ""); check(!z.armed(1100) && !second(z, 1100, "", "page"), "a screen closed onto the grid: no pair"); }
  { input::ZoomTwice z; z.pressed(1000, "", "page"); check(!z.armed(1100) && !second(z, 1100, "page", ""), "a screen opened over the grid: no pair"); }
  { input::ZoomTwice z; z.pressed(1000, "", ""); check(!z.armed(1100), "a press that did nothing: no pair"); }
  { input::ZoomTwice z; z.pressed(1000, "pane:a", "pane:a"); check(!z.armed(1100), "the same thing before and after: no pair"); }
  // a pair is used up by its answer
  { input::ZoomTwice z; z.pressed(1000, "page", "pane:a"); check(second(z, 1200, "pane:a", "page"), "pair"); check(!z.armed(1300), "the press after the grid is a press of its own"); }
  { input::ZoomTwice z; z.pressed(1000, "page", "pane:a"); check(!second(z, 3000, "pane:a", "page"), "late");
    check(second(z, 3100, "page", "pane:a"), "...but the late press moved too, so a quick one behind IT that goes back is a pair"); }
  // a clock that went backwards (a test's, a remote's) is never quick
  { input::ZoomTwice z; z.pressed(1000, "page", "pane:a"); check(!z.armed(900) && !second(z, 900, "pane:a", "page"), "a time before the first press: no pair"); }
  // a limit of the caller's own
  { input::ZoomTwice z; z.pressed(1000, "page", "pane:a"); check(!second(z, 1300, "pane:a", "page", 200), "the caller's limit is honoured"); }
  printf("zoomtwice: %d passed, %d failed\n", pass, fail);
  return fail ? 1 : 0;
}
