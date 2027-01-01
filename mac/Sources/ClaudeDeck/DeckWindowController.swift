// mac/Sources/ClaudeDeck/DeckWindowController.swift — one deck window: the sidebar, the terminal area, and the
// rules that join them — what is selected, what is placed where (the grid layout, the digit chord, a dropped
// tile), which panes are on screen (attached, shown, sized), how a meta is applied, the window's own keys.
// The same class is the window of a LOCAL deck and the desk of a REMOTE one; `conn.isLocal` is the only switch.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
// Windows counterpart: `struct App` in windows/src/app.cpp (its blocks name the same JS).
// JS mirrored: renderer/js/25-layout.js (visibleIds, applyLayout, placeTile, the chord, zoom), 70-meta.js
// (applyMeta), 20-terminals.js (activate, redrawTile, fitOne), 85-focus.js, 90-boot.js, renderer/desk/bridge.js.
import AppKit
import DeckCoreBridge

protocol DeckWindowOwner: AnyObject {
  func windowClosed(_ w: DeckWindowController)
  func isMainWindow(_ w: DeckWindowController) -> Bool
  func openWindow(holding tileId: String, at screenPoint: NSPoint?)
  func newSession(account: String, inNewWindow: Bool)
  var localHost: DeckHost? { get }
}

final class DeckWindowController: NSObject, NSWindowDelegate, DeckConnectionDelegate, TerminalAreaDelegate, SidebarDelegate, NSSplitViewDelegate, AskPaneHost {
  let window: NSWindow
  let conn: DeckConnection
  weak var owner: DeckWindowOwner?
  private let split = NSSplitView()
  let sidebar = SidebarView(frame: .zero)                    // the registries' built-ins (Registries.swift) use these without a door each
  let area = TerminalAreaView(frame: .zero)
  private(set) var meta = DeckMeta()
  var panes: [String: TerminalPane] = [:]           // only tiles this window has shown; an unshown tile costs nothing here
  private var attached: Set<String> = []
  var layout = GridLayout(rows: 2, cols: 2)
  var selected: String?
  var zoomed: String?
  private var windowIndex = 0
  private var home = "", platformOS = "darwin"
  private var ready = false                                  // deskInit answered
  var chordHeld: Set<UInt16> = [], chordCells: Set<Int> = []   // M04: internal, the chrome's bare digits / letter block join the same chord (WalkAndFocus.chordDown)
  private var lastSize: [String: (Int, Int)] = [:]
  private var away: NSTextField?
  private(set) var panel: DeckPanel?
  private var reconnect: Timer?
  /// the ask pane over the terminal area (AskPane.swift: a WKWebView, made only while it is of use)
  let askPane: AskPane
  private var noteTimer: Timer?

  init(conn: DeckConnection, bounds: CGRect?, inactive: Bool = false) {
    self.conn = conn
    askPane = AskPane(remote: conn.remoteLink)
    let frame = bounds ?? CGRect(x: 120, y: 120, width: 1600, height: 960)          // main.js createWindow: 1600 x 960
    // (a driven test run: a window the screen does not clip - the runner's screen is 768 points high, the tests' window 900)
    window = TestHooks.active ? TestWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
                              : NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    super.init()
    window.title = Edition.productName; window.minSize = NSSize(width: 800, height: 500)
    window.backgroundColor = Theme.bg; window.isReleasedWhenClosed = false
    window.delegate = self
    window.appearance = NSAppearance(named: .darkAqua)
    split.isVertical = true; split.dividerStyle = .thin; split.delegate = self
    split.addArrangedSubview(sidebar); split.addArrangedSubview(area)
    // the remembered width (a driven test run reads and writes none: every run starts from the theme's)
    let sideW = CGFloat(TestHooks.active ? 0 : UserDefaults.standard.double(forKey: "sidebarWidth")).clamped(Theme.sidebarMinWidth, 900, or: Theme.sidebarWidth)
    sidebar.setFrameSize(NSSize(width: sideW, height: frame.height))
    area.setFrameSize(NSSize(width: max(100, frame.width - sideW - split.dividerThickness), height: frame.height))
    // The split view sits IN the content view, it is not the content view: a panel (the palette, Settings) and the away
    // note are added to the content view, and a subview of an NSSplitView is one more pane (second Mac run,
    // 2026-12-10: the open palette squeezed the sidebar to 205 points).
    let root = NSView(frame: NSRect(origin: .zero, size: frame.size))
    split.frame = root.bounds; split.autoresizingMask = [.width, .height]
    root.addSubview(split)
    window.contentView = root
    // the sidebar holds its width when the window is resized; the terminals take the rest. (First run on a Mac,
    // 2026-12-10: without this the split view gave the sidebar the whole window - the area's frame was still zero.)
    split.setHoldingPriority(NSLayoutConstraint.Priority(260), forSubviewAt: 0)
    split.setHoldingPriority(NSLayoutConstraint.Priority(250), forSubviewAt: 1)
    split.adjustSubviews()
    split.setPosition(sideW, ofDividerAt: 0)
    sidebar.delegate = self; sidebar.list.delegate = self; area.delegate = self; area.layoutModel = layout
    askPane.host = self
    RemoteDesk.attach(self)                                    // M07: a remote keeps its layout on this machine
    askPane.view.frame = area.bounds; askPane.view.autoresizingMask = [.width, .height]
    area.addSubview(askPane.view)                              // over the terminals and their chrome; hidden until it opens
    conn.delegate = self
    if inactive { window.orderFrontRegardless() } else { window.makeKeyAndOrderFront(nil) }   // a desk the on-call opened never takes the keys
    window.makeFirstResponder(area)
    if !conn.isLocal { conn.connect() }
  }

  // ------------------------------------------------------------------ the connection
  func connectionOpened(_ c: DeckConnection) {
    setAway(nil)
    let name = Host.current().localizedName ?? "Mac"
    c.call("deskInit", [["name": name, "kind": "native"]]) { [weak self] r in
      guard let me = self else { return }
      switch r {
      case .failure(let e): me.setAway(e.message)             // "one desk at a time" …
      case .success(let v):
        guard let o = v as? JSONObject else { return }
        me.home = o.str("home"); me.platformOS = o.obj("platform").str("os")
        me.windowIndex = o.int("windowIndex") ?? 0
        let g = o.obj("grid")
        me.layout.regrid(rows: g.int("rows") ?? 2, cols: g.int("cols") ?? 2)
        me.layout.load(json: JSON.text(o.obj("layout")))      // R7: the saved layout of this window
        if !c.isLocal { RemoteDesk.restore(me) }               // M07: a remote takes its own, kept on this machine, not the deck's
        me.attached.removeAll(); me.lastSize.removeAll()     // a reconnect is a fresh window: everything attaches again
        me.ready = true
        me.apply(meta: o.obj("meta"))
        me.reportWindowState()
      }
    }
  }
  func connectionClosed(_ c: DeckConnection, reason: String) {
    ready = false
    setAway(reason.hasPrefix("refused") ? "This deck refused the link (\(reason)). Check the link in Settings → Phone on the deck." : "The deck is away — reconnecting…")
    reconnect?.invalidate()
    if !reason.hasPrefix("refused") { reconnect = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in self?.conn.connect() } }
  }
  func connection(_ c: DeckConnection, data id: String, bytes: UnsafePointer<CChar>, count: Int, replay: Bool) {
    guard let pane = panes[id] else { return }
    let replies = pane.feed(bytes, count: count)
    ProgramCopy.took(self, pane, replay: replay)               // 0.9.2: the program's own copy (OSC 52) reaches the pasteboard at once
    // the terminal's own answers (cursor position, device attributes): the deck's window writes them back; a
    // remote desk never does (R8) — the deck's own window, if one shows the tile, answers
    if conn.isLocal, !replay, !replies.isEmpty, LocalExtras.replyAllowed(meta.tile(id)) { c.input(id, replies) }   // M18: not for a sleeping tile
    if conn.isLocal, !pane.title.isEmpty, pane.title != meta.tile(id)?.title { c.fire("setOscTitle", [id, pane.title]) }
    WalkAndFocus.dataIn(self, id)                              // M04: a session that has just come up gets its redraw (2.5 s / 1.5 s)
    area.paneChanged(id)
  }
  func connection(_ c: DeckConnection, meta m: JSONObject) { apply(meta: m) }
  func connection(_ c: DeckConnection, exit id: String, code: Int) {
    guard let pane = panes[id] else { return }
    let line = "\r\n[process exited with code \(code)]\r\n"   // 20-terminals.js deck.onExit
    _ = line.withCString { pane.feed($0, count: line.utf8.count) }
    pane.exitLine = line
    area.paneChanged(id)
  }
  func connection(_ c: DeckConnection, reset id: String) { panes[id]?.reset(); area.paneChanged(id); WalkAndFocus.markStarting(self, id) }   // M04: markStarting
  func connection(_ c: DeckConnection, event name: String, payload: Any?) { DeckEvents.dispatch(name, payload: payload, from: self) }   // Registries.swift: the six built-ins and the stubs
  var leavingIds: Set<String> = []

  private func setAway(_ text: String?) {
    away?.removeFromSuperview(); away = nil
    guard let text = text, let content = window.contentView else { return }
    let f = NSTextField(labelWithString: text)
    f.textColor = Theme.fg; f.backgroundColor = Theme.rgb(0x3a2a12); f.drawsBackground = true; f.alignment = .center
    f.frame = CGRect(x: 0, y: content.bounds.height - 26, width: content.bounds.width, height: 26); f.autoresizingMask = [.width, .minYMargin]
    content.addSubview(f); away = f
  }

  // ------------------------------------------------------------------ meta (70-meta.js applyMeta)
  private func apply(meta raw: JSONObject) {
    var m = TestHooks.overlaid(raw)                              // (a driven run's made-up fields laid over it; otherwise raw itself)
    // the squares and palette rows of the person's own tiles are this Mac's own deck's windows' alone: a remote deck's
    // lists (a foreign or broken one: the deck sends none) draw nothing here
    if !conn.isLocal { m["webTiles"] = nil; m["programTiles"] = nil }
    let change = meta.apply(m)
    for id in change.removed { panes[id] = nil; attached.remove(id); lastSize[id] = nil; if zoomed == id { zoomed = nil } }
    if let sp = panel as? SpecialPromptPanel, meta.tile(sp.tileId).map({ $0.exited }) ?? true { closePanel() }   // its session went
    layout.prune(live: meta.tiles.map { $0.id })
    let g = meta.grid
    if g != layout.grid { layout.regrid(rows: g.rows, cols: g.cols) }
    if selected == nil || meta.tile(selected!) == nil {        // the selection falls back: remembered, else the first tile
      let remembered = UserDefaults.standard.string(forKey: "selected.\(windowIndex)")
      selected = meta.tile(remembered ?? "") != nil ? remembered : meta.ordered.first?.id
    }
    area.configureFont(family: meta.fontFamily, size: zoomed != nil ? CGFloat(meta.settings.double("zoomFontSize") ?? Double(meta.fontSize)) : meta.fontSize)
    relayout()
    LocalExtras.metaApplied(self)                              // M18: the trust-prompt size, the sidebar's side, the maximised window
    askPane.setMeta(m)                                         // 49-asks.js paintAsks: the asks tile, the marks, the pane (the same meta the
                                                               // model took: it used to get the one WITHOUT a driven run's made-up fields)
    if TestHooks.active { TestHooks.metaApplied() }
  }

  // ------------------------------------------------------------------ what is on screen (25-layout.js visibleIds / applyLayout)
  private var visibleIds: [String] {
    if let z = zoomed, meta.tile(z) != nil { return [z] }
    if layout.isEmpty {
      // no layout: the selected tile fills the area — unless another window of the deck holds it (the empty notice)
      guard let s = selected, let t = meta.tile(s) else { return [] }
      if conn.isLocal, let w = t.inWindow, w != windowIndex { return [] }     // never "held elsewhere" on a remote (M07)
      return [s]
    }
    return layout.ids.filter { meta.tile($0) != nil }
  }
  private func frame(of id: String) -> CGRect {
    let b = area.bounds
    if zoomed == id || layout.isEmpty { return b }
    guard let r = layout.rect(of: id) else { return .zero }
    return CGRect(x: (r.minX * b.width).rounded(), y: (r.minY * b.height).rounded(), width: (r.width * b.width).rounded(), height: (r.height * b.height).rounded())
  }
  /// Everything that follows from "the layout, the selection, the window size or a meta changed".
  func relayout() {
    guard ready else { return }
    WalkAndFocus.relayoutBegin(self)                           // M04: a zoom outlives its place in the layout by nothing
    let ids = visibleIds
    let hidden = window.isMiniaturized || !window.isVisible
    var frames: [PaneFrame] = []
    for id in ids {
      guard let t = meta.tile(id) else { continue }
      let f = frame(of: id)
      var size = area.fit(f)
      var owned = t.mirror != nil
      var fit = PaneFit.Kind.none                              // ...and then its text may shrink until that screen's rows fit this pane (PaneFit.swift; a setting of this Mac)
      if let m = t.mirror { size = (m.cols, m.rows); fit = .rows }   // another client owns the size: render at exactly its size
      else if let e = Driver.sizedElsewhere(self, t) { size = e; owned = true; fit = .both }   // ...or the deck says another kind of screen drives it (a setting of this Mac)
      let pane = panes[id] ?? { let p = TerminalPane(id: id, cols: size.cols, rows: size.rows); panes[id] = p; return p }()
      pane.resize(cols: size.cols, rows: size.rows)
      // only a visible pane this window drives pushes its size (20-terminals.js fitOne)
      if !owned, !hidden, !t.asleep, lastSize[id].map({ $0 != (size.cols, size.rows) }) ?? true { conn.resize(id, cols: size.cols, rows: size.rows); lastSize[id] = (size.cols, size.rows) }
      if !attached.contains(id) { pane.reset(); conn.attach(id); attached.insert(id) }      // a pane coming on screen is reset locally, then replayed
      // the pane's name: its tile's word (app.cpp paneAbbr: a Gemini, Codex or Grok tile's label too), green while its agent is busy
      frames.append(PaneFrame(pane: pane, frame: f, title: t.displayTitle + (zoomed == id ? " · zoomed" : "") + (t.raw["skillDrafts"] != nil ? " · skill draft" : ""), abbr: AgentTiles.abbr(t, meta), busy: AgentTiles.busy(t), attention: t.attention, fit: fit))
    }
    for id in attached.subtracting(ids) { conn.detach(id); attached.remove(id); lastSize[id] = nil }   // attach only what is on screen
    conn.shown(ids, hidden: hidden)
    area.setPanes(frames)
    sidebar.update(meta: meta, selected: selected, placed: Set(layout.ids), windowIndex: windowIndex, claudeAllowed: true)
    // the window's title: the one session that fills it, else `Claude Deck [n]` (25-layout.js paintWindowTitle)
    if ids.count == 1, let t = meta.tile(ids[0]) { window.title = t.displayTitle } else { window.title = windowIndex == 0 ? Edition.productName : "\(Edition.productName) [\(windowIndex + 1)]" }
    area.setNote(ids.isEmpty && selected != nil && conn.isLocal ? "This session is shown in another window of the deck." : nil)
    WalkAndFocus.relayoutEnd(self, ids)                        // M04: title suffix, slot, redraw by itself, overlay
  }
  func sendLayout() { conn.layout(layout); relayout() }

  // ------------------------------------------------------------------ selecting and placing
  /// 20-terminals.js activate: select; an unplaced tile takes the pane selected before (layoutAdopt); the zoom follows
  func activate(_ id: String) {
    guard meta.tile(id) != nil else { return }
    let previous = selected
    selected = id
    UserDefaults.standard.set(id, forKey: "selected.\(windowIndex)")
    if zoomed != nil, !layout.cells(of: id).isEmpty { zoomed = id }   // M04: the zoom follows a selection that has a cell (app.cpp activate)
    if WalkAndFocus.adopted(self, id, previous: previous) {   // M04: the selected empty slot takes it; refused while zoomed
    } else if !layout.isEmpty, layout.cells(of: id).isEmpty, let p = previous, p != id {
      let cells = layout.cells(of: p)
      if !cells.isEmpty { layout.place(id, cells: cells); conn.layout(layout) }
    }
    relayout()
  }
  /// F2 / F3 / F4: place a tile on cells (legalised: R1; evictions: R6; shrinks: R3)
  func place(_ id: String, cells: [Int]) {
    guard meta.tile(id) != nil, !cells.isEmpty else { return }
    if WalkAndFocus.beforePlace(self) { return }                // M04: no hand change to the grid while zoomed (a note); clears the empty slot
    layout.place(id, cells: cells)
    selected = id
    sendLayout()
  }
  func areaSelected() -> String? { selected }
  func areaSelect(_ id: String) { if Connect.pickClick(self, id) { return }; WalkAndFocus.paneTaken(self, id) }   // M15: picking mode takes the click          // M04: a press on a pane = the selection and the keys (was: if id != selected { activate(id) })
  func areaDrop(tileId: String, cells: [Int]) { WalkAndFocus.drop(self, tileId, cells) }   // M04: the first drop onto a full-screen session splits it
  func sidebarSelect(_ id: String) { if Connect.pickClick(self, id) { return }; activate(id) }   // M15: picking mode takes the click
  func sidebarPlace(_ id: String) {
    // (0.9.19, app.cpp click) zoomed, and the tile has no pane in this window: it takes the first free cell under the zoom
    // and the zoom moves to it; with no free cell it is refused with the note, as before
    if zoomed != nil, layout.cells(of: id).isEmpty, meta.tile(id) != nil {
      let taken = layout.takenCells
      guard let cell = layout.fullSet.first(where: { !taken.contains($0) }) else { WalkAndFocus.zoomBlocks(self); return }
      layout.place(id, cells: [cell]); conn.layout(layout)
      noteTimer?.invalidate(); area.setNote(nil)             // the first click's "Zoomed" note: it is being done
      if TestHooks.active { TestHooks.note("m04 zoomed: \(id) takes cell \(cell) and the zoom") }
      activate(id)                                           // (the zoom follows a selection that has a cell)
      window.makeFirstResponder(area)
      return
    }
    // double-click: into the pane selected before, else the whole grid
    let cells = selected.flatMap { layout.cells(of: $0) }.flatMap { $0.isEmpty ? nil : $0 } ?? Array(1...(layout.grid.rows * layout.grid.cols))
    place(id, cells: cells)
    window.makeFirstResponder(area)
  }

  // ---- the digit chord (F2): Option+digit from anywhere, a bare digit while the sidebar has the keys (R2).
  //      Keys by PHYSICAL position (with Option down a Mac reports the Option glyph, not the digit).
  private static let digitKeyCodes: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]
  func chordDown(_ e: NSEvent) -> Bool {
    guard let d = DeckWindowController.digitKeyCodes[e.keyCode], d <= layout.grid.rows * layout.grid.cols, selected != nil else { return false }
    chordHeld.insert(e.keyCode); chordCells.insert(d)
    return true
  }
  func areaKeyUp(_ event: NSEvent) { chordUp(event) }
  func chordUp(_ e: NSEvent) {
    guard chordHeld.remove(e.keyCode) != nil, chordHeld.isEmpty else { return }
    let cells = Array(chordCells).sorted(); chordCells.removeAll()
    if let s = selected { place(s, cells: cells) }             // the diagonal {1,4} is promoted by the model (R1)
  }
  func chordAbandon() { chordHeld.removeAll(); chordCells.removeAll() }

  // ------------------------------------------------------------------ the window's own keys
  /// lib/platform.js keyAction (the Mac branch, through the core) + the chord. Called for every key-down in the
  /// terminal area before the terminal sees it; the app's local key monitor calls it for the chrome too.
  func areaWindowKey(_ event: NSEvent) -> Bool {
    conn.windowKey()                                           // "the user is at this machine" (local decks: hibernation, the driver)
    return WindowKeys.run(event, self)                         // the handler chain: Registries.swift (BuiltinKeys)
  }
  /// F11 / F12's walk, as a plain step in the sidebar's order (the preview / commit / Esc of 25-layout.js: PARITY)
  func step(_ d: Int) {
    WalkAndFocus.step(self, d)                                 // M04: a preview (commit / Esc), the leaving mark; was a plain step
  }
  func toggleZoom() {
    guard WalkAndFocus.zoomWillToggle(self) else { return }    // M04: only a pane that has a cell zooms (app.cpp zoomToggle)
    zoomed = zoomed == nil ? selected : nil; apply(meta: meta.raw)
    WalkAndFocus.zoomToggled(self)                             // M04: the redraws that fell due behind the zoom run now
  }
  func toggleSidebar() { sidebar.isHidden.toggle(); split.adjustSubviews(); WalkAndFocus.sidebarToggled(self); relayout() }   // M04: the rail
  /// 20-terminals.js redrawTile: reset, re-attach with only what was written at this size, nudge the pty
  func redraw(_ id: String) {
    if CloudPanes.redraw(self, id) { WalkAndFocus.flash(self, id); return }   // M17: a cloud pane's page loads again (48-cloud.js cloudRedraw)
    guard let pane = panes[id], let t = meta.tile(id) else { return }
    pane.reset(); conn.attach(id, sinceResize: true)
    if t.mirror == nil, Driver.sizedElsewhere(self, t) == nil, pane.cols > 2, pane.rows > 1 { conn.fire("nudge", [id, pane.cols, pane.rows]) }
    area.paneChanged(id)
    WalkAndFocus.flash(self, id)                               // M04: the name flashes green (600 ms)
  }

  // ------------------------------------------------------------------ the terminal area's other asks
  var areaIsLocal: Bool { conn.isLocal }
  func areaTile(_ id: String) -> Tile? { meta.tile(id) }
  func areaSend(_ id: String, _ bytes: [UInt8], realKey: Bool) {
    guard let t = meta.tile(id) else { return }
    if realKey && askPane.isOpen { return }                    // nothing typed (or pasted) reaches a terminal behind the ask pane
    if realKey { panes[id]?.personAt = ProcessInfo.processInfo.systemUptime }   // (0.9.2, ProgramCopy: a key of its person's)
    // R8: a remote sends real keystrokes and nothing else. The view only calls this with realKey false for the
    // terminal's own reports in LOCAL mode; this is the second lock, and the codec's `synthesised` the third.
    if !conn.isLocal {
      if !realKey { return }
      if bytes.withUnsafeBufferPointer({ b in b.withMemoryRebound(to: CChar.self) { db_frame_synthesised($0.baseAddress, $0.count) != 0 } }) { return }
    }
    if t.asleep { return }                                     // a sleeping tile is not woken by its own terminal
    conn.input(id, bytes)
    if realKey, let p = panes[id] {   // a real key: the tile is no longer fresh, and is being typed into now
      let now = Date().timeIntervalSinceReferenceDate
      if p.inputNotedAt == 0 || now - p.inputNotedAt > 5 { p.inputNotedAt = now; conn.fire("userInput", [id]) }
    }
  }
  func areaWheelReport(_ id: String, _ report: [UInt8]) { conn.wheel(id, report) }
  func areaPaneName(_ id: String, doubleClick: Bool) { WalkAndFocus.paneName(self, id, doubleClick: doubleClick) }   // M04: a click redraws after a beat (250 ms), a double-click zooms
  func areaResized() { relayout() }
  func areaNote(_ text: String) { note(text, seconds: 3) }
  func note(_ text: String, seconds: Double) {
    area.setNote(text)
    noteTimer?.invalidate()
    noteTimer = Timer.scheduledTimer(withTimeInterval: max(0.5, seconds), repeats: false) { [weak self] _ in self?.area.setNote(nil) }
  }
  func areaContextMenu(for id: String, event: NSEvent) -> NSMenu? { sidebarMenu(for: id) }

  // ------------------------------------------------------------------ the sidebar's asks (30-tiles.js, 35-groups.js openTileMenu)
  func sidebarMenu(for id: String) -> NSMenu? {
    guard let t = meta.tile(id) else { return nil }
    return TileMenu.build(tile: t, meta: meta, controller: self)   // Registries.swift: the rows by section (BuiltinMenu)
  }
  func report(_ r: Result<Any?, DeckError>) { TileStrip.refused(self, "", r) }    // a call the deck refuses is said, never swallowed
  func callDone(_ r: Result<Any?, DeckError>) { report(r) }   // the palette's calls (Panels.swift): a refusal is said the same way
  func beginRename(_ id: String) { sidebar.list.beginRename(id) }
  /// the Special prompt form for one session (35-groups.js: activate it, then the form)
  func openSpecialPrompt(_ id: String) { activate(id); showPanel(.specialPrompt) }
  /// Make… / Rename (30-tiles.js promptInline, roleAsks): the name in a sheet, `initial` selected - a QB and a chat are
  /// asked for the run's name; an empty name does nothing; the deck's `makeAuditor` does the rest (a rename too, which
  /// sends no role: the deck keeps the one it has)
  func askAuditorName(_ tileId: String, initial: String, role: String = "") {
    let m = Auditors.role(role), rename = meta.tile(tileId)?.auditor != nil
    let alert = NSAlert()
    alert.messageText = role.isEmpty ? "Auditor name" : "The run's name"
    var info = "The deck types the AUDITOR prompt into this session."
    if rename { info = "Its children are renamed with it." } else if !role.isEmpty { info = "\(m.word) = \(m.hint)." }
    if !role.isEmpty { info += " The tile becomes \"<name>\(m.tag)\"." }
    alert.informativeText = info
    alert.addButton(withTitle: "OK"); alert.addButton(withTitle: "Cancel")
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)); field.stringValue = initial
    alert.accessoryView = field
    alert.window.initialFirstResponder = field
    alert.beginSheetModal(for: window) { [weak self] r in
      guard r == .alertFirstButtonReturn, let self = self else { return }
      let v = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      // the deck's note on what the person must know (a Grok auditor asks before each file it writes; app.cpp auditorItems `made`)
      let args: [Any] = rename || role.isEmpty ? [tileId, v] : [tileId, v, role]
      if !v.isEmpty { self.conn.call("makeAuditor", args) { [weak self] r in
        if case .success(let x) = r, let note = (x as? JSONObject)?.str("note"), !note.isEmpty {
          self?.note(note, seconds: 6); if TestHooks.active { TestHooks.note("auditor note: " + note) }
        }
        self?.report(r)
      } }
    }
    field.selectText(nil)
  }
  func sidebarClose(_ id: String) { conn.call("closeTile", [id]) { [weak self] in self?.report($0) } }
  func sidebarCall(_ fn: String, _ args: [Any]) { conn.call(fn, args) { [weak self] in self?.report($0) } }   // the held rows' x / Send
  func sidebarRename(_ id: String, to title: String) { conn.call("renameTile", [id, title]) { [weak self] in self?.report($0) } }
  func sidebarReorderPinned(_ ids: [String]) { conn.call("reorder", [ids]) { [weak self] in self?.report($0) } }
  func sidebarDraggedOut(_ id: String, at screenPoint: NSPoint) { if conn.isLocal { owner?.openWindow(holding: id, at: screenPoint) } }
  func sidebarNewTerminal() { newTile(["kind": "shell"]) }
  func sidebarNewSession(account: String) { newTile(["kind": "claude", "account": account]) }
  func newTile(_ spec: JSONObject) {
    conn.call("newTile", [spec]) { [weak self] r in
      guard let me = self else { return }
      me.report(r)
      // the new tile is in the NEXT meta; select it when it arrives (25-layout.js placeNew: the first empty region — PARITY)
      if case .success(let v) = r, let id = v as? String { me.pendingSelect = id; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if me.meta.tile(id) != nil { WalkAndFocus.placeNew(me, id); me.window.makeFirstResponder(me.area) } } }
    }
  }
  private var pendingSelect: String?
  func sidebarTool(_ name: String, from view: NSView) {
    switch name {
    case "palette": showPanel(.palette)
    case "settings": toggleSettings()
    case "elsewhere": showPanel(.elsewhere)
    case "past": showPanel(.past)
    default: break
    }
  }

  // ------------------------------------------------------------------ the ask pane (AskPane.swift)
  func sidebarAsks(row: String?) { WalkAndFocus.asksTileClick(self, row: row) }
  func sidebarAsksHover() { askPane.prewarm() }
  /// the palette's ask entries (88-palette.js)
  var asks: AskModel { askPane.model }
  func openAsks(_ mode: String, scrollTo: String? = nil) { askPane.openPane(mode, scrollTo: scrollTo) }
  var askConn: DeckConnection { conn }
  var askDownloadFolders: [String] { conn.isLocal ? (owner?.localHost?.askDownloads ?? []) : [] }
  func askActivate(_ tileId: String) { activate(tileId) }
  func askPaneShown(_ on: Bool) { window.makeFirstResponder(on ? askPane.keyView : area) }
  func askNote(_ text: String, seconds: Double) { note(text, seconds: seconds) }
  /// a launch page's Start (AskPane.launchStart): as newTile below, but the pane stays open and keeps the keyboard
  func askNewTile(_ spec: JSONObject, done: @escaping (Bool, String) -> Void) {
    conn.call("newTile", [spec]) { [weak self] r in
      switch r {
      case .success(let v):
        if let me = self, let id = v as? String {
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if me.meta.tile(id) != nil { WalkAndFocus.placeNew(me, id) } }
        }
        done(true, "")
      case .failure(let e):
        done(false, e.message)
      }
    }
  }
  func askRunTile(_ tileId: String) {
    if meta.tile(tileId) != nil { WalkAndFocus.placeNew(self, tileId); return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in if let me = self, me.meta.tile(tileId) != nil { WalkAndFocus.placeNew(me, tileId) } }
  }
  func askChanged() { sidebar.updateAsks(askPane.model, paneAll: askPane.mode == "all") }

  // ------------------------------------------------------------------ panels (Panels.swift)
  func showPanel(_ kind: DeckPanelKind) {
    if kind == .asks { askPane.openPane("all"); return }      // the ask pane is not a panel: it is over the terminal area
    closePanel()
    guard let content = window.contentView else { return }
    let ctx = DeckPanelContext(meta: meta, conn: conn, selected: selected, controller: self)
    guard let p = DeckPanels.make(kind, context: ctx) else { areaNote("\(kind.title) is not in the Mac shell yet (mac/PARITY.md)."); return }
    p.view.frame = p.preferredFrame(in: content.bounds); p.view.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin]
    content.addSubview(p.view)
    panel = p
    p.opened(in: window)
  }
  /// the gear and Cmd+, open Settings, and close it again when it is the open panel (50-settings.js: the gear toggles)
  func toggleSettings() { if panel is SettingsPanel { closePanel() } else { showPanel(.settings) } }
  func closePanel() { panel?.view.removeFromSuperview(); panel = nil; window.makeFirstResponder(askPane.isOpen ? askPane.keyView : area) }

  // ------------------------------------------------------------------ the window
  private func reportWindowState() {
    conn.windowState(visible: window.isVisible && !window.isMiniaturized, focused: window.isKeyWindow)
    conn.windowBounds(window.frame)
  }
  func windowDidBecomeKey(_ n: Notification) { reportWindowState(); area.focusChanged(window.firstResponder === area) }
  func windowDidResignKey(_ n: Notification) { chordAbandon(); reportWindowState(); area.focusChanged(false) }
  func windowDidMiniaturize(_ n: Notification) { reportWindowState(); relayout(); askPane.setMinimised(true) }       // shows nothing, drives nothing
  func windowDidDeminiaturize(_ n: Notification) { reportWindowState(); relayout(); askPane.setMinimised(false) }
  func windowDidMove(_ n: Notification) { conn.windowBounds(window.frame) }
  func windowDidEndLiveResize(_ n: Notification) { conn.windowBounds(window.frame) }
  func splitViewDidResizeSubviews(_ n: Notification) { if !sidebar.isHidden && !TestHooks.active { UserDefaults.standard.set(Double(sidebar.frame.width), forKey: "sidebarWidth") } }
  /// a window resize goes to the terminals: the sidebar keeps its width (the 1400-wide test window had shrunk a 340 sidebar to 298)
  func splitView(_ s: NSSplitView, shouldAdjustSizeOfSubview v: NSView) -> Bool { v !== sidebar }
  func splitView(_ s: NSSplitView, constrainMinCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat { Theme.sidebarMinWidth }
  func splitView(_ s: NSSplitView, constrainMaxCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat { s.bounds.width * Theme.sidebarMaxFraction }
  /// Cmd+W / the red button. A LOCAL deck's window closing touches no session (its tiles drop out of that layout and
  /// run on); the LAST one closing leaves the deck in the Dock with every pty alive (main.js on a Mac) — the app
  /// delegate decides that, not this window.
  func windowWillClose(_ n: Notification) {
    reconnect?.invalidate()
    askPane.shutdown()                                         // its web view (and, with the last one, the WebContent process) goes
    conn.close()
    owner?.windowClosed(self)
  }
}

// ---------------------------------------------------------------------------------------------- the test driver's doors
// (TestDriver.swift reads and nudges the window through these; this file's privates stay private. Nothing here runs
// unless the driver calls it.)
extension DeckWindowController {
  var testMeta: DeckMeta { meta }
  var testPanes: [String: TerminalPane] { panes }
  var testSelected: String? { selected }
  var testZoomed: String? { zoomed }
  var testLayout: GridLayout { layout }
  var testReady: Bool { ready }
  var testWindowIndex: Int { windowIndex }
  var testPanelName: String { panel.map { String(describing: type(of: $0)) } ?? "none" }
  var testAskOpen: Bool { askPane.isOpen }
  var testHome: String { home }
  var testVisibleIds: [String] { visibleIds }
  func testFrame(of id: String) -> CGRect { frame(of: id) }
  func testActivate(_ id: String) { activate(id); window.makeFirstResponder(area) }
  /// the child views' zones, in the window's content coordinates (y down)
  func testZones() -> [TestZone] {
    var z = sidebar.testZones() + area.testZones()
    if let p = panel as? TestZoneProviding { z += p.testZones() }
    z += Connect.testZones(self)                               // M15: link-mark, pick-ok / pick-dim, connect-what
    z += WalkAndFocus.testZones(self)                          // M04: walk, slot, drop-label, rail, focus
    z += TestHooks.menuZones()
    // a zone scrolled or clipped out of sight has a null rectangle (infinite numbers): it is not on screen, so it is not
    // a zone (the palette's rows below its visible part crashed the dump's Int() on 2026-12-10)
    return z.filter { $0.frame.minX.isFinite && $0.frame.minY.isFinite && $0.frame.width.isFinite && $0.frame.height.isFinite }
  }
  /// bytes into the selected pane's terminal as if its program had written them
  func testFeed(_ bytes: [UInt8], replay: Bool = false) -> Bool {
    guard let id = selected, let pane = panes[id] else { return false }
    if bytes.isEmpty { return true }
    let replies = bytes.withUnsafeBufferPointer { b in b.withMemoryRebound(to: CChar.self) { pane.feed($0.baseAddress!, count: b.count) } }
    ProgramCopy.took(self, pane, replay: replay)
    if conn.isLocal, !replies.isEmpty { conn.input(id, replies) }
    area.paneChanged(id)
    return true
  }
  var testFirstResponder: NSResponder? { window.firstResponder }
  var testArea: TerminalAreaView { area }
}

private extension CGFloat {
  func clamped(_ lo: CGFloat, _ hi: CGFloat, or fallback: CGFloat) -> CGFloat { self <= 0 ? fallback : Swift.min(hi, Swift.max(lo, self)) }
}
