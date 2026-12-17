// mac/Sources/ClaudeDeck/Compaction.swift — Prepare for compaction (Continue / Park / Desk / Quick) and End session: the
// tile menu's two rows and the held prompts they queue. The holding is the shared core's (core/deck/held.hpp, `holdAdd`);
// everything here is the texts, the order and one `conn.call` per prompt. Send to several (SendMany.swift) queues through
// the same functions, as the Windows shell's panel goes through prepCompactQueue / endSessionQueue.
// UNBUILT, UNTESTED on a Mac (written on Windows; the CI's `swift build` compiles it).
// 2026-12-16, prompts from the user's files (`promptText`, `geminiOwn`, the `meta` argument of prepSpecs / endSpecs, the per-row
// tests in `register`): UNBUILT, UNTESTED (written on Windows; no Swift toolchain); no CI run has compiled or driven it yet.
// JS mirrored: renderer/js/35-groups.js prepCompactTexts / prepCompactSpecs / prepCompactBusyText / endSessionSpecs /
// endSessionQueue / geminiPrepCompactSpecs / geminiEndSessionSpecs (the prepCompactItems rows of openTileMenu).
// Windows counterpart: windows/src/app.cpp prepCompactTexts (4609) .. endSessionQueue (4674), the rows in openTileMenu (4687).
import AppKit

enum Compaction {
  /// one held prompt: its kind (`next` = at the next idle turn, `typed` = entered at once) and its text
  struct Spec { let kind, text: String }
  /// the four variants (label, the argument of /prep-compact)
  static let variants: [(label: String, value: String)] = [("Continue", "continue"), ("Park", "park"), ("Desk", "desk"), ("Quick", "quick")]

  // ---------------------------------------------------------------------------------------------- Gemini's own words
  /// A Gemini tile gets plain prompts of its own (core/deck/gemini_prompts.hpp, 2026-12-09), which the Windows shell
  /// reads straight from the header. The Mac bridge has no call for them yet, so this is the ONE place to wire one:
  /// set `Compaction.gemini` to a closure answering `what` = "prep" (with the variant) or "end" (variant "") with the text,
  /// "" for none (the public edition ships the header empty). Nothing is copied into Swift.
  /// VERIFY / MISSING: a bridge function, e.g. `const char* db_gemini_prompt(const char* what, const char* variant)`.
  static var gemini: ((_ what: String, _ variant: String) -> String)?
  /// Gemini's own compiled text for `what`: "" in the public edition, and while the bridge gives none
  static func geminiOwn(_ what: String, _ variant: String) -> String { Edition.isPublic ? "" : (gemini?(what, variant) ?? "") }

  // ---------------------------------------------------------------------------------------------- the user's own texts
  /// Prompts from the user's files (2026-12-16; core/PROTOCOL.md meta `prompts`): the deck's meta carries
  /// `prompts` = { "<id>": "<text>" } for the ids that have a file `<state folder>/prompts/<id>.txt`. THE RULE: an id's text is
  /// `meta.prompts[id]` when that is a non-empty string, else this shell's own compiled text (`own`; "" = this provider has no
  /// such prompt). A deck of an earlier build sends no such key, and everything below answers as it did before.
  static func promptText(_ id: String, _ own: String, _ meta: DeckMeta) -> String {
    let s = meta.dict("prompts").str(id)
    return s.isEmpty ? own : s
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
  /// plain words; the rest stay `next`. A Gemini tile's first is Gemini's own text, held for its next turn busy or not (it has
  /// no busy words of its own; a user's file `gemini.prep-busy.<variant>.txt` gives it some). Its /compact line and carry-on
  /// are Claude's. Every text goes through `promptText` (the user's file first). [] = this provider has no such prompt: no row,
  /// nothing sent; a blank /compact line or carry-on is left out (an empty prompt is never sent).
  static func prepSpecs(_ t: Tile, _ variant: String, _ meta: DeckMeta) -> [Spec] {
    let all = texts(variant), gem = t.kind == "agy", p = gem ? "gemini" : "claude"
    let first = promptText("\(p).prep.\(variant)", gem ? geminiOwn("prep", variant) : all[0], meta)
    guard !first.isEmpty else { return [] }
    let typed = t.status == "busy" ? promptText("\(p).prep-busy.\(variant)", gem ? "" : busyText(variant), meta) : ""
    var o = [typed.isEmpty ? Spec(kind: "next", text: first) : Spec(kind: "typed", text: typed)]
    let rest = [promptText("\(p).compact", all[1], meta)] + (all.count > 2 ? [promptText("\(p).carry-on", all[2], meta)] : [])
    for s in rest where !s.isEmpty { o.append(Spec(kind: "next", text: s)) }
    return o
  }
  /// endSessionSpecs / geminiEndSessionSpecs (2026-12-08): ONE prompt, nothing follows it. [] = no such prompt.
  static func endSpecs(_ t: Tile, _ meta: DeckMeta) -> [Spec] {
    let gem = t.kind == "agy", p = gem ? "gemini" : "claude"
    let idle = promptText("\(p).end", gem ? geminiOwn("end", "") : "/end-session", meta)
    guard !idle.isEmpty else { return [] }
    let typed = t.status == "busy" ? promptText("\(p).end-busy", gem ? "" : endBusyText, meta) : ""
    return [typed.isEmpty ? Spec(kind: "next", text: idle) : Spec(kind: "typed", text: typed)]
  }
  /// "does this provider have this prompt", per row (it replaces app.cpp geminiHasPrompts' all-or-nothing test): the resolved
  /// text is not empty. Send to several asks it for a Gemini tile: `a` = "compact" (any of the four variants) or "end".
  static func has(_ t: Tile, _ a: String, _ meta: DeckMeta) -> Bool {
    a == "end" ? !endSpecs(t, meta).isEmpty : variants.contains { !prepSpecs(t, $0.value, meta).isEmpty }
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
    conn.call("holdAdd", [id, ["kind": specs[i].kind, "text": specs[i].text] as [String: Any]]) { r in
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
  /// openTileMenu (app.cpp 4687): a Claude or Gemini tile that has not exited. Prepare for compaction is a submenu of the
  /// variants; End session sits beside it. Each row is there only when its prompt has a text (`prepSpecs` / `endSpecs` not
  /// empty): a Claude tile always has all of them, a Gemini tile the ones the core or the user's files give.
  static func register() {
    TileMenu.register("compaction", in: .compaction) { t, meta, c in
      guard !t.exited, t.kind == "claude" || t.kind == "agy" else { return [] }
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
