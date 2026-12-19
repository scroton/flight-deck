// core/deck/trustscreen.hpp — a tile's screen, kept by the core itself while Claude Code's folder-trust prompt may be up
// (2026-12-17, release 41, audit row A8). The Electron deck asks its renderer what the tile's terminal SHOWS (main.js
// probeTrust / screen:probe, lib/trustprompt.js screenTrust): the cursor moves are resolved into rows and columns there,
// so how the dialog is drawn does not matter, where the output stream read without them can miss the marker or put it on
// the wrong option. The native deck read the stream only. Now the core feeds the same bytes to a terminal of its own
// (core/vt, the engine every shell's panes use), at the pty's size, for the seconds the trust watch runs, and reads its
// current screen: every shell gets it - the Windows app, the headless host, the Mac - with or without a window, and no
// view has to be asked (nothing waits on a window's parse, nothing crosses a thread).
// Its cost: one terminal of cols x rows cells, no scrollback, from a Claude start until its session has opened (its input
// box on this screen, its record alive, a record it wrote: D::trustOpened) or a person types into it; the bytes it parses
// are the start's own (a move's copying, the load, the dialogs), not a session's work.
#pragma once
#include "../vt/terminal.hpp"
#include <memory>
#include <string>
#include <vector>

namespace deck { namespace core {

class TrustScreen {
 public:
  TrustScreen(int cols, int rows);
  // a piece of the pty's output (UTF-8); the terminal is first put at the pty's size when that moved
  void feed(const std::string& d, int cols, int rows);
  // the CURRENT screen's rows, top to bottom, as text (never the scrollback: there is none), trailing blanks trimmed
  std::vector<std::string> lines() const;
  int cols() const { return term_->cols(); }
  int rows() const { return term_->rows(); }
 private:
  std::unique_ptr<vt::Terminal> term_;
};

}}  // namespace deck::core
