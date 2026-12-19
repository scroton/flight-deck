// mac/Sources/ClaudeDeck/OneDeck.swift — ONE DECK AT A TIME, and the layout the two decks share, on a Mac.
//
// The rule is the core's (core/deck/onedeck.hpp; lib/onedeck.js is its specification) and the Windows shell has had it
// since 2026-11-24 (windows/src/app.cpp oneDeckOptions, the blocked strip, the question at start):
//   * a deck does not start while the OTHER deck (here: the Electron deck) runs with live sessions. It resumes no
//     session and writes nothing: two decks resuming the same sessions is how one conversation gets two writers;
//   * a deck that may start writes a marker in the shared folder (active.json, a heartbeat every 30 s) and keeps the
//     shared layout (shared-layout.json: tiles, the windows' layouts, groups, held prompts, triggers) level with its
//     own, so whichever deck starts next has the other's last arrangement;
//   * at start, a shared layout newer than this deck's is taken in (this deck's files are backed up first); when both
//     changed since they last agreed, the person is asked which one this deck starts with (the other is backed up).
// What the Mac shell adds is small: the options (which folder, who this deck is), the look BEFORE a deck is made
// (DeckHost.oneDeck -> the bridge's db_onedeck_*), and two dialogs.
//
// BEHIND A SETTING of this Mac (Settings > Layout, UserDefaults `oneDeckAtATime`), off unless ticked: 2026-12-19,
// the Mac features still missing each go behind a setting. Off = as before: no marker, no shared layout, no guard.
// The shared folder is ~/Library/Application Support/<the edition's shared folder> for the deck on its own folder (where
// the Electron deck on a Mac keeps it: app.getPath('appData')); a --state-dir deck (every test) keeps it under its own
// folder unless CLAUDE_DECK_SHARED_DIR names one, and only such a deck reads CLAUDE_DECK_OTHER_EXE / _OTHER_STATE.
//
// Known limits (mac/PARITY.md): the other deck is recognised by its marker, or as a process named `electron` whose
// path holds `claude-deck` (the core's rule, written for the Windows install); a second launch while the dialog is up
// does not look again by itself (the dialog has a button for it). Not seen on a real Mac.
// Proven by mac/tools/ci-runs/mone-onedeck.sh and mac/Tests/bridge_test.cpp ("onedeck: ...").

import AppKit
import DeckCoreBridge
import DeckMacSeams

enum OneDeck {
  static let key = "oneDeckAtATime"
  static let text = "One deck at a time: do not start while the Electron deck runs with sessions, and share one layout with it"
  static let tip = "On: this deck does not start while the Electron deck is running with live sessions (two decks resuming the same sessions would both write to them), and the two decks keep one shared layout, so each starts with the other's last arrangement. It takes effect the next time this deck starts. Off: this deck starts whatever else runs, and keeps its layout to itself. A setting of this Mac only."
  static var on: Bool { UserDefaults.standard.bool(forKey: key) }

  /// DeckOptions::oneDeck as this shell names it (windows/src/app.cpp oneDeckOptions): JSON text; "" = off
  static func optionsJSON(_ launch: LaunchOptions) -> String {
    guard on else { return "" }
    let env = ProcessInfo.processInfo.environment
    let own = launch.stateDir.isEmpty                                   // the deck on its own folder
    var shared = env["CLAUDE_DECK_SHARED_DIR"] ?? ""
    if shared.isEmpty {
      if own {
        let support = (String(cString: dms_config_dir()) as NSString).deletingLastPathComponent
        shared = (support as NSString).appendingPathComponent(String(cString: db_edition_shared_dir_name()))
      } else { shared = (launch.stateDir as NSString).appendingPathComponent("onedeck-shared") }
    }
    var od: JSONObject = ["deck": "native", "sharedDir": shared, "exe": Bundle.main.executablePath ?? (CommandLine.arguments.first ?? ""),
                          "args": own ? [String]() : ["--state-dir", launch.stateDir], "defaultDeck": own]
    if !own {
      if let x = env["CLAUDE_DECK_OTHER_EXE"], !x.isEmpty { od["otherExe"] = x }
      if let s = env["CLAUDE_DECK_OTHER_STATE"], !s.isEmpty { od["otherState"] = s }
    }
    return JSON.text(od)
  }

  /// what a deck says about itself before it has a window or a log: Console, and the standard output a test reads
  private static func say(_ line: String) { NSLog("%@", line); print(line); fflush(stdout) }

  /// "what, 2026-11-24 15:20 UTC (the electron deck)" (app.cpp oneDeckWhen)
  static func when(_ c: JSONObject) -> String {
    let iso = c.str("at")
    if iso.isEmpty { return "no change recorded" }
    let at = iso.count >= 16 ? String(iso.prefix(10)) + " " + String(iso.dropFirst(11).prefix(5)) + " UTC" : iso
    var s = (c.str("what").isEmpty ? "a change" : c.str("what")) + ", " + at
    if !c.str("by").isEmpty { s += " (the \(c.str("by")) deck)" }
    return s
  }

  /// AT START, before a deck is made. `start` is called with the options the deck starts with - at once, after the
  /// question's answer, or never (blocked: the app ends, or the person looks again).
  static func atStart(_ options: DeckHost.Options, _ launch: LaunchOptions, start: @escaping (DeckHost.Options) -> Void) {
    let quiet = launch.driven || launch.test                           // no dialog in a test run: said, then answered by the environment or ended
    let g = (JSON.parse(DeckHost.oneDeck(options, .look)) as? JSONObject) ?? [:]
    if g.bool("busy") {
      say("onedeck: blocked - \(g.str("text")) (\(g.str("why")))")
      if quiet { NSApp.terminate(nil); return }
      let a = NSAlert()
      a.messageText = g.str("text")
      a.informativeText = g.str("why") + ". This deck resumed no session and wrote nothing."
      a.addButton(withTitle: "Look again"); a.addButton(withTitle: "Quit")
      if a.runModal() == .alertFirstButtonReturn { say("onedeck: the guard looks again"); atStart(options, launch, start: start) }
      else { say("onedeck: quit"); NSApp.terminate(nil) }
      return
    }
    let pre = (JSON.parse(DeckHost.oneDeck(options, .preflight)) as? JSONObject) ?? [:]
    let decision = pre.obj("decision"), action = decision.str("action")
    let shared = (pre["shared"] as? JSONObject).map { JSON.text($0) } ?? "null"
    say("onedeck: at start: \(action.isEmpty ? "none" : action) - \(decision.str("why"))")
    func go(publish: String) {
      var o = options
      if !publish.isEmpty, var od = JSON.parse(o.oneDeck) as? JSONObject { od["publishAtStart"] = publish; o.oneDeck = JSON.text(od) }
      start(o)
    }
    func answered(_ which: String) {
      if which == "shared" {
        let b = DeckHost.oneDeck(options, .importShared(shared: shared, why: "chose-shared"))
        say("onedeck: the shared layout wins; this deck's files backed up in \(b)")
        go(publish: "")
      } else {
        let b = DeckHost.oneDeck(options, .keepOwn(shared: shared))
        say("onedeck: this deck's own layout wins; the shared one backed up in \(b)")
        go(publish: "kept this deck's own layout at start")
      }
    }
    switch action {
    case "import":
      let b = DeckHost.oneDeck(options, .importShared(shared: shared, why: "import"))
      say("onedeck: imported the shared layout; this deck's files backed up in \(b)")
      go(publish: "")
    case "ask":
      let mine = decision.obj("mine"), theirs = decision.obj("theirs")
      say("onedeck: ask - \(decision.str("why")) | shared: \(when(theirs)) | this deck: \(when(mine))")
      if quiet {
        let given = ProcessInfo.processInfo.environment["CLAUDE_DECK_ONEDECK_ANSWER"] ?? ""
        if given == "shared" || given == "own" { answered(given) } else { say("onedeck: no answer in a test run: ending"); NSApp.terminate(nil) }
        return
      }
      let a = NSAlert()
      a.messageText = "Which layout should this \(Edition.productName) start with?"
      a.informativeText = decision.str("why") + "\n\nThe shared layout. Most recent change: \(when(theirs))\nThis deck's own layout. Most recent change: \(when(mine))\n\nThe other one is backed up either way (in this deck's onedeck-backups folder)."
      a.addButton(withTitle: "Use the shared layout"); a.addButton(withTitle: "Keep this deck's own")
      answered(a.runModal() == .alertFirstButtonReturn ? "shared" : "own")
    default:
      go(publish: action == "write" ? "write" : "")                    // this deck's layout is the newest: its first write is the shared one
    }
  }
}
