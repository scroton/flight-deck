// mac/Sources/ClaudeDeck/Diverged.swift — audit B6 (release 41): a move that userswitch refused as DIVERGED. The amber strip
// on the tile (windows/src/sidebar.cpp divergedStrip; renderer/js/30-tiles.js:492-500): what was refused, both copies'
// counts, and three buttons - Move anyway (the move with --force; the other copy is backed up), Use <target>'s copy, Stay on
// <source>. A button is `divergedChoice [id, force|target|stay]` (core/deck/deck_more.cpp). The meta's tile carries
// `diverged: { source: {account, label, only, lastText, sizeText}, target: {...}, shared }` while the choice is open.
// It sits under the held rows and over the action strip, as on Windows. Zones `diverged <tile> <choice>` for the driver.
import AppKit

enum Diverged {
  struct Row { let label: String, note: String, choice: String, tip: String, edge: NSColor }
  struct Geom {
    var texts: [(String, NSColor, CGRect)] = []
    var buttons: [(Row, CGRect)] = []
    var bar = CGRect.zero
  }
  static let font = NSFont.systemFont(ofSize: 10)
  static let lineH: CGFloat = 13

  static func view(_ t: Tile) -> JSONObject? {
    guard let d = t.raw["diverged"] as? JSONObject, d["source"] is JSONObject, d["target"] is JSONObject else { return nil }
    return d
  }
  private static func count(_ v: Any?) -> String { (v as? NSNumber).map { "\($0.intValue)" } ?? "?" }
  /// the strip's words, as sidebar.cpp divergedStrip says them
  static func words(_ d: JSONObject) -> (title: String, source: String, target: String, rows: [Row]) {
    let src = d["source"] as? JSONObject ?? [:], tgt = d["target"] as? JSONObject ?? [:]
    let sl = src.str("label"), tl = tgt.str("label"), shared = count(d["shared"])
    let title = "The move to \(tl) was refused: each copy has entries the other lacks."
    let ls = "\(sl): \(count(src["only"])) only here \u{00B7} \(shared) shared \u{00B7} last active \(src.str("lastText"))"
    let lt = "\(tl): \(count(tgt["only"])) only here \u{00B7} \(shared) shared \u{00B7} last active \(tgt.str("lastText"))"
    let rows = [
      Row(label: "Move anyway: \(tl)'s copy is backed up", note: "\(sl)'s copy, \(src.str("sizeText")), moves over", choice: "force",
          tip: "The same move with --force: userswitch backs the \(tl) copy up first", edge: Theme.danger),
      Row(label: "Use \(tl)'s copy", note: "\(tl)'s copy, \(tgt.str("sizeText")); \(sl)'s is backed up first", choice: "target",
          tip: "Resume \(tl)'s copy as it is; the \(sl) copy is first backed up next to itself", edge: Theme.rgb(0x5a5a5a)),
      Row(label: "Stay on \(sl)", note: "\(sl)'s copy, \(src.str("sizeText")), as it was", choice: "stay",
          tip: "Close this strip: the session keeps running on \(sl)", edge: Theme.green),
    ]
    return (title, ls, lt, rows)
  }
  private static func textH(_ s: String, _ w: CGFloat) -> CGFloat {
    max(lineH, ceil(NSAttributedString(string: s, attributes: [.font: font]).boundingRect(with: CGSize(width: w, height: 1000), options: [.usesLineFragmentOrigin]).height))
  }
  private static func textW(_ s: String) -> CGFloat { ceil(NSAttributedString(string: s, attributes: [.font: font]).size().width) }

  /// the block's height in a tile `width` wide, the 2 px above it included; 0 without a refused move
  static func height(_ t: Tile, width: CGFloat) -> CGFloat {
    guard let d = view(t) else { return 0 }
    let w = words(d), tw = max(10, width - 2 * (Theme.tilePadX + 1) - 10)
    var h: CGFloat = 3 + textH(w.title, tw) + 2 + textH(w.source, tw) + 2 + textH(w.target, tw)
    for r in w.rows { h += 2 + 16 + 1 + textH(r.note, tw) }
    return 2 + h + 3
  }
  /// where it all goes in the tile's rectangle `r` (list coordinates, y down): over the action strip and the close question
  static func geom(_ t: Tile, _ list: TileListView, _ r: CGRect) -> Geom? {
    guard let d = view(t) else { return nil }
    let w = words(d)
    let inner = r.insetBy(dx: Theme.tilePadX + 1, dy: Theme.tilePadY + 1)
    let bottom = inner.maxY - (list.confirming == t.id ? 26 : 0) - TileStrip.blockHeight(t, list, width: r.width)
    let top = bottom - height(t, width: r.width) + 2
    let tx = inner.minX + 6, tw = max(10, inner.width - 10)
    var g = Geom(), y = top + 3
    func text(_ s: String, _ c: NSColor) { let h = textH(s, tw); g.texts.append((s, c, CGRect(x: tx, y: y, width: tw, height: h))); y += h }
    text(w.title, Theme.attention); y += 2
    text(w.source, Theme.rgb(0xc9c9c9)); y += 2
    text(w.target, Theme.rgb(0xc9c9c9))
    for row in w.rows {
      y += 2
      g.buttons.append((row, CGRect(x: tx, y: y, width: min(textW(row.label) + 14, tw), height: 16))); y += 17
      text(row.note, Theme.fgFaint)
    }
    g.bar = CGRect(x: inner.minX, y: top, width: 2, height: y + 3 - top)
    return g
  }

  // ---------------------------------------------------------------------------------------------- the face, the mouse, the zones
  static func draw(_ c: TileFaceContext) -> CGFloat {
    guard let g = geom(c.tile, c.list, c.rect) else { return 0 }
    Theme.attention.setFill(); g.bar.fill()
    let p = NSMutableParagraphStyle(); p.lineBreakMode = .byWordWrapping
    for (s, col, r) in g.texts {
      NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: col, .paragraphStyle: p]).draw(with: r, options: [.usesLineFragmentOrigin])
    }
    for (row, r) in g.buttons {
      Theme.btn.setFill(); r.fill()
      row.edge.setStroke(); NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)).stroke()
      let s = NSAttributedString(string: row.label, attributes: [.font: font, .foregroundColor: Theme.fg])
      let sz = s.size()
      NSGraphicsContext.saveGraphicsState(); NSBezierPath(rect: r).addClip()
      s.draw(at: CGPoint(x: max(r.minX + 2, r.midX - sz.width / 2), y: r.midY - sz.height / 2))
      NSGraphicsContext.restoreGraphicsState()
    }
    return 0
  }
  /// a left press in tile `t`: true = one of the three buttons took it (the tile is not selected by it)
  static func press(_ t: Tile, _ r: CGRect, at p: CGPoint, in list: TileListView) -> Bool {
    guard let g = geom(t, list, r), let hit = g.buttons.first(where: { $0.1.contains(p) }),
          let c = list.delegate as? DeckWindowController else { return false }
    TileStrip.call(c, t.id, "divergedChoice", [t.id, hit.0.choice])
    return true
  }
  /// the hover tip of a button (sidebar.cpp: each zone carries its tip)
  static func tip(_ t: Tile, _ r: CGRect, at p: CGPoint, in list: TileListView) -> String? {
    geom(t, list, r)?.buttons.first(where: { $0.1.contains(p) })?.0.tip
  }
  static func zones(_ list: TileListView, visible: CGRect) -> [TestZone] {
    var out: [TestZone] = []
    for (id, _, r) in list.testRows where r.intersects(visible) {
      guard let t = list.meta.tile(id), let g = geom(t, list, r) else { continue }
      if let first = g.texts.first { out.append(TestZone("diverged-text", id, label: first.0, frame: list.testFrame(first.2.intersection(visible)))) }
      for (row, br) in g.buttons where br.intersects(visible) {
        out.append(TestZone("diverged", id, label: row.label, arg: row.choice, frame: list.testFrame(br.intersection(visible))))
      }
    }
    return out
  }

  static func register() {
    TileFace.insert(TilePiece("diverged", draw), after: "held")
  }
}
