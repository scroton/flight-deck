// mac/Sources/ClaudeDeck/MoveAll.swift — Move every session: open all sessions of one account as another. A panel over the window
// like the palette: the all / these buttons, the "from" select (with its session count) and its usage bars, "as" and its
// bars, the tick list ("these"), the "say continue" option, the question with Move them / Cancel, the result line, Go.
// Gemini accounts join the two selects as `g:<id>` when there are two or more; "as" lists only the accounts of the provider
// picked on top, and a Gemini account has no usage bars. The public edition hides the panel (meta.edition.moveAll == false).
// UNBUILT, UNTESTED on a Mac (written on Windows; the CI's `swift build` compiles it).
// JS mirrored: renderer/js/60-move.js (openMoveMenu, renderMovePick, refreshMoveBars, fillMoveTo, #move-all-btn).
// Windows counterpart: windows/src/app.cpp moveIds .. moveYes (2964-3040), overlays.hpp drawMoveAll, ui.hpp MoveAll.
// The ids / tiles / labels helpers are Providers.swift's (M08: moveIds, moveTiles, moveLabel, moveGem).
// Test driver: step `m13select from|to <id or label prefix>`, dump `m13`, zones panel / move-mode / move-select / move-pick /
// move-continue / move-yes / move-no / move-go (the Windows kinds), tool `moveall-btn`. A driven run never sends moveAll: it
// logs `BLOCKED moveAll <args>` (the Windows driver blocks the same call, app.cpp "never").
import AppKit

enum MoveAll {
  /// 60-move.js usage notice: a tile whose last message reads like one
  static let usageWords = try? NSRegularExpression(pattern: "spend limit|usage limit|rate limit|limit resets|/usage-credits|hit your", options: .caseInsensitive)
  static func isUsageNotice(_ s: String) -> Bool { usageWords?.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }

  /// the recent message under a pick row: lines trimmed on the right, blank ones dropped (renderMovePick)
  static func message(_ t: Tile) -> String {
    t.lastText.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n")
      .map { l -> String in var s = l; while let c = s.last, c.isWhitespace { s.removeLast() }; return s }
      .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: "\n")
  }

  /// the account with the most open Claude tiles (a tie: the first met, as the stable sort does), else the first account
  static func busiest(_ meta: DeckMeta) -> String {
    let ids = meta.accounts.map { $0.id }
    var order: [String] = [], count: [String: Int] = [:]
    for t in meta.tiles where t.kind == "claude" { if count[t.account] == nil { order.append(t.account) }; count[t.account, default: 0] += 1 }
    var best = "", n = 0
    for a in order where count[a]! > n { best = a; n = count[a]! }
    return !best.isEmpty && ids.contains(best) ? best : (ids.first ?? "")
  }

  /// moveToFor: "as" is kept when it is of the same provider as `from` (and not `from`), else the first other account of it
  static func to(for from: String, current: String, _ meta: DeckMeta) -> String {
    if !current.isEmpty && Providers.moveGem(current) == Providers.moveGem(from) && current != from { return current }
    for id in Providers.moveIds(meta) where Providers.moveGem(id) == Providers.moveGem(from) && id != from { return id }
    return from
  }

  /// is the Fable-scoped weekly window in this account's usage (the bars then carry a Fable row)
  static func hasFable(_ meta: DeckMeta, _ id: String) -> Bool {
    meta.usage.obj(id).arr("scoped").contains { (($0 as? JSONObject)?.str("model") ?? "").lowercased().contains("fable") }
  }

  /// the hidden-edition check of the factory: the public build, or meta.edition.moveAll == false
  static func available(_ meta: DeckMeta) -> Bool {
    if Edition.isPublic { return false }
    let ed = meta.raw.obj("edition")
    return ed["moveAll"] == nil || ed.bool("moveAll")
  }

  // ------------------------------------------------------------------------------------------------ plug in
  static func register() {
    DeckPanels.register(.moveAll) { ctx in available(ctx.meta) ? MoveAllPanel(context: ctx) : nil }
    if !Edition.isPublic {                                       // sidebar.cpp: "moveall-btn", left of the gear (the public build has none)
      SidebarTools.insert(SidebarTool(id: "moveall", label: "\u{21C4}", tooltip: "Open all sessions of one account as another", zoneKind: "tool", zoneId: "moveall-btn", zoneLabel: "Move every session") { d, _ in
        guard let c = d as? DeckWindowController else { return }
        if c.panel is MoveAllPanel { c.closePanel() } else { c.showPanel(.moveAll) }       // toggleMoveAll
      }, before: "settings")
    }
    TestSteps.step { cmd, rest, args, win in
      switch cmd {
      case "m13select":                                          // m13select from|to <account id or label prefix>
        guard let p = win.panel as? MoveAllPanel, args.count >= 2 else { return false }
        return p.testSelect(args[0], args[1...].joined(separator: " "))
      default: return nil
      }
    }
    TestSteps.dump { what, win in
      guard what == "m13" else { return nil }
      return (win.panel as? MoveAllPanel)?.testDump() ?? ["m13 panel=closed"]
    }
  }
}

// ---------------------------------------------------------------------------------------------- the panel
final class MoveAllPanel: NSObject, DeckPanel {
  static let width: CGFloat = 340, inner: CGFloat = 322            // overlays.hpp: 1 px border + 8 px padding each side
  let view = NSView()
  private let ctx: DeckPanelContext
  private var meta: DeckMeta { ctx.controller?.meta ?? ctx.meta }
  private var conn: DeckConnection { ctx.controller?.conn ?? ctx.conn }

  // the state (ui.hpp MoveAll)
  private var from = "", to = ""
  private var advanced = false, cont = false
  private var picked: [String: Bool] = [:]                         // a session's tick; a missing one is ticked
  private var status = "", question = "", asking = false, busy = false
  private var signature = ""

  // the views
  private let stack = NSStackView()
  private let titleLabel = NSTextField(labelWithString: "Open sessions of one account as another")
  private let allBtn = MVButton("all"), theseBtn = MVButton("these")
  private let fromPop = NSPopUpButton(frame: .zero, pullsDown: false), toPop = NSPopUpButton(frame: .zero, pullsDown: false)
  private let fromBars = MVBars(), toBars = MVBars()
  private let asLabel = NSTextField(labelWithString: "as")
  private let pickScroll = NSScrollView(), pickDoc = MVFlipped()
  private var pickViews: [MVPickRow] = []
  private let contBox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
  private let statusLabel = NSTextField(wrappingLabelWithString: "")
  private let yes = MVButton("Move them"), no = MVButton("Cancel"), go = MVButton("Go")
  private let confirmRow = NSStackView()
  private var pickHeight: NSLayoutConstraint!, fromBarsH: NSLayoutConstraint!, toBarsH: NSLayoutConstraint!
  private var timer: Timer?

  init(context: DeckPanelContext) {
    ctx = context
    super.init()
    let m = context.meta
    // openMoveMenu: from = the busiest account, "as" = the first other of its provider; the two options are remembered (off by default: it types into sessions)
    from = MoveAll.busiest(m); to = MoveAll.to(for: from, current: "", m)
    cont = TestHooks.active ? false : UserDefaults.standard.bool(forKey: "deck.movecontinue")
    advanced = TestHooks.active ? false : UserDefaults.standard.bool(forKey: "deck.moveadvanced")

    view.wantsLayer = true
    view.layer?.backgroundColor = Theme.menuBg.cgColor; view.layer?.borderColor = Theme.menuBorder.cgColor; view.layer?.borderWidth = 1
    view.shadow = { let s = NSShadow(); s.shadowColor = NSColor.black.withAlphaComponent(0.66); s.shadowBlurRadius = 24; s.shadowOffset = NSSize(width: 0, height: -8); return s }()

    titleLabel.textColor = Theme.fg; titleLabel.lineBreakMode = .byClipping
    var size: CGFloat = 12                                          // fitMenuTitle: shrink in half points until it fits, down to 8
    let measure = { (s: CGFloat) -> CGFloat in NSAttributedString(string: self.titleLabel.stringValue, attributes: [.font: NSFont.systemFont(ofSize: s)]).size().width }
    var guardN = 0
    while measure(size) > MoveAllPanel.inner - 4 && size > 8 && guardN < 20 { size -= 0.5; guardN += 1 }
    titleLabel.font = NSFont.systemFont(ofSize: size)

    allBtn.onClick = { [weak self] in self?.setAdvanced(false) }
    theseBtn.onClick = { [weak self] in self?.setAdvanced(true) }
    let modeRow = NSStackView(views: [allBtn, theseBtn]); modeRow.spacing = 4; modeRow.distribution = .fillEqually

    for p in [fromPop, toPop] { p.controlSize = .small; p.font = NSFont.systemFont(ofSize: 12); p.target = self }
    fromPop.action = #selector(fromChosen); toPop.action = #selector(toChosen)
    asLabel.font = NSFont.systemFont(ofSize: 12); asLabel.textColor = Theme.fg
    let asRow = NSStackView(views: [asLabel, toPop]); asRow.spacing = 6; asRow.alignment = .centerY

    pickScroll.documentView = pickDoc; pickScroll.drawsBackground = false; pickScroll.hasVerticalScroller = true; pickScroll.borderType = .noBorder

    contBox.target = self; contBox.action = #selector(contToggled); contBox.font = NSFont.systemFont(ofSize: 11.5)
    contBox.attributedTitle = NSAttributedString(string: "say `continue` where the last message was a usage notice", attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: Theme.fgDim])

    statusLabel.font = NSFont.systemFont(ofSize: 11.5); statusLabel.textColor = NSColor(white: 0x8c / 255.0, alpha: 1)
    statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    yes.onClick = { [weak self] in self?.confirmYes() }
    no.onClick = { [weak self] in self?.asking = false; self?.status = ""; self?.sync() }
    go.onClick = { [weak self] in self?.askGo() }
    confirmRow.setViews([yes, no], in: .leading); confirmRow.spacing = 4
    let goRow = NSStackView(views: [statusLabel, go]); goRow.spacing = 8; goRow.alignment = .centerY

    stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 6; stack.translatesAutoresizingMaskIntoConstraints = false
    for v in [titleLabel, modeRow, fromPop, fromBars, asRow, toBars, pickScroll, contBox, confirmRow, goRow] as [NSView] { stack.addArrangedSubview(v) }
    stack.setCustomSpacing(10, after: titleLabel)
    view.addSubview(stack)
    let w = MoveAllPanel.inner
    pickHeight = pickScroll.heightAnchor.constraint(equalToConstant: 40)
    fromBarsH = fromBars.heightAnchor.constraint(equalToConstant: 0); toBarsH = toBars.heightAnchor.constraint(equalToConstant: 0)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 8), stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 9),
      titleLabel.widthAnchor.constraint(equalToConstant: w), modeRow.widthAnchor.constraint(equalToConstant: w),
      fromPop.widthAnchor.constraint(equalToConstant: w), fromBars.widthAnchor.constraint(equalToConstant: w), fromBarsH,
      toPop.widthAnchor.constraint(equalToConstant: w - 28), toBars.widthAnchor.constraint(equalToConstant: w), toBarsH,
      pickScroll.widthAnchor.constraint(equalToConstant: w), pickHeight, contBox.widthAnchor.constraint(equalToConstant: w),
      goRow.widthAnchor.constraint(equalToConstant: w), statusLabel.widthAnchor.constraint(lessThanOrEqualToConstant: w - 50),
    ])
    sync()
    // the deck changes under the panel (a session ends, usage moves): look again now and then while it is open
    timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] t in
      guard let me = self, me.view.superview != nil else { t.invalidate(); return }
      if me.signatureNow() != me.signature { me.sync() }
    }
  }
  deinit { timer?.invalidate() }

  // ---- DeckPanel
  func preferredFrame(in b: CGRect) -> CGRect {                     // the palette's place; as tall as its content
    view.layoutSubtreeIfNeeded()
    let w = min(MoveAllPanel.width, b.width - 20), h = min(stack.fittingSize.height + 16, b.height - 80)
    return CGRect(x: (b.width - w) / 2, y: b.height - h - 60, width: w, height: h)
  }
  func opened(in window: NSWindow) {}
  func handleKey(_ event: NSEvent) -> Bool { false }                // Esc is the window's

  // ---- state -> views
  private var tilesOfFrom: [String] { Providers.moveTiles(meta, from) }
  private func label(_ id: String) -> String { Providers.moveLabel(meta, id) }
  private func worklist() -> [Tile] {
    let ids = Set(tilesOfFrom)
    return meta.tiles.filter { ids.contains($0.id) }
  }
  private func isPicked(_ id: String) -> Bool { picked[id] ?? true }
  /// what the "these" rows would send: the ticked sessions of the source account (moveGo's `only`)
  private func onlyIds() -> [String] { tilesOfFrom.filter { isPicked($0) } }

  private func signatureNow() -> String {
    let m = meta
    let tiles = worklist().map { "\($0.id)|\($0.title)|\($0.lastText)|\(isPicked($0.id))" }.joined(separator: ";")
    return [Providers.moveIds(m).joined(separator: ","), Providers.moveIds(m).map { "\(label($0))\(Providers.moveTiles(m, $0).count)" }.joined(separator: ","), from, to,
            tiles, JSON.text(m.usage.obj(from)), JSON.text(m.usage.obj(to)), advanced ? "T" : "F", cont ? "C" : "c", asking ? "A" : "a", busy ? "B" : "b", status, question].joined(separator: "#")
  }

  /// every view from the state (the Windows shell does the same before each paint)
  private func sync() {
    let m = meta, ids = Providers.moveIds(m)
    if !ids.contains(from) { from = MoveAll.busiest(m) }
    to = MoveAll.to(for: from, current: to, m)
    allBtn.mark(on: !advanced); theseBtn.mark(on: advanced)
    // the selects: "from" lists every account with its open sessions, "as" only the accounts of the same provider
    fromPop.removeAllItems(); toPop.removeAllItems()
    for id in ids {
      fromPop.addItem(withTitle: "\(label(id)) (\(Providers.moveTiles(m, id).count))"); fromPop.lastItem?.representedObject = id
      if Providers.moveGem(id) == Providers.moveGem(from) { toPop.addItem(withTitle: label(id)); toPop.lastItem?.representedObject = id }
    }
    if let i = fromPop.itemArray.firstIndex(where: { ($0.representedObject as? String) == from }) { fromPop.selectItem(at: i) }
    if let i = toPop.itemArray.firstIndex(where: { ($0.representedObject as? String) == to }) { toPop.selectItem(at: i) }
    // the bars: a Claude account's only
    for (bars, h, id) in [(fromBars, fromBarsH!, from), (toBars, toBarsH!, to)] {
      let gem = Providers.moveGem(id)
      bars.isHidden = gem
      let b = gem ? nil : bars.set(account: id, meta: m)
      h.constant = b ?? 0
    }
    // the tick list
    pickDoc.subviews.forEach { $0.removeFromSuperview() }; pickViews = []
    pickScroll.isHidden = !advanced
    if advanced {
      var y: CGFloat = 0
      let list = worklist()
      if list.isEmpty {
        let l = NSTextField(labelWithString: "No sessions in this account."); l.font = NSFont.systemFont(ofSize: 11.5); l.textColor = NSColor(white: 0x8c / 255.0, alpha: 1)
        l.frame = CGRect(x: 0, y: 0, width: MoveAllPanel.inner, height: 16); pickDoc.addSubview(l); y = 16
      }
      for t in list {
        let v = MVPickRow(t, on: isPicked(t.id), width: MoveAllPanel.inner - 4)
        v.onClick = { [weak self] in self?.togglePick(t.id) }
        v.frame.origin = CGPoint(x: 0, y: y); pickDoc.addSubview(v); pickViews.append(v); y += v.frame.height + 3
      }
      let content = max(16, y - 3)
      pickDoc.frame = CGRect(x: 0, y: 0, width: MoveAllPanel.inner - 4, height: content)
      pickHeight.constant = min(content, max(60, (view.superview?.bounds.height ?? 600) * 0.4))   // pickMax = 40% of the area
    }
    contBox.state = cont ? .on : .off
    confirmRow.isHidden = !asking
    statusLabel.stringValue = asking ? question : status
    statusLabel.isHidden = !asking && status.isEmpty
    go.isEnabled = !busy; go.alphaValue = busy ? 0.45 : 1
    signature = signatureNow()
    if let sv = view.superview { view.frame = preferredFrame(in: sv.bounds) }
  }

  // ---- what a click does
  private func setAdvanced(_ on: Bool) {                            // #move-advanced change: remembered, the list follows
    advanced = on
    if !TestHooks.active { UserDefaults.standard.set(on, forKey: "deck.moveadvanced") }
    status = ""; asking = false; sync()
  }
  @objc private func fromChosen() {
    guard let id = fromPop.selectedItem?.representedObject as? String else { return }
    chooseFrom(id)
  }
  private func chooseFrom(_ id: String) {
    if from != id { picked.removeAll() }                            // the ticks belong to the account they were made on
    from = id; to = MoveAll.to(for: id, current: to, meta); asking = false; status = ""; sync()
  }
  @objc private func toChosen() {
    guard let id = toPop.selectedItem?.representedObject as? String else { return }
    to = id; asking = false; status = ""; sync()
  }
  private func togglePick(_ id: String) { picked[id] = !isPicked(id); asking = false; status = ""; sync() }
  @objc private func contToggled() {
    cont = contBox.state == .on
    if !TestHooks.active { UserDefaults.standard.set(cont, forKey: "deck.movecontinue") }
    sync()
  }

  /// moveGo: the checks, then the question (nothing is sent yet)
  private func askGo() {
    let n = advanced ? onlyIds().count : tilesOfFrom.count
    asking = false
    if from == to { status = "Pick two different accounts."; sync(); return }
    if Providers.moveGem(from) != Providers.moveGem(to) { status = "Pick two accounts of the same provider."; sync(); return }
    if n == 0 { status = advanced ? "No sessions ticked." : "No \(label(from)) sessions are open here."; sync(); return }
    question = "Move \(n) \(label(from)) session\(n == 1 ? "" : "s") to \(label(to))? Busy ones lose the turn in progress. "
    asking = true; status = ""; sync()
  }
  /// moveYes: moveAll(from, to, continueIfUsage, onlyIds | null); the answer is a line: "Moved 3. "continue" queued for 1. Failed: ..."
  private func confirmYes() {
    let args: [Any] = [from, to, cont, advanced ? onlyIds() as Any : NSNull()]
    asking = false; status = "Moving\u{2026}"; busy = true; sync()
    if TestHooks.active {                                           // a test deck never moves anything: say which call was held back
      TestHooks.note("call moveAll \(JSON.text(args))"); TestHooks.note("BLOCKED moveAll \(JSON.text(args))")
      busy = false; status = "Blocked in a test run."; sync(); return
    }
    let wantContinue = cont
    conn.call("moveAll", args) { [weak self] r in
      guard let me = self else { return }
      me.busy = false
      switch r {
      case .failure(let e): me.status = "Failed: \(e.message)"
      case .success(let v):
        let o = v as? JSONObject ?? [:]
        var s = "Moved \(o.int("moved") ?? 0)."
        let us = o.int("usageSessions") ?? 0
        if wantContinue && us > 0 { s += " \"continue\" queued for \(us)." }
        let errs = o.arr("errors").map { ($0 as? String) ?? JSON.text($0) }
        if !errs.isEmpty { s += " Failed: " + errs.joined(separator: "; ") }
        me.status = s
      }
      me.sync()
    }
  }

  // ---- the driver
  func testSelect(_ which: String, _ value: String) -> Bool {
    let v = value.lowercased(), ids = Providers.moveIds(meta)
    guard let id = ids.first(where: { $0.lowercased() == v }) ?? ids.first(where: { label($0).lowercased().hasPrefix(v) }) else { return false }
    if which == "from" { chooseFrom(id); return true }
    if which == "to" { guard Providers.moveGem(id) == Providers.moveGem(from) else { return false }; to = id; asking = false; status = ""; sync(); return true }
    return false
  }
  func testDump() -> [String] {
    let m = meta
    var out = ["m13 panel=open from=\(from) to=\(to) advanced=\(advanced ? 1 : 0) continue=\(cont ? 1 : 0) asking=\(asking ? 1 : 0) busy=\(busy ? 1 : 0) fromCount=\(tilesOfFrom.count) picked=\(advanced ? onlyIds().count : -1)",
               "m13 text status=\"\(status)\" question=\"\(question)\"",
               "m13 bars from=\(Providers.moveGem(from) ? "none" : "rows=\(fromBars.rowCount)") to=\(Providers.moveGem(to) ? "none" : "rows=\(toBars.rowCount)") fromFable=\(MoveAll.hasFable(m, from) ? 1 : 0) toFable=\(MoveAll.hasFable(m, to) ? 1 : 0)"]
    out.append("m13 select from options=" + fromPop.itemArray.map { "\($0.representedObject as? String ?? "?")=\($0.title)" }.joined(separator: ","))
    out.append("m13 select to options=" + toPop.itemArray.map { "\($0.representedObject as? String ?? "?")=\($0.title)" }.joined(separator: ","))
    for t in worklist() { out.append("m13 row \(t.id) on=\(isPicked(t.id) ? 1 : 0) usageNotice=\(MoveAll.isUsageNotice(t.lastText) ? 1 : 0) title=\"\(t.title.isEmpty ? "New session" : t.title)\"") }
    return out
  }
}

extension MoveAllPanel: TestZoneProviding {
  /// the Windows kinds (overlays.hpp oz): move-mode all|these, move-select from|to, move-pick <tile>, move-continue, move-yes, move-no,
  /// move-go. A popup tracks in a loop, so the selects have an empty activate (use `m13select`).
  func testZones() -> [TestZone] {
    var out = [TestZone("panel", "moveall", frame: view.testFrame(view.bounds))]
    out.append(TestZone("move-mode", "all", label: "all", arg: advanced ? "" : "on", frame: allBtn.testFrame(allBtn.bounds), activate: { [weak self] in self?.setAdvanced(false) }))
    out.append(TestZone("move-mode", "these", label: "these", arg: advanced ? "on" : "", frame: theseBtn.testFrame(theseBtn.bounds), activate: { [weak self] in self?.setAdvanced(true) }))
    out.append(TestZone("move-select", "from", label: fromPop.titleOfSelectedItem ?? "", frame: fromPop.testFrame(fromPop.bounds), activate: {}))
    out.append(TestZone("move-select", "to", label: toPop.titleOfSelectedItem ?? "", frame: toPop.testFrame(toPop.bounds), activate: {}))
    if advanced {
      for v in pickViews {
        let id = v.tile.id
        out.append(TestZone("move-pick", id, label: v.tile.title.isEmpty ? "New session" : v.tile.title, arg: v.on ? "on" : "off", frame: v.testFrame(v.bounds), activate: { [weak self] in self?.togglePick(id) }))
      }
    }
    out.append(TestZone("move-continue", "", arg: cont ? "on" : "off", frame: contBox.testFrame(contBox.bounds), activate: { [weak self] in
      guard let me = self else { return }
      me.contBox.state = me.contBox.state == .on ? .off : .on; me.contToggled()
    }))
    if asking {
      out.append(TestZone("move-yes", "", label: "Move them", frame: yes.testFrame(yes.bounds), activate: { [weak self] in self?.confirmYes() }))
      out.append(TestZone("move-no", "", label: "Cancel", frame: no.testFrame(no.bounds), activate: { [weak self] in self?.no.onClick?() }))
    }
    out.append(TestZone("move-go", "", label: "Go", frame: go.testFrame(go.bounds), activate: { [weak self] in self?.askGo() }))
    return out
  }
}

// ---------------------------------------------------------------------------------------------- small views
private final class MVFlipped: NSView { override var isFlipped: Bool { true } }

/// a button that runs a closure (an NSButton tracks the mouse in a loop: the driver runs the closure itself); all / these are lit when on
private final class MVButton: NSButton {
  var onClick: (() -> Void)?
  init(_ title: String) {
    super.init(frame: .zero)
    self.title = title; bezelStyle = .rounded; controlSize = .small; font = NSFont.systemFont(ofSize: 11.5)
    target = self; action = #selector(fire)
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  @objc private func fire() { onClick?() }
  /// .move-mode.on: lighter ground, brighter ink
  func mark(on: Bool) {
    attributedTitle = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: on ? Theme.fg : Theme.fgDim])
    state = on ? .on : .off
  }
}

/// the session / week (/ Fable) bars of a Claude account (.t-bars in the panel): the same layout and colours as the tile's (TileFacePieces.barsLayout),
/// without the reset-time labels
private final class MVBars: NSView {
  override var isFlipped: Bool { true }
  private var layout: TileFacePieces.BarsLayout?
  var rowCount: Int { layout?.rows.count ?? 0 }
  /// the height this account's bars need (0 = none); the fake tile carries the account and, for a Fable-scoped window, a Fable model
  func set(account id: String, meta: DeckMeta) -> CGFloat {
    let t = Tile(["kind": "claude", "account": id, "model": MoveAll.hasFable(meta, id) ? "fable" : ""])
    layout = TileFacePieces.barsLayout(t, meta, width: MoveAllPanel.inner)
    needsDisplay = true
    return layout.map { $0.total > 0 ? $0.total : 0 } ?? 0
  }
  override func draw(_ dirty: NSRect) {
    guard let b = layout else { return }
    var y = (b.H - b.rowsH) / 2
    let alpha: CGFloat = b.ok ? 1 : 0.5
    for r in b.rows {
      let bar = CGRect(x: 0, y: y, width: bounds.width, height: 4)
      Theme.track.withAlphaComponent(alpha).setFill(); bar.fill()
      if r.has && r.used > 0 {
        let fr = CGRect(x: bar.minX, y: bar.minY, width: bar.width * CGFloat(r.used / 100), height: 4), t = r.used / 100
        Tint.ramp(r.cfg.from, r.cfg.to, t).withAlphaComponent(alpha).setFill(); fr.fill()   // VERIFY: Tint.ramp(String, String, Double) -> NSColor, as TileFacePieces.bars calls it (a flat fill instead of its gradient)
      }
      y += 7
    }
    if !b.note.isEmpty {
      NSAttributedString(string: b.note, attributes: [.font: TileFacePieces.noteFont, .foregroundColor: Theme.fgFaint])
        .draw(with: CGRect(x: 0, y: b.H + 6, width: bounds.width, height: b.noteH), options: [.usesLineFragmentOrigin])
    }
  }
}

/// one row of the tick list (.pick-row): title, the recent message (two lines), "usage notice"; a white bound = ticked
private final class MVPickRow: NSView {
  override var isFlipped: Bool { true }
  let tile: Tile, on: Bool
  var onClick: (() -> Void)?
  init(_ t: Tile, on: Bool, width: CGFloat) {
    tile = t; self.on = on
    super.init(frame: .zero)
    wantsLayer = true
    layer?.backgroundColor = NSColor(white: 0x16 / 255.0, alpha: 1).cgColor
    layer?.borderWidth = on ? 1 : 0; layer?.borderColor = NSColor.white.cgColor
    var y: CGFloat = 4
    func line(_ s: String, _ font: NSFont, _ color: NSColor, lines: Int = 1) {
      let l = NSTextField(wrappingLabelWithString: s); l.font = font; l.textColor = color; l.maximumNumberOfLines = lines; l.lineBreakMode = .byTruncatingTail
      let h = ceil(font.pointSize * 1.3) * CGFloat(lines)
      l.frame = CGRect(x: 7, y: y, width: width - 13, height: min(h, ceil(l.sizeThatFits(NSSize(width: width - 13, height: 1000)).height))); addSubview(l); y += l.frame.height
    }
    line(t.title.isEmpty ? "New session" : t.title, NSFont.systemFont(ofSize: 12), Theme.fg)
    let msg = MoveAll.message(t)
    if !msg.isEmpty { line(msg, NSFont.systemFont(ofSize: 10), NSColor(white: 0xb8 / 255.0, alpha: 1), lines: 2) }       // .pk-msg
    if !msg.isEmpty && MoveAll.isUsageNotice(t.lastText) { line("usage notice", NSFont.systemFont(ofSize: 10), Theme.attention) }   // .pk-usage
    let h = y + 4
    frame = CGRect(x: 0, y: 0, width: width, height: h)
    if on { let bar = CALayer(); bar.backgroundColor = NSColor.white.cgColor; bar.frame = CGRect(x: 0, y: 0, width: 2, height: h); layer?.addSublayer(bar) }
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  override func mouseDown(with event: NSEvent) { onClick?() }
}
