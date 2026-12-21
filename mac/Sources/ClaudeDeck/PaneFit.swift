// mac/Sources/ClaudeDeck/PaneFit.swift — a pane drawn at ANOTHER screen's size gets a font size of its own.
//
// When a phone or another desk owns a session's size (the tile's `mirror`), or the deck says another kind of screen
// drives it (Driver.sizedElsewhere), this window shows that screen's columns and rows exactly. They rarely fit the pane
// here. The Electron deck shrinks the font until the rows fit and, when even the smallest face is too tall (a phone asks
// for a screen several times taller than its window), shows the BOTTOM, where the input box is
// (renderer/js/20-terminals.js applyMirror). The Windows deck does the same (windows/src/app.cpp fitVisible /
// fontToShow). The Mac drew such a pane at the window's own font and let it run past its frame (mac/PARITY.md, the
// mirror row), because a window had one glyph atlas. Since 0.9.2 an atlas is per font, size and backing scale
// (TerminalRenderer.atlas), so a pane can have its own:
//   * TerminalAreaView.setPanes asks `size` for the largest font size, at most the window's, in half points down to 6,
//     at which the other screen's rows fit this pane's text box (and its columns too, for a driven tile of a remote desk:
//     app.cpp fontToShow); the pane's placement takes the atlas of that size (PanePlacement.fitAtlas);
//   * rows that still do not fit: the grid starts above the text box by what is over (PanePlacement.lift), so the last
//     row sits on the pane's bottom edge, and the pane is drawn inside a scissor (PanePlacement.clip);
//   * TerminalRenderer draws a fitted pane in a call of its own; a window with none is one call, as before;
//   * a click, a drag, the wheel, the input method's box and the test driver's cell points use the pane's own cell
//     (TerminalAreaView.cellSize(of:) / gridTop(of:)).
// BEHIND A SETTING of this Mac (Settings > Layout, UserDefaults `mirrorFontFit`), off unless ticked: 2026-12-19,
// the Mac features still missing each go behind a setting; this one has not been seen on a real Mac yet. Off = as before.
// Proven by mac/tools/ci-runs/mfit-fontfit.sh (`dump fit`; a run starts with `-mirrorFontFit YES`, which UserDefaults
// reads from the command line).

import AppKit

enum PaneFit {
  /// which of the other screen's sides must fit this pane
  enum Kind { case none, rows, both }

  static let key = "mirrorFontFit"
  static let text = "A session sized by another screen: shrink its text until that screen's rows fit the pane"
  static let tip = "A session a phone or another desk sizes is shown here with that screen's columns and rows. On: its text gets smaller until the rows fit this pane, and if even the smallest text is too tall, the bottom of the session is shown. Off: it is drawn at this window's text size and may run past its pane. A setting of this Mac only."
  static var on: Bool { UserDefaults.standard.bool(forKey: key) }
  static let smallest: CGFloat = 6

  /// The largest font size (points), at most `base`, in half points down to `smallest`, at which `rows` rows are no
  /// taller than `boxH` and, when `cols` > 0, `cols` columns no wider than `boxW` (device pixels). `smallest` when
  /// none does; never more than `base`.
  static func size(family: String, base: CGFloat, scale: CGFloat, cols: Int, rows: Int, boxW: CGFloat, boxH: CGFloat) -> CGFloat {
    var px = base
    while px > smallest {
      let c = GlyphAtlas.cell(family: family, size: px, scale: scale)
      if CGFloat(rows * c.h) <= boxH && (cols <= 0 || CGFloat(cols * c.w) <= boxW) { return px }
      px -= 0.5
    }
    return min(base, smallest)
  }
}
