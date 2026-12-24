// mac/Sources/ClaudeDeck/PaletteExtras.swift — M16: the palette rows Panels.swift's PalettePanel.build did not have, and the
// palette's word filter. Panels.swift calls `PaletteExtras.rows(...)` ONCE, after its own rows.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
// Mirrors: renderer/js/88-palette.js paletteCommands / renderPalette (the order and the words), windows/src/app.cpp
// paletteCommands (2665-2780) and renderPalette (2790). Every row calls what the package that owns the thing already exposes:
// SendMany (the .sendMany panel), RestartStrip (cancel / arm / confirmNow), TileStrip (the question on the tile), the window.
//
// What is NOT here, and why (see the notes file): the three deck-switch rows (Connect to another deck…, Use this PC (local
// preview), Connect to the remembered deck) need an app-level switch of the window's connection and M21's link store; the cloud
// rows (New cloud session, a cloud tile's rows) are M17; the update rows (Check for updates, Restart to finish the update) M20.
import AppKit

enum PaletteExtras {
  static func register() {}                                    // nothing to register: the rows are asked for by the palette itself

  /// 88-palette.js renderPalette: every typed word must be somewhere in "label hint group" (the Mac filter before this took the
  /// whole text as one run, so "new gem" found nothing)
  static func matches(_ needle: String, _ title: String, _ hint: String, _ section: String) -> Bool {
    let words = SearchPane.words(needle)
    if words.isEmpty { return true }
    let hay = (title + " " + hint + " " + section).lowercased()
    return words.allSatisfy { hay.contains($0) }
  }

  private static func keyHelp(_ name: String, _ fallback: String, _ meta: DeckMeta) -> String {
    let h = meta.raw.obj("platform").obj("keyHelp").str(name)
    if !h.isEmpty { return h }
    let own = AskModel.keyHelp.str(name)
    return own.isEmpty ? fallback : own
  }

  /// The rows. `row(section, title, hint, run)` is PalettePanel.build's own (it closes the palette, then runs `run`).
  // VERIFY: the palette's nested `row` func (a defaulted parameter) passes as the function-typed `row:` argument (Providers.paletteRows does the same)
  static func rows(meta: DeckMeta, selected: String?, controller c: DeckWindowController?, row: (String, String, String, @escaping () -> Void) -> Void) {
    guard let c0 = c else { return }

    // ---- new: "New Claude session with the browser: <account>" (88-palette.js, when the deck offers the browser)
    if meta.bool("browserOption") {
      for a in meta.accounts {
        let aid = a.id
        let email = a.str("email")
        row("New", "New Claude session with the browser: \(a.label)", email.isEmpty ? aid : email) { [weak c] in c?.newTile(["kind": "claude", "account": aid, "browser": true]) }
      }
    }

    // ---- the person's own web pages and programs: a "New" row each, and the selected one's own rows (OwnTiles.swift)
    OwnTiles.paletteRows(meta: meta, selected: selected, controller: c0, row: row)

    // ---- this session: move to another Claude account, refresh with / without the browser, close (each asks on the tile)
    if let id = selected, let t = meta.tile(id) {
      func ask(_ q: TileStrip.Confirm) { c0.activate(id); TileStrip.confirms[id] = q; c0.sidebar.list.relayout() }   // the question is drawn on the selected tile
      if t.kind == "claude" {
        for a in meta.accounts where a.id != t.account {
          let aid = a.id
          row("This session", "Open in \(a.label)", "confirm on the tile") { [weak c] in if c != nil { ask(TileStrip.Confirm(kind: "move", account: aid)) } }
        }
      }
      // a Codex or Grok tile: "Open in <label>" for each other account of its provider (release 41; the tile's ↪ buttons)
      if (t.kind == "codex" || t.kind == "grok") && !t.exited, let accts = AgentAccounts.list(meta, t.kind) {
        for a in accts where a.str("id") != t.str(t.kind + "Account") {
          let aid = a.str("id")
          row("This session", "Open in \(AgentAccounts.label(meta, t.kind, aid))", "confirm on the tile") { ask(TileStrip.Confirm(kind: "move", account: aid)) }
        }
      }
      if t.kind != "cloud" && !t.isShell && !OwnRules.isOwn(t.kind) {
        if t.kind == "claude" && t.raw["browser"] != nil {
          let on = t.bool("browser")
          row("This session", on ? "Refresh session without the browser" : "Refresh session with the browser", "confirm on the tile") { ask(TileStrip.Confirm(kind: "refresh", browser: on ? 0 : 1)) }
        }
        // with / without remote control, where that differs from what its next start uses (app.cpp :2747; meta remote, 2026-12-17)
        for rc in AgentAccounts.refreshChoices(t) { let on = rc.on ? 1 : 0; row("This session", "Refresh session " + rc.words, "confirm on the tile") { ask(TileStrip.Confirm(kind: "refresh", remote: on)) } }
        row("This session", "Close session", "confirm on the tile") { ask(TileStrip.Confirm(kind: "close")) }
      }
    }

    // ---- deck: "Copy a selection even when <program> does not" for the selected tile's kind (app.cpp :2874; ProgramDrag.swift), local only
    if c0.conn.isLocal, let id = selected, let t = meta.tile(id), ProgramDrag.kinds.contains(t.kind) {
      let k = t.kind, isOn = ProgramDrag.on(k), name = k == "claude" ? "Claude Code" : ProgramDrag.name(k)
      row("Deck", "Copy a selection even when \(name) does not: " + (isOn ? "turn off" : "turn on"),
          isOn ? "on: a drag that program took and did not copy is copied by the deck (this Mac)" : "off: a drag that program takes is its own to copy (this Mac)") { [weak c] in
        ProgramDrag.set(k, !isOn); c?.note(isOn ? "The deck leaves such a drag to the program" : "The deck copies a drag the program did not", seconds: 2.5)
      }
    }

    // ---- deck: the guides in the app bundle (app.cpp "Open the user guide" / "Open the setup guide"; make-app.sh puts them
    // in Resources/docs): a row only for a file that is there
    for (title, file) in [("Open the user guide", "USER-GUIDE.md"), ("Open the setup guide", "setup-guide.html")] {
      guard let url = Bundle.main.resourceURL?.appendingPathComponent("docs").appendingPathComponent(file), FileManager.default.fileExists(atPath: url.path) else { continue }
      row("Deck", title, url.path) { [weak c] in
        if TestHooks.active { TestHooks.note("OPEN guide " + url.lastPathComponent); return }
        if !NSWorkspace.shared.open(url) { c?.note("Could not open " + url.path, seconds: 4) }
      }
    }

    // ---- deck: the command-line launcher (windows/src/app.cpp installLauncher; Alex 2026-12-18: the native deck had none).
    // make-app.sh puts the script in Resources/bin and its name in the Info.plist (DeckLauncherName): a row only in the app
    // itself. The click links it into ~/.local/bin, where the deck's other commands live; a file of that name that is not a
    // link to this app's script is left alone, and the note says so. Never made by itself.
    if let res = Bundle.main.resourceURL, let name = Bundle.main.object(forInfoDictionaryKey: "DeckLauncherName") as? String, !name.isEmpty {
      let script = res.appendingPathComponent("bin").appendingPathComponent("deck-launcher").path
      if FileManager.default.fileExists(atPath: script) {
        row("Deck", "Install the command-line launcher (\(name))", "links \(name) into ~/.local/bin: \(name) --debug starts this deck with its debug port") { [weak c] in
          let fm = FileManager.default
          let dir = (NSHomeDirectory() as NSString).appendingPathComponent(".local/bin"), link = (dir as NSString).appendingPathComponent(name)
          let was = try? fm.destinationOfSymbolicLink(atPath: link)
          if was == nil && fm.fileExists(atPath: link) || (was != nil && was != script && !(was ?? "").hasSuffix("/Contents/Resources/bin/deck-launcher")) {
            if TestHooks.active { TestHooks.note("launcher: left alone (not the deck's): " + link) }
            c?.note("Not installed: \(link) is there already and is not the deck's", seconds: 6); return
          }
          do {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            if was != nil { try fm.removeItem(atPath: link) }
            try fm.createSymbolicLink(atPath: link, withDestinationPath: script)
          } catch { c?.note("Not installed: \(error.localizedDescription)", seconds: 6); return }
          if TestHooks.active { TestHooks.note("launcher: linked " + link) }
          c?.note("Installed: \(name) (\(link))", seconds: 5)
        }
      }
    }

    // ---- deck: Send to several sessions… (61-sendmany.js)
    row("Deck", "Send to several sessions\u{2026}", "compact, pause, resume or a prompt, to the ones you tick") { [weak c] in c?.showPanel(.sendMany) }

    // ---- deck: Search sessions
    row("Deck", "Search sessions", "local") { [weak c] in if let c = c { SearchPane.open(c) } }

    // ---- deck: the restart rows beyond "Restart the deck when quiet" (82-restart.js restartPaletteItems)
    let r = meta.raw.obj("restart")
    if !r.isEmpty {
      let n = r.arr("blockers").count
      let armed = r.bool("armed")
      // a remote desk names whose restart it is (RestartStrip.deckWords; app.cpp's palette rows)
      let local = c?.conn.isLocal ?? true
      let dw = local ? "deck" : RestartStrip.deckWords(meta, remote: true)
      if armed { row("Deck", local ? "Cancel quiet restart" : "Cancel quiet restart of " + dw, n > 0 ? "waiting on \(n)" : "about to go") { [weak c] in if let c = c { RestartStrip.cancel(c) } } }
      // Now past a blocker is confirmed on the strip, never straight from a keystroke
      row("Deck", "Restart " + dw + (n > 0 ? " now\u{2026}" : " now"), n > 0 ? "stops \(n); confirm on the strip" : "nothing running") { [weak c] in
        guard let c = c else { return }
        if n == 0 { RestartStrip.send(c, "restartNow", []); return }
        if !armed { RestartStrip.arm(c, RestartStrip.info(c.meta)) }
        RestartStrip.confirmNow(c, seconds: 6)
      }
    }

    // ---- deck: the window (layout, sidebar, fullscreen, zoom, redraw, the two tile toggles)
    if !c0.layout.isEmpty && c0.zoomed == nil {
      row("Deck", "Reset layout", "one pane again") { [weak c] in c?.layout.clear(); c?.sendLayout() }
    }
    row("Deck", c0.sidebar.isHidden ? "Show sidebar" : "Hide sidebar", keyHelp("sidebar", "Cmd+B", meta)) { [weak c] in c?.toggleSidebar() }
    row("Deck", "Toggle fullscreen", keyHelp("fullscreen", "Cmd+Ctrl+F", meta)) { [weak c] in c?.window.toggleFullScreen(nil) }
    if c0.zoomed != nil {
      row("Deck", "Back to the grid", keyHelp("zoom", AskModel.zoomKey, meta)) { [weak c] in c?.toggleZoom() }
    } else if let id = selected, !c0.layout.cells(of: id).isEmpty {
      row("Deck", "Zoom the selected pane", keyHelp("zoom", AskModel.zoomKey, meta)) { [weak c] in c?.toggleZoom() }
    }
    if let id = selected { row("Deck", "Redraw the selected pane", keyHelp("redraw", "Cmd+R", meta)) { [weak c] in c?.redraw(id) } }
    row("Deck", TileStrip.hideMsgs ? "Show recent messages" : "Hide recent messages", "") { toggleTiles(msgs: true) }
    row("Deck", TileStrip.hideBars ? "Show usage bars" : "Hide usage bars", "") { toggleTiles(msgs: false) }
  }

  /// the palette's "Hide / Show recent messages" and "... usage bars": what the two sidebar buttons do (TileStrip.toggle, private there)
  private static func toggleTiles(msgs: Bool) {
    if msgs { TileStrip.hideMsgs.toggle() } else { TileStrip.hideBars.toggle() }
    let off = msgs ? TileStrip.hideMsgs : TileStrip.hideBars
    for w in NSApp.windows {
      guard let c = w.delegate as? DeckWindowController else { continue }
      c.sidebar.list.relayout()
      let id = msgs ? "msgs" : "bars"
      if let b = c.sidebar.subviews.compactMap({ $0 as? NSStackView }).flatMap({ $0.arrangedSubviews }).first(where: { $0.identifier?.rawValue == id }) { b.alphaValue = off ? 0.45 : 1 }   // .icon-btn.off
    }
    if TestHooks.active { TestHooks.note("toggle \(msgs ? "msgs" : "bars") hidden=\(off)") }
  }
}
