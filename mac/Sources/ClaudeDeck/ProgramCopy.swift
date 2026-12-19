// mac/Sources/ClaudeDeck/ProgramCopy.swift — 0.9.2 (2026-12-18: "it says #### chars copied but I can't paste it").
// A PROGRAM'S OWN COPY, put on the pasteboard by the deck: windows/src/app.cpp programCopy, 20-terminals.js programCopy.
// A program can copy by SENDING the text to its terminal: OSC 52 "52 ; c ; <base64>", which the core reads (core/vt
// takeClipboardWrites, db_term_take_clipboard). That is how a session on another computer copies at all: it has no
// pasteboard of this Mac's (Claude Code "falls back to OSC 52" over SSH, its docs say; a LOCAL session runs pbcopy and
// sends none). The deck puts such a write on the pasteboard right then; until 0.9.1 it ignored them.
// Only shortly after its person pressed a key or a mouse button in that pane (`seconds`: output
// nobody asked for never reaches the pasteboard), never from a replay of old output, never a READ ("?": the core answers
// none). This Mac's own switch: `defaults write <bundle id> programCopy -bool false` = left to the program, as before.
// UNRUN: written on Windows; mac/tools/ci-runs/m22-anyai.sh (49) drives it.
import AppKit

enum ProgramCopy {
  static let seconds: TimeInterval = 15
  static var on: Bool { (UserDefaults.standard.object(forKey: "programCopy") as? Bool) ?? true }

  /// why a program's copy is not taken, in the Windows log's words ("" = it is)
  static func refusal(replay: Bool, on: Bool, personAt: TimeInterval, now: TimeInterval) -> String {
    if replay { return "in a replay of old output: not copied" }
    if !on { return "off (programCopy): left to the program" }
    if personAt == 0 || now - personAt > seconds { return "nobody pressed a key or a button in this pane just before: not copied" }
    return ""
  }

  /// after a pane was fed: its program's copies, each to the pasteboard or refused
  static func took(_ c: DeckWindowController, _ pane: TerminalPane, replay: Bool) {
    for text in pane.takeProgramCopies() {
      let why = refusal(replay: replay, on: on, personAt: pane.personAt, now: ProcessInfo.processInfo.systemUptime)
      if !why.isEmpty { if TestHooks.active { TestHooks.note("program copy: " + why) }; continue }
      if text.isEmpty { continue }
      TerminalSelection.setClipboard(text)
      c.note("Copied", seconds: 0.9)
      if TestHooks.active { TestHooks.note("program copy: copied \(text.count) chars") }
    }
  }
}
