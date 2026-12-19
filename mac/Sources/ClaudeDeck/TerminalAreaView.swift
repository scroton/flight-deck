// mac/Sources/ClaudeDeck/TerminalAreaView.swift — the terminal area of one window (#main in the Electron deck): an
// MTKView that draws every placed pane (TerminalRenderer), an AppKit overlay for what is chrome (the panes' name
// bands, borders, the drop preview, an input method's composition), and ALL of the terminal's input: keys through
// NSTextInputClient (IME, dead keys), Option as Meta, the mouse (selection, or reports to the application in local
// mode), the wheel, copy / paste, and tiles dropped from the sidebar.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain). VERIFY marks what to check on the first build.
// Windows counterpart: the WM_KEYDOWN / WM_CHAR / WM_MOUSE* / WM_IME_* handlers and `layoutPanes` in
// windows/src/app.cpp, the pane chrome in windows/src/termview.hpp, windows/src/mouse.hpp.
// JS mirrored: renderer/js/20-terminals.js (attachCustomKeyEventHandler, contextmenu, fitOne, paintPaneName),
// renderer/js/25-layout.js (applyLayout, zoneAt), xterm.js's own keyboard / mouse / selection services.
import AppKit
import MetalKit
import DeckCoreBridge

let kTilePasteboardType = NSPasteboard.PasteboardType("app.claude-deck.native.tile")

protocol TerminalAreaDelegate: AnyObject {
  var areaIsLocal: Bool { get }
  func areaTile(_ id: String) -> Tile?
  func areaSelected() -> String?
  /// One of the window's own keys (Cmd+B, Cmd+Shift+P, a chord digit …): true = consumed, the terminal never sees it
  func areaWindowKey(_ event: NSEvent) -> Bool
  func areaKeyUp(_ event: NSEvent)                             // the chord places when its last key comes up
  /// Bytes for the tile's pty. `realKey`: the user pressed a key (fires `userInput`, wakes nothing synthesised)
  func areaSend(_ id: String, _ bytes: [UInt8], realKey: Bool)
  func areaWheelReport(_ id: String, _ report: [UInt8])
  func areaSelect(_ id: String)
  func areaPaneName(_ id: String, doubleClick: Bool)
  func areaResized()
  func areaDrop(tileId: String, cells: [Int])
  func areaContextMenu(for id: String, event: NSEvent) -> NSMenu?
  func areaNote(_ text: String)
  /// REMOTE (RemoteDesk.swift): a left click that selected nothing, over a pane; Cmd+V / a right click
  func areaRemoteClick(_ id: String, px: Double, py: Double, cellW: Double, cellH: Double, ctrl: Bool, alt: Bool)
  func areaPasteRemote(_ id: String)
}

struct PaneFrame { let pane: TerminalPane; let frame: CGRect; let title: String; let abbr: String; let busy: Bool; let attention: Bool
  var fit = PaneFit.Kind.none }                            // another screen owns its size: which of its sides must fit this pane (PaneFit.swift)

final class TerminalAreaView: NSView, NSTextInputClient {
  weak var delegate: TerminalAreaDelegate?
  let metal = MTKView()
  private(set) var renderer: TerminalRenderer?
  private let chrome = PaneChromeView()
  private var frames: [PaneFrame] = []
  private var placements: [String: PanePlacement] = [:]
  private var blink: Timer?
  var optionIsMeta = true                                   // 20-terminals.js: macOptionIsMeta (+ Option-click forces selection)
  var layoutModel: GridLayout?                              // for the drop preview's hit zones
  lazy var selection = SelectionController(area: self)      // M03: presses, drags, the drag-scroll repeat, copy on select (TerminalSelection.swift)
  let scrollbar = ScrollbarController()                     // M03: the pane's scrollbar (Scrollbar.swift)

  override var isFlipped: Bool { true }                     // y grows down, like the layout's fractions and the grid
  override var acceptsFirstResponder: Bool { true }

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    metal.frame = bounds; metal.autoresizingMask = [.width, .height]
    addSubview(metal)
    chrome.frame = bounds; chrome.autoresizingMask = [.width, .height]
    addSubview(chrome)                                      // above the Metal layer: AppKit composites it
    renderer = TerminalRenderer(view: metal)
    registerForDraggedTypes([kTilePasteboardType, .fileURL])   // a tile from the sidebar (F4), files from Finder
    // xterm's cursorBlink: 600 ms on, 600 ms off
    blink = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in self?.blinkTick() }
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  deinit { blink?.invalidate() }

  var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

  // ------------------------------------------------------------------ geometry
  /// (0.9.2: this window's OWN atlas for that font, size and its display's scale - TerminalRenderer.atlas. It was one
  /// atlas for every window, reconfigured by whichever window asked last.)
  private var fontFamily = "", fontSize: CGFloat = 14
  func configureFont(family: String, size: CGFloat) {
    fontFamily = family; fontSize = size
    renderer?.useAtlas(family: family, size: size, scale: scale)
  }
  /// cols x rows that fit a pane's frame (points): the frame less the name band and the pane's padding, divided by
  /// the cell (renderer/js/20-terminals.js fitOne; xterm's fit addon)
  func fit(_ frame: CGRect) -> (cols: Int, rows: Int) {
    guard let r = renderer else { return (80, 24) }
    let s = scale
    let w = (frame.width - Theme.panePadLeft - Theme.panePadRight - Scrollbar.gutter) * s, h = (frame.height - Theme.paneNameBand - Theme.panePadBottom) * s
    return (max(2, Int(w / r.cellSize.width)), max(1, Int(h / r.cellSize.height)))
  }
  /// The window decided what is on screen: these panes at these frames (points, this view's coordinates).
  func setPanes(_ f: [PaneFrame]) {
    frames = f
    var list: [PanePlacement] = []
    var keep: [String: PanePlacement] = [:]
    let s = scale, selected = delegate?.areaSelected()
    for pf in f {
      let pl = placements[pf.pane.id] ?? PanePlacement(pane: pf.pane)
      let top = ((pf.frame.minY + Theme.paneNameBand) * s).rounded()
      // a pane at ANOTHER screen's size (a mirror; a remote desk's driven tile): its own font size, the largest at which
      // that screen's rows fit this pane, and its bottom shown if even the smallest does not (PaneFit.swift; a setting)
      pl.fitAtlas = nil; pl.lift = 0; pl.clip = nil
      if pf.fit != .none, PaneFit.on, let r = renderer {
        let boxW = (pf.frame.width - Theme.panePadLeft - Theme.panePadRight - Scrollbar.gutter) * s, boxH = (pf.frame.height - Theme.paneNameBand - Theme.panePadBottom) * s
        let size = PaneFit.size(family: fontFamily, base: fontSize, scale: s, cols: pf.fit == .both ? pf.pane.cols : 0, rows: pf.pane.rows, boxW: boxW, boxH: boxH)
        if size < fontSize { pl.fitAtlas = TerminalRenderer.atlas(family: fontFamily, size: size, scale: s) }
        let over = CGFloat(pf.pane.rows * (pl.fitAtlas ?? r.atlas).cellH) - boxH
        if over > 1 { pl.lift = over.rounded() }
        if pl.fitAtlas != nil || pl.lift > 0 { pl.clip = CGRect(x: (pf.frame.minX * s).rounded(), y: top, width: (pf.frame.width * s).rounded(), height: max(0, (pf.frame.maxY * s).rounded() - top)) }
      }
      pl.gridOrigin = CGPoint(x: ((pf.frame.minX + Theme.panePadLeft) * s).rounded(), y: top - pl.lift)
      pl.focused = pf.pane.id == selected && window?.firstResponder === self && window?.isKeyWindow == true
      pf.pane.onHoldExpired = { [weak self] in self?.refresh() }      // M03: DEC 2026's one second is up
      keep[pf.pane.id] = pl; list.append(pl)
    }
    placements = keep
    renderer?.setPlacements(list)
    chrome.frames = f; chrome.selected = selected
    chrome.needsDisplay = true
    CloudPanes.sync(self, f)                                // M17: the cloud panes' pages (CloudPane.swift), under the chrome
    refresh()
  }
  /// After a feed, a scroll, a selection: copy what changed and ask for a frame if anything did.
  func refresh() {
    if renderer?.update() == true { metal.needsDisplay = true }
    if scrollbar.changed(frames) { chrome.needsDisplay = true }       // M03
  }
  func paneChanged(_ id: String) { refresh() }
  private func blinkTick() {
    guard let sel = delegate?.areaSelected(), let pl = placements[sel] else { return }
    pl.pane.cursorOn.toggle()
    refresh()
  }
  private func restartBlink(_ pane: TerminalPane) { pane.cursorOn = true }

  override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); delegate?.areaResized() }
  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    // moved to a display with another scale: the atlas is per device pixel, so this window takes the one for its new
    // scale (and leaves the old one to the windows still on that display)
    renderer?.useAtlas(family: fontFamily, size: fontSize, scale: scale)
    delegate?.areaResized()
  }
  /// the view has its window now (or another one): its scale is that window's, not the main screen's guess
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard window != nil, let r = renderer, r.atlas.scale != scale else { return }
    r.useAtlas(family: fontFamily, size: fontSize, scale: scale)
    delegate?.areaResized()
  }
  override func becomeFirstResponder() -> Bool { focusChanged(true); return true }
  override func resignFirstResponder() -> Bool { focusChanged(false); return true }
  func focusChanged(_ on: Bool) {
    let sel = delegate?.areaSelected()
    for (id, pl) in placements { pl.focused = on && id == sel }
    // xterm's focus reports (DECSET 1004) are the terminal's own bytes: LOCAL mode only (R8)
    if delegate?.areaIsLocal == true, let id = sel, let pl = placements[id], pl.pane.state.focus_reporting != 0 {
      delegate?.areaSend(id, Array((on ? "\u{1b}[I" : "\u{1b}[O").utf8), realKey: false)
    }
    refresh()
  }

  private func frame(at p: CGPoint) -> PaneFrame? { frames.first { $0.frame.contains(p) } }
  // ---- a pane fitted to another screen's size (PaneFit.swift) has its own cell and may start above its text box:
  //      whatever turns a cell into a place, or a place into a cell, asks these
  /// a pane's cell, device pixels: its own atlas's when it is fitted, else the window's
  func cellSize(of id: String) -> CGSize {
    if let a = placements[id]?.fitAtlas { return CGSize(width: a.cellW, height: a.cellH) }
    return renderer?.cellSize ?? CGSize(width: 8, height: 17)
  }
  /// how far above its text box a fitted pane's grid starts, points (0 for every other pane)
  func gridLift(of id: String) -> CGFloat { (placements[id]?.lift ?? 0) / scale }
  /// where a pane's first row starts, points, this view's coordinates
  func gridTop(of pf: PaneFrame) -> CGFloat { pf.frame.minY + Theme.paneNameBand - gridLift(of: pf.pane.id) }
  /// The cell under a point of this view, clamped into the pane's grid; and the point inside the grid in device pixels
  func cell(_ p: CGPoint, in pf: PaneFrame) -> (col: Int, row: Int, px: CGFloat, py: CGFloat) {
    guard renderer != nil else { return (0, 0, 0, 0) }
    let s = scale, cs = cellSize(of: pf.pane.id)
    let px = (p.x - pf.frame.minX - Theme.panePadLeft) * s, py = (p.y - gridTop(of: pf)) * s
    let col = max(0, min(pf.pane.cols - 1, Int(px / cs.width))), row = max(0, min(pf.pane.rows - 1, Int(py / cs.height)))
    return (col, row, px, py)
  }

  // ------------------------------------------------------------------ keys
  private func mods(_ e: NSEvent) -> Int32 {
    var m: Int32 = 0
    if e.modifierFlags.contains(.shift) { m |= DB_MOD_SHIFT }
    if e.modifierFlags.contains(.option) { m |= DB_MOD_ALT }
    if e.modifierFlags.contains(.control) { m |= DB_MOD_CTRL }
    if e.modifierFlags.contains(.command) { m |= DB_MOD_META }
    return m
  }

  override func keyDown(with event: NSEvent) {
    // 1. the window's own keys (lib/platform.js keyAction's Mac branch, the chords, the walk) come first
    if delegate?.areaWindowKey(event) == true { return }
    guard let id = delegate?.areaSelected(), let pl = placements[id] else { return }
    let pane = pl.pane, m = mods(event)
    if m & DB_MOD_META != 0 { super.keyDown(with: event); return }      // Cmd is never the terminal's: the menu bar's
    restartBlink(pane)
    // 2. a composition in progress owns every key (Return commits, Esc cancels, arrows move in the candidates)
    if hasMarkedText() { interpretKeyEvents([event]); return }
    // 3. the keys that are not text: one table for both shells
    let key = TerminalKeys.key(forKeyCode: event.keyCode)
    // (release 41: Shift+Enter by the tile's kind and its box in Settings > Providers; feat/keys-and-questions)
    let kind = key == DB_KEY_ENTER ? (delegate?.areaTile(id)?.kind ?? "") : ""
    let nl = key == DB_KEY_ENTER ? ((delegate as? DeckWindowController).map { TerminalKeys.newlineSettings($0.meta) } ?? "") : ""
    if key != DB_KEY_NONE, let bytes = TerminalKeys.bytes(key: key, mods: m, appCursor: pane.state.app_cursor_keys != 0, kind: kind, settings: nl) {
      send(id, bytes, key: true); return
    }
    // 4. Ctrl+letter: the control character itself (AppKit already computed it: Ctrl+C is "\u{03}"), ESC first with Option
    if m & DB_MOD_CTRL != 0, let chars = event.characters, !chars.isEmpty {
      // the Ctrl+C guard (app.cpp COPY_GUARD; release 41 on the Mac): ONE Ctrl+C within 3 s of this pane's last copy (Cmd+C, copy
      // on select, the deck's copy of a program's drag) is not sent, with a note; the next is the interrupt. A held key's repeats too.
      if chars == "\u{03}" && m & DB_MOD_ALT == 0 && m & DB_MOD_SHIFT == 0 {
        let guarded = pane.copiedAt > 0 && (event.isARepeat || ProcessInfo.processInfo.systemUptime - pane.copiedAt < 3)
        if !event.isARepeat { pane.copiedAt = 0 }
        if guarded {
          if !event.isARepeat { (delegate as? DeckWindowController)?.note("Ctrl+C not sent (you just copied): press it again to interrupt", seconds: 2.5) }
          TestHooks.note("ctrl+c not sent: just copied"); return
        }
      }
      var bytes = Array(chars.utf8)
      if m & DB_MOD_ALT != 0 { bytes.insert(0x1b, at: 0) }
      send(id, bytes, key: true); return
    }
    // 5. Option as Meta: ESC + the key WITHOUT Option's own character (Option+B is ESC b, not "∫")
    if optionIsMeta, m & DB_MOD_ALT != 0, let chars = event.charactersIgnoringModifiers, !chars.isEmpty {
      send(id, [0x1b] + Array(chars.utf8), key: true); return
    }
    // 6. text: through the input system, so dead keys, the press-and-hold accent menu and input methods work
    interpretKeyEvents([event])
  }
  override func keyUp(with event: NSEvent) { delegate?.areaKeyUp(event) }
  private func send(_ id: String, _ bytes: [UInt8], key: Bool) {
    guard !bytes.isEmpty else { return }
    if let pl = placements[id] {
      if pl.pane.scrollOffset != 0 { pl.pane.scrollOffset = 0 }       // typing snaps to the bottom (xterm scrollOnUserInput)
      if pl.pane.hasSelection { pl.pane.clearSelection() }
    }
    delegate?.areaSend(id, bytes, realKey: key)
    refresh()
  }

  // ---- NSTextInputClient (what makes this view a text input: IME, dead keys, marked text)
  private var marked = NSMutableAttributedString()
  private var markedSel = NSRange(location: 0, length: 0)
  func insertText(_ string: Any, replacementRange: NSRange) {
    let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
    marked = NSMutableAttributedString(); setComposition("")
    if let id = delegate?.areaSelected() { send(id, Array(text.utf8), key: true) }
  }
  func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
    let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
    marked = NSMutableAttributedString(string: text); markedSel = selectedRange
    setComposition(text)
  }
  func unmarkText() { marked = NSMutableAttributedString(); setComposition("") }
  func selectedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
  func markedRange() -> NSRange { marked.length > 0 ? NSRange(location: 0, length: marked.length) : NSRange(location: NSNotFound, length: 0) }
  func hasMarkedText() -> Bool { marked.length > 0 }
  func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
  func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
  /// Where the candidate window goes: the cursor's cell, in screen coordinates
  func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
    guard let id = delegate?.areaSelected(), let pf = frames.first(where: { $0.pane.id == id }), renderer != nil, let w = window else { return .zero }
    let s = scale, st = pf.pane.state, cs = cellSize(of: id)
    let x = pf.frame.minX + Theme.panePadLeft + CGFloat(st.cursor_x) * cs.width / s
    let y = gridTop(of: pf) + CGFloat(st.cursor_y) * cs.height / s
    let inWindow = convert(NSRect(x: x, y: y, width: cs.width / s, height: cs.height / s), to: nil)
    return w.convertToScreen(inWindow)
  }
  func characterIndex(for point: NSPoint) -> Int { NSNotFound }
  /// Keys the input system turned into commands (moveLeft:, insertNewline: …) were all answered in keyDown already;
  /// what reaches here has no terminal meaning. Not calling super keeps AppKit from beeping.
  override func doCommand(by selector: Selector) {}
  private func setComposition(_ text: String) {
    guard let id = delegate?.areaSelected(), let pf = frames.first(where: { $0.pane.id == id }), let r = renderer else { return }
    pf.pane.markedText = text
    let s = scale, st = pf.pane.state, cs = cellSize(of: id)
    let size = placements[id]?.fitAtlas?.fontSize ?? r.atlas.fontSize          // (a fitted pane composes at its own size)
    chrome.composition = text
    chrome.compositionOrigin = CGPoint(x: pf.frame.minX + Theme.panePadLeft + CGFloat(st.cursor_x) * cs.width / s, y: gridTop(of: pf) + CGFloat(st.cursor_y) * cs.height / s)
    chrome.compositionFont = NSFont(name: r.atlas.fontName, size: size) ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    chrome.cellHeight = cs.height / s
    chrome.needsDisplay = true
  }

  // ---- the Edit menu's actions (Cmd+C / Cmd+V / Cmd+A arrive here through the responder chain)
  @objc func copy(_ sender: Any?) {
    guard let id = delegate?.areaSelected(), let pl = placements[id] else { return }
    let text = pl.pane.selectedText
    if text.isEmpty { return }
    TerminalSelection.setClipboard(text)                      // M03: the test run's own pasteboard in a driven run
    pl.pane.copiedAt = ProcessInfo.processInfo.systemUptime    // release 41: the Ctrl+C guard
  }
  @objc func paste(_ sender: Any?) {
    guard let id = delegate?.areaSelected(), let pl = placements[id] else { return }
    if delegate?.areaIsLocal != true { delegate?.areaPasteRemote(id); return }     // a remote: the held paste, a picture's path or file (RemoteDesk.paste)
    if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty {
      send(id, TerminalKeys.paste(text, bracketed: pl.pane.state.bracketed_paste != 0), key: true)
    } else if delegate?.areaIsLocal == true {
      // no text on the clipboard: send the key itself (0x16) so Claude Code reads the clipboard (an image) on its own
      send(id, [0x16], key: true)
    } else {
      // a REMOTE never sends 0x16: the session would read the DECK's machine's clipboard, not this one's (windows/PARITY.md)
      delegate?.areaNote("Nothing to paste: the clipboard holds no text.")
    }
  }
  @objc override func selectAll(_ sender: Any?) {
    guard let id = delegate?.areaSelected(), let pl = placements[id] else { return }
    selection.selectAll(pl.pane)
    refresh()
  }
  // VERIFY: NSView does not declare copy(_:) / paste(_:), so these are plain @objc methods found by the responder
  // chain (no `override`); selectAll(_:) IS declared on NSResponder (hence `override`).

  // ------------------------------------------------------------------ mouse
  private func appTracksMouse(_ pane: TerminalPane, _ e: NSEvent) -> Bool {
    // LOCAL only (a remote never sends a mouse report: R8); Option forces a selection (macOptionClickForcesSelection)
    delegate?.areaIsLocal == true && pane.state.mouse_mode != 0 && !e.modifierFlags.contains(.option)
  }
  private func report(_ pf: PaneFrame, _ e: NSEvent, button: Int32, action: Int32) {
    let c = cell(convert(e.locationInWindow, from: nil), in: pf), pane = pf.pane
    var ev = DBMouseEvent(col: Int32(c.col), row: Int32(c.row), x: Int32(max(0, c.px)), y: Int32(max(0, c.py)), button: button, action: action,
                          ctrl: e.modifierFlags.contains(.control) ? 1 : 0, alt: 0, shift: e.modifierFlags.contains(.shift) ? 1 : 0)
    var out = [CChar](repeating: 0, count: 64)
    let n = db_mouse_report(pane.mouse, &ev, pane.state.mouse_mode, pane.state.mouse_encoding, Int32(pane.cols), Int32(pane.rows), &out, 64)
    if n > 0 { delegate?.areaSend(pane.id, out.prefix(Int(n)).map { UInt8(bitPattern: $0) }, realKey: false) }
  }

  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(self)
    let p = convert(event.locationInWindow, from: nil)
    guard let pf = frame(at: p) else { WalkAndFocus.emptyAreaClick(self, p); return }   // M04: a press on an empty part of the grid selects that slot
    delegate?.areaSelect(pf.pane.id)
    if p.y < pf.frame.minY + Theme.paneNameBand {            // the name band: click = redraw, double-click = zoom
      delegate?.areaPaneName(pf.pane.id, doubleClick: event.clickCount >= 2); return
    }
    let pane = pf.pane
    pane.personAt = ProcessInfo.processInfo.systemUptime                  // (0.9.2, ProgramCopy: a mouse button of its person's)
    if scrollbar.mouseDown(pf, at: p) { refresh(); return }               // M03: the scrollbar's gutter takes the press before the text does
    if appTracksMouse(pane, event) {
      let c = cell(p, in: pf); ProgramDrag.down(pane, col: c.col, row: c.row)  // release 41: the deck copies if the program does not
      report(pf, event, button: DB_BTN_LEFT, action: DB_ACT_DOWN); return
    }
    let c = cell(p, in: pf)
    selection.press(pf, count: event.clickCount, shift: event.modifierFlags.contains(.shift), cell: c)    // M03: the engine's selection
    // REMOTE: a plain left click may be the application's (sent on the release, if nothing was selected in between; windows app.cpp remoteClick)
    remoteClick = nil
    if delegate?.areaIsLocal != true, event.clickCount == 1, !event.modifierFlags.contains(.shift), renderer != nil {
      let cs = cellSize(of: pane.id)
      remoteClick = (pane.id, Double(max(0, c.px)), Double(max(0, c.py)), Double(cs.width), Double(cs.height), event.modifierFlags.contains(.control), event.modifierFlags.contains(.option))
    }
    refresh()
  }
  private var remoteClick: (id: String, px: Double, py: Double, cw: Double, ch: Double, ctrl: Bool, alt: Bool)?
  override func mouseDragged(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    guard let id = delegate?.areaSelected(), let pf = frames.first(where: { $0.pane.id == id }) else { return }
    let pane = pf.pane
    if scrollbar.mouseDragged(pf, at: p) { refresh(); return }            // M03: a held thumb follows the pointer
    if appTracksMouse(pane, event) {
      let c = cell(p, in: pf); ProgramDrag.move(pane, col: c.col, row: c.row)
      if pane.state.mouse_mode >= 1002 { report(pf, event, button: DB_BTN_LEFT, action: DB_ACT_MOVE) }; return
    }
    guard selection.isDragging(pane.id) else { return }
    selection.drag(pf, point: p, cell: cell(p, in: pf))                   // M03: past the grid's edge the 50 ms tick scrolls (SelectionController)
    refresh()
  }
  override func mouseUp(with event: NSEvent) {
    if scrollbar.mouseUp() { remoteClick = nil; return }                   // M03
    let rc = remoteClick; remoteClick = nil                               // M07: the press that may be a remote click
    selection.release(event)                                              // M03: copy on select, a click, a cut drag
    guard let id = delegate?.areaSelected(), let pf = frames.first(where: { $0.pane.id == id }) else { return }
    if appTracksMouse(pf.pane, event) {
      report(pf, event, button: DB_BTN_LEFT, action: DB_ACT_UP)
      let c = cell(convert(event.locationInWindow, from: nil), in: pf), d = delegate
      ProgramDrag.up(pf.pane, col: c.col, row: c.row, kind: d?.areaTile(id)?.kind ?? "") { [weak self] s in (self?.delegate as? DeckWindowController)?.note(s, seconds: 1.2) }
    }
    else if let rc = rc, rc.id == id, delegate?.areaIsLocal != true {
      if pf.pane.selectionActive { return }                               // a drag selected something: not a click (M03's engine says so)
      delegate?.areaRemoteClick(id, px: rc.px, py: rc.py, cellW: rc.cw, cellH: rc.ch, ctrl: rc.ctrl, alt: rc.alt)
    }
  }
  /// Right click (20-terminals.js contextmenu): copy the selection, else paste — unless the application tracks the
  /// mouse (it gets the click and pastes by itself). A REMOTE always pastes (it sends no click report).
  override func rightMouseDown(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    guard let pf = frame(at: p) else { return }
    delegate?.areaSelect(pf.pane.id)
    if p.y < pf.frame.minY + Theme.paneNameBand {
      if let menu = delegate?.areaContextMenu(for: pf.pane.id, event: event) { TestHooks.pop(menu, with: event, for: self) }
      return
    }
    let pane = pf.pane
    if pane.hasSelection { copy(nil); pane.clearSelection(); refresh(); return }
    if appTracksMouse(pane, event) { report(pf, event, button: DB_BTN_RIGHT, action: DB_ACT_DOWN); return }
    paste(nil)
  }
  override func rightMouseUp(with event: NSEvent) {
    guard let pf = frame(at: convert(event.locationInWindow, from: nil)) else { return }
    if appTracksMouse(pf.pane, event) { report(pf, event, button: DB_BTN_RIGHT, action: DB_ACT_UP) }
  }

  override func scrollWheel(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    guard let pf = frame(at: p), renderer != nil else { return }
    let pane = pf.pane, st = pane.state, cellH = cellSize(of: pf.pane.id).height / scale
    // AppKit: positive deltaY = content moves down = scrolling UP. xterm's deltaY is the opposite sign, in pixels.
    let dyPx = event.hasPreciseScrollingDeltas ? -event.scrollingDeltaY : -event.scrollingDeltaY * cellH * 3     // a wheel notch: three lines
    let lines = Int(db_mouse_wheel_lines(pane.mouse, Double(dyPx), Double(cellH), event.modifierFlags.contains(.shift) ? 1 : 0))
    if lines == 0 { return }
    let tile = delegate?.areaTile(pane.id)
    let local = delegate?.areaIsLocal == true
    let tracks = st.mouse_mode == 1000 || st.mouse_mode == 1002 || st.mouse_mode == 1003
    if tracks && (local || (tile?.mouseOn == true && tile?.sgrMouse == true && st.mouse_encoding == 1006 && tile?.asleep != true)) {
      // ONE report per wheel event, whatever the count (CoreMouseService). A remote sends exactly this and nothing
      // else synthesised (R8 narrowed for the wheel), through the codec that refuses any other shape.
      let c = cell(p, in: pf)
      var ev = DBMouseEvent(col: Int32(c.col), row: Int32(c.row), x: Int32(max(0, c.px)), y: Int32(max(0, c.py)), button: DB_BTN_WHEEL,
                            action: lines < 0 ? DB_ACT_UP : DB_ACT_DOWN, ctrl: event.modifierFlags.contains(.control) ? 1 : 0, alt: 0, shift: 0)
      var out = [CChar](repeating: 0, count: 64)
      let n = db_mouse_report(pane.mouse, &ev, st.mouse_mode, st.mouse_encoding, Int32(pane.cols), Int32(pane.rows), &out, 64)
      if n > 0 {
        let bytes = out.prefix(Int(n)).map { UInt8(bitPattern: $0) }
        if local { delegate?.areaSend(pane.id, bytes, realKey: false) } else { delegate?.areaWheelReport(pane.id, bytes) }
      }
      return
    }
    if st.alt_screen != 0 {
      // the alternate screen has no scrollback: an arrow key a notch (xterm), which IS a key and may go from a remote
      if let b = TerminalKeys.bytes(key: lines < 0 ? DB_KEY_UP : DB_KEY_DOWN, mods: 0, appCursor: st.app_cursor_keys != 0) { delegate?.areaSend(pane.id, b, realKey: true) }
      return
    }
    pane.scroll(lines: -lines)                                 // this pane's own scrollback
    refresh()
  }

  // ------------------------------------------------------------------ a tile dragged in from the sidebar (F4)
  private func dropCells(_ sender: NSDraggingInfo) -> (id: String, cells: [Int])? {
    guard let id = sender.draggingPasteboard.string(forType: kTilePasteboardType), let l = layoutModel, bounds.width > 0, bounds.height > 0 else { return nil }
    let p = convert(sender.draggingLocation, from: nil)
    let px = Double(p.x / bounds.width), py = Double(p.y / bounds.height)
    let cells = (delegate as? DeckWindowController).map { WalkAndFocus.dropZone($0, id: id, px: px, py: py) } ?? l.dropTarget(px: px, py: py, moving: id)   // M04: with no layout the shown session is one full pane
    return cells.isEmpty ? nil : (id, cells)
  }
  // ------------------------------------------------------------------ files dragged in from Finder (20-terminals.js drop)
  // Alex's, from the Mac branch: Terminal.app types the quoted path of a file dropped on it; a pane does the same, as a
  // paste. Only on a local deck: a remote's sessions run on another machine, where a path on this one means nothing.
  private func droppedFiles(_ sender: NSDraggingInfo) -> [String] {
    let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    return urls.map { $0.path }.filter { !$0.isEmpty }
  }
  private func fileDropPane(_ sender: NSDraggingInfo) -> PaneFrame? {
    guard delegate?.areaIsLocal == true, sender.draggingPasteboard.string(forType: kTilePasteboardType) == nil, !droppedFiles(sender).isEmpty else { return nil }
    return frame(at: convert(sender.draggingLocation, from: nil))
  }
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
  /// REMOTE: files dropped on a pane: the paths mean nothing on the deck's machine, so the drop is taken to say so (windows app.cpp onDropFiles)
  private func remoteFileDrop(_ sender: NSDraggingInfo) -> PaneFrame? {
    guard delegate?.areaIsLocal != true, sender.draggingPasteboard.string(forType: kTilePasteboardType) == nil, !droppedFiles(sender).isEmpty else { return nil }
    return frame(at: convert(sender.draggingLocation, from: nil))
  }
  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    if remoteFileDrop(sender) != nil { return .copy }
    if let pf = fileDropPane(sender) { chrome.dropPreview = pf.frame; chrome.needsDisplay = true; return .copy }   // outline the pane
    if WalkAndFocus.dropRefusedWhileZoomed(self) { chrome.dropPreview = nil; chrome.needsDisplay = true; return [] }   // M04: no drop while zoomed, and the note says why
    guard let d = dropCells(sender), let r = layoutModel?.rect(ofCells: d.cells) else { chrome.dropPreview = nil; chrome.needsDisplay = true; return [] }
    chrome.dropPreview = CGRect(x: r.minX * bounds.width, y: r.minY * bounds.height, width: r.width * bounds.width, height: r.height * bounds.height)
    chrome.needsDisplay = true
    WalkAndFocus.dropPreview(self, cells: d.cells, id: d.id)   // M04: the zone label, the growing label, the leaving mark
    return .move
  }
  override func draggingExited(_ sender: NSDraggingInfo?) { chrome.dropPreview = nil; chrome.needsDisplay = true; WalkAndFocus.dropPreviewEnd(self) }   // M04
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    chrome.dropPreview = nil; chrome.needsDisplay = true; WalkAndFocus.dropPreviewEnd(self)   // M04
    if remoteFileDrop(sender) != nil { delegate?.areaNote("A dropped file is on this Mac, not the deck's: nothing was typed."); return true }
    if let pf = fileDropPane(sender), let pl = placements[pf.pane.id] {
      let text = droppedFiles(sender).map { TerminalKeys.quotePath($0) }.joined(separator: " ") + " "   // a trailing space: the next drop or key does not run into it
      delegate?.areaSelect(pf.pane.id)
      window?.makeFirstResponder(self)
      send(pf.pane.id, TerminalKeys.paste(text, bracketed: pl.pane.state.bracketed_paste != 0), key: true)
      return true
    }
    guard let d = dropCells(sender) else { return false }
    delegate?.areaDrop(tileId: d.id, cells: d.cells)
    return true
  }
  // (NSView itself adopts NSDraggingDestination, so these four are overrides and the class names no conformance.)

  func setNote(_ text: String?) { chrome.note = text; chrome.needsDisplay = true }
  func setLeaving(_ ids: Set<String>) { chrome.leaving = ids; chrome.needsDisplay = true }
}

/// The panes' chrome, drawn by AppKit over the Metal layer: the name band (abbreviation — green while busy —, the
/// title, the selected pane's border, the attention frame), the drop preview, a note, an input method's composition.
/// Numbers from renderer/style.css (.term, .pane-name). It never takes the mouse (hitTest is nil).
final class PaneChromeView: NSView {
  var frames: [PaneFrame] = []
  var selected: String?
  var dropPreview: CGRect?
  var note: String?
  var leaving: Set<String> = []
  // M06: the pane names' hover and tooltips (PaneNameFace in TileFacePieces.swift)
  var hoverName: String?
  var nameRects: [String: CGRect] = [:]
  private let nameTips = PaneNameTips()
  private var nameTracking: NSTrackingArea?
  var composition = "", compositionOrigin = CGPoint.zero, compositionFont = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular), cellHeight: CGFloat = 17
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  // M06: it still hears the pointer move (a tracking area does not need a hit), for the name's hover plate and its tooltip
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let t = nameTracking { removeTrackingArea(t) }
    let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)   // VERIFY: the owner gets mouseMoved although hitTest is nil
    addTrackingArea(t); nameTracking = t
  }
  override func mouseMoved(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    let h = nameRects.first { $0.value.contains(p) }?.key
    if h != hoverName { hoverName = h; needsDisplay = true }
  }
  override func mouseExited(with event: NSEvent) { if hoverName != nil { hoverName = nil; needsDisplay = true } }

  override func draw(_ dirtyRect: NSRect) {
    var newRects: [String: CGRect] = [:]
    for pf in frames {
      let f = pf.frame
      // cell lines between panes, and the selected pane's border (25-layout.js applyLayout)
      (pf.pane.id == selected && frames.count > 1 ? Theme.tileActiveBorder : Theme.tileBorder).setStroke()
      let border = NSBezierPath(rect: f.insetBy(dx: 0.5, dy: 0.5)); border.lineWidth = 1; border.stroke()
      if pf.attention { PaneNameFace.attentionColor(for: self).setStroke(); let a = NSBezierPath(rect: f.insetBy(dx: 1, dy: 1)); a.lineWidth = 2; a.stroke() }   // M06: pulses while animations are on
      if leaving.contains(pf.pane.id) {                      // the walk's leaving mark: a dashed amber frame
        Theme.attention.setStroke(); let d = NSBezierPath(rect: f.insetBy(dx: 2, dy: 2)); d.lineWidth = 2; d.setLineDash([6, 4], count: 2, phase: 0); d.stroke()
      }
      // the name band: the abbreviation (provider colour; green while busy), the cloud mark, the title, the ask mark, the hover plate (M06: PaneNameFace)
      newRects[pf.pane.id] = PaneNameFace.draw(pf, f, in: self)
      Scrollbar.draw(pf)                                      // M03: down the pane's right edge, the thumb where the view is
    }
    if newRects != nameRects {                                // the tooltip rectangles follow the labels
      nameRects = newRects; removeAllToolTips(); nameTips.chrome = self
      for r in newRects.values { _ = addToolTip(r, owner: nameTips, userData: nil) }
    }
    if let d = dropPreview {                                  // F4: the preview frame, the rest shaded
      NSColor.black.withAlphaComponent(0.35).setFill(); bounds.fill(using: .sourceOver)
      Theme.fg.withAlphaComponent(0.12).setFill(); d.fill(using: .sourceOver)
      Theme.fg.setStroke(); let p = NSBezierPath(rect: d.insetBy(dx: 1, dy: 1)); p.lineWidth = 2; p.stroke()
    }
    if !composition.isEmpty {                                 // marked text: on the cursor, underlined
      let a = NSAttributedString(string: composition, attributes: [.font: compositionFont, .foregroundColor: Theme.fg, .backgroundColor: Theme.box, .underlineStyle: NSUnderlineStyle.single.rawValue])
      a.draw(at: compositionOrigin)
    }
    if let n = note, !n.isEmpty {                             // a pane note ("Nothing to paste…", "The phone is driving")
      let a = NSAttributedString(string: n, attributes: [.font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: Theme.fg])
      let s = a.size(), box = CGRect(x: (bounds.width - s.width) / 2 - 10, y: 14, width: s.width + 20, height: s.height + 12)
      Theme.box.setFill(); box.fill(); Theme.btnBorder.setStroke(); NSBezierPath(rect: box.insetBy(dx: 0.5, dy: 0.5)).stroke()
      a.draw(at: CGPoint(x: box.minX + 10, y: box.minY + 6))
    }
  }
}

// ---------------------------------------------------------------------------------------------- the test driver's zones
// Windows kinds: pane (the terminal body), pane-name (the name band; a click redraws, a double click zooms).
extension TerminalAreaView: TestZoneProviding {
  func testZones() -> [TestZone] {
    var out: [TestZone] = []
    for pf in frames {
      let f = pf.frame
      out.append(TestZone("pane-name", pf.pane.id, label: pf.title, frame: testFrame(CGRect(x: f.minX, y: f.minY, width: f.width, height: Theme.paneNameBand))))
      out.append(TestZone("pane", pf.pane.id, label: pf.title, frame: testFrame(CGRect(x: f.minX, y: f.minY + Theme.paneNameBand, width: f.width, height: max(0, f.height - Theme.paneNameBand)))))
    }
    out += CloudPanes.zones(self)                           // M17: cloud-pane, cloud-hint, cloud-link, acct-menu
    out += scrollbar.zones(frames, in: self)                // M03: kind `scrollbar`, id = the tile
    return out
  }
  /// (driver, `dump fit`) each pane on screen: whether it is fitted to another screen's size, at which font size, where
  func testFitLines() -> [String] {
    guard let r = renderer else { return ["fit: no renderer"] }
    let s = scale
    var out = ["fit on=\(PaneFit.on ? 1 : 0) base=\(fontSize) cell=\(r.atlas.cellW)x\(r.atlas.cellH) scale=\(s) drawCalls=\(r.testDrawCalls) live=\(TerminalRenderer.liveAtlases)"]
    for pf in frames {
      let id = pf.pane.id, pl = placements[id], cs = cellSize(of: id)
      let boxW = (pf.frame.width - Theme.panePadLeft - Theme.panePadRight - Scrollbar.gutter) * s, boxH = (pf.frame.height - Theme.paneNameBand - Theme.panePadBottom) * s
      let rowsFit = CGFloat(pf.pane.rows) * cs.height <= boxH, colsFit = CGFloat(pf.pane.cols) * cs.width <= boxW
      refresh()
      let drawn = r.testCell(paneId: id, row: 0, col: 0)
      let drawnOk = drawn.map { Int($0.w) == Int(cs.width) && Int($0.h) == Int(cs.height) } ?? false
      out.append("fit pane \(id) kind=\(pf.fit) grid=\(pf.pane.cols)x\(pf.pane.rows) font=\(pl?.fitAtlas?.fontSize ?? fontSize) own=\(pl?.fitAtlas != nil ? 1 : 0) cell=\(Int(cs.width))x\(Int(cs.height)) box=\(Int(boxW))x\(Int(boxH)) rowsFit=\(rowsFit) colsFit=\(colsFit) lift=\(Int(pl?.lift ?? 0)) clip=\(pl?.clip != nil ? 1 : 0) drawnAtItsCell=\(drawnOk)")
    }
    return out
  }
  /// M03 (driver): the content-view point at the middle of a cell of the selected pane (rows and columns from 0), nil if it is not on screen
  func testCellPoint(row: Int, col: Int) -> CGPoint? {
    guard let id = delegate?.areaSelected(), let pf = frames.first(where: { $0.pane.id == id }), renderer != nil else { return nil }
    let s = scale, cs = cellSize(of: id)
    let p = CGPoint(x: pf.frame.minX + Theme.panePadLeft + (CGFloat(col) + 0.5) * cs.width / s, y: gridTop(of: pf) + (CGFloat(row) + 0.5) * cs.height / s)
    let t = testFrame(CGRect(origin: p, size: .zero))
    return t.origin
  }
  /// M03 (driver): a wheel of `lines` over the selected pane, positive = back into the scrollback (no NSEvent: a hand-made scroll event has no location)
  func testWheel(lines: Int) -> Bool {
    guard let id = delegate?.areaSelected(), let pf = frames.first(where: { $0.pane.id == id }) else { return false }
    pf.pane.scroll(lines: lines); refresh(); return true
  }
  func noteCopied() { selection.note("Copied", seconds: 0.9) }
}
