// mac/Sources/ClaudeDeck/TerminalPane.swift — one terminal of one window: the core's VT screen (core/vt through the
// bridge) plus what only a VIEW of it has — where it is scrolled to, what is selected, which rows changed since the
// renderer last copied them, its mouse-report state. No drawing here (TerminalRenderer) and no AppKit.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
// Windows counterpart: `struct TermView` in windows/src/termview.hpp (the model half) + `struct Selection`.
// JS mirrored: renderer/js/20-terminals.js (createTerm, the xterm.js instance) and xterm's SelectionService.
import Foundation
import DeckCoreBridge

final class TerminalPane {
  let id: String
  let term: OpaquePointer                       // DBTerm*
  let mouse: OpaquePointer                      // DBMouse*
  private(set) var state = DBTermState()
  /// lines scrolled up from the bottom (0 = following the output). Only the normal screen has scrollback.
  var scrollOffset = 0 { didSet { if scrollOffset != oldValue { markAllDirty() } } }
  // the selection is the ENGINE's (core/vt/selection.hpp, db_term_selection_*; audit package M03): this view only paints it
  private(set) var selectionActive = false, selectionEmpty = true
  /// OSC 52 sequences the program has written (a copy of its own; ProgramDrag.swift), and when the deck last copied from this
  /// pane (the Ctrl+C guard: the next Ctrl+C with nothing selected within 3 s is not sent; app.cpp copiedAt)
  var osc52 = 0
  var copiedAt: TimeInterval = 0
  /// 0.9.2 (ProgramCopy.swift): when its person last pressed a key or a mouse button in this pane (systemUptime; 0 = never),
  /// and the program's own copies (OSC 52 writes, decoded) that `feed` read and nobody has taken yet
  var personAt: TimeInterval = 0
  private var programCopies: [String] = []
  func takeProgramCopies() -> [String] { let c = programCopies; programCopies = []; return c }
  var hasSelection: Bool { selectionActive && !selectionEmpty }
  /// DEC 2026: since when the application has held the picture (0 = not held); `isHeld` = it is held now (1 s at most)
  private(set) var syncSince: TimeInterval = 0
  static let syncTimeout: TimeInterval = 1            // xterm 6 SYNCHRONIZED_OUTPUT_TIMEOUT_MS
  var onHoldExpired: (() -> Void)?                    // the area draws once the second is up, whatever the application did
  var isHeld: Bool { state.synchronized_output != 0 && syncSince != 0 && ProcessInfo.processInfo.systemUptime - syncSince < TerminalPane.syncTimeout }
  /// viewport rows the renderer must copy again (inclusive); nil = none
  private(set) var dirty: ClosedRange<Int>?
  var markedText = ""                           // an input method's composition, drawn at the cursor
  var exitLine: String?                         // "[process exited with code n]" (20-terminals.js deck.onExit)
  /// when a real key here last fired `userInput`. Every 5 s, not once (20-terminals.js term.onKey): the sleep rules
  /// read it, and a one-shot let a session with a half-typed prompt look idle and be slept, text and all.
  var inputNotedAt: TimeInterval = 0
  var cursorOn = true                           // the 600 ms blink's phase
  var title = ""                                // the OSC title (becomes the tile's title on a local deck)
  var bell = false

  init(id: String, cols: Int, rows: Int) {
    self.id = id
    term = db_term_create(Int32(max(2, cols)), Int32(max(1, rows)), Theme.scrollback)
    mouse = db_mouse_create()
    // the host colours xterm answers OSC 4 / 10 / 11 / 12 queries with (20-terminals.js THEME)
    for i in 0..<16 { db_term_set_theme_color(term, Int32(i), Theme.ansi[i]) }
    db_term_set_theme_color(term, 256, Theme.termForeground); db_term_set_theme_color(term, 257, Theme.termBackground); db_term_set_theme_color(term, 258, Theme.termCursor)
    refresh()
    markAllDirty()
  }
  deinit { db_term_destroy(term); db_mouse_destroy(mouse) }

  var cols: Int { Int(state.cols) }
  var rows: Int { Int(state.rows) }
  var scrollback: Int { Int(state.scrollback) }
  /// the absolute line shown on viewport row 0
  var topLine: Int { scrollback - scrollOffset }

  private func refresh() { db_term_state(term, &state); syncBookkeeping() }
  /// app.cpp feedPane: the pane's picture is held while the application is mid-frame (DEC 2026), one second at most
  private func syncBookkeeping() {
    if state.synchronized_output != 0 {
      if syncSince == 0 {
        syncSince = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.asyncAfter(deadline: .now() + TerminalPane.syncTimeout + 0.02) { [weak self] in self?.onHoldExpired?() }
      }
    } else { syncSince = 0 }
  }
  func markAllDirty() { dirty = 0...max(0, rows - 1) }
  func markDirty(_ r: ClosedRange<Int>) { dirty = dirty.map { min($0.lowerBound, r.lowerBound)...max($0.upperBound, r.upperBound) } ?? r }
  func takeDirty() -> ClosedRange<Int>? { let d = dirty; dirty = nil; return d }

  /// Pty bytes (a `data` frame). Returns the bytes the terminal answers with (DSR, DA …): LOCAL mode writes them
  /// back as input; a REMOTE drops them (R8: a remote sends real keystrokes only).
  func feed(_ bytes: UnsafePointer<CChar>, count: Int) -> [UInt8] {
    let before = scrollback
    osc52 += ProgramDrag.countOSC52(bytes, count)                            // (release 41: a copy of the program's own)
    db_term_feed(term, bytes, count)
    while true {                                                             // (0.9.2: the program's own copies, for ProgramCopy)
      var cn = 0
      guard let cp = db_term_take_clipboard(term, &cn), cn > 0 else { break }
      programCopies.append(String(decoding: UnsafeRawBufferPointer(start: cp, count: cn), as: UTF8.self))
      if programCopies.count > 16 { programCopies.removeFirst() }           // a pane nobody takes them from keeps the newest
    }
    if db_term_selection_take_changed(term) != 0 { selectionChanged() }     // the engine moved it with its text, or dropped it
    refresh()
    var a: Int32 = 0, b: Int32 = 0
    if db_term_take_damage(term, &a, &b) != 0 {
      if scrollOffset > 0 {
        // scrolled up: keep showing the same lines while output arrives below (xterm keeps the viewport where it is)
        let grew = scrollback - before
        if grew > 0 { scrollOffset = min(scrollback, scrollOffset + grew) }
        markAllDirty()
      } else { markDirty(Int(a)...Int(b)) }
    }
    if db_term_take_bell(term) != 0 { bell = true }
    title = String(cString: db_term_title(term))
    var n = 0
    guard let r = db_term_take_replies(term, &n), n > 0 else { return [] }
    return Array(UnsafeRawBufferPointer(start: r, count: n))
  }
  func resize(cols: Int, rows: Int) {
    if cols == self.cols && rows == self.rows { return }
    db_term_resize(term, Int32(max(2, cols)), Int32(max(1, rows)))
    refresh()
    scrollOffset = min(scrollOffset, scrollback)
    var a: Int32 = 0, b: Int32 = 0; _ = db_term_take_damage(term, &a, &b)
    selectionChanged()                                  // db_term_resize drops a selection beyond the lines
    markAllDirty()
  }
  /// `reset` frame (a wake, a refresh, a move) and a redraw's local reset
  func reset() {
    db_term_reset(term); db_mouse_reset(mouse); refresh()
    scrollOffset = 0; exitLine = nil; selectionChanged()
    markAllDirty()
  }
  func scroll(lines: Int) { scrollOffset = max(0, min(scrollback, scrollOffset + lines)) }

  /// One viewport row's cells, as the renderer copies them. `buffer` must hold `cols` cells.
  func readRow(_ row: Int, into buffer: UnsafeMutablePointer<DBCell>) -> Int {
    Int(db_term_read_line(term, Int32(topLine + row), buffer, Int32(cols), nil))
  }
  func cluster(row: Int, col: Int) -> [UInt32] {
    var out = [UInt32](repeating: 0, count: 16)
    let n = db_term_cell_cluster(term, Int32(topLine + row), Int32(col), &out, 16)
    return Array(out.prefix(Int(n)))
  }
  /// the engine's copy text: the tidy copy (UTF-8, LF), the kept rows of a drag that reached past the screen
  var selectedText: String {
    var n = 0
    guard let t = db_term_selection_text(term, &n), n > 0 else { return "" }
    return String(decoding: UnsafeRawBufferPointer(start: t, count: n), as: UTF8.self)
  }
  /// call after anything that may have changed the selection: re-read its state, repaint every row
  func selectionChanged() {
    var i = DBSelection()                              // VERIFY: the imported C struct's zero initialiser `DBSelection()` (as `DBTermState()` above)
    db_term_selection_info(term, &i)
    selectionActive = i.active != 0; selectionEmpty = i.empty != 0
    markAllDirty()
  }
  func clearSelection() { db_term_selection_clear(term); selectionChanged() }
  /// the selected cells [x0, x1) of one line (db_term_read_line's numbering), for painting
  func selectionRun(absLine: Int) -> (x0: Int, x1: Int)? {
    guard selectionActive else { return nil }
    var r = DBSelRow()
    return db_term_selection_rows(term, Int32(absLine), Int32(absLine), &r, 1) > 0 ? (Int(r.x0), Int(r.x1)) : nil
  }
}

// ---------------------------------------------------------------------------------------------- keys
/// A key press -> the bytes xterm.js would send, through the ONE table both native shells use
/// (DeckCoreBridge db_key_bytes; windows/src/keys.hpp is the same table keyed by VK_ codes).
enum TerminalKeys {
  /// macOS virtual key codes (Carbon's kVK_* — hardware positions, stable since the first Macs)
  static func key(forKeyCode code: UInt16) -> Int32 {
    switch code {
    case 126: return Int32(DB_KEY_UP)
    case 125: return Int32(DB_KEY_DOWN)
    case 124: return Int32(DB_KEY_RIGHT)
    case 123: return Int32(DB_KEY_LEFT)
    case 115: return Int32(DB_KEY_HOME)
    case 119: return Int32(DB_KEY_END)
    case 114: return Int32(DB_KEY_INSERT)       // the Help key's position on an extended keyboard
    case 117: return Int32(DB_KEY_DELETE)       // forward delete
    case 116: return Int32(DB_KEY_PAGE_UP)
    case 121: return Int32(DB_KEY_PAGE_DOWN)
    case 122: return Int32(DB_KEY_F1)
    case 120: return Int32(DB_KEY_F2)
    case 99: return Int32(DB_KEY_F3)
    case 118: return Int32(DB_KEY_F4)
    case 96: return Int32(DB_KEY_F5)
    case 97: return Int32(DB_KEY_F6)
    case 98: return Int32(DB_KEY_F7)
    case 100: return Int32(DB_KEY_F8)
    case 101: return Int32(DB_KEY_F9)
    case 109: return Int32(DB_KEY_F10)
    case 103: return Int32(DB_KEY_F11)
    case 111: return Int32(DB_KEY_F12)
    case 36, 76: return Int32(DB_KEY_ENTER)     // Return, keypad Enter
    case 51: return Int32(DB_KEY_BACKSPACE)     // the key labelled "delete"
    case 48: return Int32(DB_KEY_TAB)
    case 53: return Int32(DB_KEY_ESCAPE)
    case 49: return Int32(DB_KEY_SPACE)
    default: return Int32(DB_KEY_NONE)
    }
  }
  /// nil = the table does not answer this key (let the text system type it)
  static func bytes(key: Int32, mods: Int32, appCursor: Bool) -> [UInt8]? {
    var out = [CChar](repeating: 0, count: 16)
    let n = db_key_bytes(key, mods, appCursor ? 1 : 0, &out, 16)
    return n < 0 ? nil : out.prefix(Int(n)).map { UInt8(bitPattern: $0) }
  }
  /// ...for a key into a tile of `kind` (release 41): Shift+Enter as that kind's box in Settings says (core/input/newline.hpp)
  static func bytes(key: Int32, mods: Int32, appCursor: Bool, kind: String, settings: String) -> [UInt8]? {
    var out = [CChar](repeating: 0, count: 16)
    let n = db_tile_key_bytes(key, mods, appCursor ? 1 : 0, kind, settings, &out, 16)
    return n < 0 ? nil : out.prefix(Int(n)).map { UInt8(bitPattern: $0) }
  }
  /// the settings part a tile's keys read: `{"newlineKeys": ...}` of the meta's settings
  static func newlineSettings(_ meta: DeckMeta) -> String { JSON.text(["newlineKeys": meta.settings["newlineKeys"] ?? NSNull()]) }
  /// a file dropped on a pane: its path quoted for the shell (20-terminals.js quotePath, POSIX)
  static func quotePath(_ path: String) -> String { String(cString: db_quote_path(path, 0)) }
  /// xterm's paste: line ends to CR, bracketed when the application asked
  static func paste(_ text: String, bracketed: Bool) -> [UInt8] {
    var t = text; var n = 0
    return t.withUTF8 { buf -> [UInt8] in
      buf.withMemoryRebound(to: CChar.self) { c in
        guard let p = db_paste_bytes(c.baseAddress, c.count, bracketed ? 1 : 0, &n), n > 0 else { return [] }
        return Array(UnsafeRawBufferPointer(start: p, count: n))
      }
    }
  }
}
