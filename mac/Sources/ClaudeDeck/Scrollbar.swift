// mac/Sources/ClaudeDeck/Scrollbar.swift — the pane's scrollbar (audit package M03): thin, #333 on nothing, down the pane's
// right edge whenever the NORMAL buffer has scrollback, the thumb where the view is; a press on the 14-point gutter
// puts the thumb's middle there and drags it. Drawn by PaneChromeView (AppKit, over the Metal layer), hit by TerminalAreaView.
// Windows counterpart: TermView::draw's last block, scrollbarRects, scrollThumbTo (windows/src/termview.hpp) and the
// `thumbDrag` code in App::onMouseDown / onMouseMove / onMouseUp (windows/src/app.cpp). JS mirrored: xterm.css's
// .xterm-viewport (scrollbar-width: thin) and FitAddon, which leaves the 14 px gutter free of cells.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
import AppKit
import DeckCoreBridge

enum Scrollbar {
  /// FitAddon.proposeDimensions takes the scrollbar's 14 px off the width before dividing by the cell
  static let gutter: CGFloat = 14
  /// the visible thumb: 6 wide, 1 + 8 in from the pane's right edge (termview.hpp: RectF(pr.r() - 1 - 8, ty, 6, th_))
  static let thumbWidth: CGFloat = 6, thumbInset: CGFloat = 9
  static let thumbColor = NSColor(srgbRed: 0x33 / 255.0, green: 0x33 / 255.0, blue: 0x33 / 255.0, alpha: 1)

  struct Geometry { let track: CGRect; let thumb: CGRect }

  /// `pr` = the WHOLE pane (xterm's viewport spans it, padding and name band included), y down.
  /// nil = no scrollbar: the alternate screen has no scrollback to show, and neither does an empty buffer.
  static func geometry(frame pr: CGRect, rows: Int, scrollback: Int, topLine: Int, alt: Bool) -> Geometry? {
    if alt || scrollback <= 0 { return nil }
    let total = CGFloat(scrollback + rows), tr = pr.height - 2
    let th = max(17, tr * CGFloat(rows) / total)
    let ty = pr.minY + 1 + (tr - th) * CGFloat(topLine) / CGFloat(scrollback)
    return Geometry(track: CGRect(x: pr.maxX - gutter, y: pr.minY + 1, width: gutter, height: tr),
                    thumb: CGRect(x: pr.maxX - gutter, y: ty, width: gutter, height: th))
  }
  static func geometry(_ pf: PaneFrame) -> Geometry? {
    let p = pf.pane
    return geometry(frame: pf.frame, rows: p.rows, scrollback: p.scrollback, topLine: p.topLine, alt: p.state.alt_screen != 0)
  }

  /// The scrollOffset that puts the thumb's top edge at `y` (scrollThumbTo). nil when the thumb fills the track.
  static func scrollOffset(thumbTop y: CGFloat, _ g: Geometry, scrollback: Int) -> Int? {
    let room = g.track.height - g.thumb.height
    if room <= 0 { return nil }
    let f = max(0, min(1, (y - g.track.minY) / room))
    let top = Int((f * CGFloat(scrollback)).rounded())
    return max(0, min(scrollback, scrollback - top))
  }

  /// PaneChromeView.draw calls this for each pane after its name band
  static func draw(_ pf: PaneFrame) {
    guard let g = geometry(pf) else { return }
    thumbColor.setFill()
    CGRect(x: pf.frame.maxX - thumbInset, y: g.thumb.minY, width: thumbWidth, height: g.thumb.height).fill()
  }
}

/// The scrollbar's mouse state, one per terminal area: which pane's thumb is held and where it was gripped, and what
/// each pane's thumb looked like at the last draw (so a refresh knows when to draw the chrome again).
final class ScrollbarController {
  private var held: (id: String, grab: CGFloat)?
  private var seen: [String: Int] = [:]

  var isDragging: Bool { held != nil }

  /// A press: true = the scrollbar took it (the pane's text sees nothing). A press off the thumb puts its middle there first.
  func mouseDown(_ pf: PaneFrame, at p: CGPoint) -> Bool {
    guard var g = Scrollbar.geometry(pf), g.track.contains(p) else { return false }
    if !g.thumb.contains(p) {
      thumbTo(pf, y: p.y - g.thumb.height / 2)
      if let g2 = Scrollbar.geometry(pf) { g = g2 }
    }
    held = (pf.pane.id, p.y - g.thumb.minY)
    return true
  }
  /// true = a thumb is being dragged (this pane's, or none of ours)
  func mouseDragged(_ pf: PaneFrame, at p: CGPoint) -> Bool {
    guard let h = held else { return false }
    if h.id == pf.pane.id { thumbTo(pf, y: p.y - h.grab) }
    return true
  }
  func mouseUp() -> Bool { let was = held != nil; held = nil; return was }

  private func thumbTo(_ pf: PaneFrame, y: CGFloat) {
    guard let g = Scrollbar.geometry(pf), let off = Scrollbar.scrollOffset(thumbTop: y, g, scrollback: pf.pane.scrollback) else { return }
    pf.pane.scrollOffset = off
  }

  /// true when any pane's thumb moved or appeared / went since the last call: the chrome must draw again
  func changed(_ frames: [PaneFrame]) -> Bool {
    var now: [String: Int] = [:]
    for pf in frames {
      let p = pf.pane
      var h = Hasher()
      h.combine(p.scrollback); h.combine(p.rows); h.combine(p.scrollOffset); h.combine(p.state.alt_screen); h.combine(Int(pf.frame.height)); h.combine(Int(pf.frame.maxX))
      now[p.id] = h.finalize()
    }
    let did = now != seen
    seen = now
    return did
  }

  // the test driver's zone: kind `scrollbar` (windows/src/ui.hpp names the tile list's scrollbar so; a pane's is the same thing), id = the tile
  func zones(_ frames: [PaneFrame], in view: NSView) -> [TestZone] {
    frames.compactMap { pf in
      guard let g = Scrollbar.geometry(pf) else { return nil }
      return TestZone("scrollbar", pf.pane.id, label: pf.title, frame: view.testFrame(g.track))
    }
  }
}
