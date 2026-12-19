// mac/Sources/ClaudeDeck/ProgramDrag.swift — release 41 (feat/agent-links row 2.4, 2026-12-17: in a Gemini tile some text he
// selects is not copied when he lets go): "Copy a selection even when the program does not", as windows/src/app.cpp
// ProgramDrag. WHO OWNS THE MOUSE is the program's modes (tracking 1000 / 1002 / 1003; Option = the deck's own selection): it
// gets the press, the drag and the release, and copies, or not, by itself. When it does not, the deck copies the dragged range
// from its own grid: only for a left drag over two or more cells, only when the pasteboard did not change within 400 ms of the
// release (NSPasteboard.changeCount before the press) and the pane wrote no OSC 52 meanwhile, only when the dragged rows still
// hold the text they held at the press (looked at when the button is let go: what the session prints after that changes nothing).
// Never for a click, never a key. LOCAL only (a remote sends no mouse report: R8).
// Per kind of AI, this Mac's own (UserDefaults copyWhenProgramDoesNot { claude, agy, codex, grok }): unset = on for Gemini, Codex
// and Grok, off for Claude (Claude Code copies by itself); Settings > Tiles and the palette. After the drag the next Ctrl+C with
// nothing selected is held back once (TerminalAreaView: the guard of every deck copy).
import AppKit
import DeckCoreBridge

enum ProgramDrag {
  static let checkSeconds = 0.4
  // (2026-12-19, as windows/src/app.cpp: the text is taken AT THE RELEASE - the rows must be what they were at the press -
  // so a session that prints in the 400 ms after it keeps its copy; until then the grid was read at the check.)
  struct State { var pane = ""; var c0 = 0, r0 = 0, c1 = 0, r1 = 0; var clip = 0, osc52 = 0; var rows: [Int: String] = [:]; var down = false; var changed = false; var text = "" }
  private static var d: State?
  private static var fakeChange = 0                                           // a driven run: `m23clip` = another program's copy

  // ------------------------------------------------------------------ the setting
  static let kinds = ["claude", "agy", "codex", "grok"]
  static func on(_ kind: String) -> Bool {
    guard kinds.contains(kind) else { return false }
    if let o = UserDefaults.standard.dictionary(forKey: "copyWhenProgramDoesNot"), let v = o[kind] as? Bool { return v }
    return kind != "claude"
  }
  static func set(_ kind: String, _ v: Bool) {
    var o = UserDefaults.standard.dictionary(forKey: "copyWhenProgramDoesNot") ?? [:]
    o[kind] = v; UserDefaults.standard.set(o, forKey: "copyWhenProgramDoesNot")
  }
  static func name(_ kind: String) -> String { kind == "agy" ? "Gemini" : kind == "codex" ? "Codex" : kind == "grok" ? "Grok" : "Claude" }

  // ------------------------------------------------------------------ the drag
  /// the pasteboard's change count (a driven run's own count: its private pasteboard plus `m23clip`)
  static var changeCount: Int { TerminalSelection.pasteboard.changeCount + fakeChange }
  static func countOSC52(_ p: UnsafePointer<CChar>, _ n: Int) -> Int {
    guard n >= 5 else { return 0 }
    var k = 0, i = 0
    while i + 4 < n { if p[i] == 0x1b && p[i + 1] == 0x5d && p[i + 2] == 0x35 && p[i + 3] == 0x32 && p[i + 4] == 0x3b { k += 1; i += 5 } else { i += 1 } }   // ESC ] 5 2 ;
    return k
  }
  private static func rowText(_ pane: TerminalPane, _ abs: Int) -> String {
    var n = 0
    guard let p = db_term_text(pane.term, 0, Int32(abs), Int32(max(0, pane.cols - 1)), Int32(abs), &n), n > 0 else { return "" }
    return String(decoding: UnsafeRawBufferPointer(start: p, count: n), as: UTF8.self)
  }
  static func down(_ pane: TerminalPane, col: Int, row: Int) {
    var s = State(); s.pane = pane.id; s.c0 = col; s.r0 = pane.topLine + row; s.c1 = s.c0; s.r1 = s.r0
    s.clip = changeCount; s.osc52 = pane.osc52; s.down = true
    for i in 0..<pane.rows { s.rows[pane.topLine + i] = rowText(pane, pane.topLine + i) }
    d = s
  }
  static func move(_ pane: TerminalPane, col: Int, row: Int) { if d?.down == true && d?.pane == pane.id { d?.c1 = col; d?.r1 = pane.topLine + row } }
  /// the release: a drag (not a click) is looked at after 400 ms; the next Ctrl+C is held back once either way
  static func up(_ pane: TerminalPane, col: Int, row: Int, kind: String, note: @escaping (String) -> Void) {
    guard var s = d, s.down, s.pane == pane.id else { return }
    s.down = false; s.c1 = col; s.r1 = pane.topLine + row; d = s
    if s.c1 == s.c0 && s.r1 == s.r0 { d = nil; return }                       // a click (or a double click): never a copy
    pane.copiedAt = ProcessInfo.processInfo.systemUptime                       // the program may have copied: the guard
    // what was dragged over, read now: the rows as they stood at the press, or nothing (a scroll or a redraw under the drag)
    let forward = s.r0 < s.r1 || (s.r0 == s.r1 && s.c0 <= s.c1)
    let (x0, y0, x1, y1) = forward ? (s.c0, s.r0, s.c1, s.r1) : (s.c1, s.r1, s.c0, s.r0)
    for line in y0...y1 where s.rows[line] == nil || s.rows[line] != rowText(pane, line) { s.changed = true; break }
    if !s.changed {
      var n = 0
      if let p = db_term_text(pane.term, Int32(x0), Int32(y0), Int32(x1), Int32(y1), &n), n > 0 { s.text = String(decoding: UnsafeRawBufferPointer(start: p, count: n), as: UTF8.self) }
    }
    s.rows = [:]; d = s
    DispatchQueue.main.asyncAfter(deadline: .now() + checkSeconds) { [weak pane] in
      guard let pane = pane, let s = d, !s.down, s.pane == pane.id else { return }
      d = nil
      let line = check(pane, s, kind: kind)
      if TestHooks.active { TestHooks.note("program drag: " + line) }
      if line.hasPrefix("copied by the deck") { note("Copied (the program did not)") }
    }
  }
  /// what became of the drag, in the Windows log's words
  private static func check(_ pane: TerminalPane, _ s: State, kind: String) -> String {
    if !on(kind) { return "not copied by the deck (off for this kind)" }
    if changeCount != s.clip { return "the clipboard changed: the program copied it" }
    if pane.osc52 != s.osc52 { return "the program sent its copy (OSC 52): left to it" }
    if s.changed { return "the screen changed under the drag: nothing copied" }
    let text = s.text                                                          // (as it stood at the release)
    if text.isEmpty { return "nothing in the range" }
    TerminalSelection.setClipboard(text); pane.copiedAt = ProcessInfo.processInfo.systemUptime
    return "copied by the deck: \(text.count) chars"
  }

  // ------------------------------------------------------------------ the driver
  static func register() {
    TestSteps.step { cmd, rest, args, win in
      switch cmd {
      case "m23clip": fakeChange += 1; return true                            // another program copied (the pasteboard moved)
      case "m23copyset":                                                      // m23copyset <kind> on|off: Settings' box, this Mac's
        guard args.count == 2 else { return false }
        set(args[0], args[1] == "on"); return true
      default: return nil
      }
    }
    TestSteps.dump { what, _ in
      guard what == "m23" else { return nil }
      return ["m23 copy " + kinds.map { "\($0)=\(on($0) ? 1 : 0)" }.joined(separator: " ")]
    }
  }
}
