// mac/Sources/ClaudeDeck/TerminalSelection.swift — the terminal view's selection, copy and scroll keys (audit package M03).
// The RULES are the engine's (core/vt/selection.hpp through db_term_selection_*): word / line / Shift+click, the
// selection following its text when a full-screen session redraws, the alt-screen drag that outlives the pane's rows
// (DragSpill), the tidy copy. This file is what a VIEW adds: the pointer's presses and drags, the 50 ms drag-scroll
// repeat, copy on select, Ctrl+Shift+C, Cmd+Up / Cmd+Down, the palette's switch and the "Copied" note. The painting of a
// selection is TerminalRenderer's (it reads TerminalPane.selectionRun).
// Windows counterpart: App::onMouseDown / onMouseMove / onMouseUp / dragScrollTick / finishDrag / copyOnSelect and
// onKeyDown's Ctrl+Shift+C / Ctrl+Home / Ctrl+End in windows/src/app.cpp. JS mirrored: renderer/js/20-terminals.js
// (deskCopyOnSelect, copyOnSelectKind, attachCustomKeyEventHandler: Cmd+Up / Cmd+Down on a Mac), 88-palette.js (the switch).
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
import AppKit
import DeckCoreBridge

enum TerminalSelection {
  /// Registries.bootstrap(): the keys of the terminal view, before the ask pane's shield
  static func register() {
    WindowKeys.register("terminal-view", before: "ask-pane-shield") { k in
      let c = k.controller
      guard !c.askPane.isOpen, let id = c.selected, let pane = c.panes[id] else { return .pass }
      let f = k.flags, code = k.event.keyCode
      // Ctrl+Shift+C copies the selection and sends nothing (app.cpp onKeyDown; 20-terminals.js: xterm's own copy). Taken even with nothing selected.
      if f.contains(.control) && f.contains(.shift) && !f.contains(.command) && !f.contains(.option) && code == 8 {
        if copy(pane) { c.area.noteCopied(); pane.copiedAt = ProcessInfo.processInfo.systemUptime }
        return .taken
      }
      // Cmd+Up / Cmd+Down: top / bottom of the scrollback, the Mac's Ctrl+Home / Ctrl+End (20-terminals.js :155-160); Ctrl+Home /
      // End too, for an external keyboard. A full-screen app (the alternate screen, a Claude tile) owns its own scrolling.
      let toTop = (f.contains(.command) && !f.contains(.shift) && code == 126) || (f.contains(.control) && code == 115)
      let toEnd = (f.contains(.command) && !f.contains(.shift) && code == 125) || (f.contains(.control) && code == 119)
      if toTop || toEnd {
        // (release 41, row 2.4: a program that tracks the mouse scrolls its own view too, as app.cpp appOwns)
        if pane.state.alt_screen != 0 || pane.state.mouse_mode != 0 || c.areaTile(id)?.kind == "claude" { return .pass }
        pane.scrollOffset = toTop ? pane.scrollback : 0
        c.area.refresh()
        return .taken
      }
      return .pass
    }
  }

  // ------------------------------------------------------------------ the clipboard
  /// A test run writes a pasteboard of its own (the runner's clipboard is nobody's business); `dump clipboard` reads it
  // VERIFY: NSPasteboard(name:) makes a private named pasteboard on a headless runner without a prompt
  static var pasteboard: NSPasteboard { TestHooks.active ? NSPasteboard(name: NSPasteboard.Name("app.claude-deck.native.test")) : NSPasteboard.general }
  static func setClipboard(_ s: String) { let pb = pasteboard; pb.clearContents(); pb.setString(s, forType: .string) }
  /// the pane's selection onto the clipboard; false = nothing selected
  @discardableResult static func copy(_ pane: TerminalPane) -> Bool {
    let t = pane.selectedText
    if t.isEmpty { return false }
    setClipboard(t); pane.copiedAt = ProcessInfo.processInfo.systemUptime   // (the Ctrl+C guard)
    return true
  }

  // ------------------------------------------------------------------ copy on select
  // Windows keeps the switch in config.json; this Mac keeps it in UserDefaults (the audit: "this Mac's own"). On by default.
  static var copyOnSelectSet: Bool {
    get { UserDefaults.standard.object(forKey: "copyOnSelect") as? Bool ?? true }
    set { UserDefaults.standard.set(newValue, forKey: "copyOnSelect") }
  }
  /// app.cpp copyOnSelectOn: a REMOTE copies every pane; the LOCAL deck every tile that is not a Claude session (a terminal,
  /// a Gemini tile; 2026-12-08) - Claude Code's own TUI selects and copies on release
  static func copyOnSelectOn(tile: Tile?, local: Bool) -> Bool {
    if !copyOnSelectSet { return false }
    if !local { return true }
    guard let t = tile else { return false }
    return t.kind != "claude"
  }
  /// the palette's row (88-palette.js / app.cpp:2755): its title, its hint, and what it does
  // VERIFY: a tuple with a closure element as a return value (escaping is implied); if not, name a small struct
  static func paletteEntry(local: Bool) -> (title: String, hint: String, run: (DeckWindowController?) -> Void) {
    let scope = local ? "terminal and Gemini tiles" : "this Mac"
    if copyOnSelectSet {
      return ("Copy on select: turn off", "on: a selection is copied as you make it (\(scope))", { c in
        TerminalSelection.copyOnSelectSet = false; c?.note("Copy on select is off: Cmd+C or right-click copies", seconds: 2.5) })
    }
    return ("Copy on select: turn on", "off: Cmd+C or right-click copies (\(scope))", { c in
      TerminalSelection.copyOnSelectSet = true; c?.note("Copy on select is on", seconds: 2) })
  }

  // ------------------------------------------------------------------ drag scroll
  /// How far past the grid's top (-) or bottom (+) the pointer is, in lines a tick: 1 to 15 over 50 points; 0 inside.
  /// core/input/mouse.hpp dragScrollAmount (xterm's SelectionService _dragScroll) - the same arithmetic, in Swift.
  static func dragScrollAmount(offset: CGFloat, gridHeight: CGFloat) -> Int {
    var o = Double(offset)
    if o >= 0 && o <= Double(gridHeight) { return 0 }
    if o > Double(gridHeight) { o -= Double(gridHeight) }
    o = o < -50 ? -50 : (o > 50 ? 50 : o)
    o /= 50
    return Int((o > 0 ? 1.0 : -1.0) + (o * 14).rounded())
  }
  static let dragScrollInterval: TimeInterval = 0.05            // mouse::kDragScrollIntervalMs
  /// app.cpp kDragWheelLines: on the alternate screen one wheel report goes per this many lines a tick would have scrolled
  static let dragWheelLines = 3
}

/// One terminal area's selection gesture: a press that starts a drag, the pointer's moves, the 50 ms tick that scrolls
/// while the pointer is past the grid's edge, the release. The bridge's engine decides what is selected.
final class SelectionController {
  private unowned let area: TerminalAreaView
  private var dragFrame: PaneFrame?
  private var scrollAmt = 0, wheelBudget = 0
  private var lastPoint = CGPoint.zero
  private var timer: Timer?
  private var noteToken = 0
  /// M07 (a remote's click over a session that tracks the mouse): called on a release that selected nothing, with the
  /// pane, the point in the area's coordinates and the event. Left empty here: `db_conn_click` is that package's.
  static var onClick: ((TerminalAreaView, PaneFrame, CGPoint, NSEvent) -> Void)?

  init(area: TerminalAreaView) { self.area = area }
  deinit { timer?.invalidate() }

  var isDragging: Bool { dragFrame != nil }
  func isDragging(_ id: String) -> Bool { dragFrame?.pane.id == id }

  /// the engine's line of a viewport row: the normal buffer from its oldest scrollback line, the alt screen from the viewport's top
  func line(_ pane: TerminalPane, row: Int) -> Int { pane.state.alt_screen != 0 ? row : pane.topLine + row }

  // ---- the press (a pane's text, no application owning the mouse)
  func press(_ pf: PaneFrame, count: Int, shift: Bool, cell c: (col: Int, row: Int, px: CGFloat, py: CGFloat)) {
    let pane = pf.pane
    finishQuietly()
    let extend = shift && pane.selectionActive              // Shift+click extends a selection that is there (app.cpp:5205)
    let mode = extend ? DB_SEL_CHAR : (count == 2 ? DB_SEL_WORD : (count >= 3 ? DB_SEL_LINE : DB_SEL_CHAR))
    let dragging = db_term_selection_begin(pane.term, Int32(c.col), Int32(line(pane, row: c.row)), mode, extend ? 1 : 0) != 0
    pane.selectionChanged()
    if dragging { start(pf) } else { copyOnSelect(pane) }
  }

  private func start(_ pf: PaneFrame) {
    dragFrame = pf; scrollAmt = 0; wheelBudget = 0
    timer?.invalidate()
    let t = Timer(timeInterval: TerminalSelection.dragScrollInterval, repeats: true) { [weak self] _ in self?.tick() }
    // VERIFY: a Timer in .common modes still fires during mouse tracking (it should; the selection's drag runs through plain mouseDragged calls)
    RunLoop.main.add(t, forMode: .common)                  // (not only the default mode: a drag may be inside a tracking loop)
    timer = t
  }

  // ---- the pointer moved with the button down
  func drag(_ pf: PaneFrame, point p: CGPoint, cell c: (col: Int, row: Int, px: CGFloat, py: CGFloat)) {
    guard isDragging(pf.pane.id), area.renderer != nil else { return }
    let pane = pf.pane
    dragFrame = pf; lastPoint = p
    // (a pane fitted to another screen's size, PaneFit: its own cell; what is lifted out of view is not part of the edge)
    let gridTop = pf.frame.minY + Theme.paneNameBand, gridH = CGFloat(pane.rows) * area.cellSize(of: pane.id).height / area.scale - area.gridLift(of: pane.id)
    // past the top or the bottom edge: the end goes to the line's start or end, and the tick scrolls
    scrollAmt = TerminalSelection.dragScrollAmount(offset: p.y - gridTop, gridHeight: gridH)
    if db_term_selection_drag(pane.term, Int32(c.col), Int32(line(pane, row: c.row)), Int32(scrollAmt > 0 ? 1 : (scrollAmt < 0 ? -1 : 0))) != 0 { pane.selectionChanged() }
  }

  /// every 50 ms while a drag is on (app.cpp dragScrollTick)
  private func tick() {
    guard let pf = dragFrame, scrollAmt != 0, area.renderer != nil else { return }
    let pane = pf.pane, term = pane.term
    if pane.state.alt_screen != 0 {
      // THE ALTERNATE SCREEN has no scrollback to move: past the edge the APPLICATION is asked to scroll, as the wheel asks it
      // (one report; only an application that takes the wheel as reports - never as arrow keys, which would be typing into it),
      // and its redraw moves the drag (the engine's DragSpill, inside db_term_feed). Throttled: one report per dragWheelLines
      // of what a tick would have scrolled (2026-11-24).
      wheelBudget += abs(scrollAmt)
      if wheelBudget < TerminalSelection.dragWheelLines { return }
      wheelBudget = 0
      let y = area.gridTop(of: pf) + (scrollAmt > 0 ? CGFloat(pane.rows) - 0.5 : 0.5) * area.cellSize(of: pane.id).height / area.scale
      if wheelToApp(pf, x: lastPoint.x, y: y, up: scrollAmt < 0) { TestHooks.note("drag past the \(scrollAmt > 0 ? "bottom" : "top"): the application asked to scroll") }
      let changed = scrollAmt > 0 ? db_term_selection_drag(term, Int32(pane.cols), Int32(max(0, pane.rows - 1)), 1) : db_term_selection_drag(term, 0, 0, -1)
      if changed != 0 { pane.selectionChanged() }
      area.refresh()
      return
    }
    pane.scroll(lines: -scrollAmt)
    let line = scrollAmt > 0 ? min(pane.topLine + pane.rows, pane.scrollback + pane.rows - 1) : pane.topLine
    _ = db_term_selection_drag(term, 0, Int32(line), scrollAmt > 0 ? 1 : -1)
    pane.selectionChanged()
    area.refresh()
  }

  /// app.cpp wheelToApp: ONE wheel report at (x, y), the way TerminalAreaView.scrollWheel makes it (a remote: through the codec that refuses any other shape)
  private func wheelToApp(_ pf: PaneFrame, x: CGFloat, y: CGFloat, up: Bool) -> Bool {
    let pane = pf.pane, st = pane.state, d = area.delegate
    let local = d?.areaIsLocal == true
    let tile = d?.areaTile(pane.id)
    let tracks = st.mouse_mode == 1000 || st.mouse_mode == 1002 || st.mouse_mode == 1003
    guard tracks, local || (tile?.mouseOn == true && tile?.sgrMouse == true && st.mouse_encoding == 1006 && tile?.asleep != true) else { return false }
    let c = area.cell(CGPoint(x: x, y: y), in: pf)
    var ev = DBMouseEvent(col: Int32(c.col), row: Int32(c.row), x: Int32(max(0, c.px)), y: Int32(max(0, c.py)), button: DB_BTN_WHEEL,
                          action: up ? DB_ACT_UP : DB_ACT_DOWN, ctrl: 0, alt: 0, shift: 0)
    var out = [CChar](repeating: 0, count: 64)
    let n = db_mouse_report(pane.mouse, &ev, st.mouse_mode, st.mouse_encoding, Int32(pane.cols), Int32(pane.rows), &out, 64)
    guard n > 0 else { return false }
    let bytes = out.prefix(Int(n)).map { UInt8(bitPattern: $0) }
    if local { d?.areaSend(pane.id, bytes, realKey: false) } else { d?.areaWheelReport(pane.id, bytes) }
    return true
  }

  // ---- the release (app.cpp onMouseUp + finishDrag)
  func release(_ event: NSEvent?) {
    guard let pf = dragFrame else { return }
    let pane = pf.pane
    endDrag()
    let r = db_term_selection_end(pane.term)
    pane.selectionChanged()
    // VERIFY: `case DB_SEL_END_CLICK:` - the header's #defines import as Int32 globals and match as expression patterns; if the compiler objects, compare with `==`
    switch r {
    case DB_SEL_END_CLICK:                                  // nothing selected: it was a click
      pane.clearSelection()
      if let e = event { SelectionController.onClick?(area, pf, lastPoint, e) }
    case DB_SEL_END_CUT:                                    // a redraw the drag could not follow: what was selected before it is copied
      let t = pane.selectedText
      if !t.isEmpty { TerminalSelection.setClipboard(t); note("Copied up to the redraw: the selection was cut there", seconds: 3) }
      else { note("Selection cut at the redraw", seconds: 3) }
      TestHooks.note("drag ended cut: \(t.isEmpty ? "nothing copied" : "copied \(t.utf8.count) bytes")")
    default:                                                // DONE, or HELD (it reached past the screen: its kept rows are the text)
      copyOnSelect(pane)
    }
    area.refresh()
  }
  private func endDrag() { timer?.invalidate(); timer = nil; dragFrame = nil; scrollAmt = 0; wheelBudget = 0 }
  /// a press while an old drag is still open (a lost mouse-up): close it without copying
  private func finishQuietly() {
    guard let pf = dragFrame else { return }
    endDrag(); _ = db_term_selection_end(pf.pane.term)
  }

  // ---- copy on select (app.cpp copyOnSelect)
  func copyOnSelect(_ pane: TerminalPane) {
    let d = area.delegate
    guard TerminalSelection.copyOnSelectOn(tile: d?.areaTile(pane.id), local: d?.areaIsLocal == true), pane.selectionActive else { return }
    let s = pane.selectedText
    if s.isEmpty { return }
    TerminalSelection.setClipboard(s); pane.copiedAt = ProcessInfo.processInfo.systemUptime   // (the Ctrl+C guard)
    note("Copied", seconds: 0.9)
    TestHooks.note("copy on select: \(s.utf8.count) bytes")
  }

  /// Cmd+A: the whole buffer (normal: from its oldest scrollback line; alt: the viewport)
  func selectAll(_ pane: TerminalPane) {
    let last = pane.state.alt_screen != 0 ? pane.rows - 1 : pane.scrollback + pane.rows - 1
    _ = db_term_selection_begin(pane.term, 0, 0, DB_SEL_CHAR, 0)
    _ = db_term_selection_drag(pane.term, Int32(pane.cols), Int32(max(0, last)), 0)
    _ = db_term_selection_end(pane.term)
    pane.selectionChanged()
  }

  /// the pane's own note ("Copied" for 0.9 s), taken down by its own timer unless a later note replaced it
  func note(_ text: String, seconds: Double) {
    area.setNote(text)
    noteToken += 1
    let t = noteToken
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in if let me = self, me.noteToken == t { me.area.setNote(nil) } }
  }
}
