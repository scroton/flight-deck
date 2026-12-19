// mac/Sources/ClaudeDeck/AgentAccounts.swift — release 41, feat/agent-accounts' Mac half (2026-12-17): Codex and Grok
// accounts, and remote control per account and per tile (docs/PROVIDERS.md "Codex and Grok accounts", "Remote control";
// docs/work/active/2026-12-17-feat-agent-accounts.md). What the Windows shell does, in its words:
//   - an account's label (sidebar.cpp / app.cpp agentAccountLabel): meta codexAccounts / grokAccounts [{ id, label }];
//   - remote control (app.cpp accountRemoteOf / remoteNewChoices / remoteRefreshChoices): an account's value (meta
//     accountRemote { "<provider>:<id>": "on" | "off" }; none = as the program decides) and the choices that differ from it.
//     Grok: only "without" (no start option switches it on); Codex: none (its remote control is a service for the whole
//     computer: the tile meta's remote.why says so, and Settings > Accounts says "rc: computer");
//   - a Gemini or Grok square's right-click (app.cpp openAgentSquareMenu): New <label> session with / without remote control.
// The Claude square's menu (CloudDialog.swift CloudAccountMenu), the tile strip's move and refresh (TileStrip.swift), the
// squares (Providers.swift) and Settings > Accounts (SettingsProviders.swift) call in here.
import AppKit

enum AgentAccounts {
  // ------------------------------------------------------------------------------------------------ accounts
  /// meta codexAccounts / grokAccounts, or nil from a deck of an earlier build (one account, no list)
  static func list(_ meta: DeckMeta, _ provider: String) -> [JSONObject]? {
    (meta.raw[provider + "Accounts"] as? [Any]).map { $0.compactMap { $0 as? JSONObject } }
  }
  /// sidebar.cpp agentAccountLabel: the account's label, else its id; a deck that sends no list: the square's label
  static func label(_ meta: DeckMeta, _ provider: String, _ id: String) -> String {
    if let l = list(meta, provider) {
      if let a = l.first(where: { $0.str("id") == id }), !a.str("label").isEmpty { return a.str("label") }
      if !id.isEmpty { return id }
    }
    return AgentTiles.label(provider, meta)
  }
  /// app.cpp agentSpec: a new Codex or Grok tile, of that account when one is named
  static func spec(_ kind: String, _ account: String) -> JSONObject {
    var s: JSONObject = ["kind": kind]
    if !account.isEmpty { s[kind + "Account"] = account }
    return s
  }

  // ------------------------------------------------------------------------------------------------ remote control
  static func accountRemote(_ meta: DeckMeta, _ provider: String, _ id: String) -> String {
    meta.dict("accountRemote").str(provider + ":" + id)
  }
  /// the rows for a NEW session of that account: with / without, each only where it differs from the account's own value
  static func newChoices(_ meta: DeckMeta, _ provider: String, _ id: String) -> [(on: Bool, words: String)] {
    guard provider != "codex", meta.raw["accountRemote"] != nil else { return [] }   // (a deck of an earlier build: no choice)
    let v = accountRemote(meta, provider, id)
    var out: [(on: Bool, words: String)] = []
    if provider != "grok" && v != "on" { out.append((true, "with remote control")) }
    if v != "off" { out.append((false, "without remote control")) }
    return out
  }
  /// ...and for a tile's refresh: from its meta `remote` ({ can, next }), what differs from what its next start uses
  static func refreshChoices(_ t: Tile) -> [(on: Bool, words: String)] {
    guard let r = t.raw["remote"] as? JSONObject, let can = r["can"] as? [Any] else { return [] }
    let next = r["next"] as? Bool
    var out: [(on: Bool, words: String)] = []
    for c in can.compactMap({ $0 as? String }) {
      if c == "on" && next != true { out.append((true, "with remote control")) }
      if c == "off" && next != false { out.append((false, "without remote control")) }
    }
    return out
  }
  /// what a row of Settings > Accounts may be (ui.hpp remoteChoices): "" (as the program decides), on, off; Grok "" and off;
  /// Codex nothing
  static func rowChoices(_ provider: String) -> [String] {
    provider == "codex" ? [] : provider == "grok" ? ["", "off"] : ["", "on", "off"]
  }
  static let codexNote = "Codex's remote control is a service for the whole computer (codex remote-control start), not a choice per session"

  // ------------------------------------------------------------------------------------------------ a square's right-click
  /// a Gemini or Grok square (app.cpp openAgentSquareMenu): New <label> session with / without remote control; nil = nothing to offer
  static func squareMenu(_ provider: String, zoneId: String, _ c: DeckWindowController) -> NSMenu? {
    let meta = c.meta
    var id = zoneId
    if provider == "gemini", id == "agy" || id == "default" || id.isEmpty, let first = meta.list("agyAccounts").compactMap({ $0 as? JSONObject }).first { id = first.str("id") }
    let lab = provider == "gemini" ? TileStrip.agyAccountLabel(id, meta) : label(meta, "grok", id)
    let rows = newChoices(meta, provider, id)
    guard !rows.isEmpty else { return nil }
    let m = NSMenu(); m.autoenablesItems = false
    for rc in rows {
      let on = rc.on, zid = zoneId
      let i = NSMenuItem(title: "New \(lab) session \(rc.words)", action: #selector(TileMenuRunner.fire(_:)), keyEquivalent: "")
      i.target = TileMenuRunner.shared
      i.representedObject = TileMenuAction { [weak c] in
        var s: JSONObject = provider == "gemini" ? ["kind": "agy"] : spec("grok", zid)
        if provider == "gemini" && zid != "agy" && zid != "default" && !zid.isEmpty { s["agyAccount"] = zid }
        s["remoteControl"] = on
        c?.newTile(s)
      }
      m.addItem(i)
    }
    return m
  }
  /// shows a menu at the pointer, through TestHooks.pop (a driven run reads its rows)
  static func pop(_ m: NSMenu, for v: NSView) {
    // VERIFY: as CloudAccountMenu.show: a synthetic press has no current event, so one is made
    let ev = NSApp.currentEvent ?? NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: v.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    if let ev = ev { TestHooks.pop(m, with: ev, for: v) }
  }

  // ------------------------------------------------------------------------------------------------ plug in
  static func register() {
    // a Codex tile's remote control: no choice, only the note (the tile meta's remote.why; core/deck/deck_accounts.cpp remoteView)
    TileMenu.register("codex-remote-note", in: .model) { t, _, _ in
      guard t.kind == "codex", !t.exited else { return [] }
      let why = t.dict("remote").str("why")
      return [TileMenuRow("Remote control: " + (why.isEmpty ? codexNote : why), enabled: false)]
    }
  }
  /// `dump m22`'s lines for each tile's remote control: what it can, its own, its account's, its next start, the refresh rows
  static func dumpLines(_ meta: DeckMeta) -> [String] {
    var out: [String] = []
    for t in meta.tiles where t.raw["remote"] is JSONObject {
      let r = t.dict("remote")
      let can = (r["can"] as? [Any])?.compactMap { $0 as? String }.joined(separator: ",") ?? "-"
      func b(_ k: String) -> String { (r[k] as? Bool).map { $0 ? "on" : "off" } ?? "-" }
      out.append("m22 remote \(t.id) can=\(can.isEmpty ? "-" : can) own=\(b("own")) account=\(r.str("account").isEmpty ? "-" : r.str("account")) next=\(b("next")) refresh='\(refreshChoices(t).map { $0.words }.joined(separator: "|"))'")
    }
    return out
  }
}
