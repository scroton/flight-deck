// mac/Sources/ClaudeDeck/Panels.swift — the panels that open over a deck window: ONE structure for all of them,
// ONE of them fully worked (the palette), the rest named and listed so each is a file-sized job with a place to go.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
// Windows counterpart: windows/src/overlays.hpp (menus, the palette, Elsewhere / Past, move-all), settings.hpp,
// asks.hpp, cloud.hpp. JS mirrored: renderer/js/88-palette.js (worked here), 45-elsewhere.js, 47-past.js,
// 50-settings.js, 60-move.js, 49-asks.js, 48-cloud.js (each: mac/PARITY.md "not started").
//
// HOW A PANEL IS BUILT (follow the palette):
//   - a class conforming to DeckPanel; its view is an AppKit view styled from Theme (style.css's numbers);
//   - everything it does to the deck is a `conn.call(...)` from core/PROTOCOL.md's call table — a panel never
//     reaches into the window's state except through DeckPanelContext;
//   - the window gives it the keys first while it is open (handleKey), Esc always closes it;
//   - web content (ask pages, cloud panes) is a WKWebView inside a panel: see WebPanel at the bottom.
import AppKit
import WebKit

enum DeckPanelKind {
  case palette, settings, elsewhere, past, moveAll, asks, specialPrompt, cloud
  case sendMany     // M11: SendMany.swift
  var title: String {
    switch self {
    case .sendMany: return "Send to several sessions"   // M11
    case .palette: return "The palette"; case .settings: return "Settings"; case .elsewhere: return "Elsewhere"; case .past: return "Past sessions"
    case .moveAll: return "Move every session"; case .asks: return "The ask pane"; case .specialPrompt: return "Special prompts"; case .cloud: return "Cloud sessions"
    }
  }
}

struct DeckPanelContext {
  let meta: DeckMeta
  let conn: DeckConnection
  let selected: String?
  weak var controller: DeckWindowController?
}

protocol DeckPanel: AnyObject {
  var view: NSView { get }
  func preferredFrame(in bounds: CGRect) -> CGRect
  func opened(in window: NSWindow)
  /// A key-down while the panel is open: true = the panel used it (the terminal never sees keys while a panel is open)
  func handleKey(_ event: NSEvent) -> Bool
}

/// panel kind -> how to make it. Registered once at start-up (Registries.bootstrap), a package adds its kind there.
/// A kind with no factory (or a factory that answers nil) is "not in the Mac shell yet": the window says so in a note.
/// NOT STARTED (mac/PARITY.md has the rows), so unregistered today:
///   .elsewhere      45-elsewhere.js: `externalSessions` -> rows -> `adoptSession`
///   .past           47-past.js: `pastSessions` -> filter -> `adoptSession`
///   .moveAll        60-move.js: `moveAll(from, to, continueIfUsage, onlyIds)`
///   (.asks is not a panel: the ask pane is over the terminal area - AskPane.swift; showPanel(.asks) opens it)
///   .cloud          48-cloud.js: WebPanel per cloud pane, one WKWebsiteDataStore per account
enum DeckPanels {
  typealias Factory = (DeckPanelContext) -> DeckPanel?
  private static var factories: [DeckPanelKind: Factory] = [:]
  static func register(_ kind: DeckPanelKind, _ factory: @escaping Factory) { factories[kind] = factory }
  static func make(_ kind: DeckPanelKind, context: DeckPanelContext) -> DeckPanel? { factories[kind]?(context) }
}

// ---------------------------------------------------------------------------------------------- the palette (worked)
/// Cmd+Shift+P (88-palette.js): every session, "new", what can be done to the selected session, the deck's own
/// actions — one list, filtered as you type, arrows + Enter, Esc closes.
final class PalettePanel: NSObject, DeckPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
  struct Row { let section: String; let title: String; let hint: String; let run: () -> Void }
  let view: NSView = NSView()
  private let field = NSTextField()
  private let table = NSTableView()
  private let scroll = NSScrollView()
  private var all: [Row] = [], rows: [Row] = []
  private let ctx: DeckPanelContext

  init(context: DeckPanelContext) {
    ctx = context
    super.init()
    view.wantsLayer = true
    view.layer?.backgroundColor = Theme.menuBg.cgColor; view.layer?.borderColor = Theme.menuBorder.cgColor; view.layer?.borderWidth = 1
    view.shadow = { let s = NSShadow(); s.shadowColor = NSColor.black.withAlphaComponent(0.66); s.shadowBlurRadius = 24; s.shadowOffset = NSSize(width: 0, height: -8); return s }()
    field.placeholderString = "Type to filter…"; field.font = NSFont.systemFont(ofSize: 14); field.isBordered = false; field.focusRingType = .none
    field.backgroundColor = Theme.sidebar; field.textColor = Theme.fg; field.drawsBackground = true; field.delegate = self
    let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("row")); col.resizingMask = .autoresizingMask
    table.addTableColumn(col); table.headerView = nil; table.backgroundColor = .clear; table.rowHeight = 24; table.intercellSpacing = .zero
    table.dataSource = self; table.delegate = self; table.target = self; table.doubleAction = #selector(runSelected); table.action = #selector(runSelected)
    table.selectionHighlightStyle = .regular
    scroll.documentView = table; scroll.drawsBackground = false; scroll.hasVerticalScroller = true
    for v in [field, scroll] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
    NSLayoutConstraint.activate([
      field.topAnchor.constraint(equalTo: view.topAnchor, constant: 6), field.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6),
      field.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6), field.heightAnchor.constraint(equalToConstant: 28),
      scroll.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 4), scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 3),
      scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -3), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -3),
    ])
    build()
    filter("")
  }

  private func build() {
    let c = ctx.controller, conn = ctx.conn, meta = ctx.meta
    let close: () -> Void = { [weak c] in c?.closePanel() }
    func row(_ section: String, _ title: String, _ hint: String = "", _ run: @escaping () -> Void) { all.append(Row(section: section, title: title, hint: hint, run: { close(); run() })) }
    for t in meta.ordered {
      let acct = AgentTiles.accountWord(t, meta)                // a Gemini, Codex or Grok tile: its label (app.cpp paletteCommands)
      let st = AgentTiles.busy(t) ? " · busy" : t.asleep ? " · asleep" : ""
      row("Sessions", t.displayTitle, acct + st) { [weak c] in c?.activate(t.id) }
    }
    row("New", "New terminal") { [weak c] in c?.sidebarNewTerminal() }
    if Providers.claudeFound(meta) { for a in meta.accounts { row("New", "New \(a.label) session") { [weak c] in c?.sidebarNewSession(account: a.id) } } }   // none while Claude Code is not on this computer (meta claudeFound)
    if meta.bool("cloudOption") {                              // app.cpp:2698 (audit B11): a cloud session per account, runs on claude.ai
      for a in meta.accounts { let id = a.id; row("New", "New cloud session: \(a.label)", "runs on claude.ai") { [weak c] in if let c = c { CloudDialog.open(c, account: id) } } }
    }
    Providers.paletteRows(meta: meta, selected: ctx.selected, controller: c, row: row)   // M08: New Gemini session, Open in <Gemini account>, a Gemini tile's Pause / auditors
    if let id = ctx.selected, let t = meta.tile(id) {
      row("This session", "Rename") { [weak c] in c?.beginRename(id) }
      row("This session", t.pinned ? "Unpin" : "Pin") { conn.call("pin", [id, !t.pinned]) }
      if !t.isShell && !OwnRules.isOwn(t.kind) {
        row("This session", t.asleep ? "Wake" : "Sleep") { conn.call(t.asleep ? "wakeTile" : "sleepTile", [id]) }
        row("This session", "Refresh") { conn.call("refreshTile", [id]) }
        // Pause / Resume (Pause.swift; 88-palette.js): one row per reason, "Pause session: PC restart"
        for p in Pause.items(t) { for s in p.sub { row("This session", "\(p.palette): \(s.palette)", p.hint) { conn.call(s.fn, s.args) { [weak c] in c?.callDone($0) } } } }
        // the auditors (Prompts.swift; 88-palette.js): flat, one "Set as child of <auditor>" row per auditor
        for a in Auditors.items(t, meta.tiles, hasRoles: meta.hasAuditorRoles, flat: true) {
          switch a.act {
          case .call(let fn, let args): row("This session", a.label, a.hint) { conn.call(fn, args) { [weak c] in c?.callDone($0) } }
          case .name(let tileId, let initial, let role): row("This session", a.label, a.hint) { [weak c] in c?.askAuditorName(tileId, initial: initial, role: role) }
          case .sub, .make: break                                    // (flat: none)
          }
        }
      }
      if !t.isShell { for r in Connect.paletteRows(t, meta, c) { row("This session", r.title, r.hint, r.run) } }   // M15: Connect with …, Disconnect …
      row("This session", "Fill the window") { [weak c] in c?.sidebarPlace(id) }
      row("This session", "Open in a new window") { [weak c] in c?.owner?.openWindow(holding: id, at: nil) }
    }
    if let wc = c {                                           // the ask pane's entries (88-palette.js)
      let am = wc.asks
      let curSid = ctx.selected.flatMap { am.tile($0) }.map { AskIds.of($0) } ?? ""
      if !am.asks.isEmpty { row("Asks", "Answer every session's questions (\(am.asks.count) waiting)", "the asks tile") { [weak c] in c?.openAsks("all") } }
      if let cs = am.session(curSid) { row("Asks", am.toRead(cs) ? "Read this session's summary" : "Answer this session's questions", AskModel.asksKey) { [weak c] in c?.openAsks(curSid) } }
      for s in am.asks where s.str("sessionId") != curSid {
        let sid = s.str("sessionId")
        row("Asks", am.toRead(s) ? "Read the summary of \(am.name(s))" : "Answer \(am.name(s))", am.toRead(s) ? "a summary" : "\(am.openCount(s)) waiting") { [weak c] in c?.openAsks(sid) }
      }
      if !am.askLog.isEmpty { row("Asks", "Recently answered", "the last \(am.askLog.count), read-only") { [weak c] in c?.openAsks("all", scrollTo: AskModel.recent) } }
      // the board (core/deck/board.hpp): always here, so its first line can be written before the asks tile has its row
      if am.board != nil { row("Asks", "Open the board", am.boardCount > 0 ? "\(am.boardCount) line\(am.boardCount == 1 ? "" : "s") from the deck's sessions and you" : "nothing on it yet: write the first line") { [weak c] in c?.openAsks(AskModel.boardRow) } }
    }
    let help = meta.raw.obj("platform").obj("keyHelp")       // the deck's own key names, when the meta carries them
    row("Deck", "Settings", help.str("settings").isEmpty ? "Cmd+," : help.str("settings")) { [weak c] in c?.showPanel(.settings) }
    for r in FirstRun.paletteRows(conn: conn, controller: c) { row("Deck", r.title, r.hint, r.run) }   // M21: Connect to another deck…, Use this PC, the remembered deck
    for r in DebugPort.paletteRows(controller: c) { row("Deck", r.title, r.hint, r.run) }   // Debug port: open for this run / close (DebugPort.swift)
    for r in Updater.paletteRows(c) { row("Deck", r.title, r.detail, r.run) }               // Check for updates / Restart to finish the update (Updater.swift; an app in its bundle)
    row("Deck", "Elsewhere…") { [weak c] in c?.showPanel(.elsewhere) }
    row("Deck", "Past sessions…") { [weak c] in c?.showPanel(.past) }
    if !Edition.isPublic { row("Deck", "Move every session…") { [weak c] in c?.showPanel(.moveAll) } }   // the public build has no move-all
    // Pause / Resume every session (Pause.swift; 88-palette.js): per reason; "Resume every session" reaches the ones
    // not paused too
    for d in Pause.deckRows(meta.tiles, meta: meta) { row("Deck", d.title, d.hint) { conn.call(d.fn, d.args) { [weak c] in c?.callDone($0) } } }   // (Gemini, Codex and Grok tiles counted where they have the texts)
    row("Deck", "Restart " + RestartStrip.deckWords(meta, remote: !conn.isLocal) + " when quiet") { conn.call("restartWhenQuiet", [true, "manual"]) }   // a remote desk names whose restart it is
    row("Deck", "Refresh usage") { conn.call("refreshUsage", []) }
    let cos = TerminalSelection.paletteEntry(local: conn.isLocal)          // M03: the copy-on-select switch (88-palette.js)
    row("Deck", cos.title, cos.hint) { [weak c] in cos.run(c) }
    PaletteExtras.rows(meta: meta, selected: ctx.selected, controller: c, row: row)   // M16: browser / Open in / Close, Send to several, Search, restart, window rows (PaletteExtras.swift)
  }
  private func filter(_ q: String) {
    let needle = q.lowercased().trimmingCharacters(in: .whitespaces)
    rows = needle.isEmpty ? all : all.filter { PaletteExtras.matches(needle, $0.title, $0.hint, $0.section) }   // M16: every word must be there (88-palette.js renderPalette)
    table.reloadData()
    if !rows.isEmpty { table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
  }

  func preferredFrame(in b: CGRect) -> CGRect {            // css .palette: 560 px wide, centred, a little down from the top
    let w = min(560, b.width - 40), h = min(420, b.height - 80)
    return CGRect(x: (b.width - w) / 2, y: b.height - h - 60, width: w, height: h)
  }
  func opened(in window: NSWindow) { window.makeFirstResponder(field) }
  func handleKey(_ event: NSEvent) -> Bool { false }       // the field is first responder: the keys arrive as its commands, below

  func controlTextDidChange(_ obj: Notification) { filter(field.stringValue) }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    switch selector {
    case #selector(NSResponder.moveDown(_:)): move(1); return true
    case #selector(NSResponder.moveUp(_:)): move(-1); return true
    case #selector(NSResponder.insertNewline(_:)): runSelected(); return true
    case #selector(NSResponder.cancelOperation(_:)): ctx.controller?.closePanel(); return true
    default: return false
    }
  }
  private func move(_ d: Int) {
    guard !rows.isEmpty else { return }
    let i = max(0, min(rows.count - 1, table.selectedRow + d))
    table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false); table.scrollRowToVisible(i)
  }
  @objc private func runSelected() { let i = table.selectedRow; if i >= 0 && i < rows.count { rows[i].run() } }

  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    let r = rows[row]
    let s = NSMutableAttributedString(string: r.section + "  ", attributes: [.font: Theme.subFont, .foregroundColor: Theme.fgFaint])
    s.append(NSAttributedString(string: r.title, attributes: [.font: Theme.menuFont, .foregroundColor: Theme.fg]))
    if !r.hint.isEmpty { s.append(NSAttributedString(string: "   " + r.hint, attributes: [.font: Theme.subFont, .foregroundColor: Theme.fgDim])) }
    let label = NSTextField(labelWithAttributedString: s); label.lineBreakMode = .byTruncatingTail
    return label
  }
}

// ---------------------------------------------------------------------------------------------- web content (structure only)
/// A WKWebView in a panel or over a pane, for the cloud panes (claude.ai). STRUCTURE ONLY — nothing constructs one yet.
/// (The ask pane is built: AskPane.swift, its own WKWebView with a scheme handler for the host page and the pages.)
/// The Windows shell's rules that must hold here too (windows/WEB-NOTES.md, windows/src/asks.hpp, cloud.hpp):
///   - no web view process unless an ask or cloud pane is ON SCREEN; closed after a grace period off screen;
///   - cloud: one persistent WKWebsiteDataStore per account (one login per account, kept), a navigation policy
///     that only lets claude.ai / anthropic.com load (main.js guardCloudView);
///   - asks: a NON-persistent store, the page sandboxed by the server's CSP (core/deck/server.hpp kAskCsp), a
///     WKScriptMessageHandler for the pages' bridge (ready, change, height, answers);
///   - while the page has the keyboard the window's own keys still work (DeckWindowController.areaWindowKey from a
///     local key monitor), and Esc with the keyboard on the pane itself closes the pane.
final class WebPanel: NSObject, WKNavigationDelegate {
  let web: WKWebView
  private let allowedHosts: [String]
  /// `persistentStore`: an account's identifier for a cloud pane (macOS 14+: WKWebsiteDataStore(forIdentifier:));
  /// nil = non-persistent (ask pages).
  init(allowedHosts: [String], persistentStore: UUID?) {
    self.allowedHosts = allowedHosts
    let cfg = WKWebViewConfiguration()
    if let id = persistentStore, #available(macOS 14.0, *) { cfg.websiteDataStore = WKWebsiteDataStore(forIdentifier: id) }    // VERIFY: the initialiser's name
    else { cfg.websiteDataStore = .nonPersistent() }
    web = WKWebView(frame: .zero, configuration: cfg)
    super.init()
    web.navigationDelegate = self
  }
  func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    let host = navigationAction.request.url?.host ?? ""
    let ok = allowedHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    if !ok, navigationAction.navigationType == .linkActivated, let u = navigationAction.request.url { NSWorkspace.shared.open(u) }    // a link out: the default browser
    decisionHandler(ok ? .allow : .cancel)
  }
}

// ---------------------------------------------------------------------------------------------- the test driver's zones
// Windows: `edit palette` (the box) and `panel`; the rows are this shell's own kind, `palette-row` (id = its index).
// NSTableView tracks the mouse in a loop, so a row is run through its closure, never a synthetic click.
extension PalettePanel: TestZoneProviding {
  func testZones() -> [TestZone] {
    var out = [TestZone("panel", "palette", frame: view.testFrame(view.bounds)), TestZone("edit", "palette", label: field.stringValue, frame: field.testFrame(field.bounds))]
    for (i, r) in rows.enumerated() {
      out.append(TestZone("palette-row", String(i), label: r.title, arg: r.section, frame: table.testFrame(table.rect(ofRow: i).intersection(table.visibleRect)), activate: { [weak self] in
        self?.table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false); self?.runSelected()
      }))
    }
    return out
  }
}
