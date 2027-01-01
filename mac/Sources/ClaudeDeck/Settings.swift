// mac/Sources/ClaudeDeck/Settings.swift — the Settings panel: every section the deck's `getSettings` answers (Accounts,
// Tiles, Layout, Asks, Sleep, Notifications, Graphs, Terminal, Phone), saved as 50-settings.js saves it: the accounts
// (`saveAccounts`), then the labels keyed by what the deck resolved, then everything else (`saveSettings`).
// The settings themselves are the shared core's (core/deck/deck.cpp getSettings / applySettingsCall /
// saveAccountRows); this is the form. UNBUILT, UNTESTED on a Mac (written on Windows; the CI's `swift build` compiles it).
// JS mirrored: renderer/index.html #settings, renderer/js/50-settings.js (openSettings, the save, paintPhone, the new
// token), 20-terminals.js setupFontControls / effectiveFont. Windows counterpart: windows/src/settings.hpp
// (settingsFill = openSettings, settingsPayload = the object Save sends), app.cpp saveSettingsNow / settingsSaved.
// The controls keep the page's ids (set-font, set-effort, ...) so this reads against index.html line by line.
//
// It opens over the sidebar's side of the window, from just above the tool row to the top (the page widens the sidebar
// to 600 px and stands the panel above its tool row; 900 since 0.9.11). Esc or Cancel closes it; the gear or Cmd+, again
// closes it too. Its groups are shown one of three ways (0.9.11): SettingsLayout, below.
import AppKit

/// Esc anywhere in the panel closes it: a focused control's cancelOperation travels up the responder chain to here
private final class SettingsRootView: NSView {
  var onCancel: (() -> Void)?
  override var acceptsFirstResponder: Bool { true }           // it holds the keys while no box does, so Esc lands here
  override func cancelOperation(_ sender: Any?) { onCancel?() }
  override func keyDown(with event: NSEvent) { if event.keyCode == 53 { onCancel?() } else { super.keyDown(with: event) } }
}
private final class SettingsFlippedView: NSView { override var isFlipped: Bool { true } }
/// a label that does something when clicked (a checkbox row's label ticks its box, the phone link copies itself)
final class SettingsLabel: NSTextField {
  var onClick: (() -> Void)?
  override func mouseDown(with event: NSEvent) { if let f = onClick { f() } else { super.mouseDown(with: event) } }
}

/// 0.9.11 (2026-12-27: Settings had become one long page; shown three sketches he took all three): the panel's groups
/// are shown one of three ways - folding sections (the default; every group closed on a first run), tabs along the top, or
/// a list on the left. This Mac's own choice (UserDefaults settingsLayout / settingsOpen / settingsGroup), made in the menu
/// on a right-click of the Settings button or with the panel's own Layout button. Windows counterpart:
/// windows/src/settings.hpp (drawSettings: h3, the tabs, the list) and app.cpp openSettingsLayoutMenu. UNBUILT, UNTESTED on a Mac.
final class SettingsLayout: NSObject, NSMenuDelegate {
  static let shared = SettingsLayout()
  static let changed = Notification.Name("FlightDeckSettingsLayoutChanged")
  /// the groups in the panel's order, and a few words on each (a folded heading says them); ui.hpp settingsGroups
  static let groups: [(String, String)] = [
    ("Accounts", "the table of accounts, what each account sees"), ("Providers", "Claude, Gemini, Codex, Grok, the deck's skills"),
    ("Tiles", "how tiles look, their buttons, this computer's own tiles"), ("Layout", "the grid, windows, keys"),
    ("Asks", "ask pages, the asks tile"), ("Sleep", "idle sessions"), ("Notifications", "toasts, sound"),
    ("Graphs", "the usage bars: labels, names, colours"), ("Terminal", "font, animations, what sessions may do"), ("Phone", "the phone view")]
  // (a test run keeps none of it, and reads none: it starts as folding sections with every group open, the panel every
  // test before 0.9.11 walks)
  private static var testMode = "fold", testOpen: Set<String>? = nil, testGroup = ""
  static var mode: String {
    get {
      if TestHooks.active { return testMode }
      let m = UserDefaults.standard.string(forKey: "settingsLayout") ?? ""; return m == "tabs" || m == "list" ? m : "fold"
    }
    set { if TestHooks.active { testMode = newValue } else { UserDefaults.standard.set(newValue, forKey: "settingsLayout") } }
  }
  /// fold: the groups left open; none until one is opened
  static var open: Set<String> {
    get {
      if TestHooks.active { return testOpen ?? Set(groups.map { $0.0 }) }
      return Set(UserDefaults.standard.stringArray(forKey: "settingsOpen") ?? [])
    }
    set { if TestHooks.active { testOpen = newValue } else { UserDefaults.standard.set(Array(newValue).sorted(), forKey: "settingsOpen") } }
  }
  /// tabs / list: the group on the page ("" = the first there is)
  static var group: String {
    get { TestHooks.active ? testGroup : (UserDefaults.standard.string(forKey: "settingsGroup") ?? "") }
    set { if TestHooks.active { testGroup = newValue } else { UserDefaults.standard.set(newValue, forKey: "settingsGroup") } }
  }
  func menu() -> NSMenu { let m = NSMenu(); m.delegate = self; fill(m); return m }
  func menuNeedsUpdate(_ menu: NSMenu) { fill(menu) }
  private func fill(_ m: NSMenu) {
    m.removeAllItems()
    func add(_ title: String, _ what: String, on: Bool = false) {
      let i = NSMenuItem(title: title, action: #selector(pick(_:)), keyEquivalent: "")
      i.target = self; i.representedObject = what; i.state = on ? .on : .off
      m.addItem(i)
    }
    let mode = SettingsLayout.mode
    add("Settings as folding sections", "fold", on: mode == "fold")
    add("Settings as tabs along the top", "tabs", on: mode == "tabs")
    add("Settings as a list on the left", "list", on: mode == "list")
    if mode == "fold" { m.addItem(NSMenuItem.separator()); add("Open every section", "open"); add("Close every section", "close") }
  }
  @objc private func pick(_ sender: NSMenuItem) {
    let what = (sender.representedObject as? String) ?? ""
    if what == "open" { SettingsLayout.open = Set(SettingsLayout.groups.map { $0.0 }) }
    else if what == "close" { SettingsLayout.open = [] }
    else if what == "fold" || what == "tabs" || what == "list" { SettingsLayout.mode = what }
    else { return }
    NotificationCenter.default.post(name: SettingsLayout.changed, object: nil)
  }
}

final class SettingsPanel: NSObject, DeckPanel, NSTextFieldDelegate, NSTextViewDelegate {
  private let root = SettingsRootView()
  var view: NSView { root }
  private let ctx: DeckPanelContext
  private let scroll = NSScrollView()
  private let doc = SettingsFlippedView()
  private let stack = NSStackView()
  private let status = NSTextField(labelWithString: "")
  private var width: CGFloat = 532                           // the body's width: the panel's less its 14 px margins
  private var closeTimer: Timer?

  // the controls, under the page's ids
  var checks: [String: NSButton] = [:]                       // (internal, not private: SettingsProviders.swift's driver zones read them)
  var selects: [String: NSPopUpButton] = [:]
  var fields: [String: NSTextField] = [:]
  let extras = SettingsExtras()                              // M09: SettingsProviders.swift / SettingsRules.swift
  private var wells: [String: NSColorWell] = [:]
  private var askDeps: [NSView] = []
  private final class Acct { let row: NSStackView; let kw: NSTextField, dir: NSTextField, label: NSTextField; let key: String
    init(row: NSStackView, kw: NSTextField, dir: NSTextField, label: NSTextField, key: String) { self.row = row; self.kw = kw; self.dir = dir; self.label = label; self.key = key } }
  private var accts: [Acct] = []
  private var loadedAccountRows: [JSONObject] = []           // getSettings.accountRows as the deck gave them (id, email, keywords, dir)
  private var loadedSig: [String]?                           // the Claude table as loaded; nil until built
  private let acctStack = NSStackView()
  private var aliases: JSONObject = [:]
  private var pages: NSTextView?
  private let phoneLink = SettingsLabel(frame: .zero), phoneState = SettingsLabel(frame: .zero), phoneAssets = SettingsLabel(frame: .zero)
  private var fontPop: NSPopUpButton?, fontBox: NSTextField?
  private var fontSource = "select"                          // effectiveFont: the list or the box, whichever was touched last
  // 0.9.11: the groups, shown as SettingsLayout says (gatherGroups, applyLayout)
  private final class Group {
    let name: String; let head: NSView; let header: SettingsLabel; var rows: [NSView] = []
    init(name: String, head: NSView, header: SettingsLabel) { self.name = name; self.head = head; self.header = header }
  }
  private var groupList: [Group] = []
  private var natural: [ObjectIdentifier: Bool] = [:]        // a row's own hidden state; the layout's hiding lies over it
  private let tabsBar = NSSegmentedControl()                 // tabs: the groups' names under the head
  private let sideBar = NSStackView()                        // list: the names in a column on the left
  private var sideRows: [String: SettingsLabel] = [:]
  private var scrollTop: NSLayoutConstraint?, scrollLead: NSLayoutConstraint?
  private var appliedSide: CGFloat = 0                       // the room the list takes from the page now
  private static let sideW: CGFloat = 140
  private var layoutObserver: NSObjectProtocol?
  // 0.9.14: "Find a setting", the head's box (findRun, findGo, findStep)
  private let findBox = NSTextField()
  private let findSaid = NSTextField(labelWithString: "")
  private var findHits: [(group: String, row: NSView)] = []
  private var findAt = 0
  private var findLit: [(NSView, CGColor?)] = []             // the rows tinted now, each with what its layer had before
  /// a wrapping label's width while no list stands beside the page: what the list layout narrows it FROM (applyLayout)
  private let wrapBase = NSMapTable<NSTextField, NSNumber>.weakToStrongObjects()
  deinit { if let o = layoutObserver { NotificationCenter.default.removeObserver(o) } }

  init(context: DeckPanelContext) {
    ctx = context
    super.init()
    root.onCancel = { [weak self] in self?.close() }
    root.wantsLayer = true
    root.layer?.backgroundColor = Theme.rgb(0x141414).cgColor        // css .panel: #141414, a 1 px #2a2a2a line on top
    root.shadow = { let s = NSShadow(); s.shadowColor = NSColor.black.withAlphaComponent(0.66); s.shadowBlurRadius = 30; s.shadowOffset = NSSize(width: 0, height: 8); return s }()
    let line = NSView(); line.wantsLayer = true; line.layer?.backgroundColor = Theme.rgb(0x2a2a2a).cgColor

    // .panel-head: Settings · the status · Cancel · Save (it stays; the body scrolls)
    let title = NSTextField(labelWithString: "Settings"); title.font = NSFont.systemFont(ofSize: 14); title.textColor = Theme.fg
    status.font = Theme.subFont; status.textColor = Theme.rgb(0x8c8c8c); status.alignment = .right; status.lineBreakMode = .byTruncatingHead
    status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal); status.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelClicked)); cancel.bezelStyle = .rounded
    let save = NSButton(title: "Save", target: self, action: #selector(save)); save.bezelStyle = .rounded
    // the layout's own button (0.9.11): the menu a right-click on the Settings button opens
    let layoutBtn = NSButton(title: "Layout \u{25BE}", target: self, action: #selector(layoutClicked(_:))); layoutBtn.bezelStyle = .rounded
    layoutBtn.controlSize = .small; layoutBtn.font = NSFont.systemFont(ofSize: 11)
    layoutBtn.toolTip = "How Settings shows its groups: folding sections, tabs along the top, or a list on the left. Kept on this Mac. A right-click on the Settings button opens the same menu."
    // 0.9.14: a box that finds a setting by its words (Windows: settings.hpp, the head's box)
    findBox.placeholderString = "Find a setting"; findBox.font = NSFont.systemFont(ofSize: 11); findBox.controlSize = .small
    findBox.bezelStyle = .roundedBezel; findBox.delegate = self; findBox.lineBreakMode = .byTruncatingTail
    findBox.toolTip = "Type a word: Settings goes to the first row that has it. Return: the next one. Shift+Return: the one before. Esc: clear."
    findBox.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let findW = findBox.widthAnchor.constraint(equalToConstant: 170); findW.priority = NSLayoutConstraint.Priority(600); findW.isActive = true
    findSaid.font = Theme.subFont; findSaid.textColor = Theme.rgb(0x8c8c8c)
    // (0.9.14: the status alone takes the head's spare room. The Layout button hugged its words no harder than the
    // status did, and was the one stretched across the head)
    for v in [title, layoutBtn, findBox, findSaid, cancel, save] as [NSView] { v.setContentHuggingPriority(.defaultHigh, for: .horizontal) }
    status.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
    let head = NSStackView(views: [title, layoutBtn, findBox, findSaid, status, cancel, save]); head.orientation = .horizontal; head.spacing = 8; head.alignment = .centerY; head.distribution = .fill
    tabsBar.trackingMode = .selectOne; tabsBar.target = self; tabsBar.action = #selector(tabPicked)
    tabsBar.controlSize = .small; tabsBar.font = NSFont.systemFont(ofSize: 11)
    tabsBar.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    tabsBar.isHidden = true
    sideBar.orientation = .vertical; sideBar.alignment = .leading; sideBar.spacing = 8
    sideBar.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 6)
    sideBar.isHidden = true
    layoutObserver = NotificationCenter.default.addObserver(forName: SettingsLayout.changed, object: nil, queue: .main) { [weak self] _ in self?.applyLayout() }

    stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 6
    stack.edgeInsets = NSEdgeInsets(top: 4, left: 14, bottom: 14, right: 14)
    doc.addSubview(stack)
    scroll.documentView = doc; scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
    for v in [line, head, scroll, stack, doc, tabsBar, sideBar] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false }
    for v in [line, head, scroll, tabsBar, sideBar] as [NSView] { root.addSubview(v) }
    let sTop = scroll.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 6), sLead = scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor)
    scrollTop = sTop; scrollLead = sLead
    NSLayoutConstraint.activate([
      line.topAnchor.constraint(equalTo: root.topAnchor), line.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      line.trailingAnchor.constraint(equalTo: root.trailingAnchor), line.heightAnchor.constraint(equalToConstant: 1),
      head.topAnchor.constraint(equalTo: root.topAnchor, constant: 9), head.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
      head.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12), head.heightAnchor.constraint(equalToConstant: 26),
      sTop, sLead,
      tabsBar.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 6), tabsBar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
      tabsBar.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -12), tabsBar.heightAnchor.constraint(equalToConstant: 24),
      sideBar.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 6), sideBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      sideBar.widthAnchor.constraint(equalToConstant: SettingsPanel.sideW),
      scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor), scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
      doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor), doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
      doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
      stack.topAnchor.constraint(equalTo: doc.topAnchor), stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor), stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
    ])
    status.stringValue = "Loading\u{2026}"
    load()
  }

  // ---- DeckPanel
  /// over the sidebar's side (settings.sidebarSide), from just above the tool row up; 900 px wide (0.9.11, 2026-12-27:
  /// "increase it by 50%"; it was 600), or 70 % of a narrower window
  func preferredFrame(in b: CGRect) -> CGRect {
    let w = min(900, max(320, b.width * 0.7)), bottom: CGFloat = 40
    width = w - 28 - appliedSide
    let right = ctx.meta.settings.str("sidebarSide") == "right"
    return CGRect(x: right ? b.width - w : 0, y: bottom, width: w, height: max(200, b.height - bottom))
  }
  func opened(in window: NSWindow) { window.makeFirstResponder(root) }
  func handleKey(_ event: NSEvent) -> Bool {                 // Cmd+S saves (the window's other Cmd keys go on as usual)
    if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "s" { save(); return true }
    return false
  }

  // ---- openSettings(): every control takes the deck's value, or its default where the deck has none
  private func load() {
    ctx.conn.call("getSettings", []) { [weak self] r in
      guard let self = self else { return }
      switch r {
      case .success(let v): self.build(v as? JSONObject ?? [:]); self.gatherGroups(); self.applyLayout(); self.status.stringValue = ""
      case .failure(let e): self.status.stringValue = "Not loaded: \(e.message)"
      }
    }
  }

  private static let options: [String: [(String, String)]] = [
    "set-effort": [("tag", "tag"), ("color", "color (left border; whole border when selected)"), ("none", "nothing")],
    "set-side": [("left", "left"), ("right", "right")],
    "set-pinside": [("edge", "window edge"), ("centre", "terminal side")],
    "set-newpane": [("one", "one free cell, the first"), ("fill", "every free cell it can, as one pane"), ("none", "no pane: a tile in the sidebar")],
    "set-driver": [("auto", "auto: whoever is looking (a phone, else a remote desk, else the office deck)"), ("office", "the office deck (the deck's own windows)"),
                   ("phone", "the phone"), ("remote", "the remote desk (for the sessions it shows)")],
    "set-ask-picker": [("alongside", "shown, with a page beside it"), ("pane", "not shown: its questions go on a page")],
    "set-lbl-mode": [("reset", "reset time and reset day"), ("countdown", "time until reset (hours; days for the week, hours under 24 h; one line when both reset together)")],
    "set-resume": [("ask", "ask me each time"), ("full", "always resume the full session"), ("never", "full session, and tell Claude not to ask again for that session"), ("summary", "always resume from summary")],
    "set-phone-bind": [("tailscale", "the Tailscale interface only"), ("all", "every interface (the house LAN too)"), ("localhost", "localhost only (behind Tailscale Serve)")],
  ]
  /// 20-terminals.js setupFontControls: the deck's fonts, then the ones used before on this Mac (fontHistory)
  private static let fontNames = ["Cascadia Mono (default)", "Reddit Mono", "JetBrains Mono", "Fira Code", "Source Code Pro", "IBM Plex Mono", "Inconsolata", "Ubuntu Mono"]
  private static let barDefaults: [(String, String, String, String)] = [("session", "Session (5 h)", "#22c55e", "#ef4444"), ("week", "Week", "#22c55e", "#ef4444"),
                                                                        ("fable", "Fable (if applicable)", "#22d3ee", "#d946ef"), ("context", "Context", "#fbbf24", "#f97316")]

  private func build(_ s: JSONObject) {
    for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
    checks = [:]; selects = [:]; fields = [:]; wells = [:]; askDeps = []; accts = []; pages = nil
    groupList = []; natural = [:]                               // (gatherGroups fills them once the rows are in)
    aliases = s.obj("aliases")
    func num(_ v: Any?, _ d: String) -> String {               // a JSON number as the box shows it (true/false are NSNumbers too: not numbers here)
      if let t = v as? String { return t }
      guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return d }
      let x = n.doubleValue; return x == x.rounded() && abs(x) < 1e15 ? String(Int64(x)) : String(x)
    }
    func on(_ o: JSONObject, _ k: String, _ d: Bool) -> Bool { (o[k] as? Bool) ?? ((o[k] as? NSNumber).map { $0.boolValue } ?? d) }

    h3("Accounts")
    hint("One row per Claude account: the keyword(s) you type to run it, its config folder, and the short label shown in the sidebar. Saving writes the alias file that userswitch reads too. Sign in from the row's button once; the email appears after.")
    acctStack.orientation = .vertical; acctStack.alignment = .leading; acctStack.spacing = 5
    for v in acctStack.arrangedSubviews { acctStack.removeArrangedSubview(v); v.removeFromSuperview() }
    addRow(acctStack)
    loadedAccountRows = s.arr("accountRows").compactMap { $0 as? JSONObject }
    for r in loadedAccountRows { addAcct(r) }
    loadedSig = accts.map { SettingsPanel.rowSig($0.kw.stringValue, $0.dir.stringValue) }   // Save sends saveAccounts only when this changed
    let addBtn = smallButton("+ add account") { [weak self] in self?.addAcct(["keywords": [Any](), "dir": ""]) }
    stack.addArrangedSubview(addBtn)

    h3("Tiles")
    selectField("Effort level shown as", "set-effort", s.str("effortStyle"))
    selectField("Sidebar on the", "set-side", s.str("sidebarSide"))
    selectField("Pin sits on the", "set-pinside", s.str("pinSide"))
    selectField("A new session takes", "set-newpane", ["fill", "none"].contains(s.str("newSessionPane")) ? s.str("newSessionPane") : "one")   // 0.9.18; nothing saved = one
    hint("When panes are laid out on the grid. One free cell: the first, so the next new session finds the one beside it. Every free cell it can: the first free cell and each free cell that makes a rectangle with it (how it was before 0.9.18). No pane: it is a tile in the sidebar until you place it, and what is on show stays. The sessions a start page starts follow the same choice.")
    selectField("Size is driven by", "set-driver", SettingsPanel.driverMode(s.str("driver")))
    numField("Away after", [("set-away", "minutes with no input on any screen (0 = never); what sessions read as \"away\"", num(s["awayMinutes"], "30"))],
             tip: "The sessions the deck hosts can read where you are (deck-state.json): the office PC, a remote desk, or the phone - wherever you typed last. After this long with no input anywhere it says 'away'.")
    let ml = s.obj("msgLines")
    numField("Preview lines", [("set-msg-normal", "normal", num(ml["normal"], "3")), ("set-msg-wide", "wide", num(ml["wide"], "10"))])
    checkField("A line under each tile's name: where its conversation stands", "set-state-line", on(s, "stateLine", false))
    hint("The question a session asks you (its DECIDE, and the tile turns orange), else what it is waiting on, else Claude Code's recap, else the last paragraph of its last answer. The name is written from the first message and never changes; this line follows the conversation.")

    h3("Layout")
    hint("The terminal area is a grid of up to 4\u{00D7}4. Place a session with the number keys (hold the cells you want, in reading order \u{2014} 1\u{00A0}2\u{00A0}3 top row, 4\u{00A0}5\u{00A0}6 next \u{2014} and release) or by dragging a tile onto it. One shape for the whole deck; changing it clears the current arrangement.")
    let gr = s.obj("grid")
    numField("Grid", [("set-grid-rows", "rows", num(gr["rows"], "2")), ("set-grid-cols", "cols", num(gr["cols"], "2"))], between: "\u{00D7}")
    checkField("A session shows in one window at a time", "set-one-window", on(s, "oneWindow", true),
               tip: ctx.conn.isLocal ? "" : "The office deck's own windows. It changes nothing on this remote desk, which shows any session whatever a window there holds.")
    hint("On: moving a session to another window removes it from the one it was in (growing into a neighbouring region never removes). Off: it can be on screen in several windows; the focused window drives its size.")
    checkField("Esc during an F11 / F12 walk returns to where you started", "set-step-esc", on(s, "stepEscape", true))
    hint("Stepping with F11 / F12 (or Up / Down) is a preview until you click or type; the first Esc undoes the walk and reaches no session.")

    h3("Asks")
    hint("Claude sessions can put their questions for you on an ask page (the ask-page skill) instead of in their terminal: one card per question, answered with a click or a note. The asks tile at the top of the sidebar lists every session's, sessions outside the deck included: click it to answer them (F6 or F7 closes); F7 on a session shows just its own. Done types your answers into the session.")
    subhead("How sessions in the deck ask you")
    let ak = s.obj("asks")
    checkField("Use ask pages", "set-ask-pages", on(ak, "usePages", true),
               tip: "On: sessions use ask pages, by the rules below.\nOff: sessions in the deck never make a page; every question is asked in their terminal, Claude Code's own picker included. Nothing new shows in the asks tile (the recently answered stay).")
    checks["set-ask-pages"]?.target = self; checks["set-ask-pages"]?.action = #selector(paintAskDeps)
    numField("A page when a session has more than", [("set-ask-threshold", "questions", num(ak["deckThreshold"], ""))], dep: true, placeholder: "3",
             tip: "A session puts its questions on a page when it has MORE than this many at once; at or under it, it asks in its terminal.\nBlank = the skill's own number (3). 0 = always the page, never the terminal. A big number (99) = practically never a page by itself.")
    checkField("Also list terminal questions in the asks tile", "set-ask-background", on(ak, "background", true), dep: true,
               tip: "On: a question asked in the terminal (at or under the number above, or in Claude Code's own picker) also gets a page in the asks tile. Answer it in either place; answered from the tile, Done types your answers into the session and it carries on.\nOff: terminal questions stay in the terminal only.")
    selectField("Claude Code's own question picker", "set-ask-picker", ak.str("picker") == "pane" ? "pane" : "alongside", dep: true,
                tip: "Claude Code's own question picker (the numbered options in the terminal).\nShown: it appears as usual, with the same questions on a page beside it (F7); answer either one.\nNot shown: the session puts its questions on a page instead, and waits for your Done.")
    hint("\u{24D8} Questions in the terminal, answers from the asks tile too: hover here for the settings that do it.", color: Theme.ask).toolTip =
      "Every question in the terminal, every one answerable from the asks tile:\n1. Use ask pages: on\n2. A page when more than: 99 (no page on its own)\n3. Also list terminal questions in the asks tile: on\n4. Claude Code's own question picker: shown\nEach question then appears in its session's terminal AND in the asks tile. Answer in the terminal as usual, or in the tile: Done saves your answers to a file and tells the session where it is in one line; it reads them and carries on."
    subhead("What the deck shows")
    checkField("The asks tile at the top of the sidebar", "set-ask-tile", on(ak, "showTile", true),
               tip: "The asks tile at the top of the sidebar: every session's waiting questions and the recently answered ones. Off hides it; F7 on a session and the palette still open the asks.")
    checkField("Ask marks on session tiles and panes", "set-ask-marks", on(ak, "showMarks", true),
               tip: "A small ? mark with the number of questions on a session's tile and on its pane name: hollow = waiting, filled = answers in progress, a tick = sent and not yet read. Off hides the marks (the asks tile keeps its own).")
    subhead("After Done")
    checkField("Close the ask (F7 shows your answers again, read-only)", "set-ask-close", on(ak, "closeOnDone", true),
               tip: "On: Done closes a session's ask. F7 on that session shows what you sent, read-only, until it asks again. In the every-session view (F6 on the asks tile) it closes only when no other session is waiting.\nOff: it stays open, showing your answers read-only.")
    hint("Sessions in the deck read the first four at their next question (the deck writes them to deck.json in the skill's state folder). Sessions outside the deck keep the skill's own settings.")
    paintAskDeps()

    h3("Sleep")
    hint("A session nobody is looking at has its process killed and comes back with --resume the moment it is wanted \u{2014} on screen, typed into, or holding a prompt that is due. The conversation is untouched and resuming costs no tokens; a Claude process is about 244\u{00A0}MB, so this is where the deck\u{2019}s memory goes. A session that is busy, waiting on you, or holding a prompt never sleeps.")
    let hb = s.obj("hibernate")
    checkField("Sleep idle sessions", "set-hib-enabled", on(hb, "enabled", true))
    numField("After", [("set-hib-idle", "minutes idle", num(hb["idleMinutes"], "30"))])
    checkField("Keep pinned sessions awake", "set-hib-pinned", on(hb, "keepPinned", true))

    h3("Notifications")
    hint("Notifications while the deck is not the focused window. Clicking one brings the session up.")
    let nf = s.obj("notify")
    checksField("Notify when", [("set-notify-waiting", "a session waits for you", on(nf, "waiting", true)), ("set-notify-done", "a turn finishes", on(nf, "done", true)),
                                ("set-notify-asks", "a session asks you on a page", on(nf, "asks", true))])
    numField("Only turns longer than", [("set-notify-min", "seconds", num(nf["minTurnSec"], "20"))])
    checkField("Sound", "set-notify-sound", on(nf, "sound", true))

    h3("Graphs")
    let bl = s.obj("barLabels")
    checksField("Labels", [("set-lbl-time", "session", on(bl, "time", true)), ("set-lbl-day", "week", on(bl, "day", true))])
    selectField("Labels show", "set-lbl-mode", s.str("barLabelMode"))
    for (k, name, from, to) in SettingsPanel.barDefaults {                    // #bar-rows: show | name | from -> to
      let c = s.obj("bars").obj(k)
      let show = NSButton(checkboxWithTitle: "", target: nil, action: nil); show.state = on(c, "show", true) ? .on : .off; checks["b-show:" + k] = show
      let nm = field(c["name"] as? String ?? name, key: "b-name:" + k); nm.setContentHuggingPriority(.defaultLow, for: .horizontal)
      let f = well(c.str("from").isEmpty ? from : c.str("from"), key: "\(k):from", tip: "color at 0 %")
      let t = well(c.str("to").isEmpty ? to : c.str("to"), key: "\(k):to", tip: "color at 100 %")
      let row = hrow([show, nm, f, t]); row.distribution = .fill
      addRow(row)
    }

    h3("Terminal")
    numField("Font size", [("set-font", "", num(s["fontSize"], "14"))])
    numField("Zoomed pane font size", [("set-zoomfont", "", num(s["zoomFontSize"], "0"))],
             tip: "Font size while a pane is zoomed to fill the terminal area (double-click its name / F6). 0 = same as Font size.")
    fontRow(s.str("fontFamily").trimmingCharacters(in: .whitespaces))
    hint("Any font installed on this Mac works. The list names the deck's own (Reddit Mono, JetBrains Mono, Fira Code, Source Code Pro, IBM Plex Mono, Inconsolata, Ubuntu Mono) and the ones used before here; none of them was found bundled with this copy of the app (assets/fonts), so each works once it is installed. Blank = Cascadia Mono if installed, else SF Mono, Menlo or Monaco.")
    textField("New session folder", "set-cwd", s.str("cwd"))
    checkField("Answer the home-folder trust prompt automatically", "set-autotrust", on(s, "autoTrust", true))
    selectField("Large-session resume prompt", "set-resume", s.str("resumeChoice"))
    hint("Claude Code asks this whenever a big session is resumed, which the deck does on every restart, refresh and account move; the prompt itself costs nothing. Full keeps every detail (the first message afterwards re-reads the history once); summary shrinks the context so later turns cost less. Only \"don't ask again\" is remembered by Claude Code, per session.")
    checkField("Animations (rainbow drift for max, purple pulse for ultracode)", "set-anim", on(s, "animations", true))
    hint("Claude Code never remembers trust for a session rooted at your home folder, so it asks on every launch. With this on, the deck picks \"Yes, I trust this folder\" for you.")
    checkField("Type each file an auditor writes into its child without asking (off: each waits on the child's tile for Send)", "set-auditor-autosend", on(s, "auditorAutoSend", !Edition.isPublic))
    if !Edition.isPublic { hint("An auditor session (tile menu: Prompts, Make, Auditor) writes to-<n>.md in its inbox for its child n; the deck types that file into the child as your own message once the child is idle, and moves it to sent. A to-<n>.now.md file is typed at once, interrupting the child's turn (Esc). The inbox's log.md has one line per delivery or refusal.") }
    else { hint("An auditor session (tile menu: Prompts, Make, Auditor) writes to-<n>.md in its inbox for its child n. You delegate that writing to it: each file waits on the child's tile until you press Send (or, with this box ticked, is typed in for you once the child is idle), then moves to sent. A to-<n>.now.md file interrupts the child's turn (Esc). The inbox's log.md has one line per delivery or refusal.") }
    checkField("Send RESUME after a restart to paused sessions", "set-resume-after-restart", on(s, "resumeAfterRestart", true))
    hint("At the deck's next start, each tile still marked paused (the deck's Pause, or a PAUSE pasted into the session) gets the RESUME prompt by itself once its session is up and idle. Off: only \"Pause until restart\" tiles do; the others keep their mark until their next prompt.")
    checkField("Sessions may connect themselves to another session (deck-link connect)", "set-sessions-connect", on(s, "sessionsMayConnect", true))   // M15
    checkField("Sessions may manage tiles: list, end, sleep, wake, rename, close (deck-ctl)", "set-sessions-manage", on(s, "sessionsMayManage", false))   // 0.9.2
    checkField("Sessions may send their own Send pages: each text is typed with a first line saying which session sent it, not you (deck-ctl send)", "set-sessions-send", on(s, "sessionsMaySend", true))   // 0.9.14
    checkField("Sessions may make pages that run commands: you read them in the asks tile, and only your press on this computer runs them", "set-sessions-run", on(s, "sessionsMayRunPages", true))   // core/deck/runpage.hpp
    checkField("Tell idle sessions about new lines on the board (a reply to a session's own line is always typed to it)", "set-board-hint", on(s, "boardHint", false))   // the board (core/deck/board.hpp)
    checkField("Sessions may post a short line for every session (typed to each as it works; an idle one is not woken for it)", "set-board-everyone", on(s, "boardEveryone", true))   // 0.9.13 (deck-board post --everyone)
    hint("A tile's menu has Connect with\u{2026}: the two sessions are each told who the other is and how to message it, and every message the deck carries says which session sent it, never you. With this on, a session can also open a connection itself; it must say why, and both sessions are told a session opened it. Off: only your Connect with\u{2026} does.")
    numField("Tell a working session to think about compacting past", [("set-compact-nudge", "thousand tokens of context (0 = never)", num(s["compactNudgeK"], "0"))])   // 0.9.9 (the core's compactNudgeTick)
    hint("A Claude, Gemini or Codex session whose context has passed this size gets a note from the deck while it works, typed between two of its steps: think about compacting, at a point that suits the work. The session chooses the moment, saves its state and asks the deck for the compaction (deck-ctl compact); the deck forces nothing. One note per fill, none to an idle session and none into a question. Its words: claude.compact-nudge (gemini., codex.) in the prompts folder. A Grok session gets none. A Claude session is measured against its own auto-compact size (Claude Code's setting: 400 unless you raised it). Its note comes at three quarters of that size where that is less than the size here, and a second, firmer note at 85 % of it, shortly before Claude Code would compact the session by itself. With an auto-compact size of 1M, 400 is a sensible size here.")
    textField("Claude models of your own", "set-claude-models", s.str("claudeModels"))   // core/deck/tilemodel.hpp parseUserModelRows
    hint("Rows of your own for a Claude tile's Model menu, with ; between them. \"Name = model-id\" adds a row, or renames one that is there. \"-model-id\" takes a row out of the menu. \"opus = model-id\" says what a word means for deck-tile-model (any one lower-case word, so one of your own works too). The deck adds rows by itself for models its own sessions run and for the ones on the published list, and opus, sonnet, haiku and fable mean the newest row of their kind unless you say otherwise here. A tile keeps the full id it was given, so nothing here moves a tile.")
    if Edition.isPublic {                                     // the public build's opt-ins (core/deck/edition.hpp)
      h3("Usage")
      checkField("Live usage bars", "set-usage-live", on(s, "usageLive", false))
      hint("Reads your Claude Code sign-in to fetch your usage from Anthropic; not an official API. Off (the default): the deck reads none of it and the usage bars stay empty.")
      checkField("Cloud session list", "set-cloud-live", on(s, "cloudLive", false))
      hint("Reads your Claude Code sign-in to list your cloud sessions; not an official API. Off (the default): the deck reads none of it, lists no cloud session under Elsewhere and shows no cloud tile's status.")
    }

    h3("Phone")
    hint("Serves this deck as a phone-sized page: the same tiles, usage bars and account moves, plus the terminals themselves. It listens on the Tailscale interface only \u{2014} not the house LAN, never the internet \u{2014} and the token in the link guards it anyway. The sessions stay on this Mac; the phone is a second view of them.")
    let ph = s.obj("phoneStatus")
    checkField("Serve the phone view", "set-phone-on", on(ph, "enabled", false))
    numField("Port", [("set-phone-port", "", num(ph["port"], "8788"))])
    selectField("Listen on", "set-phone-bind", ph.str("bind"))
    let linkLabel = label("Link")
    let copy = smallButton("copy") { [weak self] in self?.copyLink() }
    let newToken = smallButton("new token") { [weak self] in self?.askNewToken() }; newToken.contentTintColor = Theme.danger
    let lr = NSStackView(); lr.orientation = .horizontal; lr.spacing = 4
    lr.addView(linkLabel, in: .leading); lr.addView(copy, in: .trailing); lr.addView(newToken, in: .trailing)
    addRow(lr)
    for l in [phoneLink, phoneState, phoneAssets] { SettingsPanel.wrapping(l, width: width) }
    phoneLink.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular); phoneLink.textColor = Theme.fg; phoneLink.toolTip = "Click to copy the link"
    phoneLink.onClick = { [weak self] in self?.copyLink() }                 // clicking the link copies it too (50-settings.js)
    phoneState.font = Theme.subFont; phoneState.textColor = Theme.rgb(0x8c8c8c)
    phoneAssets.font = Theme.subFont; phoneAssets.textColor = Theme.rgb(0xf87171)
    for l in [phoneLink, phoneState, phoneAssets] { stack.addArrangedSubview(l) }
    paintPhone(ph)
    stack.addArrangedSubview(label("Pages on the phone"))
    let ps = NSTextView.scrollableTextView(); let tv = ps.documentView as! NSTextView
    tv.isRichText = false; tv.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular); tv.textColor = Theme.fg; tv.backgroundColor = Theme.rgb(0x0f0f0f)
    tv.insertionPointColor = Theme.fg; tv.isAutomaticQuoteSubstitutionEnabled = false; tv.isAutomaticDashSubstitutionEnabled = false; tv.isContinuousSpellCheckingEnabled = false
    tv.string = s.arr("pages").compactMap { $0 as? JSONObject }.map { "\($0.str("label")) = \($0.str("file"))" }.joined(separator: "\n")
    tv.delegate = self
    ps.borderType = .bezelBorder; ps.hasVerticalScroller = true
    ps.heightAnchor.constraint(equalToConstant: 3 * 17 + 10).isActive = true
    addRow(ps); pages = tv
    defer { extras.install(panel: self, settings: s, stack: stack, acctStack: acctStack, width: width, ctx: ctx) }   // M09: runs when build ends; puts its blocks in their places
    hint("One per line, Label = full path of an .html file. Each becomes a button in the phone's top bar that opens the file as it is on this Mac now (and any .html file beside it that the page links to). For self-contained pages, like a report a scheduled job rewrites.")
  }

  // ---- 0.9.11: the groups, shown as SettingsLayout says
  /// after `build` (and the extras' install, which runs as build ends): which rows of the stack belong to which group. A
  /// group begins at its heading (the upper-case label h3 makes); a heading the extras hid (Usage: its rows went to
  /// Providers) begins none. Each group gets a header of its own before its heading - the bar a folding section is opened
  /// and closed with - and the heading itself is hidden from then on (the header, the tabs or the list say the name).
  private func gatherGroups() {
    groupList = []; natural = [:]
    findHits = []; findLit = []; wrapBase.removeAllObjects()
    var names: [String: String] = [:]
    for g in SettingsLayout.groups { names[g.0.uppercased()] = g.0 }
    for v in stack.arrangedSubviews {
      natural[ObjectIdentifier(v)] = v.isHidden
      if let t = v as? NSTextField, let name = names[t.stringValue], !v.isHidden, !groupList.contains(where: { $0.name == name }) {
        let header = SettingsLabel(frame: .zero)
        header.isEditable = false; header.isSelectable = false; header.isBordered = false; header.drawsBackground = false
        header.lineBreakMode = .byTruncatingTail; header.maximumNumberOfLines = 1
        header.toolTip = "Click to open this group, or to fold it away"
        header.onClick = { [weak self] in self?.toggleGroup(name) }
        groupList.append(Group(name: name, head: v, header: header))
      } else if let g = groupList.last { g.rows.append(v) }
    }
    for g in groupList {
      guard let i = stack.arrangedSubviews.firstIndex(of: g.head) else { continue }
      stack.insertArrangedSubview(g.header, at: i)
      g.header.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28).isActive = true
      if i > 0 { stack.setCustomSpacing(10, after: stack.arrangedSubviews[i - 1]) }
    }
    tabsBar.segmentCount = groupList.count
    for (i, g) in groupList.enumerated() { tabsBar.setLabel(g.name, forSegment: i) }
    for v in sideBar.arrangedSubviews { sideBar.removeArrangedSubview(v); v.removeFromSuperview() }
    sideRows = [:]
    for g in groupList {
      let l = SettingsLabel(frame: .zero); l.stringValue = g.name
      l.isEditable = false; l.isSelectable = false; l.isBordered = false; l.drawsBackground = false; l.font = Theme.menuFont
      let name = g.name
      l.onClick = { [weak self] in self?.pickGroup(name) }
      sideBar.addArrangedSubview(l); sideRows[g.name] = l
    }
  }
  /// a group's boxes, lists and text boxes (a folded heading says how many it holds)
  private func controlCount(_ g: Group) -> Int {
    var boxes = Set<ObjectIdentifier>()
    for b in checks.values { boxes.insert(ObjectIdentifier(b)) }
    for b in extras.checks.values { boxes.insert(ObjectIdentifier(b)) }
    func count(_ v: NSView) -> Int {
      if v is NSPopUpButton { return 1 }
      if let b = v as? NSButton { return boxes.contains(ObjectIdentifier(b)) ? 1 : 0 }
      if let t = v as? NSTextField { return t.isEditable ? 1 : 0 }
      var n = 0
      for c in v.subviews { n += count(c) }
      return n
    }
    var n = 0
    for v in g.rows { n += count(v) }
    return n
  }
  private func headerText(_ g: Group, open: Bool) -> NSAttributedString {
    let s = NSMutableAttributedString(string: open ? "\u{25BE}  " : "\u{25B8}  ", attributes: [.font: Theme.menuFont, .foregroundColor: Theme.fgDim])
    s.append(NSAttributedString(string: g.name, attributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), .foregroundColor: Theme.fg]))
    var tail = ""
    for x in SettingsLayout.groups where x.0 == g.name { tail = "    " + x.1 }
    if !open { let n = controlCount(g); tail += "    \u{00B7}  \(n) " + (n == 1 ? "setting" : "settings") }
    s.append(NSAttributedString(string: tail, attributes: [.font: Theme.subFont, .foregroundColor: Theme.rgb(0x8c8c8c)]))
    return s
  }
  /// the layout over the rows: a group that is not on the page has its rows hidden (a row's own hidden state stays under
  /// it: `natural`); the tabs' row or the list's column shows for its layout, and the page makes room for it
  private func applyLayout() {
    guard !groupList.isEmpty else { return }
    var mode = SettingsLayout.mode
    if mode == "list" && root.bounds.width > 0 && root.bounds.width < 480 { mode = "tabs" }   // (too narrow for the column: the names as tabs)
    let open = SettingsLayout.open
    var sel = SettingsLayout.group
    if !groupList.contains(where: { $0.name == sel }) { sel = groupList[0].name }
    for g in groupList {
      let shown = mode == "fold" ? open.contains(g.name) : g.name == sel
      g.head.isHidden = true
      g.header.isHidden = mode != "fold"
      g.header.attributedStringValue = headerText(g, open: shown)
      for v in g.rows { v.isHidden = !shown || (natural[ObjectIdentifier(v)] ?? false) }
    }
    tabsBar.isHidden = mode != "tabs"; sideBar.isHidden = mode != "list"
    for (i, g) in groupList.enumerated() where g.name == sel { tabsBar.selectedSegment = i }
    for (name, l) in sideRows {
      l.textColor = name == sel ? Theme.fg : Theme.fgDim
      l.font = name == sel ? NSFont.systemFont(ofSize: 12.5, weight: .semibold) : Theme.menuFont
    }
    scrollTop?.constant = mode == "tabs" ? 6 + 24 + 6 : 6
    let side: CGFloat = mode == "list" ? SettingsPanel.sideW : 0
    scrollLead?.constant = side
    if side != appliedSide {                                   // the page beside the list is narrower: its wrapping labels follow
      let was = appliedSide, d = side - appliedSide; appliedSide = side
      let full = max(120, width + was)                         // the body's width with no list beside it
      width -= d; extras.width -= d
      // 0.9.14: a label as wide as the row gives the list its whole width; a label that has a share of its row (a field's
      // name beside its box) keeps that share. Each label's width without the list is remembered, so that going back
      // and forth leaves it as it was; a label made while the list stood there is reckoned back from what it got.
      func walk(_ v: NSView) {
        if let t = v as? NSTextField, t.preferredMaxLayoutWidth > 0 {
          let now = t.preferredMaxLayoutWidth
          let base: CGFloat
          if let b = wrapBase.object(forKey: t) { base = CGFloat(b.doubleValue) }
          else if was == 0 { base = now }
          else { base = now >= full - was - 60 ? now + was : now * full / max(1, full - was) }
          wrapBase.setObject(NSNumber(value: Double(base)), forKey: t)
          let fit = base >= full - 60 ? base - side : base * (full - side) / full
          t.preferredMaxLayoutWidth = max(min(base, 40), fit)
        }
        for c in v.subviews { walk(c) }
      }
      walk(stack)
    }
  }
  // ---- 0.9.14: Find a setting. Every row of the page whose words hold what is typed is a hit, and so is a group whose
  // name does. The panel goes to one of them - its group opened (folding sections) or put on the page (tabs, list), the
  // row 120 points under the head - and tints the hits, the one gone to more. Return in the box goes to the next,
  // Shift+Return to the one before, round and round. Windows counterpart: windows/src/settings.hpp (findNote, the
  // head's box). UNBUILT, UNTESTED on a Mac.
  private static func words(of row: NSView) -> String {
    var out: [String] = []
    func walk(_ v: NSView, top: Bool) {
      if !top && v.isHidden { return }                         // (the row itself may be off the page: its group is folded)
      if v is NSPopUpButton { return }
      if let t = v as? NSTextField { if !t.isEditable { out.append(t.stringValue) } }
      else if let b = v as? NSButton { out.append(b.title) }
      for c in v.subviews { walk(c, top: false) }
    }
    walk(row, top: true)
    return out.joined(separator: " ").lowercased()
  }
  private func findRun(go: Bool) {
    for (v, c) in findLit { v.layer?.backgroundColor = c }
    findLit = []; findHits = []
    let q = findBox.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
    if q.isEmpty || groupList.isEmpty { findSaid.stringValue = ""; return }
    for g in groupList {
      if g.name.lowercased().contains(q) { findHits.append((group: g.name, row: g.header as NSView)) }
      for r in g.rows where !(natural[ObjectIdentifier(r)] ?? false) && SettingsPanel.words(of: r).contains(q) { findHits.append((group: g.name, row: r)) }
    }
    if findHits.isEmpty { findSaid.stringValue = "no match"; return }
    if findAt < 0 || findAt >= findHits.count { findAt = 0 }
    findSaid.stringValue = "\(findAt + 1) of \(findHits.count)"
    for (i, h) in findHits.enumerated() {
      h.row.wantsLayer = true
      findLit.append((h.row, h.row.layer?.backgroundColor))
      h.row.layer?.backgroundColor = Theme.rgb(0x0075ff).withAlphaComponent(i == findAt ? 0.28 : 0.10).cgColor
    }
    if go { findGo() }
  }
  private func findGo() {
    guard findAt >= 0, findAt < findHits.count else { return }
    let h = findHits[findAt]
    if SettingsLayout.mode == "fold" { var o = SettingsLayout.open; if !o.contains(h.group) { o.insert(h.group); SettingsLayout.open = o } }
    else { SettingsLayout.group = h.group }
    applyLayout()
    root.layoutSubtreeIfNeeded()
    let r = h.row.convert(h.row.bounds, to: doc)
    let top = max(0, doc.bounds.height - scroll.contentView.bounds.height)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: min(top, max(0, r.minY - 120)))); scroll.reflectScrolledClipView(scroll.contentView)
  }
  private func findStep(_ d: Int) {
    guard !findHits.isEmpty else { return }
    findAt = (findAt + d + findHits.count) % findHits.count
    findRun(go: true)
  }
  /// (the driver) sfind <words>: the box typed into; sfind + / sfind -: Return / Shift+Return in it; and what `dump m09`
  /// says of it
  func testFind(_ a: String) {
    if a == "+" { findStep(1) } else if a == "-" { findStep(-1) } else { findBox.stringValue = a; findAt = 0; findRun(go: true) }
  }
  func findLine() -> String {
    let g = findAt < findHits.count ? findHits[findAt].group : ""
    return "m09 find '\(findBox.stringValue)' hits=\(findHits.count) at=\(findHits.isEmpty ? 0 : findAt + 1) group=\(g) said='\(findSaid.stringValue)'"
  }
  /// a row's own show / hide (the phone's link while there is none, the Deck skills block): the layout's hiding of its
  /// group lies over it
  func setRowHidden(_ v: NSView, _ hidden: Bool) {
    v.isHidden = hidden
    if groupList.isEmpty { return }
    natural[ObjectIdentifier(v)] = hidden
    applyLayout()
  }
  private func toggleGroup(_ name: String) {
    var o = SettingsLayout.open
    if o.contains(name) { o.remove(name) } else { o.insert(name) }
    SettingsLayout.open = o
    applyLayout()
  }
  private func pickGroup(_ name: String) {
    SettingsLayout.group = name
    applyLayout()
    scroll.contentView.scroll(to: NSPoint(x: 0, y: 0)); scroll.reflectScrolledClipView(scroll.contentView)
  }
  /// (the driver) ssec all | none | <group>: the folding sections all open, all closed (what a first run shows), or one
  /// clicked; sgroup <name>: tabs / list, that group on the page; and what `dump m09` says of the layout
  func testSection(_ a: String) {
    if a == "all" { SettingsLayout.open = Set(SettingsLayout.groups.map { $0.0 }); applyLayout() }
    else if a == "none" { SettingsLayout.open = []; applyLayout() }
    else { toggleGroup(a) }
  }
  func testGroup(_ name: String) { pickGroup(name) }
  func layoutLine() -> String {
    var shown: [String] = [], all: [String] = [], headers = 0
    for g in groupList {
      all.append(g.name)
      if g.rows.contains(where: { !$0.isHidden }) { shown.append(g.name) }
      if !g.header.isHidden { headers += 1 }
    }
    return "m09 layout mode=\(SettingsLayout.mode) groups=\(all.joined(separator: ",")) rows-shown=\(shown.joined(separator: ",")) headers=\(headers) tabs=\(tabsBar.isHidden ? 0 : 1) list=\(sideBar.isHidden ? 0 : 1)"
  }
  @objc private func tabPicked() { let i = tabsBar.selectedSegment; if i >= 0 && i < groupList.count { pickGroup(groupList[i].name) } }
  @objc private func layoutClicked(_ sender: NSButton) {
    let m = SettingsLayout.shared.menu()
    if TestHooks.active { TestHooks.lastMenu = m; return }      // (never popped in a test: tracking blocks the run loop)
    m.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
  }

  // ---- the page's blocks
  private func h3(_ t: String) {
    if let last = stack.arrangedSubviews.last { stack.setCustomSpacing(16, after: last) }
    let l = NSTextField(labelWithString: t.uppercased()); l.font = NSFont.systemFont(ofSize: 11, weight: .semibold); l.textColor = Theme.rgb(0xb4b4b4)
    stack.addArrangedSubview(l)
  }
  private func subhead(_ t: String) {
    if let last = stack.arrangedSubviews.last { stack.setCustomSpacing(12, after: last) }
    let l = NSTextField(labelWithString: t); l.font = NSFont.systemFont(ofSize: 11, weight: .semibold); l.textColor = Theme.fgDim
    stack.addArrangedSubview(l)
  }
  @discardableResult private func hint(_ t: String, color: NSColor = Theme.rgb(0x8c8c8c)) -> NSTextField {
    let l = SettingsLabel(frame: .zero); l.stringValue = t; SettingsPanel.wrapping(l, width: width); l.font = Theme.subFont; l.textColor = color
    stack.addArrangedSubview(l); return l
  }
  private static func wrapping(_ l: NSTextField, width: CGFloat) {
    l.isEditable = false; l.isSelectable = false; l.isBordered = false; l.drawsBackground = false
    l.lineBreakMode = .byWordWrapping; l.cell?.wraps = true; l.cell?.isScrollable = false; l.maximumNumberOfLines = 0
    l.preferredMaxLayoutWidth = width
  }
  private func label(_ t: String, width w: CGFloat = 0) -> SettingsLabel {
    let l = SettingsLabel(frame: .zero); l.stringValue = t; SettingsPanel.wrapping(l, width: w > 0 ? w : width); l.font = Theme.menuFont; l.textColor = Theme.fg
    return l
  }
  private func hrow(_ views: [NSView]) -> NSStackView { let r = NSStackView(views: views); r.orientation = .horizontal; r.spacing = 6; r.alignment = .centerY; return r }
  /// a row as wide as the body (the stack's width less its 14 px insets, so a scroller that takes room narrows it too)
  private func addRow(_ row: NSView) {
    stack.addArrangedSubview(row)
    row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28).isActive = true
  }
  private func field(_ value: String, key: String, w: CGFloat = 0, placeholder: String = "") -> NSTextField {
    let f = NSTextField(string: value); f.font = Theme.menuFont; f.placeholderString = placeholder; f.delegate = self
    if w > 0 { f.widthAnchor.constraint(equalToConstant: w).isActive = true }
    fields[key] = f
    return f
  }
  private func well(_ hex: String, key: String, tip: String) -> NSColorWell {
    let w = NSColorWell(frame: NSRect(x: 0, y: 0, width: 34, height: 20)); w.color = SettingsPanel.color(hex) ?? .white; w.toolTip = tip
    w.widthAnchor.constraint(equalToConstant: 34).isActive = true; w.heightAnchor.constraint(equalToConstant: 20).isActive = true
    wells[key] = w
    return w
  }
  private final class Action: NSObject { let run: () -> Void; init(_ run: @escaping () -> Void) { self.run = run }; @objc func fire() { run() } }
  private var actions: [Action] = []                         // the small buttons' closures (a button holds its target weakly)
  private func smallButton(_ title: String, _ run: @escaping () -> Void) -> NSButton {
    let a = Action(run); actions.append(a)
    let b = NSButton(title: title, target: a, action: #selector(Action.fire)); b.bezelStyle = .rounded; b.controlSize = .small; b.font = NSFont.systemFont(ofSize: 11)
    return b
  }
  /// .field.check: the box, then its label (clicking the label ticks the box too); `dep`: greyed with "Use ask pages" off
  private func checkField(_ text: String, _ key: String, _ value: Bool, dep: Bool = false, tip: String = "") {
    let b = NSButton(checkboxWithTitle: "", target: nil, action: nil); b.state = value ? .on : .off
    let l = label(text, width: width - 26)
    l.onClick = { [weak b] in guard let b = b, b.isEnabled else { return }; b.state = b.state == .on ? .off : .on; b.sendAction(b.action, to: b.target) }
    let row = hrow([b, l]); row.alignment = .top
    if !tip.isEmpty { row.toolTip = tip; l.toolTip = tip; b.toolTip = tip }
    checks[key] = b
    if dep { askDeps.append(row) }
    addRow(row)
  }
  /// .field: the label left, the list right (its list opens as the system's menu)
  private func selectField(_ text: String, _ key: String, _ value: String, dep: Bool = false, tip: String = "") {
    let p = NSPopUpButton(frame: .zero, pullsDown: false); p.font = Theme.menuFont
    for (v, t) in SettingsPanel.options[key] ?? [] { p.addItem(withTitle: t); p.lastItem?.representedObject = v }
    if let i = (SettingsPanel.options[key] ?? []).firstIndex(where: { $0.0 == value }) { p.selectItem(at: i) } else { p.selectItem(at: 0) }
    p.widthAnchor.constraint(lessThanOrEqualToConstant: width * 0.58).isActive = true
    let l = label(text, width: width * 0.4)
    let row = NSStackView(); row.orientation = .horizontal; row.spacing = 8; row.alignment = .centerY
    row.addView(l, in: .leading); row.addView(p, in: .trailing)
    if !tip.isEmpty { row.toolTip = tip; l.toolTip = tip; p.toolTip = tip }
    selects[key] = p
    if dep { askDeps.append(row) }
    addRow(row)
  }
  /// label ... [number] hint [number] hint
  private func numField(_ text: String, _ nums: [(String, String, String)], between: String? = nil, dep: Bool = false, placeholder: String = "", tip: String = "") {
    let row = NSStackView(); row.orientation = .horizontal; row.spacing = 4; row.alignment = .centerY
    let l = label(text, width: width * 0.45); row.addView(l, in: .leading)
    for (i, n) in nums.enumerated() {
      if i > 0, let b = between { row.addView(hintLabel(b), in: .trailing) }
      row.addView(field(n.2, key: n.0, w: 64, placeholder: placeholder), in: .trailing)
      if !n.1.isEmpty { row.addView(hintLabel(n.1, maxWidth: width * 0.5), in: .trailing) }
    }
    if !tip.isEmpty { row.toolTip = tip; l.toolTip = tip }
    if dep { askDeps.append(row) }
    addRow(row)
  }
  private func hintLabel(_ t: String, maxWidth: CGFloat = 0) -> NSTextField {
    let l = NSTextField(labelWithString: t); l.font = Theme.subFont; l.textColor = Theme.rgb(0x8c8c8c)
    if maxWidth > 0 { SettingsPanel.wrapping(l, width: maxWidth); l.font = Theme.subFont }
    return l
  }
  private func textField(_ text: String, _ key: String, _ value: String) {
    let f = field(value, key: key); f.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let row = hrow([label(text, width: width * 0.4), f]); row.distribution = .fill
    addRow(row)
  }
  /// .labels-field: the label, then ticks along the row
  private func checksField(_ text: String, _ cs: [(String, String, Bool)]) {
    var views: [NSView] = [label(text, width: width * 0.3)]
    for c in cs { let b = NSButton(checkboxWithTitle: c.1, target: nil, action: nil); b.state = c.2 ? .on : .off; b.font = NSFont.systemFont(ofSize: 12); checks[c.0] = b; views.append(b) }
    let row = hrow(views); row.spacing = 10
    addRow(row)
  }
  /// Font: the list (the deck's fonts and the ones used before) and the free-text box; the one touched last counts, the other is greyed
  private func fontRow(_ cur: String) {
    var names = SettingsPanel.fontNames
    for h in SettingsPanel.fontHistory where !h.isEmpty && !names.contains(where: { $0.lowercased() == h.lowercased() }) { names.append(h) }
    let p = NSPopUpButton(frame: .zero, pullsDown: false); p.font = Theme.menuFont; p.toolTip = "Fonts the deck knows and ones you have used before"
    for n in names { p.addItem(withTitle: n); p.lastItem?.representedObject = n == "Cascadia Mono (default)" ? "" : n }
    let inList = cur.isEmpty || names.contains { $0.lowercased() == cur.lowercased() }
    if inList, let i = names.firstIndex(where: { (cur.isEmpty && $0 == "Cascadia Mono (default)") || $0.lowercased() == cur.lowercased() }) { p.selectItem(at: i) }
    p.target = self; p.action = #selector(fontPicked)
    p.widthAnchor.constraint(equalToConstant: max(120, (width - 60) / 2)).isActive = true
    let box = field(cur, key: "set-fontfamily", placeholder: "or type a font name"); box.setContentHuggingPriority(.defaultLow, for: .horizontal)
    fontPop = p; fontBox = box; fontSource = inList ? "select" : "box"
    let row = hrow([label("Font", width: 40), p, box]); row.distribution = .fill
    addRow(row)
    paintFont()
  }
  @objc private func fontPicked() { fontSource = "select"; fontBox?.stringValue = (fontPop?.selectedItem?.representedObject as? String) ?? ""; paintFont() }
  private func paintFont() { fontPop?.alphaValue = fontSource == "select" ? 1 : 0.45; fontBox?.alphaValue = fontSource == "box" ? 1 : 0.45 }
  private var effectiveFont: String {
    (fontSource == "select" ? (fontPop?.selectedItem?.representedObject as? String) : fontBox?.stringValue)?.trimmingCharacters(in: .whitespaces) ?? ""
  }
  /// fontHistory (20-terminals.js rememberFont): the fonts saved before on this Mac, newest first
  private static var fontHistory: [String] { UserDefaults.standard.stringArray(forKey: "fontHistory") ?? [] }
  private static func rememberFont(_ f: String) {
    guard !f.isEmpty else { return }
    var h = fontHistory.filter { $0.lowercased() != f.lowercased() }; h.insert(f, at: 0)
    UserDefaults.standard.set(Array(h.prefix(12)), forKey: "fontHistory")
  }
  /// one Accounts row: keywords | config folder | label | the email or "log in" | remove
  private func addAcct(_ r: JSONObject) {
    let email = r.str("email"), id = r.str("id"), key = email.isEmpty ? id : email
    let kws = r.arr("keywords").compactMap { $0 as? String }.joined(separator: ", ")
    let kw = NSTextField(string: kws); kw.placeholderString = "keyword(s)"; kw.font = Theme.menuFont; kw.delegate = self; kw.widthAnchor.constraint(equalToConstant: 120).isActive = true
    let dir = NSTextField(string: r.str("dir")); dir.placeholderString = "~/.claude-name"; dir.font = Theme.menuFont; dir.delegate = self
    dir.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let lb = NSTextField(string: aliases.str(key)); lb.placeholderString = "label"; lb.font = Theme.menuFont; lb.delegate = self; lb.widthAnchor.constraint(equalToConstant: 56).isActive = true
    let who: NSView
    if !email.isEmpty { let l = NSTextField(labelWithString: email); l.font = NSFont.systemFont(ofSize: 11); l.textColor = Theme.fgDim; l.lineBreakMode = .byTruncatingMiddle
      l.widthAnchor.constraint(lessThanOrEqualToConstant: 170).isActive = true; who = l }
    else if !id.isEmpty { let b = smallButton("log in") { [weak self] in self?.logIn(id) }; b.toolTip = "Opens a Claude session under this account so you can sign in"; who = b }
    else { let l = NSTextField(labelWithString: "save, then log in"); l.font = NSFont.systemFont(ofSize: 11); l.textColor = Theme.fgDim; who = l }
    let row = hrow([kw, dir, lb, who]); row.distribution = .fill; row.spacing = 6
    let a = Acct(row: row, kw: kw, dir: dir, label: lb, key: key)
    let rm = smallButton("\u{00D7}") { [weak self, weak a] in guard let self = self, let a = a else { return }; self.accts.removeAll { $0 === a }; self.acctStack.removeArrangedSubview(a.row); a.row.removeFromSuperview() }
    rm.toolTip = "Remove this account from the list (its folder is left alone)"; rm.contentTintColor = Theme.danger
    row.addArrangedSubview(rm)
    accts.append(a)
    acctStack.addArrangedSubview(row)
    row.widthAnchor.constraint(equalTo: acctStack.widthAnchor).isActive = true
  }
  private func logIn(_ account: String) { close(); ctx.controller?.newTile(["kind": "claude", "account": account]) }

  // "Use ask pages" off: the three settings that shape a page do nothing, so they grey out
  @objc private func paintAskDeps() {
    let on = checks["set-ask-pages"]?.state == .on
    for row in askDeps {
      row.alphaValue = on ? 1 : 0.45
      SettingsPanel.controls(in: row).forEach { $0.isEnabled = on }
    }
  }
  private static func controls(in v: NSView) -> [NSControl] {
    var out: [NSControl] = []
    for s in v.subviews {                                     // buttons and lists (a list is a button), and the boxes you type in
      if let b = s as? NSButton { out.append(b) } else if let f = s as? NSTextField, f.isEditable { out.append(f) }
      out += controls(in: s)
    }
    return out
  }

  // ---- the phone (50-settings.js paintPhone): the link, and what the server is doing
  private func paintPhone(_ ph: JSONObject) {
    var url = ph.str("url")
    if url.isEmpty && !ph.str("address").isEmpty { url = "http://\(ph.str("address")):\(ph.int("port") ?? 0)/?t=\(ph.str("token"))" }
    phoneLink.stringValue = url; setRowHidden(phoneLink, url.isEmpty)
    let clients = ph.int("clients") ?? 0, port = String(ph.int("port") ?? 0), at = "\(ph.str("address")):\(port)"
    let n = "\(clients) phone\(clients == 1 ? "" : "s") connected"
    let truthy = { (k: String) -> Bool in let v = ph[k]; if let b = v as? Bool { return b }; if let s = v as? String { return !s.isEmpty }; if let x = v as? NSNumber { return x.doubleValue != 0 }; return false }
    let st: String
    if truthy("error") { st = "Not serving: \(ph.str("error"))" }
    else if !truthy("enabled") { st = truthy("tailscale") ? "Off. This machine is \(ph.str("tailscale")) on the tailnet." : "Off. Tailscale is not running, so there is no tailnet address to serve on." }
    else if truthy("running") && ph.str("bind") == "localhost" && truthy("serve") { st = "Behind Tailscale Serve: the link above is the HTTPS front door (\(ph.str("serve"))); the server itself listens on \(at). \(n). Open the link on the phone once; after that the app remembers it." }
    else if truthy("running") && ph.str("bind") == "localhost" { st = "Serving on \(at) \u{00B7} \(n). On no network of its own, and Tailscale Serve is not forwarding to this port, so the link above works only on this Mac: run `tailscale serve --bg https / http://localhost:\(port)` once, which gives the page HTTPS and lets Chrome install it as an app." }
    else if truthy("running") { st = "Serving on \(at) \u{00B7} \(n). Open the link on the phone once; after that it is installable from Chrome's menu (\"Install app\"), which needs HTTPS \u{2014} see mobile.md." }
    else { st = "Starting\u{2026}" }
    phoneState.stringValue = st
    // the native deck's own two fields (HOST-NOTES.md): `assets` 'ok' | 'missing', `assetRoot` the folder tried
    if ph.str("assets") == "missing" {
      let r = ph.str("assetRoot")
      phoneAssets.stringValue = "The phone's pages were not found (renderer/phone/index.html): " + (r.isEmpty ? "no folder holding them was found" : "looked in \(r)") + ". A phone or a remote desk that opens the link gets no page until the deck's renderer, lib and node_modules/@xterm folders are found (or --assets names them)."
      setRowHidden(phoneAssets, false)
    } else { phoneAssets.stringValue = ""; setRowHidden(phoneAssets, true) }
  }
  private func copyLink() {
    let v = phoneLink.stringValue; guard !v.isEmpty else { return }
    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(v, forType: .string)
    status.stringValue = "Link copied."; status.toolTip = status.stringValue
  }
  private func phoneBlock(newToken: Bool = false) -> JSONObject {
    var p: JSONObject = ["enabled": checks["set-phone-on"]?.state == .on, "port": fields["set-phone-port"]?.stringValue ?? "", "bind": sel("set-phone-bind")]
    if newToken { p["newToken"] = true }
    return p
  }
  /// a new token locks out every phone that has the old one; that is the point of it
  private func askNewToken() {
    guard let w = root.window else { return }
    let a = NSAlert(); a.messageText = "Issue a new token?"; a.informativeText = "Any phone using the old link stops working until it opens the new one."
    a.addButton(withTitle: "New token"); a.addButton(withTitle: "Cancel")
    a.beginSheetModal(for: w) { [weak self] r in
      guard r == .alertFirstButtonReturn, let self = self else { return }
      self.ctx.conn.call("saveSettings", [["phone": self.phoneBlock(newToken: true)] as [String: Any]]) { [weak self] r in
        switch r {
        case .success(let v): self?.paintPhone((v as? JSONObject)?.obj("phoneStatus") ?? [:])
        case .failure(let e): self?.status.stringValue = "Not saved: \(e.message)"
        }
      }
    }
  }

  // ---- Save: accounts -> the alias file, then the labels keyed by what the deck resolved, then everything else
  private func sel(_ k: String) -> String { (selects[k]?.selectedItem?.representedObject as? String) ?? "" }
  private func val(_ k: String) -> String { fields[k]?.stringValue ?? "" }
  private func on(_ k: String) -> Bool { checks[k]?.state == .on }
  private func payload() -> JSONObject {
    var bars: JSONObject = [:]
    for (k, _, _, _) in SettingsPanel.barDefaults {
      bars[k] = ["show": on("b-show:" + k), "name": val("b-name:" + k), "from": SettingsPanel.hex(wells["\(k):from"]?.color), "to": SettingsPanel.hex(wells["\(k):to"]?.color)] as [String: Any]
    }
    let th = val("set-ask-threshold").trimmingCharacters(in: .whitespaces)
    let pagesList: [[String: String]] = (pages?.string ?? "").components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { l in
      if let i = l.firstIndex(of: "="), i > l.startIndex { return ["label": String(l[..<i]).trimmingCharacters(in: .whitespaces), "file": String(l[l.index(after: i)...]).trimmingCharacters(in: .whitespaces)] }
      return ["label": "", "file": l]
    }
    // one key at a time: a single literal this size of mixed values is slow for the type checker
    var out: JSONObject = ["aliasesExplicit": true]
    out["fontSize"] = val("set-font"); out["zoomFontSize"] = val("set-zoomfont"); out["fontFamily"] = effectiveFont
    out["cwd"] = val("set-cwd"); out["autoTrust"] = on("set-autotrust"); out["resumeChoice"] = sel("set-resume")
    out["animations"] = on("set-anim"); out["stateLine"] = on("set-state-line")
    out["auditorAutoSend"] = on("set-auditor-autosend"); out["resumeAfterRestart"] = on("set-resume-after-restart")
    out["sessionsMayConnect"] = on("set-sessions-connect")   // M15
    out["sessionsMayManage"] = on("set-sessions-manage")    // 0.9.2 (bin/deck-ctl)
    out["sessionsMaySend"] = on("set-sessions-send")        // 0.9.14 (bin/deck-ctl send)
    out["sessionsMayRunPages"] = on("set-sessions-run")     // a page whose button runs commands (core/deck/runpage.hpp)
    out["boardHint"] = on("set-board-hint")                 // the board
    out["boardEveryone"] = on("set-board-everyone")         // 0.9.13
    out["compactNudgeK"] = val("set-compact-nudge")          // as typed; the core keeps 0 or 20..2000
    out["claudeModels"] = val("set-claude-models")          // as typed (the core keeps 4,000 characters)
    out["effortStyle"] = sel("set-effort"); out["sidebarSide"] = sel("set-side"); out["pinSide"] = sel("set-pinside"); out["newSessionPane"] = sel("set-newpane"); out["driver"] = sel("set-driver")
    out["bars"] = bars
    out["barLabels"] = ["time": on("set-lbl-time"), "day": on("set-lbl-day")] as [String: Any]; out["barLabelMode"] = sel("set-lbl-mode")
    out["grid"] = ["rows": val("set-grid-rows"), "cols": val("set-grid-cols")] as [String: Any]
    out["oneWindow"] = on("set-one-window"); out["stepEscape"] = on("set-step-esc"); out["awayMinutes"] = val("set-away")
    var asks: JSONObject = ["picker": sel("set-ask-picker"), "usePages": on("set-ask-pages"), "background": on("set-ask-background")]
    asks["showTile"] = on("set-ask-tile"); asks["showMarks"] = on("set-ask-marks"); asks["closeOnDone"] = on("set-ask-close")
    asks["deckThreshold"] = th.isEmpty ? NSNull() : th as Any          // blank = the skill's own number
    out["asks"] = asks
    out["hibernate"] = ["enabled": on("set-hib-enabled"), "idleMinutes": val("set-hib-idle"), "keepPinned": on("set-hib-pinned")] as [String: Any]
    var notify: JSONObject = ["waiting": on("set-notify-waiting"), "done": on("set-notify-done"), "asks": on("set-notify-asks")]
    notify["minTurnSec"] = val("set-notify-min"); notify["sound"] = on("set-notify-sound")
    out["notify"] = notify
    out["msgLines"] = ["normal": val("set-msg-normal"), "wide": val("set-msg-wide")] as [String: Any]
    out["phone"] = phoneBlock(); out["pages"] = pagesList
    if Edition.isPublic { out["usageLive"] = on("set-usage-live"); out["cloudLive"] = on("set-cloud-live") }
    out.merge(extras.payload(), uniquingKeysWith: { _, new in new })   // M09: agy, accountOrder, accountRules, tileButtons, shiftTapZoom ...
    return out
  }
  private static func splitKw(_ s: String) -> [String] { s.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\t" }).map(String.init) }
  @objc private func save() {
    guard !accts.isEmpty || !checks.isEmpty else { return }       // nothing loaded yet
    status.stringValue = ""
    let rows = accts.map { (kw: $0.kw.stringValue, dir: $0.dir.stringValue, label: $0.label.stringValue.trimmingCharacters(in: .whitespaces), key: $0.key) }
    // 1. the Claude rows -> the alias file, but ONLY when the table differs from what the deck gave (this build's own rule:
    //    Electron and Windows always send it). An unchanged table sends nothing, and the rows the deck already resolved
    //    (getSettings.accountRows) stand for the answer; a deck that may not edit accounts (a --state-dir deck) is then never asked.
    let now = rows.map { SettingsPanel.rowSig($0.kw, $0.dir) }
    let unchanged = loadedSig != nil && now == loadedSig!
    let labelsAndSettings: ([JSONObject]) -> Void = { [weak self] resolved in
      guard let self = self else { return }
      // 2. labels: key by email when known, else by the account's keyword; the row's own "id:<id>" label too (two rows can
      //    sign in as the same person, each keeps its own); the first row of a sign-in names it (50-settings.js:444-451)
      var aliases: JSONObject = [:]
      for row in rows {
        let kws = SettingsPanel.splitKw(row.kw)
        let match = resolved.first { a in kws.contains { k in a.arr("keywords").contains { ($0 as? String) == k } } }
        let mk = match.map { $0.str("email").isEmpty ? $0.str("id") : $0.str("email") } ?? ""
        let key = !mk.isEmpty ? mk : !row.key.isEmpty ? row.key : (kws.first ?? "")
        if let m = match, !m.str("id").isEmpty, !row.label.isEmpty { aliases["id:" + m.str("id")] = row.label }
        if !key.isEmpty && !row.label.isEmpty && aliases[key] == nil { aliases[key] = row.label }
      }
      // 3. everything else
      var p = self.payload(); p["aliases"] = aliases
      self.ctx.conn.call("saveSettings", [p]) { [weak self] r in
        guard let self = self else { return }
        switch r {
        case .success(let v): self.saved(v as? JSONObject ?? [:])
        case .failure(let e): self.status.stringValue = "Not saved: \(e.message)"
        }
      }
    }
    if unchanged { labelsAndSettings(loadedAccountRows); return }
    ctx.conn.call("saveAccounts", [rows.map { ["keywords": $0.kw, "dir": $0.dir] }]) { [weak self] r in
      guard case .success(let v) = r else { if case .failure(let e) = r { self?.status.stringValue = "Not saved: \(e.message)" }; return }
      labelsAndSettings((v as? [Any] ?? []).compactMap { $0 as? JSONObject })
    }
  }
  /// a row as the alias file would take it: keywords split on space / comma, the folder trimmed
  private static func rowSig(_ kw: String, _ dir: String) -> String { splitKw(kw).joined(separator: ",") + "|" + dir.trimmingCharacters(in: .whitespaces) }
  /// after `saveSettings` answered: the font is remembered on this Mac; the panel says "Saved" and closes, or says the
  /// chosen font is not on this Mac and stays
  private func saved(_ s: JSONObject) {
    extras.own?.saved()                                        // removed web pages: their sign-ins are deleted now
    if let ph = s["phoneStatus"] as? JSONObject { paintPhone(ph) }
    let fam = s.str("fontFamily").trimmingCharacters(in: .whitespaces)
    SettingsPanel.rememberFont(fam)
    if !fam.isEmpty && NSFont(name: fam, size: 12) == nil && !NSFontManager.shared.availableFontFamilies.contains(where: { $0.lowercased() == fam.lowercased() }) {
      status.stringValue = "Saved. \"\(fam)\" is not installed on this Mac, so the default font is used until it is."; status.toolTip = status.stringValue
      return
    }
    status.stringValue = "Saved"
    closeTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in self?.close() }   // 'Saved' shows for a moment
  }

  @objc private func cancelClicked() { close() }
  private func close() { closeTimer?.invalidate(); ctx.controller?.closePanel() }

  // ---- text boxes: Esc closes the panel (a field editor's own Esc would open the completion list); the font box counts once typed in
  func controlTextDidChange(_ obj: Notification) {
    if (obj.object as? NSTextField) === fontBox { fontSource = "box"; paintFont() }
    if (obj.object as? NSTextField) === findBox { findAt = 0; findRun(go: true) }
  }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    if control === findBox {                                   // Return: the next hit; Esc: the words cleared first, the panel shut only by a second
      if selector == #selector(NSResponder.insertNewline(_:)) { findStep(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1); return true }
      if selector == #selector(NSResponder.cancelOperation(_:)), !findBox.stringValue.isEmpty { findBox.stringValue = ""; findRun(go: false); return true }
    }
    if selector == #selector(NSResponder.cancelOperation(_:)) { close(); return true }
    return false
  }
  func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    if selector == #selector(NSResponder.cancelOperation(_:)) { close(); return true }
    return false
  }

  // ---- helpers
  /// 80-sidebar.js driverMode: 'desk' (the word before the claim) reads as 'office'
  private static func driverMode(_ v: String) -> String { v == "desk" ? "office" : (["auto", "office", "phone", "remote"].contains(v) ? v : "auto") }
  private static func color(_ hex: String) -> NSColor? {
    var h = hex.trimmingCharacters(in: .whitespaces); if h.hasPrefix("#") { h.removeFirst() }
    guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
    return Theme.rgb(v)
  }
  /// an <input type="color"> value: "#rrggbb", lower case, sRGB
  private static func hex(_ c: NSColor?) -> String {
    guard let s = c?.usingColorSpace(.sRGB) else { return "" }
    let r = Int((s.redComponent * 255).rounded()), g = Int((s.greenComponent * 255).rounded()), b = Int((s.blueComponent * 255).rounded())
    return String(format: "#%02x%02x%02x", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
  }
}
