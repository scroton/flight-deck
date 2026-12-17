// mac/Sources/ClaudeDeck/Compaction.swift — Prepare for compaction (Continue / Park / Desk / Quick) and End session: the
// tile menu's two rows and the held prompts they queue. The holding is the shared core's (core/deck/held.hpp, `holdAdd`);
// everything here is the texts, the order and one `conn.call` per prompt. Send to several (SendMany.swift) queues through
// the same functions, as the Windows shell's panel goes through prepCompactQueue / endSessionQueue.
// UNBUILT, UNTESTED on a Mac (written on Windows; the CI's `swift build` compiles it).
// 2026-12-16, prompts from the user's files (`promptText`, the `meta` argument of prepSpecs / endSpecs, the per-row
// tests in `register`): UNBUILT, UNTESTED (written on Windows; no Swift toolchain); no CI run has compiled or driven it yet.
// 2026-12-17 (release 41, "any AI"): every provider's built-in texts come from the core through the bridge
// (`db_prompt_builtin`, core/deck/prompts.hpp builtin) - Gemini's, Codex's and Grok's; the Mac keeps no copy of them. A Codex
// or Grok tile gets the rows and the CHECKPOINT gate (`checkpoint` ask / need) the Windows shell gives it. UNBUILT on a Mac.
// JS mirrored: renderer/js/35-groups.js prepCompactTexts / prepCompactSpecs / prepCompactBusyText / endSessionSpecs /
// endSessionQueue / geminiPrepCompactSpecs / geminiEndSessionSpecs (the prepCompactItems rows of openTileMenu).
// Windows counterpart: windows/src/app.cpp promptText / hasPrepCompact / hasEndSession / hasPausePrompt / prepCompactSpecs /
// endSessionSpecs (4688-4790), the rows in openTileMenu.
import AppKit
import DeckCoreBridge

enum Compaction {
  /// one held prompt: its kind (`next` = at the next idle turn, `typed` = entered at once) and its text; `checkpoint` (a Codex or
  /// Grok tile's Prepare for compaction, app.cpp prepCompactSpecs): "ask" on the first, "need" on the ones behind it - the deck sends
  /// those only after an answer that ends with CHECKPOINT READY (core/deck/held.hpp); "" = none
  struct Spec { let kind, text: String; var checkpoint = "" }
  /// the four variants (label, the argument of /prep-compact)
  static let variants: [(label: String, value: String)] = [("Continue", "continue"), ("Park", "park"), ("Desk", "desk"), ("Quick", "quick")]

  // ---------------------------------------------------------------------------------------------- the providers' own words
  /// a tile's kind -> the provider its prompt ids name (core/deck/prompts.hpp providerOf, through the bridge): claude (a cloud
  /// tile too), gemini (agy), codex, grok; "" = none (a shell)
  static func provider(_ kind: String) -> String { String(cString: db_prompt_provider(kind)) }
  /// the deck's own text of an id (core/deck/prompts.hpp builtin, through the bridge `db_prompt_builtin`), its lists filled in:
  /// what the Windows shell reads from the header. "" = that provider has no such prompt (the public edition's Gemini has
  /// fewer). The Mac keeps no copy of Gemini's, Codex's or Grok's texts.
  static func builtin(_ id: String) -> String { String(cString: db_prompt_builtin(id)) }

  // ---------------------------------------------------------------------------------------------- the user's own texts
  /// Prompts from the user's files (2026-12-16; core/PROTOCOL.md meta `prompts`): the deck's meta carries
  /// `prompts` = { "<id>": "<text>" } for the ids that have a file `<state folder>/prompts/<id>.txt`. THE RULE: an id's text is
  /// `meta.prompts[id]` when that is a non-empty string, else this shell's own compiled text (`own`; "" = this provider has no
  /// such prompt). A deck of an earlier build sends no such key, and everything below answers as it did before.
  static func promptText(_ id: String, _ own: String, _ meta: DeckMeta) -> String {
    let s = meta.dict("prompts").str(id)
    return s.isEmpty ? own : s
  }
  /// app.cpp promptText for every provider but Claude (whose texts this file holds): the user's file, else the core's built-in. A
  /// deck of an earlier build sends no `prompts` at all: then a Codex or Grok id has NO text (that deck had no such rows: it
  /// refuses their Pause and has no CHECKPOINT gate before /compact), as on Windows.
  static func text(_ id: String, _ meta: DeckMeta) -> String {
    let own = meta.dict("prompts").str(id)
    if !own.isEmpty { return own }
    if !(meta.raw["prompts"] is JSONObject) && (id.hasPrefix("codex.") || id.hasPrefix("grok.")) { return "" }
    return builtin(id)
  }
  /// app.cpp hasPausePrompt: does a tile of this kind have the PAUSE (`name` "pause") or RESUME ("resume") text for this reason
  /// ("" = any of the four)? Claude and Gemini always have theirs (the deck types them); Codex and Grok by their texts.
  static func hasPause(_ kind: String, _ name: String, _ why: String = "", meta: DeckMeta) -> Bool {
    let p = provider(kind)
    if p.isEmpty { return false }
    if p == "claude" || p == "gemini" { return true }
    return Pause.kinds.contains { (why.isEmpty || why == $0.kind) && !text("\(p).\(name).\($0.kind)", meta).isEmpty }
  }

  // ---------------------------------------------------------------------------------------------- the texts
  /// 35-groups.js prepCompactTexts (2026-12-07: "it doesn't resume on its own"): the skill, the /compact line and, for every
  /// variant but park (which stays stopped), a carry-on. Each is queued only after the deck took the one before.
  static func texts(_ variant: String) -> [String] {
    let line = "/compact Lead the summary with the CHECKPOINT block from your last reply, verbatim, and open its Read first file before acting; keep the user's rulings, numbers, holds, open IDs, and exact next step in full, and summarise finished work to one line each."
    let carryOn = "Carry on: open the \"Read first\" file named in the CHECKPOINT block at the top of your summary, then continue with its Next step. If you are a long-running desk, take up your standing duties again."
    var o = ["/prep-compact " + variant, line]
    if variant != "park" { o.append(carryOn) }
    return o
  }
  /// prepCompactBusyText: a slash command typed mid-turn is not expanded until the turn ends, so a busy session gets plain words
  static func busyText(_ variant: String) -> String {
    "Asked while you are working: run the prep-compact skill now with the argument \"\(variant)\" (the same as /prep-compact \(variant)). Do what it says, then end your turn."
  }
  static let endBusyText = "Asked while you are working: run the end-session skill now (the same as /end-session). Do what it says, then end your turn."

  /// prepCompactSpecs / geminiPrepCompactSpecs: a session BUSY at the click (meta status) gets its first prompt as `typed` and as
  /// plain words; the rest stay `next`. A Gemini, Codex or Grok tile's texts are the core's (`text`: the user's file, else the
  /// built-in), held for its next turn busy or not (none of them has busy words of its own; a user's file `<p>.prep-busy.<variant>.txt`
  /// gives it some). A Codex or Grok tile's series waits for its checkpoint (`checkpoint`: "ask", then "need"). [] = this provider
  /// has no such prompt: no row, nothing sent; a blank /compact line or carry-on is left out (an empty prompt is never sent).
  static func prepSpecs(_ t: Tile, _ variant: String, _ meta: DeckMeta) -> [Spec] {
    let p = provider(t.kind)
    if p.isEmpty { return [] }
    if p != "claude" {
      let first = text("\(p).prep.\(variant)", meta)
      guard !first.isEmpty else { return [] }
      let typed = t.status == "busy" ? text("\(p).prep-busy.\(variant)", meta) : ""
      var o = [typed.isEmpty ? Spec(kind: "next", text: first) : Spec(kind: "typed", text: typed)]
      let line = text("\(p).compact", meta)
      if !line.isEmpty { o.append(Spec(kind: "next", text: line)) }
      if variant != "park" { let c = text("\(p).carry-on", meta); if !c.isEmpty { o.append(Spec(kind: "next", text: c)) } }
      if p == "codex" || p == "grok" { for i in o.indices { o[i].checkpoint = i == 0 ? "ask" : "need" } }
      return o
    }
    let all = texts(variant)
    let first = promptText("claude.prep.\(variant)", all[0], meta)
    guard !first.isEmpty else { return [] }
    let typed = t.status == "busy" ? promptText("claude.prep-busy.\(variant)", busyText(variant), meta) : ""
    var o = [typed.isEmpty ? Spec(kind: "next", text: first) : Spec(kind: "typed", text: typed)]
    let rest = [promptText("claude.compact", all[1], meta)] + (all.count > 2 ? [promptText("claude.carry-on", all[2], meta)] : [])
    for s in rest where !s.isEmpty { o.append(Spec(kind: "next", text: s)) }
    return o
  }
  /// endSessionSpecs / geminiEndSessionSpecs (2026-12-08): ONE prompt, nothing follows it. [] = no such prompt.
  static func endSpecs(_ t: Tile, _ meta: DeckMeta) -> [Spec] {
    let p = provider(t.kind)
    if p.isEmpty { return [] }
    let idle = p == "claude" ? promptText("claude.end", "/end-session", meta) : text("\(p).end", meta)
    guard !idle.isEmpty else { return [] }
    let typed = t.status == "busy" ? (p == "claude" ? promptText("claude.end-busy", endBusyText, meta) : text("\(p).end-busy", meta)) : ""
    return [typed.isEmpty ? Spec(kind: "next", text: idle) : Spec(kind: "typed", text: typed)]
  }
  /// "does this provider have this prompt", per row (app.cpp hasPrepCompact / hasEndSession): the resolved text is not empty.
  /// Send to several asks it: `a` = "compact" with `variant` (the chosen one; "" = any of the four) or "end".
  static func has(_ t: Tile, _ a: String, _ meta: DeckMeta, variant: String = "") -> Bool {
    if a == "end" { return !endSpecs(t, meta).isEmpty }
    return variants.contains { (variant.isEmpty || variant == $0.value) && !prepSpecs(t, $0.value, meta).isEmpty }
  }

  // ---------------------------------------------------------------------------------------------- the queue
  /// holdQueueFrom: one `holdAdd` at a time, the next only after the deck took the one before; the first refusal ends it
  /// (`done` gets it). A made-up tile of the test driver is not in the core, which refuses every call: there the queue goes on, so
  /// "two holdAdd lines" can be seen in `dump calls`; the refusal is still handed back at the end.
  static func queue(_ conn: DeckConnection, _ id: String, _ specs: [Spec], _ done: @escaping (Result<Any?, DeckError>) -> Void) {
    let keepGoing = TestHooks.active && TestHooks.fakeTiles.contains { $0.str("id") == id }
    next(conn, id, specs, 0, keepGoing, nil, done)
  }
  private static func next(_ conn: DeckConnection, _ id: String, _ specs: [Spec], _ i: Int, _ keepGoing: Bool, _ failure: DeckError?, _ done: @escaping (Result<Any?, DeckError>) -> Void) {
    guard i < specs.count else { if let f = failure { done(.failure(f)) } else { done(.success(nil)) }; return }
    var spec: [String: Any] = ["kind": specs[i].kind, "text": specs[i].text]
    if !specs[i].checkpoint.isEmpty { spec["checkpoint"] = specs[i].checkpoint }
    conn.call("holdAdd", [id, spec]) { r in
      if case .failure(let e) = r {
        if !keepGoing { done(r); return }
        next(conn, id, specs, i + 1, keepGoing, failure ?? e, done); return
      }
      next(conn, id, specs, i + 1, keepGoing, failure, done)
    }
  }
  /// prepCompactQueue: the tile is read NOW (its status decides the first prompt), as the menu row did at the click
  static func prepQueue(_ c: DeckWindowController, _ id: String, _ variant: String, _ done: @escaping (Result<Any?, DeckError>) -> Void) {
    guard let t = c.meta.tile(id) else { done(.failure(DeckError(message: "the session is gone"))); return }
    let specs = prepSpecs(t, variant, c.meta)                 // [] = its file went between the menu and the click: said, never a silent "sent"
    guard !specs.isEmpty else { done(.failure(DeckError(message: "no such prompt for this session"))); return }
    queue(c.conn, id, specs, done)
  }
  static func endQueue(_ c: DeckWindowController, _ id: String, _ done: @escaping (Result<Any?, DeckError>) -> Void) {
    guard let t = c.meta.tile(id) else { done(.failure(DeckError(message: "the session is gone"))); return }
    let specs = endSpecs(t, c.meta)
    guard !specs.isEmpty else { done(.failure(DeckError(message: "no such prompt for this session"))); return }
    queue(c.conn, id, specs, done)
  }

  // ---------------------------------------------------------------------------------------------- the tile menu
  /// openTileMenu (app.cpp 4687): a Claude, Gemini, Codex or Grok tile that has not exited. Prepare for compaction is a submenu
  /// of the variants; End session sits beside it. Each row is there only when its prompt has a text (`prepSpecs` / `endSpecs` not
  /// empty): a Claude tile always has all of them, the others the ones the core or the user's files give.
  static func register() {
    TileMenu.register("compaction", in: .compaction) { t, meta, c in
      guard !t.exited, ["claude", "agy", "codex", "grok"].contains(t.kind) else { return [] }
      let id = t.id
      let subs = variants.filter { !prepSpecs(t, $0.value, meta).isEmpty }.map { v in
        TileMenuRow(v.label, tip: "/prep-compact \(v.value), then /compact") { [weak c] in
          guard let c = c else { return }
          prepQueue(c, id, v.value) { [weak c] in c?.report($0) }
        }
      }
      var rows: [TileMenuRow] = []
      if !subs.isEmpty { rows.append(TileMenuRow("Prepare for compaction", submenu: subs)) }
      if !endSpecs(t, meta).isEmpty {
        rows.append(TileMenuRow("End session", tip: "/end-session") { [weak c] in
          guard let c = c else { return }
          endQueue(c, id) { [weak c] in c?.report($0) }
        })
      }
      return rows
    }
  }
}
