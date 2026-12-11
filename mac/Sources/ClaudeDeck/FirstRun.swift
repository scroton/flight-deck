// mac/Sources/ClaudeDeck/FirstRun.swift — audit package M21: which deck this launch is on (this Mac, or the remembered
// remote one), the first-run box ("Paste the deck's link" / "Use this PC (local preview)"), and the palette's deck
// switching rows ("Connect to another deck…", "Use this PC (local preview)", "Connect to the remembered deck").
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain). Windows counterpart: windows/src/app.cpp — `linkdlg::proc /
// ask` (the box, :124-200), wWinMain's "which deck" chain (:7112-7130), `switchDeck` (:850), `askDeckLink` (:882), the
// palette rows (:2745-2754). Electron has no such thing (its window IS its deck). The store is LinkStore.swift.
//
// HOW A LAUNCH DECIDES (the Windows order): --remote <link> (and it is remembered) → the remembered mode "local" → this
// Mac → the remembered link → remote → neither: ask. A driven or scratch run (--test, --state-dir, --do / --shot) never
// asks: with nothing remembered it is local, as before this package, so no other test changes.
//
// HOW A SWITCH WORKS: a Mac window is made for ONE connection (local host or remote desk) and cannot change it, so
// switching = remember the choice (LinkStore: link + mode) and start the app again; the new process reads the choice at
// launch. A switch away from this Mac goes through AppDelegate.deckRestart (the same path as the deck's own restart:
// this Mac's terminals stop, as the palette hint says; the Windows switch asks nothing either); a switch away from a
// remote deck starts a fresh process without the `--remote` argument (it would win over the remembered choice).
import AppKit
import DeckCoreBridge
import DeckMacSeams

/// what a launch will be: this Mac, a remote deck (its link text), or "the first-run box is up, its answer starts the app again"
enum LaunchChoice {
  case local, asking
  case remote(String)
  var link: String? { if case .remote(let t) = self { return t } else { return nil } }
  var isAsking: Bool { if case .asking = self { return true } else { return false } }
  var word: String { switch self { case .local: return "local"; case .asking: return "asking"; case .remote: return "remote" } }
}

enum FirstRun {
  // ------------------------------------------------------------------------------------------------ registration
  /// Registries.bootstrap(): the driver's steps and dump
  static func register() {
    TestSteps.step(testStep)
    TestSteps.dump(testDump)
  }

  // for the dump
  private static var started = "none"                 // what atLaunch decided
  private static var switched = "none"                // the last switch a driven run asked for (a driven run never starts the app again)
  private static var lastAnswer = "none"              // the box's last answer in a driven run

  // ------------------------------------------------------------------------------------------------ at launch
  /// A deck link as the phone page shows it. Windows parseDeckLink wants http or https and `t=`; DeckLink only needs a host and a token.
  static func valid(_ text: String) -> DeckLink? {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard t.hasPrefix("http://") || t.hasPrefix("https://") else { return nil }
    return DeckLink(text)
  }
  static let badLink = "That is not a deck link: it starts with http and ends with ?t= and the token."

  /// AppDelegate.applicationDidFinishLaunching, one call. Decides, and remembers what it decided (as app.cpp:7130).
  static func atLaunch(_ o: LaunchOptions, _ app: AppDelegate) -> LaunchChoice {
    let c = decide(o)
    started = c.word
    if c.isAsking { showBox(app) }
    return c
  }
  private static func decide(_ o: LaunchOptions) -> LaunchChoice {
    if CommandLine.arguments.contains("--forget") { LinkStore.delete(); LinkStore.mode = nil }        // app.cpp:7113
    if let text = o.remoteLink {                                  // the flag wins, and is remembered (app.cpp:7121)
      if valid(text) != nil, !o.driven { LinkStore.write(text); LinkStore.mode = "remote" }
      return .remote(text)
    }
    if LinkStore.mode == "local" { return .local }
    if let text = LinkStore.read(), valid(text) != nil {
      if LinkStore.mode == nil { LinkStore.mode = "remote" }
      return .remote(text)
    }
    if o.driven || o.test || !o.stateDir.isEmpty { return .local }   // a scratch deck never asks (app.cpp: `if (testRun()) return 6`, here: this Mac)
    return .asking
  }
  /// applicationShouldHandleReopen: the link a closed window comes back to when no `--remote` was given
  static func remembered(_ o: LaunchOptions) -> String? {
    guard o.remoteLink == nil, LinkStore.mode != "local", let t = LinkStore.read(), valid(t) != nil else { return nil }
    return t
  }

  // ------------------------------------------------------------------------------------------------ switching
  /// Remember the choice and start the app again on it. `link` nil = this Mac. `from` = the window (its connection says
  /// whether this Mac's deck is running here). A driven run only records what it would have done.
  static func switchDeck(toLocal: Bool, link: String?, from c: DeckWindowController?) {
    if !toLocal {
      guard let l = link, valid(l) != nil else { c?.note(badLink, seconds: 5); return }
      guard LinkStore.write(l) else { c?.note("The Keychain would not keep the link.", seconds: 5); return }
    }
    LinkStore.mode = toLocal ? "local" : "remote"
    if TestHooks.active { switched = toLocal ? "local" : "remote"; return }
    if let c = c, c.conn.isLocal, let app = NSApp.delegate as? AppDelegate { _ = app.deckRestart(why: "switch deck"); return }
    relaunch()
  }
  /// a fresh process of this app without `--remote` / `--wait-pid`, then this one quits (no local host here: nothing to ask)
  private static func relaunch() {
    let file = Bundle.main.executablePath ?? CommandLine.arguments[0]
    var args = Array(CommandLine.arguments.dropFirst()), i = 0
    while i < args.count {
      if args[i] == "--remote" || args[i] == "--wait-pid" { args.removeSubrange(i...min(i + 1, args.count - 1)) } else { i += 1 }
    }
    var cs: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) } + [nil]
    let ok = dms_relaunch(file, &cs, 1) != 0
    for p in cs { if let p = p { free(UnsafeMutablePointer(mutating: p)) } }
    if ok { DispatchQueue.main.async { NSApp.terminate(nil) } }
  }

  // ------------------------------------------------------------------------------------------------ the palette
  /// 88-palette.js has none (its window IS its deck); app.cpp:2745: this Mac's palette offers the other deck, a remote's offers a way back
  static func paletteRows(conn: DeckConnection, controller c: DeckWindowController?) -> [(title: String, hint: String, run: () -> Void)] {
    var out: [(title: String, hint: String, run: () -> Void)] = []
    if conn.isLocal {
      if let t = LinkStore.read(), let l = valid(t) {
        out.append(("Connect to the remembered deck", "\(l.host) \u{2014} this Mac's terminals close", { [weak c] in switchDeck(toLocal: false, link: t, from: c) }))
      }
      out.append(("Connect to a deck\u{2026}", "paste its link; this Mac's terminals close", { [weak c] in if let c = c { askLink(c) } }))
    } else {
      out.append(("Connect to another deck\u{2026}", "paste its link", { [weak c] in if let c = c { askLink(c) } }))
      out.append(("Use this PC (local preview)", "terminal tiles only; leaves this deck", { [weak c] in switchDeck(toLocal: true, link: nil, from: c) }))
    }
    return out
  }

  // the link box of the palette (app.cpp askDeckLink: promptInline "the deck's link: https://…/?t=…"), a sheet like GeminiTile's askText
  private static var sheets: [ObjectIdentifier: (alert: NSAlert, field: NSTextField)] = [:]
  static func askLink(_ c: DeckWindowController) {
    let alert = NSAlert()
    alert.messageText = "Connect to a deck"
    alert.informativeText = "The deck's link: https://\u{2026}/?t=\u{2026} (Settings \u{2192} Phone on the deck's PC shows it)."
    alert.addButton(withTitle: "Connect"); alert.addButton(withTitle: "Cancel")
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
    alert.accessoryView = field; alert.window.initialFirstResponder = field
    let key = ObjectIdentifier(c)
    sheets[key] = (alert, field)
    alert.beginSheetModal(for: c.window) { [weak c] r in
      sheets[key] = nil
      guard r == .alertFirstButtonReturn else { return }
      let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      if text.isEmpty { return }
      switchDeck(toLocal: false, link: text, from: c)
    }
    field.selectText(nil)
  }

  // ------------------------------------------------------------------------------------------------ the first-run box
  private static var box: FirstRunBox?
  static func showBox(_ app: AppDelegate) {
    let b = FirstRunBox()
    box = b
    b.show()
  }
  fileprivate static func answered(_ a: FirstRunBox.Answer) {
    switch a {
    case .cancel:
      lastAnswer = "cancel"
      box?.close(); box = nil
      if !TestHooks.active { NSApp.terminate(nil) }                // app.cpp: "if (!answer) return 0"
    case .local:
      lastAnswer = "local"
      LinkStore.mode = "local"
      box?.close(); box = nil
      if !TestHooks.active { relaunch() }
    case .link(let text):
      guard valid(text) != nil else { box?.setError(badLink); return }
      guard LinkStore.write(text) else { box?.setError("The Keychain would not keep the link."); return }
      lastAnswer = "remote"
      LinkStore.mode = "remote"
      box?.close(); box = nil
      if !TestHooks.active { relaunch() }
    }
  }

  // ------------------------------------------------------------------------------------------------ the driver
  /// steps: m21link set <link> | clear | m21mode local|remote|none | m21box | m21type <text> | m21ok | m21local | m21cancel |
  /// m21paste <text> (the palette's sheet: Connect) | m21pastecancel
  static func testStep(_ cmd: String, _ rest: String, _ args: [String], _ win: DeckWindowController) -> Bool? {
    guard cmd.hasPrefix("m21") else { return nil }
    switch cmd {
    case "m21link":
      if args.first == "set" { LinkStore.write(String(rest.dropFirst(4)).trimmingCharacters(in: .whitespaces)) }
      else if args.first == "clear" { LinkStore.delete() }
      else { TestDriver.log("m21link: set <link> | clear"); return false }
      return true
    case "m21mode":
      let m = args.first ?? ""
      LinkStore.mode = m == "local" || m == "remote" ? m : nil
      return true
    case "m21box":
      showBox(NSApp.delegate as! AppDelegate)
      return true
    case "m21type", "m21ok", "m21local", "m21cancel":
      guard let b = box else { TestDriver.log("NO BOX: \(cmd) (the first-run box is not open)"); return false }
      if cmd == "m21type" { b.field.stringValue = rest }
      else if cmd == "m21ok" { b.ok() }
      else if cmd == "m21local" { b.useLocal() }
      else { b.cancel() }
      return true
    case "m21paste", "m21pastecancel":
      guard let s = sheets[ObjectIdentifier(win)] else { TestDriver.log("NO SHEET: \(cmd) (the link sheet is not open)"); return false }
      s.field.stringValue = cmd == "m21paste" ? rest : ""
      // VERIFY: endSheet with a return code runs beginSheetModal's completion handler (as Connect.swift's m15what does)
      win.window.endSheet(s.alert.window, returnCode: cmd == "m21paste" ? .alertFirstButtonReturn : .alertSecondButtonReturn)
      return true
    default: return nil
    }
  }
  /// dump m21: never the link, only whether there is one
  static func testDump(_ what: String, _ win: DeckWindowController) -> [String]? {
    guard what.trimmingCharacters(in: .whitespaces) == "m21" else { return nil }
    var out = ["m21 \(LinkStore.status)", "m21 mode: \(LinkStore.mode ?? "none")", "m21 start: \(started)", "m21 store: \(LinkStore.where_)",
               "m21 this window: \(win.conn.isLocal ? "local" : "remote")", "m21 switch: \(switched)", "m21 box answer: \(lastAnswer)"]
    if let b = box {
      out.append("m21 box: open error='\(b.errorText)' typed=\(b.field.stringValue.isEmpty ? 0 : 1)")
      for z in b.view.testZones() { out.append("m21 zone \(z.kind) \(z.id) \(z.label)") }
    } else { out.append("m21 box: none") }
    out.append("m21 sheet: \(sheets[ObjectIdentifier(win)] != nil ? "open" : "none")")
    return out
  }
}

// ==================================================================================================== the box
/// app.cpp linkdlg::proc: 500 x 180 client, the text, one edit, the error line, [Use this PC (local preview)] [Cancel] [Connect]
final class FirstRunBox: NSObject, NSWindowDelegate {
  enum Answer { case link(String), local, cancel }
  let window: NSWindow
  let view = FirstRunBoxView(frame: NSRect(x: 0, y: 0, width: 500, height: 180))
  var field: NSTextField { view.field }
  var errorText: String { view.errorLine.stringValue }
  private var done = false

  override init() {
    window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 180), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    super.init()
    window.title = "\(Edition.productName) \u{2014} connect to a deck"
    window.contentView = view
    window.delegate = self
    window.isReleasedWhenClosed = false
    view.onOK = { [weak self] in self?.ok() }
    view.onLocal = { [weak self] in self?.useLocal() }
    view.onCancel = { [weak self] in self?.cancel() }
  }
  func show() {
    window.center()
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(view.field)
  }
  func setError(_ t: String) { view.errorLine.stringValue = t }
  func ok() { setError(""); FirstRun.answered(.link(view.field.stringValue)) }
  func useLocal() { FirstRun.answered(.local) }
  func cancel() { FirstRun.answered(.cancel) }
  func close() { done = true; window.orderOut(nil); window.close() }
  func windowShouldClose(_ sender: NSWindow) -> Bool {            // the title bar's close button = Cancel
    if done { return true }
    cancel(); return false
  }
}

final class FirstRunBoxView: NSView, TestZoneProviding {
  let field = NSTextField(frame: NSRect(x: 16, y: 72, width: 468, height: 24))
  let errorLine = NSTextField(labelWithString: "")
  private let connect = NSButton(title: "Connect", target: nil, action: nil)
  private let cancelB = NSButton(title: "Cancel", target: nil, action: nil)
  private let local = NSButton(title: "Use this PC (local preview)", target: nil, action: nil)
  var onOK: () -> Void = {}, onLocal: () -> Void = {}, onCancel: () -> Void = {}

  override init(frame: NSRect) {
    super.init(frame: frame)
    let text = NSTextField(wrappingLabelWithString: "Paste the deck's link.\n\nOn the PC that runs \(Edition.productName): Settings \u{2192} Phone shows it (it looks like https://your-pc.tailnet.ts.net/?t=\u{2026}). Tailscale must be on, on both machines.")
    text.frame = NSRect(x: 16, y: 102, width: 468, height: 64)
    errorLine.frame = NSRect(x: 16, y: 48, width: 468, height: 18); errorLine.textColor = .systemRed
    local.frame = NSRect(x: 16, y: 12, width: 190, height: 26)
    cancelB.frame = NSRect(x: 402, y: 12, width: 82, height: 26)
    connect.frame = NSRect(x: 312, y: 12, width: 82, height: 26); connect.keyEquivalent = "\r"
    connect.bezelStyle = .rounded; cancelB.bezelStyle = .rounded; local.bezelStyle = .rounded
    connect.target = self; connect.action = #selector(okTapped)
    cancelB.target = self; cancelB.action = #selector(cancelTapped); cancelB.keyEquivalent = "\u{1b}"
    local.target = self; local.action = #selector(localTapped)
    for v in [text, field, errorLine, local, connect, cancelB] as [NSView] { addSubview(v) }
  }
  required init?(coder: NSCoder) { fatalError() }
  @objc private func okTapped() { onOK() }
  @objc private func cancelTapped() { onCancel() }
  @objc private func localTapped() { onLocal() }

  /// kinds in the Windows driver's words where a thing is the same (`edit`, `button`); the box is its own window, so a
  /// driven run reaches it through the m21 steps and these zones are what `dump m21` lists
  func testZones() -> [TestZone] {
    [TestZone("edit", "deck-link", label: field.stringValue, frame: field.testFrame(field.bounds)),
     TestZone("button", "link-connect", label: "Connect", frame: connect.testFrame(connect.bounds), activate: { [weak self] in self?.onOK() }),
     TestZone("button", "link-local", label: "Use this PC (local preview)", frame: local.testFrame(local.bounds), activate: { [weak self] in self?.onLocal() }),
     TestZone("button", "link-cancel", label: "Cancel", frame: cancelB.testFrame(cancelB.bounds), activate: { [weak self] in self?.onCancel() })]
  }
}
