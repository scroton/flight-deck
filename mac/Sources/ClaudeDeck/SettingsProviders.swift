// mac/Sources/ClaudeDeck/SettingsProviders.swift — package M09: what Settings.swift lacked against the Windows panel.
//   - ONE account table for every provider: Gemini rows join the Claude rows (a provider cell, sign in, the arrows that
//     give the new-session squares their order, "+ add Gemini account");
//   - Settings -> Providers: Claude's strip list, Gemini (agy): offer, remote control, full screen, session folder, strip list;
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
  init(view: NSStackView, provider: String, id: String, fixed: Bool) { self.view = view; self.provider = provider; self.id = id; self.fixed = fixed }
}

/// the bundled fonts folder: every .ttf / .otf / .ttc in `fonts/` of the app's Resources (or next to the executable, or the
/// folder CLAUDE_DECK_FONTS names) is registered for this process, so the list's Reddit Mono, JetBrains Mono ... work
/// without being installed (20-terminals.js setupFontControls bundled them with the Electron app). NO FONT FILES ARE IN THE
/// REPO YET: until they are added to the app bundle this finds nothing and changes nothing.
enum BundledFonts {
  private(set) static var registered: [String] = []
  static func register() {
    var dirs: [URL] = []
    if let r = Bundle.main.resourceURL { dirs += [r.appendingPathComponent("fonts"), r.appendingPathComponent("Fonts")] }
    if let e = Bundle.main.executableURL?.deletingLastPathComponent() { dirs.append(e.appendingPathComponent("fonts")) }
    if let o = ProcessInfo.processInfo.environment["CLAUDE_DECK_FONTS"], !o.isEmpty { dirs.append(URL(fileURLWithPath: o)) }
    for d in dirs {
      guard let files = try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil) else { continue }
      for f in files where ["ttf", "otf", "ttc"].contains(f.pathExtension.lowercased()) {
        var err: Unmanaged<CFError>?
        // VERIFY: CTFontManagerRegisterFontsForURL(_:_:_:) with .process, and a font registered twice answering false (ignored)
        if CTFontManagerRegisterFontsForURL(f as CFURL, .process, &err) { registered.append(f.lastPathComponent) }
      }
    }
  }
}

final class SettingsExtras: NSObject {
  // ------------------------------------------------------------------------------------------------ state
  weak var panel: SettingsPanel?
  var ctx: DeckPanelContext?
  var width: CGFloat = 532
  weak var stack: NSStackView?
  weak var acctStack: NSStackView?
  var installed = false, providersSent = false, rulesSent = false, agyFound = false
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

  static let accountsHint = "One row per account of every provider. Claude: the keyword(s) you type to run it, its config folder, and the short label shown in the sidebar; saving writes the alias file that userswitch reads too. Gemini: one row per Google account's own agy install (its agy if it has its own, and its home folder; both blank = the agy the deck found, in your own home). Every account gets its own new-session square, in this table's order (the arrows move a row). Sign in from the row's button; a Claude account's email appears after."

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
    toolHide = SettingsExtras.toolHideOrder

    // -- Accounts: the hint says every provider now; the Claude rows get a provider cell and arrows; Gemini rows join them
    if let h = st.arrangedSubviews.compactMap({ $0 as? NSTextField }).first(where: { $0.stringValue.hasPrefix("One row per Claude account") }) { h.stringValue = SettingsExtras.accountsHint }
    let all = s.arr("allAccountRows").compactMap { $0 as? JSONObject }
    var claudeInfo = all.filter { $0.str("provider") != "gemini" }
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
    if agyFound {
      var claudeSeen = 0, gemInserted = 0
      for a in all {
        if a.str("provider") != "gemini" { claudeSeen += 1; continue }
        let r = geminiRow(a)
        let pos = min(claudeSeen + gemInserted, at.arrangedSubviews.count)
        at.insertArrangedSubview(r.view, at: pos)
        r.view.widthAnchor.constraint(equalTo: at.widthAnchor).isActive = true
        tableRows.append(r); gemInserted += 1
      }
    }

    // -- after the Accounts block, before "Tiles": + add Gemini account, the rules, Providers
    let tiles = st.arrangedSubviews.first { ($0 as? NSTextField)?.stringValue == "TILES" }
    var cur: NSView? = nil
    if let t = tiles, let i = st.arrangedSubviews.firstIndex(of: t), i > 0 { cur = st.arrangedSubviews[i - 1] }
    if agyFound {
      let add = smallButton("+ add Gemini account", id: "acct-add-gem", tip: "A Google account with its own agy install: its agy (blank = the one found) and its home folder") { [weak self] in self?.addGemini() }
      cur = place([add], after: cur, in: st, rows: false)
    }
    if rulesSent { cur = place(rulesSection(s), after: cur, in: st) }
    if providersSent || agyFound {
      cur = heading(h3("Providers"), after: cur, in: st, gap: 16)
      cur = place(providersBlock(s), after: cur, in: st)
    }

    // -- Tiles: the narrow-sidebar order after "Sidebar on the", the tile buttons after the state-line hint
    if let sideRow = panel.selects["set-side"]?.superview {
      place([fold("set-toolhide", "Narrow sidebar: order in which the bottom icons hide", toolHideBody())], after: sideRow, in: st)
    }
    if let sRow = panel.checks["set-state-line"]?.superview, let i = st.arrangedSubviews.firstIndex(of: sRow), i + 1 < st.arrangedSubviews.count {
      place([fold("set-tb", "Tile buttons", tileButtonsBody(s))], after: st.arrangedSubviews[i + 1], in: st)
    }
    // -- Layout: the Shift tap after the F11 / F12 hint
    if let eRow = panel.checks["set-step-esc"]?.superview, let i = st.arrangedSubviews.firstIndex(of: eRow), i + 1 < st.arrangedSubviews.count {
      let on = (s["shiftTapZoom"] as? Bool) ?? ((s["shiftTapZoom"] as? NSNumber)?.boolValue ?? false)
      place([checkRow("A tap of Shift alone zooms, as the zoom key does", "set-shift-zoom", on)], after: st.arrangedSubviews[i + 1], in: st)
    }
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
      let b = smallButton("sign in", tip: "Opens a Gemini session under this account so you can sign in") { [weak self, weak r] in guard let r = r else { return }; self?.signIn(r) }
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
    let c = ctx?.controller
    c?.closePanel(); c?.newTile(spec)
  }

  // ------------------------------------------------------------------------------------------------ Providers (50-settings.js paintAgySettings)
  private func providersBlock(_ s: JSONObject) -> [NSView] {
    var out: [NSView] = []
    func strip(_ v: Any?) -> String { (v as? [Any] ?? []).compactMap { $0 as? String }.joined(separator: " ") }
    if providersSent {
      out.append(subhead("Claude"))
      if rulesSent { out.append(hint("What is kept out of Claude sessions is in Accounts, under \"What each account sees\": a rule \"hidden from provider claude\". None by default: Claude's own tools often need your variables.")) }
      else {
        out.append(textRow("Kept out of Claude sessions (removed from their environment)", "set-claude-strip", strip(s.obj("claude")["stripEnv"]), placeholder: "none"))
        out.append(hint("Variable names, separated by blanks. The deck starts every Claude session without them. None by default: Claude's own tools often need your variables."))
      }
    }
    if agyFound {
      let a = s.obj("agy")
      func on(_ k: String) -> Bool { (a[k] as? Bool) ?? ((a[k] as? NSNumber)?.boolValue ?? true) }
      out.append(subhead("Gemini (agy)"))
      out.append(checkRow("Offer Gemini sessions (their squares beside the accounts, and the palette)", "set-agy-on", on("enabled")))
      out.append(checkRow("Remote control: each Gemini session can also be reached from antigravity.google.com, a backup when the deck cannot be (agy --remote-control; from the next start or refresh)", "set-agy-rc", on("remoteControl")))
      out.append(checkRow("Full screen: the entry stays at the bottom of the pane and Gemini scrolls its own conversation, as a Claude pane does (agy's rendering mode, for the deck's tiles only; from the next start or refresh)", "set-agy-full", on("fullScreen")))
      out.append(textRow("Gemini session folder", "set-agy-cwd", a.str("cwd"), placeholder: "blank = ~/gemini if it exists, else your home folder"))
      if rulesSent { out.append(hint("What is kept out of Gemini sessions is in Accounts, under \"What each account sees\": the rules \"hidden from provider gemini\". The deck starts agy without those variables, so a Gemini session never sees their values.")) }
      else {
        out.append(textRow("Kept out of Gemini sessions (removed from their environment)", "set-agy-strip", strip(a["stripEnv"])))
        out.append(hint("Variable names, separated by blanks. The deck starts agy without them, so a Gemini session never sees those values."))
      }
      out.append(hint("Gemini accounts are rows of the Accounts table, one per Google account's own agy install (its home folder, and its own agy if it has one; both blank = the agy the deck found, in your own home). A Gemini tile shows a move button for each other account; a move copies its conversation to that install and resumes it there. Built, not yet tried against a real second install."))
      out.append(hint("A Gemini tile runs Google's terminal agent, agy, and keeps its conversation from its first prompt on: a refresh or a deck restart resumes it (agy --conversation). It never sleeps. Its bars show agy's own quota (the Gemini models' 5-hour and weekly limits), read every 5 minutes while a Gemini tile runs."))
    }
    return out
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
  func splitRows() -> (gemini: [JSONObject], order: [JSONObject]) {
    var accounts: [JSONObject] = [], order: [JSONObject] = []
    for r in rowsInOrder() {
      let lab = (r.label?.stringValue ?? "").trimmingCharacters(in: .whitespaces)
      let command = (r.kw?.stringValue ?? "").trimmingCharacters(in: .whitespaces), dir = (r.dir?.stringValue ?? "").trimmingCharacters(in: .whitespaces)
      if r.provider == "claude" {
        if let k = SettingsExtras.splitNames(command).first { order.append(["provider": "claude", "key": k]) }
        continue
      }
      let base = SettingsExtras.idFrom(r.id.isEmpty ? lab : r.id)
      if base.isEmpty { continue }
      var id = base, n = 2
      while accounts.contains(where: { $0.str("id") == id }) { id = String(base.prefix(21)) + "-" + String(n); n += 1 }
      accounts.append(["id": id, "label": lab.isEmpty ? String(id.prefix(8)) : lab, "exe": command, "home": dir])
      order.append(["provider": "gemini", "key": id])
    }
    return (accounts, order)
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
    let split = splitRows()
    if agyFound {
      var agy: JSONObject = ["enabled": on("set-agy-on"), "remoteControl": on("set-agy-rc"), "fullScreen": on("set-agy-full"), "cwd": val("set-agy-cwd")]
      if !rulesSent { agy["stripEnv"] = val("set-agy-strip") }          // (a deck with the rules table: its rows say it)
      agy["accounts"] = split.gemini; agy["listed"] = true
      out["agy"] = agy
    }
    out["accountOrder"] = split.order                                   // the rows' places, for the squares and the table (settings.accountOrder)
    if providersSent && !rulesSent { out["claude"] = ["stripEnv": val("set-claude-strip")] as [String: Any] }
    if rulesSent { for (k, v) in rulesPayload() { out[k] = v } }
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
    guard part.count == 3, let i = Int(part[1]) else { return nil }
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
    var out = ["m09 flags installed=\(installed ? 1 : 0) providersSent=\(providersSent ? 1 : 0) rulesSent=\(rulesSent ? 1 : 0) agyFound=\(agyFound ? 1 : 0)"]
    for (k, b) in panel.checks.merging(checks, uniquingKeysWith: { a, _ in a }).sorted(by: { $0.key < $1.key }) { out.append("m09 check \(k)=\(b.state == .on ? 1 : 0)") }
    for (k, p) in panel.selects.merging(pops, uniquingKeysWith: { a, _ in a }).sorted(by: { $0.key < $1.key }) { out.append("m09 select \(k)=\((p.selectedItem?.representedObject as? String) ?? "")") }
    for (k, f) in panel.fields.merging(fields, uniquingKeysWith: { a, _ in a }).sorted(by: { $0.key < $1.key }) { out.append("m09 edit \(k)='\(f.stringValue)'") }
    for (i, r) in rowsInOrder().enumerated() {
      out.append("m09 account \(i) provider=\(r.provider) id=\(r.id.isEmpty ? "(new)" : r.id) kw='\(r.kw?.stringValue ?? "")' dir='\(r.dir?.stringValue ?? "")' label='\(r.label?.stringValue ?? "")' fixed=\(r.fixed ? 1 : 0)")
    }
    out.append("m09 toolhide \(SettingsExtras.toolHideWords(toolHide).joined(separator: ","))")
    out += rulesDump()
    out.append("m09 folds \(SettingsExtras.openFolds.sorted().joined(separator: ","))")
    out.append("m09 fonts \(BundledFonts.registered.count)")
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
        if let b = c as? NSButton { b.state = ["on", "1", "true", "yes"].contains(v.lowercased()) ? .on : .off; b.sendAction(b.action, to: b.target) }
        else if let pop = c as? NSPopUpButton {
          guard let i = pop.itemArray.firstIndex(where: { ($0.representedObject as? String) == v || $0.title.hasPrefix(v) }) else { TestDriver.log("NO ITEM: m09set \(rest)"); return false }
          pop.selectItem(at: i); pop.sendAction(pop.action, to: pop.target)
        } else if let f = c as? NSTextField { f.stringValue = v }
        return true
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
