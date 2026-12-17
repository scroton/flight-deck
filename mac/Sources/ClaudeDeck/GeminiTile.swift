// mac/Sources/ClaudeDeck/GeminiTile.swift — package M08: a Gemini (agy) tile, everything that is its own: the ask id, the
// face's busy / waiting words, the tile menu's Special prompt / Prompts / Model, the model list.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain). Written against Registries.swift's plug-in points; the
// tile's tint, quota bars, effort tag and marks are M06's (TileFacePieces.swift) and are NOT redrawn here.
// Windows counterpart: windows/src/app.cpp agyModelMenuItems (:4578), pauseItems (:4367), auditorItems (:4401),
// sidebar.cpp askIdOfTile (:2227) and statusText (:1155-1168). JS mirrored: renderer/js/35-groups.js agyModelMenuItems,
// 49-asks.js askIdOf, 30-tiles.js (the agy cases of updateTile).
//
// A Gemini tile is `kind` "agy" in the meta: `conversationId`, `agyAccount`, `agyState` (busy | waiting | idle),
// `agyModel`, `agyUsage`, `agyTasks`, `modelPin`, `modelPending`. All read through the raw accessors (Tile.str / bool / list).
import AppKit

/// 49-asks.js askIdOf / sidebar.cpp askIdOfTile: the id a tile's ask pages carry. A Claude tile's session id; a Gemini
/// tile's agy conversation id (its ask.py gives the page that as its session id), in lower case: a page's is as typed.
/// "" = none (a shell, a cloud tile, a Gemini tile before its first prompt). A Codex or Grok tile (row 3.3, 2026-12-17):
/// its session (codexSession / grokSession), under which the core files the pages its skill writes into the tile's own
/// folder (core/deck/deck_agentasks.cpp).
enum AskIds {
  /// a tile that can have ask pages at all
  static func has(_ t: JSONObject) -> Bool { let k = t.str("kind"); return k == "claude" || k == "agy" || k == "codex" || k == "grok" }
  static func of(_ t: JSONObject) -> String {
    switch t.str("kind") {
    case "claude": return t.str("sessionId")
    case "agy": return t.str("conversationId").lowercased()
    case "codex": return t.str("codexSession").lowercased()
    case "grok": return t.str("grokSession").lowercased()
    default: return ""
    }
  }
  static func of(_ t: Tile) -> String { of(t.raw) }
}

enum GeminiTile {
  static func isAgy(_ t: Tile) -> Bool { t.kind == "agy" }

  /// the tile's label word on the sidebar and the pane (sidebar.cpp agyAccountLabel via TileStrip): `gm`, or the account's own
  static func label(_ t: Tile, _ meta: DeckMeta) -> String { TileStrip.agyAccountLabel(t.str("agyAccount"), meta) }

  /// A Gemini tile's turn is agy's statusLine's (`agyState`), not the tile's `status` (which is "shell" while it runs): the
  /// copy of the tile the face's pieces get says busy / waiting when agy does (sidebar.cpp:1080 `busy = status == "busy" || agyState == "busy"`).
  static func live(_ t: Tile) -> Tile {
    guard isAgy(t) else { return t }
    let s = t.str("agyState")
    guard s == "busy" || s == "waiting" else { return t }
    var o = t.raw
    if s == "busy" { o["busy"] = true }
    if s == "waiting" { o["waiting"] = true }
    return Tile(o)
  }

  /// The same tile as a Claude one, for the code that asks `kind == "claude"` (Pause.items, Auditors.items): the pause and
  /// auditor calls are by tile id, so they are the same calls (app.cpp pauseItems / auditorItems accept both kinds).
  static func asClaude(_ t: Tile) -> Tile {
    guard isAgy(t) else { return t }
    var o = t.raw; o["kind"] = "claude"
    return Tile(o)
  }

  // ------------------------------------------------------------------------------------------------ the model list
  /// core/deck/agy.cpp models() (= lib/agy.js MODELS). VERIFY: the bridge has no call for the list (DeckBridge.h), so this is a COPY: keep it
  /// equal to the core's (core/test/deck/agy_test.cpp checks the core's against the JS); "Other…" takes any id `agy models` prints
  static let models: [(id: String, name: String)] = [
    ("gemini-4-neon-low", "Gemini 4 Neon (Low)"), ("gemini-4-neon-medium", "Gemini 4 Neon (Medium)"),
    ("gemini-4-neon-high", "Gemini 4 Neon (High)"), ("gemini-4-neon-xhigh", "Gemini 4 Neon (XHigh)"),
    ("gemini-4-carbon-low", "Gemini 4 Carbon (Low)"), ("gemini-4-carbon-medium", "Gemini 4 Carbon (Medium)"),
    ("gemini-4-carbon-high", "Gemini 4 Carbon (High)"),
    ("gemini-4-hydrogen-low", "Gemini 4 Hydrogen (Low)"), ("gemini-4-hydrogen-medium", "Gemini 4 Hydrogen (Medium)"),
    ("gemini-4-hydrogen-high", "Gemini 4 Hydrogen (High)"), ("gemini-4-hydrogen-xhigh", "Gemini 4 Hydrogen (XHigh)"),
    ("gemini-pro-orchestrator-neon", "Orchestrator (Neon)"), ("gemini-pro-orchestrator", "Orchestrator (Carbon)"),
    ("gemini-pro-orchestrator-argon", "Orchestrator (Argon)"),
    ("claude-opus-5-5-low", "Claude Opus 5.5 (Low)"), ("claude-opus-5-5-medium", "Claude Opus 5.5 (Medium)"),
    ("claude-opus-5-5-high", "Claude Opus 5.5 (High)"),
    ("claude-sonnet-5-5-low", "Claude Sonnet 5.5 (Low)"), ("claude-sonnet-5-5-medium", "Claude Sonnet 5.5 (Medium)"),
    ("claude-sonnet-5-5-high", "Claude Sonnet 5.5 (High)"),
  ]

  /// agyModelMenuItems' parent row and submenu (agy's own ids carry the effort, so there is no Effort row): the default,
  /// the list (the tile's own ticked, "(this tile)"), Other…, then the note. A change is `setTileModel {model}`; null = agy's default.
  static func modelRow(_ t: Tile, _ c: DeckWindowController) -> TileMenuRow {
    let id = t.id, pin = t.str("modelPin")
    let note = t.bool("modelPending") ? "restarts this tile when it goes idle (a change is waiting)" : "restarts this tile at its next idle, its conversation resumed"
    func pick(_ v: Any) -> () -> Void {
      { [weak c] in c?.conn.call("setTileModel", [id, ["model": v]]) { [weak c] in c?.report($0) } }
    }
    var rows = [TileMenuRow("agy's default", checked: pin.isEmpty, tip: note, action: pick(NSNull()))]
    var name = ""
    var listed = false
    for m in models {
      let pinned = pin == m.id
      if pinned { name = m.name; listed = true }
      rows.append(TileMenuRow(pinned ? m.name + " (this tile)" : m.name, checked: pinned, tip: note, action: pick(m.id)))
    }
    let other = !pin.isEmpty && !listed
    rows.append(TileMenuRow(other ? "Other: \(pin) (this tile)\u{2026}" : "Other\u{2026}", checked: other, tip: "An id as `agy models` prints it, for a model this list does not have yet",
                            action: { [weak c] in c?.askText(title: "Model id", info: "An id as `agy models` prints it.", initial: other ? pin : "") { v in pick(v)() } }))
    rows.append(.separator)
    rows.append(TileMenuRow(note, enabled: false))
    return TileMenuRow(pin.isEmpty ? "Model" : "Model: " + (name.isEmpty ? pin : name), tip: note, submenu: rows)
  }

  /// agyRemoteMenuItems (35-groups.js; windows/src/app.cpp agyRemoteMenuItem; 2026-12-11, "off by default, and a per-tile switch"):
  /// the tile's OWN remote control - on, off, or as Settings. The tile's meta says what its next start uses (`agyRemote`) and its
  /// own value (`agyRemoteOwn`, null = as Settings); the deck's meta says Settings' value (`agyRemoteControl`). A change is
  /// `setTileModel {remoteControl}`: the tile restarts at its next idle, its conversation resumed.
  static func remoteRow(_ t: Tile, settingsOn: Bool, _ c: DeckWindowController) -> TileMenuRow {
    let id = t.id, on = t.bool("agyRemote")
    let own = t.raw["agyRemoteOwn"] as? Bool
    let note = t.bool("modelPending") ? "restarts this tile when it goes idle (a change is waiting)" : "restarts this tile at its next idle, its conversation resumed"
    func pick(_ v: Any) -> () -> Void {
      { [weak c] in c?.conn.call("setTileModel", [id, ["remoteControl": v]]) { [weak c] in c?.report($0) } }
    }
    var rows: [TileMenuRow] = []
    rows.append(TileMenuRow(settingsOn ? "As in Settings (on)" : "As in Settings (off)", checked: own == nil, tip: note, action: pick(NSNull())))
    rows.append(TileMenuRow("On for this tile", checked: own == true, tip: note, action: pick(true)))
    rows.append(TileMenuRow("Off for this tile", checked: own == false, tip: note, action: pick(false)))
    rows.append(.separator)
    rows.append(TileMenuRow(note, enabled: false))
    rows.append(TileMenuRow("Google allows about ten remote-control links on an account", enabled: false))
    return TileMenuRow((on ? "Remote control: on" : "Remote control: off") + (own == nil ? "" : " (this tile)"), tip: note, submenu: rows)
  }

  // ------------------------------------------------------------------------------------------------ the face
  /// sidebar.cpp:1155-1168 statusText for a Gemini tile: exited / asleep / waiting for you / starting / its background tasks
  /// the colour line 2's words are drawn in (`dump m22` reports this one)
  static func wordsColour(_ t: Tile) -> NSColor { AgentTiles.statusColour(t) }
  static func statusWords(_ t: Tile) -> String {
    if t.exited && !t.str("elsewhere").isEmpty { return t.str("elsewhere") == "deck" ? "open in the other deck" : "open elsewhere" }   // sidebar.cpp statusText's order
    if t.exited, let gone = t.raw["accountGone"] as? JSONObject { return "account \(gone.str("id")) is not in Settings" }   // its account row is gone
    if t.exited { return (t.exitCode ?? 0) == 0 ? "exited" : "exited (\(t.exitCode ?? 0))" }
    if t.asleep { return "asleep" }
    if t.status == "waiting" || t.str("agyState") == "waiting" { return "waiting for you" }    // its permission prompt
    if t.status == "starting" { return "starting" }
    let n = t.list("agyTasks").count                                                         // a restart would end a task it started (2026-12-08)
    if t.str("agyState") != "busy" && n > 0 { return n == 1 ? "1 background task" : "\(n) background tasks" }
    return ""
  }

  /// line 2 of a Gemini tile: no account name (the label word is on line 1), the status words, the deck's pause word first, its window
  private static func line2(_ c: TileFaceContext) -> CGFloat {
    let t = live(c.tile), l = c.list
    var words = statusWords(t)
    let pw = Pause.words(t)
    if !pw.isEmpty { words = words.isEmpty ? pw : pw + " \u{00B7} " + words }
    if let w = t.inWindow, w != l.windowIndex { words += (words.isEmpty ? "" : " \u{00B7} ") + "in window \(w + 1)" }
    if !words.isEmpty {
      // in the colour its words mean, as a Codex or Grok tile's (AgentTiles.statusColour: an exited tile, its gone account
      // included, red; waiting amber); before release 41 it was always grey
      NSAttributedString(string: words, attributes: [.font: Theme.subFont, .foregroundColor: wordsColour(t).withAlphaComponent(c.dim)]).draw(at: CGPoint(x: c.inner.minX, y: c.y - 1))
    }
    return 12
  }

  /// a piece that draws its built-in self, but with the busy / waiting a Gemini tile gets from agy's statusLine
  private static func wrap(_ name: String) {
    guard let old = TileFace.pieces.first(where: { $0.name == name }) else { NSLog("GeminiTile: no face piece \(name)"); return }
    TileFace.replace(name, with: TilePiece(name) { c in
      guard isAgy(c.tile) else { return old.draw(c) }
      let c2 = TileFaceContext(list: c.list, tile: live(c.tile), rect: c.rect)
      c2.x = c.x; c2.y = c.y; c2.right = c.right
      let h = old.draw(c2)
      c.x = c2.x; c.right = c2.right
      return h
    })
  }

  // ------------------------------------------------------------------------------------------------ plug in
  static func register() {
    // the face: the label word turns green with agy's busy, the third line follows it; line 2 is the Gemini words
    wrap("abbr"); wrap("state")
    if let old = TileFace.pieces.first(where: { $0.name == "line2" }) {
      TileFace.replace("line2", with: TilePiece("line2") { c in isAgy(c.tile) ? line2(c) : old.draw(c) })
    }
    // the tile menu: a Gemini tile takes special prompts, Pause / Resume and the auditors too (app.cpp 2026-12-03 / 12-08)
    TileMenu.register("agy-special-prompt", in: .specialPrompt) { t, _, c in
      guard isAgy(t), !t.exited else { return [] }
      let id = t.id
      return [TileMenuRow("Special prompt\u{2026}", action: { [weak c] in c?.openSpecialPrompt(id) })]
    }
    TileMenu.register("agy-pause", in: .pause) { t, m, c in isAgy(t) ? BuiltinMenu.pause(asClaude(t), m, c) : [] }
    TileMenu.register("agy-auditors", in: .auditors) { t, m, c in isAgy(t) ? BuiltinMenu.auditors(asClaude(t), m, c) : [] }
    TileMenu.register("agy-model", in: .model) { t, m, c in
      guard isAgy(t), !t.exited, m.bool("modelOption") else { return [] }               // `modelOption`: this deck takes setTileModel
      var rows = [modelRow(t, c)]
      if let e = AgentTiles.effortRow(t, c) { rows.append(e) }                         // agy --effort (release 41, row 3.2): its own Effort beside the Model
      return rows
    }
    TileMenu.register("agy-remote", in: .model) { t, m, c in
      guard isAgy(t), !t.exited else { return [] }                                       // (not gated on modelOption, as the other shells)
      return [remoteRow(t, settingsOn: m.bool("agyRemoteControl"), c)]
    }
    // the Special prompt form opens for a Gemini tile too (the built-in factory answers nil unless the tile is Claude)
    DeckPanels.register(.specialPrompt) { ctx in
      guard let id = ctx.selected, let t = ctx.meta.tile(id), t.kind == "claude" || t.kind == "agy", !t.exited else { return nil }
      return SpecialPromptPanel(context: ctx, tile: t)
    }
  }
}

extension DeckWindowController {
  /// a one-line text in a sheet (30-tiles.js promptInline): OK with a non-empty value calls `done`; Cancel or empty does nothing
  func askText(title: String, info: String, initial: String, done: @escaping (String) -> Void) {
    let alert = NSAlert()
    alert.messageText = title; alert.informativeText = info
    alert.addButton(withTitle: "OK"); alert.addButton(withTitle: "Cancel")
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)); field.stringValue = initial
    alert.accessoryView = field
    alert.window.initialFirstResponder = field
    alert.beginSheetModal(for: window) { r in
      guard r == .alertFirstButtonReturn else { return }
      let v = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      if !v.isEmpty { done(v) }
    }
    field.selectText(nil)
  }
}
