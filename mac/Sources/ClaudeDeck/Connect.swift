// mac/Sources/ClaudeDeck/Connect.swift — audit package M15, CONNECTED SESSIONS: the tile menu's "Connect with…" (picking
// mode, a list), "Connected (n)" / "Disconnect <name>", the "what for?" question, picking mode itself (lit / dimmed
// tiles and panes, the hint, a click on a tile or a pane asks "what for?", Esc / any other click / a right click /
// another menu or panel ends it), the palette's rows, and the driver's zones and dump for all of it.
// The ⇄ mark on a tile is M06's (`link-mark` piece in TileFacePieces.swift); the Settings checkbox is in Settings.swift.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain). Windows counterpart: windows/src/app.cpp linkKind,
// connectCandidates, connectPickStart / End / Click, linkItems, the palette's "this session" rows; windows/src/sidebar.cpp
// (pick-ok / pick-dim fill); app.cpp paintPaneFrame (a lit tile's pane). Electron: renderer/js/30-tiles.js linkItems,
// connectPickStart, linkKind, connectCandidates; style.css .tile.pick-ok / .pick-dim / .term.pick-ok. Core: connectTiles,
// disconnectLink (core/deck/deck.cpp:2038, deck_more.cpp:1402), tile fields `links` [{ id, other, otherTitle, by, purpose,
// channel }], `hiddenFeatures`, `sessionId`, `exited`.
import AppKit

enum Connect {
  // ------------------------------------------------------------------------------------------------ registration
  /// Registries.bootstrap(): the menu rows, the lit / dimmed face, Esc, and the driver's steps and dump
  static func register() {
    TileMenu.register("connect", in: .connect, menuRows)
    TileFace.append(TilePiece("connect-pick", pickPiece))                      // over everything the tile drew (sidebar.cpp: after the box)
    WindowKeys.register("connect-pick", before: "panel", pickKey)              // Esc ends the mode and goes nowhere else (app.cpp:4915)
    TestSteps.step(testStep)
    TestSteps.dump(testDump)
  }

  // ------------------------------------------------------------------------------------------------ who can connect
  /// a deck feature an account rule hides from the tile's account (meta `hiddenFeatures`; core/deck/deck_rules.cpp)
  static func featureHidden(_ t: Tile, _ feature: String) -> Bool { t.list("hiddenFeatures").contains { ($0 as? String) == feature } }
  /// 30-tiles.js / app.cpp linkKind: a Claude tile that has its session, or a Gemini, Codex or Grok tile (release 41, feat/agent-links);
  /// running; its account not kept from links by a rule
  static func linkKind(_ t: Tile) -> Bool {
    ((t.kind == "claude" && !t.str("sessionId").isEmpty) || t.kind == "agy" || t.kind == "codex" || t.kind == "grok") && !t.exited && !featureHidden(t, "links")
  }
  /// 30-tiles.js connectCandidates: the other linkable tiles it has no link to yet. A deck without connections sends no `links`: none then.
  static func candidates(_ t: Tile, _ meta: DeckMeta) -> [Tile] {
    guard linkKind(t), t.raw["links"] is [Any] else { return [] }
    let linked = Set(t.list("links").compactMap { ($0 as? JSONObject)?.str("other") })
    return meta.tiles.filter { $0.id != t.id && linkKind($0) && !linked.contains($0.id) }
  }
  /// app.cpp linkName: the title, else the first 8 characters of the session id, else "a session"
  static func linkName(_ t: Tile?) -> String {
    guard let t = t else { return "a session" }
    if !t.title.isEmpty { return t.title }
    let sid = t.str("sessionId")
    return sid.isEmpty ? "a session" : String(sid.prefix(8))
  }

  // ------------------------------------------------------------------------------------------------ picking mode
  struct Pick { let from: String; let ok: Set<String>; let hint: String }
  private static var picks: [ObjectIdentifier: Pick] = [:]
  private static var overlays: [ObjectIdentifier: ConnectPickOverlay] = [:]

  /// the mode as it is now, or nil. A panel opening (palette, Settings, …) or the tile it started from going ends it, as the
  /// Windows shell ends it on every menu / palette / settings open (`cancel: false`: the face asks while it draws, and must not change anything)
  static func peek(_ c: DeckWindowController) -> Pick? {
    guard let p = picks[ObjectIdentifier(c)], c.panel == nil, c.meta.tile(p.from) != nil else { return nil }
    return p
  }
  static func picking(_ c: DeckWindowController) -> Pick? {
    if let p = peek(c) { return p }
    if picks[ObjectIdentifier(c)] != nil { _ = pickEnd(c) }
    return nil
  }
  /// other code that must stand still while picking (M04's Shift tap: `blocked`) asks this
  static func isPicking(_ c: DeckWindowController) -> Bool { peek(c) != nil }

  /// app.cpp connectPickStart: the tiles it can connect with light up, the rest dim; the hint stays on the panes until the mode ends
  static func pickStart(_ c: DeckWindowController, _ id: String) {
    _ = pickEnd(c)
    guard let t = c.meta.tile(id) else { return }
    let ok = Set(candidates(t, c.meta).map { $0.id })
    if ok.isEmpty { return }
    let hint = "Click a tile or a pane to connect it with \(linkName(t)) \u{00B7} Esc cancels"     // (a pane counts as its tile: 2026-12-09)
    let key = ObjectIdentifier(c)
    picks[key] = Pick(from: id, ok: ok, hint: hint)
    let o = ConnectPickOverlay(frame: c.area.bounds); o.controller = c
    o.autoresizingMask = [.width, .height]
    c.area.addSubview(o); overlays[key] = o                                   // lit panes (app.cpp paintPaneFrame): over the terminals
    c.area.setNote(hint)
    c.sidebar.list.needsDisplay = true
  }
  /// app.cpp connectPickEnd: true = it was picking
  @discardableResult static func pickEnd(_ c: DeckWindowController) -> Bool {
    let key = ObjectIdentifier(c)
    guard picks.removeValue(forKey: key) != nil else { return false }
    overlays.removeValue(forKey: key)?.removeFromSuperview()
    c.area.setNote(nil)
    c.sidebar.list.needsDisplay = true
    return true
  }
  /// app.cpp connectPickClick, at the PRESS (the Windows shell decides at the release): the controller's `sidebarSelect` and
  /// `areaSelect` ask first. true = the click was the mode's, never the tile's / the pane's. A lit tile or pane asks "what for?";
  /// any other click only ends the mode; a right click ends it and is still a right click (app.cpp:5533).
  static func pickClick(_ c: DeckWindowController, _ id: String) -> Bool {
    guard let p = picking(c) else { return false }
    // VERIFY: NSApp.currentEvent is the mouse event being handled (nil for the driver's hand-made ones, which then count as a left click)
    if let e = NSApp.currentEvent, e.type == .rightMouseDown || e.type == .rightMouseUp { pickEnd(c); return false }
    let ok = p.ok.contains(id)
    pickEnd(c)
    if ok { askWhatFor(c, from: p.from, other: id) }
    return true
  }
  /// Esc goes nowhere but the mode; the keys that open the palette / Settings / the asks end it and go on (app.cpp openPalette …)
  static func pickKey(_ k: WindowKeyContext) -> WindowKeyResult {
    let c = k.controller
    guard picking(c) != nil else { return .pass }
    if k.event.keyCode == 53 { pickEnd(c); return .taken }
    if ["palette", "settings", "asks"].contains(k.action) { pickEnd(c) }
    return .pass
  }

  /// the lit / dimmed tile (sidebar.cpp: lit = a click connects: green fill 18 % and a 1 px green frame; dim = cannot: #141414 at 62 %)
  static let green = Theme.rgb(0x6fcf7a)
  static func pickPiece(_ f: TileFaceContext) -> CGFloat {
    guard let c = f.list.delegate as? DeckWindowController, let p = peek(c) else { return 0 }
    let r = f.rect
    if p.ok.contains(f.tile.id) {
      green.withAlphaComponent(0.18).setFill(); r.fill()
      green.setFill()
      CGRect(x: r.minX, y: r.minY, width: r.width, height: 1).fill(); CGRect(x: r.minX, y: r.maxY - 1, width: r.width, height: 1).fill()
      CGRect(x: r.minX, y: r.minY, width: 1, height: r.height).fill(); CGRect(x: r.maxX - 1, y: r.minY, width: 1, height: r.height).fill()
    } else {
      Theme.rgb(0x141414).withAlphaComponent(0.62).setFill(); r.fill()
    }
    return 0
  }

  // ------------------------------------------------------------------------------------------------ "what for?"
  private struct Sheet { let alert: NSAlert; let field: NSTextField; let from: String; let other: String }
  private static var sheets: [ObjectIdentifier: Sheet] = [:]

  /// the optional purpose (Enter alone = none), then the deck's `connectTiles(from, other, purpose)`: both sessions are told
  /// who the other is; nothing is sent as the user. A refusal is said in the window.
  static func askWhatFor(_ c: DeckWindowController, from: String, other: String) {
    let key = ObjectIdentifier(c)
    if sheets[key] != nil { return }
    let alert = NSAlert()
    alert.messageText = "What for?"
    alert.informativeText = "Optional. Each session is told who the other is and how to message it; nothing is sent as you."
    alert.addButton(withTitle: "Connect"); alert.addButton(withTitle: "Cancel")
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
    field.placeholderString = "what for? (optional)"
    alert.accessoryView = field
    alert.window.initialFirstResponder = field
    sheets[key] = Sheet(alert: alert, field: field, from: from, other: other)
    alert.beginSheetModal(for: c.window) { [weak c] r in
      sheets[key] = nil
      guard r == .alertFirstButtonReturn, let c = c else { return }
      let why = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      c.conn.call("connectTiles", [from, other, why]) { [weak c] in c?.report($0) }
    }
    field.selectText(nil)
  }

  // ------------------------------------------------------------------------------------------------ the rows
  /// 30-tiles.js linkItems, "how" line of a link
  private static func linkHow(_ l: JSONObject) -> String {
    let by = l.str("by"), purpose = l.str("purpose")
    return (l.str("channel") == "native" ? "their own messaging" : "through the deck")
      + (by == "me" ? ", this session opened it" : by == "other" ? ", the other session opened it" : "")
      + (purpose.isEmpty ? "" : ": " + purpose)
  }
  private struct LinkRow { let name: String; let id: String; let how: String }
  private static func linkRows(_ t: Tile, _ meta: DeckMeta) -> [LinkRow] {
    var out: [LinkRow] = []
    for case let l as JSONObject in t.list("links") {
      let other = l.str("other"), o = meta.tile(other)
      let name = o != nil ? linkName(o) : (!l.str("otherTitle").isEmpty ? l.str("otherTitle") : String(other.prefix(8)))
      out.append(LinkRow(name: name, id: l.str("id"), how: linkHow(l)))
    }
    return out
  }
  private static let hint = "each is told who the other is and how to message it; nothing is sent as you"
  private static func eligible(_ t: Tile) -> Bool { ["claude", "agy", "codex", "grok"].contains(t.kind) && !t.exited && t.raw["links"] is [Any] }   // (app.cpp linkItems, release 41)

  /// the tile menu (section .connect): "Connect with… (click a tile)", "From a list…", then "Connected (n)" or the one "Disconnect <name>"
  static func menuRows(_ t: Tile, _ meta: DeckMeta, _ c: DeckWindowController) -> [TileMenuRow] {
    pickEnd(c)                                                                 // another menu cancels picking (app.cpp:4249)
    guard eligible(t) else { return [] }
    let id = t.id
    var rows: [TileMenuRow] = []
    let cands = candidates(t, meta)
    if !cands.isEmpty {
      rows.append(TileMenuRow("Connect with\u{2026} (click a tile)", tip: "the tiles it can connect with light up: click one") { [weak c] in if let c = c { pickStart(c, id) } })
      let sub = cands.map { o -> TileMenuRow in let oid = o.id; return TileMenuRow(linkName(o)) { [weak c] in if let c = c { askWhatFor(c, from: id, other: oid) } } }
      rows.append(TileMenuRow("From a list\u{2026}", tip: hint, submenu: sub))
    }
    let links = linkRows(t, meta).map { l in
      TileMenuRow.call("Disconnect " + l.name, "disconnectLink", [l.id], c, tip: "link \(l.id), \(l.how)")
    }
    if links.count == 1 { rows += links }
    else if !links.isEmpty { rows.append(TileMenuRow("Connected (\(links.count))", submenu: links)) }
    return rows
  }

  /// the palette's "This session" rows (88-palette.js; app.cpp:2705): flat, one "Connect with <name>" per candidate, the picking
  /// row, one "Disconnect <name>" per link. (The Windows palette's "From a list…" is a pop-up menu: it has no flat form here.)
  static func paletteRows(_ t: Tile, _ meta: DeckMeta, _ c: DeckWindowController?) -> [(title: String, hint: String, run: () -> Void)] {
    guard let c = c, eligible(t) else { return [] }
    let id = t.id
    var out: [(title: String, hint: String, run: () -> Void)] = []
    let cands = candidates(t, meta)
    for o in cands {
      let oid = o.id
      out.append(("Connect with " + linkName(o), hint, { [weak c] in if let c = c { askWhatFor(c, from: id, other: oid) } }))
    }
    if !cands.isEmpty { out.append(("Connect with\u{2026} (click a tile)", "the tiles it can connect with light up: click one", { [weak c] in if let c = c { pickStart(c, id) } })) }
    for l in linkRows(t, meta) {
      let lid = l.id
      out.append(("Disconnect " + l.name, "link \(l.id), \(l.how)", { [weak c] in c?.conn.call("disconnectLink", [lid]) { [weak c] in c?.report($0) } }))
    }
    return out
  }

  // ------------------------------------------------------------------------------------------------ the driver
  /// zones: `link-mark <tile id>` (label = the mark's text, arg = its tooltip), `pick-ok` / `pick-dim <tile id>` while picking
  /// (the tile's own rectangle), `connect-what <from>` (arg = the other id) while "what for?" is open
  static func testZones(_ c: DeckWindowController) -> [TestZone] {
    var z: [TestZone] = []
    let list = c.sidebar.list
    let visible = list.visibleRect
    let p = peek(c)
    for (id, _, r) in list.testRows where r.intersects(visible) {
      if let p = p { z.append(TestZone(p.ok.contains(id) ? "pick-ok" : "pick-dim", id, frame: list.testFrame(r.intersection(visible)))) }
      guard let t = c.meta.tile(id), let mark = TileFacePieces.linkText(t) else { continue }
      for h in TileHits.hits(list, id) where h.part == "link" { z.append(TestZone("link-mark", id, label: mark, arg: h.tip, frame: list.testFrame(h.rect))) }
    }
    if let s = sheets[ObjectIdentifier(c)] { z.append(TestZone("connect-what", s.from, label: "What for?", arg: s.other)) }
    return z
  }

  /// `m15pick <tile id | sel>` starts picking from a tile (what the menu row does); `m15what [text]` answers "what for?" with the text
  /// (Connect); `m15cancel` cancels it; `m15end` ends picking (what Esc does, without a key)
  static func testStep(_ cmd: String, _ rest: String, _ args: [String], _ win: DeckWindowController) -> Bool? {
    guard cmd.hasPrefix("m15") else { return nil }
    switch cmd {
    case "m15pick":
      let id = (args.first == "sel" ? win.testSelected : args.first) ?? ""
      guard win.testMeta.tile(id) != nil else { TestDriver.log("NO TILE: m15pick \(id)"); return false }
      pickStart(win, id)
      return true
    case "m15what", "m15cancel":
      guard let s = sheets[ObjectIdentifier(win)] else { TestDriver.log("NO SHEET: \(cmd) (\"what for?\" is not open)"); return false }
      s.field.stringValue = cmd == "m15what" ? rest : ""
      // VERIFY: endSheet with a return code runs beginSheetModal's completion handler with it, on a window that is not key
      win.window.endSheet(s.alert.window, returnCode: cmd == "m15what" ? .alertFirstButtonReturn : .alertSecondButtonReturn)
      return true
    case "m15end":
      pickEnd(win)
      return true
    default:
      TestDriver.log("UNKNOWN STEP: \(cmd)")
      return false
    }
  }

  /// `dump m15`: the mode, the sheet, and per tile what the menu would offer
  static func testDump(_ what: String, _ win: DeckWindowController) -> [String]? {
    guard what.trimmingCharacters(in: .whitespaces) == "m15" else { return nil }
    var out: [String] = []
    if let p = peek(win) { out.append("m15 pick=on from=\(p.from) lit=\(p.ok.sorted().joined(separator: ",")) hint='\(p.hint)'") }
    else { out.append("m15 pick=off") }
    if let s = sheets[ObjectIdentifier(win)] { out.append("m15 sheet=open from=\(s.from) other=\(s.other)") } else { out.append("m15 sheet=none") }
    for t in win.testMeta.ordered {
      let cs = candidates(t, win.testMeta).map { $0.id }.joined(separator: ",")
      out.append("m15 tile \(t.id) linkKind=\(linkKind(t) ? 1 : 0) links=\(t.list("links").count) candidates=\(cs.isEmpty ? "-" : cs)")
    }
    return out
  }
}

/// the panes of the tiles that can be picked, lit like their tiles (css .term.pick-ok; app.cpp paintPaneFrame: a 2 px green frame).
/// Never takes the mouse. Lives in the terminal area while the mode lasts.
final class ConnectPickOverlay: NSView {
  weak var controller: DeckWindowController?
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func draw(_ dirtyRect: NSRect) {
    guard let c = controller, let p = Connect.peek(c) else { return }
    Connect.green.setStroke()
    for id in c.testVisibleIds where p.ok.contains(id) {
      let r = c.testFrame(of: id)
      if r.isEmpty { continue }
      let path = NSBezierPath(rect: r.insetBy(dx: 2, dy: 2)); path.lineWidth = 2; path.stroke()   // VERIFY: testFrame(of:) is in the area's flipped coordinates
    }
  }
}
