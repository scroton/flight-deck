// mac/Sources/ClaudeDeck/SidebarView.swift — the sidebar: one tile per session (every session of the deck, in every
// window: R5), the tool row under it. AppKit views drawn from the same numbers as renderer/style.css (Theme.swift);
// the terminals are Metal, the chrome is not (mac/README.md "Chrome: AppKit, not Metal").
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
// Windows counterpart: windows/src/sidebar.cpp (drawn with Direct2D). JS mirrored: renderer/js/30-tiles.js
// (updateTile, the clicks, the drag), 40-new-tile.js (the account buttons), 80-sidebar.js, style.css (.tile …).
//
// DRAFTED HERE: the tile (pin mark, abbreviation — green while busy —, title wrapped, effort tag, the placed mark,
// age, line 2 with the account and the status, the last message, the session + week bars), hover / selected /
// asleep / attention looks, click = select, double-click = place, the context menu, drag (to a pane, to reorder
// pins, out of the window), the in-tile close confirm, rename in place, the new-terminal and account buttons.
// The asks tile (AsksTileView, below) and the ask mark on a tile: 49-asks.js paintAsksTile / paintAskMark.
// NOT HERE YET (mac/PARITY.md): groups, the special-prompt form, Fable / context bars, bar labels,
// the animations, the rail (collapsed) look, the settings panel's widening.
import AppKit

protocol SidebarDelegate: AnyObject {
  func sidebarSelect(_ id: String)
  func sidebarPlace(_ id: String)                              // double-click: into the pane selected before
  func sidebarMenu(for id: String) -> NSMenu?
  func sidebarClose(_ id: String)                              // confirmed in the tile
  func sidebarRename(_ id: String, to title: String)
  func sidebarReorderPinned(_ ids: [String])
  func sidebarDraggedOut(_ id: String, at screenPoint: NSPoint)   // F5: dropped outside every window
  func sidebarNewTerminal()
  func sidebarNewSession(account: String)
  func sidebarTool(_ name: String, from view: NSView)          // "palette" | "settings" | "elsewhere" | "past" | "collapse"
  func sidebarAsks(row: String?)                               // the asks tile: a row's session id, AskModel.recent, nil = the tile
  func sidebarAsksHover()                                      // the pointer rests on the asks tile: the ask pane may get ready
  func sidebarCall(_ fn: String, _ args: [Any])                // a held row's x (holdRemove), an auditor file's Send / x
}

final class SidebarView: NSView {
  weak var delegate: SidebarDelegate?
  private let scroll = NSScrollView()
  let list = TileListView()
  let asksTile = AsksTileView(frame: .zero)
  private var asksHeight: NSLayoutConstraint?
  private let tools = NSStackView()
  private let accounts = NSStackView()
  /// the quiet line of what was found (Providers.foundLine, release 41), over the squares; a click opens Settings
  private let found = NSTextField(labelWithString: "")
  private var foundHeight: NSLayoutConstraint?

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true; layer?.backgroundColor = Theme.sidebar.cgColor
    scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay; scroll.documentView = list
    for v in [asksTile, scroll, found, accounts, tools] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
    asksTile.onClick = { [weak self] row in self?.delegate?.sidebarAsks(row: row) }
    asksTile.onHover = { [weak self] in self?.delegate?.sidebarAsksHover() }
    let ah = asksTile.heightAnchor.constraint(equalToConstant: 0); asksHeight = ah
    let fh = found.heightAnchor.constraint(equalToConstant: 0); foundHeight = fh
    found.font = NSFont.systemFont(ofSize: 10.5); found.textColor = Theme.fgFaint; found.lineBreakMode = .byTruncatingTail
    found.isHidden = true
    found.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(foundClick)))
    // a column of lines of squares (Providers.fillRow: one line while they fit, else even lines; 2026-12-22)
    accounts.orientation = .vertical; accounts.spacing = 4; accounts.alignment = .leading
    tools.orientation = .horizontal; tools.spacing = 3; tools.alignment = .centerY        // 3: thirteen compact tools and the clock fit the default 340 points
    for t in SidebarTools.all {                                // Registries.swift: today's five, then what a package appended
      let b = SidebarView.toolButton(t, target: self, action: #selector(tool(_:)))
      if t.id == "settings" { b.menu = SettingsLayout.shared.menu() }   // 0.9.11: a right-click picks how Settings shows its groups
      tools.addArrangedSubview(b)
    }
    // the "..." button (sidebar.cpp tools-more): before Settings, shown only while a tool is hidden; not a SidebarTool (it is no tool's own)
    let at = tools.arrangedSubviews.firstIndex { $0.identifier?.rawValue == "settings" } ?? tools.arrangedSubviews.count
    tools.insertArrangedSubview(moreButton, at: at)
    moreButton.isHidden = true
    NSLayoutConstraint.activate([
      asksTile.topAnchor.constraint(equalTo: topAnchor, constant: 8), asksTile.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.tilePadX),
      asksTile.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.tilePadX), ah,
      scroll.topAnchor.constraint(equalTo: asksTile.bottomAnchor, constant: 4), scroll.leadingAnchor.constraint(equalTo: leadingAnchor), scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: found.topAnchor, constant: -4),
      found.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4), found.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
      found.bottomAnchor.constraint(equalTo: accounts.topAnchor, constant: -2), fh,
      accounts.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4), accounts.bottomAnchor.constraint(equalTo: tools.topAnchor, constant: -4),
      tools.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4), tools.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
    ])
    FixupSteps.registerOnce()                                  // fixup 1: the driver's `mfx1sidebar` step and `dump mfx1` (FixupSteps.swift)
    PullPanels.attach(self)                                    // M12: the counts on Elsewhere / Past (PullPanels.swift)
  }
  required init?(coder: NSCoder) { fatalError("not used") }

  static func button(_ title: String, _ name: String, target: AnyObject, action: Selector) -> NSButton {
    let b = NSButton(title: title, target: target, action: action)
    b.identifier = NSUserInterfaceItemIdentifier(name)
    b.isBordered = false; b.wantsLayer = true
    b.layer?.backgroundColor = Theme.btn.cgColor; b.layer?.borderColor = Theme.btnBorder.cgColor; b.layer?.borderWidth = 1
    b.attributedTitle = NSAttributedString(string: " \(title) ", attributes: [.font: Theme.menuFont, .foregroundColor: Theme.fg])
    return b
  }
  /// a tool's button: its compact face (the symbol; the word is its tooltip and accessibility label) when the table has one, else its word
  static func toolButton(_ t: SidebarTool, target: AnyObject, action: Selector) -> NSButton {
    let b = ToolFaceButton(title: t.label, target: target, action: action)
    b.identifier = NSUserInterfaceItemIdentifier(t.id)
    b.isBordered = false; b.wantsLayer = true
    b.layer?.backgroundColor = Theme.btn.cgColor; b.layer?.borderColor = Theme.btnBorder.cgColor; b.layer?.borderWidth = 1
    b.attributedTitle = NSAttributedString(string: " \(t.label) ", attributes: [.font: Theme.menuFont, .foregroundColor: Theme.fg])
    if !t.tooltip.isEmpty { b.toolTip = t.tooltip }
    if let img = SidebarTool.image(t.symbol, t.zoneLabel) {
      b.useFace(img, words: t.zoneLabel)
      if t.tooltip.isEmpty { b.toolTip = t.zoneLabel }
    }
    return b
  }
  static let moreWords = "More: the icons that did not fit"
  /// the "..." button: its menu holds the tools that left the row
  private(set) lazy var moreButton: NSButton = {
    let b = SidebarView.toolButton(SidebarTool(id: "tools-more", label: "\u{2026}", tooltip: SidebarView.moreWords, zoneKind: "tool", zoneId: "more-btn", zoneLabel: SidebarView.moreWords) { _, _ in },
                                   target: self, action: #selector(moreClicked(_:)))
    return b
  }()
  @objc private func moreClicked(_ sender: NSButton) {
    let menu = moreMenu()
    // VERIFY: NSEvent.mouseEvent(with:location:modifierFlags:timestamp:windowNumber:context:eventNumber:clickCount:pressure:) for a click with no current event (a driver's performClick)
    let ev = NSApp.currentEvent ?? NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: sender.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    if let ev = ev { TestHooks.pop(menu, with: ev, for: sender) }
  }
  /// the menu a "..." click shows (a function that RETURNS it: TestHooks.pop shows it, so a driven run reaches the rows with `menu <label>` / `dump zones`):
  /// one row per hidden tool, in the order they left, titled with the tool's full name; a row runs the tool's own action with the hidden button
  func moreMenu() -> NSMenu {
    let m = NSMenu(); m.autoenablesItems = false
    let buttons = tools.arrangedSubviews.compactMap { $0 as? NSButton }
    for k in narrowHiddenKeys() {
      guard let b = buttons.first(where: { $0 !== moreButton && toolKey($0) == k }), let t = SidebarTools.tool(b.identifier?.rawValue ?? "") else { continue }
      let item = NSMenuItem(title: t.zoneLabel, action: #selector(TileMenuRunner.fire(_:)), keyEquivalent: "")
      item.target = TileMenuRunner.shared
      // VERIFY: a tool's action that anchors something to its button (a panel, a menu) copes with the button being hidden (zero frame)
      item.representedObject = TileMenuAction { [weak self] in t.action(self?.delegate, b) }
      item.image = SidebarTool.image(t.symbol, t.zoneLabel)
      m.addItem(item)
    }
    return m
  }
  @objc private func tool(_ sender: NSButton) {
    SidebarTools.tool(sender.identifier?.rawValue ?? "")?.action(delegate, sender)
  }
  @objc private func foundClick() { delegate?.sidebarTool("settings", from: found) }
  @objc private func account(_ sender: NSButton) { delegate?.sidebarNewSession(account: sender.identifier?.rawValue ?? "") }

  /// A meta arrived (or the selection / layout changed): the tiles and the account buttons as they are now.
  func update(meta: DeckMeta, selected: String?, placed: Set<String>, windowIndex: Int, claudeAllowed: Bool) {
    list.delegate = delegate
    list.set(meta: meta, selected: selected, placed: placed, windowIndex: windowIndex)
    RestartStrip.sync(self, meta)                              // M14: the restart strip, the restart / driver buttons, the clock
    let line = Providers.foundLine(meta)                       // release 41: "Found: ... Not found: ..." (sidebar.cpp foundLine)
    if found.stringValue != line || found.isHidden != line.isEmpty {
      found.stringValue = line; found.toolTip = line.isEmpty ? nil : line + Providers.foundTip
      found.isHidden = line.isEmpty; foundHeight?.constant = line.isEmpty ? 0 : 14
    }
    if Providers.fillRow(accounts, meta: meta, claudeAllowed: claudeAllowed, delegate: delegate) { return }   // M08: one square per account of every provider (Providers.swift)
    // (never reached: fillRow always fills. The earlier one-line fill of plain buttons, kept for a build without Providers)
    let want = meta.accounts.map { $0.id }
    let firstRow = accounts.arrangedSubviews.first as? NSStackView
    if (firstRow?.arrangedSubviews ?? []).compactMap({ $0.identifier?.rawValue }) != want {
      for v in accounts.arrangedSubviews { accounts.removeArrangedSubview(v); v.removeFromSuperview() }
      let row = NSStackView(); row.orientation = .horizontal; row.spacing = 4; row.alignment = .centerY
      for a in meta.accounts {
        let b = SidebarView.button(a.abbr.isEmpty ? a.label : a.abbr, a.id, target: self, action: #selector(account(_:)))
        b.toolTip = claudeAllowed ? "New \(a.label) session" : "Claude sessions are off in this deck"
        TileStrip.decorate(accountButton: b, a)                 // M05: right-click = New … session in a new window
        row.addArrangedSubview(b)
      }
      accounts.addArrangedSubview(row)
    }
  }
  /// The asks (every meta, and when the pane opens or closes): the asks tile and the marks on the session tiles
  func updateAsks(_ m: AskModel, paneAll: Bool) {
    asksTile.set(m, paneAll: paneAll)
    asksHeight?.constant = asksTile.isHidden ? 0 : asksTile.wantedHeight
    list.askMarks = m.tileMarks
  }
  /// The tool row never overflows (sidebar.cpp tools(): nothing is squeezed, icons leave in a set order). The Windows row puts the
  /// ones that left into a "..." menu; the Mac has none, so they are simply hidden: first in this Mac's own order (Settings ->
  /// Tiles "Narrow sidebar", SettingsExtras.toolHideOrder; default send, move, drive, restart, groups, messages, bars), then, if
  /// the row is still too wide, Past, Elsewhere, New terminal and the palette button. Settings never goes. Stateless: the hidden
  /// set is worked out from the widths every time and applied only where it differs (no layout loop). A hidden button has no zone.
  /// The restart button stays hidden while the deck offers no restart (RestartStrip.sync).
  static let toolFallback = ["past", "elsewhere", "terminal", "palette-btn"]
  private func toolKey(_ b: NSView) -> String {
    let id = b.identifier?.rawValue ?? ""
    let z = SidebarTools.tool(id)?.zoneId ?? ""
    return z.isEmpty ? id : z
  }
  func narrowHiddenKeys() -> [String] {
    let avail = bounds.width - 8                                    // the stack's 4 points of margin each side
    guard avail > 0 else { return [] }
    let supported = RestartStrip.info(list.meta).supported
    var present: [(key: String, w: CGFloat)] = []
    var fixed: [CGFloat] = []                                       // what is no tool and never leaves: the clock (RestartStrip.sync)
    for v in tools.arrangedSubviews {
      if v === moreButton { continue }
      guard let b = v as? NSButton else { if !v.isHidden { fixed.append(v.fittingSize.width) }; continue }
      let k = toolKey(b)
      if k == "restart-btn" && !supported { continue }
      present.append((k, b.fittingSize.width))
    }
    let moreW = moreButton.fittingSize.width
    func total(_ drop: Set<String>) -> CGFloat {
      let w = present.filter { !drop.contains($0.key) }.map { $0.w } + fixed + (drop.isEmpty ? [] : [moreW])      // "..." shows while something is hidden
      return w.reduce(0, +) + CGFloat(max(0, w.count - 1)) * tools.spacing
    }
    var gone = Set<String>(), out: [String] = []
    for k in SettingsExtras.toolHideClean(SettingsExtras.toolHideOrder) + SidebarView.toolFallback {
      if total(gone) <= avail { break }
      if present.contains(where: { $0.key == k }) && !gone.contains(k) { gone.insert(k); out.append(k) }
    }
    return out
  }
  private func fitTools() {
    let gone = Set(narrowHiddenKeys())
    let supported = RestartStrip.info(list.meta).supported
    for v in tools.arrangedSubviews {
      guard let b = v as? NSButton, b !== moreButton else { continue }
      let k = toolKey(b)
      let hide = gone.contains(k) || (k == "restart-btn" && !supported)
      if b.isHidden != hide { b.isHidden = hide }
    }
    let more = gone.isEmpty
    if moreButton.isHidden != more { moreButton.isHidden = more }
  }
  override func layout() { fitTools(); super.layout(); list.setFrameSize(NSSize(width: scroll.contentSize.width, height: list.frame.height)); list.relayout() }
}

/// the tooltip owner for the paused tiles' rectangles (a separate object: TileListView is not the owner protocol's)
/// the tiles' tooltips, by where the pointer is: a held row's part (30-tiles.js renderHeld's titles), else the pause mark's
/// words (pauseTipOf). The rectangles never overlap (TileListView.relayout), so the point names one.
final class TileTipOwner: NSObject, NSViewToolTipOwner {
  weak var list: TileListView?
  func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
    list?.tip(at: point) ?? ""
  }
}

/// The tiles, drawn in one view (a tile is geometry + text, not a view: 30 tiles repaint as one rectangle list).
final class TileListView: NSView, NSDraggingSource, NSTextFieldDelegate {
  weak var delegate: SidebarDelegate?
  private(set) var meta = DeckMeta()                          // read by the tile's face pieces (Registries.swift)
  private(set) var selected: String?
  private(set) var placed: Set<String> = []
  private(set) var windowIndex = 0
  private var rects: [(id: String, rect: CGRect)] = []
  // M06: the age ticks between metas (the deck's clock plus what has passed here since the last new meta); the reorder's drop bar
  private var metaNowSeen = -1.0, metaAt = Date()
  var nowMs: Double { meta.now + Date().timeIntervalSince(metaAt) * 1000 }
  private(set) var dropMark: String?, dropBefore = true
  private(set) var hover: String?
  private(set) var confirming: String?                              // the tile showing "Close this session?  [Close] [Cancel]"
  private(set) var renaming: String?
  private var renameField: NSTextField?
  private var tracking: NSTrackingArea?
  private var mouseDownAt = CGPoint.zero, mouseDownId: String?, pendingSelectId: String?
  private let tipOwner = TileTipOwner()
  /// the tooltip at `p` (view coordinates): a held row's part, else the tile's pause words; "" when there is none
  func tip(at p: CGPoint) -> String {
    if let s = TileStrip.tip(at: p, in: self) { return s }                      // M05: a strip button's / the pin's
    guard let hit = rects.first(where: { $0.rect.contains(p) }), let t = meta.tile(hit.id) else { return "" }
    if let s = Diverged.tip(t, hit.rect, at: p, in: self) { return s }          // release 41: a refused move's buttons
    if let s = CodexAsk.tip(codexAskGeom(t, hit.rect), at: p) { return s }      // release 41: "Answer: <option>"
    for g in heldLayout(t, hit.rect) where g.rect.contains(p) {
      for (b, r) in g.buttons where r.contains(p) { return Self.buttonTip(b) }
      if g.when.contains(p) { return g.row.whenTip }
      if g.state.contains(p) { return g.row.stateTip }
      return g.row.tip
    }
    if let part = TileHits.tip(self, hit.id, at: p) { return part }          // M06: the age, effort, quad, link, cloud, bars
    return Pause.words(t).isEmpty ? "" : Pause.tip(t)
  }
  /// tile id -> its session's ask mark (49-asks.js paintAskMark on .t-ask); empty when Settings -> Asks hides them
  var askMarks: [String: AskModel.Mark] = [:] { didSet { if askMarks != oldValue { relayout() } } }

  override var isFlipped: Bool { true }

  func set(meta: DeckMeta, selected: String?, placed: Set<String>, windowIndex: Int) {
    self.meta = meta; self.selected = selected; self.placed = placed; self.windowIndex = windowIndex
    if meta.now != metaNowSeen { metaNowSeen = meta.now; metaAt = Date() }    // M06: a new meta restarts the age clock
    DeckAnimation.shared.configure(meta.settings); AgeTicker.shared.watch(self)
    if let c = confirming, meta.tile(c) == nil { confirming = nil }
    relayout()
  }

  // ---- layout: every tile's rectangle from its text (title wraps: `overflow-wrap: anywhere`)
  func titleAttr(_ t: Tile) -> NSAttributedString {
    let p = NSMutableParagraphStyle(); p.lineBreakMode = .byCharWrapping; p.lineHeightMultiple = 1.0
    var attrs: [NSAttributedString.Key: Any] = [.font: Theme.titleFont, .foregroundColor: t.asleep ? Theme.fgDim : Theme.fg, .paragraphStyle: p]
    if t.title.isEmpty { attrs[.foregroundColor] = Theme.fgDim; attrs[.obliqueness] = 0.2 }          // .t-title.untitled: dim, italic
    let s = NSMutableAttributedString(string: t.displayTitle, attributes: attrs)
    // 0.9.14: a skill draft of this session waits for the person (Settings > Providers > Deck skills): a pencil after
    // the title (Windows: sidebar.cpp, the "draft" mark). The pane's title bar says it in words.
    if t.raw["skillDrafts"] != nil {
      var a = attrs; a[.foregroundColor] = Theme.rgb(0xe0b060); a.removeValue(forKey: .obliqueness)
      s.append(NSAttributedString(string: " \u{270E}", attributes: a))
    }
    return s
  }
  func messageAttr(_ t: Tile) -> NSAttributedString {
    let p = NSMutableParagraphStyle(); p.lineBreakMode = .byWordWrapping
    return NSAttributedString(string: t.lastText, attributes: [.font: Theme.subFont, .foregroundColor: Theme.fgDim.withAlphaComponent(t.asleep ? 0.45 : 1), .paragraphStyle: p])
  }
  // line 3 (.t-state, 30-tiles.js; Alex's, from the Mac branch): where the conversation stands. The deck sends it only
  // with settings.stateLine on. The DECIDE it asks you is orange; mid-turn the last turn's line is dimmed (stale) until
  // the session says something, and what it says now carries the ellipsis mark.
  func stateAttr(_ t: Tile) -> NSAttributedString? {
    if t.isShell || t.state.isEmpty { return nil }
    let busy = t.busy || t.status == "busy"
    let working = busy && t.stateFrom == "latest"
    let decide = t.stateNeedsYou && !busy && !t.exited
    let mark = t.stateNeedsYou ? "\u{1F449}" : t.stateFrom == "waiting" ? "\u{23F8}" : working ? "\u{22EF}" : "\u{00B7}"
    let alpha: CGFloat = t.asleep ? 0.45 : (busy && !working ? 0.5 : 1)
    let color = decide ? NSColor(srgbRed: 0xF5 / 255.0, green: 0xA5 / 255.0, blue: 0x24 / 255.0, alpha: 1) : Theme.fgDim
    let p = NSMutableParagraphStyle(); p.lineBreakMode = .byCharWrapping                  // overflow-wrap: anywhere
    return NSAttributedString(string: "\(mark) \(t.state)", attributes: [.font: Theme.subFont, .foregroundColor: color.withAlphaComponent(alpha), .paragraphStyle: p])
  }
  func stateHeight(_ a: NSAttributedString, _ width: CGFloat) -> CGFloat {            // two lines at most
    min(ceil(a.boundingRect(with: CGSize(width: width, height: 400), options: [.usesLineFragmentOrigin]).height), ceil(Theme.subFont.pointSize * 1.3) * 2)
  }
  func abbr(_ t: Tile) -> String { AgentTiles.abbr(t, meta) }   // M08: a Gemini tile wears its account's label (`gm`); a Codex / Grok tile its own (`cx` / `gk`)
  func ageText(_ t: Tile) -> String { Format.age(ms: nowMs - (t.lastAt ?? meta.now)) }       // M06: ticks without a meta
  func titleWidth(_ t: Tile, _ width: CGFloat) -> CGFloat {
    let a = abbr(t)
    let abbrW = a.isEmpty ? 0 : NSAttributedString(string: a, attributes: [.font: Theme.abbrFont]).size().width + 6
    let markW = askMarks[t.id].map { AsksTileView.markSize($0).width + 6 } ?? 0
    let ageW = NSAttributedString(string: ageText(t), attributes: [.font: Theme.ageFont]).size().width + 6
    let effortW: CGFloat = TileFacePieces.showsEffort(t, meta) ? TileFacePieces.effortWidth(t) + 6 : 0      // M06: restart pending / ultracode text
    let quadW: CGFloat = TileFacePieces.quadShown(self, t) ? TileFacePieces.quadSize(meta) + 6 : 0           // M06: the cells (and the outline)
    return max(40, width - 2 * Theme.tilePadX - 2 - abbrW - markW - TileFacePieces.extraLeftWidth(self, t) - ageW - effortW - quadW)
  }
  private func height(_ t: Tile, width: CGFloat) -> CGFloat {
    let title = titleAttr(t).boundingRect(with: CGSize(width: titleWidth(t, width), height: 400), options: [.usesLineFragmentOrigin]).height
    var h = Theme.tilePadY * 2 + 2 + ceil(max(title, 14 * 1.25)) + 1 + 12            // line 1, the gap, line 2 (.t-sub: 12 px)
    if let s = stateAttr(t) { h += 1 + 1 + stateHeight(s, width - 2 * Theme.tilePadX - 2) + 2 }   // line 3 (.t-state): margin 1px 0 2px
    if !TileStrip.hideBars { h += TileFacePieces.barsHeight(t, meta, width: width - 2 * Theme.tilePadX - 2) }   // .t-bars (M06: session, week, Fable, context, labels, the note; M05: the bars toggle)
    if !t.lastText.isEmpty && !TileStrip.hideMsgs {                                  // --msg-lines: 3
      let m = messageAttr(t).boundingRect(with: CGSize(width: width - 2 * Theme.tilePadX - 2, height: 400), options: [.usesLineFragmentOrigin]).height
      h += 1 + min(ceil(m), ceil(Theme.subFont.pointSize * 1.3) * 3)
    }
    h += CodexAsk.height(t, width: width)                                            // release 41: a question Codex asked, its options as buttons
    h += heldHeight(t)                                                               // .t-held: one row per held prompt / auditor file
    h += Diverged.height(t, width: width)                                            // release 41: a move refused as DIVERGED (Diverged.swift)
    h += TileStrip.blockHeight(t, self, width: width)                                // M05: the selected tile's action strip (and its question)
    if confirming == t.id { h += 26 }
    return h
  }
  func relayout() {
    var y: CGFloat = 0; rects.removeAll(keepingCapacity: true)
    let w = bounds.width
    for t in meta.ordered { let h = height(t, width: w); rects.append((t.id, CGRect(x: 0, y: y, width: w, height: h))); y += h + Theme.tileGap }
    Groups.arrange(&rects, &y, in: self)                                        // M10: grouped view (the bars, the order, a collapsed group's rows dropped)
    SearchPane.filter(&rects, &y, in: self)                                     // M16: the search pane's words hide the tiles that do not match
    // a paused tile says what its mark means when hovered (30-tiles.js pauseTipOf on .t-status); each part of a held row
    // its own (renderHeld's titles). The pause rectangle stops above the held rows, so no two overlap.
    removeAllToolTips(); tipOwner.list = self
    for (id, r) in rects {
      guard let t = meta.tile(id) else { continue }
      let geo = heldLayout(t, r)
      _ = addToolTip(CGRect(x: r.minX, y: r.minY, width: r.width, height: (geo.first.map { $0.rect.minY } ?? r.maxY) - r.minY), owner: tipOwner, userData: nil)   // M06: every tile (its parts' tips, else the pause words)
      for rc in TileStrip.tipRects(t, r, in: self) { _ = addToolTip(rc, owner: tipOwner, userData: nil) }   // M05
      for (_, rc) in Diverged.geom(t, self, r)?.buttons ?? [] { _ = addToolTip(rc, owner: tipOwner, userData: nil) }   // release 41
      for b in codexAskGeom(t, r)?.buttons ?? [] { _ = addToolTip(b.rect, owner: tipOwner, userData: nil) }               // release 41
      for g in geo {
        for part in [g.when, g.text, g.state] + g.buttons.map({ $0.1 }) where part.width > 0 { _ = addToolTip(part, owner: tipOwner, userData: nil) }
      }
    }
    if frame.height != max(y, 1) { setFrameSize(NSSize(width: w, height: max(y, 1))) }
    needsDisplay = true
  }

  // ---- drawing (style.css .tile and its parts)
  override func draw(_ dirtyRect: NSRect) {
    for (id, r) in rects where r.intersects(dirtyRect) { if let t = meta.tile(id) { drawTile(t, r) } }
  }
  /// the tile's picture, piece by piece (TileFace in Registries.swift; BuiltinFace is what this function drew before)
  private func drawTile(_ t: Tile, _ r: CGRect) { TileFace.draw(t, r, in: self) }
  func confirmRects(_ r: CGRect) -> (yes: CGRect, no: CGRect) {
    let y = r.maxY - Theme.tilePadY - 22
    return (CGRect(x: r.minX + Theme.tilePadX + 1, y: y, width: 52, height: 20), CGRect(x: r.minX + Theme.tilePadX + 57, y: y, width: 58, height: 20))
  }
  // ---- the held rows (30-tiles.js renderHeld / auditorMailRow; style.css .t-held, .held-row): 13 px each, 1 px apart, a
  // 1 px margin above, 2 px wider than the tile's content on each side; the block ends where the content ends (above the
  // confirm row). Laid out the same way for drawing, the mouse and the tooltips.
  private static let heldFont = NSFont.systemFont(ofSize: 10), heldXFont = NSFont.systemFont(ofSize: 12)
  private static let heldBlue = Theme.rgb(0x9ecbff), heldText = Theme.rgb(0xc9c9c9)
  private struct HeldGeom { let row: Held.Row; let rect, when, text, state: CGRect; let buttons: [(Held.Button, CGRect)] }
  func heldHeight(_ t: Tile) -> CGFloat { let n = t.held.count + t.auditorMail.count; return n == 0 ? 0 : 1 + CGFloat(n) * 13 + CGFloat(n - 1) }
  private static func buttonWord(_ b: Held.Button) -> String { if case .send = b { return "Send" }; return "\u{00D7}" }
  private static func buttonFont(_ b: Held.Button) -> NSFont { if case .send = b { return heldFont }; return heldXFont }
  private static func buttonTip(_ b: Held.Button) -> String {
    switch b {
    case .remove: return "forget this prompt"
    case .send: return "type it into this session now, or when its turn ends"
    case .drop: return "do not send it (the file goes to the inbox's refused folder)"
    }
  }
  private func heldLayout(_ t: Tile, _ r: CGRect) -> [HeldGeom] {
    let rows = Held.rows(t)
    guard !rows.isEmpty else { return [] }
    let inner = r.insetBy(dx: Theme.tilePadX + 1, dy: Theme.tilePadY + 1)
    let refused = Diverged.height(t, width: r.width)                             // release 41: above a refused move's strip too
    let bottom = inner.maxY - (confirming == t.id ? 26 : 0) - (selected == t.id ? 2 + TileStrip.plan(t, self, width: r.width).height : 0) - refused   // M05: above the strip
    var y = bottom - (CGFloat(rows.count) * 13 + CGFloat(rows.count - 1))
    func width(_ s: String, _ f: NSFont) -> CGFloat { ceil(NSAttributedString(string: s, attributes: [.font: f]).size().width) }
    var out: [HeldGeom] = []
    for row in rows {
      let rect = CGRect(x: inner.minX - 2, y: y, width: inner.width + 4, height: 13)
      var right = rect.maxX - 2
      var buttons: [(Held.Button, CGRect)] = []
      for b in row.buttons.reversed() {                       // from the edge inwards: x, then Send
        let w = width(Self.buttonWord(b), Self.buttonFont(b)) + 4
        buttons.insert((b, CGRect(x: right - w, y: y, width: w, height: 13)), at: 0); right -= w + 4
      }
      let sw = width(row.state, Self.heldFont)
      let state = CGRect(x: right - sw, y: y, width: sw, height: 13); right = state.minX - 4
      let left = rect.minX + 2
      let ww = min(width(row.when, Self.heldFont), rect.width * 0.46)
      let when = CGRect(x: left, y: y, width: ww, height: 13)
      let text = CGRect(x: when.maxX + 4, y: y, width: max(0, right - when.maxX - 4), height: 13)
      out.append(HeldGeom(row: row, rect: rect, when: when, text: text, state: state, buttons: buttons))
      y += 14
    }
    return out
  }
  func drawHeld(_ t: Tile, _ r: CGRect) {
    let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail
    func put(_ s: String, _ c: NSColor, _ rect: CGRect, _ f: NSFont) {
      guard rect.width > 0 else { return }
      NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c, .paragraphStyle: p])
        .draw(with: CGRect(x: rect.minX, y: rect.minY + (13 - ceil(f.ascender - f.descender)) / 2, width: rect.width, height: 13), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
    for g in heldLayout(t, r) {
      Theme.box.setFill(); g.rect.fill()
      put(g.row.when, Self.heldBlue, g.when, Self.heldFont)
      put(g.row.text, Self.heldText, g.text, Self.heldFont)
      let tone: NSColor
      switch g.row.tone { case .due: tone = Theme.attention; case .sent: tone = Theme.green; case .failed: tone = Theme.danger; case .plain: tone = Theme.fgFaint }
      put(g.row.state, tone, g.state, Self.heldFont)
      for (b, br) in g.buttons {
        var ink = Theme.fgFaint
        if case .send = b { ink = TileListView.heldBlue }
        put(TileListView.buttonWord(b), ink, br.insetBy(dx: 2, dy: 0), TileListView.buttonFont(b))
      }
    }
  }
  /// a press on a held row's button: true = taken (the tile is not selected by it, as the row's buttons stop the click)
  private func pressHeld(_ t: Tile, _ r: CGRect, at p: CGPoint) -> Bool {
    for g in heldLayout(t, r) {
      for (b, br) in g.buttons where br.insetBy(dx: -1, dy: -1).contains(p) {
        switch b {
        case .remove(let id): delegate?.sidebarCall("holdRemove", [id])
        case .send(let id): delegate?.sidebarCall("auditorSend", [id])
        case .drop(let id): delegate?.sidebarCall("auditorDrop", [id])
        }
        return true
      }
    }
    return false
  }

  func effortColor(_ t: Tile) -> NSColor {            // .tile.effort-* .t-effort
    if t.ultracode { return Theme.rgb(0xd8b4fe) }
    switch t.effort { case "low": return Theme.rgb(0x7a7a7a); case "medium": return Theme.rgb(0xa8a8a8); case "high": return Theme.rgb(0xd8d4cc); default: return .white }
  }
  /// The bar's colour by how full it is. VERIFY against 30-tiles.js rampColor and the per-bar colours in settings
  /// (the user can set them): this draft uses green / amber / red at 70 % and 90 %.
  func ramp(_ f: Double) -> NSColor { f < 0.7 ? Theme.green : (f < 0.9 ? Theme.attention : Theme.danger) }

  // ---- the mouse
  private func tile(at p: CGPoint) -> (id: String, rect: CGRect)? { rects.first { $0.rect.contains(p) } }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let t = tracking { removeTrackingArea(t) }
    let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
    addTrackingArea(t); tracking = t
  }
  override func mouseMoved(with event: NSEvent) { let h = tile(at: convert(event.locationInWindow, from: nil))?.id; if h != hover { hover = h; needsDisplay = true } }
  override func mouseExited(with event: NSEvent) { if hover != nil { hover = nil; needsDisplay = true } }
  override func mouseDown(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    guard let hit = tile(at: p) else { return }
    if let t = meta.tile(hit.id), CodexAsk.press(t, codexAskGeom(t, hit.rect), at: p, delegate as? DeckWindowController) { return }   // release 41: codexAnswer
    if let t = meta.tile(hit.id), pressHeld(t, hit.rect, at: p) { return }
    if let t = meta.tile(hit.id), Diverged.press(t, hit.rect, at: p, in: self) { return }      // release 41: Move anyway / Use / Stay
    if let t = meta.tile(hit.id), TileStrip.press(t, hit.rect, at: p, in: self) { return }     // M05: the pin, a strip button, the question's two
    if confirming == hit.id {
      let row = confirmRects(hit.rect)
      if row.yes.contains(p) { confirming = nil; delegate?.sidebarClose(hit.id); relayout(); return }
      if row.no.contains(p) { confirming = nil; relayout(); return }
    }
    mouseDownAt = p; mouseDownId = hit.id
    if event.clickCount == 2 { pendingSelectId = nil; delegate?.sidebarPlace(hit.id) }   // double-click places in the pane selected before
    else { pendingSelectId = hit.id }                                // a click selects, never places: at the RELEASE, as Windows (app.cpp: the drag begins
    // from `press`, a click acts at the release). A press that becomes a drag is the drag's alone; selecting at the press put an unplaced tile into the shown pane first, so the
    // drag then MOVED that tile and the pane it left went empty: one session on screen whatever was dragged (Mac bringup 2026-12-17)
  }
  override func mouseUp(with event: NSEvent) {
    defer { pendingSelectId = nil; mouseDownId = nil }
    guard let id = pendingSelectId, meta.tile(id) != nil else { return }
    delegate?.sidebarSelect(id)
  }
  override func rightMouseDown(with event: NSEvent) {
    if let bar = Groups.bar(at: convert(event.locationInWindow, from: nil), in: self) { bar.rightMouseDown(with: event); return }   // fixup 1: a right click that lands on a group bar's rectangle is the bar's
    guard let hit = tile(at: convert(event.locationInWindow, from: nil)) else { return }
    if let t = meta.tile(hit.id), TileStrip.rightPress(t, hit.rect, at: convert(event.locationInWindow, from: nil), event: event, in: self) { return }   // M05: open … / refresh with the browser
    delegate?.sidebarSelect(hit.id)
    if let menu = delegate?.sidebarMenu(for: hit.id) { TestHooks.pop(menu, with: event, for: self) }
  }
  /// The tile's menu asks for these
  func askClose(_ id: String) { TileStrip.askClose(id, self) }       // M05: the strip's own question (Windows closeTile)
  func beginRename(_ id: String) {
    guard let hit = rects.first(where: { $0.id == id }), let t = meta.tile(id) else { return }
    endRename(save: false)
    let f = NSTextField(frame: CGRect(x: hit.rect.minX + Theme.tilePadX, y: hit.rect.minY + Theme.tilePadY, width: hit.rect.width - 2 * Theme.tilePadX, height: 28))
    f.stringValue = t.title; f.font = NSFont.systemFont(ofSize: 13.5); f.delegate = self; f.focusRingType = .none
    f.backgroundColor = Theme.sidebar; f.textColor = Theme.fg; f.isBordered = true
    addSubview(f); window?.makeFirstResponder(f)
    renaming = id; renameField = f; needsDisplay = true
  }
  private func endRename(save: Bool) {
    guard let f = renameField, let id = renaming else { return }
    renameField = nil; renaming = nil
    let text = f.stringValue
    f.removeFromSuperview(); needsDisplay = true
    if save { delegate?.sidebarRename(id, to: text) }
  }
  /// Enter saves, Esc cancels, leaving the box saves (30-tiles.js renameFns)
  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    if selector == #selector(NSResponder.insertNewline(_:)) { endRename(save: true); return true }
    if selector == #selector(NSResponder.cancelOperation(_:)) { endRename(save: false); return true }
    return false
  }
  func controlTextDidEndEditing(_ obj: Notification) { endRename(save: true) }

  // ---- drag: onto a pane (F4), among the pinned tiles (reorder), out of the window (F5)
  override func mouseDragged(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    guard let id = mouseDownId, hypot(p.x - mouseDownAt.x, p.y - mouseDownAt.y) > 5, let hit = rects.first(where: { $0.id == id }) else { return }
    mouseDownId = nil; pendingSelectId = nil                     // the press was a drag, not a click: nothing is selected
    let item = NSPasteboardItem(); item.setString(id, forType: kTilePasteboardType)
    let drag = NSDraggingItem(pasteboardWriter: item)
    // the dragged tile's picture under the pointer
    if let rep = bitmapImageRepForCachingDisplay(in: hit.rect) {
      cacheDisplay(in: hit.rect, to: rep)
      let img = NSImage(size: hit.rect.size); img.addRepresentation(rep)
      drag.setDraggingFrame(hit.rect, contents: img)
    } else { drag.setDraggingFrame(hit.rect, contents: nil) }
    beginDraggingSession(with: [drag], event: event, source: self)
  }
  func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .move }
  /// M06: while a pinned tile is dragged over the list, the bar says where it will go (30-tiles.js drop-before / drop-after)
  func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
    guard let w = window, let id = session.draggingPasteboard.string(forType: kTilePasteboardType), meta.tile(id)?.pinned == true else { return }
    let local = convert(w.convertPoint(fromScreen: screenPoint), from: nil)
    var mark: String?, before = true
    if bounds.contains(local) {
      if let hit = rects.first(where: { $0.rect.contains(local) }) { mark = hit.id == id ? nil : hit.id }      // the drop inserts BEFORE the tile under the pointer (see endedAt)
      else if let last = rects.last { mark = last.id == id ? nil : last.id; before = false }
    }
    if mark != dropMark || before != dropBefore { dropMark = mark; dropBefore = before; needsDisplay = true }
  }
  func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
    if dropMark != nil { dropMark = nil; needsDisplay = true }
    guard let id = session.draggingPasteboard.string(forType: kTilePasteboardType) else { return }
    if operation != [] { return }                               // a pane took it
    // not taken: inside this list = a reorder among the pinned tiles; outside EVERY window of the app = a new window
    if let w = window {
      let local = convert(w.convertPoint(fromScreen: screenPoint), from: nil)
      if bounds.contains(local) {
        guard meta.tile(id)?.pinned == true else { return }
        var pinned = meta.ordered.filter { $0.pinned }.map { $0.id }.filter { $0 != id }
        let target = rects.first { $0.rect.contains(local) }?.id
        let at = target.flatMap { pinned.firstIndex(of: $0) } ?? pinned.count
        pinned.insert(id, at: at)
        delegate?.sidebarReorderPinned(pinned)
        return
      }
    }
    if !NSApp.windows.contains(where: { $0.isVisible && $0.frame.contains(screenPoint) }) { delegate?.sidebarDraggedOut(id, at: screenPoint) }
  }
}

// ---------------------------------------------------------------------------------------------- the asks tile
/// 49-asks.js paintAsksTile: at the top of the sidebar, every session's waiting asks, one row each (sessions outside
/// the deck included), and a "recently answered" row. A click opens the ask pane with every session's asks, scrolled
/// to the row clicked; the same click on the tile while that view is open closes it (AskPane.tileClick).
/// Drawn, not views (as the tiles are). Not here yet: the pulse while a question waits (the border is yellow, still),
/// hover looks, a scroll past AsksTileView.maxRows rows, a hover title per row (the tile has one title).
final class AsksTileView: NSView {
  var onClick: ((String?) -> Void)?
  /// the pointer has rested on the tile for AsksTileView.hoverSeconds (windows/src/asks.hpp ASK_WARM_HOVER_MS)
  var onHover: (() -> Void)?
  static let hoverSeconds: TimeInterval = 0.15
  private var hoverTimer: Timer?
  private var tracking: NSTrackingArea?
  private var model = AskModel()
  private var paneAll = false
  private var rows: [(sid: String, rect: CGRect)] = []
  static let topH: CGFloat = 19, rowH: CGFloat = 17, pad: CGFloat = 5, maxRows = 7
  override var isFlipped: Bool { true }

  /// the tile's tooltip (sidebar.cpp:1664): every kind of session can ask now, so "Questions from sessions" (audit B12)
  static func tip(guest: Bool) -> String {
    guest ? "Another deck is serving the ask pages: they show here read-only. Answer on that deck, or in the session's terminal."
      : "Questions from sessions on ask pages. Click to answer them (a row: that session first); \(AskModel.zoomKey) or \(AskModel.asksKey) closes. \(AskModel.asksKey) on a session shows just its own."
  }
  func set(_ m: AskModel, paneAll: Bool) {
    model = m; self.paneAll = paneAll
    isHidden = !m.showTile || m.asksUnused   // (no kind here can ask, nothing listed: release 41)
    toolTip = AsksTileView.tip(guest: m.guest)
    needsDisplay = true
  }
  static let maxLaunchRows = 4
  private var rowCount: Int { min(model.asks.count, AsksTileView.maxRows) + min(model.launches.count, AsksTileView.maxLaunchRows) + (model.askLog.isEmpty ? 0 : 1) + (model.boardCount > 0 ? 1 : 0) }
  var wantedHeight: CGFloat { AsksTileView.pad * 2 + AsksTileView.topH + CGFloat(rowCount) * AsksTileView.rowH }

  // style.css .t-ask: min-width 15, height 13, padding 0 3, a 1 px border, 10 px bold; "?" before the count (not on a tick)
  private static let markFont = NSFont.systemFont(ofSize: 10, weight: .bold)
  private static func markText(_ m: AskModel.Mark) -> String { m.kind == "sent" || m.kind == "summary" ? m.text : "?" + m.text }
  static func markSize(_ m: AskModel.Mark) -> CGSize {
    let w = NSAttributedString(string: markText(m), attributes: [.font: markFont]).size().width + 6 + 2
    return CGSize(width: max(15, ceil(w)), height: 13)
  }
  /// draws the mark with its top-left at `p`; returns its width
  @discardableResult static func drawMark(_ m: AskModel.Mark, at p: CGPoint) -> CGFloat {
    let size = markSize(m), r = CGRect(origin: p, size: size)
    let line = m.kind == "sent" || m.kind == "summary" ? Theme.askDim : Theme.ask
    if m.kind == "drafted" { Theme.ask.setFill(); r.fill() }
    line.setStroke(); NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)).stroke()
    let ink = m.kind == "drafted" ? Theme.askInk : line
    let s = NSAttributedString(string: markText(m), attributes: [.font: markFont, .foregroundColor: ink])
    s.draw(at: CGPoint(x: r.minX + (size.width - s.size().width) / 2, y: r.minY - 1))
    return size.width
  }

  override func draw(_ dirtyRect: NSRect) {
    let n = model.asks.count, asking = model.asks.contains { model.wants($0) }
    let b = bounds
    (paneAll ? Theme.asksTileActive : Theme.asksTileBg).setFill(); b.fill()
    (asking || paneAll ? Theme.attention : Theme.asksTileBorder).setStroke(); NSBezierPath(rect: b.insetBy(dx: 0.5, dy: 0.5)).stroke()
    if asking && !paneAll && DeckAnimation.shared.on {              // M06: css body.anim-on .asks-tile.asking:not(.active): ask-pulse, 1.6 s
      let p = DeckAnimation.shared.pulse(1600)
      Tint.mix(Theme.rgb(0x8a6a1c), Theme.attention, p).setStroke(); NSBezierPath(rect: b.insetBy(dx: 0.5, dy: 0.5)).stroke()
      if p > 0.001 { Theme.rgb(0xf0b429, alpha: CGFloat(0.55 * p)).setStroke(); let ring = NSBezierPath(rect: b.insetBy(dx: CGFloat(2 * p) / 2, dy: CGFloat(2 * p) / 2)); ring.lineWidth = CGFloat(2 * p); ring.stroke() }
      DeckAnimation.shared.moving(self)
    }
    let x0 = AsksTileView.pad + 1, right = b.width - AsksTileView.pad - 1
    var y = AsksTileView.pad
    // .t-top: the glyph, "Asks", the count
    let glyph = CGRect(x: x0, y: y + 1, width: 15, height: 15)
    let gc = n > 0 ? Theme.attention : Theme.fgFaint
    if asking { gc.setFill(); glyph.fill() }
    gc.setStroke(); NSBezierPath(rect: glyph.insetBy(dx: 0.5, dy: 0.5)).stroke()
    let q = NSAttributedString(string: "?", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: asking ? Theme.rgb(0x1a1408) : gc])
    q.draw(at: CGPoint(x: glyph.midX - q.size().width / 2, y: glyph.minY))
    NSAttributedString(string: "Asks", attributes: [.font: NSFont.systemFont(ofSize: 13, weight: n > 0 ? .semibold : .medium), .foregroundColor: n > 0 ? Theme.fg : Theme.fgDim])
      .draw(at: CGPoint(x: glyph.maxX + 6, y: y))
    // a guest (another deck serves the pages): they show read-only (windows/src/sidebar.cpp, the same words)
    let toStart = model.launchWaiting, toSend = model.launchToSend, toRun = model.launchToRun
    var parts: [String] = []
    if toStart > 0 { parts.append("\(toStart) to start") }
    if toSend > 0 { parts.append("\(toSend) to send") }
    if toRun > 0 { parts.append("\(toRun) to run") }
    let toDo = !parts.isEmpty ? parts.joined(separator: " · ") : model.launches.contains { $0.str("kind") == "run" } ? "to look at" : "nothing waiting"   // (a run that failed stays until it is dismissed)
    let nRead = model.asks.filter { model.toRead($0) }.count, nAsk = n - nRead   // questions that wait, then summaries to read
    let waits = nRead == 0 ? "\(nAsk) waiting" : nAsk > 0 ? "\(nAsk) waiting · \(nRead) to read" : "\(nRead) to read"
    let countText = model.guest ? (n > 0 ? "\(waits) · read-only" : "read-only") : (n > 0 ? waits : toDo)
    let count = NSAttributedString(string: countText,
                                   attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: n > 0 ? Theme.attention : Theme.fgFaint])
    count.draw(at: CGPoint(x: right - count.size().width, y: y + 1))
    y += AsksTileView.topH
    rows.removeAll(keepingCapacity: true)
    let small = NSFont.systemFont(ofSize: 12)
    for s in model.asks.prefix(AsksTileView.maxRows) {
      let sid = s.str("sessionId"), r = CGRect(x: 0, y: y, width: b.width, height: AsksTileView.rowH)
      rows.append((sid, r))
      var x = x0 + 2
      if let m = model.mark(sid) { x += AsksTileView.drawMark(m, at: CGPoint(x: x, y: y + 2)) + 6 }
      let ab = model.abbr(s)
      if !ab.isEmpty {
        let a = NSAttributedString(string: ab, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: Theme.fgDim])
        a.draw(at: CGPoint(x: x, y: y)); x += a.size().width + 6
      }
      let age = NSAttributedString(string: model.age(s["latest"]), attributes: [.font: Theme.ageFont, .foregroundColor: Theme.fgFaint])
      age.draw(at: CGPoint(x: right - age.size().width, y: y))
      let ended = AskModel.truthy(s["ended"])
      let whereText = ended ? "session ended" : model.tileOf(sid) == nil ? "outside the deck" : ""
      let wh = NSAttributedString(string: whereText, attributes: [.font: Theme.subFont, .foregroundColor: Theme.fgFaint])
      let nameW = max(20, right - age.size().width - 6 - x - (whereText.isEmpty ? 0 : wh.size().width + 6))
      let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail
      let name = NSAttributedString(string: model.name(s), attributes: [.font: small, .foregroundColor: ended ? Theme.fgDim : Theme.fg, .paragraphStyle: p])
      name.draw(with: CGRect(x: x, y: y, width: nameW, height: AsksTileView.rowH), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
      if !whereText.isEmpty { wh.draw(at: CGPoint(x: x + min(nameW, name.size().width) + 6, y: y + 1)) }
      y += AsksTileView.rowH
    }
    // the session launch pages (windows/src/sidebar.cpp asksTile): "Start sessions: <title> (N)", newest first
    for l in model.launches.prefix(AsksTileView.maxLaunchRows) {
      rows.append((AskModel.launchPrefix + l.str("id"), CGRect(x: 0, y: y, width: b.width, height: AsksTileView.rowH)))
      let age = NSAttributedString(string: model.age(l["built"]), attributes: [.font: Theme.ageFont, .foregroundColor: Theme.fgFaint])
      age.draw(at: CGPoint(x: right - age.size().width, y: y))
      let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail
      let runs = l.str("kind") == "run", loud = runs && l.str("look") != "cleanup"   // (commands nothing has checked: red, here too)
      let lead = runs ? (loud ? "! Run commands" : "Clean up") : l.str("kind") == "send" ? "Send to sessions" : "Start sessions"   // (a page of text for sessions that already run)
      let left = l.int("waiting") ?? 0   // none to start: the page stays only for an ask that is not in, or did nothing
      let name = NSAttributedString(string: "\(lead): \(l.str("title")) (\(left > 0 ? String(left) : "look"))", attributes: [.font: small, .foregroundColor: loud ? Theme.rgb(0xff8a80) : Theme.fg, .paragraphStyle: p])
      name.draw(with: CGRect(x: x0 + 2, y: y, width: max(20, right - age.size().width - 6 - (x0 + 2)), height: AsksTileView.rowH), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
      y += AsksTileView.rowH
    }
    if let l = model.askLog.first {
      rows.append((AskModel.recent, CGRect(x: 0, y: y, width: b.width, height: AsksTileView.rowH)))
      NSAttributedString(string: "Recently answered (\(model.askLog.count))", attributes: [.font: small, .foregroundColor: Theme.fgDim]).draw(at: CGPoint(x: x0 + 2, y: y))
      let age = NSAttributedString(string: model.age(l["at"]), attributes: [.font: Theme.ageFont, .foregroundColor: Theme.fgFaint])
      age.draw(at: CGPoint(x: right - age.size().width, y: y))
      y += AsksTileView.rowH
    }
    // the board (windows/src/sidebar.cpp asksTile): its row is there once the board has a line; the palette opens an empty one
    if model.boardCount > 0 {
      rows.append((AskModel.boardRow, CGRect(x: 0, y: y, width: b.width, height: AsksTileView.rowH)))
      let nb = model.boardCount
      NSAttributedString(string: nb > 0 ? "Board (\(nb))" : "Board", attributes: [.font: small, .foregroundColor: Theme.fgDim]).draw(at: CGPoint(x: x0 + 2, y: y))
      if let last = model.boardLines.last {
        let age = NSAttributedString(string: model.age(last["at"]), attributes: [.font: Theme.ageFont, .foregroundColor: Theme.fgFaint])
        age.draw(at: CGPoint(x: right - age.size().width, y: y))
      }
    }
  }
  override func mouseDown(with event: NSEvent) {
    hoverTimer?.invalidate(); hoverTimer = nil
    let p = convert(event.locationInWindow, from: nil)
    onClick?(rows.first { $0.rect.contains(p) }?.sid)
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let t = tracking { removeTrackingArea(t) }
    let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
    addTrackingArea(t); tracking = t
  }
  override func mouseEntered(with event: NSEvent) {
    hoverTimer?.invalidate()
    hoverTimer = Timer.scheduledTimer(withTimeInterval: AsksTileView.hoverSeconds, repeats: false) { [weak self] _ in self?.onHover?() }
  }
  override func mouseExited(with event: NSEvent) { hoverTimer?.invalidate(); hoverTimer = nil }
}

// ---------------------------------------------------------------------------------------------- the test driver's zones
// Windows kind names where the thing is the same (windows/src/ui.hpp Hit): tile, new-tile, new-acct, elsewhere, past,
// tool (settings-btn), asks. `palette-btn` is this shell's own (the Windows sidebar has no such button).
extension TileListView {
  var testRows: [(id: String, title: String, rect: CGRect)] { rects.map { ($0.id, meta.tile($0.id)?.displayTitle ?? "", $0.rect) } }
}
extension SidebarView: TestZoneProviding {
  func testZones() -> [TestZone] {
    var out: [TestZone] = []
    layoutSubtreeIfNeeded()
    let visible = list.visibleRect
    for (id, title, r) in list.testRows where r.intersects(visible) {
      out.append(TestZone("tile", id, label: title, frame: list.testFrame(r.intersection(visible))))
    }
    out += TileHits.zones(list, visible: visible)                                   // M06: tile-tip
    out += list.subviews.compactMap { $0 as? GroupBarView }.flatMap { $0.testZones() }   // M10: group / divider
    if !asksTile.isHidden { out.append(TestZone("asks", "", frame: asksTile.testFrame(asksTile.bounds))) }
    if !found.isHidden { out.append(TestZone("programs", "line", label: found.stringValue, frame: found.testFrame(found.bounds), activate: { [weak self] in self?.foundClick() })) }   // release 41: the found line
    func button(_ b: NSView, _ kind: String, _ id: String, _ label: String) {
      guard let b = b as? NSButton, !b.isHidden else { return }
      out.append(TestZone(kind, id, label: label, frame: b.testFrame(b.bounds), activate: { b.performClick(nil) }))    // an NSButton tracks the mouse in a loop: a synthetic mouse-down would never return
    }
    let squares = Providers.squares(in: accounts)             // (they sit in the lines of `accounts`, 2026-12-22)
    for b in squares {                                         // the person's own squares are `new-web` / `new-program`, id = the row's
      button(b, OwnRules.isOwn(b.provider) ? "new-" + b.provider : "new-acct", b.identifier?.rawValue ?? "", b.toolTip ?? "")
    }
    out += squares.flatMap { Array($0.testZones().dropFirst()) }   // release 41: square-menu <zone>
    out += TileStrip.newWindowZones(squares.map { $0 as NSButton })     // M05
    out += TileStrip.zones(list, visible: visible)                                                 // M05: tile-action / tile-close / confirm-* / tile-pin
    out += list.codexAskZones(visible: visible)                                                    // release 41: cx-ask / cx-answer <tile> <index>
    out += Diverged.zones(list, visible: visible)                                                  // release 41: diverged <tile> <force|target|stay>
    out += RestartStrip.zones(self)                                                // M14: restart-strip / restart <act>
    out += SearchPane.zones(self)                                                  // M16: tool search-input / search-clear
    for b in tools.arrangedSubviews {
      guard let t = SidebarTools.tool(b.identifier?.rawValue ?? "") else { continue }
      button(b, t.zoneKind, t.zoneId, t.zoneLabel)
    }
    button(moreButton, "tool", "more-btn", SidebarView.moreWords)                  // fix-up 3: the "..." button (kind tool, id more-btn) while it shows
    return out
  }
}

// ---------------------------------------------------------------------------------------------- a tool button's compact face
/// A tool button that wears an SF Symbol (fix-up 3). Whoever styles it keeps setting `attributedTitle` as before (RestartStrip: its glyph
/// and colour; Groups: lit or not; PullPanels: "Elsewhere [3]"): the title is not drawn while the image is alone, its colour becomes the
/// image's tint, and a "[n]" in it becomes " n" beside the image. Without a face (`useFace` never called) it is a plain NSButton.
final class ToolFaceButton: NSButton {
  private var faceImage: NSImage?
  private var refreshing = false
  override var attributedTitle: NSAttributedString { didSet { if !refreshing { refreshFace() } } }
  override var intrinsicContentSize: NSSize {
    var s = super.intrinsicContentSize
    if faceImage != nil { s.width = max(s.width, 18); s.height = max(s.height, 15) }   // a symbol's own width is narrower than a touchable button
    return s
  }
  func useFace(_ img: NSImage, words: String) {
    faceImage = img
    image = img; imageScaling = .scaleNone
    setAccessibilityLabel(words)
    refreshFace()
  }
  private func refreshFace() {
    guard faceImage != nil else { return }
    let a = attributedTitle
    let color = (a.length > 0 ? a.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor : nil) ?? Theme.fg
    contentTintColor = color
    if let r = a.string.range(of: #"\[(\d+)\]"#, options: .regularExpression) {
      let n = String(a.string[r].dropFirst().dropLast())
      imagePosition = .imageLeading
      refreshing = true
      attributedTitle = NSAttributedString(string: " \(n)", attributes: [.font: Theme.menuFont, .foregroundColor: color])
      refreshing = false
    } else { imagePosition = .imageOnly }
    invalidateIntrinsicContentSize()
  }
}
