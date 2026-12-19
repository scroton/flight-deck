// mac/Sources/ClaudeDeck/Driver.swift — who DRIVES a session's size (audit package M14): the driver button's three / four
// states and its tooltips, the click that claims the size for this screen (setDriver), the words under auto on a tile
// ("on your phone" …), and the re-send of this window's sizes when it BECOMES the driver. The clock in the tool row is in
// RestartStrip.swift (it shares the sidebar hooks).
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain). VERIFY marks what to check on the first build.
// Windows counterpart: windows/src/app.cpp driverPush (1285), toolAction "drive-btn" (5462), sizedElsewhere (1514),
// windows/src/sidebar.cpp tools() (the words and looks, 1918-1990) and the tile's status words (1174);
// windows/src/ui.hpp newDriverWords / driverMode / remoteDeskName.
// JS mirrored: renderer/js/80-sidebar.js driverMode / driveName / driveTitle / paintDrive, 70-meta.js reassertDriven,
// 30-tiles.js (the words under auto).
//
// The two sets of words (core/PROTOCOL.md "Who drives the size"): an OLD deck has meta.settings.driver auto | phone | desk and the
// button cycles them; a NEW one (the claim) has auto | office | phone | remote, every tile carries `sizeBy`, and the button is
// this screen's claim: one click claims, a click on the own claim releases to auto. The deck says which it speaks (the
// meta itself: RemoteDesk.newDriverWords). A LOCAL deck speaks the claim only with DBOptions.driver_claim on (M18); until then
// every meta is "old" and the button is the old three-state cycle, as the Windows shell does.
import AppKit
import DeckCoreBridge

enum Driver {
  /// Called once from Registries.bootstrap() (// M14): the button's place in the tool row (before Settings, after the
  /// Send button, as the Windows row: …, drive, restart, settings) and the words under auto on a tile.
  static func register() {
    SidebarTools.insert(SidebarTool(id: "drive", label: "\u{21C5}", tooltip: "", zoneKind: "tool", zoneId: "drive-btn", zoneLabel: "Who drives the size") { d, _ in
      if let c = d as? DeckWindowController { click(c) }
    }, before: "settings")
    // 30-tiles.js: under auto, WHICH screen sizes this session is per-session news, said on the tile's second line
    TileFace.insert(TilePiece("drive-words") { c in
      let w = tileWords(c.tile, c.meta)
      guard !w.isEmpty else { return 0 }
      drawWords(w, c)
      return 0
    }, after: "line2")
  }

  // ------------------------------------------------------------------ the words
  /// 80-sidebar.js DRIVE_ME: the kind of screen this window is. `remote` = a desk showing another machine's deck.
  static func me(_ c: DeckWindowController) -> String { c.conn.isLocal ? "office" : "remote" }
  /// 80-sidebar.js driverMode: 'desk' (the word before the claim) reads as 'office'
  static func mode(_ v: String) -> String { v == "desk" ? "office" : (["auto", "office", "phone", "remote"].contains(v) ? v : "auto") }
  /// the setting as the button reads it: the claim's four words with a deck that speaks them, else the raw old word
  static func current(_ meta: DeckMeta) -> String {
    let d = meta.settings.str("driver").isEmpty ? "auto" : meta.settings.str("driver")
    return RemoteDesk.newDriverWords(meta) ? mode(d) : d
  }
  /// 80-sidebar.js driveName
  static func name(_ kind: String, me: String, meta: DeckMeta) -> String {
    if kind == "office" { return me == "office" ? "this PC (the office deck)" : "the office deck" }
    if kind == "phone" { return "the phone" }
    let n = meta.dict("remoteDesk").str("name")
    return (me == "remote" ? "this remote desk" : "the remote desk") + (n.isEmpty ? "" : " (\(n))")
  }
  /// the button's tooltip (80-sidebar.js driveTitle; the old words: sidebar.cpp's three sentences). "this PC" is said on a Mac too: the
  /// words are the deck's own and a test reads them; PARITY: a Mac-specific wording is the user's call.
  static func tip(_ meta: DeckMeta, me: String) -> String {
    let m = current(meta)
    if !RemoteDesk.newDriverWords(meta) {
      return m == "phone" ? "Phone: the phone drives every size; this window mirrors. Click for desk."
        : m == "desk" ? "Desk: the phone only views; this is always the desktop view. Click for auto."
        : "Auto: the phone drives the tile it is attached to; this window mirrors that one. Click for phone."
    }
    if m == "auto" { return "Auto: a phone attached to a session drives its size, else a remote desk showing it, else \(name("office", me: me, meta: meta)). Click to drive from here." }
    let what = m == "phone" ? " Every other screen shows its size, and typing at the office deck is off."
      : m == "remote" ? " That is for the sessions it shows: there the office deck shows its size and cannot type. The office deck sizes the rest."
      : " The phone and a remote desk show its size."
    return "Sizes follow: \(name(m, me: me, meta: meta)).\(what) " + (m == me ? "Click to let whoever is looking drive (auto)." : "Click to drive from here.")
  }
  /// the button's look: "mine" (green: this screen has it) | "other" (faint) | "auto" (plain); the old words: "on" (phone) | "off" (desk) | "plain"
  static func look(_ meta: DeckMeta, me: String) -> String {
    let m = current(meta)
    if RemoteDesk.newDriverWords(meta) { return m == me ? "mine" : m == "auto" ? "auto" : "other" }
    return m == "phone" ? "on" : m == "desk" ? "off" : "plain"
  }
  /// the glyph that says WHO drives (sidebar.cpp: drive-office / drive-remote / drive-auto / drive-btn = the phone)
  static func glyph(_ meta: DeckMeta) -> String {
    switch current(meta) { case "office", "desk": return "\u{25A3}"; case "remote": return "\u{21C6}"; case "phone": return "\u{260E}"; default: return "\u{21C5}" }
  }
  /// 30-tiles.js: the words a tile wears under auto when another screen sizes it ("" = none). Old deck: "on your phone".
  static func tileWords(_ t: Tile, _ meta: DeckMeta) -> String {
    guard t.mirror != nil else { return "" }
    if RemoteDesk.newDriverWords(meta) {
      guard mode(meta.settings.str("driver")) == "auto" else { return "" }          // under a claim the button says it for every session
      let by = t.str("sizeBy")
      return by == "remote" ? "on the remote desk" : by == "office" ? "sized by the office deck" : "on your phone"
    }
    return "on your phone"
  }
  /// drawn right after line 2's own text (the account, the pause / asleep words) with the same " · " the Windows tile uses; skipped
  /// when it would not fit (the tooltip of the tile is M06's)
  private static func drawWords(_ w: String, _ c: TileFaceContext) {
    let t = c.tile
    var left = t.isShell ? "terminal" : (c.meta.account(t.account)?.label ?? t.account)       // the same pieces as BuiltinFace.line2
    let pw = Pause.words(t); if !pw.isEmpty { left += " · " + pw }
    if t.asleep { left += " · asleep" } else if t.exited { left += " · exited" } else if t.waiting { left += " · waiting" }
    if let win = t.inWindow, win != c.list.windowIndex { left += " · in window \(win + 1)" }
    let attrs: [NSAttributedString.Key: Any] = [.font: Theme.subFont, .foregroundColor: Theme.fgDim.withAlphaComponent(c.dim)]
    let x = c.inner.minX + NSAttributedString(string: left, attributes: attrs).size().width
    let s = NSAttributedString(string: " · " + w, attributes: attrs)
    guard x + s.size().width <= c.inner.maxX else { return }
    s.draw(at: CGPoint(x: x, y: c.y - 13))                    // line 2 was drawn at (y - 12) - 1: the cursor has moved past it
  }

  // ------------------------------------------------------------------ the click
  /// 5462: ONE click claims the size for this screen (a claim) or releases it to auto; an old deck cycles auto → phone → desk
  static func click(_ c: DeckWindowController) {
    let m = current(c.meta)
    let next = RemoteDesk.newDriverWords(c.meta) ? (m == me(c) ? "auto" : me(c)) : (m == "auto" ? "phone" : m == "phone" ? "desk" : "auto")
    c.conn.call("setDriver", [next]) { [weak c] r in c?.callDone(r) }   // the deck's next meta carries the new word (Windows also patches its copy at once)
  }

  // ------------------------------------------------------------------ becoming the driver
  // core/PROTOCOL.md "A client that becomes the driver must say its size"; 70-meta.js applyMeta / reassertDriven. Only with a deck
  // that speaks the claim's words. (a) a tile whose `mirror` went from set to null is one this screen now drives: its size is said
  // even if the pane did not change (the controller only sends a size that differs from the last one IT sent, and the pty is
  // still at the other screen's size); (b) a shown tile the deck says THIS kind of screen sizes (`sizeBy` = me, no mirror) whose
  // `ptySize` is not what the pane draws is told again, at most once per tile every 2.5 s.
  private struct State { var mirrored = Set<String>(); var reassertAt: [String: Date] = [:] }
  private static var states: [ObjectIdentifier: State] = [:]
  /// the sizes this module said, for the driver's `dump m14` (id -> "COLSxROWS why")
  static var said: [String: String] = [:]

  /// Called after every meta (RestartStrip.sync, from SidebarView.update: relayout has already fitted the panes).
  static func push(_ c: DeckWindowController) {
    let key = ObjectIdentifier(c)
    var s = states[key] ?? State()
    let now = Set(c.meta.tiles.filter { $0.mirror != nil }.map { $0.id })
    let taken = s.mirrored.subtracting(now)
    s.mirrored = now
    defer { states[key] = s }
    guard RemoteDesk.newDriverWords(c.meta), !c.window.isMiniaturized, c.window.isVisible else { return }       // hidden: this screen shows nothing, so it drives nothing
    // LOCAL: with several windows showing one session, the focused one sizes it (70-meta.js `oneWindow() || document.hasFocus()`)
    if c.conn.isLocal, !(NSApp.windows.filter { $0.isVisible && $0.canBecomeMain }.count <= 1 || c.window.isKeyWindow) { return }   // VERIFY: canBecomeMain tells deck windows from panels
    let shown = Set(c.testVisibleIds)
    func say(_ id: String, _ why: String) {
      guard let p = c.panes[id], p.cols > 1, p.rows > 1 else { return }
      s.reassertAt[id] = Date()
      said[id] = "\(p.cols)x\(p.rows) \(why)"
      c.conn.resize(id, cols: p.cols, rows: p.rows)
    }
    for id in taken where shown.contains(id) && c.meta.tile(id) != nil { say(id, "became the driver") }
    for id in shown {
      guard let t = c.meta.tile(id), !now.contains(id), t.str("sizeBy") == me(c) else { continue }
      let ps = t.dict("ptySize"), pane = c.panes[id]
      guard !ps.isEmpty, let p = pane, ps.int("cols") != p.cols || ps.int("rows") != p.rows else { continue }
      if let at = s.reassertAt[id], Date().timeIntervalSince(at) < 2.5 { continue }
      say(id, "reassert: the pty is \(ps.int("cols") ?? 0)x\(ps.int("rows") ?? 0)")
      if !c.conn.isLocal {        // what was drawn at the other size goes once it is back at ours (queueQuietRedraw 900 ms)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak c] in if let p = c?.panes[id] { c?.conn.fire("nudge", [id, p.cols, p.rows]) } }
      }
    }
  }

  /// REMOTE only (sizedElsewhere, app.cpp:1514): the deck says ANOTHER kind of screen sizes this tile (`sizeBy` is set and not this
  /// desk's word) and gave its `ptySize` although no `mirror` came: draw at the pty's size and send none. Wired 2026-12-19 in
  /// DeckWindowController.relayout and redraw, BEHIND A SETTING of this Mac (Settings > Layout, UserDefaults
  /// `sizeFollowsDriver`, off unless ticked: 2026-12-19, "adding Alex's changes behind a setting"; it has not been seen
  /// on a Mac yet). Off = as before: only a `mirror` makes a pane follow another screen's size.
  static let followKey = "sizeFollowsDriver"
  static let followText = "A remote desk: draw a session at the size of the screen that drives it"
  static let followTip = "When the deck says another screen (the office, a phone) sizes a session, this desk draws it at that size and sends no size of its own. Off: only a session the deck marks as mirrored follows another screen. This Mac's own; takes effect at once."
  static var followsDriver: Bool { UserDefaults.standard.bool(forKey: followKey) }
  static func sizedElsewhere(_ c: DeckWindowController, _ t: Tile) -> (cols: Int, rows: Int)? {
    if c.conn.isLocal || !followsDriver { return nil }
    let by = t.str("sizeBy")
    guard !by.isEmpty, by != me(c) else { return nil }
    let ps = t.dict("ptySize")
    guard let cols = ps.int("cols"), let rows = ps.int("rows"), cols > 1, rows > 1 else { return nil }
    return (cols, rows)
  }
}
