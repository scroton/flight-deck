// mac/Sources/ClaudeDeck/Providers.swift — package M08: providers and their accounts handled one way. One square per
// account of every provider (Claude, Gemini) in the provider's own colours, the Claude-off look, the "Open in <account>"
// and "New Gemini session" palette rows, the helpers Move every session uses for Gemini accounts (`g:<id>`), the driver's
// steps and dumps for all of it.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
// Windows counterpart: windows/src/sidebar.cpp squareColours (:1681), layoutAccts (:1692), newTile's squares (:1742),
// agyAccountLabel (:885); app.cpp:5412 (a click on `new-agy`), moveIds / moveGem (:2964). JS mirrored: renderer/js/40-new-tile.js
// accountSquares / newAgyTile, 88-palette.js, 60-move.js moveAccts. Core: core/deck/providers.cpp (meta `providers`, `allAccounts`).
//
// WHAT IS NOT HERE: the squares do not wrap onto a second line when they do not fit (the Windows layoutAccts' flex-wrap);
// they keep the stack's natural widths. Settings -> Providers (the Gemini full-screen checkbox `set-agy-full`, "Other Gemini
// accounts") is M09's.
import AppKit

/// One square of the new-session row
struct ProviderSquareSpec {
  let provider: String       // "claude" | "gemini"
  let id: String             // the account's id ("default" = the install the deck found, for Gemini)
  let zoneId: String         // what the driver calls it: the account id; "agy" for the Gemini install the deck found
  let label: String, tip: String
}

/// A square: a solid darker colour with white letters (2026-12-07), the hover colour while the pointer is on it
final class ProviderSquare: NSButton, TestZoneProviding {
  var fill = NSColor.gray, hoverFill = NSColor.gray
  var provider = "claude", zoneId = ""
  var onClick: (() -> Void)?
  private var tracking: NSTrackingArea?

  @objc func fireClick() { onClick?() }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let t = tracking { removeTrackingArea(t) }
    // VERIFY: hover colour through a tracking area on a layer-backed borderless NSButton
    let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
    addTrackingArea(t); tracking = t
  }
  override func mouseEntered(with event: NSEvent) { if alphaValue >= 1 { layer?.backgroundColor = hoverFill.cgColor } }   // a dimmed (Claude off) square has no hover
  override func mouseExited(with event: NSEvent) { layer?.backgroundColor = fill.cgColor }

  /// windows/src/ui.hpp Hit kinds: `new-agy` for a Gemini square, `new-acct` for the others
  func testZones() -> [TestZone] {
    [TestZone(provider == "gemini" ? "new-agy" : "new-acct", zoneId, label: toolTip ?? "", frame: testFrame(bounds), activate: { [weak self] in self?.performClick(nil) })]
  }
}

enum Providers {
  // ------------------------------------------------------------------------------------------------ the data
  /// "#rrggbb" -> colour (sidebar.cpp cssHex); nil for anything else
  static func hex(_ s: String) -> NSColor? {
    guard s.count == 7, s.hasPrefix("#"), let v = UInt32(s.dropFirst(), radix: 16) else { return nil }
    return Theme.rgb(v)
  }
  static func hexText(_ c: NSColor) -> String {
    let k = c.usingColorSpace(.sRGB) ?? c
    return String(format: "#%02x%02x%02x", Int((k.redComponent * 255).rounded()), Int((k.greenComponent * 255).rounded()), Int((k.blueComponent * 255).rounded()))
  }

  /// sidebar.cpp squareColours: the registry's own values (core/deck/providers.cpp), then what the meta's `providers` says
  static func colours(_ provider: String, _ meta: DeckMeta) -> (fill: NSColor, hover: NSColor, border: NSColor, text: NSColor) {
    var c = provider == "gemini"
      ? (fill: Theme.rgb(0x2b5bb5), hover: Theme.rgb(0x3a6bc7), border: Theme.rgb(0x2b5bb5), text: Theme.rgb(0xffffff))
      : (fill: Theme.rgb(0xb85c3c), hover: Theme.rgb(0xc96d4c), border: Theme.rgb(0xb85c3c), text: Theme.rgb(0xffffff))
    for p in meta.list("providers").compactMap({ $0 as? JSONObject }) where p.str("id") == provider {
      let k = p.obj("colour")
      if let x = hex(k.str("fill")) { c.fill = x }; if let x = hex(k.str("hover")) { c.hover = x }
      if let x = hex(k.str("border")) { c.border = x }; if let x = hex(k.str("text")) { c.text = x }
    }
    return c
  }

  /// sidebar.cpp layoutAccts: the meta's `allAccounts` ([{ provider, id, label, title }], in the user's order); a deck of an
  /// earlier build sends none, then its Claude accounts and the one Gemini button, when the deck offers it (`agyOption`)
  static func squares(_ meta: DeckMeta) -> [ProviderSquareSpec] {
    func gem(_ id: String, _ label: String, _ tip: String) -> ProviderSquareSpec {
      ProviderSquareSpec(provider: "gemini", id: id, zoneId: id.isEmpty || id == "default" ? "agy" : id, label: label, tip: tip)
    }
    func claude() -> [ProviderSquareSpec] {
      meta.accounts.map { a in
        ProviderSquareSpec(provider: "claude", id: a.id, zoneId: a.id, label: a.abbr.isEmpty ? a.label : a.abbr,
                           tip: "New Claude session in " + (a.str("email").isEmpty ? a.id : a.str("email")))
      }
    }
    let all = meta.list("allAccounts").compactMap { $0 as? JSONObject }
    if !all.isEmpty {
      var out: [ProviderSquareSpec] = all.compactMap { a in
        let pr = a.str("provider")
        if pr == "gemini" { return gem(a.str("id"), a.str("label"), a.str("title")) }
        if pr == "claude" { return ProviderSquareSpec(provider: "claude", id: a.str("id"), zoneId: a.str("id"), label: a.str("label"), tip: a.str("title")) }
        return nil
      }
      // the meta's accounts win when the list's Claude entries are not the same set of ids (a test that made accounts up with
      // `fakeset accounts` while the deck's own `allAccounts` still listed its one real account `claude` - the CI logs of
      // m17-acctmenu: the row drew `claude`, never `a1`; or a deck that sent the two out of step). A real deck sends the same
      // ids in both, so its row (the user's order, its labels and titles) is untouched.
      let listed = Set(out.filter { $0.provider == "claude" }.map { $0.id })
      if !meta.accounts.isEmpty && listed != Set(meta.accounts.map { $0.id }) { out = claude() + out.filter { $0.provider != "claude" } }
      else if !out.contains(where: { $0.provider == "claude" }) { out = claude() + out }
      return out
    }
    var out = claude()
    if meta.bool("agyOption") { out.append(gem("default", meta.str("agyLabel").isEmpty ? "gm" : meta.str("agyLabel"), "New Gemini session (agy)")) }
    return out
  }

  /// 40-new-tile.js newAgyTile / app.cpp:5412: `newTile { kind: "agy" }`, plus the account when it is not the install the deck found
  static func newGemini(_ c: DeckWindowController?, account id: String) {
    var spec: JSONObject = ["kind": "agy"]
    if !id.isEmpty && id != "default" && id != "agy" { spec["agyAccount"] = id }
    c?.newTile(spec)
  }

  /// Is Claude switched on in this deck? The window passes `true` always (DeckWindowController.sidebar.update); a LOCAL deck
  /// knows (AppDelegate.shippingAllowClaude = the core's allowClaude), a remote's own deck decides and refuses by itself.
  static func claudeAllowed(_ delegate: SidebarDelegate?, passed: Bool) -> Bool {
    // VERIFY: AppDelegate.options.shippingAllowClaude is what the core was started with (AppDelegate.swift:101)
    guard let c = delegate as? DeckWindowController, c.conn.isLocal, let app = NSApp.delegate as? AppDelegate else { return passed }
    return passed && app.options.shippingAllowClaude
  }

  // ------------------------------------------------------------------------------------------------ the row
  /// SidebarView.update's one inserted call: builds the new-session row from `squares` and answers true (the row is done).
  /// The row is rebuilt only when what it shows changes (a signature kept on the stack itself).
  static func fillRow(_ stack: NSStackView, meta: DeckMeta, claudeAllowed passed: Bool, delegate: SidebarDelegate?) -> Bool {
    let allowed = claudeAllowed(delegate, passed: passed)
    let sq = squares(meta)
    let sig = ([allowed ? "on" : "off"] + sq.map { s in
      let c = colours(s.provider, meta)
      return [s.provider, s.id, s.label, s.tip, hexText(c.fill), hexText(c.hover), hexText(c.text)].joined(separator: "|")
    }).joined(separator: "\n")
    // VERIFY: accessibilityIdentifier() / setAccessibilityIdentifier(_) on an NSStackView hold the signature (no stored property on SidebarView)
    if stack.accessibilityIdentifier() == sig && stack.arrangedSubviews.count == sq.count { return true }
    for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
    let offTip = "Claude sessions are off in this deck"
    for s in sq {
      let col = colours(s.provider, meta)
      let b = ProviderSquare(title: "", target: nil, action: nil)      // VERIFY: the subclass inherits NSButton's convenience init(title:target:action:)
      b.provider = s.provider; b.zoneId = s.zoneId; b.fill = col.fill; b.hoverFill = col.hover
      b.identifier = NSUserInterfaceItemIdentifier(s.zoneId)             // what the driver's `new-acct` zone reads (SidebarView.testZones)
      b.isBordered = false; b.wantsLayer = true
      b.layer?.backgroundColor = col.fill.cgColor; b.layer?.borderColor = col.border.cgColor; b.layer?.borderWidth = 1
      b.attributedTitle = NSAttributedString(string: " \(s.label) ", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: col.text])
      b.target = b; b.action = #selector(ProviderSquare.fireClick)
      let gemini = s.provider == "gemini"
      b.toolTip = !gemini && !allowed ? offTip : s.tip
      if !gemini && !allowed { b.alphaValue = 0.4 }                      // nothing behind it: the Windows `.none` look
      b.heightAnchor.constraint(equalToConstant: 17).isActive = true
      weak var d = delegate
      let id = s.id
      if gemini { b.onClick = { Providers.newGemini(d as? DeckWindowController, account: id) } }
      else { b.onClick = { d?.sidebarNewSession(account: id) } }
      if !gemini, let a = meta.account(s.id) { TileStrip.decorate(accountButton: b, a) }   // M05: right-click = New … session in a new window
      stack.addArrangedSubview(b)
    }
    stack.setAccessibilityIdentifier(sig)
    return true
  }

  // ------------------------------------------------------------------------------------------------ the palette
  /// Panels.swift's one inserted call (88-palette.js): "New Gemini session (agy)" for each Gemini account the deck offers; for the
  /// selected Gemini tile "Open in <other Gemini account>" (asked on the tile), Pause / Resume and the auditors
  // VERIFY: the palette's nested `row` func (a defaulted parameter) passes as the function-typed `row:` argument
  static func paletteRows(meta: DeckMeta, selected: String?, controller c: DeckWindowController?, row: (String, String, String, @escaping () -> Void) -> Void) {
    let conn = c?.conn
    let gems = squares(meta).filter { $0.provider == "gemini" }
    for g in gems {
      let first = g.zoneId == "agy"
      row("New", first ? "New Gemini session (agy)" : g.tip, first ? (meta.str("agyLabel").isEmpty ? "gm" : meta.str("agyLabel")) : "") { [weak c] in newGemini(c, account: g.id) }
    }
    guard let id = selected, let t = meta.tile(id), GeminiTile.isAgy(t), !t.exited else { return }
    let mine = t.str("agyAccount").isEmpty ? "default" : t.str("agyAccount")
    for a in meta.list("agyAccounts").compactMap({ $0 as? JSONObject }) where a.str("id") != mine {
      let aid = a.str("id"), lab = a.str("label")
      row("This session", "Open in \(lab)", "confirm on the tile") { [weak c] in
        c?.activate(id)                                                    // the question is shown on the selected tile
        TileStrip.confirms[id] = TileStrip.Confirm(kind: "move", account: aid); c?.sidebar.list.relayout()
      }
    }
    let ct = GeminiTile.asClaude(t)
    for p in Pause.items(ct) { for s in p.sub { row("This session", "\(p.palette): \(s.palette)", p.hint) { conn?.call(s.fn, s.args) { [weak c] in c?.callDone($0) } } } }
    for a in Auditors.items(ct, meta.tiles, flat: true) {
      switch a.act {
      case .call(let fn, let args): row("This session", a.label, a.hint) { conn?.call(fn, args) { [weak c] in c?.callDone($0) } }
      case .name(let tileId, let initial): row("This session", a.label, a.hint) { [weak c] in c?.askAuditorName(tileId, initial: initial) }
      case .sub: break
      }
    }
  }

  // ------------------------------------------------------------------------------------------------ Move every session
  /// 60-move.js moveAccts / app.cpp moveIds: Gemini accounts join the two lists when there are two or more; their ids go as "g:<id>"
  /// (M13's MoveAll can call these; a Gemini conversation moves between agy installs, never to a Claude account)
  static func moveGem(_ id: String) -> Bool { id.hasPrefix("g:") }
  static func moveIds(_ meta: DeckMeta) -> [String] {
    var out = meta.accounts.map { $0.id }
    let g = meta.list("agyAccounts").compactMap { $0 as? JSONObject }
    if g.count > 1 { out += g.map { "g:" + $0.str("id") } }
    return out
  }
  static func moveTiles(_ meta: DeckMeta, _ acct: String) -> [String] {
    if !moveGem(acct) { return meta.tiles.filter { $0.kind == "claude" && $0.account == acct }.map { $0.id } }
    let want = String(acct.dropFirst(2))
    return meta.tiles.filter { $0.kind == "agy" && (($0.str("agyAccount").isEmpty ? "default" : $0.str("agyAccount")) == want) }.map { $0.id }
  }
  static func moveLabel(_ meta: DeckMeta, _ id: String) -> String { moveGem(id) ? TileStrip.agyAccountLabel(String(id.dropFirst(2)), meta) : TileStrip.acctLabel(id, meta) }

  // ------------------------------------------------------------------------------------------------ plug in
  static func register() {
    GeminiTile.register()
    TestSteps.step { cmd, rest, args, win in
      switch cmd {
      case "m08new":                                                  // m08new <zone id>: a click on that new-session square ("agy" = the Gemini install the deck found)
        guard let z = args.first, let b = squares(in: win.sidebar).first(where: { $0.zoneId == z }) else { TestDriver.log("NO SQUARE: m08new \(rest)"); return false }
        b.performClick(nil); return true
      default: return nil
      }
    }
    TestSteps.dump { what, win in what == "m08" ? dump(win) : nil }
  }

  static func squares(in v: NSView) -> [ProviderSquare] {
    var out: [ProviderSquare] = []
    func walk(_ x: NSView) { if let s = x as? ProviderSquare { out.append(s) }; for c in x.subviews { walk(c) } }
    walk(v)
    return out
  }

  /// `dump m08`: the squares (provider, id, label, colours, dim), each Gemini tile (label word + colour, turn, model, ask id,
  /// words on line 2), the model list's ids and the palette's Gemini rows
  static func dump(_ win: DeckWindowController) -> [String] {
    let meta = win.testMeta
    var out = ["m08 claudeAllowed=\(claudeAllowed(win, passed: true) ? 1 : 0)"]
    for s in squares(in: win.sidebar) {
      let spec = squares(meta).first { $0.zoneId == s.zoneId }
      out.append("m08 square provider=\(s.provider) id=\(s.zoneId) label=\(spec?.label ?? "?") fill=\(hexText(s.fill)) hover=\(hexText(s.hoverFill)) dim=\(s.alphaValue < 1 ? 1 : 0) zone=\(s.testZones().first?.kind ?? "")")
    }
    for t in meta.tiles where GeminiTile.isAgy(t) {
      let lt = GeminiTile.live(t)
      out.append("m08 tile \(t.id) label=\(GeminiTile.label(t, meta)) labelColour=\(hexText(TileFacePieces.abbrColor(t, busy: lt.busy))) busy=\(lt.busy ? 1 : 0) waiting=\(lt.waiting ? 1 : 0) model=\(t.str("agyModel")) pin=\(t.str("modelPin")) askId=\(AskIds.of(t)) words='\(GeminiTile.statusWords(lt))'")
    }
    out.append("m08 models \(GeminiTile.models.map { $0.id }.joined(separator: ","))")
    return out
  }
}
