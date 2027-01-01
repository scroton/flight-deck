// mac/Sources/ClaudeDeck/TileStrip.swift — the selected tile's action strip, its confirm row, the pin button, the
// messages / bars toggles, the browser right-click menu, the tile menu from the keyboard, a refused call said in the
// pane in red, and "New … session in a new window" (audit package M05).
// Windows: windows/src/sidebar.cpp tbShows / tbWords / iconOr / actionButtons / actions / drawIcon / btnW / rowW (:871-1015),
// windows/src/app.cpp tileAction / confirmYes / confirmNo / closeTile / openBrowserMenu / refused / report (:4128, :4204-4232, :4770).
// Electron (the specification): renderer/js/30-tiles.js renderActions / fitButtons / browserMenu / TILE_ICONS, 80-sidebar.js
// setMsgsHidden / setBarsHidden, 40-new-tile.js newSessionInNewWindow.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain). The strip is its OWN TileFace piece ("strip", last but one) and
// the pin button another ("pin-button", last): no existing piece was changed. The tile's HEIGHT gets the strip through
// TileListView.height (SidebarView.swift), as 30-tiles.js's .t-actions is a row of the tile.
import AppKit

enum TileStrip {
  // ---------------------------------------------------------------------------------------------- state
  /// a question the strip is asking: kind move | refresh | close; `browser` -1 = the account's own, 0 = off, 1 = on (state.confirm)
  struct Confirm { var kind: String; var account = ""; var browser = -1; var remote = -1 }   // remote: 1 with, 0 without remote control (2026-12-17)
  /// tile id -> its open question. Shared by every window of the deck (a tile is one tile everywhere); pruned when it goes
  static var confirms: [String: Confirm] = [:]

  /// one button of the row (sidebar.cpp `Btn`)
  struct Btn { var label: String; var kind: String; var arg: String; var tip: String; var danger = false; var icon = "" }
  struct Plan {
    var buttons: [Btn] = []
    var question = ""
    var confirming = false
    var size: CGFloat = 11, pad: CGFloat = 3
    var questionHeight: CGFloat = 0
    var height: CGFloat { 17 + (confirming ? 2 + questionHeight : 0) }       // .btn-row 17, then the .confirm-text under it
  }

  // messages / bars toggles (80-sidebar.js setMsgsHidden / setBarsHidden; remembered, as localStorage 'deck.hidemsgs' / 'deck.hidebars').
  // A driven run keeps them in memory only: nothing a test does is written to the user's defaults.
  private static var msgsOverride: Bool?, barsOverride: Bool?
  static var hideMsgs: Bool {
    get { msgsOverride ?? (!TestHooks.active && UserDefaults.standard.bool(forKey: "deck.hidemsgs")) }
    set { msgsOverride = newValue; if !TestHooks.active { UserDefaults.standard.set(newValue, forKey: "deck.hidemsgs") } }
  }
  static var hideBars: Bool {
    get { barsOverride ?? (!TestHooks.active && UserDefaults.standard.bool(forKey: "deck.hidebars")) }
    set { barsOverride = newValue; if !TestHooks.active { UserDefaults.standard.set(newValue, forKey: "deck.hidebars") } }
  }
  /// TileFace.draw skips these pieces (by name prefix: M06 may split "bars" into several) while their toggle is off
  static func hides(piece name: String) -> Bool {
    (hideBars && name.hasPrefix("bars")) || (hideMsgs && name.hasPrefix("message"))
  }

  // ---------------------------------------------------------------------------------------------- registration
  static func register() {
    TileFace.append(TilePiece("strip", drawStrip))
    TileFace.append(TilePiece("pin-button", drawPin))
    TileMenu.register("move", in: .move, moveRows)
    WindowKeys.register("tile-menu-key", after: "chord", menuKey)
    SidebarTools.insert(SidebarTool(id: "msgs", label: "\u{2709}", tooltip: "Show / hide recent messages",
                                    zoneKind: "tool", zoneId: "msgs-btn", zoneLabel: "Show / hide recent messages") { d, b in toggle(msgs: true, d, b) }, before: "palette")
    SidebarTools.insert(SidebarTool(id: "bars", label: "\u{25A4}", tooltip: "Show / hide usage bars",
                                    zoneKind: "tool", zoneId: "bars-btn", zoneLabel: "Show / hide usage bars") { d, b in toggle(msgs: false, d, b) }, before: "palette")
  }

  private static func toggle(msgs: Bool, _ d: SidebarDelegate?, _ b: NSButton) {
    if msgs { hideMsgs.toggle() } else { hideBars.toggle() }
    b.alphaValue = (msgs ? hideMsgs : hideBars) ? 0.45 : 1                  // .icon-btn.off
    for w in NSApp.windows { (w.delegate as? DeckWindowController)?.sidebar.list.relayout() }   // every window's tiles change height
    if TestHooks.active { TestHooks.note("toggle \(msgs ? "msgs" : "bars") hidden=\(msgs ? hideMsgs : hideBars)") }
  }

  // ---------------------------------------------------------------------------------------------- settings -> tile buttons
  /// Settings -> Tiles -> Tile buttons (lib/tilebuttons.js; core/deck/rules.cpp cleanTileButtons). A deck that predates the setting
  /// sends none: the strip as it was then (sleep on, special off).
  static func shows(_ id: String, _ meta: DeckMeta) -> Bool {
    guard let tb = meta.settings["tileButtons"] as? JSONObject else { return id != "special" }
    return (tb[id] as? JSONObject)?.bool("on") ?? false
  }
  static func words(_ id: String, _ own: String, _ meta: DeckMeta) -> String {
    let l = ((meta.settings["tileButtons"] as? JSONObject)?[id] as? JSONObject)?.str("label") ?? ""
    return l.isEmpty ? own : l
  }
  /// an icon button (sleep, close) unless the user gave it words of its own (30-tiles.js iconOr): then the words, the same tooltip
  private static func iconOr(_ id: String, _ kind: String, _ arg: String, _ tip: String, _ meta: DeckMeta) -> Btn {
    let w = words(id, "", meta)
    return w.isEmpty ? Btn(label: "", kind: kind, arg: arg, tip: tip, icon: id) : Btn(label: w, kind: kind, arg: arg, tip: tip)
  }
  static func acctLabel(_ id: String, _ meta: DeckMeta) -> String { let l = meta.account(id)?.label ?? ""; return l.isEmpty ? id : l }
  /// a Gemini account's label (sidebar.cpp agyAccountLabel; meta agyAccounts). "" / "default" = the install the deck found
  static func agyAccountLabel(_ id: String, _ meta: DeckMeta) -> String {
    let want = id.isEmpty ? "default" : id
    for a in meta.list("agyAccounts") { if let o = a as? JSONObject, o.str("id") == want, !o.str("label").isEmpty { return o.str("label") } }
    if !id.isEmpty && id != "default" { return id }
    return meta.str("agyLabel").isEmpty ? "gm" : meta.str("agyLabel")
  }

  /// sidebar.cpp actionButtons, case for case
  static func actionButtons(_ t: Tile, _ meta: DeckMeta) -> [Btn] {
    var out: [Btn] = []
    let exited = t.exited, asleep = t.status == "asleep"
    func add(_ id: String, _ own: String, _ kind: String, _ arg: String, _ tip: String) {
      if shows(id, meta) { out.append(Btn(label: words(id, own, meta), kind: kind, arg: arg, tip: tip)) }
    }
    // a web tile (a page this computer's settings name; sidebar.cpp): reload, browser, close. It closes without a question.
    if t.kind == "web" {
      let name = OwnTiles.name(t, meta)
      add("reload", "reload", "tile-action", "reload", "Load \(name) again")
      if !t.str("webUrl").isEmpty { add("browser", "browser", "tile-action", "browser", "Open \(name) in your browser") }
      if shows("close", meta) { out.append(iconOr("close", "tile-close", "", "Remove the tile. Your sign-in is kept.", meta)) }
      return out
    }
    if t.kind == "cloud" {
      if !t.str("cloudId").isEmpty {
        add("reload", "reload", "tile-action", "reload", "Load the session's page again")
        add("browser", "browser", "tile-action", "browser", "Open the session on claude.ai in your browser")
      } else if exited { add("retry", "retry", "tile-action", "retry", "Run claude --cloud with the same task again") }
      if shows("close", meta) { out.append(iconOr("close", "tile-close", "", !t.str("cloudId").isEmpty ? "Remove the tile. The session keeps running in the cloud; Elsewhere lists it." : exited ? "Remove" : "Stop and remove the tile", meta)) }
      return out
    }
    let special = "Special prompt: next turn, at a time, recurring or on a trigger"
    if t.kind == "claude" {
      // the same-session guard: open in a terminal -> "Bring it here" ends that process and resumes it here
      if exited && t.str("elsewhere") == "terminal" { add("bringHere", "bring it here", "tile-action", "bring-here", "This session runs in another window: end it there and resume it here") }
      if exited { add("resume", "resume", "tile-action", "resume", t.str("elsewhere").isEmpty ? "" : "Look again: resumed here only if nothing else has it open") }
      else if asleep { add("wake", "wake", "tile-action", "wake", "") }
      else if !t.str("sessionId").isEmpty && shows("sleep", meta) { out.append(iconOr("sleep", "tile-action", "sleep", "Sleep", meta)) }
      let hasBrowser = t.raw["browser"] != nil
      let phrase = browserPhrase(t)
      if shows("move", meta) {
        for a in meta.accounts where a.id != t.account {       // "↪ vv" (U+21AA); words of the user's own stand in for the arrow, the label still follows
          out.append(Btn(label: words("move", "\u{21AA}", meta) + " " + a.label, kind: "tile-action", arg: "open:" + a.id,
                         tip: "Move to " + a.label + (hasBrowser ? "\nright-click: move to " + a.label + " " + phrase : "")))
        }
      }
      if !exited && !asleep { add("special", "special", "tile-action", "special", special) }
      if !exited && !asleep { add("refresh", "refresh", "tile-action", "refresh", hasBrowser ? "right-click: refresh " + phrase : !AgentAccounts.refreshChoices(t).isEmpty ? "right-click: refresh with or without remote control" : "") }
    } else {
      if exited && !(t.raw["oneRun"] is JSONObject) { add("restart", "restart", "tile-action", "restart", "") }   // (a page's commands: one press, one run)
      // a Gemini, Codex or Grok tile sleeps as a Claude tile does (release 41, sidebar.cpp :951): wake while asleep; sleep once the
      // deck says its session is on disk to resume (meta sleepable)
      if (t.kind == "agy" || t.kind == "codex" || t.kind == "grok") && !exited {
        if asleep { add("wake", "wake", "tile-action", "wake", "") }
        else if t.bool("sleepable") && shows("sleep", meta) { out.append(iconOr("sleep", "tile-action", "sleep", "Sleep: its process ends, its session is resumed when you open it", meta)) }
      }
      if (t.kind == "agy" || t.kind == "codex" || t.kind == "grok") && !exited { add("special", "special", "tile-action", "special", special) }   // a Codex / Grok tile too (sidebar.cpp :938)
      if t.kind == "agy" && shows("move", meta) {              // a Gemini conversation to another agy install
        let mine = t.str("agyAccount").isEmpty ? "default" : t.str("agyAccount")
        for a in meta.list("agyAccounts").compactMap({ $0 as? JSONObject }) where a.str("id") != mine {
          out.append(Btn(label: words("move", "\u{21AA}", meta) + " " + a.str("label"), kind: "tile-action", arg: "open:" + a.str("id"),
                         tip: "Move this Gemini conversation to " + a.str("label") + " (another agy install)"))
        }
      }
      // a Codex or Grok tile: "↪ <label>" for each other account of its provider (meta codexAccounts / grokAccounts, sidebar.cpp
      // :963): its session is copied there and resumed (refused while it works, open elsewhere, or diverged there)
      if (t.kind == "codex" || t.kind == "grok") && shows("move", meta), let accts = AgentAccounts.list(meta, t.kind) {
        let mine = t.str(t.kind + "Account"), name = t.kind == "codex" ? "Codex" : "Grok"
        for a in accts where a.str("id") != mine {
          out.append(Btn(label: words("move", "\u{21AA}", meta) + " " + a.str("label"), kind: "tile-action", arg: "open:" + a.str("id"),
                         tip: "Move this \(name) session to \(a.str("label")) (its files are copied there)"))
        }
      }
      if !exited && !asleep { add("refresh", "refresh", "tile-action", "refresh", AgentAccounts.refreshChoices(t).isEmpty ? "" : "right-click: refresh with or without remote control") }
    }
    if shows("close", meta) { out.append(iconOr("close", "tile-close", "", exited ? "Remove" : "Close", meta)) }
    return out
  }
  static func browserPhrase(_ t: Tile) -> String { (t.raw["browser"] as? Bool) == true ? "without the browser" : "with the browser" }

  // ---------------------------------------------------------------------------------------------- the row's plan and geometry
  static func tw(_ s: String, _ size: CGFloat) -> CGFloat { ceil(NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size)]).size().width) }
  /// a button's width at this font size and word padding; an icon button: 1em plus a little more padding than words (.t-actions button.icon), + the 1 px borders
  static func btnW(_ b: Btn, _ size: CGFloat, _ pad: CGFloat) -> CGFloat { b.icon.isEmpty ? tw(b.label, size) + 2 * pad + 2 : size + 2 * (size < 9.5 ? 4 : 6) + 2 }
  static func rowW(_ bs: [Btn], _ size: CGFloat, _ pad: CGFloat) -> CGFloat { bs.reduce(0) { $0 + btnW($1, size, pad) } + 4 * CGFloat(max(0, bs.count - 1)) }   // gap 4
  private static let qStyle: NSParagraphStyle = { let p = NSMutableParagraphStyle(); p.minimumLineHeight = 11 * 1.3; p.maximumLineHeight = 11 * 1.3; p.lineBreakMode = .byWordWrapping; return p }()
  private static func qAttr(_ s: String) -> NSAttributedString {
    NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: Theme.fgDim, .paragraphStyle: qStyle])
  }

  /// the question's words and its danger button (sidebar.cpp actions(): the `confirming` branch)
  static func question(_ t: Tile, _ c: Confirm, _ meta: DeckMeta) -> (text: String, yes: String) {
    let bw = (c.browser == 1 ? " with the browser on" : c.browser == 0 ? " with the browser off" : "")
      + (c.remote == 1 ? " with remote control on" : c.remote == 0 ? " with remote control off" : "")   // (2026-12-17)
    if c.kind == "move" && t.kind == "agy" {
      let lab = agyAccountLabel(c.account, meta)
      return ("Move this Gemini conversation to \(lab)? Its agy stops; the conversation is copied to that install and resumed there.", "Move to \(lab)")
    }
    if c.kind == "move" && (t.kind == "codex" || t.kind == "grok") {      // sidebar.cpp :1011 (2026-12-17)
      let lab = AgentAccounts.label(meta, t.kind, c.account)
      return ("Move this \(t.kind == "codex" ? "Codex" : "Grok") session to \(lab)? It stops; its session files are copied to that account (nothing is deleted here) and it resumes there.", "Move to \(lab)")
    }
    if c.kind == "move" { let lab = acctLabel(c.account, meta); return ("Move this session to \(lab)\(bw)? This window closes and reopens there.", "Move to \(lab)") }
    // a program tile has no session to resume: it starts over (sidebar.cpp)
    if c.kind == "refresh" && t.kind == "program" { return ("Start this program again? It is ended first.", "Start again") }
    if c.kind == "close" && t.kind == "program" && !t.exited { return ("Close this tile? The program is ended.", "Close") }
    if c.kind == "refresh" {
      let busy = t.status == "busy" || ((t.kind == "codex" || t.kind == "grok") && AgentTiles.turn(t) == "busy")   // (a Codex tile's turn: codexState; a Grok tile's: grokState)
      return (busy ? "Refresh this session\(bw)? It is busy, so the turn in progress is lost." : "Refresh this session\(bw)? The process restarts and resumes where it was.", "Refresh")
    }
    return (t.exited ? "Remove this tile?" : "Close this session? The process is killed.", t.exited ? "Remove" : "Close")
  }

  /// what the selected tile's row is at this tile width: the buttons (or the question's two), the font that fits them, the height
  static func plan(_ t: Tile, _ list: TileListView, width: CGFloat) -> Plan {
    let meta = list.meta
    confirms = confirms.filter { meta.tile($0.key) != nil }                  // a tile that went takes its question with it
    var p = Plan()
    let cw = width - 2 * (Theme.tilePadX + 1)
    if t.kind != "cloud", let c = confirms[t.id] {                           // a cloud tile asks nothing
      let q = question(t, c, meta)
      p.confirming = true; p.question = q.text
      p.buttons = [Btn(label: q.yes, kind: "confirm-yes", arg: "", tip: "", danger: true), Btn(label: "Cancel", kind: "confirm-no", arg: "", tip: "")]
      p.questionHeight = ceil(qAttr(q.text).boundingRect(with: CGSize(width: max(40, cw), height: 600), options: [.usesLineFragmentOrigin]).height)
      return p
    }
    p.buttons = actionButtons(t, meta)
    // .btn-row: one line, gap 4, clipped; fitButtons() shrinks the font (11 -> 7.5 px) until the plain row fits
    var guardN = 0
    while guardN < 20 && rowW(p.buttons, p.size, p.pad) > cw + 0.5 && p.size > 7.5 { p.size -= 0.5; p.pad = p.size < 9.5 ? 2 : 3; guardN += 1 }
    return p
  }
  /// the height the strip adds to the selected tile: 1 px + 1 px margin above the row, then the row (and question)
  static func blockHeight(_ t: Tile, _ list: TileListView, width: CGFloat) -> CGFloat {
    list.selected == t.id ? 2 + plan(t, list, width: width).height : 0
  }

  struct Placed { let btn: Btn; let rect: CGRect }
  /// the buttons in the tile's rectangle `r` (list coordinates, y down); the row is anchored to the tile's bottom, as the held rows are
  static func placed(_ t: Tile, _ list: TileListView, _ r: CGRect) -> (plan: Plan, row: [Placed], top: CGFloat, cx: CGFloat, cw: CGFloat)? {
    guard list.selected == t.id else { return nil }
    let p = plan(t, list, width: r.width)
    let cx = r.minX + Theme.tilePadX + 1, cw = r.width - 2 * (Theme.tilePadX + 1)
    let top = r.maxY - (Theme.tilePadY + 1) - p.height
    var bx = cx, row: [Placed] = []
    for b in p.buttons {
      let bw = btnW(b, p.size, p.pad)
      if bx < cx + cw { row.append(Placed(btn: b, rect: CGRect(x: bx, y: top, width: min(bw, cx + cw - bx), height: 17))) }
      bx += bw + 4
    }
    return (p, row, top, cx, cw)
  }

  // ---------------------------------------------------------------------------------------------- drawing
  static func drawStrip(_ c: TileFaceContext) -> CGFloat {
    guard let g = placed(c.tile, c.list, c.rect) else { return 0 }
    var bx = g.cx
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect: CGRect(x: g.cx, y: g.top, width: g.cw, height: 17)).addClip()
    for b in g.plan.buttons {
      let bw = btnW(b, g.plan.size, g.plan.pad), r = CGRect(x: bx, y: g.top, width: bw, height: 17)
      Theme.btn.setFill(); r.fill()
      (b.danger ? Theme.danger : Theme.rgb(0x4e4e4e)).setStroke(); NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)).stroke()
      if !b.icon.isEmpty {
        drawIcon(b.icon, in: CGRect(x: r.minX + (r.width - g.plan.size) / 2, y: r.minY + (r.height - g.plan.size) / 2, width: g.plan.size, height: g.plan.size), color: Theme.fg, bg: Theme.btn)
      } else {
        let s = NSAttributedString(string: b.label, attributes: [.font: NSFont.systemFont(ofSize: g.plan.size), .foregroundColor: b.danger ? Theme.rgb(0xf2b3b3) : Theme.fg])
        let sz = s.size(); s.draw(at: CGPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2))
      }
      bx += bw + 4
    }
    NSGraphicsContext.restoreGraphicsState()
    if g.plan.confirming {                                                   // .confirm-text, 2 px under the row
      qAttr(g.plan.question).draw(with: CGRect(x: g.cx, y: g.top + 17 + 2, width: g.cw, height: g.plan.questionHeight), options: [.usesLineFragmentOrigin])
    }
    return 0
  }

  /// the 24-unit TILE_ICONS shapes: sleep = a crescent (a disc, a disc of the button's colour over it) with a "z" in its hollow; close = an X
  private static func drawIcon(_ icon: String, in box: CGRect, color: NSColor, bg: NSColor) {
    let k = box.width / 24
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: box.minX + x * k, y: box.minY + y * k) }
    let path = NSBezierPath(); path.lineCapStyle = .round; path.lineJoinStyle = .round
    if icon == "sleep" {
      color.setFill(); NSBezierPath(ovalIn: CGRect(x: pt(3, 3).x, y: pt(3, 3).y, width: 18 * k, height: 18 * k)).fill()
      bg.setFill(); NSBezierPath(ovalIn: CGRect(x: pt(9.85, 0.15).x, y: pt(9.85, 0.15).y, width: 14 * k, height: 14 * k)).fill()
      path.move(to: pt(14.5, 2)); path.line(to: pt(21.5, 2)); path.line(to: pt(14.5, 9)); path.line(to: pt(21.5, 9))
      path.lineWidth = max(1, 2.2 * k)
    } else {
      path.move(to: pt(5.5, 5.5)); path.line(to: pt(18.5, 18.5)); path.move(to: pt(18.5, 5.5)); path.line(to: pt(5.5, 18.5))
      path.lineWidth = max(1.2, 2.6 * k)
    }
    color.setStroke(); path.stroke()
  }

  // ---- the pin (30-tiles.js .t-pin, PIN_SVG, viewBox 16): drawn inside the tile's top-left corner (the Windows one hangs half
  // outside; this list view is clipped at its edge). Pinned: always; unpinned: while the pointer is over the tile.
  static let pinBox: CGFloat = 10, pinHit: CGFloat = 10      // the click area is the drawn box: a click near a corner must still select
  static func pinRect(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: r.minY, width: pinBox, height: pinBox) }
  static func drawPin(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile
    guard t.pinned || c.list.hover == t.id else { return 0 }
    let box = pinRect(c.rect)
    (t.pinned ? Theme.rgb(0x3a3a3a) : Theme.rgb(0x1f1f1f)).setFill(); box.fill()
    let s = (box.width - 3) / 16, o = CGPoint(x: box.minX + 1.5, y: box.minY + 1.5)
    func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x * s, y: o.y + y * s) }
    let p = NSBezierPath()                                                    // kPinPath: M9.5 1.5 14.5 6.5 12 7 l-2.2 2.2 .7 4.3 L9 15 l-3-3 -4 4 -1-1 4-4 -3-3 1.5-1.5 4.3.7 L10 5 z
    p.move(to: P(9.5, 1.5)); p.line(to: P(14.5, 6.5)); p.line(to: P(12, 7)); p.line(to: P(9.8, 9.2)); p.line(to: P(10.5, 13.5)); p.line(to: P(9, 15))
    p.line(to: P(6, 12)); p.line(to: P(2, 16)); p.line(to: P(1, 15)); p.line(to: P(5, 11)); p.line(to: P(2, 8)); p.line(to: P(3.5, 6.5)); p.line(to: P(7.8, 7.2)); p.line(to: P(10, 5)); p.close()
    (t.pinned ? Theme.rgb(0xf0f0f0) : Theme.rgb(0x8a8a8a)).setFill(); p.fill()
    return 0
  }

  // ---------------------------------------------------------------------------------------------- the mouse
  /// a left press inside tile `t`'s rectangle: true = taken (the pin or a strip button; the tile is not selected by it)
  static func press(_ t: Tile, _ r: CGRect, at p: CGPoint, in list: TileListView) -> Bool {
    guard let c = list.delegate as? DeckWindowController else { return false }
    if CGRect(x: r.minX, y: r.minY, width: pinHit, height: pinHit).contains(p) {          // (always live, as the Windows zone is)
      call(c, t.id, "pin", [t.id, !t.pinned]); return true
    }
    guard let g = placed(t, list, r), let hit = g.row.first(where: { $0.rect.contains(p) }) else { return false }
    switch hit.btn.kind {
    case "confirm-yes": confirmYes(c, t, list)
    case "confirm-no": confirms[t.id] = nil; list.relayout()
    case "tile-close": closeTile(c, t, list)
    default: action(c, t, hit.btn.arg, list)
    }
    return true
  }
  /// a right press on `open …` / `refresh` (30-tiles.js browserMenu): the same action with Claude in Chrome switched on, or off when it is on
  static func rightPress(_ t: Tile, _ r: CGRect, at p: CGPoint, event: NSEvent, in list: TileListView) -> Bool {
    // right-click `refresh` on a tile whose remote control can be chosen (app.cpp openBrowserMenu, 2026-12-17): the refresh with /
    // without it; a Claude tile with the browser gets its browser row first
    let rcs = AgentAccounts.refreshChoices(t)
    if !rcs.isEmpty, let c = list.delegate as? DeckWindowController, let g = placed(t, list, r), !g.plan.confirming,
       let hit = g.row.first(where: { $0.rect.contains(p) }), hit.btn.kind == "tile-action", hit.btn.arg == "refresh" {
      let id = t.id
      let menu = NSMenu(); menu.autoenablesItems = false
      func add(_ title: String, _ run: @escaping () -> Void) {
        let item = NSMenuItem(title: title, action: #selector(TileMenuRunner.fire(_:)), keyEquivalent: "")
        item.target = TileMenuRunner.shared; item.representedObject = TileMenuAction(run); menu.addItem(item)
      }
      if t.kind == "claude" && t.raw["browser"] != nil {
        let next = (t.raw["browser"] as? Bool) == true ? 0 : 1
        add("Refresh " + browserPhrase(t)) { [weak c, weak list] in
          guard let c = c, let list = list, let now = c.meta.tile(id) else { return }
          if now.fresh { call(c, id, "refreshTile", [id, ["browser": next == 1]]) } else { confirms[id] = Confirm(kind: "refresh", browser: next); list.relayout() }
        }
      }
      for rc in rcs { let on = rc.on ? 1 : 0; add("Refresh " + rc.words) { [weak list] in confirms[id] = Confirm(kind: "refresh", remote: on); list?.relayout() } }
      TestHooks.pop(menu, with: event, for: list)
      return true
    }
    guard t.kind == "claude", t.raw["browser"] != nil, let c = list.delegate as? DeckWindowController,
          let g = placed(t, list, r), !g.plan.confirming, let hit = g.row.first(where: { $0.rect.contains(p) }), hit.btn.kind == "tile-action" else { return false }
    let next = (t.raw["browser"] as? Bool) == true ? 0 : 1
    let phrase = browserPhrase(t), id = t.id
    var row: TileMenuRow?
    if hit.btn.arg == "refresh" {
      row = TileMenuRow("Refresh " + phrase) { [weak c, weak list] in
        guard let c = c, let list = list, let now = c.meta.tile(id) else { return }
        if now.fresh { call(c, id, "refreshTile", [id, ["browser": next == 1]]) } else { confirms[id] = Confirm(kind: "refresh", browser: next); list.relayout() }
      }
    } else if hit.btn.arg.hasPrefix("open:") {
      let acct = String(hit.btn.arg.dropFirst(5))
      row = TileMenuRow("Open " + acctLabel(acct, c.meta) + " " + phrase) { [weak list] in confirms[id] = Confirm(kind: "move", account: acct, browser: next); list?.relayout() }
    }
    guard let mrow = row else { return false }
    let menu = NSMenu(); menu.autoenablesItems = false
    let item = NSMenuItem(title: mrow.title, action: #selector(TileMenuRunner.fire(_:)), keyEquivalent: "")
    item.target = TileMenuRunner.shared; item.representedObject = TileMenuAction(mrow.action ?? {})
    menu.addItem(item)
    TestHooks.pop(menu, with: event, for: list)
    return true
  }

  // ---------------------------------------------------------------------------------------------- the actions (app.cpp tileAction)
  /// a deck call whose refusal is said in the pane, in red (app.cpp orSay(id))
  static func call(_ c: DeckWindowController, _ id: String, _ fn: String, _ args: [Any]) {
    c.conn.call(fn, args) { [weak c] r in if let c = c { refused(c, id, r) } }
  }
  static func action(_ c: DeckWindowController, _ t: Tile, _ act: String, _ list: TileListView) {
    let id = t.id
    switch act {
    case "sleep": call(c, id, "sleepTile", [id])
    case "wake": call(c, id, "wakeTile", [id])
    case "resume", "restart", "retry": call(c, id, "restartTile", [id])
    case "bring-here": call(c, id, "bringHere", [id])
    case "refresh":
      if t.fresh { call(c, id, "refreshTile", [id]) } else { confirms[id] = Confirm(kind: "refresh"); list.relayout() }
    case "special": c.openSpecialPrompt(id)
    case "reload": CloudPanes.redrawFromButton(c, id); call(c, id, "refreshTile", [id])   // M17: cloudRedraw(t.id); deck.refreshTile(t.id) (30-tiles.js)
    case "browser":                                                           // 48-cloud.js openCloudOutside: claude.ai links only
      if CloudPanes.browser(c, t) { break }                                   // M17: the same, and a driven run logs `OPEN <url>` instead of opening a browser
      let url = t.str("cloudUrl")
      if url.isEmpty { break }
      if url.hasPrefix("https://claude.ai/"), let u = URL(string: url) { NSWorkspace.shared.open(u) } else { c.note("only claude.ai links open from here", seconds: 4) }
    default:
      if act.hasPrefix("open:") { confirms[id] = Confirm(kind: "move", account: String(act.dropFirst(5))); list.relayout() }
    }
  }
  /// the × / the menu's Close: a fresh, exited or cloud tile goes at once; anything else asks first
  static func closeTile(_ c: DeckWindowController, _ t: Tile, _ list: TileListView) {
    if t.fresh || t.exited || t.kind == "cloud" { call(c, t.id, "closeTile", [t.id]); return }
    confirms[t.id] = Confirm(kind: "close"); list.relayout()
  }
  static func confirmYes(_ c: DeckWindowController, _ t: Tile, _ list: TileListView) {
    guard let cf = confirms.removeValue(forKey: t.id) else { return }
    var o: JSONObject = [:]                                                   // app.cpp browserOpts: the browser and remote control choices
    if cf.browser >= 0 { o["browser"] = cf.browser == 1 }
    if cf.remote >= 0 { o["remoteControl"] = cf.remote == 1 }
    let opts: [Any] = o.isEmpty ? [] : [o]
    switch cf.kind {
    case "move": call(c, t.id, "moveTile", [t.id, cf.account] + opts)
    case "refresh": call(c, t.id, "refreshTile", [t.id] + opts)
    case "close": call(c, t.id, "closeTile", [t.id])
    default: break
    }
    list.relayout()
  }

  // ---------------------------------------------------------------------------------------------- a refused call, in the pane
  /// app.cpp refused(id, e): written into that tile's pane (red) when it is on screen, else the selected one's, else a note.
  /// `id` "" = whichever pane is selected. (DeckWindowController.report goes through here.)
  static func refused(_ c: DeckWindowController, _ id: String, _ r: Result<Any?, DeckError>) {
    guard case .failure(let e) = r else { return }
    if TestHooks.active { TestHooks.note("refused \(id.isEmpty ? "-" : id): \(e.message)") }   // (a driven run reads the deck's words in `dump calls`)
    func shown(_ i: String) -> Bool { c.panes[i] != nil && (!c.layout.cells(of: i).isEmpty || (c.layout.isEmpty && c.selected == i)) }
    if !id.isEmpty && shown(id) { say(c, id, e.message); return }
    if let s = c.selected, shown(s) { say(c, s, e.message); return }
    c.note(e.message, seconds: 4)
  }
  /// 30-tiles.js report / app.cpp report: "\r\n" ESC[31m [claude-deck] text ESC[0m "\r\n" into the pane's terminal
  static func say(_ c: DeckWindowController, _ id: String, _ text: String) {
    guard let pane = c.panes[id] else { return }
    let bytes = Array("\r\n\u{1b}[31m[claude-deck] \(text)\u{1b}[0m\r\n".utf8)
    _ = bytes.withUnsafeBufferPointer { b in b.withMemoryRebound(to: CChar.self) { pane.feed($0.baseAddress!, count: b.count) } }
    c.area.paneChanged(id)
    if TestHooks.active { TestHooks.note("pane-note \(id) red \(text)") }
  }

  // ---------------------------------------------------------------------------------------------- tooltips
  /// the strip button's / the pin's tooltip at `p` (list coordinates); nil = not on one
  static func tip(at p: CGPoint, in list: TileListView) -> String? {
    guard let sel = list.selected, let t = list.meta.tile(sel), let r = list.testRows.first(where: { $0.id == sel })?.rect, r.contains(p) else { return nil }
    if CGRect(x: r.minX, y: r.minY, width: pinHit, height: pinHit).contains(p) { return t.pinned ? "Unpin" : "Pin" }
    guard let g = placed(t, list, r), let hit = g.row.first(where: { $0.rect.contains(p) }), !hit.btn.tip.isEmpty else { return nil }
    return hit.btn.tip
  }
  static func tipRects(_ t: Tile, _ r: CGRect, in list: TileListView) -> [CGRect] {
    var out = [CGRect(x: r.minX, y: r.minY, width: pinHit, height: pinHit)]
    if let g = placed(t, list, r) { out += g.row.filter { !$0.btn.tip.isEmpty }.map { $0.rect } }
    return out
  }

  // ---------------------------------------------------------------------------------------------- the tile menu
  /// `.move`: "Open in <account>" for a Claude session (and a live Gemini one) = the strip's own button, asked on the tile
  /// (88-palette.js "this session" rows; app.cpp:2686)
  static func moveRows(_ t: Tile, _ meta: DeckMeta, _ c: DeckWindowController) -> [TileMenuRow] {
    let id = t.id
    var accts: [(id: String, label: String)] = []
    if t.kind == "claude" { accts = meta.accounts.filter { $0.id != t.account }.map { ($0.id, $0.label) } }
    else if t.kind == "agy" && !t.exited {
      let mine = t.str("agyAccount").isEmpty ? "default" : t.str("agyAccount")
      accts = meta.list("agyAccounts").compactMap { $0 as? JSONObject }.filter { $0.str("id") != mine }.map { ($0.str("id"), $0.str("label")) }
    }
    return accts.map { a in
      // VERIFY: trailing closure after `tip:` binds to TileMenuRow's `action` (Registries VERIFY 1)
      TileMenuRow("Open in " + a.label, tip: "confirm on the tile") { [weak c] in
        guard let c = c else { return }
        c.activate(id)                                                        // the question is shown on the selected tile
        confirms[id] = Confirm(kind: "move", account: a.id); c.sidebar.list.relayout()
      }
    }
  }
  /// the menu's Close / Close session… : the strip's own question (the old in-tile row is no longer used)
  static func askClose(_ id: String, _ list: TileListView) {
    guard let t = list.meta.tile(id), let c = list.delegate as? DeckWindowController else { return }
    closeTile(c, t, list)
  }

  // ---- Shift+F10 / the Menu key (app.cpp:4940, openTileMenuByKey): the selected tile's menu under its tile
  static func menuKey(_ k: WindowKeyContext) -> WindowKeyResult {
    let code = k.event.keyCode                                                // 110 = the Menu key, 109 = F10
    let plainMenu = code == 110 && !k.flags.contains(.shift), shiftF10 = code == 109 && k.flags.contains(.shift)
    guard plainMenu || shiftF10, k.flags.isDisjoint(with: [.command, .control, .option]) else { return .pass }
    let c = k.controller
    if c.window.firstResponder is NSTextView { return .pass }                 // a text box (rename, a field) keeps its keys
    guard let id = c.selected, let menu = c.sidebarMenu(for: id), !k.event.isARepeat else { return .pass }
    openMenu(menu, for: id, in: c)
    return .taken
  }
  static func openMenu(_ menu: NSMenu, for id: String, in c: DeckWindowController) {
    if TestHooks.active { TestHooks.lastMenu = menu; return }                 // never popped in a test: tracking blocks the run loop
    let list = c.sidebar.list
    if !c.sidebar.isHidden, let r = list.testRows.first(where: { $0.id == id })?.rect {
      menu.popUp(positioning: nil, at: CGPoint(x: r.minX + 24, y: r.minY + 22), in: list)       // under the tile. VERIFY: popUp(positioning:at:in:) in a flipped view takes this view's coordinates
    } else {
      menu.popUp(positioning: nil, at: CGPoint(x: c.area.bounds.midX - 100, y: c.area.bounds.height / 3), in: c.area)   // sidebar folded: the middle of the window
    }
  }

  // ---------------------------------------------------------------------------------------------- "New … session in a new window"
  /// right-click on an account's button (40-new-tile.js newAcct contextmenu); the Mac's NSButton.menu is the right-click menu
  static func decorate(accountButton b: NSButton, _ a: Account) {
    let item = NSMenuItem(title: "New \(a.label) session in a new window", action: #selector(TileMenuRunner.fire(_:)), keyEquivalent: "")
    item.target = TileMenuRunner.shared; item.representedObject = TileMenuAction { newSessionInNewWindow(a.id) }
    let m = NSMenu(); m.autoenablesItems = false; m.addItem(item)
    b.menu = m                                                                // VERIFY: an NSButton shows its `menu` on right-click (NSView.menu(for:))
    CloudAccountMenu.decorate(b, a)                                           // M17: the menu is built by a function and shown through TestHooks.pop; + browser / cloud session rows
  }
  static func newSessionInNewWindow(_ account: String) {
    (NSApp.delegate as? AppDelegate)?.newSession(account: account, inNewWindow: true)
  }

  // ---------------------------------------------------------------------------------------------- test zones
  /// the strip's zones, with the Windows kind names (windows/src/ui.hpp Hit): tile-action (arg = the action), tile-close,
  /// confirm-yes, confirm-no, tile-pin; and the Mac's own `confirm-text` (label = the question) so a run can read it
  static func zones(_ list: TileListView, visible: CGRect) -> [TestZone] {
    var out: [TestZone] = []
    for (id, _, r) in list.testRows where r.intersects(visible) {
      guard let t = list.meta.tile(id) else { continue }
      let clip = { (x: CGRect) -> CGRect in list.testFrame(x.intersection(visible)) }
      out.append(TestZone("tile-pin", id, label: t.pinned ? "Unpin" : "Pin", frame: clip(CGRect(x: r.minX, y: r.minY, width: pinHit, height: pinHit))))
      guard let g = placed(t, list, r) else { continue }
      for p in g.row where p.rect.intersects(visible) {
        out.append(TestZone(p.btn.kind, id, label: p.btn.label.isEmpty ? p.btn.icon : p.btn.label, arg: p.btn.kind == "tile-action" ? p.btn.arg : "", frame: clip(p.rect)))
      }
      if g.plan.confirming { out.append(TestZone("confirm-text", id, label: g.plan.question, frame: clip(CGRect(x: g.cx, y: g.top + 19, width: g.cw, height: g.plan.questionHeight)))) }
    }
    return out
  }
  static func newWindowZones(_ buttons: [NSButton]) -> [TestZone] {
    buttons.compactMap { b in
      guard let a = b.identifier?.rawValue, !b.isHidden else { return nil }
      return TestZone("new-acct-window", a, label: "New session in a new window", frame: b.testFrame(b.bounds), activate: { newSessionInNewWindow(a) })
    }
  }
}
