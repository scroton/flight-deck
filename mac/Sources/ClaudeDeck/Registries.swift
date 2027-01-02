// mac/Sources/ClaudeDeck/Registries.swift — the seven places the feature packages (audit M03-M21) plug into, so that
// each package adds a line in its OWN file and touches no shared function (audit package M01). No behaviour of its own:
// the built-ins below are what the long functions did before, moved here in the same order.
//   1. TileMenu       the tile's right-click menu: contributors by SECTION        (was DeckWindowController.sidebarMenu)
//   2. WindowKeys     the window's own keys: a chain of handlers                  (was areaWindowKey)
//   3. DeckEvents     the deck's events: handlers by event name                   (was connection(event:))
//   4. DeckPanels     panel kind -> factory (in Panels.swift)                     (was DeckPanels.make's switch)
//   5. TileFace       the tile's picture: ordered pieces, each returns its height (was SidebarView drawTile)
//   6. SidebarTools   the button row under the sidebar                            (was SidebarView.tools)
//   7. typed readers over the meta's raw JSON (DeckModel.swift: RawBacked)
// `Registries.bootstrap()` registers every built-in, once, from AppDelegate before the first window: the ORDER there is
// the order the things run / appear in. A package adds its registrations in its own `static func register…()` and one
// line at the marked place in `bootstrap`.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain). See D:\scratchdir\26-11-18 DECK NATIVE CPP\API-mac-registries\NOTES.md.
import AppKit
import DeckCoreBridge

enum Registries {
  private static var booted = false

  static func bootstrap() {
    guard !booted else { return }
    booted = true

    // ---- 1. the tile menu: rows by section (sections are in TileMenuSection's order; within one, registration order)
    TileMenu.register("ask", in: .ask, BuiltinMenu.ask)
    TileMenu.register("rename", in: .rename, BuiltinMenu.rename)
    TileMenu.register("pin", in: .pin, BuiltinMenu.pin)
    TileMenu.register("special-prompt", in: .specialPrompt, BuiltinMenu.specialPrompt)
    // .compaction (M11), .connect (M15), .model (M08), .groups (M10), .move (M05/M13): slots with no rows yet
    TileMenu.register("pause", in: .pause, BuiltinMenu.pause)
    TileMenu.register("auditors", in: .auditors, BuiltinMenu.auditors)
    TileMenu.register("layout", in: .layout, BuiltinMenu.layout)
    TileMenu.register("sleep", in: .sleep, BuiltinMenu.sleep)
    TileMenu.register("refresh", in: .refresh, BuiltinMenu.refresh)
    TileMenu.register("close", in: .close, BuiltinMenu.close)

    // ---- 2. the window's keys, asked in this order; the first to take the event wins
    WindowKeys.register("panel", BuiltinKeys.panel)                       // an open panel has the keys first
    WindowKeys.register("ask-pane-esc", BuiltinKeys.askPaneEsc)
    WindowKeys.register("chord", BuiltinKeys.chord)                       // Option + digit (F2)
    WindowKeys.register("key-action", BuiltinKeys.keyAction)              // db_key_action's table: sidebar, palette, step, zoom …
    WindowKeys.register("ask-pane-shield", BuiltinKeys.askPaneShield)     // nothing typed reaches a terminal behind the ask pane

    // ---- 3. the deck's events by name (the Windows shell handles these 15, app.cpp ~1113-1163)
    DeckEvents.on("layout:evict", BuiltinEvents.layoutEvict)
    DeckEvents.on("grid:changed", BuiltinEvents.gridChanged)
    DeckEvents.on("view:redraw-tiles", BuiltinEvents.viewRedrawTiles)
    DeckEvents.on("tiles:activate", BuiltinEvents.tilesActivate)
    DeckEvents.on("layout:leaving", BuiltinEvents.layoutLeaving)
    DeckEvents.on("asks:open", BuiltinEvents.asksOpen)
    DeckEvents.on("layout:place") { _, _ in }        // TODO(M04): placed WITHOUT selecting (a desk the on-call opened); app.cpp:1139
    DeckEvents.on("input:refused") { _, _ in }       // TODO(M07): typing refused because another screen drives; app.cpp inputRefused :1172
    DeckEvents.on("palette:open") { _, _ in }        // TODO(M16): the deck's menu accelerator for the palette; app.cpp togglePalette
    DeckEvents.on("settings:toggle") { _, _ in }     // TODO(M09): the deck's accelerator for Settings; app.cpp toggleSettings
    DeckEvents.on("sidebar:toggle") { _, _ in }      // TODO(M04): collapse / open the sidebar (the rail); app.cpp setCollapsed
    DeckEvents.on("tiles:step") { _, _ in }          // TODO(M04): step the selection by payload (±1); app.cpp stepTile
    DeckEvents.on("view:redraw") { _, _ in }         // TODO(M04): redraw the selected pane; app.cpp redrawTile
    DeckEvents.on("view:zoom") { _, _ in }           // TODO(M04): zoom the selected tile (the asks first); app.cpp zoomToggle
    DeckEvents.on("view:asks") { _, _ in }           // TODO(M04): the ask pane for the selected tile; app.cpp askPane.asksKey

    // ---- 4. panels (Panels.swift). The kinds not listed (.elsewhere, .past, .moveAll, .cloud; .asks is the ask pane)
    //         return nil and the window says "not in the Mac shell yet".
    DeckPanels.register(.palette) { PalettePanel(context: $0) }
    DeckPanels.register(.specialPrompt) { ctx in                          // 30-tiles.js renderHoldForm, for the selected Claude session
      guard let id = ctx.selected, let t = ctx.meta.tile(id), t.kind == "claude", !t.exited else { return nil }
      return SpecialPromptPanel(context: ctx, tile: t)
    }
    DeckPanels.register(.settings) { SettingsPanel(context: $0) }         // 50-settings.js (Settings.swift)

    // ---- 5. the tile's picture, top to bottom (line 1 is several pieces sharing the context's x / right cursors)
    TileFace.append(TilePiece("background", BuiltinFace.background))
    TileFace.append(TilePiece("pin", BuiltinFace.pin))
    TileFace.append(TilePiece("abbr", BuiltinFace.abbr))
    TileFace.append(TilePiece("ask-mark", BuiltinFace.askMark))
    TileFace.append(TilePiece("age", BuiltinFace.age))
    TileFace.append(TilePiece("quad", BuiltinFace.quad))
    TileFace.append(TilePiece("effort", BuiltinFace.effort))
    TileFace.append(TilePiece("title", BuiltinFace.title))               // ends line 1: returns its height
    TileFace.append(TilePiece("line2", BuiltinFace.line2))
    TileFace.append(TilePiece("state", BuiltinFace.state))
    TileFace.append(TilePiece("bars", BuiltinFace.bars))
    TileFace.append(TilePiece("message", BuiltinFace.message))
    TileFace.append(TilePiece("held", BuiltinFace.held))
    TileFace.append(TilePiece("confirm", BuiltinFace.confirm))

    // ---- 6. the tool row under the sidebar, left to right
    SidebarTools.append(SidebarTool(id: "terminal", label: ">_", zoneKind: "new-tile", zoneId: "", zoneLabel: "New terminal") { d, _ in d?.sidebarNewTerminal() })
    SidebarTools.append(SidebarTool.plain("elsewhere", "Elsewhere", zoneKind: "elsewhere", zoneId: "", zoneLabel: "Elsewhere"))
    SidebarTools.append(SidebarTool.plain("past", "Past", zoneKind: "past", zoneId: "", zoneLabel: "Past"))
    SidebarTools.append(SidebarTool.plain("palette", "\u{2318}\u{21E7}P", zoneKind: "tool", zoneId: "palette-btn", zoneLabel: "Command palette"))
    SidebarTools.append(SidebarTool.plain("settings", "Settings", zoneKind: "tool", zoneId: "settings-btn", zoneLabel: "Settings"))

    // ---- packages: one line each, in the audit's order, e.g.   TileStrip.register()   // M05
    // Each package REPLACES its own `// slot Mxx` line below with its register call(s) and touches no other line
    // here, so packages written side by side merge without a conflict (the bare `//` lines between the slots are what
    // keeps two neighbours from colliding: leave them).
    TerminalSelection.register()   // M03
    WalkAndFocus.register()   // M04
    TileStrip.register()   // M05
    TileFacePieces.register()   // M06
    RemoteDesk.register()   // M07
    Providers.register()   // M08
    //
    SettingsExtras.register()   // M09
    //
    Groups.register()   // M10
    //
    SendMany.register()   // M11
    //
    PullPanels.register()   // M12
    //
    MoveAll.register()   // M13
    //
    RestartStrip.register()   // M14
    //
    Connect.register()   // M15
    //
    SearchPane.register()   // M16
    PaletteExtras.register()   // M16
    //
    CloudDialog.register()   // M17
    //
    LocalExtras.register()   // M18
    Updater.register()       // the Mac updater's test step and dump (Updater.swift)
    //
    OwnTiles.register()      // the person's own tiles: a web page, a program (OwnTiles.swift)
    //
    // slot M20
    //
    FirstRun.register()   // M21
  }
}

// ==================================================================================================== 1. the tile menu
/// The menu's slots, top to bottom. The names follow the Windows shell's `openTileMenu` (app.cpp:4675); a slot with no
/// contributor shows nothing. A BLOCK is a run of sections between separators: a separator is drawn between two
/// consecutive blocks that both have rows. `pause` is the "Prompts" submenu, `auditors` the "Make…" one (35-groups.js).
enum TileMenuSection: CaseIterable {
  case ask            // its questions on an ask page, or its last answers read-only (first, as F7)
  case rename, pin, specialPrompt
  case compaction     // Prepare for compaction, End session (M11)
  case pause          // Pause / Pause until restart / Resume (inside Prompts)
  case auditors       // Make…, a line of its own (2027-01-01): Auditor, Chat, QB; rename, un-make, Set as child of…
  case connect        // Connect with…, Disconnect (M15)
  case model          // Model, Effort (M08)
  case layout         // Fill the window, Remove from layout, Open in a new window
  case groups         // group rows, No group, New group… (M10)
  case move           // Move… (M05 / M13)
  case sleep, refresh, close
  var block: Int {
    switch self {
    case .ask: return 0
    case .rename, .pin, .specialPrompt, .compaction, .pause, .auditors, .connect, .model: return 1
    case .layout: return 2
    case .groups: return 3
    case .move, .sleep, .refresh, .close: return 4
    }
  }
  /// the sections that sit inside a submenu of this title (merged into one row at the first one's place)
  var parent: String? { self == .pause ? "Prompts" : self == .auditors ? "Make\u{2026}" : nil }
}

/// One row of the tile menu. `submenu` set = a parent row (its `action` is ignored).
struct TileMenuRow {
  var title: String
  var action: (() -> Void)?
  var enabled = true
  var checked = false
  var tip = ""
  var submenu: [TileMenuRow]?
  var isSeparator = false
  // VERIFY: a trailing closure binds to the optional `action` after the defaulted params (TileMenuRow("Rename") { … }); if the compiler balks, label it `action:`
  init(_ title: String, enabled: Bool = true, checked: Bool = false, tip: String = "", submenu: [TileMenuRow]? = nil, action: (() -> Void)? = nil) {
    self.title = title; self.enabled = enabled; self.checked = checked; self.tip = tip; self.submenu = submenu; self.action = action
  }
  static var separator: TileMenuRow { var r = TileMenuRow(""); r.isSeparator = true; return r }
  /// a row that makes one deck call by name; a refusal is said in the window (the same as every menu call before)
  static func call(_ title: String, _ fn: String, _ args: [Any], _ c: DeckWindowController, checked: Bool = false, tip: String = "") -> TileMenuRow {
    TileMenuRow(title, checked: checked, tip: tip) { [weak c] in c?.conn.call(fn, args) { [weak c] in c?.report($0) } }
  }
}

typealias TileMenuRows = (_ tile: Tile, _ meta: DeckMeta, _ controller: DeckWindowController) -> [TileMenuRow]

enum TileMenu {
  struct Contributor { let name: String; let section: TileMenuSection; let rows: TileMenuRows }
  // VERIFY: the registries are `static var`s touched on the main thread only (Package.swift is Swift 5 mode; Swift 6 mode would flag them)
  private(set) static var contributors: [Contributor] = []
  /// Several contributors may share a section: they run in registration order.
  static func register(_ name: String, in section: TileMenuSection, _ rows: @escaping TileMenuRows) {
    contributors.append(Contributor(name: name, section: section, rows: rows))
  }

  static func build(tile t: Tile, meta: DeckMeta, controller c: DeckWindowController) -> NSMenu {
    var flat: [(block: Int, row: TileMenuRow)] = []
    var parentAt: [String: Int] = [:]
    for section in TileMenuSection.allCases {
      let rows = contributors.filter { $0.section == section }.flatMap { $0.rows(t, meta, c) }
      if rows.isEmpty { continue }
      if let p = section.parent {
        if let i = parentAt[p] { flat[i].row.submenu = (flat[i].row.submenu ?? []) + rows }
        else { parentAt[p] = flat.count; flat.append((section.block, TileMenuRow(p, submenu: rows))) }
      } else {
        for r in rows { flat.append((section.block, r)) }
      }
    }
    let m = NSMenu(); m.autoenablesItems = false
    var last = -1
    for (block, row) in flat {
      if last >= 0 && block != last { m.addItem(.separator()) }
      last = block
      m.addItem(item(row))
    }
    return m
  }

  private static func item(_ row: TileMenuRow) -> NSMenuItem {
    if row.isSeparator { return NSMenuItem.separator() }   // VERIFY: NSMenuItem.separator() (macOS 10.x+)
    let i = NSMenuItem(title: row.title, action: nil, keyEquivalent: "")
    if let sub = row.submenu {
      let sm = NSMenu(title: row.title); sm.autoenablesItems = false
      for r in sub { sm.addItem(item(r)) }
      i.submenu = sm
    } else if let run = row.action {
      i.action = #selector(TileMenuRunner.fire(_:)); i.target = TileMenuRunner.shared; i.representedObject = TileMenuAction(run)
    }
    i.state = row.checked ? .on : .off; i.isEnabled = row.enabled
    if !row.tip.isEmpty { i.toolTip = row.tip }
    return i
  }
}

/// menu items hold their target weakly: one long-lived object runs every row (the test driver's `run` sends the same action)
/// VERIFY: NSMenuItem.target is weak (so `shared` is what keeps it alive); TestHooks.run's NSApp.sendAction(action, to: target, from: item) reaches `fire`
final class TileMenuRunner: NSObject {
  static let shared = TileMenuRunner()
  @objc func fire(_ s: Any?) { ((s as? NSMenuItem)?.representedObject as? TileMenuAction)?.run() }
}
final class TileMenuAction: NSObject {
  let run: () -> Void
  init(_ run: @escaping () -> Void) { self.run = run }
}

/// today's rows, in today's order (the old DeckWindowController.sidebarMenu)
enum BuiltinMenu {
  /// 35-groups.js + 49-asks.js askMenuItem: its questions, or its last answers read-only
  static func ask(_ t: Tile, _ meta: DeckMeta, _ c: DeckWindowController) -> [TileMenuRow] {
    guard let a = c.askPane.menuItem(tileId: t.id) else { return [] }
    return [TileMenuRow(a.label, action: a.run)]
  }
  static func rename(_ t: Tile, _ meta: DeckMeta, _ c: DeckWindowController) -> [TileMenuRow] {
    let id = t.id
    return [TileMenuRow("Rename") { [weak c] in c?.beginRename(id) }]
  }
  static func pin(_ t: Tile, _ meta: DeckMeta, _ c: DeckWindowController) -> [TileMenuRow] {
    let id = t.id
    return [TileMenuRow(t.pinned ? "Unpin" : "Pin") { [weak c] in    // the tile as it is when clicked, not when the menu was built
      c?.conn.call("pin", [id, !(c?.areaTile(id)?.pinned ?? false)]) { [weak c] in c?.report($0) }
    }]
  }
  /// the Special prompt (35-groups.js; no longer a button on the strip, 2026-11-23): the form (SpecialPrompt.swift)
  static func specialPrompt(_ t: Tile, _ meta: DeckMeta, _ c: DeckWindowController) -> [TileMenuRow] {
    guard t.kind == "claude" && !t.exited else { return [] }
    let id = t.id
    return [TileMenuRow("Special prompt\u{2026}") { [weak c] in c?.openSpecialPrompt(id) }]
  }
  /// Pause / Pause until restart / Resume, each a submenu of the four reasons (Pause.swift; lib/pause.js; the tick on a
  /// Resume row = what the tile was paused for)
  static func pause(_ t: Tile, _ meta: DeckMeta, _ c: DeckWindowController) -> [TileMenuRow] {
    Pause.items(t).map { p in
      TileMenuRow(p.label, tip: p.hint, submenu: p.sub.map { TileMenuRow.call($0.label, $0.fn, $0.args, c, checked: $0.checked, tip: p.hint) })
    }
  }
  /// the auditors and their children (Prompts.swift; Make… a submenu of the three roles, "Set as child of…" one of the auditors, the tick = its auditor now)
  static func auditors(_ t: Tile, _ meta: DeckMeta, _ c: DeckWindowController) -> [TileMenuRow] {
    func row(_ a: Auditors.Item) -> TileMenuRow {
      switch a.act {
      case .call(let fn, let args): return TileMenuRow.call(a.label, fn, args, c, tip: a.hint)
      case .name(let tileId, let initial, let role): return TileMenuRow(a.label, tip: a.hint) { [weak c] in c?.askAuditorName(tileId, initial: initial, role: role) }
      case .sub(let subs): return TileMenuRow(a.label, tip: a.hint, submenu: subs.map { TileMenuRow.call($0.label, $0.fn, $0.args, c, checked: $0.checked, tip: a.hint) })
      case .make(let items): return TileMenuRow(a.label, tip: a.hint, submenu: items.map(row))
      }
    }
    // (the line these rows stand in is "Make…" itself: the roles are its first rows, not a second menu of that name)
    return Auditors.items(t, meta.tiles, hasRoles: meta.hasAuditorRoles, flat: false).flatMap { (a: Auditors.Item) -> [TileMenuRow] in
      if case .make(let roles) = a.act { return roles.map(row) }
      return [row(a)]
    }
  }
  /// F1-F3 without the keyboard or a drag
  static func layout(_ t: Tile, _ meta: DeckMeta, _ c: DeckWindowController) -> [TileMenuRow] {
    let id = t.id
    let all = c.layout.grid.rows * c.layout.grid.cols
    let cells = c.layout.cells(of: id)
    return [
      TileMenuRow("Fill the window", checked: cells.count == all) { [weak c] in
        if let c = c { c.place(id, cells: Array(1...(c.layout.grid.rows * c.layout.grid.cols))) }
      },
      TileMenuRow("Remove from layout", enabled: !cells.isEmpty) { [weak c] in c?.layout.unplace(id); c?.sendLayout() },
      // a second remote desk is unsupported (PROTOCOL.md)
      TileMenuRow("Open in a new window", enabled: c.conn.isLocal) { [weak c] in c?.owner?.openWindow(holding: id, at: nil) },
    ]
  }
  static func sleep(_ t: Tile, _ meta: DeckMeta, _ c: DeckWindowController) -> [TileMenuRow] {
    guard !t.isShell, !OwnRules.isOwn(t.kind) else { return [] }
    let id = t.id
    return [TileMenuRow(t.asleep ? "Wake" : "Sleep") { [weak c] in
      c?.conn.call(c?.areaTile(id)?.asleep == true ? "wakeTile" : "sleepTile", [id]) { [weak c] in c?.report($0) }
    }]
  }
  static func refresh(_ t: Tile, _ meta: DeckMeta, _ c: DeckWindowController) -> [TileMenuRow] {
    guard !t.isShell, !OwnRules.isOwn(t.kind) else { return [] }   // (an own tile's: "Reload …" / "Start … again", OwnTiles.swift)
    return [TileMenuRow.call("Refresh", "refreshTile", [t.id], c)]
  }
  static func close(_ t: Tile, _ meta: DeckMeta, _ c: DeckWindowController) -> [TileMenuRow] {
    let id = t.id
    let words = t.kind == "web" ? "Remove the tile" : t.kind == "program" ? "Close the tile" : t.isShell ? "Close" : "Close session\u{2026}"
    return [TileMenuRow(words) { [weak c] in c?.sidebar.list.askClose(id) }]
  }
}

// ==================================================================================================== 2. the window's keys
enum WindowKeyResult {
  case taken      // used: the key goes no further
  case pass       // not this handler's: ask the next
  case leave      // not used, and no later handler is asked either: the terminal area gets the key
}

/// What a handler needs of one key-down. `action` is the core's key table's answer (lib/platform.js keyAction).
struct WindowKeyContext {
  let event: NSEvent
  let controller: DeckWindowController
  let flags: NSEvent.ModifierFlags
  let mods: Int32
  let key: String
  init(_ event: NSEvent, _ controller: DeckWindowController) {
    self.event = event; self.controller = controller
    let f = event.modifierFlags; flags = f
    var m: Int32 = 0
    if f.contains(.shift) { m |= DB_MOD_SHIFT }; if f.contains(.option) { m |= DB_MOD_ALT }
    if f.contains(.control) { m |= DB_MOD_CTRL }; if f.contains(.command) { m |= DB_MOD_META }
    mods = m
    var k = event.charactersIgnoringModifiers ?? ""
    if event.keyCode == 36 || event.keyCode == 76 { k = "Enter" }
    key = k
  }
  // VERIFY: db_key_action's pointer is copied at once, as areaWindowKey did (it is read on every access here: one call per `action`)
  var action: String { String(cString: db_key_action("darwin", key, "", mods)) }
}

typealias WindowKeyHandler = (WindowKeyContext) -> WindowKeyResult

enum WindowKeys {
  private(set) static var handlers: [(name: String, run: WindowKeyHandler)] = []
  /// appended; or put before / after a handler already registered by that name (appended if there is none)
  static func register(_ name: String, before other: String? = nil, after: String? = nil, _ run: @escaping WindowKeyHandler) {
    let entry = (name: name, run: run)
    if let o = other, let i = handlers.firstIndex(where: { $0.name == o }) { handlers.insert(entry, at: i) }
    else if let o = after, let i = handlers.firstIndex(where: { $0.name == o }) { handlers.insert(entry, at: i + 1) }
    else { handlers.append(entry) }
  }
  /// true = the window used the key (the area never sees it)
  static func run(_ event: NSEvent, _ c: DeckWindowController) -> Bool {
    let ctx = WindowKeyContext(event, c)
    for h in handlers {
      switch h.run(ctx) {
      case .taken: return true
      case .leave: return false
      case .pass: continue
      }
    }
    return false
  }
}

/// today's areaWindowKey body, split at its early returns
enum BuiltinKeys {
  /// an open panel has every key; Esc closes it. A key it does not use is not offered to anything else.
  static func panel(_ k: WindowKeyContext) -> WindowKeyResult {
    let c = k.controller
    guard let p = c.panel else { return .pass }
    if k.event.keyCode == 53 { c.closePanel(); return .taken }
    return p.handleKey(k.event) ? .taken : .leave
  }
  static func askPaneEsc(_ k: WindowKeyContext) -> WindowKeyResult { k.controller.askPane.key(k.event) ? .taken : .pass }
  static func chord(_ k: WindowKeyContext) -> WindowKeyResult {
    let f = k.flags
    return f.contains(.option) && !f.contains(.command) && !f.contains(.control) && k.controller.chordDown(k.event) ? .taken : .pass
  }
  static func keyAction(_ k: WindowKeyContext) -> WindowKeyResult {
    let c = k.controller
    switch k.action {
    case "sidebar": c.toggleSidebar()
    case "palette": c.showPanel(.palette)
    case "fullscreen": c.window.toggleFullScreen(nil)
    case "prev": c.step(-1)
    case "next": c.step(1)
    case "settings": c.toggleSettings()
    case "redraw": if let s = c.selected { c.redraw(s) }
    case "zoom": WalkAndFocus.zoomKey(c)                              // the asks first (25-layout.js): it closes the every-session view
    case "asks": WalkAndFocus.asksKey(c)                              // (both: two quick ones end on the grid, WalkAndFocus.areaStep)
    case "devtools": break                                            // Electron's; nothing to open here
    default: return .pass
    }
    return .taken
  }
  /// while the ask pane is open nothing typed reaches a terminal behind it (49-asks.js); the page's own keys (a text box,
  /// Cmd+C / Cmd+V in it) are the web view's: it is the first responder then, not the area. Cmd keys go on to the menu
  /// bar (Cmd+Q, Cmd+W); a paste into the terminal is refused in areaSend.
  static func askPaneShield(_ k: WindowKeyContext) -> WindowKeyResult {
    let c = k.controller
    return c.askPane.isOpen && c.window.firstResponder === c.area && !k.flags.contains(.command) ? .taken : .pass
  }
}

// ==================================================================================================== 3. the deck's events
typealias DeckEventHandler = (_ controller: DeckWindowController, _ payload: Any?) -> Void

enum DeckEvents {
  private static var table: [String: [DeckEventHandler]] = [:]
  /// Several handlers per name are allowed; all are called, in registration order.
  static func on(_ name: String, _ run: @escaping DeckEventHandler) { table[name, default: []].append(run) }
  static func dispatch(_ name: String, payload: Any?, from c: DeckWindowController) { for h in table[name] ?? [] { h(c, payload) } }
  static var names: [String] { table.keys.sorted() }
}

/// the six cases connection(event:) had
enum BuiltinEvents {
  static func layoutEvict(_ c: DeckWindowController, _ payload: Any?) {      // another window of the deck took these
    if !c.conn.isLocal { return }                                            // a remote: ignored, what the deck's own windows show takes nothing from it (M07)
    for id in payload as? [String] ?? [] { c.layout.unplace(id) }
    c.relayout()
  }
  static func gridChanged(_ c: DeckWindowController, _ payload: Any?) {      // every layout was cleared by the deck
    let g = payload as? JSONObject ?? [:]
    if !c.conn.isLocal { RemoteDesk.regrid(c, rows: g.int("rows") ?? 2, cols: g.int("cols") ?? 2); return }    // a remote: the shape is taken, its own layout re-fitted (M07)
    c.layout.clear(); c.layout.regrid(rows: g.int("rows") ?? 2, cols: g.int("cols") ?? 2); c.zoomed = nil
    c.relayout()
  }
  static func viewRedrawTiles(_ c: DeckWindowController, _ payload: Any?) {  // the deck's own redraw once the restore is over (core D::redrawTiles):
    for id in payload as? [String] ?? [] where c.panes[id] != nil && !CloudPanes.isWeb(c, id) { c.redraw(id) }   // the same as clicking each pane's name (a web page is not loaded again)
  }
  static func tilesActivate(_ c: DeckWindowController, _ payload: Any?) {    // a clicked toast
    if let id = payload as? String { c.activate(id) }
  }
  static func layoutLeaving(_ c: DeckWindowController, _ payload: Any?) {
    let o = payload as? JSONObject ?? [:]
    var s = c.leavingIds; if o.bool("on") { s.insert(o.str("id")) } else { s.remove(o.str("id")) }
    c.leavingIds = s; c.area.setLeaving(s)
  }
  static func asksOpen(_ c: DeckWindowController, _ payload: Any?) {         // a clicked new-ask toast (core/deck/deck_parity.cpp)
    let o = payload as? JSONObject ?? [:]
    c.askPane.onAskOpen(sessionId: o.str("sessionId"), tileId: o.str("tileId"))
  }
}

// ==================================================================================================== 5. the tile's face
/// What a piece draws with. A class so a piece can move the cursors for the pieces after it: `x` is where line 1's
/// left side continues (the title starts there), `right` where its right side ends (inwards from the edge), `y` the
/// top of the next row (the loop adds each piece's returned height).
final class TileFaceContext {
  let list: TileListView                 // selected / hover / placed / askMarks / renaming / confirming and the text helpers
  let tile: Tile
  let rect: CGRect                       // the whole tile
  let inner: CGRect                      // the tile less its padding
  let dim: CGFloat                       // 0.45 for an asleep tile
  var x: CGFloat, y: CGFloat, right: CGFloat
  var meta: DeckMeta { list.meta }
  init(list: TileListView, tile: Tile, rect: CGRect) {
    self.list = list; self.tile = tile; self.rect = rect
    inner = rect.insetBy(dx: Theme.tilePadX + 1, dy: Theme.tilePadY + 1)
    x = inner.minX; y = inner.minY; right = inner.maxX
    dim = tile.asleep ? 0.45 : 1
  }
}

/// One thing drawn on a tile. `draw` returns the height it used (0 for a mark or a tint drawn over the others).
struct TilePiece {
  let name: String
  let draw: (TileFaceContext) -> CGFloat
  init(_ name: String, _ draw: @escaping (TileFaceContext) -> CGFloat) { self.name = name; self.draw = draw }
}

enum TileFace {
  private(set) static var pieces: [TilePiece] = []
  static func append(_ p: TilePiece) { pieces.append(p) }
  /// a name that is not there appends (and says so in the log): a package must not stop the deck from starting
  static func insert(_ p: TilePiece, before name: String) {
    guard let i = pieces.firstIndex(where: { $0.name == name }) else { NSLog("TileFace.insert: no piece \(name)"); pieces.append(p); return }
    pieces.insert(p, at: i)
  }
  static func insert(_ p: TilePiece, after name: String) {
    guard let i = pieces.firstIndex(where: { $0.name == name }) else { NSLog("TileFace.insert: no piece \(name)"); pieces.append(p); return }
    pieces.insert(p, at: i + 1)
  }
  static func draw(_ t: Tile, _ r: CGRect, in list: TileListView) {
    let c = TileFaceContext(list: list, tile: t, rect: r)
    for p in pieces where !TileStrip.hides(piece: p.name) { let h = p.draw(c); c.y += h }   // M05: the bars / messages toggles skip their pieces    // VERIFY: drawn from TileListView.draw (flipped view: y grows downwards, as drawTile's did)
  }
  /// M06: a piece takes the place of the one with its name (the builtin quad / effort / bars / abbr); an unknown name appends and says so
  static func replace(_ name: String, with p: TilePiece) {
    guard let i = pieces.firstIndex(where: { $0.name == name }) else { NSLog("TileFace.replace: no piece \(name)"); pieces.append(p); return }
    pieces[i] = p
  }
  static var names: [String] { pieces.map { $0.name } }
}

/// the old SidebarView drawTile, piece by piece, in its order (style.css .tile and its parts)
enum BuiltinFace {
  static func background(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile, r = c.rect, l = c.list
    let active = t.id == l.selected
    (active ? Theme.tileActive : (l.hover == t.id ? Theme.tileHover : Theme.tile)).setFill(); r.fill()
    if active || t.attention { (t.attention ? Theme.attention : Theme.tileActiveBorder).setStroke(); NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)).stroke() }
    return 0
  }
  static func pin(_ c: TileFaceContext) -> CGFloat {
    let r = c.rect
    if c.tile.pinned { Theme.fgDim.setFill(); NSBezierPath(ovalIn: CGRect(x: r.minX + 1, y: r.minY + 1, width: 5, height: 5)).fill() }      // .t-pin (the glyph itself: PARITY)
    return 0
  }
  static func abbr(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile
    let a = c.list.abbr(t)
    if !a.isEmpty {
      let s = NSAttributedString(string: a, attributes: [.font: Theme.abbrFont, .foregroundColor: (t.busy ? Theme.green : Theme.fgDim).withAlphaComponent(c.dim)])
      s.draw(at: CGPoint(x: c.x, y: c.y + 1)); c.x += s.size().width + 6
    }
    return 0
  }
  static func askMark(_ c: TileFaceContext) -> CGFloat {
    if let m = c.list.askMarks[c.tile.id] { c.x += AsksTileView.drawMark(m, at: CGPoint(x: c.x, y: c.y + 3)) + 6 }   // .t-ask: questions on an ask page
    return 0
  }
  /// right side of line 1, from the edge inwards: age, the placed mark, the effort tag
  static func age(_ c: TileFaceContext) -> CGFloat {
    let age = NSAttributedString(string: c.list.ageText(c.tile), attributes: [.font: Theme.ageFont, .foregroundColor: Theme.fgDim])
    c.right -= age.size().width; age.draw(at: CGPoint(x: c.right, y: c.y + 2)); c.right -= 6
    return 0
  }
  static func quad(_ c: TileFaceContext) -> CGFloat {
    if c.list.placed.contains(c.tile.id) {                     // .t-quad: where it sits (drawn as one 11 px mark in this draft)
      Theme.fgDim.setStroke(); NSBezierPath(rect: CGRect(x: c.right - 11, y: c.y + 4, width: 10, height: 10)).stroke(); c.right -= 17
    }
    return 0
  }
  static func effort(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile
    if !t.effort.isEmpty {
      let e = NSAttributedString(string: t.effort, attributes: [.font: Theme.effortFont, .foregroundColor: c.list.effortColor(t)])
      let w = e.size().width + 8
      Theme.rgb(0x2e2e2e).setStroke(); NSBezierPath(rect: CGRect(x: c.right - w + 0.5, y: c.y + 2.5, width: w - 1, height: 13)).stroke()
      e.draw(at: CGPoint(x: c.right - w + 4, y: c.y + 2)); c.right -= w + 6
    }
    return 0
  }
  static func title(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile, l = c.list
    let title = l.titleAttr(t)
    let tw = l.titleWidth(t, c.rect.width)
    let th = ceil(max(title.boundingRect(with: CGSize(width: tw, height: 400), options: [.usesLineFragmentOrigin]).height, 14 * 1.25))
    if l.renaming != t.id { title.draw(with: CGRect(x: c.x, y: c.y, width: tw, height: th), options: [.usesLineFragmentOrigin]) }
    return th + 1
  }
  /// line 2 (.t-sub): the account's name, the status words, which window holds it (R5)
  /// sidebar.cpp tile() statusText for a Claude, cloud or shell tile, in its order (audit B8): open elsewhere / in the other deck
  /// (the same-session guard), an account no longer in Settings (meta accountGone), exited with its code, no cloud session
  /// made, asleep, waiting for you, starting / making the cloud session, archived
  static func statusWords(_ t: Tile) -> String {
    let cloud = t.kind == "cloud"
    if t.exited && !t.str("elsewhere").isEmpty { return t.str("elsewhere") == "deck" ? "open in the other deck" : "open elsewhere" }
    if t.exited, let gone = t.raw["accountGone"] as? JSONObject { return "account \(gone.str("id")) is not in Settings" }
    if t.exited {
      if let run = t.raw["oneRun"] as? JSONObject { return run.str("word") }   // a page's commands ran in it (core/deck/deck_run.cpp)
      if cloud && t.str("cloudId").isEmpty { return "no cloud session made" }
      return (t.exitCode ?? 0) == 0 ? "exited" : "exited (\(t.exitCode ?? 0))"
    }
    if t.asleep { return "asleep" }
    if t.waiting || t.status == "waiting" { return "waiting for you" }
    if t.status == "starting" { return cloud ? "making the cloud session" : "starting" }
    if t.status == "archived" { return "archived" }
    return ""
  }
  static func line2(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile, l = c.list
    let own = OwnRules.isOwn(t.kind)                           // a web page or a program of this Mac: no account
    var sub = own ? "" : t.isShell ? "terminal" : (c.meta.account(t.account)?.label ?? t.account)
    let pw = Pause.words(t)                                    // Pause / Resume (Pause.swift; 30-tiles.js): the deck's word first
    if !pw.isEmpty { sub += " · " + pw }
    let words = statusWords(t)                                 // release 41 (audit B8): sidebar.cpp statusText's words
    if !words.isEmpty { sub += " · " + words }
    if own {                                                   // what is wrong with it (meta ownProblem), else its status words
      sub = t.str("ownProblem").isEmpty ? words : t.str("ownProblem")
    }
    if let w = t.inWindow, w != l.windowIndex { sub += (sub.isEmpty ? "" : " · ") + "in window \(w + 1)" }
    NSAttributedString(string: sub, attributes: [.font: Theme.subFont, .foregroundColor: Theme.fgDim]).draw(at: CGPoint(x: c.inner.minX, y: c.y - 1))
    return 12
  }
  /// line 3 (.t-state): where the conversation stands
  /// ui.hpp stateLineTip (parity A4, release 41): resting on the state line says it whole, with what it is
  static func stateLineTip(_ t: Tile) -> String {
    if t.state.isEmpty { return "" }
    let working = (t.busy || t.status == "busy") && t.stateFrom == "latest"
    return (t.stateNeedsYou ? "Needs you" : t.stateFrom == "waiting" ? "Waiting on" : t.stateFrom == "recap" ? "Recap" : working ? "Working on" : "Last message") + ": " + t.state
  }
  static func state(_ c: TileFaceContext) -> CGFloat {
    guard let s = c.list.stateAttr(c.tile) else { return 0 }
    let sh = c.list.stateHeight(s, c.inner.width)
    let r = CGRect(x: c.inner.minX, y: c.y + 2, width: c.inner.width, height: sh)
    s.draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    let tip = stateLineTip(c.tile)
    if !tip.isEmpty { TileHits.add(c.list, c.tile.id, "state", r, tip) }   // (a tile-tip zone: `dump zones` says it)
    return 1 + 1 + sh + 2
  }
  /// .t-bars: session and week (lib/usage.js: used 0-100)
  static func bars(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile
    guard !t.isShell else { return 0 }
    let u = c.meta.usage.obj(t.account)
    var y = c.y + 2
    for key in ["session", "week"] {
      let track = CGRect(x: c.inner.minX, y: y, width: c.inner.width, height: 4)
      Theme.track.withAlphaComponent(c.dim).setFill(); track.fill()
      if let used = u.obj(key).double("used") {
        let f = max(0, min(100, used)) / 100
        c.list.ramp(f).withAlphaComponent(c.dim).setFill(); CGRect(x: track.minX, y: track.minY, width: track.width * CGFloat(f), height: 4).fill()
      }
      y += 4 + 3
    }
    return 2 + 4 + 3 + 4 + 1                                   // = the old `y -= 3; y += 1` (and height()'s .t-bars term)
  }
  static func message(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile
    guard !t.lastText.isEmpty else { return 0 }
    let m = c.list.messageAttr(t), mh = min(ceil(m.boundingRect(with: CGSize(width: c.inner.width, height: 400), options: [.usesLineFragmentOrigin]).height), ceil(Theme.subFont.pointSize * 1.3) * 3)
    m.draw(with: CGRect(x: c.inner.minX, y: c.y + 1, width: c.inner.width, height: mh), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    return 1 + mh
  }
  /// .t-held: under the message (anchored to the tile's bottom, so it takes no height from the cursor)
  static func held(_ c: TileFaceContext) -> CGFloat { c.list.drawHeld(c.tile, c.rect); return 0 }
  /// the confirm row: the danger button, Cancel, the question
  static func confirm(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile
    guard c.list.confirming == t.id else { return 0 }
    let row = c.list.confirmRects(c.rect)
    Theme.danger.setFill(); row.yes.fill(); Theme.btn.setFill(); row.no.fill()
    NSAttributedString(string: "Close", attributes: [.font: Theme.menuFont, .foregroundColor: NSColor.white]).draw(at: CGPoint(x: row.yes.minX + 8, y: row.yes.minY + 3))
    NSAttributedString(string: "Cancel", attributes: [.font: Theme.menuFont, .foregroundColor: Theme.fg]).draw(at: CGPoint(x: row.no.minX + 8, y: row.no.minY + 3))
    NSAttributedString(string: t.isShell ? "Close this terminal?" : "Close this session?", attributes: [.font: Theme.menuFont, .foregroundColor: Theme.fgDim]).draw(at: CGPoint(x: row.no.maxX + 8, y: row.no.minY + 3))
    return 0
  }
}

// ==================================================================================================== 6. the tool row
/// One button of the row under the sidebar. `zoneKind` / `zoneId` / `zoneLabel` are what the test driver's `dump zones`
/// prints for it (Windows kind names where the thing is the same: windows/src/ui.hpp Hit). An empty `tooltip` sets none.
struct SidebarTool {
  let id: String                         // the button's identifier
  let label: String                      // its text
  var tooltip = ""
  let zoneKind: String, zoneId: String, zoneLabel: String
  /// the compact face: an SF Symbol name (SidebarTool.symbols, ONE table); the word (`zoneLabel`) is then its tooltip and its
  /// accessibility label. nil, or a name this macOS does not have: the button keeps its word (SidebarTool.image returns nil).
  var symbol: String?
  /// the sidebar's delegate (the window controller) and the button
  let action: (SidebarDelegate?, NSButton) -> Void
  init(id: String, label: String, tooltip: String = "", zoneKind: String, zoneId: String, zoneLabel: String, symbol: String? = nil, action: @escaping (SidebarDelegate?, NSButton) -> Void) {
    self.id = id; self.label = label; self.tooltip = tooltip; self.zoneKind = zoneKind; self.zoneId = zoneId; self.zoneLabel = zoneLabel; self.action = action
    self.symbol = symbol ?? SidebarTool.symbols[id]
  }
  /// every tool's symbol, by the tool's id (the windows/ row is icons too). A tool that is not here keeps its word.
  // VERIFY: each of these names exists on the macOS 13+ SF Symbols set (NSImage(systemSymbolName:) returns nil for one that does not: the word stays)
  static let symbols: [String: String] = [
    "terminal": "terminal", "elsewhere": "tray.and.arrow.down", "past": "clock.arrow.circlepath", "groups": "folder",
    "msgs": "text.bubble", "bars": "chart.bar", "sendmany": "paperplane", "drive": "steeringwheel", "restart": "arrow.clockwise",
    "moveall": "arrow.left.arrow.right", "search": "magnifyingglass", "palette": "command", "settings": "gearshape",
    "tools-more": "ellipsis",
  ]
  /// the symbol as a template image for a tool button; nil when there is none or the name is not a symbol here
  static func image(_ name: String?, _ words: String) -> NSImage? {
    guard let name = name, !name.isEmpty, let img = NSImage(systemSymbolName: name, accessibilityDescription: words) else { return nil }
    return img.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)) ?? img
  }
  /// a button the window's `sidebarTool(name, from:)` answers by id (palette, settings, elsewhere, past)
  static func plain(_ id: String, _ label: String, zoneKind: String, zoneId: String, zoneLabel: String) -> SidebarTool {
    SidebarTool(id: id, label: label, zoneKind: zoneKind, zoneId: zoneId, zoneLabel: zoneLabel) { d, b in d?.sidebarTool(id, from: b) }
  }
}

enum SidebarTools {
  private(set) static var all: [SidebarTool] = []
  static func append(_ t: SidebarTool) { all.append(t) }
  /// a name that is not there appends
  static func insert(_ t: SidebarTool, before id: String) { all.insert(t, at: all.firstIndex(where: { $0.id == id }) ?? all.count) }
  static func tool(_ id: String) -> SidebarTool? { all.first { $0.id == id } }
}
