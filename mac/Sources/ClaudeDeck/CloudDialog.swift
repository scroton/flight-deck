// mac/Sources/ClaudeDeck/CloudDialog.swift — package M17, "New cloud session": the dialog (a panel over the window, kind
// `.cloud`), an account button's right-click menu that opens it, and the registration of the whole package.
// The task is the session's first prompt; the folder is where `claude --cloud` runs on the DECK's machine (a git folder's
// repository goes to the cloud with it). Start is `newTile({ kind: 'cloud', account, task, cwd })`: the deck checks it
// (main.js cloudSpec) and what it refuses is written under the buttons, Start working again.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain). Every API shape not known to be right is marked VERIFY.
// Windows counterpart: windows/src/app.cpp openCloudDialog / cloudStart / cloudFailed / openAcctMenu, overlays.hpp drawCloudDlg;
// JS mirrored: renderer/js/48-cloud.js openCloudDialog, 40-new-tile.js (the account button's contextmenu).
// A driven run never sends newTile: the call is noted (`call newTile …`) and `BLOCKED newTile …` is, and Start works again
// (no test may make a cloud session). Driver: steps m17task <text>, m17folder <text>; zones panel cloud, edit cdlg-task /
// cdlg-folder, cdlg-go, cdlg-cancel, acct-menu; dump m17 (its `m17 dialog …` line).
import AppKit

enum CloudDialog {
  /// the account the next `.cloud` panel is for (the panel factory only gets the window's context)
  static var pendingAccount = ""

  /// the one call Registries.bootstrap makes for the package
  static func register() {
    DeckPanels.register(.cloud) { ctx in
      guard let a = ctx.meta.account(pendingAccount) else { return nil }
      return CloudDialogPanel(context: ctx, account: a)
    }
    CloudPaneRegistry.register()
    TestSteps.step { cmd, rest, args, win in
      guard cmd == "m17task" || cmd == "m17folder" else { return nil }
      guard let p = win.panel as? CloudDialogPanel else { return false }
      if cmd == "m17task" { p.setTask(rest) } else { p.setFolder(rest) }
      return true
    }
  }

  /// 48-cloud.js openCloudDialog(a): from an account button's right-click menu (and the palette's "New cloud session")
  static func open(_ c: DeckWindowController, account: String) {
    guard c.meta.account(account) != nil else { return }
    if !c.meta.bool("cloudOption") { c.note("New cloud session is not switched on in this deck.", seconds: 4); return }
    pendingAccount = account
    c.showPanel(.cloud)
  }

  static func dump(_ win: DeckWindowController) -> [String] {
    guard let p = win.panel as? CloudDialogPanel else { return ["m17 dialog open=0"] }
    return [p.dumpLine()]
  }
}

// ---------------------------------------------------------------------------------------------- the dialog
/// css `.cloud-dlg-back`: rgba(0,0,0,.55) over everything; a press outside the box closes it
final class CloudBackdrop: NSView {
  var box: NSView?
  var onOutside: (() -> Void)?
  var onLayout: (() -> Void)?
  override var isFlipped: Bool { true }
  override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor }
  required init?(coder: NSCoder) { fatalError("not used") }
  override func mouseDown(with event: NSEvent) { if let b = box, !b.frame.contains(convert(event.locationInWindow, from: nil)) { onOutside?() } }
  override func mouseUp(with event: NSEvent) {}
  override func rightMouseDown(with event: NSEvent) {}
  override func scrollWheel(with event: NSEvent) {}
  override func layout() { super.layout(); onLayout?() }
}

/// the task box: a text view that shows its placeholder, and takes Esc and Ctrl / Cmd+Enter itself (the box's own keydown)
final class CloudTaskView: NSTextView {
  var onEsc: (() -> Void)?
  var onStart: (() -> Void)?
  static let placeholder = "What should it do? This is its first prompt."
  override func keyDown(with event: NSEvent) {
    if event.keyCode == 53 { onEsc?(); return }
    if (event.keyCode == 36 || event.keyCode == 76), event.modifierFlags.contains(.control) || event.modifierFlags.contains(.command) { onStart?(); return }
    super.keyDown(with: event)
  }
  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    if string.isEmpty {
      let a = NSAttributedString(string: CloudTaskView.placeholder, attributes: [.font: font ?? NSFont.systemFont(ofSize: 13), .foregroundColor: Theme.rgb(0x757575)])
      a.draw(at: CGPoint(x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 5), y: textContainerInset.height))
    }
  }
}

/// the small cloud before the title (css .cloud-ico, 16 px, --cloud)
final class CloudMarkView: NSView {
  override var isFlipped: Bool { true }
  override func draw(_ dirtyRect: NSRect) { TileFacePieces.drawCloud(at: .zero, size: 16, color: Theme.cloud) }
}

final class CloudDialogPanel: NSObject, DeckPanel, NSTextViewDelegate, NSTextFieldDelegate {
  private let ctx: DeckPanelContext
  private let acct: Account
  let backdrop = CloudBackdrop(frame: .zero)
  var view: NSView { backdrop }
  private let box = NSView()
  private let mark = CloudMarkView()
  private let title = NSTextField(labelWithString: "")
  private let taScroll = NSScrollView()
  private let task = CloudTaskView(frame: .zero)
  private let folderLabel = NSTextField(labelWithString: "Folder")
  private let folder = NSTextField(string: "")
  private let note = NSTextField(wrappingLabelWithString: "")
  private let go: NSButton, cancel: NSButton
  private let keys = NSTextField(labelWithString: "\u{2318}Enter starts \u{00B7} Esc cancels")
  private let err = NSTextField(wrappingLabelWithString: "")
  private(set) var starting = false
  private var frameObs: NSObjectProtocol?

  init(context: DeckPanelContext, account: Account) {
    ctx = context; acct = account
    go = CloudDialogPanel.button("Start", border: 0x6fa3d8)
    cancel = CloudDialogPanel.button("Cancel", border: 0x4e4e4e)
    super.init()
    box.wantsLayer = true
    box.layer?.backgroundColor = Theme.menuBg.cgColor; box.layer?.borderColor = Theme.menuBorder.cgColor; box.layer?.borderWidth = 1
    box.shadow = { let s = NSShadow(); s.shadowColor = NSColor.black.withAlphaComponent(0.8); s.shadowBlurRadius = 40; s.shadowOffset = NSSize(width: 0, height: -12); return s }()
    title.stringValue = "New cloud session \u{00B7} \(account.label)"
    title.font = NSFont.systemFont(ofSize: 14.5, weight: .semibold); title.textColor = Theme.fg; title.lineBreakMode = .byTruncatingTail

    task.isRichText = false; task.font = NSFont.systemFont(ofSize: 13); task.textColor = Theme.fg; task.drawsBackground = true; task.backgroundColor = Theme.rgb(0x0f0f0f)
    task.insertionPointColor = Theme.fg; task.isContinuousSpellCheckingEnabled = true; task.allowsUndo = true
    task.isAutomaticQuoteSubstitutionEnabled = false; task.isAutomaticDashSubstitutionEnabled = false; task.isAutomaticTextReplacementEnabled = false
    task.textContainerInset = NSSize(width: 3, height: 6)
    task.isVerticallyResizable = true; task.isHorizontallyResizable = false; task.autoresizingMask = [.width]
    task.textContainer?.widthTracksTextView = true
    task.delegate = self
    task.onEsc = { [weak self] in self?.close() }
    task.onStart = { [weak self] in self?.start() }
    taScroll.documentView = task; taScroll.hasVerticalScroller = true; taScroll.drawsBackground = true; taScroll.backgroundColor = Theme.rgb(0x0f0f0f)
    taScroll.wantsLayer = true; taScroll.layer?.borderColor = Theme.rgb(0x444444).cgColor; taScroll.layer?.borderWidth = 1

    folderLabel.font = NSFont.systemFont(ofSize: 13); folderLabel.textColor = Theme.fgDim
    folder.font = NSFont.systemFont(ofSize: 13); folder.textColor = Theme.fg; folder.isBezeled = false; folder.drawsBackground = true
    folder.backgroundColor = Theme.rgb(0x0f0f0f); folder.focusRingType = .none; folder.wantsLayer = true
    folder.layer?.borderColor = Theme.rgb(0x444444).cgColor; folder.layer?.borderWidth = 1; folder.delegate = self
    // the folder used last time on this machine (localStorage deck.cloud.cwd), else the deck's working folder; a test starts from the deck's
    let last = TestHooks.active ? "" : (UserDefaults.standard.string(forKey: "deck.cloud.cwd") ?? "")
    folder.stringValue = last.isEmpty ? context.meta.setting.str("cwd") : last

    let who = account.str("email").isEmpty ? account.label : account.str("email")
    note.stringValue = "A git folder's repository goes to the cloud with it; any other folder starts the session empty. It runs on claude.ai under \(who), not on this machine, and keeps going when the deck closes."
    note.font = NSFont.systemFont(ofSize: 12); note.textColor = Theme.fgDim
    keys.font = NSFont.systemFont(ofSize: 11.5); keys.textColor = Theme.fgFaint; keys.alignment = .right
    err.font = NSFont.systemFont(ofSize: 12); err.textColor = Theme.rgb(0xf2b3b3); err.isHidden = true
    go.target = self; go.action = #selector(startClicked); cancel.target = self; cancel.action = #selector(cancelClicked)
    for v in [mark, title, taScroll, folderLabel, folder, note, go, cancel, keys, err] as [NSView] { box.addSubview(v) }
    backdrop.addSubview(box); backdrop.box = box
    backdrop.onOutside = { [weak self] in self?.close() }
    backdrop.onLayout = { [weak self] in self?.layoutBox() }
  }

  /// css .btn-row buttons: --btn, 1px border, 12.5px, padding 3px 14px
  private static func button(_ t: String, border: UInt32) -> NSButton {
    let b = NSButton(title: t, target: nil, action: nil)
    b.isBordered = false; b.wantsLayer = true
    b.layer?.backgroundColor = Theme.btn.cgColor; b.layer?.borderColor = Theme.rgb(border).cgColor; b.layer?.borderWidth = 1
    b.attributedTitle = NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: Theme.fg])
    return b
  }

  // ---- layout (overlays.hpp drawCloudDlg's numbers): the box min(640, width - 32) wide, centred; 1px border, 16px sides, 14px top, 12px bottom
  private func height(of s: String, font: NSFont, width: CGFloat) -> CGFloat {
    ceil((s as NSString).boundingRect(with: NSSize(width: max(1, width), height: 4000), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height)
  }
  private func layoutBox() {
    let W = backdrop.bounds.width, H = backdrop.bounds.height
    let w = floor(max(120, min(640, W - 32))), inner = w - 2 - 32
    let lh: CGFloat = 18.2, taH = 7 * lh + 12 + 2, inH = lh + 12 + 2, titleH: CGFloat = 20, btnH: CGFloat = 25
    let noteH = height(of: note.stringValue, font: NSFont.systemFont(ofSize: 12), width: inner)
    let errH = err.isHidden ? 0 : height(of: err.stringValue, font: NSFont.systemFont(ofSize: 12), width: inner)
    let total = 1 + 14 + titleH + 10 + taH + 10 + inH + 10 + noteH + 10 + btnH + (err.isHidden ? 0 : 10 + errH) + 12 + 1
    box.frame = CGRect(x: floor((W - w) / 2), y: floor(max(0, (H - total) / 2)), width: w, height: total)
    let x: CGFloat = 1 + 16
    var y: CGFloat = 1 + 14
    mark.frame = CGRect(x: x, y: y + 2, width: 16, height: 16)
    title.frame = CGRect(x: x + 20, y: y, width: inner - 20, height: titleH); y += titleH + 10
    taScroll.frame = CGRect(x: x, y: y, width: inner, height: taH); y += taH + 10
    let flw = ceil(("Folder" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width)
    folderLabel.frame = CGRect(x: x, y: y + 6, width: flw + 2, height: 17)
    folder.frame = CGRect(x: x + flw + 8, y: y, width: inner - flw - 8, height: inH); y += inH + 10
    note.frame = CGRect(x: x, y: y, width: inner, height: noteH); y += noteH + 10
    let bf = NSFont.systemFont(ofSize: 12.5)
    let gw = ceil(("Start" as NSString).size(withAttributes: [.font: bf]).width) + 28 + 2, cw = ceil(("Cancel" as NSString).size(withAttributes: [.font: bf]).width) + 28 + 2
    go.frame = CGRect(x: x, y: y, width: gw, height: btnH); cancel.frame = CGRect(x: x + gw + 6, y: y, width: cw, height: btnH)
    let kw = ceil((keys.stringValue as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.5)]).width) + 2
    keys.frame = CGRect(x: x + inner - kw, y: y + 5, width: kw, height: 15)
    y += btnH
    if !err.isHidden { y += 10; err.frame = CGRect(x: x, y: y, width: inner, height: errH) }
  }

  // ---- DeckPanel
  func preferredFrame(in bounds: CGRect) -> CGRect { CGRect(origin: .zero, size: bounds.size) }     // the whole window: the backdrop
  func opened(in window: NSWindow) {
    layoutBox()
    window.makeFirstResponder(task)
    DispatchQueue.main.async { [weak self] in if let me = self, me.task.window != nil { me.task.window?.makeFirstResponder(me.task) } }   // 48-cloud.js: setTimeout 0, not requestAnimationFrame
    // a resize of the window keeps the backdrop over all of it (the window's panel autoresizing mask does not stretch it)
    if let cv = window.contentView {
      frameObs = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: cv, queue: .main) { [weak self, weak cv] _ in
        guard let me = self, let cv = cv, me.backdrop.superview === cv else { return }
        me.backdrop.frame = cv.bounds
      }
    }
  }
  /// Cmd+Enter starts (Ctrl+Enter, in the text box itself); Esc is the window's (it closes any panel)
  func handleKey(_ event: NSEvent) -> Bool {
    if (event.keyCode == 36 || event.keyCode == 76), event.modifierFlags.contains(.command) { start(); return true }
    return false
  }

  // ---- the form
  func setTask(_ s: String) { task.string = s; task.needsDisplay = true }
  func setFolder(_ s: String) { folder.stringValue = s }
  private func say(_ s: String) { err.stringValue = s; err.isHidden = s.isEmpty; layoutBox() }
  func close() {
    if let o = frameObs { NotificationCenter.default.removeObserver(o); frameObs = nil }
    ctx.controller?.closePanel()
  }
  @objc private func cancelClicked() { close() }
  @objc private func startClicked() { start() }
  func textView(_ tv: NSTextView, doCommandBy sel: Selector) -> Bool { false }
  /// the folder's field editor: Esc cancels, Enter does nothing here (Cmd+Enter starts)
  func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
    if sel == #selector(NSResponder.cancelOperation(_:)) { close(); return true }   // VERIFY: the field editor reports Esc as cancelOperation:
    return false
  }

  func start() {
    if starting { return }
    guard let c = ctx.controller else { return }
    let text = task.string.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { say("Say what it should do."); view.window?.makeFirstResponder(task); return }
    starting = true; go.isEnabled = false; go.alphaValue = 0.5; say("")
    let cwd = folder.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let spec: JSONObject = ["kind": "cloud", "account": acct.id, "task": text, "cwd": cwd]
    if TestHooks.active {                                          // no test may make a cloud session (the Windows driver's `never`)
      TestHooks.note("call newTile \(JSON.text([spec]))"); TestHooks.note("BLOCKED newTile \(JSON.text([spec]))")
      starting = false; go.isEnabled = true; go.alphaValue = 1
      return
    }
    c.conn.call("newTile", [spec]) { [weak self, weak c] r in
      guard let me = self else { return }
      switch r {
      case .failure(let e): me.failed(e.message)
      case .success(let v):
        UserDefaults.standard.set(cwd, forKey: "deck.cloud.cwd")
        me.close()
        // the new tile is in the NEXT meta; place it when it arrives (48-cloud.js createTerm(id); placeNew(id); DeckWindowController.newTile)
        if let c = c, let id = v as? String {
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if c.meta.tile(id) != nil { WalkAndFocus.placeNew(c, id); c.window.makeFirstResponder(c.area) } }
        }
      }
    }
  }
  /// the deck refused: its words under the buttons, and Start works again. ipcRenderer wraps a main-process throw:
  /// "Error invoking remote method 'tile:new': Error: <ours>"
  private func failed(_ why: String) {
    var s = why
    if s.hasPrefix("Error invoking remote method '"), let r = s.range(of: "': ") { s = String(s[r.upperBound...]); if s.hasPrefix("Error: ") { s = String(s.dropFirst(7)) } }
    starting = false; go.isEnabled = true; go.alphaValue = 1
    say(s)
  }

  func dumpLine() -> String {
    "m17 dialog open=1 account=\(acct.id) label=\(acct.label) email=\(acct.str("email")) task='\(task.string.replacingOccurrences(of: "\n", with: "\\n"))' folder='\(folder.stringValue)' err='\(err.stringValue)' starting=\(starting ? 1 : 0) note='\(note.stringValue)'"
  }
}

extension CloudDialogPanel: TestZoneProviding {
  /// the Windows kinds (overlays.hpp oz): edit cdlg-task / cdlg-folder, cdlg-go, cdlg-cancel. An NSButton tracks the mouse in a loop: activate closures.
  func testZones() -> [TestZone] {
    [TestZone("panel", "cloud", frame: box.testFrame(box.bounds)),
     TestZone("edit", "cdlg-task", label: task.string, frame: taScroll.testFrame(taScroll.bounds), activate: { [weak self] in if let me = self { me.view.window?.makeFirstResponder(me.task) } }),
     TestZone("edit", "cdlg-folder", label: folder.stringValue, frame: folder.testFrame(folder.bounds), activate: { [weak self] in if let me = self { me.view.window?.makeFirstResponder(me.folder) } }),
     TestZone("cdlg-go", "", label: "Start", frame: go.testFrame(go.bounds), activate: { [weak self] in self?.start() }),
     TestZone("cdlg-cancel", "", label: "Cancel", frame: cancel.testFrame(cancel.bounds), activate: { [weak self] in self?.close() })]
  }
}

// ---------------------------------------------------------------------------------------------- an account button's right-click
/// 40-new-tile.js (newAcct contextmenu) / app.cpp openAcctMenu: with the browser (when the deck offers it), in a new window, a
/// cloud session… (when the deck offers it). The menu is BUILT by a function that returns it and shown through TestHooks.pop,
/// so a driven run reaches it (`rzone acct-menu <account>`, then `menu <label>` / `dump zones`). It replaces the one-row menu
/// TileStrip.decorate gave the button (M05), whose row it keeps.
final class CloudAccountMenu: NSObject {
  static let shared = CloudAccountMenu()
  private final class Weak { weak var b: NSButton?; let account: String; init(_ b: NSButton, _ a: String) { self.b = b; account = a } }
  private final class Press: NSPressGestureRecognizer { var account = "" }
  private static var buttons: [Weak] = []

  static func decorate(_ b: NSButton, _ a: Account) {
    b.menu = nil                                                              // the native right-click menu would pop without going through TestHooks.pop
    for g in b.gestureRecognizers where g is Press { b.removeGestureRecognizer(g) }
    let g = Press(target: shared, action: #selector(CloudAccountMenu.pressed(_:)))
    g.buttonMask = 0x2; g.minimumPressDuration = 0; g.account = a.id          // the right button, at once (a press, not a click that waits for the release)   // VERIFY: an NSPressGestureRecognizer on an NSButton fires for the right button, and for a synthetic rightMouseDown the driver hands to window.sendEvent
    b.addGestureRecognizer(g)
    buttons.removeAll { $0.b == nil || $0.b === b }
    buttons.append(Weak(b, a.id))
  }
  @objc func pressed(_ g: NSGestureRecognizer) {
    guard g.state == .began, let p = g as? Press, let b = g.view as? NSButton else { return }
    CloudAccountMenu.show(b, account: p.account)
  }
  static func show(_ b: NSButton, account: String) {
    guard let c = b.window?.delegate as? DeckWindowController, let a = c.meta.account(account) else { return }
    // VERIFY: NSEvent.mouseEvent(with:location:modifierFlags:timestamp:windowNumber:context:eventNumber:clickCount:pressure:) labels (only used for a synthetic press with no current event)
    let ev = NSApp.currentEvent ?? NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: b.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    if let ev = ev { TestHooks.pop(menu(a, c), with: ev, for: b) }
  }
  /// the menu for an account (a function that RETURNS it: TestHooks.pop shows it)
  static func menu(_ a: Account, _ c: DeckWindowController) -> NSMenu {
    let m = NSMenu(); m.autoenablesItems = false
    func add(_ title: String, _ run: @escaping () -> Void) {
      let i = NSMenuItem(title: title, action: #selector(TileMenuRunner.fire(_:)), keyEquivalent: "")
      i.target = TileMenuRunner.shared; i.representedObject = TileMenuAction(run); m.addItem(i)
    }
    let id = a.id, label = a.label
    if c.meta.bool("browserOption") { add("New \(label) session with the browser") { [weak c] in c?.newTile(["kind": "claude", "account": id, "browser": true]) } }
    for rc in AgentAccounts.newChoices(c.meta, "claude", id) {                 // release 41: with / without remote control (app.cpp openAcctMenu)
      let on = rc.on
      add("New \(label) session \(rc.words)") { [weak c] in c?.newTile(["kind": "claude", "account": id, "remoteControl": on]) }
    }
    add("New \(label) session in a new window") { TileStrip.newSessionInNewWindow(id) }         // M05's row, kept
    if c.meta.bool("cloudOption") { add("New \(label) cloud session\u{2026}") { [weak c] in if let c = c { CloudDialog.open(c, account: id) } } }
    return m
  }
  /// the driver's zone for every account button: `rzone acct-menu <account>` right-clicks it; `zone acct-menu <account>` pops the menu directly
  static func zones() -> [TestZone] {
    buttons.compactMap { w -> TestZone? in
      guard let b = w.b, !b.isHidden, b.window != nil else { return nil }
      let id = w.account
      return TestZone("acct-menu", id, label: "right-click", frame: b.testFrame(b.bounds), activate: { [weak b] in if let b = b { show(b, account: id) } })
    }
  }
}
