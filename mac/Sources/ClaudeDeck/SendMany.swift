// mac/Sources/ClaudeDeck/SendMany.swift — Send to several sessions: ONE thing (Prepare for compaction, End session, Pause,
// Pause until restart, Resume, or a prompt of your own) to every ticked session. A panel over the window like the palette:
// quick picks (All / None / Busy / Paused / one per account), a tick list (dimmed with its reason when the session cannot take the
// action, a busy mark where something keeps it active), the action and its sub-choice, the prompt box, the question with
// Yes / No, the result line. It only LOOPS over the per-tile calls the tile's own menu makes (Compaction.swift, Pause.swift,
// one `holdAdd` for a prompt of your own), each tile with its own call.
// UNBUILT, UNTESTED on a Mac (written on Windows; the CI's `swift build` compiles it).
// JS mirrored: renderer/js/61-sendmany.js. Windows counterpart: windows/src/app.cpp smSubs .. smYes (3039-3200), overlays.hpp
// drawSendMany, ui.hpp SendMany. 2026-12-17 (release 41): Codex and Grok tiles join the list ("c:codex" / "x:grok" quick picks), each
// action dimmed where that tile has no text for it, as app.cpp smWhy (UNBUILT on a Mac). Test driver: steps `m11select` `m11text` `m11pausebl`, dump `m11`, zones sm-quick / sm-pick /
// sm-select / edit sm-text / sm-typed / sm-send / sm-yes / sm-no (the Windows kinds), tool `sendmany-btn`.
import AppKit

enum SendMany {
  /// A row of the tick list. `why` = why the session cannot take the action ("" = it can); `busy` = what keeps it active
  struct Row { let id, name, why, busy: String; var on: Bool }
  static let actions: [(id: String, label: String)] = [("compact", "Prepare for compaction"), ("end", "End session"), ("pause", "Pause"),
                                                       ("pauseRestart", "Pause until restart"), ("resume", "Resume"), ("prompt", "A prompt of my own")]
  static func actionName(_ a: String) -> String { actions.first { $0.id == a }?.label ?? "A prompt of my own" }

  /// smSubs: the sub-choice of an action (compaction variant, or the reason a pause is for)
  static func subs(_ a: String) -> [(value: String, label: String)] {
    if a == "compact" { return Compaction.variants.map { ($0.value, $0.label) } }
    guard a == "pause" || a == "pauseRestart" || a == "resume" else { return [] }
    return (a == "pauseRestart" ? Pause.restarts : Pause.kinds).map { ($0.kind, a == "resume" ? $0.resume : $0.label) }
  }

  /// Pause.items answers for a Claude tile only; a Gemini tile's pause and resume reach it through the same calls (smWhy: "these
  /// reach a Gemini tile too", 2026-12-08), so ask as if it were one
  static func asClaude(_ t: Tile) -> Tile { var c = t; if c.kind == "agy" { c.kind = "claude" }; return c }

  /// smWhy: can this tile take the chosen action? The SAME conditions as its right-click menu; "" = yes, else the reason.
  /// `meta`: a Gemini, Codex or Grok tile takes a compaction or an End session where that prompt has a text for the chosen variant
  /// (Compaction.has), a Codex or Grok tile a Pause / Resume where it has the text for the chosen reason (Compaction.hasPause).
  static func why(_ t: Tile, action a: String, meta: DeckMeta, sub: String = "") -> String {
    let agent = t.kind == "codex" || t.kind == "grok"
    if a == "prompt" { return !["claude", "agy", "codex", "grok"].contains(t.kind) ? "not a Claude, Gemini, Codex or Grok session" : (t.exited ? "the session has exited" : "") }
    let pauseAct = a == "pause" || a == "pauseRestart" || a == "resume"
    let lifeAct = a == "compact" || a == "end"
    let variant = a == "compact" ? sub : ""
    let gemAct = pauseAct || (lifeAct && Compaction.has(Tile(["kind": "agy"]), a, meta, variant: variant))
    let agentAct = agent && (pauseAct ? Compaction.hasPause(t.kind, a == "resume" ? "resume" : "pause", sub, meta: meta) : lifeAct && Compaction.has(t, a, meta, variant: variant))
    if t.kind != "claude" && !(gemAct && t.kind == "agy") && !agentAct { return gemAct ? "not a Claude or Gemini session" : "not a Claude session" }
    if t.exited { return "the session has exited" }
    if lifeAct { return Compaction.has(t, a, meta, variant: variant) ? "" : "no such prompt for this session" }   // (a Claude tile always has its own)
    let label = a == "resume" ? "Resume" : a == "pause" ? "Pause" : "Pause until restart"
    if pauseItems(t, meta).contains(where: { $0.label == label }) { return "" }
    if a == "resume" { return "already resuming" }
    return t.status == "asleep" || t.status == "off" ? "asleep or off" : "already paused"
  }
  /// the tile menu's Pause / Resume rows of this tile, whatever its kind (a Codex or Grok tile's only where it has the texts)
  static func pauseItems(_ t: Tile, _ meta: DeckMeta) -> [Pause.Item] {
    t.kind == "codex" || t.kind == "grok" ? Pause.agentItems(t, meta) : Pause.items(asClaude(t))
  }
  /// smAcct: a quick pick's id - a Claude account's id, "g:<id>" a Gemini account's, "c:codex" the Codex tiles, "x:grok" the Grok
  /// tiles (Codex and Grok have one sign-in each, their own)
  static func acct(_ t: Tile) -> String {
    switch t.kind {
    case "agy": return "g:" + t.str("agyAccount")
    case "codex": return "c:" + (t.str("codexAccount").isEmpty ? "codex" : t.str("codexAccount"))   // one per account (app.cpp smAcct, release 41)
    case "grok": return "x:" + (t.str("grokAccount").isEmpty ? "grok" : t.str("grokAccount"))
    default: return t.account
    }
  }
  static func acctLabel(_ t: Tile, _ meta: DeckMeta) -> String {
    switch t.kind {
    case "agy": return TileStrip.agyAccountLabel(t.str("agyAccount"), meta)
    case "codex", "grok": return AgentAccounts.label(meta, t.kind, t.str(t.kind + "Account"))   // its account's label (app.cpp smAcctLabel)
    default: return TileStrip.acctLabel(t.account, meta)
    }
  }
  static func listed(_ t: Tile) -> Bool { ["claude", "agy", "codex", "grok"].contains(t.kind) && !hidden(t) }

  /// what keeps each session active (2026-12-08): the restart strip's own rows, meta.restart.blockers, sent armed or not
  static func busyReasons(_ meta: DeckMeta) -> [String: [String]] {
    var out: [String: [String]] = [:]
    for b in meta.restart.arr("blockers") { if let o = b as? JSONObject { out[o.str("id"), default: []].append(o.str("reason")) } }
    return out
  }
  static func isPaused(_ t: Tile) -> Bool {
    guard let p = t.pause else { return false }
    let s = p.str("state")
    return (s == "pausing" || s == "paused") && p.str("by") != "resume"
  }
  static func hidden(_ t: Tile) -> Bool { t.list("hiddenFeatures").contains { ($0 as? String) == "send" }   }   // an account rule hides "Send to several" from its account

  /// smRebuild: the list, the quick pick per account (Claude: its id; Gemini: "g:<id>"), whether any session is paused
  static func build(_ meta: DeckMeta, action: String, want: Set<String>, sub: String = "") -> (rows: [Row], accts: [(id: String, label: String)], anyPaused: Bool) {
    var rows: [Row] = [], accts: [(id: String, label: String)] = [], any = false
    let busyOf = busyReasons(meta)
    for t in meta.tiles where listed(t) {
      let acct = acctLabel(t, meta)
      let why = SendMany.why(t, action: action, meta: meta, sub: sub)
      var busy = ""
      if let b = busyOf[t.id], let first = b.first { busy = first + (b.count > 1 ? "  +\(b.count - 1) more" : "") }
      rows.append(Row(id: t.id, name: acct + "  " + (t.title.isEmpty ? "New session" : t.title), why: why, busy: busy, on: why.isEmpty && want.contains(t.id)))
      let a = SendMany.acct(t)
      if !accts.contains(where: { $0.id == a }) { accts.append((a, acct)) }
      if isPaused(t) { any = true }
    }
    return (rows, accts, any)
  }

  /// openSendMany: every running Claude session, Gemini, Codex and Grok tile ticked (one the action cannot reach is dimmed)
  static func openWant(_ meta: DeckMeta) -> Set<String> {
    Set(meta.tiles.filter { listed($0) && !$0.exited }.map { $0.id })
  }

  /// pauseBlockers (the restart strip's "Pause these…", 2026-12-08; M14 calls this): the panel opens on Pause until restart
  /// with exactly the sessions the strip lists ticked. Nothing is sent here: Send and its Yes are his.
  static func pauseBlockers(_ c: DeckWindowController) {
    c.showPanel(.sendMany)
    (c.panel as? SendManyPanel)?.setPauseBlockers()
  }

  static func register() {
    DeckPanels.register(.sendMany) { SendManyPanel(context: $0) }
    SidebarTools.insert(SidebarTool(id: "sendmany", label: "Send\u{2026}", tooltip: "Send to sessions", zoneKind: "tool", zoneId: "sendmany-btn", zoneLabel: "Send to several") { d, _ in
      guard let c = d as? DeckWindowController else { return }
      if c.panel is SendManyPanel { c.closePanel() } else { c.showPanel(.sendMany) }     // toggleSendMany
    }, before: "palette")
    Compaction.register()
    TestSteps.step { cmd, rest, args, win in
      switch cmd {
      case "m11select":                                       // m11select action|sub <id or label prefix>
        guard let p = win.panel as? SendManyPanel, args.count >= 2 else { return false }
        return p.testSelect(args[0], args[1...].joined(separator: " "))
      case "m11text":                                         // m11text <the prompt>
        guard let p = win.panel as? SendManyPanel else { return false }
        p.testSetText(rest); return true
      case "m11pausebl":                                      // the restart strip's "Pause these…"
        pauseBlockers(win); return true
      default: return nil
      }
    }
    TestSteps.dump { what, win in
      guard what == "m11" else { return nil }
      return (win.panel as? SendManyPanel)?.testDump() ?? ["m11 panel=closed"]
    }
  }
}

// ---------------------------------------------------------------------------------------------- small views
/// a button that runs a closure (an NSButton tracks the mouse in a loop: the driver runs the closure itself)
private final class SMButton: NSButton {
  var onClick: (() -> Void)?
  init(_ title: String, _ onClick: @escaping () -> Void) {
    super.init(frame: .zero)
    self.title = title; self.onClick = onClick; bezelStyle = .rounded; controlSize = .small; font = NSFont.systemFont(ofSize: 11.5)
    target = self; action = #selector(fire)
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  @objc private func fire() { onClick?() }
}

/// buttons laid out left to right, wrapping (.sm-quick)
private final class FlowView: NSView {
  override var isFlipped: Bool { true }
  /// place the buttons for `width`; the height used
  func place(_ buttons: [NSButton], width: CGFloat) -> CGFloat {
    subviews.forEach { $0.removeFromSuperview() }
    var x: CGFloat = 0, y: CGFloat = 0
    for b in buttons {
      b.sizeToFit()
      let w = b.frame.width, h: CGFloat = 20
      if x > 0 && x + w > width { x = 0; y += h + 4 }
      b.frame = CGRect(x: x, y: y, width: w, height: h); addSubview(b)
      x += w + 4
    }
    return buttons.isEmpty ? 0 : y + 20
  }
}

/// one row of the tick list (.pick-row): a white bound = ticked, dimmed = cannot take the action
private final class PickRowView: NSView {
  override var isFlipped: Bool { true }
  let row: SendMany.Row, refused: String
  var onClick: (() -> Void)?
  init(_ row: SendMany.Row, refused: String, width: CGFloat) {
    self.row = row; self.refused = refused
    super.init(frame: .zero)
    wantsLayer = true
    layer?.backgroundColor = NSColor(white: 0x16 / 255.0, alpha: 1).cgColor
    layer?.borderWidth = row.on ? 1 : 0; layer?.borderColor = NSColor.white.cgColor
    var y: CGFloat = 4
    func line(_ s: String, _ font: NSFont, _ color: NSColor) {
      let l = NSTextField(labelWithString: s); l.font = font; l.textColor = color; l.lineBreakMode = .byTruncatingTail
      l.frame = CGRect(x: 7, y: y, width: width - 13, height: ceil(font.pointSize * 1.3)); addSubview(l); y += l.frame.height
    }
    line(row.name, NSFont.systemFont(ofSize: 12), Theme.fg)
    if !row.busy.isEmpty { line(row.busy, NSFont.systemFont(ofSize: 10), NSColor(white: 0x8c / 255.0, alpha: 1)) }       // .pk-busy
    if !refused.isEmpty { line("refused: " + refused, NSFont.systemFont(ofSize: 10), Theme.attention) }
    let h = y + 4
    frame = CGRect(x: 0, y: 0, width: width, height: h)
    if row.on { let bar = CALayer(); bar.backgroundColor = NSColor.white.cgColor; bar.frame = CGRect(x: 0, y: 0, width: 2, height: h); layer?.addSublayer(bar) }
    alphaValue = row.why.isEmpty ? 1 : 0.4
    if !row.why.isEmpty { toolTip = row.why }
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  override func mouseDown(with event: NSEvent) { onClick?() }
}

// ---------------------------------------------------------------------------------------------- the panel
final class SendManyPanel: NSObject, DeckPanel {
  let view = NSView()
  private let ctx: DeckPanelContext
  private static let width: CGFloat = 400, inner: CGFloat = 384
  private var meta: DeckMeta { ctx.controller?.meta ?? ctx.meta }
  private var conn: DeckConnection { ctx.controller?.conn ?? ctx.conn }

  // the state (ui.hpp SendMany)
  private var action = "compact"
  private var sub: [String: String] = [:]
  private var want = Set<String>()
  private var typed = false
  private var asking = false, busy = false
  private var status = "", question = ""
  private var refused: [String: String] = [:]
  private var rows: [SendMany.Row] = [], accts: [(id: String, label: String)] = [], anyPaused = false
  private var signature = ""
  private var timer: Timer?

  // the views
  private let stack = NSStackView()
  private let flow = FlowView()
  private let pickScroll = NSScrollView(), pickDoc = FlippedView()
  private let actionPop = NSPopUpButton(frame: .zero, pullsDown: false), subPop = NSPopUpButton(frame: .zero, pullsDown: false)
  private let textScroll = NSTextView.scrollableTextView()
  private var text: NSTextView { textScroll.documentView as! NSTextView }
  private let typedBox = NSButton(checkboxWithTitle: "Don't wait for the turn to end (typed in now, not interrupting)", target: nil, action: nil)
  private let statusLabel = NSTextField(wrappingLabelWithString: "")
  private let yes = SMButton("Yes", {}), no = SMButton("No", {}), send = SMButton("Send", {})
  private var flowHeight: NSLayoutConstraint!, pickHeight: NSLayoutConstraint!
  private var pickViews: [PickRowView] = []

  init(context: DeckPanelContext) {
    ctx = context
    super.init()
    want = SendMany.openWant(context.meta)
    view.wantsLayer = true
    view.layer?.backgroundColor = Theme.menuBg.cgColor; view.layer?.borderColor = Theme.menuBorder.cgColor; view.layer?.borderWidth = 1
    view.shadow = { let s = NSShadow(); s.shadowColor = NSColor.black.withAlphaComponent(0.66); s.shadowBlurRadius = 24; s.shadowOffset = NSSize(width: 0, height: -8); return s }()

    let head = NSTextField(labelWithString: "Send to several sessions")
    head.font = NSFont.systemFont(ofSize: 12, weight: .semibold); head.textColor = Theme.fg; head.lineBreakMode = .byTruncatingTail

    pickScroll.documentView = pickDoc; pickScroll.drawsBackground = false; pickScroll.hasVerticalScroller = true; pickScroll.borderType = .noBorder
    for a in SendMany.actions { actionPop.addItem(withTitle: a.label) }
    actionPop.target = self; actionPop.action = #selector(actionChanged); actionPop.font = NSFont.systemFont(ofSize: 12)
    subPop.target = self; subPop.action = #selector(subChanged); subPop.font = NSFont.systemFont(ofSize: 12)

    text.isRichText = false; text.font = NSFont.systemFont(ofSize: 12); text.textColor = Theme.fg; text.backgroundColor = Theme.box
    text.insertionPointColor = Theme.fg; text.isContinuousSpellCheckingEnabled = false; text.isAutomaticQuoteSubstitutionEnabled = false
    text.isAutomaticDashSubstitutionEnabled = false; text.isAutomaticTextReplacementEnabled = false; text.allowsUndo = true
    textScroll.borderType = .bezelBorder; textScroll.hasVerticalScroller = true     // placeholder: "The prompt, sent to each ticked session for its next turn" (set as the tooltip: NSTextView has none)
    text.toolTip = "The prompt, sent to each ticked session for its next turn"
    typedBox.target = self; typedBox.action = #selector(typedToggled); typedBox.font = NSFont.systemFont(ofSize: 11.5)
    statusLabel.font = NSFont.systemFont(ofSize: 11.5); statusLabel.textColor = NSColor(white: 0x8c / 255.0, alpha: 1)

    yes.onClick = { [weak self] in self?.confirmYes() }
    no.onClick = { [weak self] in self?.asking = false; self?.status = ""; self?.sync() }
    send.onClick = { [weak self] in self?.ask() }
    let confirmRow = NSStackView(views: [yes, no]); confirmRow.spacing = 4

    stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 6; stack.translatesAutoresizingMaskIntoConstraints = false
    let sendRow = NSStackView(views: [statusLabel, send]); sendRow.spacing = 8; sendRow.alignment = .centerY
    statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    for v in [head, flow, pickScroll, actionPop, subPop, textScroll, typedBox, confirmRow, sendRow] as [NSView] { stack.addArrangedSubview(v) }
    view.addSubview(stack)
    flowHeight = flow.heightAnchor.constraint(equalToConstant: 20); pickHeight = pickScroll.heightAnchor.constraint(equalToConstant: 40)
    let w = SendManyPanel.inner
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 8), stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
      head.widthAnchor.constraint(equalToConstant: w), flow.widthAnchor.constraint(equalToConstant: w), flowHeight,
      pickScroll.widthAnchor.constraint(equalToConstant: w), pickHeight,
      actionPop.widthAnchor.constraint(equalToConstant: w), subPop.widthAnchor.constraint(equalToConstant: w),
      textScroll.widthAnchor.constraint(equalToConstant: w), textScroll.heightAnchor.constraint(equalToConstant: 56),
      typedBox.widthAnchor.constraint(equalToConstant: w), sendRow.widthAnchor.constraint(equalToConstant: w),
      statusLabel.widthAnchor.constraint(lessThanOrEqualToConstant: w - 120),
    ])
    sync()
    // the list follows the deck (a session ends, one goes busy): look again now and then while the panel is open
    timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] t in
      guard let me = self, me.view.superview != nil else { t.invalidate(); return }
      me.refresh()
    }
  }
  deinit { timer?.invalidate() }

  // ---- DeckPanel
  func preferredFrame(in b: CGRect) -> CGRect {            // the palette's place; as tall as its content (the list is capped at 40% of the window)
    pickHeight.constant = min(pickHeight.constant, max(60, b.height * 0.4))
    view.layoutSubtreeIfNeeded()
    let w = min(SendManyPanel.width, b.width - 20), h = min(stack.fittingSize.height + 16, b.height - 80)
    return CGRect(x: (b.width - w) / 2, y: b.height - h - 60, width: w, height: h)
  }
  func opened(in window: NSWindow) {}
  func handleKey(_ event: NSEvent) -> Bool { false }       // Esc is the window's; the prompt box takes the rest while it has the keyboard

  // ---- state -> views
  private var hasSub: Bool { !SendMany.subs(action).isEmpty }
  private func subValue() -> String {
    let l = SendMany.subs(action)
    if let v = sub[action], l.contains(where: { $0.value == v }) { return v }
    return l.first?.value ?? ""
  }
  private func subLabel() -> String { SendMany.subs(action).first { $0.value == subValue() }?.label ?? "" }
  private func ticked() -> [String] { rebuild(); return rows.filter { $0.on }.map { $0.id } }
  private func rebuild() {
    let b = SendMany.build(meta, action: action, want: want, sub: subValue())
    rows = b.rows; accts = b.accts; anyPaused = b.anyPaused
  }
  private var tickedCount: Int { rows.filter { $0.on }.count }
  private var sendLabel: String { "Send to \(tickedCount) session\(tickedCount == 1 ? "" : "s")" }

  /// the deck changed under the panel: redo the views only when something they show changed
  private func refresh() {
    rebuild()
    let sig = rows.map { "\($0.id)|\($0.name)|\($0.why)|\($0.busy)|\($0.on)" }.joined(separator: ";") + "#" + accts.map { $0.id }.joined(separator: ",") + (anyPaused ? "P" : "")
    if sig != signature { sync() }
  }
  /// every view from the state (the Windows shell does the same before each paint)
  private func sync() {
    rebuild()
    // quick picks
    var qs: [NSButton] = []
    func quick(_ label: String, _ id: String) { qs.append(SMButton(label) { [weak self] in self?.quick(id) }) }
    quick("All", "all"); quick("None", "none"); quick("Busy", "busy")      // Busy: the sessions something keeps active (the restart strip's rows)
    if anyPaused { quick("Paused", "paused") }
    for a in accts { quick(a.label, "acct:" + a.id) }
    quickButtons = qs; quickIds = ["all", "none", "busy"] + (anyPaused ? ["paused"] : []) + accts.map { "acct:" + $0.id }
    flowHeight.constant = max(20, flow.place(qs, width: SendManyPanel.inner))
    // the list
    pickDoc.subviews.forEach { $0.removeFromSuperview() }; pickViews = []
    var y: CGFloat = 0
    if rows.isEmpty {
      let l = NSTextField(labelWithString: "No sessions are open here."); l.font = NSFont.systemFont(ofSize: 11.5); l.textColor = NSColor(white: 0x8c / 255.0, alpha: 1)
      l.frame = CGRect(x: 0, y: 0, width: SendManyPanel.inner, height: 16); pickDoc.addSubview(l); y = 16
    }
    for r in rows {
      let v = PickRowView(r, refused: refused[r.id] ?? "", width: SendManyPanel.inner - 4)
      v.onClick = { [weak self] in self?.toggle(r.id) }
      v.frame.origin = CGPoint(x: 0, y: y); pickDoc.addSubview(v); pickViews.append(v); y += v.frame.height + 3
    }
    let content = max(16, y - 3)
    pickDoc.frame = CGRect(x: 0, y: 0, width: SendManyPanel.inner - 4, height: content)
    pickHeight.constant = min(content, max(60, (view.superview?.bounds.height ?? 600) * 0.4))
    signature = rows.map { "\($0.id)|\($0.name)|\($0.why)|\($0.busy)|\($0.on)" }.joined(separator: ";") + "#" + accts.map { $0.id }.joined(separator: ",") + (anyPaused ? "P" : "")
    // the selects, the prompt box
    if let i = SendMany.actions.firstIndex(where: { $0.id == action }), actionPop.indexOfSelectedItem != i { actionPop.selectItem(at: i) }
    subPop.removeAllItems(); for s in SendMany.subs(action) { subPop.addItem(withTitle: s.label) }
    if let i = SendMany.subs(action).firstIndex(where: { $0.value == subValue() }) { subPop.selectItem(at: i) }
    subPop.isHidden = !hasSub
    let prompt = action == "prompt"
    textScroll.isHidden = !prompt; typedBox.isHidden = !prompt; typedBox.state = typed ? .on : .off
    // the question / status and Send
    yes.superview?.isHidden = !asking
    statusLabel.stringValue = asking ? question : status
    statusLabel.isHidden = !asking && status.isEmpty
    send.title = sendLabel; send.isEnabled = tickedCount > 0 && !busy; send.alphaValue = send.isEnabled ? 1 : 0.45
    resize()
  }
  /// the panel is as tall as what it shows, from the same top
  private func resize() {
    guard let sv = view.superview else { return }
    view.frame = preferredFrame(in: sv.bounds)
  }

  // ---- what a click does
  private var quickButtons: [NSButton] = [], quickIds: [String] = []
  private func toggle(_ id: String) {                          // sm-pick: a dimmed row does nothing
    rebuild()
    guard let r = rows.first(where: { $0.id == id }), r.why.isEmpty else { return }
    if want.contains(id) { want.remove(id) } else { want.insert(id) }
    status = ""; asking = false; refused = [:]; sync()
  }
  /// smQuick: Paused also makes the action Resume (2026-12-08)
  private func quick(_ id: String) {
    if id == "paused" { action = "resume" }
    rebuild(); want = []
    for r in rows {
      if !r.why.isEmpty || id == "none" { continue }
      if id == "busy" && r.busy.isEmpty { continue }
      let t = meta.tile(r.id)
      if id == "paused" { guard let t = t, SendMany.isPaused(t) else { continue } }
      if id.hasPrefix("acct:") {
        let a = String(id.dropFirst(5))
        guard let t = t else { continue }
        if SendMany.acct(t) != a || !SendMany.listed(t) { continue }
      }
      want.insert(r.id)
    }
    sync()
  }
  @objc private func actionChanged() {
    let i = actionPop.indexOfSelectedItem
    guard i >= 0 && i < SendMany.actions.count else { return }
    chooseAction(SendMany.actions[i].id)
  }
  private func chooseAction(_ a: String) {
    action = a; status = ""; asking = false; refused = [:]; sync()
    if a == "prompt" { view.window?.makeFirstResponder(text) }
  }
  @objc private func subChanged() {
    let i = subPop.indexOfSelectedItem, l = SendMany.subs(action)
    guard i >= 0 && i < l.count else { return }
    chooseSub(l[i].value)
  }
  private func chooseSub(_ v: String) { sub[action] = v; status = ""; asking = false; sync() }
  @objc private func typedToggled() { typed = typedBox.state == .on; status = ""; asking = false; sync() }

  /// smAsk
  private func ask() {
    let ids = ticked(); asking = false; refused = [:]
    if ids.isEmpty { return }
    if action == "prompt" && text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { status = "Type the prompt first."; sync(); return }
    let what = action == "prompt" ? "your prompt" : hasSub ? SendMany.actionName(action) + ": " + subLabel() : SendMany.actionName(action)
    question = "Send \(what) to \(ids.count) session\(ids.count == 1 ? "" : "s")? "
    asking = true; status = ""; sync()
  }
  /// smYes: one call (or queue) per ticked tile, all at once; the result line says how many took it
  private func confirmYes() {
    let ids = ticked(); asking = false; refused = [:]
    if ids.isEmpty { sync(); return }
    let sub = subValue(), body = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
    var ok = 0, left = ids.count, failed: [String: String] = [:]
    busy = true; status = "Sending\u{2026}"; sync()
    for id in ids {
      sendOne(id, sub, body) { [weak self] good, why in
        if good { ok += 1 } else { failed[id] = why }
        left -= 1
        guard left == 0, let me = self else { return }
        me.busy = false; me.refused = failed
        if failed.isEmpty { me.status = ""; me.ctx.controller?.closePanel() }
        else { me.status = "Sent to \(ok) of \(ids.count)."; me.sync() }
      }
    }
  }
  /// smSendOne: the same calls the tile's own menu makes
  private func sendOne(_ id: String, _ sub: String, _ body: String, _ fin: @escaping (Bool, String) -> Void) {
    guard let t = meta.tile(id) else { fin(false, "the session is gone"); return }
    let done: (Result<Any?, DeckError>) -> Void = { r in if case .failure(let e) = r { fin(false, e.message) } else { fin(true, "") } }
    switch action {
    case "compact":
      let specs = Compaction.prepSpecs(t, sub, meta)
      if specs.isEmpty { fin(false, "not available now"); return }
      Compaction.queue(conn, id, specs, done)
    case "end":
      let specs = Compaction.endSpecs(t, meta)
      if specs.isEmpty { fin(false, "not available now"); return }
      Compaction.queue(conn, id, specs, done)
    case "prompt":
      conn.call("holdAdd", [id, ["kind": typed ? "typed" : "next", "text": body] as [String: Any]], done: done)
    default:
      let label = action == "resume" ? "Resume" : action == "pause" ? "Pause" : "Pause until restart"
      for p in SendMany.pauseItems(t, meta) where p.label == label {
        for s in p.sub where ((s.args.count > 1 ? s.args[1] as? [String: Any] : nil)?["kind"] as? String) == sub { conn.call(s.fn, s.args, done: done); return }
      }
      let w = SendMany.why(t, action: action, meta: meta, sub: sub)
      fin(false, w.isEmpty ? "not available now" : w)
    }
  }

  /// pauseBlockers: see SendMany.pauseBlockers
  func setPauseBlockers() {
    action = "pauseRestart"
    want = Set(meta.restart.arr("blockers").compactMap { ($0 as? JSONObject)?.str("id") }.filter { !$0.isEmpty })
    sync()
  }

  // ---- the driver (m11select / m11text / dump m11)
  func testSelect(_ what: String, _ value: String) -> Bool {
    let v = value.lowercased()
    if what == "action" {
      guard let a = SendMany.actions.first(where: { $0.id.lowercased() == v || $0.label.lowercased().hasPrefix(v) }) else { return false }
      chooseAction(a.id); return true
    }
    if what == "sub" {
      guard let s = SendMany.subs(action).first(where: { $0.value.lowercased() == v || $0.label.lowercased().hasPrefix(v) }) else { return false }
      chooseSub(s.value); return true
    }
    return false
  }
  func testSetText(_ s: String) { text.string = s }
  func testDump() -> [String] {
    rebuild()
    var out = ["m11 panel=open action=\(action) sub=\(subValue()) hasSub=\(hasSub ? 1 : 0) prompt=\(action == "prompt" ? 1 : 0) typed=\(typed ? 1 : 0) asking=\(asking ? 1 : 0) busy=\(busy ? 1 : 0) canSend=\(send.isEnabled ? 1 : 0) ticked=\(tickedCount) rows=\(rows.count)",
               "m11 send label=\"\(sendLabel)\" status=\"\(status)\" question=\"\(question)\""]
    for r in rows { out.append("m11 row \(r.id) on=\(r.on ? 1 : 0) why=\"\(r.why)\" busy=\"\(r.busy)\" refused=\"\(refused[r.id] ?? "")\" name=\"\(r.name)\"") }
    for a in accts { out.append("m11 acct \(a.id) \(a.label)") }
    return out
  }
}

private final class FlippedView: NSView { override var isFlipped: Bool { true } }

extension SendManyPanel: TestZoneProviding {
  /// the Windows kinds (overlays.hpp oz): sm-quick, sm-pick, sm-select, edit sm-text, sm-typed, sm-send, sm-yes, sm-no. A popup menu
  /// tracks in a loop, so the selects have an empty activate (use `m11select`); the rest run their closure.
  func testZones() -> [TestZone] {
    var out = [TestZone("panel", "sendmany", frame: view.testFrame(view.bounds))]
    for (i, b) in quickButtons.enumerated() where i < quickIds.count {
      let id = quickIds[i]
      out.append(TestZone("sm-quick", id, label: b.title, frame: b.testFrame(b.bounds), activate: { [weak self] in self?.quick(id) }))
    }
    for v in pickViews {
      let id = v.row.id
      out.append(TestZone("sm-pick", id, label: v.row.name, arg: v.row.why.isEmpty ? (v.row.on ? "on" : "off") : v.row.why, frame: v.testFrame(v.bounds), activate: { [weak self] in self?.toggle(id) }))
    }
    out.append(TestZone("sm-select", "action", label: actionPop.titleOfSelectedItem ?? "", frame: actionPop.testFrame(actionPop.bounds), activate: {}))
    if hasSub { out.append(TestZone("sm-select", "sub", label: subPop.titleOfSelectedItem ?? "", frame: subPop.testFrame(subPop.bounds), activate: {})) }
    if action == "prompt" {
      out.append(TestZone("edit", "sm-text", label: text.string, frame: textScroll.testFrame(textScroll.bounds)))
      out.append(TestZone("sm-typed", "", frame: typedBox.testFrame(typedBox.bounds), activate: { [weak self] in
        guard let me = self else { return }
        me.typedBox.state = me.typedBox.state == .on ? .off : .on; me.typedToggled()
      }))
    }
    if asking {
      out.append(TestZone("sm-yes", "", label: "Yes", frame: yes.testFrame(yes.bounds), activate: { [weak self] in self?.confirmYes() }))
      out.append(TestZone("sm-no", "", label: "No", frame: no.testFrame(no.bounds), activate: { [weak self] in self?.no.onClick?() }))
    }
    if send.isEnabled { out.append(TestZone("sm-send", "", label: send.title, frame: send.testFrame(send.bounds), activate: { [weak self] in self?.ask() })) }
    return out
  }
}
