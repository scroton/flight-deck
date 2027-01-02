// mac/Sources/ClaudeDeck/Prompts.swift — the rest of the tile menu's Prompts submenu: the auditors and their children,
// and the words of the tile's held rows (special prompts waiting on it, and a child's files from its auditor).
// The deck side is the shared core's (core/deck/auditors.hpp, deliveries, held.hpp; deck_more.cpp D::makeAuditor /
// setAuditorChild / unchildTile / unmakeAuditor / auditorSend / auditorDrop, holdAdd / holdRemove), so everything here
// is words plus a `conn.call(...)` by name. UNBUILT, UNTESTED on a Mac (written on Windows; the CI's `swift build`
// compiles it).
// JS mirrored: renderer/js/30-tiles.js auditorItems / nextAuditorString / renderHeld / heldWhen / fmtHeldTime /
// auditorMailRow; 35-groups.js openTileMenu; 88-palette.js (the flat rows).
// Windows counterpart: windows/src/app.cpp auditorItems / nextAuditorString, sidebar.cpp (the held rows).
import Foundation

enum Auditors {
  /// One row of "Set as child of…": an auditor; the tick = the tile's auditor now
  struct Sub { let label: String; let fn: String; let args: [Any]; let checked: Bool }
  /// What a row does: a deck call by name; ask for a name first (Make / Rename: then `makeAuditor [id, name]`, with the
  /// role behind it for a chat or a QB; `initial` fills the box); a submenu of calls (the tile menu's "Set as child of…");
  /// or the submenu of Make… (rows that each ask for a name)
  enum Act { case call(String, [Any]); case name(tileId: String, initial: String, role: String); case sub([Sub]); case make([Item]) }
  struct Item { let label, hint: String; let act: Act }

  /// Make… : Auditor, Chat, QB (30-tiles.js MAKE_ROLES; 2026-12-31). role "" = an auditor; `tag` is what the deck puts
  /// behind the run's name. Chat and QB only where the deck takes a role (meta `auditorRoles`)
  struct Role { let role, row, word, flat, hint, tag: String }
  static let roles: [Role] = [
    Role(role: "", row: "Auditor", word: "auditor", flat: "Make auditor\u{2026}", hint: "the deck types the AUDITOR prompt into it", tag: ""),
    Role(role: "chat", row: "Chat", word: "chat", flat: "Make chat\u{2026}", hint: "the one tile you talk to: it answers from the QB's files and passes your words on", tag: " \u{00B7} Chat"),
    Role(role: "qb", row: "QB (4+ working sessions)", word: "QB", flat: "Make QB (4+ working sessions)\u{2026}", hint: "a quarterback: it routes the other sessions and does none of their work", tag: " \u{00B7} QB"),
  ]
  static func role(_ r: String) -> Role { roles.first { $0.role == r } ?? roles[0] }
  /// "ORDERS · QB" -> "ORDERS" (lib/auditors.js runOf)
  static func runOf(_ s: String) -> String {
    guard let i = s.range(of: " \u{00B7} ", options: .backwards), i.lowerBound > s.startIndex else { return s }
    return String(s[..<i.lowerBound])
  }

  /// 30-tiles.js nextAuditorString: "auditor <k>", the smallest k no auditor has; for a QB or a chat the run that has the
  /// other of the two and not this one, else "Run <k>" (lib/auditors.js nextString, nextRun)
  static func next(_ tiles: [Tile], _ r: String = "") -> String {
    let all = tiles.compactMap { $0.auditor?.str("string") }
    let used = Set(all.map { $0.lowercased() })
    func has(_ s: String) -> Bool { used.contains(s.lowercased()) }
    var k = 1
    if r.isEmpty {
      while has("auditor \(k)") { k += 1 }
      return "auditor \(k)"
    }
    let mine = role(r).tag, other = role(r == "qb" ? "chat" : "qb").tag
    for s in all where s.hasSuffix(other) && !has(runOf(s) + mine) { return runOf(s) }
    while has("Run \(k)" + mine) || has("Run \(k)" + other) { k += 1 }
    return "Run \(k)"
  }

  /// 30-tiles.js auditorItems: an auditor, a QB or a chat can be renamed or un-made; any other session can be made one
  /// (unless it is a child), set as the child of an auditor or a QB, un-childed, and sent its auditor's files waiting for
  /// Send; a QB can be a chat's child. `flat` (the palette): one row each instead of the submenus. `hasRoles`: the deck
  /// sends `auditorRoles` (one from before the roles gets "Make auditor…" alone).
  static func items(_ t: Tile, _ tiles: [Tile], hasRoles: Bool, flat: Bool) -> [Item] {
    // a Claude tile, and a Codex or Grok tile (release 41, feat/agent-links; app.cpp auditorItems); a Gemini tile's come through
    // GeminiTile's own registration (asClaude)
    guard t.kind == "claude" || t.kind == "codex" || t.kind == "grok", !t.exited else { return [] }
    var out: [Item] = []
    let myRole = t.auditor?.str("role") ?? ""
    if let a = t.auditor {
      let n = a.arr("children").count
      let m = role(myRole)
      out.append(Item(label: "Rename \(m.word)\u{2026}", hint: "its children are renamed with it", act: .name(tileId: t.id, initial: myRole.isEmpty ? a.str("string") : runOf(a.str("string")), role: myRole)))
      out.append(Item(label: "Un-make \(m.word) (\(n) \(n == 1 ? "child" : "children"))", hint: "its children end with it", act: .call("unmakeAuditor", [t.id])))
      if myRole != "qb" { return out }                      // a QB goes on: it can be a chat's child
    } else if t.child == nil {
      let rows = roles.filter { hasRoles || $0.role.isEmpty }
      if flat || !hasRoles {
        for m in rows { out.append(Item(label: m.flat, hint: m.hint, act: .name(tileId: t.id, initial: next(tiles, m.role), role: m.role))) }
      } else {
        out.append(Item(label: "Make\u{2026}", hint: "an auditor, a chat or a QB", act: .make(rows.map { m in
          Item(label: m.row, hint: m.hint, act: .name(tileId: t.id, initial: next(tiles, m.role), role: m.role))
        })))
      }
    }
    // whose child it can be: an auditor's or a QB's; a QB only a chat's, and a chat has one (30-tiles.js auditorParents)
    let auds = tiles.filter { (x: Tile) -> Bool in
      guard let a = x.auditor, x.id != t.id, !x.exited else { return false }
      let chat = a.str("role") == "chat"
      if myRole != "qb" { return !chat }
      return chat && !a.arr("children").contains { (($0 as? JSONObject)?.str("id") ?? "") != t.id }
    }
    let parent = t.child?.str("parent") ?? ""
    if flat {
      for a in auds where a.id != parent {
        out.append(Item(label: "Set as child of \(a.auditor?.str("string") ?? "")", hint: "the deck tells the \(role(a.auditor?.str("role") ?? "").word); nothing is typed here", act: .call("setAuditorChild", [t.id, a.id])))
      }
    } else if !auds.isEmpty {
      let sub = auds.map { a in Sub(label: a.auditor?.str("string") ?? "", fn: "setAuditorChild", args: [t.id, a.id], checked: a.id == parent) }
      out.append(Item(label: "Set as child of\u{2026}", hint: t.auditor != nil ? "the chats" : "the auditors and QBs", act: .sub(sub)))
    }
    if let c = t.child {
      out.append(Item(label: "Un-child (child \(c.int("n") ?? 0) of \(c.str("auditorName")))", hint: "the \(role(c.str("role")).word)'s files no longer reach it", act: .call("unchildTile", [t.id])))
    }
    for m in t.auditorMail where m.str("state") == "hold" {
      out.append(Item(label: "Send \(m.str("name")) from \(m.str("from"))", hint: m.str("firstLine"), act: .call("auditorSend", [m.str("id")])))
    }
    return out
  }
}

/// The tile's held rows (30-tiles.js renderHeld, style.css .held-row): a child's files from its auditor first, then the
/// special prompts waiting on it. Each row: when (blue), the first line, the state (coloured), and its buttons.
enum Held {
  enum Tone { case plain, due, sent, failed }
  enum Button { case remove(String), send(String), drop(String) }   // holdRemove [id] / auditorSend [id] / auditorDrop [id]
  struct Row { let when, whenTip, text, tip, state, stateTip: String; let tone: Tone; let buttons: [Button] }

  static func rows(_ t: Tile, now: Date = Date()) -> [Row] {
    var out: [Row] = []
    for m in t.auditorMail { out.append(mailRow(m, now: now)) }
    for i in t.held {
      let kind = i.str("kind"), st = i.str("state"), note = i.str("note"), text = i.str("text")
      let standing = kind == "recurring" || kind == "triggered"        // these never end: "on" while idle-waiting
      let word = st == "sending" ? "typing" : st == "due" ? "waiting" : st == "sent" ? (note.isEmpty ? "sent" : "arrived?") : st == "failed" ? "failed" : standing ? "on" : "held"
      let tone: Tone = st == "due" || (st == "sent" && !note.isEmpty) ? .due : st == "sent" ? .sent : st == "failed" ? .failed : .plain
      var whenTip = "\(kind) prompt"
      if i.str("src") == "board" { whenTip = "a line from the deck's board" } else if i.str("src") == "link" { whenTip = "a message from a connected session" }
      if kind == "timed" { whenTip = i.double("at").map(Held.full(ms:)) ?? "" }
      out.append(Row(when: when(i, now: now), whenTip: whenTip, text: String((text.split(separator: "\n", omittingEmptySubsequences: false).first ?? "").prefix(120)),
                     tip: text, state: word, stateTip: note, tone: tone, buttons: [.remove(i.str("id"))]))
    }
    return out
  }

  /// 30-tiles.js auditorMailRow: "from auditor 1, 15:02", its first line, sent / waits for Send / when idle; one waiting
  /// for Send (settings auditorAutoSend off) has Send and a drop cross
  private static func mailRow(_ m: JSONObject, now: Date) -> Row {
    let st = m.str("state"), sentAt = m.double("sentAt")
    let w = sentAt.map { "from \(m.str("from")), \(hhmm(Date(timeIntervalSince1970: $0 / 1000)))" } ?? "from \(m.str("from"))"
    let typed = sentAt.map { ", typed " + Held.full(ms: $0) } ?? ""
    let tip = m.str("name") + typed + ": the deck types it as your own message"
    let first = m.str("firstLine").isEmpty ? m.str("name") : m.str("firstLine")
    let word = st == "sent" ? "sent" : st == "hold" ? "waits for Send" : "when idle"
    return Row(when: w, whenTip: tip, text: first, tip: first, state: word, stateTip: "", tone: st == "sent" ? .sent : .due,
               buttons: st == "hold" ? [.send(m.str("id")), .drop(m.str("id"))] : [])
  }

  /// 30-tiles.js heldWhen: "next turn", "every 30m 09:00–17:00", "⚑ build_ok", or the time (fmtHeldTime)
  static func when(_ i: JSONObject, now: Date) -> String {
    switch i.str("src") {                                  // who wrote it: a line of the deck's board, a connected session
    case "board": return "brd"
    case "link": return "lnk"
    default: break
    }
    switch i.str("kind") {
    case "next": return "next turn"
    case "typed": return "as if typed"
    case "recurring":
      let s = i.int("startMin") ?? 0, e = i.int("endMin") ?? 0
      return "every \(i.int("everyMin") ?? 0)m" + (s != e ? " \(clock(s))\u{2013}\(clock(e))" : "")
    case "triggered": return "\u{2691} \(i.str("trigger"))"
    default: return i.double("at").map { time(ms: $0, now: now) } ?? ""
    }
  }
  /// 30-tiles.js fmtHeldTime: "06:30" today, "tomorrow 06:30", "tue 06:30" further out
  static func time(ms: Double, now: Date = Date()) -> String {
    let d = Date(timeIntervalSince1970: ms / 1000), cal = Calendar.current
    if cal.isDate(d, inSameDayAs: now) { return hhmm(d) }
    if let tm = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(d, inSameDayAs: tm) { return "tomorrow \(hhmm(d))" }
    return "\(["sun", "mon", "tue", "wed", "thu", "fri", "sat"][cal.component(.weekday, from: d) - 1]) \(hhmm(d))"
  }
  static func hhmm(_ d: Date) -> String {
    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
    return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
  }
  /// minutes of the day -> "HH:MM" (30-tiles.js HHMM)
  static func clock(_ m: Int) -> String { String(format: "%02d:%02d", (m / 60) % 24, m % 60) }
  private static let fullFormat: DateFormatter = { let f = DateFormatter(); f.dateStyle = .short; f.timeStyle = .short; return f }()
  /// the whole local date and time (the JS's toLocaleString in a title)
  static func full(ms: Double) -> String { fullFormat.string(from: Date(timeIntervalSince1970: ms / 1000)) }
}
