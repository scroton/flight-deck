// mac/Sources/ClaudeDeck/CodexAsk.swift — release 41 (feat/keys-and-questions' Mac half, 2026-12-17): a question Codex asked
// (request_user_input_async) as buttons on its tile, as windows/src/sidebar.cpp codexAsk draws it: "Codex asks: <question>" in
// two lines at most, its options (meta codexOptions) as small buttons in one row that wraps, the chosen one marked while its
// answer waits (meta codexAnswer { text, note }) with the line that says so. A click is `codexAnswer [tileId, index]`; the core
// does the rest (the held path, Codex's idle prompt, an empty composer). A refusal is said in the pane, in red.
// It sits above the held rows (sidebar.cpp: after the last message, before the held rows), bottom-anchored like them.
// Zones `cx-answer <tile> <index>` (label = the option) and `cx-ask <tile>` (label = the question line) for the driver.
import AppKit

enum CodexAsk {
  static let font = NSFont.systemFont(ofSize: 10)
  static let lineH: CGFloat = 13, btnH: CGFloat = 16, gap: CGFloat = 4

  struct Geom {
    var question = "", questionRect = CGRect.zero
    var buttons: [(index: Int, label: String, full: String, chosen: Bool, rect: CGRect)] = []
    var line = "", lineRect = CGRect.zero
  }
  /// a Codex tile with a question open (sidebar.cpp hasCx)
  static func shown(_ t: Tile) -> Bool { t.kind == "codex" && !t.str("codexQuestion").isEmpty }
  private static func questionText(_ t: Tile) -> String {
    var q = String(t.str("codexQuestion").map { (c: Character) -> Character in c == "\r" || c == "\n" || c == "\t" ? " " : c })
    if q.count > 160 { q = String(q.prefix(159)) + "\u{2026}" }
    return "Codex asks: " + q
  }
  private static func waitLine(_ t: Tile) -> String? {
    guard let a = t.raw["codexAnswer"] as? JSONObject else { return nil }
    let note = a.str("note")
    return t.str("codexState") == "busy" ? "Your answer goes in when Codex is idle" : !note.isEmpty ? "Your answer waits: " + note : "Your answer is going in"
  }
  /// the height of a text at most `lines` lines in width `w`
  private static func textH(_ s: String, _ w: CGFloat, lines: Int) -> CGFloat {
    let h = ceil(NSAttributedString(string: s, attributes: [.font: font]).boundingRect(with: CGSize(width: w, height: 1000), options: [.usesLineFragmentOrigin]).height)
    return min(max(lineH, h), lineH * CGFloat(lines))
  }
  private static func textW(_ s: String) -> CGFloat { ceil(NSAttributedString(string: s, attributes: [.font: font]).size().width) }

  /// the block laid out from `top` in a content box `x`, `w` wide (list coordinates, y down); its height is the last rect's bottom - top
  static func layout(_ t: Tile, x: CGFloat, top: CGFloat, w: CGFloat) -> (Geom, CGFloat) {
    var g = Geom(), y = top
    g.question = questionText(t)
    let qh = textH(g.question, w, lines: 2); g.questionRect = CGRect(x: x, y: y, width: w, height: qh); y += qh
    let opts = t.list("codexOptions")
    let chosen = (t.raw["codexAnswer"] as? JSONObject)?.str("text") ?? ""
    if !opts.isEmpty {
      y += 2
      var bx = x
      for (i, o) in opts.enumerated() {
        guard let full = o as? String else { continue }
        let label = full.count > 40 ? String(full.prefix(39)) + "\u{2026}" : full
        let bw = min(textW(label) + 12 + 2, w)
        if bx > x && bx + bw > x + w { bx = x; y += btnH + gap }                  // the row wraps
        g.buttons.append((i, label, full, !chosen.isEmpty && chosen == full, CGRect(x: bx, y: y, width: bw, height: btnH)))
        bx += bw + gap
      }
      y += btnH
    }
    if let line = waitLine(t) {
      y += 2
      let lh = textH(line, w, lines: 2); g.line = line; g.lineRect = CGRect(x: x, y: y, width: w, height: lh); y += lh
    }
    return (g, y - top)
  }
  /// what TileListView.height adds: the 2 px above, the block; 0 without a question
  static func height(_ t: Tile, width: CGFloat) -> CGFloat {
    guard shown(t) else { return 0 }
    let w = width - 2 * (Theme.tilePadX + 1)
    return 2 + layout(t, x: 0, top: 0, w: w).1
  }
  /// the block in the tile's rectangle `r`: bottom-anchored above the held rows (`below` = what lies under it: held rows, a refused
  /// move's strip, the action strip and the close question)
  static func geom(_ t: Tile, _ r: CGRect, below: CGFloat) -> Geom? {
    guard shown(t) else { return nil }
    let inner = r.insetBy(dx: Theme.tilePadX + 1, dy: Theme.tilePadY + 1)
    let h = height(t, width: r.width) - 2
    return layout(t, x: inner.minX, top: inner.maxY - below - h, w: inner.width).0
  }

  // ---------------------------------------------------------------------------------------------- drawing, the mouse, zones
  static func draw(_ g: Geom) {
    let p = NSMutableParagraphStyle(); p.lineBreakMode = .byWordWrapping
    func text(_ s: String, _ c: NSColor, _ r: CGRect) {
      NSGraphicsContext.saveGraphicsState(); NSBezierPath(rect: r).addClip()
      NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: c, .paragraphStyle: p]).draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
      NSGraphicsContext.restoreGraphicsState()
    }
    text(g.question, Theme.rgb(0xc9c9c9), g.questionRect)
    for b in g.buttons {
      (b.chosen ? Theme.rgb(0x24212b) : Theme.btn).setFill(); b.rect.fill()               // the chosen one: Codex's own tile colours
      (b.chosen ? Theme.rgb(0xc0b7d1) : Theme.rgb(0x5a5a5a)).setStroke(); NSBezierPath(rect: b.rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
      let s = NSAttributedString(string: b.label, attributes: [.font: font, .foregroundColor: Theme.fg]), sz = s.size()
      NSGraphicsContext.saveGraphicsState(); NSBezierPath(rect: b.rect).addClip()
      s.draw(at: CGPoint(x: max(b.rect.minX + 2, b.rect.midX - sz.width / 2), y: b.rect.midY - sz.height / 2))
      NSGraphicsContext.restoreGraphicsState()
    }
    if !g.line.isEmpty { text(g.line, Theme.fgDim, g.lineRect) }
  }
  /// a left press on an option: true = taken (codexAnswer; the tile is not selected by it)
  static func press(_ t: Tile, _ g: Geom?, at p: CGPoint, _ c: DeckWindowController?) -> Bool {
    guard let g = g, let b = g.buttons.first(where: { $0.rect.contains(p) }), let c = c else { return false }
    TileStrip.call(c, t.id, "codexAnswer", [t.id, b.index])
    return true
  }
  static func tip(_ g: Geom?, at p: CGPoint) -> String? { g?.buttons.first(where: { $0.rect.contains(p) }).map { "Answer: " + $0.full } }
  static func zones(_ id: String, _ g: Geom?, _ frame: (CGRect) -> CGRect) -> [TestZone] {
    guard let g = g else { return [] }
    var out = [TestZone("cx-ask", id, label: g.question + (g.line.isEmpty ? "" : " | " + g.line), frame: frame(g.questionRect))]
    for b in g.buttons { out.append(TestZone("cx-answer", id, label: b.label + (b.chosen ? " [chosen]" : ""), arg: String(b.index), frame: frame(b.rect))) }
    return out
  }
}

extension CodexAsk {
  static func register() {
    TileFace.insert(TilePiece("codex-ask") { c in
      if let g = c.list.codexAskGeom(c.tile, c.rect) { CodexAsk.draw(g) }
      return 0                                                                   // bottom-anchored: TileListView.height counted it
    }, after: "message")
  }
}

extension TileListView {
  /// the block's place in tile rectangle `r`: above the held rows, a refused move's strip, the action strip and the close question
  func codexAskGeom(_ t: Tile, _ r: CGRect) -> CodexAsk.Geom? {
    guard CodexAsk.shown(t) else { return nil }
    let below = (confirming == t.id ? 26 : 0) + TileStrip.blockHeight(t, self, width: r.width) + Diverged.height(t, width: r.width) + heldHeight(t)
    return CodexAsk.geom(t, r, below: below)
  }
  func codexAskZones(visible: CGRect) -> [TestZone] {
    var out: [TestZone] = []
    for (id, _, r) in testRows where r.intersects(visible) {
      guard let t = meta.tile(id) else { continue }
      out += CodexAsk.zones(id, codexAskGeom(t, r)) { self.testFrame($0.intersection(visible)) }
    }
    return out
  }
}
