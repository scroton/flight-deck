// mac/Sources/ClaudeDeck/AgentTiles.swift — release 41, "any AI" (2026-12-17): THE ONE TABLE of every agent's colours
// (AgentTone), and what a Codex or a Grok tile has of its own: its label word and its turn (codexState / grokState), its words
// on line 2, the tile menu's Special prompt and Pause / Resume rows, the palette's rows for the selected one, the Special prompt
// form for it, and the driver's dump `m22`.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain). It keeps to the shapes GeminiTile.swift and Providers.swift
// already use (they compile on the runners): TileFace.replace with a wrapper, TileMenu.register, DeckPanels.register.
// Windows counterpart: windows/src/ui.hpp toneOf (the table), sidebar.cpp tile() (isCodex / isGrok: the label, the turn, the
// effort, the bars, statusText, the tint, the tips), app.cpp pauseItems / openTileMenu / paletteCommands.
//
// A Codex tile is `kind` "codex" in the meta: `codexState` (busy | idle | waiting | starting | setup), `codexModel`
// ("gpt-6.3-astra low": its last word is the effort when the meta's `effort` is empty), `codexUsage` (its own limits; else the
// deck's meta `codexUsage`), `codexContext` { used, tokens, window, level }, `codexQuestion`, `codexTasks`, `codexSession`.
// A Grok tile is `kind` "grok": `grokState`, `grokWaitingFor` (permission | question | plan), `grokModel`, `grokContext`,
// `grokTasks`, `grokSession`; its only bar is its context (Grok writes no limits on disk). The deck's meta: `codexFound`,
// `codexOption`, `codexLabel` ("cx"), `grokFound`, `grokOption`, `grokLabel` ("gk").
import AppKit
import DeckCoreBridge

/// THE COLOURS OF EACH KIND OF AGENT, one table for every place on the Mac that shows one: its tile and the tile's label, the
/// pane's name, the new-session squares, the rows of Elsewhere and Past (2026-12-17: "can they get the same colors as the
/// tiles in the left panel"). The values are the user's balanced set for the four (ask page r43, 2026-12-17), the same as
/// windows/src/ui.hpp toneOf's. Change a value HERE only.
struct AgentTone {
  let label, rest, hover, sel, selBorder, square, squareHover: UInt32
  static let claude = AgentTone(label: 0xd5a58d, rest: 0x1c1613, hover: 0x221b17, sel: 0x2a211b, selBorder: 0xd1b6a7, square: 0xac5233, squareHover: 0xb75d3d)
  static let gemini = AgentTone(label: 0x92b5ef, rest: 0x15181d, hover: 0x191d23, sel: 0x1e232c, selBorder: 0xafbdd5, square: 0x3363bc, squareHover: 0x4071cb)
  static let codex = AgentTone(label: 0xbfa6dc, rest: 0x19171c, hover: 0x1d1b22, sel: 0x24212b, selBorder: 0xc0b7d1, square: 0x794ec7, squareHover: 0x865ed4)
  static let grok = AgentTone(label: 0x9dcfc8, rest: 0x121a18, hover: 0x151f1d, sel: 0x192624, selBorder: 0xa2c5bf, square: 0x097773, squareHover: 0x168581)
  /// a tile's or a row's kind, or a provider's name: "agy" / "gemini", "codex", "grok"; anything else ("", "claude", "cloud") is Claude's
  static func of(_ kind: String) -> AgentTone {
    switch kind {
    case "agy", "gemini": return gemini
    case "codex": return codex
    case "grok": return grok
    default: return claude
    }
  }
  /// a tile's: nil for a tile with no agent (a shell tile keeps the neutral grey)
  static func of(tile t: Tile) -> AgentTone? {
    switch t.kind {
    case "claude", "cloud", "agy", "codex", "grok": return of(t.kind)
    default: return nil
    }
  }
}

enum AgentTiles {
  static func isAgent(_ t: Tile) -> Bool { t.kind == "codex" || t.kind == "grok" }

  /// a Codex or Grok tile's label word and its square's words (sidebar.cpp codexLabel / grokLabel): meta codexLabel / grokLabel,
  /// "cx" / "gk" when the deck sends none
  static func label(_ kind: String, _ meta: DeckMeta) -> String {
    let l = meta.str(kind == "grok" ? "grokLabel" : "codexLabel")
    return l.isEmpty ? (kind == "grok" ? "gk" : "cx") : l
  }
  /// the word on line 1 of a tile and on its pane's name (app.cpp paneAbbr): none for a shell, a Gemini tile's account label,
  /// Codex's / Grok's label, a Claude tile's account abbreviation
  static func abbr(_ t: Tile, _ meta: DeckMeta) -> String {
    switch t.kind {
    case "shell", "web", "program": return ""
    case "agy": return GeminiTile.label(t, meta)
    case "codex", "grok": return AgentAccounts.label(meta, t.kind, t.str(t.kind + "Account"))   // its account's label (2026-12-17; app.cpp paneAbbr)
    default: return meta.account(t.account)?.abbr ?? ""
    }
  }
  /// what the palette's session row calls its account: the provider's label for the three agents (app.cpp paletteCommands)
  static func accountWord(_ t: Tile, _ meta: DeckMeta) -> String {
    switch t.kind {
    case "shell": return "terminal"
    case "web", "program": return ""                          // the title alone, no account word
    case "agy", "codex", "grok": return abbr(t, meta)
    default: return meta.account(t.account)?.label ?? t.account
    }
  }

  /// the agent's own turn (its status is "shell" while it runs): agyState / codexState / grokState; "" = none told
  static func turn(_ t: Tile) -> String {
    switch t.kind {
    case "agy": return t.str("agyState")
    case "codex": return t.str("codexState")
    case "grok": return t.str("grokState")
    default: return ""
    }
  }
  /// busy, whoever says so (app.cpp 2465: the tile's own busy, or the agent's turn)
  static func busy(_ t: Tile) -> Bool { t.busy || turn(t) == "busy" }
  /// the same tile, busy / waiting as its own turn says (GeminiTile.live's twin): what the face's pieces get for a Codex or Grok tile
  static func live(_ t: Tile) -> Tile {
    guard isAgent(t) else { return t }
    let s = turn(t)
    guard s == "busy" || s == "waiting" else { return t }
    var o = t.raw
    if s == "busy" { o["busy"] = true } else { o["waiting"] = true }
    return Tile(o)
  }

  // ------------------------------------------------------------------------------------------------ line 2
  /// sidebar.cpp tile() statusText for a Codex or Grok tile, in its order: exited (or open elsewhere), asleep, what Grok waits
  /// for, waiting, starting, Codex's / Grok's setup screen, the question Codex asked while it works on, the jobs still running
  static func statusWords(_ t: Tile) -> String {
    let s = turn(t), busy = self.busy(t), codex = t.kind == "codex", grok = t.kind == "grok"
    if t.exited && !t.str("elsewhere").isEmpty { return t.str("elsewhere") == "deck" ? "open in the other deck" : "open elsewhere" }
    if t.exited, let gone = t.raw["accountGone"] as? JSONObject { return "account \(gone.str("id")) is not in Settings" }   // its row is gone (2026-12-17)
    if t.exited { return (t.exitCode ?? 0) == 0 ? "exited" : "exited (\(t.exitCode ?? 0))" }
    if t.asleep { return "asleep" }
    if grok && s == "waiting" {
      switch t.str("grokWaitingFor") {
      case "permission": return "waits for a yes or no"
      case "question": return "asked you something"
      case "plan": return "a plan to review"
      case "limit": return "usage limit reached"                // audit B10 (sidebar.cpp:1195)
      default: break
      }
    }
    if t.status == "waiting" || s == "waiting" { return "waiting for you" }
    if t.status == "starting" { return "starting" }
    if codex && s == "setup" { return "Codex is setting up its sandbox" }
    if grok && s == "setup" { return "Grok's first-run screen is up (sign-in, folder trust or a notice): nothing is typed into it" }
    if codex && busy && !t.str("codexQuestion").isEmpty { return "asked you something" }
    let jobs = t.list(codex ? "codexTasks" : "grokTasks").count
    if !busy && jobs > 0 { return jobs == 1 ? "1 job still running" : "\(jobs) jobs still running" }
    return ""
  }
  /// the colour of line 2 (sidebar.cpp: paused, exited, asleep, waiting - later wins)
  static func statusColour(_ t: Tile) -> NSColor {
    let waiting = !t.exited && (t.status == "waiting" || turn(t) == "waiting")
    if waiting { return Theme.attention }
    if t.asleep { return Theme.rgb(0x6f7fa0) }
    if t.exited { return Theme.danger }
    if !Pause.words(t).isEmpty { return Theme.rgb(0x8fb0d8) }
    return Theme.fgFaint
  }
  /// line 2 of a Codex or Grok tile: no account name (the label word is on line 1), the deck's pause word first, the status
  /// words, its window
  private static func line2(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile, l = c.list
    var words = statusWords(t)
    let pw = Pause.words(t)
    if !pw.isEmpty { words = words.isEmpty ? pw : pw + " \u{00B7} " + words }
    if let w = t.inWindow, w != l.windowIndex { words += (words.isEmpty ? "" : " \u{00B7} ") + "in window \(w + 1)" }
    if !words.isEmpty {
      let waiting = !t.exited && (t.status == "waiting" || turn(t) == "waiting")
      let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail
      let font = waiting ? NSFont.systemFont(ofSize: 11.5, weight: .semibold) : Theme.subFont
      NSAttributedString(string: words, attributes: [.font: font, .foregroundColor: statusColour(t).withAlphaComponent(c.dim), .paragraphStyle: p])
        .draw(with: CGRect(x: c.inner.minX, y: c.y - 1, width: c.inner.width, height: 15), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
    return 12
  }

  /// a piece that draws its built-in self, but with the busy / waiting a Codex or Grok tile gets from its own turn
  private static func wrap(_ name: String) {
    guard let old = TileFace.pieces.first(where: { $0.name == name }) else { NSLog("AgentTiles: no face piece \(name)"); return }
    TileFace.replace(name, with: TilePiece(name) { c in
      guard isAgent(c.tile) else { return old.draw(c) }
      let c2 = TileFaceContext(list: c.list, tile: live(c.tile), rect: c.rect)
      c2.x = c.x; c2.y = c.y; c2.right = c.right
      let h = old.draw(c2)
      c.x = c2.x; c.right = c2.right
      return h
    })
  }

  // ------------------------------------------------------------------------------------------------ the tile's own model and effort
  /// app.cpp agentModelMenuItems (release 41, row 3.2; core/deck/agentmodel.hpp): the efforts a kind takes, in its own order
  /// (agy --effort: none..max; grok --reasoning-effort: none, minimal..max; Codex none: it takes one only through -c)
  static func efforts(_ kind: String) -> [String] {
    (JSON.parse(String(cString: db_agent_efforts_json(kind))) as? [Any])?.compactMap { $0 as? String } ?? []
  }
  static func programName(_ kind: String) -> String { kind == "agy" ? "agy" : kind == "codex" ? "Codex" : "Grok" }
  private static func note(_ t: Tile) -> String {
    t.bool("modelPending") ? "restarts this tile when it goes idle (a change is waiting)" : "restarts this tile at its next idle, its session resumed"
  }
  /// a change is `setTileModel {model|effort}`; null = the program's own
  private static func setter(_ id: String, _ key: String, _ c: DeckWindowController) -> (Any) -> Void {
    { [weak c] v in c?.conn.call("setTileModel", [id, [key: v]]) { [weak c] in c?.report($0) } }
  }
  /// a Codex or Grok tile's Model: the program's default, the tile's own name (ticked), Other… (a name as its -m takes it); no
  /// list (`grok models` needs its leader and a sign-in; Codex has no such command)
  static func modelRow(_ t: Tile, _ c: DeckWindowController) -> TileMenuRow {
    let pin = t.str("modelPin"), n = note(t), choose = setter(t.id, "model", c)
    let ask = t.kind == "grok" ? "model id (as grok -m takes it)" : "model (as codex -m takes it)"
    var rows = [TileMenuRow(programName(t.kind) + "'s default", checked: pin.isEmpty, tip: n, action: { choose(NSNull()) })]
    if !pin.isEmpty { rows.append(TileMenuRow(pin + " (this tile)", checked: true, tip: n, action: {})) }
    rows.append(TileMenuRow("Other\u{2026}", tip: ask, action: { [weak c] in c?.askText(title: "Model", info: ask, initial: pin) { v in choose(v) } }))
    rows.append(.separator)
    rows.append(TileMenuRow(n, enabled: false))
    return TileMenuRow(pin.isEmpty ? "Model" : "Model: " + pin, tip: n, submenu: rows)
  }
  /// a Gemini, Codex or Grok tile's Effort (nil for a kind that takes none: Codex)
  static func effortRow(_ t: Tile, _ c: DeckWindowController) -> TileMenuRow? {
    let list = efforts(t.kind)
    guard !list.isEmpty else { return nil }
    let pin = t.str("effortPin"), n = note(t), choose = setter(t.id, "effort", c)
    var rows = [TileMenuRow(programName(t.kind) + "'s default", checked: pin.isEmpty, tip: n, action: { choose(NSNull()) })]
    for e in list { rows.append(TileMenuRow(pin == e ? e + " (this tile)" : e, checked: pin == e, tip: n, action: { choose(e) })) }
    rows.append(.separator)
    if t.kind == "grok" { rows.append(TileMenuRow("a model takes only the levels its own menu lists", enabled: false)) }
    rows.append(TileMenuRow(n, enabled: false))
    return TileMenuRow(pin.isEmpty ? "Effort" : "Effort: " + pin, tip: n, submenu: rows)
  }

  /// A Claude tile's own Model and Effort (app.cpp modelMenuItems; 35-groups.js modelMenuItems; core/deck/tilemodel.hpp), audit
  /// B3: "Account default", the models and the five efforts, the tile's own pin "(this tile)"; ticked is the pin, else what
  /// the tile runs. Passed as --model / --effort on every start, never the account's settings.
  static let claudeModels: [(id: String, name: String)] = [("claude-opus-5-6", "Opus 5.6"), ("claude-opus-5-5", "Opus 5.5"), ("claude-sonnet-5-6", "Sonnet 5.6"),
                                                           ("claude-sonnet-5-5", "Sonnet 5.5"),
                                                           ("claude-haiku-5-5", "Haiku 5.5"), ("claude-fable-5-2", "Fable 5.2")]
  static let claudeEfforts = ["low", "medium", "high", "xhigh", "max"]
  /// The deck's own list when it sends one (meta.models: its built-in rows, the published ones, the ones its sessions taught
  /// it, the person's own; core/deck/tilemodel.hpp buildModels). A hidden row shows only where the tile has it.
  static func claudeModelList(_ c: DeckWindowController, pin: String, runs: String) -> [(id: String, name: String)] {
    let sent: [(id: String, name: String)] = c.meta.raw.arr("models").compactMap { $0 as? JSONObject }.compactMap { m in
      let id = m.str("id")
      if id.isEmpty || ((m["hidden"] as? Bool ?? false) && pin != id && runs != id) { return nil }
      return (id, m.str("name").isEmpty ? id : m.str("name"))
    }
    return sent.isEmpty ? claudeModels : sent
  }
  static func claudeModelRows(_ t: Tile, _ c: DeckWindowController) -> [TileMenuRow] {
    let pinM = t.str("modelPin"), pinE = t.str("effortPin"), runM = t.str("model").lowercased(), runE = t.str("effort").lowercased()
    let n = t.bool("modelPending") ? "restarts this tile when it goes idle (a change is waiting)" : "restarts this tile at its next idle; its next answer re-reads its context"
    let setM = setter(t.id, "model", c), setE = setter(t.id, "effort", c)
    var mrows = [TileMenuRow("Account default", checked: pinM.isEmpty && runM.isEmpty, tip: n, action: { setM(NSNull()) })]
    var mName = ""
    for m in claudeModelList(c, pin: pinM, runs: runM) {
      let pinned = pinM == m.id
      if pinned { mName = m.name }
      let id = m.id
      mrows.append(TileMenuRow(pinned ? m.name + " (this tile)" : m.name, checked: pinned || (pinM.isEmpty && runM == m.id), tip: n, action: { setM(id) }))
    }
    mrows.append(.separator); mrows.append(TileMenuRow(n, enabled: false))
    var erows = [TileMenuRow("Account default", checked: pinE.isEmpty && runE.isEmpty, tip: n, action: { setE(NSNull()) })]
    for e in claudeEfforts {
      let pinned = pinE == e
      erows.append(TileMenuRow(pinned ? e + " (this tile)" : e, checked: pinned || (pinE.isEmpty && runE == e), tip: n, action: { setE(e) }))
    }
    erows.append(.separator); erows.append(TileMenuRow(n, enabled: false))
    return [TileMenuRow(pinM.isEmpty ? "Model" : "Model: " + (mName.isEmpty ? pinM : mName), tip: n, submenu: mrows),
            TileMenuRow(pinE.isEmpty ? "Effort" : "Effort: " + pinE, tip: n, submenu: erows)]
  }

  // ------------------------------------------------------------------------------------------------ the palette
  /// Providers.paletteRows' call: the selected Codex or Grok tile's Pause / Resume rows, one per reason (88-palette.js)
  static func paletteRows(meta: DeckMeta, selected: String?, controller c: DeckWindowController?, row: (String, String, String, @escaping () -> Void) -> Void) {
    guard let id = selected, let t = meta.tile(id), isAgent(t), !t.exited else { return }
    let conn = c?.conn
    for p in Pause.agentItems(t, meta) { for s in p.sub { row("This session", "\(p.palette): \(s.palette)", p.hint) { conn?.call(s.fn, s.args) { [weak c] in c?.callDone($0) } } } }
  }

  // ------------------------------------------------------------------------------------------------ plug in
  /// Providers.register calls this after GeminiTile.register (its face wrappers and its Special prompt factory come first)
  static func register() {
    // the face: the label word turns green with the agent's busy, the third line follows it; line 2 is the agent's words
    wrap("abbr"); wrap("state")
    if let old = TileFace.pieces.first(where: { $0.name == "line2" }) {
      TileFace.replace("line2", with: TilePiece("line2") { c in isAgent(c.tile) ? line2(c) : old.draw(c) })
    }
    // the tile menu (app.cpp openTileMenu): Special prompt…, then Prepare for compaction / End session (Compaction.swift, where
    // the texts are), Prompts > Pause / Pause until restart / Resume where the tile has the texts. No auditors, no Connect, no
    // Model: the Windows shell gives a Codex or Grok tile none of those.
    TileMenu.register("agent-special-prompt", in: .specialPrompt) { t, _, c in
      guard isAgent(t), !t.exited else { return [] }
      let id = t.id
      return [TileMenuRow("Special prompt\u{2026}", action: { [weak c] in c?.openSpecialPrompt(id) })]
    }
    TileMenu.register("agent-pause", in: .pause) { t, m, c in
      Pause.agentItems(t, m).map { p in
        TileMenuRow(p.label, tip: p.hint, submenu: p.sub.map { TileMenuRow.call($0.label, $0.fn, $0.args, c, checked: $0.checked, tip: p.hint) })
      }
    }
    // Model and Effort (release 41, row 3.2): a Codex tile's Model, a Grok tile's Model and Effort, while this deck takes
    // setTileModel (meta modelOption); a Gemini tile's Effort is beside its Model (GeminiTile.swift)
    TileMenu.register("claude-model", in: .model) { t, m, c in                       // app.cpp:4890: a Claude tile, exited too
      guard t.kind == "claude", m.bool("modelOption") else { return [] }
      return claudeModelRows(t, c)
    }
    TileMenu.register("agent-model", in: .model) { t, m, c in
      guard isAgent(t), !t.exited, m.bool("modelOption") else { return [] }
      var rows = [modelRow(t, c)]
      if let e = effortRow(t, c) { rows.append(e) }
      return rows
    }
    // the Special prompt form opens for a Codex or Grok tile too (this replaces GeminiTile's factory, which knew Claude and Gemini)
    DeckPanels.register(.specialPrompt) { ctx in
      guard let id = ctx.selected, let t = ctx.meta.tile(id), ["claude", "agy", "codex", "grok"].contains(t.kind), !t.exited else { return nil }
      return SpecialPromptPanel(context: ctx, tile: t)
    }
    TestSteps.dump { what, win in what == "m22" ? dump(win) : nil }
  }

  // ------------------------------------------------------------------------------------------------ the driver
  /// `dump m22`: claudeFound; every square (provider, zone id, colours, zone kind); every agent tile's face as this file and
  /// TileFacePieces decide it (label word and its colour, the tint, the words on line 2 and their colour, the effort tag and its
  /// look, the edge colour, the bars and the context bar's colour), and its pane name's word and colour
  static func dump(_ win: DeckWindowController) -> [String] {
    let meta = win.testMeta, l = win.sidebar.list
    func hex(_ c: NSColor) -> String { Providers.hexText(c) }
    var out = ["m22 claudeFound=\(Providers.claudeFound(meta) ? 1 : 0) codexOption=\(meta.bool("codexOption") ? 1 : 0) grokOption=\(meta.bool("grokOption") ? 1 : 0)",
               "m22 agyStatusCommand=\(AgyStatusMode.lastCommand.isEmpty ? "-" : AgyStatusMode.lastCommand)",
               "m22 asksTip '\(AsksTileView.tip(guest: false))'"]                                   // audit B12
    for s in Providers.squares(in: win.sidebar) {
      out.append("m22 square provider=\(s.provider) id=\(s.zoneId) fill=\(hex(s.fill)) hover=\(hex(s.hoverFill)) zone=\(s.testZones().first?.kind ?? "")")
    }
    for t in meta.tiles where AgentTone.of(tile: t) != nil {
      let busy = self.busy(t)
      let pal = TileFacePieces.palette(t)
      let fill = pal.map { t.id == l.selected ? $0.sel : (l.hover == t.id ? $0.hover : $0.rest) } ?? Theme.tile
      let lk = TileFacePieces.look(t, meta)
      var look = [lk.tag ? "tag" : "", lk.edge ? "edge" : ""].filter { !$0.isEmpty }.joined(separator: "+")
      if look.isEmpty { look = "none" }
      if let k = lk.color { look += ",colour=" + hex(k) }
      if !lk.motion { look += ",still" }
      let bars = TileFacePieces.barsLayout(t, meta, width: 300)
      let barKeys = bars.map { $0.rows.map { $0.key }.joined(separator: ",") } ?? "-"
      let ctx = bars.map { $0.ctxLevel.isEmpty ? "ramp" : $0.ctxLevel } ?? "-"
      let edge = TileFacePieces.edgeColour(t, meta).map { hex($0) } ?? "-"
      let words = isAgent(t) ? statusWords(t) : t.kind == "agy" ? GeminiTile.statusWords(t) : ""
      out.append("m22 tile \(t.id) kind=\(t.kind) label=\(abbr(t, meta)) labelColour=\(hex(TileFacePieces.abbrColor(t, busy: busy))) busy=\(busy ? 1 : 0)"
        + " fill=\(hex(fill)) selBorder=\(pal.map { hex($0.selB) } ?? "-") words='\(words)' wordsColour=\(hex(t.kind == "agy" ? GeminiTile.wordsColour(t) : statusColour(t)))"
        + " effort='\(TileFacePieces.effortText(t))' showsTag=\(TileFacePieces.showsEffort(t, meta) ? 1 : 0) look=\(look) edgeColour=\(edge) bars=\(barKeys) ctx=\(ctx)")
      if let b = bars, b.seen { out.append("m22 week \(t.id) seen=1 used=\(Int(b.u.obj("week").num("used") ?? -1)) label=\(TileFacePieces.seenClock(b.u.num("at")))") }   // a Grok tile's week, read off its footer
      out.append("m22 pane \(t.id) word=\(abbr(t, meta)) colour=\(hex(TileFacePieces.abbrColor(t, busy: busy))) askId=\(AskIds.of(t.raw))")   // (row 3.3: a Codex or Grok tile's ask id is its session)
    }
    out += AgentAccounts.dumpLines(meta)                                                             // remote control per tile (2026-12-17)
    for (id, tip) in TileFacePieces.ageTips.sorted(by: { $0.key < $1.key }) where meta.tile(id) != nil {   // the age's tooltip (sleep, feat/agent-links)
      out.append("m22 agetip \(id) '" + tip.replacingOccurrences(of: "\n", with: " | ") + "'")
    }
    for k in ["claude", "agy", "codex", "grok", "shell"] {                                          // Shift+Enter by kind (feat/keys-and-questions)
      let b = TerminalKeys.bytes(key: Int32(DB_KEY_ENTER), mods: Int32(DB_MOD_SHIFT), appCursor: false, kind: k, settings: TerminalKeys.newlineSettings(meta)) ?? []
      out.append("m22 shiftenter \(k) " + b.map { String(format: "%02x", $0) }.joined())
    }
    for t in meta.tiles where !isAgent(t) && t.kind != "agy" { out.append("m22 line2 \(t.id) '\(BuiltinFace.statusWords(t))'") }   // audit B8
    return out
  }
}
