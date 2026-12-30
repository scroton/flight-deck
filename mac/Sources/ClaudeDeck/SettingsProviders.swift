// mac/Sources/ClaudeDeck/SettingsProviders.swift — package M09: what Settings.swift lacked against the Windows panel.
//   - ONE account table for every provider: Gemini rows join the Claude rows (a provider cell, sign in, the arrows that
//     give the new-session squares their order, "+ add Gemini account");
//   - Settings -> Providers: Claude's strip list, Gemini (agy): offer, remote control, full screen, session folder, strip list;
//     Codex and Grok (2026-12-17, release 41): offer, label word, session folder, Codex's profile / Grok's model, strip list, each
//     only while the deck found it (getSettings codexFound / grokFound);
//   - Tiles: "Effort levels, one by one" (settings.effortLook, 2026-12-17): per level what shows, a colour of one's own, motion;
//   - Providers > "Deck skills" (2026-12-17; settings.hpp 674-682, 50-settings.js paintDeckSkills): the deck's line for each
//     kind of session (`deckSkills`, asked once the panel is open) and "Install the missing ones" (`installDeckSkills`, its
//     answer's `said` under the button); shown only when the deck ships skills;
//   - Tiles: "Narrow sidebar: order in which the bottom icons hide" and "Tile buttons" (two folds);
//   - Layout: "A tap of Shift alone zooms" (`shiftTapZoom`);
//   - zones for the driver (the panel had none), the driver's steps `m09set` / `m09save` and `dump m09`;
//   - the bundled fonts folder (BundledFonts).
// The rules table ("What each account sees") is SettingsRules.swift (an extension of the same class).
// HOW IT PLUGS IN: Settings.swift's `build` ends with ONE call, `extras.install(...)`; this file puts its blocks into the
// stack AFTER the form is built, finding each place by an anchor control (the "Tiles" heading, the sidebar-side list, ...), so
// the order is the Windows panel's. `payload` ends with ONE call, `extras.payload()`, merged into the object Save sends.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
// Windows counterpart: windows/src/settings.hpp (settingsFill, settingsPayload, the Accounts / Providers / Tiles blocks),
// app.cpp loadToolHide / saveToolHide / saveSettingsNow, ui.hpp toolHide*. JS mirrored: renderer/js/50-settings.js
// (paintAgySettings, acctRow, splitAccountRows, paintTileButtons). Core: core/deck/providers.cpp (accountRows, splitRows, idFrom).
import AppKit
import CoreText

/// a button's / popup's closure (a control holds its target weakly: SettingsExtras keeps these alive)
final class SettingsAction: NSObject {
  let run: () -> Void
  init(_ run: @escaping () -> Void) { self.run = run }
  @objc func fire() { run() }
}
/// a label that does something when clicked (a checkbox's words tick the box)
final class SettingsClickLabel: NSTextField {
  var onClick: (() -> Void)?
  override func mouseDown(with event: NSEvent) { if let f = onClick { f() } else { super.mouseDown(with: event) } }
}

/// one row of the account table, whatever its provider
final class SettingsAcctRow {
  let view: NSStackView
  var provider: String, id: String, fixed: Bool
  var kw: NSTextField?, dir: NSTextField?, label: NSTextField?
  var rm: NSButton?, up: NSButton?, down: NSButton?, login: NSButton?
  /// its remote control at every start (settings.accountRemote; "" = as the program decides) and the cell that cycles it (2026-12-17)
  var remote = "", rc: NSView?
  init(view: NSStackView, provider: String, id: String, fixed: Bool) { self.view = view; self.provider = provider; self.id = id; self.fixed = fixed }
}

/// the bundled fonts (audit B7, release 41): every .ttf / .otf / .ttc under `assets/fonts` of the asset root (the app's
/// Resources, where make-app.sh copies the repo's assets/ with each family's folder and LICENSES.md; or `--assets <dir>`), and
/// under `fonts/` of the Resources, next to the executable, or the folder CLAUDE_DECK_FONTS names, is registered for this
/// process, so the list's Reddit Mono, JetBrains Mono ... work without being installed (windows/src/gfx.hpp loadFontFolder).
enum BundledFonts {
  private(set) static var registered: [String] = []
  static func register() {
    var dirs: [URL] = []
    let root = (NSApp.delegate as? AppDelegate)?.options.assets ?? ""
    if !root.isEmpty { dirs.append(URL(fileURLWithPath: root).appendingPathComponent("assets/fonts")) }
    if let r = Bundle.main.resourceURL { dirs += [r.appendingPathComponent("assets/fonts"), r.appendingPathComponent("fonts"), r.appendingPathComponent("Fonts")] }
    if let e = Bundle.main.executableURL?.deletingLastPathComponent() { dirs.append(e.appendingPathComponent("fonts")) }
    if let o = ProcessInfo.processInfo.environment["CLAUDE_DECK_FONTS"], !o.isEmpty { dirs.append(URL(fileURLWithPath: o)) }
    var seen = Set<String>()
    for d in dirs where seen.insert(d.standardizedFileURL.path).inserted {
      guard let walk = FileManager.default.enumerator(at: d, includingPropertiesForKeys: nil) else { continue }   // each family in its own folder
      for case let f as URL in walk where ["ttf", "otf", "ttc"].contains(f.pathExtension.lowercased()) {
        var err: Unmanaged<CFError>?
        // VERIFY: CTFontManagerRegisterFontsForURL(_:_:_:) with .process, and a font registered twice answering false (ignored)
        if CTFontManagerRegisterFontsForURL(f as CFURL, .process, &err) { registered.append(f.lastPathComponent) }
      }
    }
  }
  /// a family the terminal can use now (bundled or installed)
  static func has(_ family: String) -> Bool { NSFontManager.shared.availableMembers(ofFontFamily: family) != nil }
}

final class SettingsExtras: NSObject {
  // ------------------------------------------------------------------------------------------------ state
  weak var panel: SettingsPanel?
  var ctx: DeckPanelContext?
  var width: CGFloat = 532
  weak var stack: NSStackView?
  weak var acctStack: NSStackView?
  var installed = false, providersSent = false, rulesSent = false, agyFound = false
  var codexFound = false, grokFound = false, effortLookInstalled = false
  // release 41 (feat/agent-accounts): Codex's and Grok's accounts are rows (getSettings codexAccounts / grokAccounts: the deck keeps
  // them as rows), and each account's remote control (getSettings accountRemote)
  var codexRows = false, grokRows = false, remoteSent = false, accountRemote: JSONObject = [:]
  /// the kinds whose new-line boxes are shown (Save sends only those; the deck keeps another kind's as it was)
  var newlineKinds: [String] = []
  var versionLine = "", deckBuildSent = ""
  var sleepShown = false, sleepHintText = ""
  // release 41, "any AI": Claude Code on this computer (getSettings claudeFound; missing = true), where each of the four
  // programs was looked for and found (getSettings programs), and Claude's own rows taken out of the panel's sections
  var claudeFound = true, programsSent = false, programs: JSONObject = [:]
  var claudeRows: [NSView] = []
  // Providers > Deck skills: the deck's answer to deckSkills / installDeckSkills, the sentence under the button, a click in flight
  var skillsBox = NSStackView(), skillsInfo: JSONObject = [:], skillsSaid = "", skillsBusy = false
  /// skill drafts (0.9.12; core/deck/skilldrafts.hpp, `skillsInfo.drafts`): the answer of the last Read / Install / Discard, one
  /// being carried out, and the hashes of the drafts whose text was opened from here (Install is offered for those only)
  var draftSaid = "", draftBusy = false, draftRead = Set<String>()
  /// Terminal > Triggers (0.9.17; settings.hpp "Triggers", core/deck/deck_more.cpp triggersView): the deck's named switches, a row
  /// each with the deck's own line. Live: each button is a call to the deck, never part of Save. The deck's last answer (nil =
  /// not told yet, or a deck of an earlier build: the block stays hidden), the rows' own box (painted anew when the answer is
  /// another), the box a new one is named in, the sentence under it. Asked when the panel opens, after each click, and every
  /// 5 s while the panel is open. UNBUILT, UNTESTED on a Mac.
  var trigBox = NSStackView(), trigRows = NSStackView(), trigInfo: JSONObject? = nil, trigSaid = ""
  var trigField: NSTextField? = nil, trigSaidLabel: NSTextField? = nil
  private var trigTimer: Timer?
  /// 0.9.14: the list is asked for again every 20 s while the panel is open (the deck looks for drafts that often), and
  /// painted anew when what it says of the skills or the drafts has changed
  private var skillsTimer: Timer?
  deinit { skillsTimer?.invalidate(); trigTimer?.invalidate() }
  private static func skillsSig(_ o: JSONObject) -> Data {
    let part: [String: Any] = ["available": o["available"] ?? false, "lines": o["lines"] ?? [], "drafts": o["drafts"] ?? []]
    return (try? JSONSerialization.data(withJSONObject: part, options: [.sortedKeys])) ?? Data()
  }
  private func reloadSkills() {
    guard !skillsBusy, !draftBusy, let c = ctx else { return }
    c.conn.call("deckSkills", []) { [weak self] r in
      guard let self = self, !self.skillsBusy, !self.draftBusy, case .success(let v) = r, let o = v as? JSONObject else { return }
      if SettingsExtras.skillsSig(o) == SettingsExtras.skillsSig(self.skillsInfo) { return }
      self.skillsInfo = o; self.paintSkills()
    }
  }
  /// my own controls, under the Windows ids (the panel's own are in its `checks` / `selects` / `fields`)
  var checks: [String: NSButton] = [:], fields: [String: NSTextField] = [:], pops: [String: NSPopUpButton] = [:]
  var btns: [String: NSButton] = [:]                      // set-btn zones: toolhide-up:<id>, acct-add-gem, rule-add, acct-why:<n> ...
  var folds: [String: NSButton] = [:]
  var tableRows: [SettingsAcctRow] = []
  var toolHide: [String] = []
  private var toolBody = NSStackView()
  private var actions: [SettingsAction] = []
  static var openFolds: Set<String> = []                  // kept between opens, as the page's <details> is (settings.hpp m.folds)
  // SettingsRules.swift's state (stored properties cannot live in an extension)
  var ruleRows: [SettingsRuleRow] = []
  var rulesStack = NSStackView()
  var ruleFeatures: [JSONObject] = []
  var accountWhy: JSONObject = [:]
  var ruleOwn: [String] = []
  var labelRows: [SettingsLabelRow] = []
  // the two blocks of the person's own tiles (OwnTiles.swift), only in a window of this Mac's own deck
  var own: OwnSettings?

  static let accountsHint = "One row per account of every provider. Claude: the keyword(s) you type to run it, its config folder, and the short label shown in the sidebar; saving writes the alias file that userswitch reads too. Gemini: one row per Google account's own agy install (its agy if it has its own, and its home folder; both blank = the agy the deck found, in your own home). Codex and Grok: one row per sign-in, each its own folder (Codex's CODEX_HOME, Grok's GROK_HOME; blank = ~/.codex or ~/.grok). Every account gets its own new-session square, in this table's order (the arrows move a row). Sign in from the row's button; a Claude account's email appears after."

  // ------------------------------------------------------------------------------------------------ tool hide (ui.hpp)
  /// ui.hpp toolHideNames: the bottom icons that can leave the narrow sidebar, in the default order (the first goes first)
  static let toolHideNames: [(id: String, word: String, label: String)] = [
    ("sendmany-btn", "send", "Send to sessions"), ("moveall-btn", "move", "Move sessions"), ("drive-btn", "drive", "Who drives the size"),
    ("restart-btn", "restart", "Restart when quiet"), ("groups-btn", "groups", "Groups"), ("msgs-btn", "messages", "Messages"),
    ("bars-btn", "bars", "Usage bars"), ("search-btn", "search", "Search")]
  /// every icon exactly once: the given ones first (unknown and repeated dropped), then the rest in the default order
  static func toolHideClean(_ given: [String]) -> [String] {
    var out: [String] = []
    for g0 in given {
      let g = g0.lowercased()
      for n in toolHideNames {
        let bare = String(n.id.dropLast(4))
        if (g == n.word || g == n.id || g == bare) && !out.contains(n.id) { out.append(n.id) }
      }
    }
    for n in toolHideNames where !out.contains(n.id) { out.append(n.id) }
    return out
  }
  static func toolHideWords(_ ids: [String]) -> [String] { toolHideClean(ids).compactMap { id in toolHideNames.first { $0.id == id }?.word } }
  /// this Mac's own order (config.json toolHideOrder on Windows): UserDefaults `toolHideOrder`, as words. THE SIDEBAR DOES NOT READ IT
  /// YET: its tool row is a fixed stack with no "…" menu (audit row "Narrow sidebar", needs SidebarView.swift).
  static var toolHideOrder: [String] { toolHideClean(UserDefaults.standard.stringArray(forKey: "toolHideOrder") ?? []) }

  // ------------------------------------------------------------------------------------------------ the tile buttons (50-settings.js TILE_BUTTONS)
  static let tileButtons: [(id: String, name: String, shows: String, icon: Bool, on: Bool)] = [
    ("move", "Move to another account", "\u{21AA} vv (the account)", false, true), ("refresh", "Refresh (restart the process, resume)", "refresh", false, true),
    ("close", "Close (Remove once it ended)", "", true, true), ("sleep", "Sleep", "", true, false),
    ("special", "Special prompt (next turn, at a time, recurring, on a trigger)", "special", false, false),
    ("wake", "Wake (a sleeping session)", "wake", false, true), ("resume", "Resume (a session that ended)", "resume", false, true),
    ("bringHere", "Bring it here (a session open in another window)", "bring it here", false, true), ("restart", "Restart (a terminal that ended)", "restart", false, true),
    ("reload", "Reload (a cloud session's page)", "reload", false, true), ("browser", "Open in the browser (a cloud session)", "browser", false, true),
    ("retry", "Retry (a cloud session that did not start)", "retry", false, true)]
  static let tileLabelMax = 24                            // index.html .tb-label maxlength

  // ------------------------------------------------------------------------------------------------ small views
  private func wrapped(_ l: NSTextField) {
    l.isEditable = false; l.isSelectable = false; l.isBordered = false; l.drawsBackground = false
    l.lineBreakMode = .byWordWrapping; l.cell?.wraps = true; l.cell?.isScrollable = false; l.maximumNumberOfLines = 0
    l.preferredMaxLayoutWidth = width
  }
  func hint(_ t: String) -> NSTextField {
    let l = SettingsClickLabel(frame: .zero); l.stringValue = t; wrapped(l); l.font = Theme.subFont; l.textColor = Theme.rgb(0x8c8c8c); return l
  }
  func h3(_ t: String) -> NSTextField {
    let l = NSTextField(labelWithString: t.uppercased()); l.font = NSFont.systemFont(ofSize: 11, weight: .semibold); l.textColor = Theme.rgb(0xb4b4b4); return l
  }
  func subhead(_ t: String) -> NSTextField {
    let l = NSTextField(labelWithString: t); l.font = NSFont.systemFont(ofSize: 11, weight: .semibold); l.textColor = Theme.fgDim; return l
  }
  func label(_ t: String, width w: CGFloat = 0) -> SettingsClickLabel {
    let l = SettingsClickLabel(frame: .zero); l.stringValue = t; wrapped(l); if w > 0 { l.preferredMaxLayoutWidth = w }
    l.font = Theme.menuFont; l.textColor = Theme.fg; return l
  }
  func hrow(_ views: [NSView], spacing: CGFloat = 6) -> NSStackView {
    let r = NSStackView(views: views); r.orientation = .horizontal; r.spacing = spacing; r.alignment = .centerY; return r
  }
  func edit(_ id: String?, _ value: String, placeholder: String = "", w: CGFloat = 0) -> NSTextField {
    let f = NSTextField(string: value); f.font = Theme.menuFont; f.placeholderString = placeholder
    f.delegate = panel                                    // Esc in a box closes the panel (SettingsPanel.control(_:textView:doCommandBy:))
    if w > 0 { f.widthAnchor.constraint(equalToConstant: w).isActive = true }
    if let id = id { fields[id] = f }
    return f
  }
  func smallButton(_ title: String, id: String? = nil, tip: String = "", _ run: @escaping () -> Void) -> NSButton {
    let a = SettingsAction(run); actions.append(a)
    let b = NSButton(title: title, target: a, action: #selector(SettingsAction.fire)); b.bezelStyle = .rounded; b.controlSize = .small
    b.font = NSFont.systemFont(ofSize: 11); if !tip.isEmpty { b.toolTip = tip }
    if let id = id { btns[id] = b }
    return b
  }
  func popup(_ items: [(String, String)], selected: String, width w: CGFloat = 0, onChange: (() -> Void)? = nil) -> NSPopUpButton {
    let p = NSPopUpButton(frame: .zero, pullsDown: false); p.font = Theme.menuFont
    for (v, t) in items { p.addItem(withTitle: t); p.lastItem?.representedObject = v }
    if let i = items.firstIndex(where: { $0.0 == selected }) { p.selectItem(at: i) }
    if w > 0 { p.widthAnchor.constraint(equalToConstant: w).isActive = true }
    if let f = onChange { let a = SettingsAction(f); actions.append(a); p.target = a; p.action = #selector(SettingsAction.fire) }
    return p
  }
  /// .field.check: the box, then its words (the words tick the box too)
  func checkRow(_ text: String, _ id: String, _ value: Bool, tip: String = "") -> NSStackView {
    let b = NSButton(checkboxWithTitle: "", target: nil, action: nil); b.state = value ? .on : .off
    let l = label(text, width: width - 26)
    l.onClick = { [weak b] in guard let b = b, b.isEnabled else { return }; b.state = b.state == .on ? .off : .on; b.sendAction(b.action, to: b.target) }
    let row = hrow([b, l]); row.alignment = .top
    if !tip.isEmpty { row.toolTip = tip; l.toolTip = tip; b.toolTip = tip }
    checks[id] = b
    return row
  }
  func textRow(_ text: String, _ id: String, _ value: String, placeholder: String = "") -> NSStackView {
    let f = edit(id, value, placeholder: placeholder); f.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let row = hrow([label(text, width: width * 0.4), f]); row.distribution = .fill
    return row
  }
  /// a folding section (<details class="set-fold">): the summary line, then the body while it is open; open or shut is kept between opens
  func fold(_ id: String, _ title: String, _ body: NSView) -> NSView {
    let b = NSButton(title: "", target: nil, action: nil); b.isBordered = false; b.alignment = .left
    func paint() {
      let open = SettingsExtras.openFolds.contains(id)
      b.attributedTitle = NSAttributedString(string: (open ? "\u{25BE} " : "\u{25B8} ") + title, attributes: [.font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: Theme.fg])
      body.isHidden = !open
    }
    let a = SettingsAction { if SettingsExtras.openFolds.contains(id) { SettingsExtras.openFolds.remove(id) } else { SettingsExtras.openFolds.insert(id) }; paint() }
    actions.append(a); b.target = a; b.action = #selector(SettingsAction.fire)
    folds[id] = b
    let v = NSStackView(views: [b, body]); v.orientation = .vertical; v.alignment = .leading; v.spacing = 4
    body.widthAnchor.constraint(equalTo: v.widthAnchor).isActive = true
    paint()
    return v
  }

  // ------------------------------------------------------------------------------------------------ placing blocks in the panel's stack
  /// puts `views` after `anchor` (the end of the stack when nil); a row is as wide as the body, like the panel's own addRow.
  /// Returns the last view placed, so the next block can follow it.
  @discardableResult
  private func place(_ views: [NSView], after anchor: NSView?, in st: NSStackView, rows: Bool = true) -> NSView? {
    var idx = (anchor.flatMap { st.arrangedSubviews.firstIndex(of: $0) } ?? (st.arrangedSubviews.count - 1)) + 1
    var last = anchor
    for v in views {
      st.insertArrangedSubview(v, at: idx)
      if rows && !(v is NSTextField) { v.widthAnchor.constraint(equalTo: st.widthAnchor, constant: -28).isActive = true }
      idx += 1; last = v
    }
    return last
  }
  /// a heading with the panel's spacing before it
  private func heading(_ v: NSView, after anchor: NSView?, in st: NSStackView, gap: CGFloat) -> NSView? {
    let last = place([v], after: anchor, in: st, rows: false)
    if let a = anchor { st.setCustomSpacing(gap, after: a) }
    return last
  }

  // ------------------------------------------------------------------------------------------------ install (Settings.swift's `build`, last line)
  func install(panel: SettingsPanel, settings s: JSONObject, stack st: NSStackView, acctStack at: NSStackView, width w: CGFloat, ctx c: DeckPanelContext) {
    self.panel = panel; ctx = c; width = w; stack = st; acctStack = at
    checks = [:]; fields = [:]; pops = [:]; btns = [:]; folds = [:]; tableRows = []; actions = []; ruleRows = []; labelRows = []
    providersSent = s["providers"] is [Any]; rulesSent = s["accountRules"] is [Any]
    agyFound = (s["agyFound"] as? Bool) ?? ((s["agyFound"] as? NSNumber)?.boolValue ?? false)
    codexFound = s.bool("codexFound"); grokFound = s.bool("grokFound"); effortLookInstalled = false
    codexRows = s["codexAccounts"] is [Any]; grokRows = s["grokAccounts"] is [Any]
    remoteSent = s["accountRemote"] is JSONObject; accountRemote = s.obj("accountRemote")
    claudeFound = (s["claudeFound"] as? Bool) ?? ((s["claudeFound"] as? NSNumber)?.boolValue ?? true)
    programsSent = s["programs"] is JSONObject; programs = s.obj("programs")
    claudeRows = takeClaudeRows(st, panel)
    sleepSection(st, panel)
    toolHide = SettingsExtras.toolHideOrder

    // -- Accounts: the hint says every provider now; the Claude rows get a provider cell and arrows; Gemini rows join them
    if let h = st.arrangedSubviews.compactMap({ $0 as? NSTextField }).first(where: { $0.stringValue.hasPrefix("One row per Claude account") }) { h.stringValue = SettingsExtras.accountsHint }
    let all = s.arr("allAccountRows").compactMap { $0 as? JSONObject }
    var claudeInfo = all.filter { $0.str("provider").isEmpty || $0.str("provider") == "claude" }
    if all.isEmpty {                                       // a deck of an earlier build: its Claude rows only (no Gemini rows: its agy block has no table)
      claudeInfo = s.arr("accountRows").compactMap { $0 as? JSONObject }.map { r in
        ["id": r.str("id"), "command": r.arr("keywords").compactMap { $0 as? String }.joined(separator: ", ")] as JSONObject }
    }
    var used = Set<Int>()
    for v in at.arrangedSubviews {
      guard let row = v as? NSStackView, let kw = row.arrangedSubviews.first as? NSTextField else { continue }
      var k = claudeInfo.indices.first { !used.contains($0) && claudeInfo[$0].str("command") == kw.stringValue }
      if k == nil { k = claudeInfo.indices.first { !used.contains($0) } }
      if let k = k { used.insert(k) }
      let r = SettingsAcctRow(view: row, provider: "claude", id: k.map { claudeInfo[$0].str("id") } ?? "", fixed: false)
      r.kw = kw; r.dir = row.arrangedSubviews.count > 1 ? row.arrangedSubviews[1] as? NSTextField : nil
      r.label = row.arrangedSubviews.count > 2 ? row.arrangedSubviews[2] as? NSTextField : nil
      r.login = row.arrangedSubviews.count > 3 ? row.arrangedSubviews[3] as? NSButton : nil
      r.rm = row.arrangedSubviews.last as? NSButton
      row.insertArrangedSubview(providerCell("Claude"), at: 0)
      addArrows(r)
      tableRows.append(r)
    }
    // the other providers' rows, in the table's order among the Claude rows: Gemini's (while agy is found), Codex's and Grok's
    // (while found, from a deck that keeps them as rows; 2026-12-17)
    var claudeSeen = 0, inserted = 0
    for a in all {
      let p = a.str("provider")
      if p.isEmpty || p == "claude" { claudeSeen += 1; continue }
      let r: SettingsAcctRow
      if p == "gemini" && agyFound { r = geminiRow(a) }
      else if (p == "codex" && codexFound && codexRows) || (p == "grok" && grokFound && grokRows) { r = agentRow(a) }
      else { continue }
      let pos = min(claudeSeen + inserted, at.arrangedSubviews.count)
      at.insertArrangedSubview(r.view, at: pos)
      r.view.widthAnchor.constraint(equalTo: at.widthAnchor).isActive = true
      tableRows.append(r); inserted += 1
    }
    if remoteSent {                                                       // each saved row's remote control (settings.hpp :586)
      for r in rowsInOrder() where !r.id.isEmpty { r.remote = accountRemote.str(r.provider + ":" + r.id); addRc(r) }
    }

    // -- after the Accounts block, before "Tiles": + add Gemini account, the rules, Providers
    let tiles = st.arrangedSubviews.first { ($0 as? NSTextField)?.stringValue == "TILES" }
    var cur: NSView? = nil
    if let t = tiles, let i = st.arrangedSubviews.firstIndex(of: t), i > 0 { cur = st.arrangedSubviews[i - 1] }
    var adds: [NSView] = []
    if agyFound {
      adds.append(smallButton("+ add Gemini account", id: "acct-add-gem", tip: "A Google account with its own agy install: its agy (blank = the one found) and its home folder") { [weak self] in self?.addGemini() })
    }
    if codexFound && codexRows {                                          // release 41: a second Codex login is a folder of its own
      adds.append(smallButton("+ add Codex account", id: "acct-add-codex", tip: "Another Codex login: a folder of its own (its CODEX_HOME); sign in from its row after saving") { [weak self] in self?.addAgent("codex") })
    }
    if grokFound && grokRows {
      adds.append(smallButton("+ add Grok account", id: "acct-add-grok", tip: "Another Grok login: a folder of its own (its GROK_HOME); sign in from its row after saving") { [weak self] in self?.addAgent("grok") })
    }
    if !adds.isEmpty { cur = place([hrow(adds)], after: cur, in: st, rows: false) }
    if rulesSent { cur = place(rulesSection(s), after: cur, in: st) }
    if providersSent || agyFound || codexFound || grokFound || programsSent || !claudeRows.isEmpty || !promptsDir.isEmpty {
      cur = heading(h3("Providers"), after: cur, in: st, gap: 16)
      cur = place(providersBlock(s), after: cur, in: st)
    }
    // -- Providers > Deck skills (settings.hpp 674-682): what is installed is asked apart, once the panel is open (the deck reads a
    //    hundred small files for it, on its worker); a deck that ships none, or an earlier one ("unknown action"), shows nothing
    skillsBox = NSStackView(); skillsBox.orientation = .vertical; skillsBox.alignment = .leading; skillsBox.spacing = 4
    skillsInfo = [:]; skillsSaid = ""; skillsBusy = false
    cur = place([skillsBox], after: cur, in: st)
    paintSkills()
    c.conn.call("deckSkills", []) { [weak self] r in
      guard let self = self, case .success(let v) = r, let o = v as? JSONObject else { return }
      self.skillsInfo = o; self.paintSkills()
    }
    skillsTimer?.invalidate()
    if !TestHooks.active {                                   // (a test's panel is asked once: its dumps must not move under it)
      skillsTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.reloadSkills() }
    }

    // -- Terminal > Triggers (0.9.17; settings.hpp "Triggers"): under the hint of "Claude models of your own", TERMINAL's last
    //    row. Asked apart and live: its buttons are calls to the deck, never part of Save. A deck of an earlier build does not
    //    know the call, and the block stays hidden
    trigBox = NSStackView(); trigBox.orientation = .vertical; trigBox.alignment = .leading; trigBox.spacing = 4
    trigRows = NSStackView(); trigRows.orientation = .vertical; trigRows.alignment = .leading; trigRows.spacing = 4
    trigInfo = nil; trigSaid = ""; trigField = nil; trigSaidLabel = nil
    trigTimer?.invalidate()
    var modelsRow: NSView? = panel.fields["set-claude-models"]
    while let v = modelsRow, v.superview !== st { modelsRow = v.superview }
    if let mr = modelsRow, let mi = st.arrangedSubviews.firstIndex(of: mr), mi + 1 < st.arrangedSubviews.count {
      let f = edit("trig-new", "", placeholder: "a new trigger's name", w: 240)
      f.cell?.sendsActionOnEndEditing = false                // (Return in the box adds it; leaving the box does not)
      f.target = self; f.action = #selector(trigAddFired(_:))
      trigField = f
      let said = hint(""); said.textColor = Theme.rgb(0xb4b4b4); said.isHidden = true; trigSaidLabel = said
      trigBox.addArrangedSubview(subhead("Triggers"))
      trigBox.addArrangedSubview(trigRows)
      trigRows.widthAnchor.constraint(equalTo: trigBox.widthAnchor).isActive = true
      trigBox.addArrangedSubview(hrow([f, smallButton("Add", id: "trig-add", tip: "A new trigger, off") { [weak self] in self?.trigAdd() }]))
      trigBox.addArrangedSubview(said)
      trigBox.addArrangedSubview(hint("A trigger is a named switch the deck keeps. A special prompt of the kind Triggered (a tile's menu: Special prompt\u{2026}) waits for one and is typed each time it turns on. A session turns one on with deck-trigger, and Turn on here does the same: the prompts that wait for it are typed. Turn off types nothing; the prompts are typed again the next time it turns on. Remove takes the name away; a prompt that named it stays on its tile. These buttons act at once, without Save."))
      place([trigBox], after: st.arrangedSubviews[mi + 1], in: st)
      paintTriggers()
      askTriggers()
      if !TestHooks.active {                                 // (a test's panel is asked at its opening and after its own clicks only)
        trigTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.askTriggers() }
      }
    }

    // -- Tiles: the per-level effort look right after "Effort level shown as" (at the end when that row is not found)
    place([fold("set-effortlook", "Effort levels, one by one", effortLookBody(s))], after: panel.selects["set-effort"]?.superview, in: st)
    effortLookInstalled = true
    // -- Tiles: the narrow-sidebar order after "Sidebar on the", the tile buttons after the state-line hint
    if let sideRow = panel.selects["set-side"]?.superview {
      place([fold("set-toolhide", "Narrow sidebar: order in which the bottom icons hide", toolHideBody())], after: sideRow, in: st)
    }
    if let sRow = panel.checks["set-state-line"]?.superview, let i = st.arrangedSubviews.firstIndex(of: sRow), i + 1 < st.arrangedSubviews.count {
      place([fold("set-tb", "Tile buttons", tileButtonsBody(s))], after: st.arrangedSubviews[i + 1], in: st)
    }
    // -- Layout: the Shift tap after the F11 / F12 hint
    // (settings.hpp 806, the Windows words; on a Mac the zoom key is Cmd+Shift+Enter. Placed at the end of the form when the anchor row
    //  is not found, so Save never sends `false` for a box that is not there)
    let shiftOn = (s["shiftTapZoom"] as? Bool) ?? ((s["shiftTapZoom"] as? NSNumber)?.boolValue ?? false)
    let shiftRow = checkRow("A tap of Shift alone zooms, as the zoom key does", "set-shift-zoom", shiftOn,
                            tip: "Shift pressed and let go within 300 ms with nothing else: Ctrl, Option, Cmd, a key, a click or the wheel in between, a text box, a panel or Sticky Keys make it no tap")
    if let eRow = panel.checks["set-step-esc"]?.superview, let i = st.arrangedSubviews.firstIndex(of: eRow), i + 1 < st.arrangedSubviews.count {
      place([shiftRow], after: st.arrangedSubviews[i + 1], in: st)
    } else { place([shiftRow], after: nil, in: st) }
    // -- Layout: start at sign-in (LoginItem.swift, audit B13), after "Away after"; acts at once, never sent with Save
    let login = checkRow(LoginItem.text, "set-mac-login", LoginItem.isOn, tip: LoginItem.tip)
    if let b = checks["set-mac-login"] { b.target = self; b.action = #selector(loginToggled(_:)); b.isEnabled = LoginItem.inBundle }
    var awayRow: NSView? = panel.fields["set-away"]
    while let v = awayRow, v.superview !== st { awayRow = v.superview }
    // ...and who drives a pane's size on a remote desk (Driver.sizedElsewhere), this Mac's own, at once, never sent with Save
    let follow = checkRow(Driver.followText, "set-mac-sizeby", Driver.followsDriver, tip: Driver.followTip)
    if let b = checks["set-mac-sizeby"] { b.target = self; b.action = #selector(sizeByToggled(_:)) }
    // ...and a session another screen sizes: its text shrunk until that screen's rows fit the pane (PaneFit.swift), likewise
    let fontFit = checkRow(PaneFit.text, "set-mac-fontfit", PaneFit.on, tip: PaneFit.tip)
    if let b = checks["set-mac-fontfit"] { b.target = self; b.action = #selector(fontFitToggled(_:)) }
    // ...and one deck at a time with the Electron deck (OneDeck.swift): from the next start
    let oneDeck = checkRow(OneDeck.text, "set-mac-onedeck", OneDeck.on, tip: OneDeck.tip)
    if let b = checks["set-mac-onedeck"] { b.target = self; b.action = #selector(oneDeckToggled(_:)) }
    // ...and looking for a newer version by itself (Updater.swift); the palette's "Check for updates" needs no setting
    let autoUpdate = checkRow(Updater.text, "set-mac-autoupdate", Updater.auto, tip: Updater.tip)
    if let b = checks["set-mac-autoupdate"] { b.target = self; b.action = #selector(autoUpdateToggled(_:)); b.isEnabled = Updater.available }
    place([login, follow, fontFit, oneDeck, autoUpdate], after: awayRow, in: st)
    // -- Tiles, last (before LAYOUT): "Copy a selection even when the program does not" (release 41, settings.hpp :954), this Mac's
    //    own (UserDefaults copyWhenProgramDoesNot, ProgramDrag.swift): a box per kind, kept by Save, never in the deck's payload
    if let lay = st.arrangedSubviews.first(where: { ($0 as? NSTextField)?.stringValue == "LAYOUT" }), let li = st.arrangedSubviews.firstIndex(of: lay), li > 0 {
      var v: [NSView] = [hint("Copy a selection even when the program does not. In a tile whose program takes the mouse (its full-screen view), a drag is the program's to select and copy. Ticked, the deck copies what you dragged across when the program did not: never over a copy it made, never when the screen moved under the drag, never a key. This Mac's own.")]
      for (k, words) in [("claude", "Claude Code tiles (Claude Code copies by itself)"), ("agy", "Gemini tiles"), ("codex", "Codex tiles"), ("grok", "Grok tiles")] {
        v.append(checkRow(words, "set-copyany-" + k, ProgramDrag.on(k)))
      }
      place(v, after: st.arrangedSubviews[li - 1], in: st)
    }
    // -- Tiles, after those: this computer's own web pages and programs, two folds (OwnTiles.swift). Only for this Mac's
    //    own deck: a remote deck's lists are not sent here and must not be written from here
    own = nil
    if c.conn.isLocal {
      let o = OwnSettings(extras: self, settings: s)
      own = o
      if let lay = st.arrangedSubviews.first(where: { ($0 as? NSTextField)?.stringValue == "LAYOUT" }), let li = st.arrangedSubviews.firstIndex(of: lay), li > 0 {
        place(o.blocks(), after: st.arrangedSubviews[li - 1], in: st)
      } else { place(o.blocks(), after: nil, in: st) }
    }
    // -- the version, last in the panel (release 41: "Flight Deck 0.9.0, build <tag>"; AppVersion.swift), selectable
    let ver = hint(AppVersion.aboutLine(s)); ver.isSelectable = true; versionLine = ver.stringValue   // (a remote deck of another build: both)
    deckBuildSent = s.str("deckBuild")
    place([ver], after: nil, in: st)
    // -- Terminal: the bundled fonts are in the list now
    if !BundledFonts.registered.isEmpty, let h = st.arrangedSubviews.compactMap({ $0 as? NSTextField }).first(where: { $0.stringValue.hasPrefix("Any font installed on this Mac works.") }) {
      h.stringValue = "Any font installed on this Mac works, and the deck's own are bundled (\(BundledFonts.registered.count) font files). Blank = Cascadia Mono if installed, else SF Mono, Menlo or Monaco."
    }
    installed = true
  }

  // ------------------------------------------------------------------------------------------------ the account table
  private func providerCell(_ t: String) -> NSTextField {
    let l = NSTextField(labelWithString: t); l.font = NSFont.systemFont(ofSize: 11); l.textColor = Theme.fgDim
    l.widthAnchor.constraint(equalToConstant: 48).isActive = true
    l.identifier = NSUserInterfaceItemIdentifier("acct-prov")
    return l
  }
  private func addArrows(_ r: SettingsAcctRow) {
    let up = smallButton("\u{25B2}", tip: "Move this row up (the squares follow the table's order)") { [weak self, weak r] in if let r = r { self?.moveRow(r, by: -1) } }
    let down = smallButton("\u{25BC}", tip: "Move this row down") { [weak self, weak r] in if let r = r { self?.moveRow(r, by: 1) } }
    r.up = up; r.down = down
    r.view.addArrangedSubview(up); r.view.addArrangedSubview(down)
  }
  /// the rows still in the table, top to bottom (a row removed by its × is gone from the stack; a Claude row added by the panel's
  /// own "+ add account" is wrapped here, without arrows)
  func rowsInOrder() -> [SettingsAcctRow] {
    guard let at = acctStack else { return [] }
    var out: [SettingsAcctRow] = []
    for v in at.arrangedSubviews {
      if let r = tableRows.first(where: { $0.view === v }) { out.append(r); continue }
      guard let row = v as? NSStackView, let kw = row.arrangedSubviews.first as? NSTextField else { continue }
      let r = SettingsAcctRow(view: row, provider: "claude", id: "", fixed: false)
      r.kw = kw; r.dir = row.arrangedSubviews.count > 1 ? row.arrangedSubviews[1] as? NSTextField : nil
      r.label = row.arrangedSubviews.count > 2 ? row.arrangedSubviews[2] as? NSTextField : nil
      tableRows.append(r); out.append(r)
    }
    return out
  }
  private func moveRow(_ r: SettingsAcctRow, by d: Int) {
    guard let at = acctStack, let i = at.arrangedSubviews.firstIndex(of: r.view) else { return }
    let j = i + d
    guard j >= 0, j < at.arrangedSubviews.count else { return }
    at.removeArrangedSubview(r.view); r.view.removeFromSuperview()
    at.insertArrangedSubview(r.view, at: j)
    r.view.widthAnchor.constraint(equalTo: at.widthAnchor).isActive = true
    if TestHooks.active { TestHooks.note("account order: " + rowsInOrder().map { $0.provider + ":" + ($0.id.isEmpty ? "(new)" : $0.id) }.joined(separator: " ")) }
  }
  private func addGemini() {
    guard let at = acctStack else { return }
    let r = geminiRow(["provider": "gemini", "id": NSNull(), "command": "", "dir": "", "label": "", "fixed": false])
    at.addArrangedSubview(r.view)
    r.view.widthAnchor.constraint(equalTo: at.widthAnchor).isActive = true
    tableRows.append(r)
  }
  /// a Codex or Grok row (settings.hpp :577, 2026-12-17): provider | "the one found" (one program for every account) | its folder
  /// (CODEX_HOME / GROK_HOME; blank = the program's own default) | label | sign in | × ▲ ▼
  private func agentRow(_ a: JSONObject) -> SettingsAcctRow {
    let p = a.str("provider"), id = a.str("id")
    let r = SettingsAcctRow(view: NSStackView(), provider: p, id: id, fixed: false)
    let found = NSTextField(labelWithString: "the one found"); found.font = NSFont.systemFont(ofSize: 11); found.textColor = Theme.fgDim
    found.widthAnchor.constraint(equalToConstant: 120).isActive = true
    let dir = edit(nil, a.str("dir"), placeholder: p == "codex" ? "its CODEX_HOME (blank = ~/.codex)" : "its GROK_HOME (blank = ~/.grok)")
    dir.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let lb = edit(nil, a.str("label"), placeholder: "label", w: 56)
    r.dir = dir; r.label = lb
    var views: [NSView] = [providerCell(p == "codex" ? "Codex" : "Grok"), found, dir, lb]
    if !id.isEmpty {
      // who is signed in (the row's `signed`: the email its sign-in file names, else "signed in"; 2026-12-22), then the
      // button: "sign in" while nobody is, "open" once somebody is - a session on that account either way
      let signed = a.str("signed")
      if !signed.isEmpty { let l = NSTextField(labelWithString: signed); l.font = NSFont.systemFont(ofSize: 11); l.textColor = Theme.fgDim; l.lineBreakMode = .byTruncatingMiddle; l.identifier = NSUserInterfaceItemIdentifier("acct-signed"); views.append(l) }
      let b = smallButton(signed.isEmpty ? "sign in" : "open", tip: "Opens a \(p == "codex" ? "Codex" : "Grok") session under this account: the program's own sign-in runs in the tile") { [weak self, weak r] in guard let r = r else { return }; self?.signIn(r) }
      r.login = b; views.append(b)
    } else { let l = NSTextField(labelWithString: "save, then sign in"); l.font = NSFont.systemFont(ofSize: 11); l.textColor = Theme.fgDim; views.append(l) }
    let v = r.view; v.orientation = .horizontal; v.spacing = 6; v.alignment = .centerY; v.distribution = .fill
    for x in views { v.addArrangedSubview(x) }
    let rm = smallButton("\u{00D7}", tip: "Remove this account from the list (its folder is left alone)") { [weak self, weak r] in
      guard let self = self, let r = r, let at = self.acctStack else { return }
      at.removeArrangedSubview(r.view); r.view.removeFromSuperview(); self.tableRows.removeAll { $0 === r }
    }
    rm.contentTintColor = Theme.danger; r.rm = rm; v.addArrangedSubview(rm)
    addArrows(r)
    return r
  }
  private func addAgent(_ p: String) {
    guard let at = acctStack else { return }
    let r = agentRow(["provider": p, "id": NSNull(), "dir": "", "label": ""])
    at.addArrangedSubview(r.view)
    r.view.widthAnchor.constraint(equalTo: at.widthAnchor).isActive = true
    tableRows.append(r)
  }
  /// a saved row's remote control (settings.hpp :586; ui.hpp remoteChoices): "rc auto" -> "rc on" -> "rc off", what its provider
  /// can; Codex: "rc: computer" (its remote control is a service for the whole computer). Put before the row's sign in.
  private func addRc(_ r: SettingsAcctRow) {
    let key = "acct-rc:" + r.provider + ":" + r.id
    let cell: NSView
    if AgentAccounts.rowChoices(r.provider).isEmpty {
      let l = NSTextField(labelWithString: "rc: computer"); l.font = NSFont.systemFont(ofSize: 11); l.textColor = Theme.fgDim
      l.toolTip = AgentAccounts.codexNote; l.identifier = NSUserInterfaceItemIdentifier(key); cell = l
    } else {
      let b = smallButton(SettingsExtras.rcWords(r.remote), id: key, tip: "Remote control at every start of this account: as the program decides (auto), on or off. A tile's own choice (New / Refresh with or without remote control) wins.") { [weak r] in
        guard let r = r else { return }
        let cs = AgentAccounts.rowChoices(r.provider)
        let at = cs.firstIndex(of: r.remote) ?? 0
        r.remote = cs[(at + 1) % cs.count]
        (r.rc as? NSButton)?.title = SettingsExtras.rcWords(r.remote)
      }
      cell = b
    }
    r.rc = cell
    let anchor: NSView? = r.login ?? r.rm
    if let a = anchor, let i = r.view.arrangedSubviews.firstIndex(of: a) { r.view.insertArrangedSubview(cell, at: i) } else { r.view.addArrangedSubview(cell) }
  }
  static func rcWords(_ v: String) -> String { v == "on" ? "rc on" : v == "off" ? "rc off" : "rc auto" }
  /// a Gemini row: provider | its agy | its home folder | label | sign in | × ▲ ▼ (a fixed row: no boxes, no ×)
  private func geminiRow(_ a: JSONObject) -> SettingsAcctRow {
    let id = a.str("id"), fixed = a.bool("fixed"), who = a.str("who")
    var views: [NSView] = [providerCell("Gemini")]
    let r = SettingsAcctRow(view: NSStackView(), provider: "gemini", id: id, fixed: fixed)
    if fixed {
      for t in ["the one the deck found", "your home folder"] { let l = NSTextField(labelWithString: t); l.font = NSFont.systemFont(ofSize: 11); l.textColor = Theme.fgDim; views.append(l) }
    } else {
      let kw = edit(nil, a.str("command"), placeholder: "its agy (blank = the one found)", w: 120)
      let dir = edit(nil, a.str("dir"), placeholder: "its home folder"); dir.setContentHuggingPriority(.defaultLow, for: .horizontal)
      r.kw = kw; r.dir = dir; views += [kw, dir]
    }
    let lb = edit(nil, a.str("label"), placeholder: "label", w: 56); r.label = lb; views.append(lb)
    if !who.isEmpty { let l = NSTextField(labelWithString: who); l.font = NSFont.systemFont(ofSize: 11); l.textColor = Theme.fgDim; l.lineBreakMode = .byTruncatingMiddle; views.append(l) }
    else if !id.isEmpty {
      // who is signed in (the row's `signed`: the email its sign-in file names, else "signed in"; 2026-12-22), then the
      // button: "sign in" while nobody is, "open" once somebody is - a session on that account either way
      let signed = a.str("signed")
      if !signed.isEmpty { let l = NSTextField(labelWithString: signed); l.font = NSFont.systemFont(ofSize: 11); l.textColor = Theme.fgDim; l.lineBreakMode = .byTruncatingMiddle; l.identifier = NSUserInterfaceItemIdentifier("acct-signed"); views.append(l) }
      let b = smallButton(signed.isEmpty ? "sign in" : "open", tip: "Opens a Gemini session under this account so you can sign in") { [weak self, weak r] in guard let r = r else { return }; self?.signIn(r) }
      r.login = b; views.append(b)
    } else { let l = NSTextField(labelWithString: "save, then sign in"); l.font = NSFont.systemFont(ofSize: 11); l.textColor = Theme.fgDim; views.append(l) }
    let v = r.view; v.orientation = .horizontal; v.spacing = 6; v.alignment = .centerY; v.distribution = .fill
    for x in views { v.addArrangedSubview(x) }
    if !fixed {
      let rm = smallButton("\u{00D7}", tip: "Remove this account from the list (its folder is left alone)") { [weak self, weak r] in
        guard let self = self, let r = r, let at = self.acctStack else { return }
        at.removeArrangedSubview(r.view); r.view.removeFromSuperview(); self.tableRows.removeAll { $0 === r }
      }
      rm.contentTintColor = Theme.danger; r.rm = rm; v.addArrangedSubview(rm)
    }
    addArrows(r)
    return r
  }
  /// 50-settings.js / app.cpp acct-login: close Settings, a new session on that account (its agy install for Gemini)
  private func signIn(_ r: SettingsAcctRow) {
    var spec: JSONObject = ["kind": "agy"]
    if r.id != "default" { spec["agyAccount"] = r.id }
    if r.provider == "codex" || r.provider == "grok" { spec = AgentAccounts.spec(r.provider, r.id) }   // (its own sign-in: `codex login` / Grok's screen, in the tile)
    let c = ctx?.controller
    c?.closePanel(); c?.newTile(spec)
  }

  // ------------------------------------------------------------------------------------------------ Providers (50-settings.js paintAgySettings)
  @objc func sizeByToggled(_ b: NSButton) {
    UserDefaults.standard.set(b.state == .on, forKey: Driver.followKey)
    ctx?.controller?.relayout()
  }
  @objc func oneDeckToggled(_ b: NSButton) {
    UserDefaults.standard.set(b.state == .on, forKey: OneDeck.key)
    ctx?.controller?.note("One deck at a time: \(b.state == .on ? "on" : "off") from the next time this deck starts", seconds: 5)
  }
  @objc func autoUpdateToggled(_ b: NSButton) {
    UserDefaults.standard.set(b.state == .on, forKey: Updater.autoKey)
    let c = ctx?.controller
    Updater.autoChanged { [weak c] in c }
  }
  @objc func fontFitToggled(_ b: NSButton) {
    UserDefaults.standard.set(b.state == .on, forKey: PaneFit.key)
    ctx?.controller?.relayout()
  }
  @objc func loginToggled(_ b: NSButton) {
    if let why = LoginItem.set(b.state == .on) { ctx?.controller?.note(why, seconds: 6) }
    b.state = LoginItem.isOn ? .on : .off
  }
  /// where the person's own prompt files go (meta `promptsDir`, audit B9; settings.hpp:649): a deck of an earlier build sends none
  private var promptsDir: String { ctx?.meta.str("promptsDir") ?? "" }
  private var promptsLine = ""
  private func promptsHint(_ s: String) -> NSView { promptsLine = s; return hint(s) }
  private func providersBlock(_ s: JSONObject) -> [NSView] {
    var out: [NSView] = []
    if !promptsDir.isEmpty {
      out.append(promptsHint("Your own prompts (Pause, Resume, Prepare for compaction, End session): one file per prompt in \(promptsDir) (copy one from its defaults folder and edit it; delete it to go back). README.txt there lists them."))
    }
    func strip(_ v: Any?) -> String { (v as? [Any] ?? []).compactMap { $0 as? String }.joined(separator: " ") }
    // the new-line keys of a kind of AI (settings.hpp newlineBoxes, feat/keys-and-questions; settings.newlineKeys, a missing key = on)
    func newlineBoxes(_ kind: String, _ name: String) -> [NSView] {
      let e = s.obj("newlineKeys").obj(kind)
      var v: [NSView] = [checkRow("Shift+Enter makes a new line (off: Shift+Enter sends the prompt, as Enter does)", "set-nl-shift:" + kind, (e["shiftEnter"] as? Bool) != false)]
      let bs = (e["backslashEnter"] as? Bool) != false
      if kind == "codex" { v.append(checkRow("\\ then Enter makes a new line (Codex does not do this itself: the deck takes the \\ away and makes the new line)", "set-nl-bs:codex", bs)) }
      else if kind == "grok" { v.append(checkRow("\\ then Enter makes a new line (Grok's own; off: the deck puts a blank between them, so Enter sends the prompt)", "set-nl-bs:grok", bs)) }
      else { v.append(hint("\\ then Enter makes a new line in \(name) itself; the deck cannot turn that off.")) }
      newlineKinds.append(kind)
      return v
    }
    newlineKinds = []
    // Claude (settings.hpp 641-666; release 41): where it was found or looked for, a path of your own, and Claude Code's own
    // settings - only where it is on this computer (a person with only Codex never sees "your Claude sessions" knobs)
    if providersSent || programsSent || !claudeRows.isEmpty {
      out.append(subhead("Claude"))
      out += program("claude", "Claude Code")
      if claudeFound && providersSent {
        if rulesSent { out.append(hint("What is kept out of Claude sessions is in Accounts, under \"What each account sees\": a rule \"hidden from provider claude\". None by default: Claude's own tools often need your variables.")) }
        else {
          out.append(textRow("Kept out of Claude sessions (removed from their environment)", "set-claude-strip", strip(s.obj("claude")["stripEnv"]), placeholder: "none"))
          out.append(hint("Variable names, separated by blanks. The deck starts every Claude session without them. None by default: Claude's own tools often need your variables."))
        }
      }
      if claudeFound { out += newlineBoxes("claude", "Claude Code") }
      for v in claudeRows { v.isHidden = !claudeFound; out.append(v) }   // (hidden, not gone: Save still reads their values)
    }
    if programsSent && !agyFound { out.append(subhead("Gemini (agy)")); out += program("agy", "agy") }
    if agyFound {
      let a = s.obj("agy")
      func on(_ k: String) -> Bool { (a[k] as? Bool) ?? ((a[k] as? NSNumber)?.boolValue ?? true) }
      out.append(subhead("Gemini (agy)"))
      out += program("agy", "agy")
      out.append(checkRow("Offer Gemini sessions (their squares beside the accounts, and the palette)", "set-agy-on", on("enabled")))
      out.append(checkRow("Remote control: each Gemini session can also be reached from antigravity.google.com, a backup when the deck cannot be (agy --remote-control; from the next start or refresh)", "set-agy-rc", on("remoteControl")))
      out.append(checkRow("Full screen: the entry stays at the bottom of the pane and Gemini scrolls its own conversation, as a Claude pane does (agy's rendering mode, for the deck's tiles only; from the next start or refresh)", "set-agy-full", on("fullScreen")))
      out += newlineBoxes("agy", "agy")
      out.append(textRow("Gemini session folder", "set-agy-cwd", a.str("cwd"), placeholder: "blank = ~/gemini if it exists, else your home folder"))
      if rulesSent { out.append(hint("What is kept out of Gemini sessions is in Accounts, under \"What each account sees\": the rules \"hidden from provider gemini\". The deck starts agy without those variables, so a Gemini session never sees their values.")) }
      else {
        out.append(textRow("Kept out of Gemini sessions (removed from their environment)", "set-agy-strip", strip(a["stripEnv"])))
        out.append(hint("Variable names, separated by blanks. The deck starts agy without them, so a Gemini session never sees those values."))
      }
      out.append(hint("Gemini accounts are rows of the Accounts table, one per Google account's own agy install (its home folder, and its own agy if it has one; both blank = the agy the deck found, in your own home). A Gemini tile shows a move button for each other account; a move copies its conversation to that install and resumes it there. Built, not yet tried against a real second install."))
      out.append(hint("A Gemini tile runs Google's terminal agent, agy, and keeps its conversation from its first prompt on: a refresh or a deck restart resumes it (agy --conversation). It never sleeps. Its bars show agy's own quota (the Gemini models' 5-hour and weekly limits), read every 5 minutes while a Gemini tile runs."))
    }
    // Codex and Grok (settings.hpp 654-673): only while the deck found each. One install each, no accounts table, no rows in the
    // rules table: what is kept out of their sessions is always this list, sent as typed (the deck splits it on blanks and commas)
    func names(_ v: Any?) -> String { (v as? [Any] ?? []).compactMap { $0 as? String }.joined(separator: ", ") }
    func onOf(_ o: JSONObject, _ k: String) -> Bool { (o[k] as? Bool) ?? ((o[k] as? NSNumber)?.boolValue ?? true) }
    if programsSent && !codexFound { out.append(subhead("Codex")); out += program("codex", "Codex") }
    if codexFound {
      let x = s.obj("codex")
      out.append(subhead("Codex"))
      out += program("codex", "Codex")
      out.append(checkRow("Offer Codex sessions (its square beside the accounts, and the palette)", "set-codex-on", onOf(x, "enabled")))
      out += newlineBoxes("codex", "Codex")
      out.append(textRow("Codex label (its square, its tiles, its panes)", "set-codex-label", x.str("label"), placeholder: "cx (8 characters at most)"))
      out.append(textRow("Codex session folder", "set-codex-cwd", x.str("cwd"), placeholder: "blank = ~/codex if it exists, else your home folder"))
      out.append(textRow("Codex profile", "set-codex-profile", x.str("profile"), placeholder: "blank = none; a name starts Codex with ~/.codex/<name>.config.toml (codex -p <name>)"))
      out.append(textRow("Kept out of Codex sessions (removed from their environment)", "set-codex-strip", names(x["stripEnv"])))
      out.append(hint("Variable names, separated by blanks or commas. The deck starts Codex without them, so a Codex session never sees those values."))
      out.append(hint("A Codex tile runs OpenAI's Codex CLI in its session folder, with the profile named here: the profile's file says what Codex may write and whether its commands reach the network. The deck keeps its session once Codex has made it: a refresh or a deck restart resumes it (codex resume). It never sleeps. Its bars show Codex's own limits (5 hours and the week), as its session file last said them."))
      // its own remote control (2026-12-17): said, never switched on by the deck (settings.hpp, the same words)
      let rc = hint("Remote control of its own (OpenAI's app or website steering Codex sessions on this computer; the deck does not need it): run codex remote-control start, then codex remote-control pair for the pairing code (marked experimental by Codex). The deck never turns it on.")
      rc.textColor = Theme.rgb(0x7a7a7a); out.append(rc)
    }
    if programsSent && !grokFound { out.append(subhead("Grok")); out += program("grok", "Grok") }
    if grokFound {
      let x = s.obj("grok")
      out.append(subhead("Grok"))
      out += program("grok", "Grok")
      out.append(checkRow("Offer Grok sessions (its square beside the accounts, and the palette)", "set-grok-on", onOf(x, "enabled")))
      out += newlineBoxes("grok", "Grok")
      out.append(textRow("Grok label (its square, its tiles, its panes)", "set-grok-label", x.str("label"), placeholder: "gk (8 characters at most)"))
      out.append(textRow("Grok session folder", "set-grok-cwd", x.str("cwd"), placeholder: "blank = ~/grok (made when missing); never your home folder"))
      out.append(textRow("Grok model", "set-grok-model", x.str("model"), placeholder: "blank = Grok's own; else the name it takes with -m"))
      out.append(textRow("Kept out of Grok sessions (removed from their environment)", "set-grok-strip", names(x["stripEnv"])))
      out.append(hint("Variable names, separated by blanks or commas. The deck starts Grok without them, so a Grok session never sees those values."))
      // the Mac's own words: here the deck starts Grok in its workspace sandbox (core/deck/grok.cpp launch: --sandbox workspace when
      // not on Windows; Grok's docs, user-guide/18-sandbox.md: Seatbelt on macOS, and the network only pointed at Grok's proxy)
      out.append(hint("A Grok tile runs xAI's Grok Build CLI in its session folder in ask mode (it asks before each command or edit; the deck types nothing while it asks). On a Mac the deck starts it in Grok's workspace sandbox: its commands may write only the session folder, ~/.grok and the temporary folders, and their network is pointed at Grok's own proxy rather than blocked. While ~/.claude/settings.json exists, the deck starts no Grok tile until ~/.grok/config.toml says imported = true under [claude_compat] (Grok would otherwise apply Claude's permission rules and environment); the deck never writes Grok's configuration."))
      let rc = hint("Remote control of its own (xAI's app or website steering a Grok session on this computer; the deck does not need it): type /remote in a session. The deck never turns it on.")
      rc.textColor = Theme.rgb(0x7a7a7a); out.append(rc)
    }
    return out
  }

  // ------------------------------------------------------------------------------------------------ Providers: the four programs (release 41)
  /// settings.hpp `program`: where the deck found it, or where it looked; a typed path that is not a program; the path box
  /// (`set-prog-<kind>`, settings.programs; blank = the deck's own search: its install place, then the PATH)
  private func program(_ kind: String, _ name: String) -> [NSView] {
    guard programsSent else { return [] }
    let pr = programs.obj(kind)
    var out: [NSView] = []
    if pr.bool("found") { out.append(hint(name + " found: " + pr.str("path"))) }
    else {
      let looked = pr.arr("looked").compactMap { $0 as? String }.joined(separator: "; ")
      let h = hint(name + " not found on this computer. Looked in: " + (looked.isEmpty ? "nowhere" : looked) + "."); h.textColor = Theme.rgb(0xb4b4b4)
      out.append(h)
    }
    if pr.bool("typedMissing") { let h = hint("The path below is not a program: the deck looked in its usual places instead."); h.textColor = Theme.rgb(0xd08a5a); out.append(h) }
    out.append(textRow("Program", "set-prog-" + kind, pr.str("typed"), placeholder: "blank = found by the deck (its install place, then the PATH)"))
    return out
  }
  /// Claude Code's own rows of the panel (settings.hpp moved them under Providers > Claude, release 41): the folder for new Claude
  /// sessions, the trust prompt, the resume prompt, Sleep, and in the public edition the two opt-ins; each with its hint. Taken out
  /// of their places here; the Sleep and Usage headings they leave empty are hidden.
  /// Sleep, every kind's (release 41, feat/agent-links; settings.hpp :989): settings.hpp's words, Gemini, Codex and Grok included;
  /// the section only while one of the four programs is found (with none there is no session to put to sleep)
  private func sleepSection(_ st: NSStackView, _ panel: SettingsPanel) {
    func rowOf(_ v: NSView?) -> NSView? { var x = v; while let y = x, y.superview !== st { x = y.superview }; return x }
    let any = claudeFound || agyFound || codexFound || grokFound
    var views: [NSView] = []
    if let h = st.arrangedSubviews.first(where: { ($0 as? NSTextField)?.stringValue == "SLEEP" }) { views.append(h) }
    if let hint = st.arrangedSubviews.first(where: { ($0 as? NSTextField)?.stringValue.hasPrefix("A session nobody is looking at") == true }) as? NSTextField {
      hint.stringValue = SettingsExtras.sleepHint; views.append(hint); sleepHintText = hint.stringValue
    }
    for v in [rowOf(panel.checks["set-hib-enabled"]), rowOf(panel.fields["set-hib-idle"]), rowOf(panel.checks["set-hib-pinned"])] { if let v = v { views.append(v) } }
    for v in views { v.isHidden = !any }
    sleepShown = any && !views.isEmpty
  }
  static let sleepHint = "A session nobody is looking at has its process killed and comes back with --resume the moment it is wanted \u{2014} on screen, typed into, or holding a prompt that is due. The conversation is untouched and resuming costs no tokens; a Claude process is about 244\u{00A0}MB, so this is where the deck\u{2019}s memory goes. A session that is busy, waiting on you, or holding a prompt never sleeps. Gemini, Codex and Grok sessions sleep the same way (agy --conversation, codex resume, grok --resume), once their session is on disk, and never with a job of theirs running or text typed into their prompt and not sent."
  private func takeClaudeRows(_ st: NSStackView, _ panel: SettingsPanel) -> [NSView] {
    func rowOf(_ v: NSView?) -> NSView? { var x = v; while let y = x, y.superview !== st { x = y.superview }; return x }
    func hintStarting(_ p: String) -> NSView? { st.arrangedSubviews.first { ($0 as? NSTextField)?.stringValue.hasPrefix(p) == true } }
    func relabel(_ row: NSView?, _ from: String, _ to: String) {
      for case let l as NSTextField in (row as? NSStackView)?.arrangedSubviews ?? [] where l.stringValue == from { l.stringValue = to }
    }
    var out: [NSView] = []
    func take(_ v: NSView?) {
      guard let v = v, v.superview === st, !out.contains(where: { $0 === v }) else { return }
      st.removeArrangedSubview(v); v.removeFromSuperview(); out.append(v)
    }
    let cwd = rowOf(panel.fields["set-cwd"]); relabel(cwd, "New session folder", "Folder for new Claude sessions"); take(cwd)
    take(rowOf(panel.checks["set-autotrust"])); take(hintStarting("Claude Code never remembers trust"))
    take(rowOf(panel.selects["set-resume"])); take(hintStarting("Claude Code asks this whenever a big session is resumed"))
    // (Sleep is every kind's since release 41, feat/agent-links: its own section stays, settings.hpp :989; sleepSection says it)
    take(rowOf(panel.checks["set-usage-live"])); take(hintStarting("Reads your Claude Code sign-in to fetch"))
    take(rowOf(panel.checks["set-cloud-live"])); take(hintStarting("Reads your Claude Code sign-in to list"))
    for h in ["USAGE"] { if let v = st.arrangedSubviews.first(where: { ($0 as? NSTextField)?.stringValue == h }) { v.isHidden = true } }
    return out
  }

  // ------------------------------------------------------------------------------------------------ Providers: Deck skills
  /// the block as the deck's last answer says: "Deck skills", one line per kind of session (the deck's own sentences), the button,
  /// and what the last click got (its `said`, or "Not installed: <why>"); hidden while the deck ships no skills
  func paintSkills() {
    for v in skillsBox.arrangedSubviews { skillsBox.removeArrangedSubview(v); v.removeFromSuperview() }
    btns["skills-install"] = nil
    // (through the panel: the layout's hiding of a folded group lies over the block's own, 0.9.11)
    func hideBox(_ h: Bool) { if let p = panel { p.setRowHidden(skillsBox, h) } else { skillsBox.isHidden = h } }
    guard skillsInfo.bool("available") else { hideBox(true); return }
    hideBox(false)
    skillsBox.addArrangedSubview(subhead("Deck skills"))
    for l in skillsInfo.arr("lines").compactMap({ $0 as? String }) { skillsBox.addArrangedSubview(hint(l)) }
    // (the button only while there is something for it to do: settings.hpp, 2026-12-27)
    if !skillsBusy, skillsInfo.int("missing") == 0, skillsInfo.int("older") == 0 {
      skillsBox.addArrangedSubview(hint("All installed: nothing is missing, and nothing is older than this deck's copy."))
    } else {
      let b = smallButton(skillsBusy ? "Installing\u{2026}" : "Install the missing ones", id: "skills-install",
                          tip: "Copies the deck's skills that are missing, and brings the ones it installed itself (and nobody changed) to this version; anything else is left alone") { [weak self] in self?.installSkills() }
      b.isEnabled = !skillsBusy
      skillsBox.addArrangedSubview(b)
    }
    if !skillsSaid.isEmpty { let h = hint(skillsSaid); h.textColor = Theme.rgb(0xb4b4b4); skillsBox.addArrangedSubview(h) }
    paintDrafts()
  }
  /// Skill drafts (0.9.12; settings.hpp "Skill drafts waiting for you"): a skill a Codex, Gemini or Grok session wrote into its own
  /// start folder. The lines are the deck's own words. Nothing is installed but by Install, and Install is there only for a draft
  /// whose text was opened with Read it (the deck installs the text as it was shown).
  func paintDrafts() {
    for k in btns.keys where k.hasPrefix("draft-") { btns[k] = nil }
    let drafts = skillsInfo.arr("drafts").compactMap { $0 as? JSONObject }
    guard !drafts.isEmpty else { return }
    skillsBox.addArrangedSubview(subhead("Skill drafts waiting for you"))
    for (i, d) in drafts.enumerated() {
      let l = hint(d.str("line")); l.textColor = Theme.rgb(0xd0d0d0); skillsBox.addArrangedSubview(l)
      let state = d.str("state"), hash = d.str("hash")
      var row: [NSView] = [smallButton("Read it", id: "draft-read:\(i)", tip: "Opens the draft's text in a window of its own") { [weak self] in self?.draftAct("read", d) }]
      if (state == "new" || state == "changes") && draftRead.contains(hash) {
        let b = smallButton(draftBusy ? "Working\u{2026}" : "Install", id: "draft-install:\(i)", tip: "Installs exactly the text that was shown; a copy it replaces is kept") { [weak self] in self?.draftAct("install", d) }
        b.isEnabled = !draftBusy
        row.append(b)
      }
      row.append(smallButton("Discard", id: "draft-discard:\(i)", tip: "Removes the draft from the session's folder; a copy is kept in the deck's own folder") { [weak self] in self?.draftAct("discard", d) })
      skillsBox.addArrangedSubview(hrow(row))
    }
    if !draftSaid.isEmpty { let h = hint(draftSaid); h.textColor = Theme.rgb(0xb4b4b4); skillsBox.addArrangedSubview(h) }
    skillsBox.addArrangedSubview(hint("A session does not install a skill by itself: it writes a draft, and the draft is installed only when you press Install here. Install appears once you pressed Read it, and installs exactly the text that was shown. A skill is a standing instruction for every later session of that kind; Discard keeps a copy in the deck's own folder."))
  }
  /// app.cpp `draft-read:` / `draft-install:` / `draft-discard:`: one call at a time; the answer carries the drafts as they are afterwards
  func draftAct(_ what: String, _ d: JSONObject) {
    guard !draftBusy, let c = ctx else { return }
    let hash = d.str("hash")
    let pick: JSONObject = ["kind": d.str("kind"), "name": d.str("name"), "dir": d.str("dir"), "hash": hash]
    draftBusy = true; draftSaid = ""; paintSkills()
    c.conn.call(what == "read" ? "skillDraftRead" : what == "install" ? "skillDraftInstall" : "skillDraftDiscard", [pick]) { [weak self] r in
      guard let self = self else { return }
      self.draftBusy = false
      switch r {
      case .success(let v):
        if let o = v as? JSONObject {
          if let left = o["drafts"] { self.skillsInfo["drafts"] = left }
          self.draftSaid = o.str("said")
          if what == "read", o.bool("ok") {
            if self.openDraftText(o) {
              self.draftRead.insert(hash)
              self.draftSaid = "The draft's text is open in a window of its own. Install it here once you have read it."
            } else { self.draftSaid = "The draft's text could not be opened." }
          }
        }
      case .failure(let e):
        self.draftSaid = "Not done: " + e.message
      }
      self.paintSkills()
    }
  }
  /// The text to read, written into this computer's temp folder (on a remote desk the deck's own copy is on another computer) and
  /// opened as the Mac opens a .txt. A test opens nothing and notes it.
  func openDraftText(_ o: JSONObject) -> Bool {
    let text = o.str("text")
    if text.isEmpty { return false }
    var name = o.str("path")
    if let cut = name.lastIndex(where: { $0 == "/" || $0 == "\\" }) { name = String(name[name.index(after: cut)...]) }
    name = String(name.map { c -> Character in (c.isASCII && (c.isLetter || c.isNumber)) || c == "-" || c == "_" || c == "." ? c : "_" })
    if name.isEmpty || name.count > 90 { name = "draft.txt" }
    if TestHooks.active { TestHooks.note("OPEN draft text \(name) (\(text.utf8.count) bytes)"); return true }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("FlightDeck-skill-draft-" + name)
    do { try text.write(to: url, atomically: true, encoding: .utf8) } catch { return false }
    return NSWorkspace.shared.open(url)
  }
  /// app.cpp `skills-install`: one call at a time; the answer is the block again (`installed`, `updated`, `left`, `said`), a refusal
  /// is said under the button ("Not installed: this deck runs on a scratch state folder: ..." on a test deck)
  func installSkills() {
    guard !skillsBusy, let c = ctx else { return }
    skillsBusy = true; skillsSaid = ""; paintSkills()
    c.conn.call("installDeckSkills", []) { [weak self] r in
      guard let self = self else { return }
      self.skillsBusy = false
      switch r {
      case .success(let v):
        if let o = v as? JSONObject { self.skillsInfo = o; self.skillsSaid = o.str("said") }
      case .failure(let e):
        self.skillsSaid = "Not installed: " + e.message
      }
      self.paintSkills()
    }
  }

  // ------------------------------------------------------------------------------------------------ Terminal: Triggers (0.9.17)
  private static func trigSig(_ o: JSONObject?) -> Data {
    guard let o = o else { return Data() }
    let part: [String: Any] = ["triggers": o["triggers"] ?? []]
    return (try? JSONSerialization.data(withJSONObject: part, options: [.sortedKeys])) ?? Data()
  }
  private func trigList() -> [JSONObject] { (trigInfo?.arr("triggers") ?? []).compactMap { $0 as? JSONObject } }
  /// the deck's list (`triggersView`); painted anew only when it is another than the one shown
  func askTriggers() {
    guard let c = ctx else { return }
    c.conn.call("triggersView", []) { [weak self] r in
      guard let self = self, case .success(let v) = r, let o = v as? JSONObject else { return }
      if self.trigInfo != nil, SettingsExtras.trigSig(o) == SettingsExtras.trigSig(self.trigInfo) { return }
      self.trigInfo = o; self.paintTriggers()
    }
  }
  private func trigSay(_ t: String) { trigSaid = t; trigSaidLabel?.stringValue = t; trigSaidLabel?.isHidden = t.isEmpty }
  /// the rows as the deck's last answer says: a dot (filled = on), the name, Turn on / Turn off, Remove, and under them the
  /// deck's own line (since when, who turned it on, how many prompts wait for it and in which tiles)
  func paintTriggers() {
    for v in trigRows.arrangedSubviews { trigRows.removeArrangedSubview(v); v.removeFromSuperview() }
    for k in Array(btns.keys) where k.hasPrefix("trig-on:") || k.hasPrefix("trig-off:") || k.hasPrefix("trig-del:") { btns[k] = nil }
    func hideBox(_ h: Bool) { if let p = panel { p.setRowHidden(trigBox, h) } else { trigBox.isHidden = h } }
    guard trigInfo != nil else { hideBox(true); return }
    hideBox(false)
    let rows = trigList()
    if rows.isEmpty { trigRows.addArrangedSubview(hint("None yet.")) }
    for t in rows {
      let name = t.str("name")
      if name.isEmpty { continue }
      let on = t.bool("value"), waits = t.int("prompts") ?? 0
      let dot = NSTextField(labelWithString: on ? "\u{25CF}" : "\u{25CB}"); dot.font = Theme.menuFont; dot.textColor = on ? Theme.rgb(0x6cc070) : Theme.fgDim
      let l = NSTextField(labelWithString: name); l.font = on ? NSFont.systemFont(ofSize: 12.5, weight: .semibold) : Theme.menuFont
      l.textColor = on ? Theme.fg : Theme.rgb(0xb4b4b4); l.lineBreakMode = .byTruncatingTail
      l.setContentHuggingPriority(.defaultLow, for: .horizontal); l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      let flip = smallButton(on ? "Turn off" : "Turn on", id: (on ? "trig-off:" : "trig-on:") + name,
                             tip: on ? "Types nothing; the prompts that wait for it are typed again the next time it turns on" : "The prompts that wait for it are typed") { [weak self] in self?.trigSet(name, !on) }
      let del = smallButton("Remove", id: "trig-del:" + name, tip: "Takes the name away; a prompt that named it stays on its tile") { [weak self] in self?.trigRemove(name, waits: waits) }
      let row = hrow([dot, l, flip, del]); row.distribution = .fill
      trigRows.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: trigRows.widthAnchor).isActive = true
      trigRows.addArrangedSubview(hint(t.str("line")))
    }
    trigSaidLabel?.stringValue = trigSaid; trigSaidLabel?.isHidden = trigSaid.isEmpty
  }
  @objc func trigAddFired(_ sender: Any?) { trigAdd() }
  /// the Add button, or Return in its box: a new trigger, off (`triggerDeclare`)
  func trigAdd() {
    guard let c = ctx, let f = trigField else { return }
    let name = f.stringValue.trimmingCharacters(in: .whitespaces)
    if name.isEmpty { trigSay("Type a name for it first."); return }
    if trigList().contains(where: { $0.str("name") == name }) { trigSay(name + " is already in the list."); return }
    trigSay("")
    c.conn.call("triggerDeclare", [name]) { [weak self] r in
      guard let self = self else { return }
      switch r {
      case .success: self.trigField?.stringValue = ""; self.trigSay("")
      case .failure(let e):
        self.trigSay(e.message.contains("bad trigger name") ? "Not added: a trigger's name is letters, digits, . _ and - only, 64 at most." : "Not added: " + e.message)
      }
      self.askTriggers()
    }
  }
  /// Turn on / Turn off (`triggerSet`): what a session's deck-trigger and the Special prompt form end in
  func trigSet(_ name: String, _ on: Bool) {
    guard let c = ctx else { return }
    trigSay("")
    let args: [Any] = [name, on]
    c.conn.call("triggerSet", args) { [weak self] r in
      guard let self = self else { return }
      if case .failure(let e) = r { self.trigSay("Not done: " + e.message) }
      self.askTriggers()
    }
  }
  /// Remove (`triggerRemove`); `waits` = how many prompts named it when the row was painted
  func trigRemove(_ name: String, waits: Int) {
    guard let c = ctx else { return }
    trigSay("")
    c.conn.call("triggerRemove", [name]) { [weak self] r in
      guard let self = self else { return }
      switch r {
      case .success:
        var tail = ""
        if waits == 1 { tail = " One prompt still names it: it stays on its tile, and is typed if a trigger of that name is turned on." }
        else if waits > 1 { tail = " \(waits) prompts still name it: they stay on their tiles, and are typed if a trigger of that name is turned on." }
        self.trigSay("Removed \(name)." + tail)
      case .failure(let e): self.trigSay("Not done: " + e.message)
      }
      self.askTriggers()
    }
  }

  // ------------------------------------------------------------------------------------------------ Tiles: effort levels (settings.effortLook)
  /// one row per level (low, medium, high, xhigh, max, ultracode): what shows (as "Effort level shown as", the tag, the colour,
  /// both, nothing), a colour of one's own (#rrggbb; blank = the built-in), and for max and ultracode whether they move. Missing
  /// = today's look; the core's settings check drops unknown words and bad colours (core/deck/rules.cpp).
  private func effortLookBody(_ s: JSONObject) -> NSView {
    let body = NSStackView(); body.orientation = .vertical; body.alignment = .leading; body.spacing = 3
    body.addArrangedSubview(hint("How each effort level shows on a tile. \"As above\" follows \"Effort level shown as\". A colour of your own (#rrggbb) replaces the level's own on the tag and on the edge, max's rainbow and ultracode's purple included; blank = the built-in one. A word a program reports that is none of these shows as high. \"Moves\": max's colours drift and ultracode pulses, while animations are on."))
    let cur = s.obj("effortLook")
    let shows: [(String, String)] = [("", "As above"), ("tag", "Tag"), ("color", "Colour"), ("both", "Tag and colour"), ("none", "Nothing")]
    for lv in TileFacePieces.effortLevels {
      let e = cur.obj(lv)
      let name = NSTextField(labelWithString: lv); name.font = Theme.menuFont; name.textColor = Theme.fg
      name.widthAnchor.constraint(equalToConstant: 72).isActive = true
      let show = popup(shows, selected: e.str("show"), width: 130)
      pops["effort-show:" + lv] = show
      let col = edit("effort-color:" + lv, e.str("color"), placeholder: "built-in", w: 84)
      var views: [NSView] = [name, show, col]
      if lv == "max" || lv == "ultracode" {
        let moves = (e["motion"] as? Bool) ?? true
        let b = NSButton(checkboxWithTitle: "moves", target: nil, action: nil); b.state = moves ? .on : .off; b.font = NSFont.systemFont(ofSize: 12)
        checks["effort-motion:" + lv] = b
        views.append(b)
      }
      body.addArrangedSubview(hrow(views, spacing: 8))
    }
    return body
  }
  /// what Save sends: every level, its three fields (a colour that is not #rrggbb is sent as "")
  func effortLookPayload() -> JSONObject {
    var look: JSONObject = [:]
    for lv in TileFacePieces.effortLevels {
      let show = (pops["effort-show:" + lv]?.selectedItem?.representedObject as? String) ?? ""
      let typed = val("effort-color:" + lv).trimmingCharacters(in: .whitespaces).lowercased()
      let moves = (lv == "max" || lv == "ultracode") ? on("effort-motion:" + lv) : true
      look[lv] = ["show": show, "color": Providers.hex(typed) == nil ? "" : typed, "motion": moves] as [String: Any]
    }
    return look
  }

  // ------------------------------------------------------------------------------------------------ Tiles: narrow sidebar order (settings.hpp set-toolhide)
  private func toolHideBody() -> NSView {
    toolBody.orientation = .vertical; toolBody.alignment = .leading; toolBody.spacing = 2
    paintToolHide()
    return toolBody
  }
  private func paintToolHide() {
    for v in toolBody.arrangedSubviews { toolBody.removeArrangedSubview(v); v.removeFromSuperview() }
    for k in btns.keys where k.hasPrefix("toolhide-") { btns[k] = nil }
    let h = hint("When the sidebar is too narrow for its bottom row the clock goes, then these icons move into the \u{2026} menu one at a time, from the top of this list. Their places in the row do not change. Kept on this Mac; it shows in the row as you move them.")
    toolBody.addArrangedSubview(h)
    let ids = SettingsExtras.toolHideClean(toolHide)
    for (i, id) in ids.enumerated() {
      let num = NSTextField(labelWithString: String(i + 1)); num.font = Theme.subFont; num.textColor = Theme.fgFaint; num.alignment = .right
      num.widthAnchor.constraint(equalToConstant: 20).isActive = true
      let name = NSTextField(labelWithString: SettingsExtras.toolHideNames.first { $0.id == id }?.label ?? id); name.font = Theme.menuFont; name.textColor = Theme.fg
      name.widthAnchor.constraint(equalToConstant: 170).isActive = true
      var views: [NSView] = [num, name]
      if i > 0 { views.append(smallButton("\u{25B2}", id: "toolhide-up:" + id) { [weak self] in self?.moveTool(id, -1) }) }
      if i + 1 < ids.count { views.append(smallButton("\u{25BC}", id: "toolhide-down:" + id) { [weak self] in self?.moveTool(id, 1) }) }
      if i == 0 || i + 1 == ids.count { let n = NSTextField(labelWithString: i == 0 ? "hides first" : "hides last"); n.font = Theme.subFont; n.textColor = Theme.fgFaint; views.append(n) }
      toolBody.addArrangedSubview(hrow(views, spacing: 4))
    }
  }
  /// ui.hpp toolHideMove: one step; the list shows it at once, Save keeps it (the payload call)
  private func moveTool(_ id: String, _ by: Int) {
    var ids = SettingsExtras.toolHideClean(toolHide)
    guard let i = ids.firstIndex(of: id) else { return }
    let j = i + by
    guard j >= 0, j < ids.count else { return }
    ids.swapAt(i, j); toolHide = ids
    paintToolHide()
    if TestHooks.active { TestHooks.note("tool hide order: " + SettingsExtras.toolHideWords(toolHide).joined(separator: ", ")) }
  }

  // ------------------------------------------------------------------------------------------------ Tiles: Tile buttons (50-settings.js paintTileButtons)
  private func tileButtonsBody(_ s: JSONObject) -> NSView {
    let body = NSStackView(); body.orientation = .vertical; body.alignment = .leading; body.spacing = 3
    body.addArrangedSubview(hint("The buttons a session tile shows when it is selected. Tick the ones you want. A button shows only when the tile is in a state it can act on: wake on a sleeping session, resume on one that ended. Your own words replace the button's (blank = its own); on the move button the account's name still follows them."))
    let nameW = max(120, width - 18 - 110 - 96 - 3 * 8)
    func headCell(_ t: String, _ w: CGFloat) -> NSTextField { let l = NSTextField(labelWithString: t); l.font = NSFont.systemFont(ofSize: 10.5); l.textColor = Theme.fgFaint; if w > 0 { l.widthAnchor.constraint(equalToConstant: w).isActive = true }; return l }
    let spacer = NSView(); spacer.widthAnchor.constraint(equalToConstant: 18).isActive = true
    body.addArrangedSubview(hrow([spacer, headCell("button", nameW), headCell("shows", 110), headCell("your words", 96)], spacing: 8))
    let tb = s.obj("tileButtons")
    for b in SettingsExtras.tileButtons {
      let cur = tb.obj(b.id)
      let on = (cur["on"] as? Bool) ?? b.on
      let box = NSButton(checkboxWithTitle: "", target: nil, action: nil); box.state = on ? .on : .off
      checks["tb-on:" + b.id] = box
      let name = label(b.name, width: nameW); name.widthAnchor.constraint(equalToConstant: nameW).isActive = true
      name.onClick = { [weak box] in guard let box = box else { return }; box.state = box.state == .on ? .off : .on }
      let shows = NSTextField(labelWithString: b.icon ? "an icon" : b.shows); shows.font = Theme.menuFont; shows.textColor = Theme.fgDim; shows.alignment = .center
      shows.widthAnchor.constraint(equalToConstant: 110).isActive = true
      let words = edit("tb-label:" + b.id, cur.str("label"), w: 96)
      body.addArrangedSubview(hrow([box, name, shows, words], spacing: 8))
    }
    return body
  }

  // ------------------------------------------------------------------------------------------------ Save
  private func on(_ id: String) -> Bool { (checks[id] ?? panel?.checks[id])?.state == .on }
  private func val(_ id: String) -> String { (fields[id] ?? panel?.fields[id])?.stringValue ?? "" }
  static func splitNames(_ s: String) -> [String] { s.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\t" || $0 == "\n" }).map(String.init) }
  /// core/deck/agy.cpp idFrom: lower case letters and digits, runs of anything else become one "-", at most 24 characters
  static func idFrom(_ label: String) -> String {
    var out = "", dash = false
    for u in label.lowercased().unicodeScalars {
      if (u.value >= 97 && u.value <= 122) || (u.value >= 48 && u.value <= 57) { if dash && !out.isEmpty { out += "-" }; dash = false; out.unicodeScalars.append(u) } else { dash = true }
    }
    if out.count > 24 { out = String(out.prefix(24)) }
    while out.hasSuffix("-") { out.removeLast() }
    return out
  }
  /// core/deck/providers.cpp splitRows, the Gemini and order halves (the Claude rows go out by saveAccounts):
  /// a new row's id is its label's letters and digits, a taken id gets "-2", "-3" ...
  func splitRows() -> (gemini: [JSONObject], order: [JSONObject], agents: [String: [JSONObject]]) {
    var accounts: [JSONObject] = [], order: [JSONObject] = []
    var agents: [String: [JSONObject]] = ["codex": [], "grok": []]       // Codex's and Grok's rows (2026-12-17): { id, label, home }
    for r in rowsInOrder() {
      let lab = (r.label?.stringValue ?? "").trimmingCharacters(in: .whitespaces)
      let command = (r.kw?.stringValue ?? "").trimmingCharacters(in: .whitespaces), dir = (r.dir?.stringValue ?? "").trimmingCharacters(in: .whitespaces)
      if r.provider == "claude" {
        if let k = SettingsExtras.splitNames(command).first { order.append(["provider": "claude", "key": k]) }
        continue
      }
      if r.provider == "codex" || r.provider == "grok" {
        let base = SettingsExtras.idFrom(r.id.isEmpty ? lab : r.id)
        if base.isEmpty { continue }
        var list = agents[r.provider] ?? []
        var id = base, n = 2
        while list.contains(where: { $0.str("id") == id }) { id = String(base.prefix(21)) + "-" + String(n); n += 1 }
        list.append(["id": id, "label": lab.isEmpty ? String(id.prefix(8)) : lab, "home": dir]); agents[r.provider] = list
        order.append(["provider": r.provider, "key": id])
        continue
      }
      let base = SettingsExtras.idFrom(r.id.isEmpty ? lab : r.id)
      if base.isEmpty { continue }
      var id = base, n = 2
      while accounts.contains(where: { $0.str("id") == id }) { id = String(base.prefix(21)) + "-" + String(n); n += 1 }
      accounts.append(["id": id, "label": lab.isEmpty ? String(id.prefix(8)) : lab, "exe": command, "home": dir])
      order.append(["provider": "gemini", "key": id])
    }
    return (accounts, order, agents)
  }
  /// settings.hpp settingsPayload, the parts this package owns; Settings.swift's `payload` merges it into what Save sends
  func payload() -> JSONObject {
    guard installed else { return [:] }
    var out: JSONObject = [:]
    out["shiftTapZoom"] = on("set-shift-zoom")
    var tb: JSONObject = [:]
    for b in SettingsExtras.tileButtons { tb[b.id] = ["on": on("tb-on:" + b.id), "label": String(val("tb-label:" + b.id).prefix(SettingsExtras.tileLabelMax))] as [String: Any] }
    out["tileButtons"] = tb
    // this Mac's own: the narrow-sidebar order is kept in the user defaults (saveToolHide), not sent to the deck
    UserDefaults.standard.set(SettingsExtras.toolHideWords(toolHide), forKey: "toolHideOrder")
    for k in ProgramDrag.kinds where checks["set-copyany-" + k] != nil { ProgramDrag.set(k, on("set-copyany-" + k)) }   // release 41: this Mac's own, too
    let split = splitRows()
    if agyFound {
      var agy: JSONObject = ["enabled": on("set-agy-on"), "remoteControl": on("set-agy-rc"), "fullScreen": on("set-agy-full"), "cwd": val("set-agy-cwd")]
      if !rulesSent { agy["stripEnv"] = val("set-agy-strip") }          // (a deck with the rules table: its rows say it)
      agy["accounts"] = split.gemini; agy["listed"] = true
      out["agy"] = agy
    }
    out["accountOrder"] = split.order                                   // the rows' places, for the squares and the table (settings.accountOrder)
    // Codex's and Grok's accounts (2026-12-17): rows of the table, to a deck that keeps them as rows (it sent the lists)
    if codexFound && codexRows { out["codexAccounts"] = split.agents["codex"] ?? [] }
    if grokFound && grokRows { out["grokAccounts"] = split.agents["grok"] ?? [] }
    // each account's remote control (settings.accountRemote): the saved rows' values, "" left out
    if remoteSent {
      var rc: JSONObject = [:]
      for r in rowsInOrder() where !r.id.isEmpty && !r.remote.isEmpty { rc[r.provider + ":" + r.id] = r.remote }
      out["accountRemote"] = rc
    }
    // settings.hpp settingsPayload: Codex's and Grok's blocks, only while shown (the deck cleans the values)
    // (the label too: the core keeps it, codex.cpp / grok.cpp settingsOf, 8 characters at most; the Windows panel has no box for it yet)
    // the programs' paths as typed (Settings > Providers; the deck trims them, "" = its own search), only from a deck that sent them
    if programsSent { out["programs"] = ["claude": val("set-prog-claude"), "agy": val("set-prog-agy"), "codex": val("set-prog-codex"), "grok": val("set-prog-grok")] }
    if codexFound { out["codex"] = ["enabled": on("set-codex-on"), "label": val("set-codex-label"), "cwd": val("set-codex-cwd"), "profile": val("set-codex-profile"), "stripEnv": val("set-codex-strip")] as [String: Any] }
    if grokFound { out["grok"] = ["enabled": on("set-grok-on"), "label": val("set-grok-label"), "cwd": val("set-grok-cwd"), "model": val("set-grok-model"), "stripEnv": val("set-grok-strip")] as [String: Any] }
    if effortLookInstalled { out["effortLook"] = effortLookPayload() }   // the per-level effort look (2026-12-17)
    if !newlineKinds.isEmpty {                                          // settings.hpp: newlineKeys for the kinds shown
      var nk: JSONObject = [:]
      for k in newlineKinds {
        var e: JSONObject = ["shiftEnter": on("set-nl-shift:" + k)]
        if k == "codex" || k == "grok" { e["backslashEnter"] = on("set-nl-bs:" + k) }   // (input::backslashBoxShown)
        nk[k] = e
      }
      out["newlineKeys"] = nk
    }
    if providersSent && !rulesSent { out["claude"] = ["stripEnv": val("set-claude-strip")] as [String: Any] }
    if rulesSent { for (k, v) in rulesPayload() { out[k] = v } }
    if let o = own { for (k, v) in o.payload() { out[k] = v } }        // webTiles, programTiles: both whole
    return out
  }

  // ------------------------------------------------------------------------------------------------ driver: zones, steps, dump
  func zones(checks pc: [String: NSButton], selects ps: [String: NSPopUpButton], fields pf: [String: NSTextField]) -> [TestZone] {
    func shown(_ v: NSView) -> Bool { v.window != nil && !v.isHiddenOrHasHiddenAncestor }
    var out: [TestZone] = []
    for (k, b) in pc.merging(checks, uniquingKeysWith: { a, _ in a }).sorted(by: { $0.key < $1.key }) where shown(b) {
      out.append(TestZone("set-check", k, label: b.state == .on ? "on" : "off", frame: b.testFrame(b.bounds), activate: { [weak b] in b?.performClick(nil) }))
    }
    for (k, p) in ps.merging(pops, uniquingKeysWith: { a, _ in a }).sorted(by: { $0.key < $1.key }) where shown(p) {
      out.append(TestZone("set-select", k, label: p.titleOfSelectedItem ?? "", frame: p.testFrame(p.bounds), activate: { [weak p] in SettingsExtras.next(p) }))
    }
    for (k, f) in pf.merging(fields, uniquingKeysWith: { a, _ in a }).sorted(by: { $0.key < $1.key }) where shown(f) {
      out.append(TestZone("edit", k, label: f.stringValue, frame: f.testFrame(f.bounds)))
    }
    for (k, b) in folds.sorted(by: { $0.key < $1.key }) where shown(b) {
      out.append(TestZone("set-fold", k, label: b.attributedTitle.string, frame: b.testFrame(b.bounds), activate: { [weak b] in b?.performClick(nil) }))
    }
    for (k, b) in btns.sorted(by: { $0.key < $1.key }) where shown(b) {
      out.append(TestZone("set-btn", k, label: b.title, frame: b.testFrame(b.bounds), activate: { [weak b] in b?.performClick(nil) }))
    }
    for (i, r) in rowsInOrder().enumerated() {                          // the table's own: ids by the row's place, as the Windows driver's
      if let f = r.kw, shown(f) { out.append(TestZone("edit", "acct:\(i):kw", label: f.stringValue, frame: f.testFrame(f.bounds))) }
      if let f = r.dir, shown(f) { out.append(TestZone("edit", "acct:\(i):dir", label: f.stringValue, frame: f.testFrame(f.bounds))) }
      if let f = r.label, shown(f) { out.append(TestZone("edit", "acct:\(i):label", label: f.stringValue, frame: f.testFrame(f.bounds))) }
      for (name, b) in [("acct-login", r.login), ("acct-rm", r.rm), ("acct-up", r.up), ("acct-down", r.down)] {
        if let b = b, shown(b) { out.append(TestZone("set-btn", "\(name):\(i)", label: b.title, frame: b.testFrame(b.bounds), activate: { [weak b] in b?.performClick(nil) })) }
      }
    }
    out += rulesZones()
    return out
  }
  static func next(_ p: NSPopUpButton?) {
    guard let p = p, p.numberOfItems > 0 else { return }
    p.selectItem(at: (p.indexOfSelectedItem + 1) % p.numberOfItems); p.sendAction(p.action, to: p.target)
  }

  /// a control of the open Settings panel by its Windows id
  func control(_ id: String, in panel: SettingsPanel) -> NSControl? {
    if let c = panel.checks[id] ?? checks[id] { return c }
    if let p = panel.selects[id] ?? pops[id] { return p }
    if let f = panel.fields[id] ?? fields[id] { return f }
    let part = id.split(separator: ":").map(String.init)                // the table's boxes by place: acct:<i>:kw|dir|label|labels, rule:<i>:name|who|note
    guard part.count == 3, let i = Int(part[1]) ?? (part[1] == "last" ? rowsInOrder().count - 1 : nil) else { return nil }   // (acct:last:… = the row just added)
    if part[0] == "acct" {
      if part[2] == "labels" { return i < labelRows.count ? labelRows[i].field : nil }
      let rows = rowsInOrder()
      guard i < rows.count else { return nil }
      return part[2] == "kw" ? rows[i].kw : part[2] == "dir" ? rows[i].dir : part[2] == "label" ? rows[i].label : nil
    }
    if part[0] == "rule", i < ruleRows.count { return part[2] == "name" ? ruleRows[i].name : part[2] == "who" ? ruleRows[i].who : part[2] == "note" ? ruleRows[i].note : nil }
    return nil
  }
  func dumpLines(_ panel: SettingsPanel) -> [String] {
    var out = ["m09 flags installed=\(installed ? 1 : 0) providersSent=\(providersSent ? 1 : 0) rulesSent=\(rulesSent ? 1 : 0) agyFound=\(agyFound ? 1 : 0) codexFound=\(codexFound ? 1 : 0) grokFound=\(grokFound ? 1 : 0)"]
    for (k, b) in panel.checks.merging(checks, uniquingKeysWith: { a, _ in a }).sorted(by: { $0.key < $1.key }) { out.append("m09 check \(k)=\(b.state == .on ? 1 : 0)") }
    for (k, p) in panel.selects.merging(pops, uniquingKeysWith: { a, _ in a }).sorted(by: { $0.key < $1.key }) { out.append("m09 select \(k)=\((p.selectedItem?.representedObject as? String) ?? "")") }
    for (k, f) in panel.fields.merging(fields, uniquingKeysWith: { a, _ in a }).sorted(by: { $0.key < $1.key }) { out.append("m09 edit \(k)='\(f.stringValue)'") }
    for (i, r) in rowsInOrder().enumerated() {
      out.append("m09 account \(i) provider=\(r.provider) id=\(r.id.isEmpty ? "(new)" : r.id) kw='\(r.kw?.stringValue ?? "")' dir='\(r.dir?.stringValue ?? "")' label='\(r.label?.stringValue ?? "")' fixed=\(r.fixed ? 1 : 0)")
    }
    for r in rowsInOrder() where r.rc != nil {                                 // release 41: each saved row's remote control cell
      out.append("m09 rc \(r.provider):\(r.id) '\((r.rc as? NSButton)?.title ?? (r.rc as? NSTextField)?.stringValue ?? "")' remote='\(r.remote)'")
    }
    out.append("m09 sleep shown=\(sleepShown ? 1 : 0) every=\(sleepHintText.contains("Gemini, Codex and Grok sessions sleep") ? 1 : 0)")   // release 41
    out.append("m09 version '\(versionLine)'")                                 // release 41
    out.append("m09 deckbuild '\(deckBuildSent)'")                             // what the deck said (getSettings deckBuild: DBOptions.build)
    out.append("m09 version-other-deck '\(AppVersion.aboutLine(["deckVersion": "0.8.0", "deckBuild": "20261201-abc1234"]))'")   // a remote of another build
    out.append("m09 prompts '\(promptsLine)'")                               // audit B9: the prompts folder line
    out.append("m09 toolhide \(SettingsExtras.toolHideWords(toolHide).joined(separator: ","))")
    out += rulesDump()
    out += own?.dumpLines() ?? []
    for k in ["claude", "agy", "codex", "grok"] where programsSent {
      let pr = programs.obj(k)
      out.append("m09 program \(k) found=\(pr.bool("found") ? 1 : 0) path='\(pr.str("path"))' looked='\(pr.arr("looked").compactMap { $0 as? String }.joined(separator: "; "))' typedMissing=\(pr.bool("typedMissing") ? 1 : 0)")
    }
    out.append("m09 claude found=\(claudeFound ? 1 : 0) rows=\(claudeRows.count) shown=\(claudeRows.filter { !$0.isHidden }.count)")
    out.append("m09 skills available=\(skillsInfo.bool("available") ? 1 : 0) busy=\(skillsBusy ? 1 : 0) shown=\(skillsBox.isHidden ? 0 : 1)")
    for l in skillsInfo.arr("lines").compactMap({ $0 as? String }) { out.append("m09 skills line " + l) }
    if !skillsSaid.isEmpty { out.append("m09 skills said " + skillsSaid) }
    for d in skillsInfo.arr("drafts").compactMap({ $0 as? JSONObject }) { out.append("m09 draft " + d.str("line") + (draftRead.contains(d.str("hash")) ? "  [read]" : "")) }
    if !draftSaid.isEmpty { out.append("m09 draft said " + draftSaid) }
    out.append("m09 triggers told=\(trigInfo == nil ? 0 : 1) shown=\(trigBox.isHidden ? 0 : 1) rows=\(trigList().count)")   // 0.9.17: Terminal > Triggers
    for t in trigList() { out.append("m09 trigger \(t.str("name")) \(t.bool("value") ? "on" : "off") | \(t.str("line"))") }
    if !trigSaid.isEmpty { out.append("m09 triggers said " + trigSaid) }
    out.append("m09 folds \(SettingsExtras.openFolds.sorted().joined(separator: ","))")
    out.append(panel.layoutLine())                                           // 0.9.11: how the groups are shown
    out.append(panel.findLine())                                             // 0.9.14: Find a setting
    out.append("m09 fonts \(BundledFonts.registered.count) reddit=\(BundledFonts.has("Reddit Mono") ? 1 : 0)")
    return out
  }

  // ------------------------------------------------------------------------------------------------ plug in
  static func register() {
    BundledFonts.register()
    TestSteps.step { cmd, rest, args, win in
      switch cmd {
      case "m09set":                                         // m09set <id> <value>: on|off for a box, the item's value or title for a list, the text for a field
        guard let p = win.panel as? SettingsPanel, let id = args.first, let c = p.extras.control(id, in: p) else { TestDriver.log("NO CONTROL: m09set \(rest)"); return false }
        let v = args.dropFirst().joined(separator: " ")
        if let pop = c as? NSPopUpButton {                   // before NSButton: a popup IS an NSButton, and would get on/off
          guard let i = pop.itemArray.firstIndex(where: { ($0.representedObject as? String) == v || $0.title.hasPrefix(v) }) else { TestDriver.log("NO ITEM: m09set \(rest)"); return false }
          pop.selectItem(at: i); pop.sendAction(pop.action, to: pop.target)
        } else if let b = c as? NSButton { b.state = ["on", "1", "true", "yes"].contains(v.lowercased()) ? .on : .off; b.sendAction(b.action, to: b.target) }
        else if let f = c as? NSTextField { f.stringValue = v }
        return true
      case "sscroll":                                        // sscroll [kind] <id>: Settings scrolled so that control is 120 points
        // under the panel's top (Windows' sscroll), for a `shot` of a part below the fold; NO SETTING when it is not in the panel.
        // `sscroll end`: the panel's bottom (the version line, last)
        if args.last == "end", let p = win.panel as? SettingsPanel, let sv = p.extras.stack?.enclosingScrollView, let doc = sv.documentView {
          let top = max(0, doc.bounds.height - sv.contentView.bounds.height)
          let y: CGFloat = doc.isFlipped ? top : 0
          sv.contentView.scroll(to: NSPoint(x: sv.contentView.bounds.minX, y: y)); sv.reflectScrolledClipView(sv.contentView)
          TestDriver.log("sscroll end y=\(Int(y))")
          return true
        }
        guard let p = win.panel as? SettingsPanel, let id = args.last, let c = p.extras.control(id, in: p),
              let sv = c.enclosingScrollView, let doc = sv.documentView else { TestDriver.log("NO SETTING: \(rest)"); return false }
        c.window?.contentView?.layoutSubtreeIfNeeded()
        let r = c.convert(c.bounds, to: doc), visH = sv.contentView.bounds.height
        let top = max(0, doc.bounds.height - visH)
        let y = doc.isFlipped ? min(top, max(0, r.minY - 120)) : min(top, max(0, r.maxY + 120 - visH))
        sv.contentView.scroll(to: NSPoint(x: sv.contentView.bounds.minX, y: y)); sv.reflectScrolledClipView(sv.contentView)
        TestDriver.log("sscroll \(id) y=\(Int(y))")
        return true
      case "slayout":                                        // slayout fold|tabs|list: what the layout menu's pick does (0.9.11)
        guard win.panel is SettingsPanel, let m = args.first, ["fold", "tabs", "list"].contains(m) else { TestDriver.log("NO LAYOUT: \(rest)"); return false }
        SettingsLayout.mode = m; NotificationCenter.default.post(name: SettingsLayout.changed, object: nil); return true
      case "ssec":                                           // ssec all|none|<group>: the folding sections (none = what a first run shows)
        guard let p = win.panel as? SettingsPanel, let a = args.first else { TestDriver.log("NO SECTION: \(rest)"); return false }
        p.testSection(a); return true
      case "sgroup":                                         // sgroup <name>: tabs / list, that group on the page
        guard let p = win.panel as? SettingsPanel, let a = args.first else { TestDriver.log("NO GROUP: \(rest)"); return false }
        p.testGroup(a); return true
      case "sfind":                                          // sfind <words> | + | -: Find a setting (0.9.14), typed or stepped
        guard let p = win.panel as? SettingsPanel, !args.isEmpty else { TestDriver.log("NO FIND: \(rest)"); return false }
        p.testFind(args.joined(separator: " ")); return true
      case "m09save":                                        // the panel's Save button, pressed
        guard let p = win.panel as? SettingsPanel, let b = SettingsExtras.button(titled: "Save", in: p.view) else { TestDriver.log("NO SAVE: Settings is not open"); return false }
        b.performClick(nil); return true
      default: return nil
      }
    }
    TestSteps.dump { what, win in
      guard what == "m09" else { return nil }
      guard let p = win.panel as? SettingsPanel else { return ["m09 settings not open"] }
      return p.extras.dumpLines(p)
    }
  }
  static func button(titled t: String, in v: NSView) -> NSButton? {
    if let b = v as? NSButton, b.title == t { return b }
    for s in v.subviews { if let b = button(titled: t, in: s) { return b } }
    return nil
  }
}

/// the panel answers the driver's zones (it had none): every box, list and field under its Windows id, the folds, the buttons
extension SettingsPanel: TestZoneProviding {
  func testZones() -> [TestZone] { extras.zones(checks: checks, selects: selects, fields: fields) }
}
