// mac/Sources/ClaudeDeck/WalkAndFocus.swift — the window's own behaviour around the grid (audit package M04): the F11 / F12
// walk as a PREVIEW (commit, Esc), the leaving mark sent to the other window, the selected empty slot, a new session in the
// first empty region, the zoom (and its refusal note), the letter block and the bare digits while the chrome has the keys,
// the focus model, the selection rule, the drop's zone and growing labels, the collapsed rail, the window title's suffix,
// the redraw a pane gives itself (400 ms after its rectangle changed; 2.5 s / 1.5 s after a session came up), the name's
// green flash, and the deck's own view events.
// Plugs in through Registries.swift (window keys, deck events) with `WalkAndFocus.register()`; the few lines it needs in
// DeckWindowController.swift / TerminalAreaView.swift are each a call into this file (marked `// M04`). Its per-window
// state hangs on the controller as an associated object (`c.m04`), so no shared class gains a stored property.
// The Shift tap is ShiftTap.swift.
// Windows counterpart: windows/src/app.cpp — stepPreview* :1707-1739, paneTaken :1744, layoutAdopt/placeNew :1769-1815,
// zoomToggle/stepTile :1817-1840, updateTitle :1865, windowKey :4840, onKeyDown :4905, chord/letterCell :4876-4898, the
// drop :5685-5782, the rail :2138, queuePaneRedraw :1476. JS mirrored: renderer/js/25-layout.js, 85-focus.js,
// 20-terminals.js (queuePaneRedraw, markStarting, redrawTile), 30-tiles.js (the name click).
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
import AppKit
import DeckCoreBridge
import ObjectiveC

// ---------------------------------------------------------------------------------------------- two quick presses
/// core/input/zoomtwice.hpp, the same rule in Swift (0.9.18). Two things fill the whole terminal area: an ask screen and a
/// zoomed pane. A press that went from one to the other (A to B), and a second within 0.8 s that brings A back, goes to the
/// grid instead: the screen shut AND the zoom off. A quick second press that goes anywhere else is a press of its own.
struct ZoomTwice {
  static let quickMs: Int64 = 800
  var moved = false
  var at: Int64 = 0
  var from = ""                               // what the moving press left (the A of A, B, A); "" unless moved
  /// asked BEFORE a press acts: is it right behind a press that went from one such thing to another?
  func armed(_ t: Int64) -> Bool { moved && t >= at && t - at <= ZoomTwice.quickMs }
  /// the same press AFTER it acted: true = it brought back what the first press left; go to the grid. The pair is used up.
  mutating func back(_ was: Bool, after: String) -> Bool {
    let yes = was && !from.isEmpty && after == from
    if yes { moved = false; from = "" }
    return yes
  }
  /// a press that was not `back`, after it acted: what filled the area before it, and what fills it now ("" = the grid)
  mutating func pressed(_ t: Int64, before: String, after: String) {
    moved = !before.isEmpty && !after.isEmpty && before != after
    at = t
    from = moved ? before : ""
  }
}

// ---------------------------------------------------------------------------------------------- per-window state
private var m04StateKey: UInt8 = 0

final class M04State {
  // the walk (25-layout.js stepSnap): the layout as JSON, the selection and the empty slot from before the first step
  var snapJSON: String?
  var snapLayout: GridLayout?                 // the same snapshot as a layout, to ask where a tile WAS
  var snapActive: String?
  var snapSlot: [Int] = []
  var leavingElsewhere: String?               // a tile another window holds, shown here by the walk: that window marks its pane
  var walkLeaving: [Int] = []                 // the cells the stepped-to session left, uncommitted (the leaving mark)
  var emptySlot: [Int] = []                   // 25-layout.js state.emptySlot
  var areaTwice = ZoomTwice()                 // the zoom key, the asks key, a click on the asks tile: two quick ones end on the grid (areaStep)
  var chromeKeys = false                      // 85-focus.js: the deck's chrome has the keyboard (false = the shown terminal has it)
  var lastSelected: String?
  var flashId: String?
  var flashTimer: Timer?
  var rectKey: [String: String] = [:]         // 25-layout.js paneRectKey
  var redrawQueue = Set<String>(), redrawOwed = Set<String>()
  var redrawDelay = 0.0
  var redrawTimer: Timer?
  var startPending = Set<String>(), altPending = Set<String>(), known = Set<String>()
  var metaSeen = false
  var nameClick: Timer?
  var restored = false                        // the remembered sidebar state has been applied
  let tap = ShiftTapState()
  var overlay: WalkOverlayView?
  var rail: RailView?
}

extension DeckWindowController {
  var m04: M04State {
    if let s = objc_getAssociatedObject(self, &m04StateKey) as? M04State { return s }
    let s = M04State()
    objc_setAssociatedObject(self, &m04StateKey, s, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)   // VERIFY: the global's address as the key (a Swift `&` on a private var) is accepted as UnsafeRawPointer
    return s
  }
}

extension GridLayout {
  // VERIFY: db_layout_json's pointer is the layout's own scratch string, valid until the next call on it; copied at once
  var jsonText: String { String(cString: db_layout_json(handle)) }
  var fullSet: [Int] { let g = grid; return Array(1...max(1, g.rows * g.cols)) }
  var takenCells: Set<Int> { Set(ids.flatMap { cells(of: $0) }) }
  /// Layout.isLegal: the set is exactly its own bounding rectangle
  func isRect(_ set: [Int]) -> Bool {
    guard !set.isEmpty else { return false }
    let c = max(1, grid.cols)
    let rs = set.map { ($0 - 1) / c }, cs = set.map { ($0 - 1) % c }
    guard let r0 = rs.min(), let r1 = rs.max(), let c0 = cs.min(), let c1 = cs.max() else { return false }
    return Set(set).count == (r1 - r0 + 1) * (c1 - c0 + 1)
  }
}

// ---------------------------------------------------------------------------------------------- the namespace
enum WalkAndFocus {
  // ---- registration (Registries.bootstrap, slot M04)
  static func register() {
    // The walk: a key that is not a step ends it (commits it), Esc puts everything back and goes nowhere (25-layout.js; app.cpp
    // onKeyDown :4917-4923). Asked FIRST, before even an open panel, as the Windows shell does. Every key but Shift also ends a
    // Shift press in progress (a flagsChanged is not a key-down: this sees keys, the monitor sees the modifiers).
    WindowKeys.register("walk", before: "panel") { k in
      let c = k.controller
      ShiftTapper.stop(c)
      let step = k.action == "prev" || k.action == "next" || upDownStep(k)
      if !step {
        let escOn = (c.meta.settings["stepEscape"] as? Bool) != false
        if k.event.keyCode == 53, isWalking(c), escOn { _ = cancel(c); return .taken }
        commit(c)
      }
      return .pass
    }
    // The chrome has the keyboard (85-focus.js): Enter / Space hand it to the terminal, Up / Down step, the digits and (on a
    // grid over nine cells) the letter block make the chord; any other plain key is the chrome's and goes nowhere. After the
    // window keys (Cmd+...) and before the ask-pane shield.
    WindowKeys.register("chrome-keys", before: "ask-pane-shield") { k in
      let c = k.controller, s = c.m04
      guard s.chromeKeys, c.panel == nil, !c.askPane.isOpen else { return .pass }
      let f = k.flags, code = k.event.keyCode
      if f.contains(.command) { return .pass }                              // the menu bar's
      if f.contains(.control) || f.contains(.option) { return .taken }      // never typed into the terminal behind it (app.cpp :4958)
      if k.event.isARepeat { return .taken }
      if code == 36 || code == 76 || code == 49 {                           // Enter / Space: the keys go to the shown session
        if let sel = c.selected, c.testVisibleIds.contains(sel) { s.chromeKeys = false; refresh(c) }
        return .taken
      }
      if upDownStep(k) { c.step(code == 126 ? -1 : 1); return .taken }
      if !f.contains(.shift), tileKeysLive(c) {
        if let d = digitKeys[code], d <= c.layout.grid.rows * c.layout.grid.cols { chordDown(c, code, d); return .taken }
        let lc = letterCell(code, c.layout.grid)
        if lc > 0 { chordDown(c, code, lc); return .taken }
      }
      return .taken
    }

    // the deck's own view events (core -> window; app.cpp :1113-1163). Several handlers per name are allowed: the stubs in
    // Registries.bootstrap stay empty, these are the working ones.
    DeckEvents.on("layout:place") { c, payload in                           // placed WITHOUT selecting (a desk the on-call opened)
      let o = payload as? JSONObject ?? [:]
      let id = o.str("id"), cells = o.arr("cells").compactMap { ($0 as? NSNumber)?.intValue }
      guard !id.isEmpty, !cells.isEmpty, c.meta.tile(id) != nil else { return }
      c.layout.place(id, cells: cells); c.conn.layout(c.layout); c.relayout()
    }
    DeckEvents.on("sidebar:toggle") { c, _ in ShiftTapper.stop(c); c.toggleSidebar() }
    DeckEvents.on("tiles:step") { c, payload in
      ShiftTapper.stop(c)
      if let n = (payload as? NSNumber)?.intValue, n != 0 { c.step(n) }   // VERIFY: a JSON number arrives as NSNumber (JSONSerialization), not Int
    }
    DeckEvents.on("view:redraw") { c, _ in ShiftTapper.stop(c); if let s = c.selected { c.redraw(s) } }
    DeckEvents.on("view:zoom") { c, _ in ShiftTapper.stop(c); zoomKey(c) }
    DeckEvents.on("view:asks") { c, _ in ShiftTapper.stop(c); asksKey(c) }
    DeckEvents.on("grid:changed") { c, _ in c.m04.emptySlot = []; refresh(c) }   // a new shape: the slot's cells mean nothing now
    installMonitor()
    ShiftTapper.register()                                                   // the Shift tap's driver steps and dump (release 41)
  }

  static func log(_ s: String) { if TestHooks.active { TestDriver.log(s) } else { NSLog("%@", s) } }
  static func refresh(_ c: DeckWindowController) { c.m04.overlay?.needsDisplay = true }

  // ---- the one local event monitor (modifier changes for the Shift tap; presses and the wheel for everything that a press
  //      ends). A test posts events with NSWindow.sendEvent, which no monitor sees: the view hooks (areaSelect,
  //      emptyAreaClick) do the same work, idempotently, for those.
  private static var monitor: Any?
  private static func installMonitor() {
    guard monitor == nil else { return }
    // VERIFY: flagsChanged reaches a local monitor with keyCode 56 / 60 for the two Shift keys, once per press and once per release
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { e in
      guard let c = e.window?.delegate as? DeckWindowController else { return e }
      switch e.type {
      case .flagsChanged: ShiftTapper.flagsChanged(c, keyCode: e.keyCode, flags: e.modifierFlags)
      case .scrollWheel: wheelSeen(c)
      default: pressed(c, e)
      }
      return e
    }
    // the window losing the keyboard commits a walk and ends a Shift press (25-layout.js blur; app.cpp WM_KILLFOCUS)
    NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { n in
      guard let c = (n.object as? NSWindow)?.delegate as? DeckWindowController else { return }
      commit(c); ShiftTapper.stop(c); c.m04.tap.sides = 0
    }
  }
  /// the wheel anywhere in a window: Shift+wheel is no tap of Shift (app.cpp onWheel: shiftTapStop); the driver's `m04wheel` too
  static func wheelSeen(_ c: DeckWindowController) { ShiftTapper.stop(c) }
  /// a mouse press anywhere in a window: commits the walk, ends a Shift press, and moves the keyboard between the chrome and
  /// the terminal (app.cpp click(): a pane, a tile or its list = the terminal; the tool row and the rest of the sidebar = the chrome)
  private static func pressed(_ c: DeckWindowController, _ e: NSEvent) {
    ShiftTapper.stop(c)
    commit(c)
    guard let top = e.window?.contentView?.superview else { return }
    let hit = top.hitTest(top.convert(e.locationInWindow, from: nil))      // VERIFY: as TestDriver.viewAt does (the theme frame's hitTest takes a point in ITS coordinates)
    if hit?.isDescendant(of: c.area) == true || hit?.isDescendant(of: c.sidebar.list) == true { c.m04.chromeKeys = false }
    else if hit?.isDescendant(of: c.sidebar) == true { c.m04.chromeKeys = true }
  }

  // ======================================================================================================== keys and chord
  /// physical keys (kVK_ANSI_1 ... 9), as the chord reads them
  static let digitKeys: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]
  /// 25-layout.js letterCell: on a grid over nine cells the block under the digits joins the chord, laid out like the grid
  /// (1 2 3 4 / Q W E R / A S D F / Z X C V). 0 = not a chord letter here.
  static func letterCell(_ code: UInt16, _ g: (rows: Int, cols: Int)) -> Int {
    if g.rows * g.cols <= 9 { return 0 }
    let rows: [[UInt16]] = [[12, 13, 14, 15], [0, 1, 2, 3], [6, 7, 8, 9]]        // Q W E R / A S D F / Z X C V
    for r in 0..<3 { if let c = rows[r].firstIndex(of: code) { return (r + 1 < g.rows && c < g.cols) ? (r + 1) * g.cols + c + 1 : 0 } }
    return 0
  }
  static func chordDown(_ c: DeckWindowController, _ code: UInt16, _ cell: Int) { c.chordHeld.insert(code); c.chordCells.insert(cell) }
  /// 85-focus.js tileKeysLive: the chrome has the keyboard AND the sidebar is open AND a tile is selected
  static func tileKeysLive(_ c: DeckWindowController) -> Bool {
    c.m04.chromeKeys && c.panel == nil && !c.askPane.isOpen && !c.sidebar.isHidden && c.selected != nil
  }
  private static func upDownStep(_ k: WindowKeyContext) -> Bool {
    (k.event.keyCode == 126 || k.event.keyCode == 125) && !k.flags.contains(.shift) && tileKeysLive(k.controller)
  }

  /// what fills the whole terminal area now: an ask screen, a zoomed pane, or nothing (the grid)
  static func fillsArea(_ c: DeckWindowController) -> String {
    if c.askPane.isOpen { return "page" }
    if let z = c.zoomed { return "pane:" + z }
    return ""
  }
  /// One press of anything that steps between the things that fill the terminal area (app.cpp areaStep; 0.9.18, the user
  /// 2026-12-30): the zoom key, the asks key, a click on the asks tile. The press acts as always; when it is right behind one
  /// that went from one such thing to another and it brought the first one back (A, B, A), the screen is shut and the zoom
  /// taken off in the same step: the grid, not back.
  static func areaStep(_ c: DeckWindowController, what: String, _ act: () -> Void) {
    let t = Int64(ProcessInfo.processInfo.systemUptime * 1000)
    let armed = c.m04.areaTwice.armed(t)
    let before = fillsArea(c)
    act()
    if c.m04.areaTwice.back(armed, after: fillsArea(c)) {
      log("\(what) twice in quick succession: back to the grid")
      if c.askPane.isOpen { c.askPane.closePane() }
      if c.zoomed != nil { c.toggleZoom() }
      return
    }
    c.m04.areaTwice.pressed(t, before: before, after: fillsArea(c))
  }
  /// 25-layout.js zoomKey: an open ask screen closes; else the selected pane zooms, or the grid comes back
  static func zoomKey(_ c: DeckWindowController) {
    areaStep(c, what: "the zoom key") { if !c.askPane.asksZoom() { c.toggleZoom() } }
  }
  /// F7 / Cmd+Shift+A
  static func asksKey(_ c: DeckWindowController) {
    areaStep(c, what: "the asks key") { c.askPane.asksKey(activeTileId: c.selected) }
  }
  /// a click on the asks tile (`row` = a session id, a named row, or nil for the tile itself)
  static func asksTileClick(_ c: DeckWindowController, row: String?) {
    areaStep(c, what: "a click on the asks tile") { c.askPane.tileClick(row: row) }
  }

  // ======================================================================================================== focus model
  /// 20-terminals.js: a press on a pane (any part of it, any button, a file dropped on it) makes that session the
  /// selection - even when it already was - and the terminal takes the keys. (2026-12-09: whatever shows as selected is
  /// what the next key acts on.) Called from areaSelect, which the terminal area calls for every such press.
  static func paneTaken(_ c: DeckWindowController, _ id: String) {
    commit(c); ShiftTapper.stop(c)
    if c.selected != id { c.activate(id) }
    let s = c.m04
    s.chromeKeys = false; s.emptySlot = []
    refresh(c)
  }

  // ======================================================================================================== zoom
  /// the note a refused hand change to the grid shows (25-layout.js paneNote, 2.5 s)
  static func say(_ c: DeckWindowController, _ text: String, seconds: Double = 2.5) {
    c.note(text, seconds: seconds)
    if TestHooks.active { TestHooks.note("m04 note \(text)"); TestDriver.log("note \(text)") }
  }
  static var zoomKeyName: String {
    // VERIFY: db_key_help_json("darwin") is a JSON object with a "zoom" entry (platform.keyHelp)
    if let o = JSON.parse(String(cString: db_key_help_json("darwin"))) as? JSONObject, !o.str("zoom").isEmpty { return o.str("zoom") }
    return "Cmd+Shift+Enter"
  }
  /// true (and the note shown) when a hand change to the grid must wait for the grid to be back (25-layout.js zoomBlocks)
  @discardableResult
  static func zoomBlocks(_ c: DeckWindowController) -> Bool {
    guard c.zoomed != nil else { return false }
    say(c, "Zoomed \u{2014} double-click the pane name or press \(zoomKeyName) to return to the grid before changing it.")
    return true
  }
  /// toggleZoom's guard (app.cpp zoomToggle): the grid comes back; or the selected pane zooms, when it has a cell
  static func zoomWillToggle(_ c: DeckWindowController) -> Bool {
    if c.zoomed != nil { return true }
    guard let s = c.selected, !c.layout.cells(of: s).isEmpty else { return false }
    return true
  }
  /// after the zoom flipped: coming back to the grid runs the redraws that fell due behind it; zooming gives the pane the keys
  static func zoomToggled(_ c: DeckWindowController) {
    let s = c.m04
    if c.zoomed == nil {
      if !s.redrawOwed.isEmpty { let owed = Array(s.redrawOwed); s.redrawOwed = []; queueRedraw(c, owed, delay: 0.4) }
    } else { s.chromeKeys = false }
    refresh(c)
  }
  /// place()'s first line: no hand change to the grid while zoomed; a placement clears the selected empty slot
  static func beforePlace(_ c: DeckWindowController) -> Bool {
    if zoomBlocks(c) { return true }
    c.m04.emptySlot = []
    refresh(c)
    return false
  }

  // ======================================================================================================== the walk
  static func isWalking(_ c: DeckWindowController) -> Bool { c.m04.snapJSON != nil }
  static func heldElsewhere(_ c: DeckWindowController, _ id: String) -> Bool {
    guard c.conn.isLocal, let w = c.meta.tile(id)?.inWindow else { return false }       // a REMOTE never (the remote-desk rule)
    return w != c.testWindowIndex
  }
  static func oneWindow(_ c: DeckWindowController) -> Bool { (c.meta.settings["oneWindow"] as? Bool) != false }
  /// persistLayout: nothing is saved during a walk (25-layout.js: `!stepSnap`)
  static func persist(_ c: DeckWindowController) {
    guard !isWalking(c) else { return }
    c.conn.layout(c.layout)
    if TestHooks.active { TestHooks.note("m04 layout-save") }
  }
  static func leavingSend(_ c: DeckWindowController, _ id: String, _ on: Bool) {
    c.conn.leaving(id, on: on)                                                          // a remote sends nothing (db_conn_leaving returns 0)
    if TestHooks.active && c.conn.isLocal { TestHooks.note("leaving \(id) \(on ? "on" : "off")") }
  }

  /// 25-layout.js stepPreviewBegin: the first step snapshots; a later one first restores the layout the walk started from
  static func begin(_ c: DeckWindowController) {
    let s = c.m04
    if s.snapJSON == nil {
      let g = c.layout.grid
      s.snapJSON = c.layout.jsonText; s.snapActive = c.selected; s.snapSlot = s.emptySlot
      let l = GridLayout(rows: g.rows, cols: g.cols); l.load(json: s.snapJSON ?? "{}"); s.snapLayout = l
      return
    }
    c.layout.load(json: s.snapJSON ?? "{}"); s.emptySlot = s.snapSlot
  }
  /// 80-sidebar.js stepTile: previous / next tile in sidebar order, wrapping; shown, not committed
  static func step(_ c: DeckWindowController, _ d: Int) {
    if zoomBlocks(c) { return }
    let ids = c.meta.ordered.map { $0.id }
    guard !ids.isEmpty else { return }
    let s = c.m04
    let i = c.selected.flatMap { ids.firstIndex(of: $0) } ?? 0
    let next = ids[((i + d) % ids.count + ids.count) % ids.count]
    begin(c)
    // The walk's HOME is the pane (or empty slot) that was selected when it began: a session that is not on screen previews
    // there, whatever was stepped past on the way. The adoption reckons against the selection.
    c.selected = s.snapActive
    activateForWalk(c, next, adopt: true)
    mark(c)
  }
  /// 20-terminals.js activate without the saves (persistLayout is a no-op during a walk); `adopt`: a selection may place the tile
  static func activateForWalk(_ c: DeckWindowController, _ id: String, adopt: Bool) {
    guard c.meta.tile(id) != nil else { return }
    let s = c.m04, previous = c.selected
    c.selected = id
    UserDefaults.standard.set(id, forKey: "selected.\(c.testWindowIndex)")
    if c.zoomed != nil, !c.layout.cells(of: id).isEmpty { c.zoomed = id }
    if adopt, id != previous { adoptLayout(c, id, previous) } else if !c.layout.cells(of: id).isEmpty { s.emptySlot = [] }
    s.chromeKeys = false                                       // the terminal takes the keys (r.term.focus())
    c.relayout()
  }
  /// 25-layout.js layoutAdopt: an unplaced tile that gets selected takes the selected empty slot, else the pane of the tile that WAS selected
  private static func adoptLayout(_ c: DeckWindowController, _ id: String, _ previous: String?) {
    let l = c.layout, s = c.m04
    if !l.cells(of: id).isEmpty || c.meta.tile(id) == nil { return }
    if zoomBlocks(c) { return }
    if !s.emptySlot.isEmpty, !l.isEmpty { let slot = s.emptySlot; s.emptySlot = []; l.place(id, cells: slot); persist(c); return }
    if l.isEmpty {
      if heldElsewhere(c, id), oneWindow(c) { l.place(id, cells: l.fullSet); persist(c) }
      return
    }
    var slot = previous.map { l.cells(of: $0) } ?? []
    if slot.isEmpty, let first = l.ids.first { slot = l.cells(of: first) }
    if slot.isEmpty { return }
    if let p = previous { l.unplace(p) }
    l.place(id, cells: slot)
    persist(c)
  }
  /// 25-layout.js stepPreviewMark: the pane the stepped-to session left wears the leaving mark; a session another window holds
  /// makes that window mark its pane
  static func mark(_ c: DeckWindowController) {
    let s = c.m04
    if let e = s.leavingElsewhere, e != c.selected { leavingSend(c, e, false); s.leavingElsewhere = nil }
    guard s.snapJSON != nil, let sel = c.selected else { s.walkLeaving = []; refresh(c); return }
    let was = s.snapLayout?.cells(of: sel) ?? [], now = c.layout.cells(of: sel)
    s.walkLeaving = (!was.isEmpty && !now.isEmpty && Set(was) != Set(now)) ? was : []   // it left a pane of this window for another one
    if heldElsewhere(c, sel), oneWindow(c), s.leavingElsewhere != sel { s.leavingElsewhere = sel; leavingSend(c, sel, true) }
    refresh(c)
  }
  /// 25-layout.js stepPreviewEnd
  private static func end(_ c: DeckWindowController) {
    let s = c.m04
    s.snapJSON = nil; s.snapLayout = nil; s.walkLeaving = []
    if let e = s.leavingElsewhere { leavingSend(c, e, false); s.leavingElsewhere = nil }
    refresh(c)
  }
  /// 25-layout.js stepPreviewCommit: whatever draws focus elsewhere keeps the walk's result, and the layout is saved once
  static func commit(_ c: DeckWindowController) {
    guard isWalking(c) else { return }
    end(c)
    persist(c)
  }
  /// 25-layout.js stepPreviewCancel (Esc, `stepEscape`): back to the layout and the session the walk started from; nothing is sent
  @discardableResult
  static func cancel(_ c: DeckWindowController) -> Bool {
    let s = c.m04
    guard let json = s.snapJSON else { return false }
    let active = s.snapActive, slot = s.snapSlot
    end(c)
    c.layout.load(json: json); s.emptySlot = slot
    if let a = active { activateForWalk(c, a, adopt: false) } else { c.relayout() }
    return true
  }

  // ======================================================================================================== slots and new sessions
  /// activate()'s adoption (the shared function calls this first): the selected empty slot takes an unplaced tile; refused while
  /// zoomed. true = handled here (the shared adoption must not also run). Also: selecting a placed tile clears the slot.
  static func adopted(_ c: DeckWindowController, _ id: String, previous: String?) -> Bool {
    let s = c.m04, l = c.layout
    if !l.cells(of: id).isEmpty { s.emptySlot = []; return false }
    guard id != previous, c.meta.tile(id) != nil, !l.isEmpty else { return false }
    if zoomBlocks(c) { return true }
    guard !s.emptySlot.isEmpty else { return false }
    let slot = s.emptySlot; s.emptySlot = []
    l.place(id, cells: slot); persist(c)
    return true
  }
  /// a press on an empty part of the grid selects that slot (25-layout.js emptySlotAt): every cell no pane holds; when those form
  /// a rectangle that is the slot (a 2x2 with its bottom half free -> the whole half), else just the cell under the point
  static func emptyAreaClick(_ area: TerminalAreaView, _ p: CGPoint) {
    guard let c = area.delegate as? DeckWindowController else { return }
    ShiftTapper.stop(c); commit(c)
    let l = c.layout, g = l.grid
    guard !l.isEmpty, c.zoomed == nil, area.bounds.width > 0, area.bounds.height > 0 else { return }
    let taken = l.takenCells, free = l.fullSet.filter { !taken.contains($0) }
    let col = min(g.cols - 1, max(0, Int(p.x / area.bounds.width * CGFloat(g.cols))))
    let row = min(g.rows - 1, max(0, Int(p.y / area.bounds.height * CGFloat(g.rows))))
    let cell = row * g.cols + col + 1
    guard free.contains(cell) else { return }
    c.m04.emptySlot = l.isRect(free) ? free : [cell]
    refresh(c)
  }
  /// 25-layout.js firstEmptyRegion: the largest rectangle of free cells that starts at the first free cell in reading order
  /// (all the free cells when they form one). nil when the grid is full.
  static func firstEmptyRegion(_ c: DeckWindowController) -> [Int]? {
    let l = c.layout, g = l.grid
    let taken = l.takenCells, free = l.fullSet.filter { !taken.contains($0) }
    guard let first = free.first else { return nil }
    // settings.newSessionPane (0.9.18): one cell unless "fill" (or "none") was chosen; the next new session finds the one beside it
    if !["fill", "none"].contains(c.meta.settings.str("newSessionPane")) { return [first] }
    if l.isRect(free) { return free }
    let r0 = (first - 1) / g.cols, c0 = (first - 1) % g.cols
    func isFree(_ r: Int, _ cc: Int) -> Bool { r < g.rows && cc < g.cols && !taken.contains(r * g.cols + cc + 1) }
    var w = 1; while isFree(r0, c0 + w) { w += 1 }
    var h = 1; while (0..<w).allSatisfy({ isFree(r0 + h, c0 + $0) }) { h += 1 }
    var out: [Int] = []
    for r in r0..<(r0 + h) { for cc in c0..<(c0 + w) { out.append(r * g.cols + cc + 1) } }
    return out
  }
  /// 25-layout.js placeNew: a NEW session never takes the selected pane: with a layout in force it goes to the first empty region;
  /// with the grid full it is selected and placed by hand; with no layout it shows full-bleed as always
  static func placeNew(_ c: DeckWindowController, _ id: String) {
    guard c.meta.tile(id) != nil else { return }
    // settings.newSessionPane "none" (0.9.18): it starts as a tile in the sidebar and what is on show stays; with nothing
    // on show (no pane laid out, no session selected) it shows as always
    if c.meta.settings.str("newSessionPane") == "none" {
      var shown = false
      if let sel = c.selected, sel != id, c.meta.tile(sel) != nil { shown = true }
      if !c.layout.isEmpty || shown { return }
    }
    if c.layout.isEmpty { c.activate(id); return }
    guard let region = firstEmptyRegion(c) else { activateForWalk(c, id, adopt: false); return }
    if c.zoomed != nil {                                       // zoomed: it takes its cell underneath, the zoom stays on what you were looking at
      c.layout.place(id, cells: region); persist(c); c.relayout(); return
    }
    c.place(id, cells: region)
    c.activate(id)
  }

  // ======================================================================================================== the drop
  /// 25-layout.js dropBase / zoneAt: what a drop at the point takes. With no layout the shown session counts as one full pane, so
  /// dropping onto it splits it
  static func dropZone(_ c: DeckWindowController, id: String, px: Double, py: Double) -> [Int] {
    var base = c.layout
    if c.layout.isEmpty, let sel = c.selected, sel != id, c.meta.tile(sel) != nil {
      let g = c.layout.grid, t = GridLayout(rows: g.rows, cols: g.cols)
      t.load(json: JSON.text([sel: c.layout.fullSet]))
      base = t
    }
    return base.dropTarget(px: px, py: py, moving: id)
  }
  /// the drop itself: the first drop onto a full-screen session seeds it as a full pane, so the conflict rules split it with the
  /// incoming tile rather than dropping it off-screen
  static func drop(_ c: DeckWindowController, _ id: String, _ cells: [Int]) {
    if c.zoomed == nil, c.layout.isEmpty, let sel = c.selected, sel != id, c.meta.tile(sel) != nil { c.layout.place(sel, cells: c.layout.fullSet) }
    c.place(id, cells: cells)
  }
  /// dragover while zoomed: no preventDefault, the drop is refused, and the note says why
  static func dropRefusedWhileZoomed(_ area: TerminalAreaView) -> Bool {
    guard let c = area.delegate as? DeckWindowController, c.zoomed != nil else { return false }
    zoomBlocks(c); dropPreviewEnd(area)
    return true
  }
  /// showPreview's extras: the zone label (the cells' key), the pane about to grow (its label goes bold and pulses), the pane
  /// about to be left (the leaving mark)
  static func dropPreview(_ area: TerminalAreaView, cells: [Int], id: String) {
    guard let c = area.delegate as? DeckWindowController, let ov = overlay(c) else { return }
    let own = c.layout.cells(of: id), target = Set(cells), ownSet = Set(own)
    let inside = own.allSatisfy { target.contains($0) }
    let grows = !own.isEmpty && inside && cells.count > own.count
    let moves = !own.isEmpty && !inside && !cells.allSatisfy { ownSet.contains($0) }
    ov.setDrop(cells: cells, growing: grows ? id : nil, leaving: moves ? own : [])
  }
  static func dropPreviewEnd(_ area: TerminalAreaView) {
    guard let c = area.delegate as? DeckWindowController else { return }
    c.m04.overlay?.setDrop(cells: [], growing: nil, leaving: [])
  }

  // ======================================================================================================== redraws
  /// 25-layout.js queuePaneRedraw: coalesced per tile; the longest delay asked wins
  static func queueRedraw(_ c: DeckWindowController, _ ids: [String], delay: Double) {
    let s = c.m04
    s.redrawQueue.formUnion(ids)
    s.redrawDelay = max(s.redrawDelay, delay)
    s.redrawTimer?.invalidate()
    s.redrawTimer = Timer.scheduledTimer(withTimeInterval: s.redrawDelay, repeats: false) { [weak c] _ in
      guard let c = c else { return }
      runRedraws(c)
    }
  }
  /// the tiles a window shows ignoring the zoom (a pane hidden behind a zoom is still "visible" for the redraw rule)
  private static func shownIgnoringZoom(_ c: DeckWindowController) -> [String] {
    if c.layout.isEmpty { return c.selected.map { [$0] } ?? [] }
    return c.layout.ids.filter { c.meta.tile($0) != nil }
  }
  private static func runRedraws(_ c: DeckWindowController) {
    let s = c.m04, due = s.redrawQueue
    s.redrawQueue = []; s.redrawDelay = 0
    let vis = shownIgnoringZoom(c)
    for id in due {
      guard c.panes[id] != nil, vis.contains(id) else { continue }
      if CloudPanes.isWeb(c, id) { continue }                  // a web tile is not reloaded because its pane moved, grew or was zoomed
      if let z = c.zoomed, id != z, !c.layout.cells(of: id).isEmpty { s.redrawOwed.insert(id) }   // fell due behind the zoom: runs when the grid returns
      else { c.redraw(id) }
    }
  }
  /// 20-terminals.js markStarting: a session that has just come up gets a redraw once its first screen has landed (2.5 s after
  /// the first output; 1.5 s after it first switches to the alternate screen)
  static func markStarting(_ c: DeckWindowController, _ id: String) { let s = c.m04; s.startPending.insert(id); s.altPending.insert(id) }
  static func dataIn(_ c: DeckWindowController, _ id: String) {
    let s = c.m04
    if s.startPending.remove(id) != nil { queueRedraw(c, [id], delay: 2.5) }
    if s.altPending.contains(id), (c.panes[id]?.state.alt_screen ?? 0) != 0 { s.altPending.remove(id); queueRedraw(c, [id], delay: 1.5) }
  }
  /// redraw()'s tail: the name flashes green for 600 ms (20-terminals.js redrawTile; app.cpp flashName)
  static func flash(_ c: DeckWindowController, _ id: String) {
    let s = c.m04
    s.flashId = id
    s.flashTimer?.invalidate()
    s.flashTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak c] _ in
      guard let c = c else { return }
      c.m04.flashId = nil; refresh(c)
    }
    if TestHooks.active { TestHooks.note("m04 flash \(id)") }
    refresh(c)
  }
  /// the pane name's press (20-terminals.js; app.cpp click "pane-name"): its session is the selection and has the keys; a click
  /// redraws after a beat (250 ms) in case a second click makes it a zoom
  static func paneName(_ c: DeckWindowController, _ id: String, doubleClick: Bool) {
    paneTaken(c, id)
    let s = c.m04
    s.nameClick?.invalidate(); s.nameClick = nil
    if doubleClick { c.toggleZoom(); return }
    if CloudPanes.isWeb(c, id) { return }                      // one click only selects a web tile: a reload would lose what was typed (F5 and the button reload)
    s.nameClick = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak c] _ in c?.redraw(id) }
  }

  // ======================================================================================================== relayout's two hooks
  /// the top of relayout(): a zoom outlives its session's place in the layout by nothing (25-layout.js applyLayout)
  static func relayoutBegin(_ c: DeckWindowController) {
    if let z = c.zoomed, c.layout.isEmpty || c.layout.cells(of: z).isEmpty || c.meta.tile(z) == nil { c.zoomed = nil }
  }
  /// the end of relayout(): what follows from "the layout, the selection or a meta changed"
  static func relayoutEnd(_ c: DeckWindowController, _ ids: [String]) {
    let s = c.m04
    _ = overlay(c)
    if c.selected != s.lastSelected { s.lastSelected = c.selected; s.chromeKeys = false }     // a selection hands the keys to the terminal (activate)
    let restoring = c.meta.bool("restoring")
    // a runtime-created tile is a fresh process (20-terminals.js createTerm): told by `metaSeen`, not by the list being empty
    let live = Set(c.meta.tiles.map { $0.id })
    if s.metaSeen, !restoring { for id in live.subtracting(s.known) { markStarting(c, id) } }
    s.known = live; s.metaSeen = true
    // a pane whose rectangle CHANGED gets the F5 redraw on its own, 400 ms out (past the deck's resize debounce); never for the
    // first paint, never while the deck is still restoring (25-layout.js paneRectKey)
    var changed: [String] = []
    for t in c.meta.tiles {
      var key = ""
      let cells = c.layout.isEmpty ? [] : c.layout.cells(of: t.id)
      if !cells.isEmpty {
        if c.zoomed == t.id { key = "0,0,1,1" } else if let r = c.layout.rect(ofCells: cells) { key = "\(r.minX),\(r.minY),\(r.width),\(r.height)" }
      }
      if !key.isEmpty, let old = s.rectKey[t.id], old != key, !restoring { changed.append(t.id) }
      s.rectKey[t.id] = key
    }
    for id in s.rectKey.keys where !live.contains(id) { s.rectKey[id] = nil }
    if !changed.isEmpty { queueRedraw(c, changed, delay: 0.4) }
    title(c, ids)
    if !s.emptySlot.isEmpty, c.layout.isEmpty || c.zoomed != nil { s.emptySlot = [] }
    refresh(c)
    if !s.restored {                                                                          // the sidebar as it was left (once per window)
      s.restored = true
      if !TestHooks.active, UserDefaults.standard.object(forKey: "sidebarOpen") as? Bool == false, !c.sidebar.isHidden { c.toggleSidebar() }
    }
  }
  /// 25-layout.js paintWindowTitle + app.cpp updateTitle: the one session that fills the window, else `<product> [n]` (`auxiliary` for
  /// a second window); a zoom does not count (the grid is still there behind it); then ` — local` / ` — remote`
  static func title(_ c: DeckWindowController, _ shown: [String]) {
    let vis = c.layout.isEmpty ? shown : c.layout.ids.filter { c.meta.tile($0) != nil }
    var fills = vis.count == 1
    if fills, !c.layout.isEmpty { let r = c.layout.rect(of: vis[0]); fills = r.map { $0.width >= 0.999 && $0.height >= 0.999 } ?? false }
    let name = Edition.productName
    var want: String
    if fills, let t = c.meta.tile(vis[0]) { want = t.displayTitle }
    else {
      let n = c.meta.tiles.filter { !$0.exited }.count
      want = (c.testWindowIndex > 0 && !(c.conn.isLocal && c.owner?.isMainWindow(c) == true) ? "\(name) \u{00B7} auxiliary [" : "\(name) [") + "\(n)]"
    }
    if want.count > 200 { want = String(want.prefix(200)) + "\u{2026}" }                       // a title bar holds a line, not a paragraph
    want += c.conn.isLocal ? " \u{2014} local" : " \u{2014} remote"
    if c.window.title != want { c.window.title = want }
  }

  // ======================================================================================================== the collapsed rail
  /// toggleSidebar()'s tail: a collapsed sidebar leaves a thin strip that is the button to open it again (style.css #rail, 14 px)
  static func sidebarToggled(_ c: DeckWindowController) {
    let s = c.m04
    guard let split = c.sidebar.superview as? NSSplitView, let root = split.superview else { return }
    if c.sidebar.isHidden {
      let rail = s.rail ?? RailView()
      rail.onClick = { [weak c] in c?.toggleSidebar() }
      // the rail is on the sidebar's own side (style.css #rail; settings.sidebarSide): until 0.9.2 it was always on the left,
      // so a sidebar kept on the right collapsed to a strip at the other edge of the window
      let right = c.meta.setting.str("sidebarSide") == "right"
      rail.right = right
      rail.frame = CGRect(x: right ? max(0, root.bounds.width - RailView.width) : 0, y: 0, width: RailView.width, height: root.bounds.height)
      rail.autoresizingMask = right ? [.height, .minXMargin] : [.height]
      if rail.superview == nil { root.addSubview(rail) }
      s.rail = rail
      split.frame = CGRect(x: right ? 0 : RailView.width, y: 0, width: max(100, root.bounds.width - RailView.width), height: root.bounds.height)
    } else {
      s.rail?.removeFromSuperview(); s.rail = nil
      split.frame = root.bounds
    }
    if !TestHooks.active { UserDefaults.standard.set(!c.sidebar.isHidden, forKey: "sidebarOpen") }
  }

  // ======================================================================================================== the overlay
  @discardableResult
  static func overlay(_ c: DeckWindowController) -> WalkOverlayView? {
    let s = c.m04
    if let o = s.overlay { return o }
    let o = WalkOverlayView(frame: c.area.bounds)
    o.autoresizingMask = [.width, .height]; o.controller = c
    // above the pane chrome, below the ask pane's web view
    if c.askPane.view.superview === c.area { c.area.addSubview(o, positioned: .below, relativeTo: c.askPane.view) } else { c.area.addSubview(o) }
    s.overlay = o
    return o
  }
}

// ---------------------------------------------------------------------------------------------- what is drawn over the panes
/// The empty slot (a dashed border, style.css #slot-sel), the leaving mark (#leaving: a dashed amber frame, faint diagonal
/// stripes, a "moving away" tag), the drop preview's zone label (#drop-preview::after) and extra pulse, the growing label (a
/// placed source about to grow: bold, stepping up to the console size and back) and the green flash of a redrawn pane's name.
/// An overlay over PaneChromeView, not an edit of it: the name band's own drawing is the tile-face package's. Never takes the mouse.
final class WalkOverlayView: NSView {
  weak var controller: DeckWindowController?
  private(set) var dropCells: [Int] = []
  private var growingId: String?
  private var dropLeaving: [Int] = []
  private var pulse: Timer?
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  /// cells -> points of this view (the layout's fractions of the area)
  func rect(_ cells: [Int]) -> CGRect? {
    guard let r = controller?.layout.rect(ofCells: cells) else { return nil }
    return CGRect(x: r.minX * bounds.width, y: r.minY * bounds.height, width: r.width * bounds.width, height: r.height * bounds.height)
  }
  private var zoneKey: String { dropCells.sorted().map(String.init).joined(separator: ",") }     // Layout.key: the normalised cells, joined
  private static let labelAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: Theme.rgb(0xbdbdbd, alpha: 0.7)]
  /// where the zone label sits: bottom right of the preview, 6 px in and 4 up
  var labelRect: CGRect? {
    guard !dropCells.isEmpty, let r = rect(dropCells) else { return nil }
    let s = NSAttributedString(string: zoneKey, attributes: WalkOverlayView.labelAttrs).size()
    return CGRect(x: r.maxX - 6 - s.width, y: r.maxY - 4 - s.height, width: s.width, height: s.height)
  }
  private var animated: Bool { (controller?.meta.settings["animations"] as? Bool) != false }     // style.css body.anim-on

  func setDrop(cells: [Int], growing: String?, leaving: [Int]) {
    dropCells = cells; growingId = growing; dropLeaving = leaving
    if cells.isEmpty { pulse?.invalidate(); pulse = nil }
    else if pulse == nil && animated {
      pulse = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.needsDisplay = true }   // the 0.8 s pulse
    }
    needsDisplay = true
  }
  /// 0...1...0 over 0.8 s (drop-pulse's ease-in-out, as a triangle)
  private var pulsePhase: CGFloat {
    let t = CGFloat(ProcessInfo.processInfo.systemUptime.truncatingRemainder(dividingBy: 0.8)) / 0.8
    return 1 - abs(2 * t - 1)
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let c = controller else { return }
    let s = c.m04, zoomed = c.zoomed != nil
    if !zoomed {                                                  // #main.zoomed hides the slot, the preview and the leaving mark
      if !s.emptySlot.isEmpty, !c.layout.isEmpty, let r = rect(s.emptySlot) {
        Theme.rgb(0x8a8a8a).setStroke()
        let p = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)); p.lineWidth = 1; p.setLineDash([3, 3], count: 2, phase: 0); p.stroke()
      }
      if !s.walkLeaving.isEmpty, let r = rect(s.walkLeaving) { drawLeaving(r) }
      if !dropLeaving.isEmpty, let r = rect(dropLeaving) { drawLeaving(r) }
      if let r = rect(dropCells), let lr = labelRect {
        if animated {                                             // body.anim-on #drop-preview: the border pulses 2 px -> 5 px
          let w = 2 + 3 * pulsePhase
          Theme.fg.setStroke(); let p = NSBezierPath(rect: r.insetBy(dx: w / 2, dy: w / 2)); p.lineWidth = w; p.stroke()
        }
        NSAttributedString(string: zoneKey, attributes: WalkOverlayView.labelAttrs).draw(at: lr.origin)
      }
    }
    if let g = growingId, !zoomed {
      let steady = !animated
      let phase = steady ? 4 : Int((ProcessInfo.processInfo.systemUptime.truncatingRemainder(dividingBy: 0.8)) / 0.2)    // label-grow: 13 -> mid -> 14 -> mid
      let big = CGFloat(c.meta.fontSize), small = Theme.paneNameSize, mid = (small + big) / 2
      let size = steady ? small : (phase == 0 ? small : phase == 2 ? big : mid)
      drawName(c, g, color: Theme.fgDim, bold: true, size: size)
    }
    if let f = s.flashId { drawName(c, f, color: Theme.green, bold: false, size: Theme.paneNameSize) }
  }

  private func drawLeaving(_ r: CGRect) {
    let amber = Theme.rgb(0xd9a441)
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect: r).addClip()
    amber.withAlphaComponent(0.10).setStroke()                    // repeating-linear-gradient(135deg, 8 px stripe every 18 px)
    var x = r.minX - r.height
    while x < r.maxX { let p = NSBezierPath(); p.move(to: CGPoint(x: x, y: r.maxY)); p.line(to: CGPoint(x: x + r.height, y: r.minY)); p.lineWidth = 8; p.stroke(); x += 25.5 }
    NSGraphicsContext.restoreGraphicsState()
    amber.setStroke()
    let b = NSBezierPath(rect: r.insetBy(dx: 1, dy: 1)); b.lineWidth = 2; b.setLineDash([6, 4], count: 2, phase: 0); b.stroke()
    let tag = NSAttributedString(string: "moving away", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: amber])
    let ts = tag.size(), box = CGRect(x: r.maxX - 6 - ts.width - 12, y: r.minY + 4, width: ts.width + 12, height: ts.height + 2)
    Theme.rgb(0x0c0c0c, alpha: 0.85).setFill(); NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
    tag.draw(at: CGPoint(x: box.minX + 6, y: box.minY + 1))
  }

  /// the name band of one pane drawn again over the chrome's: green (the flash) or bold and stepping (growing)
  private func drawName(_ c: DeckWindowController, _ id: String, color: NSColor, bold: Bool, size: CGFloat) {
    guard let t = c.meta.tile(id), c.testVisibleIds.contains(id) else { return }
    let f = c.testFrame(of: id)
    guard f.width > 4, f.height > Theme.paneNameBand else { return }
    Theme.rgb(Theme.termBackground).setFill()
    CGRect(x: f.minX + 1, y: f.minY + 1, width: f.width - 2, height: Theme.paneNameBand - 1).fill()
    var x = f.minX + Theme.panePadLeft
    let y = f.minY + 3
    let abbr = AgentTiles.abbr(t, c.meta)
    if !abbr.isEmpty {
      let a = NSAttributedString(string: abbr, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: color])
      a.draw(at: CGPoint(x: x, y: y)); x += a.size().width + 6
    }
    let title = t.displayTitle + (c.zoomed == id ? " \u{00B7} zoomed" : "")
    let a = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular), .foregroundColor: color])
    a.draw(with: CGRect(x: x, y: y, width: max(0, f.maxX - x - Theme.panePadRight), height: size * 1.3), options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin])
  }
}

// ---------------------------------------------------------------------------------------------- the collapsed sidebar
/// style.css #rail: collapsed, a 14 px strip that is the whole button (hover lightens it; a chevron sits near the bottom)
final class RailView: NSView, TestZoneProviding {
  static let width: CGFloat = 14
  var onClick: (() -> Void)?
  var right = false { didSet { if right != oldValue { needsDisplay = true } } }     // on the window's right edge: the chevron points the other way
  private var hover = false
  override var isFlipped: Bool { true }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach { removeTrackingArea($0) }
    addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
  }
  override func mouseEntered(with event: NSEvent) { hover = true; needsDisplay = true }
  override func mouseExited(with event: NSEvent) { hover = false; needsDisplay = true }
  override func mouseDown(with event: NSEvent) { onClick?() }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
  override func draw(_ dirtyRect: NSRect) {
    (hover ? Theme.rgb(0x1a1a1a) : Theme.sidebar).setFill(); bounds.fill()
    let cx = bounds.midX, cy = bounds.maxY - 8 - 11
    Theme.fgDim.setStroke()
    let p = NSBezierPath(); p.lineWidth = 1.4
    let d: CGFloat = right ? -2 : 2                                  // towards where the sidebar opens
    p.move(to: CGPoint(x: cx - d, y: cy - 4)); p.line(to: CGPoint(x: cx + d, y: cy)); p.line(to: CGPoint(x: cx - d, y: cy + 4)); p.stroke()
  }
  func testZones() -> [TestZone] { [TestZone("rail", "", label: "Show sidebar", frame: testFrame(bounds), activate: { [weak self] in self?.onClick?() })] }
}

// ---------------------------------------------------------------------------------------------- the test driver's doors
extension WalkAndFocus {
  /// zones: `walk` while a walk is on (no frame), `slot` (the selected empty slot), `drop-label` (the preview's zone label), `rail`
  /// (the collapsed sidebar's strip; clickable), `focus` (id `chrome` | `terminal`: who has the keyboard)
  static func testZones(_ c: DeckWindowController) -> [TestZone] {
    let s = c.m04
    var z: [TestZone] = []
    if isWalking(c) { z.append(TestZone("walk", "on", label: "walk")) }
    if let ov = s.overlay {
      if !s.emptySlot.isEmpty, !c.layout.isEmpty, c.zoomed == nil, let r = ov.rect(s.emptySlot) {
        z.append(TestZone("slot", s.emptySlot.map(String.init).joined(separator: ","), label: "empty slot", frame: ov.testFrame(r)))
      }
      if !ov.dropCells.isEmpty, let r = ov.labelRect {
        let key = ov.dropCells.sorted().map(String.init).joined(separator: ",")
        z.append(TestZone("drop-label", key, label: key, frame: ov.testFrame(r)))
      }
    }
    if let r = s.rail { z += r.testZones() }
    z.append(TestZone("focus", s.chromeKeys ? "chrome" : "terminal", label: "keyboard"))
    return z
  }
  /// `dump walk`
  static func testDump(_ c: DeckWindowController) -> [String] {
    let s = c.m04
    return ["walk=\(isWalking(c) ? "on" : "off") selected=\(c.selected ?? "-") zoomed=\(c.zoomed ?? "-") chromeKeys=\(s.chromeKeys) emptySlot=\(s.emptySlot) "
      + "leaving=\(s.walkLeaving) leavingElsewhere=\(s.leavingElsewhere ?? "-") rail=\(s.rail != nil) title='\(c.window.title)'"]
  }
  /// `focus chrome|terminal`
  static func testFocus(_ c: DeckWindowController, chrome: Bool) { c.m04.chromeKeys = chrome; refresh(c) }
  /// `dropover <tile> <x> <y>` (commit false) / `dropat` (true): a tile dragged over / dropped on the area, the point in the content's
  /// coordinates (y down). A real drag cannot be built in a test; this runs the same zone, preview and drop code.
  static func testDrop(_ c: DeckWindowController, id: String, content p: CGPoint, commit: Bool) {
    guard let cv = c.window.contentView else { return }
    let a = c.area.convert(NSPoint(x: p.x, y: cv.isFlipped ? p.y : cv.bounds.height - p.y), from: cv)
    if dropRefusedWhileZoomed(c.area) { return }
    let b = c.area.bounds
    guard b.width > 0, b.height > 0 else { return }
    let cells = dropZone(c, id: id, px: Double(a.x / b.width), py: Double(a.y / b.height))
    if commit { dropPreviewEnd(c.area); c.areaDrop(tileId: id, cells: cells); return }
    if cells.isEmpty { dropPreviewEnd(c.area) } else { dropPreview(c.area, cells: cells, id: id) }
  }
  static func testDropEnd(_ c: DeckWindowController) { dropPreviewEnd(c.area) }
}
