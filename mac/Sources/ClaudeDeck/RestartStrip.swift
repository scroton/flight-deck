// mac/Sources/ClaudeDeck/RestartStrip.swift — Restart when quiet (audit package M14): the restart button in the tool row
// (plain / armed / offer looks and tooltips), the strip above the tile list (its title, the blocker rows, the note and
// Arm / Later / Pause these… / Now / Cancel), the second click "Now" past a blocker takes (4 s), the clock in the tool row
// (the deck's time, ticking between metas on the tile list's own clock), and this package's hook into the sidebar: ONE call
// from SidebarView.update (`RestartStrip.sync`) and one from its zones. The driver button is in Driver.swift.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain). VERIFY marks what to check on the first build.
// Windows counterpart: windows/src/sidebar.cpp restartStrip (1813) and tools() (the restart button, the clock);
// windows/src/app.cpp the "restart" click (5415), restartCancel (5503), pauseBlockers (3116), the palette rows (2767).
// JS mirrored: renderer/js/82-restart.js (renderRestartStrip, the click handler, restartPaletteItems), style.css .restart-strip / .rs-*.
//
// meta.restart: { armed, why ('manual' | 'update'), quietSince, settleLeftMs, blockers: [{ id, title, reason }], shells,
//                 update: { files, since } | null }. The strip shows while armed or when an update is waiting (the offer); the
//                 `code` object of the Electron deck (a git folder against origin/main) is the Electron deck's own and is not
//                 drawn here, as on Windows. A deck that sends no `restart` at all has no button and no strip.
// Calls: restartWhenQuiet(on, why), restartNow(), updateLater(). In a DRIVEN run none of the three is sent (a scratch deck
// would relaunch itself): the call is only noted, as `call <fn> <args>` and `BLOCKED <fn>` (Windows: app.cpp `never`, 510).
import AppKit
import DeckCoreBridge

enum RestartStrip {
  /// Called once from Registries.bootstrap() (// M14).
  static func register() {
    SidebarTools.insert(SidebarTool(id: "restart", label: "\u{21BB}", tooltip: "Restart the deck when every session is quiet", zoneKind: "tool", zoneId: "restart-btn", zoneLabel: "Restart when quiet") { d, _ in
      guard let c = d as? DeckWindowController else { return }
      let i = info(c.meta, remote: !c.conn.isLocal)
      if i.armed { cancel(c) } else { arm(c, i) }                  // 82-restart.js restartBtn: the button arms it, and cancels it
    }, before: "settings")
    Driver.register()
    TestSteps.step { cmd, rest, args, win in
      switch cmd {
      case "m14confirm":                                          // m14confirm: as the palette's "Restart deck now…" (6 s on the strip)
        confirmNow(win, seconds: 6); return true
      default: return nil
      }
    }
    TestSteps.dump { what, win in what.trimmingCharacters(in: .whitespaces) == "m14" ? testDump(win) : nil }
  }

  // ------------------------------------------------------------------ the state, read from meta.restart
  struct Blocker { let id, title, reason: String }
  struct Info {
    var supported = false, armed = false, offer = false, strip = false, settling = false
    var why = "", files = "", title = ""
    var shells = 0, settleMs = 0.0
    var blockers: [Blocker] = []
    var hasUpdate = false
    // a REMOTE desk: whose restart this is (pcName / deckWords below); all empty on the deck's own window
    var remote = false, pc = "", deck = "the deck", whereLine = "", selfLine = ""
  }
  /// The computer whose deck a REMOTE desk's restart acts on (meta.pc, at most 24 characters; a deck of an earlier build
  /// sends none): every place that offers the restart there says whose it is (2026-12-23: at home he meant to
  /// restart the desk and armed the office deck's restart). windows/src/ui.hpp restartPcName / restartDeckWords.
  static func pcName(_ meta: DeckMeta, remote: Bool) -> String {
    guard remote, let n = meta.raw["pc"] as? String else { return "" }
    return n.count > 24 ? String(n.prefix(24)) + "\u{2026}" : n
  }
  /// "the deck" on its own window; on a remote desk "the deck on <computer>", or "the deck this desk shows" with no name
  static func deckWords(_ meta: DeckMeta, remote: Bool) -> String {
    if !remote { return "the deck" }
    let n = pcName(meta, remote: true)
    return n.isEmpty ? "the deck this desk shows" : "the deck on " + n
  }
  /// 82-restart.js paintRestart / renderRestartStrip, as sidebar.cpp restartStrip reads them
  static func info(_ meta: DeckMeta, remote: Bool = false) -> Info {
    var i = Info()
    guard let r = meta.raw["restart"] as? JSONObject else { return i }
    if remote {                                                   // sidebar.cpp restartWhere / restartSelf
      i.remote = true; i.pc = pcName(meta, remote: true); i.deck = deckWords(meta, remote: true)
      i.whereLine = "This restarts " + i.deck + ", not this desk."
      i.selfLine = "This desk alone: close it and open it again."
    }
    i.supported = true
    i.armed = r.bool("armed")
    i.hasUpdate = r["update"] is JSONObject
    i.strip = i.armed || i.hasUpdate
    i.offer = !i.armed && i.hasUpdate
    i.why = r.str("why"); i.shells = Int(r.double("shells") ?? 0); i.settleMs = r.double("settleLeftMs") ?? 0
    i.files = r.obj("update").arr("files").compactMap { $0 as? String }.joined(separator: ", ")
    if i.armed { i.blockers = r.arr("blockers").compactMap { ($0 as? JSONObject).map { Blocker(id: $0.str("id"), title: $0.str("title"), reason: $0.str("reason")) } } }
    i.settling = i.armed && i.blockers.isEmpty
    if !i.armed { i.title = "Deck update waiting: " + i.files }
    else if !i.blockers.isEmpty { i.title = (i.why == "update" ? "Update: restart" : "Restart") + " when quiet, waiting on \(i.blockers.count)" }
    else { i.title = "Quiet: restarting in \(max(1, Int((i.settleMs / 1000).rounded(.up)))) s" }
    return i
  }
  static func buttonTip(_ i: Info) -> String {
    if i.remote {                                                 // sidebar.cpp tools(): a remote desk names whose restart it is
      return i.armed ? "Restart of \(i.deck) armed: it goes when every session is quiet. Click to cancel."
        : i.offer ? "The code of \(i.deck) changed on disk. Click to restart it when every session is quiet."
        : "Restart \(i.deck) when every session is quiet. Not this desk: to restart this desk, close it and open it again."
    }
    return i.armed ? "Restart armed: it goes when every session is quiet. Click to cancel."
      : i.offer ? "The deck's code changed on disk. Click to restart when every session is quiet." : "Restart the deck when every session is quiet"
  }

  // ------------------------------------------------------------------ the calls
  /// restartWhenQuiet / restartNow / updateLater. A driven run only notes them (and says BLOCKED): see the file header.
  static func send(_ c: DeckWindowController, _ fn: String, _ args: [Any]) {
    if TestHooks.active { TestHooks.note("call \(fn) \(JSON.text(args))"); TestHooks.note("BLOCKED \(fn)"); return }
    c.conn.call(fn, args) { [weak c] r in c?.callDone(r) }
  }
  static func arm(_ c: DeckWindowController, _ i: Info) { send(c, "restartWhenQuiet", [true, i.hasUpdate ? "update" : "manual"]) }
  static func cancel(_ c: DeckWindowController) { view(of: c)?.clearConfirm(); send(c, "restartWhenQuiet", [false]) }
  /// the palette's "Restart deck now…" (88-palette.js restartPaletteItems): the strip asks again before it stops anything
  static func confirmNow(_ c: DeckWindowController, seconds: TimeInterval) { view(of: c)?.confirm(seconds: seconds) }
  static func view(of c: DeckWindowController) -> RestartStripView? { c.sidebar.subviews.compactMap { $0 as? RestartStripView }.first }

  // ------------------------------------------------------------------ the hook: ONE call from SidebarView.update
  /// A meta arrived (or the selection / layout changed): the strip, the two buttons' looks, the clock. Installs itself the first time.
  static func sync(_ sb: SidebarView, _ meta: DeckMeta) {
    guard let c = sb.delegate as? DeckWindowController else { return }
    let strip = sb.subviews.compactMap { $0 as? RestartStripView }.first ?? install(in: sb)
    strip?.controller = c
    let i = info(meta, remote: !c.conn.isLocal)
    strip?.set(i)
    // the buttons' looks (sidebar.cpp tools(): restart amber when armed, green when offered; drive by who has it)
    if let b = toolButton(sb, "restart") {
      b.isHidden = !i.supported
      b.toolTip = buttonTip(i)
      style(b, "\u{21BB}", i.armed ? Theme.rgb(0xfbbf24) : i.offer ? Theme.green : Theme.fgDim)
    }
    if let b = toolButton(sb, "drive") {
      let look = Driver.look(meta, me: Driver.me(c))
      b.toolTip = Driver.tip(meta, me: Driver.me(c))
      style(b, Driver.glyph(meta), look == "mine" || look == "on" ? Theme.green : look == "other" || look == "off" ? Theme.fgFaint : Theme.fgDim)
    }
    if let tools = toolsStack(sb) {                                        // the clock (sidebar.cpp tools(): the collapse button's time)
      if (tools.arrangedSubviews.first as? NSTextField)?.identifier?.rawValue != "m14clock" {
        let l = NSTextField(labelWithString: "")
        l.identifier = NSUserInterfaceItemIdentifier("m14clock"); l.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        l.textColor = Theme.fgDim; l.toolTip = "The deck's time"
        tools.insertArrangedSubview(l, at: 0)
      }
      (tools.arrangedSubviews.first as? NSTextField)?.stringValue = clock(sb.list.nowMs)
    }
    Driver.push(c)
  }
  /// "3:04": the deck's `now` in this machine's time zone, 12 hours (sidebar.cpp fmtClock). `ms` ticks on TileListView.nowMs, the clock
  /// the tile ages use (M06), so the two never disagree.
  static func clock(_ ms: Double) -> String { clockFormat.string(from: Date(timeIntervalSince1970: ms / 1000)) }
  private static let clockFormat: DateFormatter = { let f = DateFormatter(); f.dateFormat = "h:mm"; return f }()
  fileprivate static func tickClock(_ sb: SidebarView) {
    (toolsStack(sb)?.arrangedSubviews.first as? NSTextField).map { if $0.identifier?.rawValue == "m14clock" { $0.stringValue = clock(sb.list.nowMs) } }
  }
  private static func toolsStack(_ sb: SidebarView) -> NSStackView? {
    sb.subviews.compactMap { $0 as? NSStackView }.first { $0.arrangedSubviews.contains { $0.identifier?.rawValue == "settings" } }
  }
  private static func toolButton(_ sb: SidebarView, _ id: String) -> NSButton? {
    toolsStack(sb)?.arrangedSubviews.first { $0.identifier?.rawValue == id } as? NSButton
  }
  private static func style(_ b: NSButton, _ title: String, _ color: NSColor) {
    b.attributedTitle = NSAttributedString(string: " \(title) ", attributes: [.font: Theme.menuFont, .foregroundColor: color])
  }

  /// the strip goes between the asks tile and the list: the list's top edge is moved from the asks tile to the strip's bottom
  private static func install(in sb: SidebarView) -> RestartStripView? {
    guard let scroll = sb.subviews.first(where: { $0 is NSScrollView }),
          let old = sb.constraints.first(where: { ($0.firstItem as AnyObject?) === scroll && $0.firstAttribute == .top }) else { NSLog("RestartStrip: the list's top constraint was not found; no strip"); return nil }    // VERIFY: the constraint is found (it is a SidebarView.init one: scroll.top = asksTile.bottom + 4)
    let strip = RestartStripView(frame: .zero)
    strip.translatesAutoresizingMaskIntoConstraints = false
    sb.addSubview(strip)
    old.isActive = false
    NSLayoutConstraint.activate([
      strip.topAnchor.constraint(equalTo: sb.asksTile.bottomAnchor, constant: 4),
      strip.leadingAnchor.constraint(equalTo: sb.leadingAnchor, constant: Theme.tilePadX),
      strip.trailingAnchor.constraint(equalTo: sb.trailingAnchor, constant: -Theme.tilePadX),
      scroll.topAnchor.constraint(equalTo: strip.bottomAnchor, constant: old.constant),
    ])
    strip.onTick = { [weak sb] in if let sb = sb { tickClock(sb) } }
    return strip
  }

  // ------------------------------------------------------------------ the driver's dump
  static func testDump(_ c: DeckWindowController) -> [String] {
    let i = info(c.meta, remote: !c.conn.isLocal)
    var out: [String] = []
    let v = view(of: c)
    out.append("m14 whose remote=\(i.remote ? 1 : 0) pc='\(i.pc)' where='\(i.whereLine)' self='\(i.selfLine)'")
    out.append("m14 strip shown=\(i.strip ? 1 : 0) armed=\(i.armed ? 1 : 0) offer=\(i.offer ? 1 : 0) settling=\(i.settling ? 1 : 0) title='\(i.title)' rows=\(i.blockers.count) note='\(noteText(i))'")
    out.append("m14 buttons \(v?.layoutNow().buttons.map { "\($0.act)=\($0.label)" }.joined(separator: ",") ?? "-") confirming=\(v?.confirming(i) == true ? 1 : 0)")
    out.append("m14 restartbtn supported=\(i.supported ? 1 : 0) state=\(i.armed ? "armed" : i.offer ? "offer" : "plain") tip='\(buttonTip(i))'")
    out.append("m14 clock '\(clock(c.sidebar.list.nowMs))'")
    let me = Driver.me(c)
    out.append("m14 drive words=\(RemoteDesk.newDriverWords(c.meta) ? "new" : "old") driver=\(Driver.current(c.meta)) me=\(me) look=\(Driver.look(c.meta, me: me)) glyph=\(Driver.glyph(c.meta)) remoteDesk=\(c.meta.raw["remoteDesk"].map { JSON.text($0) } ?? "-")")
    out.append("m14 drive tip '\(Driver.tip(c.meta, me: me))'")
    for t in c.meta.tiles where c.testVisibleIds.contains(t.id) || t.mirror != nil || !t.str("sizeBy").isEmpty {     // a made-up tile (addtile) is not placed, but its words are checkable
      out.append("m14 drive tile \(t.id) sizeBy=\(t.str("sizeBy").isEmpty ? "-" : t.str("sizeBy")) mirror=\(t.mirror.map { "\($0.cols)x\($0.rows)" } ?? "-") pty=\(t.dict("ptySize").isEmpty ? "-" : JSON.text(t.dict("ptySize"))) draws=\(c.panes[t.id].map { "\($0.cols)x\($0.rows)" } ?? "-") words='\(Driver.tileWords(t, c.meta))'")
    }
    for (id, s) in Driver.said.sorted(by: { $0.key < $1.key }) { out.append("m14 drive said \(id) \(s)") }
    return out
  }
  static func noteText(_ i: Info) -> String {
    i.shells == 0 ? "" : "\(i.shells) terminal\(i.shells == 1 ? "" : "s") restart\(i.shells == 1 ? "s" : "") empty"
  }
}

// ==================================================================================================== the strip's view
/// The strip: drawn in one view (a box, a title, the blocker rows, a note and buttons), like sidebar.cpp restartStrip: measure,
/// then paint; the clicks are rectangles from the same measurement.
final class RestartStripView: NSView, TestZoneProviding, NSViewToolTipOwner {
  weak var controller: DeckWindowController?
  var onTick: (() -> Void)?
  private var info = RestartStrip.Info()
  private var confirmUntil = Date.distantPast
  private var hot: String?                                      // "row:<id>" | the button's act under the pointer
  private var timer: Timer?
  private var lastWidth: CGFloat = 0

  override var isFlipped: Bool { true }
  override init(frame: NSRect) {
    super.init(frame: frame)
    isHidden = true
    // the clock and the countdown tick without a meta (sidebar clock; the strip's "Now" confirm times out by itself)
    let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(t, forMode: .common); timer = t
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  deinit { timer?.invalidate() }

  private func tick() { onTick?(); if info.strip, Date() >= confirmUntil, confirmUntil != .distantPast { clearConfirm() } }

  func set(_ i: RestartStrip.Info) {
    let changed = i.strip != info.strip || i.title != info.title || i.whereLine != info.whereLine || i.selfLine != info.selfLine || i.blockers.map({ $0.id + $0.title + $0.reason }) != info.blockers.map({ $0.id + $0.title + $0.reason }) || i.shells != info.shells || i.armed != info.armed
    info = i
    // nothing to confirm any more: armed and nobody left to stop. NOT when it is merely not armed yet: the palette's "Restart deck now..."
    // arms the restart and asks at once, and the meta that still says armed=false (before the deck's reply) must not wipe the question
    // (app.cpp keeps its own `nowConfirmUntil` flag apart from the meta, and only the clock or Cancel clears it)
    if i.armed && i.blockers.isEmpty { confirmUntil = .distantPast }
    isHidden = !i.strip
    if changed { invalidateIntrinsicContentSize(); needsDisplay = true }
  }
  func confirming(_ i: RestartStrip.Info) -> Bool { i.armed && !i.blockers.isEmpty && Date() < confirmUntil }
  /// "Now" past a blocker takes a second click within `seconds`: the button reads "Stop n and restart" meanwhile
  func confirm(seconds: TimeInterval) {
    confirmUntil = Date().addingTimeInterval(seconds); invalidateIntrinsicContentSize(); needsDisplay = true
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.1) { [weak self] in self?.invalidateIntrinsicContentSize(); self?.needsDisplay = true }
  }
  func clearConfirm() { confirmUntil = .distantPast; invalidateIntrinsicContentSize(); needsDisplay = true }

  // ------------------------------------------------------------------ geometry (sidebar.cpp restartStrip, measured)
  private static let titleFont = NSFont.systemFont(ofSize: 12, weight: .semibold), rowFont = NSFont.systemFont(ofSize: 12)
  private static let btnFont = NSFont.systemFont(ofSize: 11), noteFont = NSFont.systemFont(ofSize: 11.5)
  private static let lh: CGFloat = 15                            // LN(12): the 12 px line
  struct Row { let id: String; let rect: CGRect; let title: String; let tRect: CGRect; let why: String; let wRect: CGRect }
  struct Button { let act, label: String; let rect: CGRect; let danger: Bool }
  struct Lay { var height: CGFloat; var title = "", titleRect = CGRect.zero; var rows: [Row] = []; var note = "", noteRect = CGRect.zero; var buttons: [Button] = []
    var whereText = "", whereRect = CGRect.zero, selfText = "", selfRect = CGRect.zero }   // a remote desk: whose restart it is, and how the desk itself is restarted

  private static func width(_ s: String, _ f: NSFont) -> CGFloat { ceil(NSAttributedString(string: s, attributes: [.font: f]).size().width) }
  private static func height(_ s: String, _ f: NSFont, _ w: CGFloat) -> CGFloat {
    s.isEmpty ? 0 : ceil(NSAttributedString(string: s, attributes: [.font: f]).boundingRect(with: CGSize(width: max(1, w), height: 10000), options: [.usesLineFragmentOrigin]).height)
  }

  func layoutNow() -> Lay { lay(width: bounds.width > 0 ? bounds.width : (lastWidth > 0 ? lastWidth : 300)) }
  private func lay(width w: CGFloat) -> Lay {
    let i = info, cx: CGFloat = 1 + 6, cw = max(10, w - 2 - 12)
    var L = Lay(height: 0)
    var yy: CGFloat = 1 + 5
    if !i.whereLine.isEmpty {                                    // a remote desk: whose restart this is, before anything else
      let wh = max(Self.lh, Self.height(i.whereLine, Self.rowFont, cw))
      L.whereText = i.whereLine; L.whereRect = CGRect(x: cx, y: yy, width: cw, height: wh); yy += wh + 2
    }
    L.title = i.title
    let th = max(Self.lh, Self.height(i.title, Self.titleFont, cw))
    L.titleRect = CGRect(x: cx, y: yy, width: cw, height: th); yy += th
    if !i.blockers.isEmpty {
      yy += 3
      for (k, b) in i.blockers.enumerated() {
        // .rs-row: title (flex 1 1 auto) · reason (flex 0 1 auto, right-aligned); both wrap when the row is narrow
        let inner = cw - 4
        var tW = Self.width(b.title, Self.rowFont), rW = Self.width(b.reason, Self.rowFont)
        let over = tW + rW + 8 - inner
        if over > 0 && tW + rW > 0 { let k2 = over / (tW + rW); tW -= tW * k2; rW -= rW * k2 }
        let titleW = max(1, inner - 8 - rW)
        let h1 = Self.height(b.title, Self.rowFont, titleW), h2 = Self.height(b.reason, Self.rowFont, max(1, rW))
        let rh = max(Self.lh, h1, h2) + 2
        L.rows.append(Row(id: b.id, rect: CGRect(x: cx, y: yy, width: cw, height: rh), title: b.title, tRect: CGRect(x: cx + 2, y: yy + 1, width: titleW, height: rh - 2),
                          why: b.reason, wRect: CGRect(x: cx + 2 + titleW + 8, y: yy + 1, width: max(1, rW), height: rh - 2)))
        yy += rh; if k + 1 < i.blockers.count { yy += 1 }
      }
    }
    yy += 3
    // .rs-actions: flex-wrap, justify flex-end, gap 4px 5px; the note is `flex: 1 1 110px`
    let note = RestartStrip.noteText(i)
    var specs: [(act: String, label: String, danger: Bool)] = []
    let conf = confirming(i)
    if !i.armed { specs += [("arm", "Restart when quiet", false), ("later", "Later", false)] }
    else {
      if !i.blockers.isEmpty { specs.append(("pause", "Pause these\u{2026}", false)) }
      // a remote desk names the computer; a name too long for the strip reads "there" (sidebar.cpp restartStopLabel)
      let n = i.blockers.count
      var stop = "Stop \(n) and restart"
      if i.remote {
        stop = i.pc.isEmpty ? "Stop \(n) there and restart" : "Stop \(n) on \(i.pc) and restart"
        if Self.width(stop, Self.btnFont) + 16 > cw { stop = "Stop \(n) there and restart" }
      }
      specs.append(("now", conf ? stop : "Now", conf)); specs.append(("cancel", "Cancel", false))
    }
    let bw = specs.map { Self.width($0.label, Self.btnFont) + 14 + 2 }
    var lines: [[Int]] = [[]]; var used: CGFloat = 110; var noteLine = true
    for k in specs.indices {
      if used + 5 + bw[k] > cw + 0.01 && !(lines[lines.count - 1].isEmpty && !noteLine) { lines.append([]); used = -5; noteLine = false }
      lines[lines.count - 1].append(k); used += 5 + bw[k]
    }
    for (li, ln) in lines.enumerated() {
      let first = li == 0
      let rowW = ln.reduce(0) { $0 + bw[$1] + 5 }
      let noteW = first ? max(0, cw - rowW) : 0
      var lineH: CGFloat = ln.isEmpty ? 0 : 18
      if first && !note.isEmpty { lineH = max(lineH, Self.height(note, Self.noteFont, max(1, noteW))) }
      if first && note.isEmpty && ln.isEmpty { continue }           // an empty note alone takes no height
      if first && !note.isEmpty { let nh = Self.height(note, Self.noteFont, max(1, noteW)); L.note = note; L.noteRect = CGRect(x: cx, y: yy + (lineH - nh) / 2, width: max(1, noteW), height: nh) }
      var bx = cx + cw - ln.reduce(0) { $0 + bw[$1] } - 5 * CGFloat(max(0, ln.count - 1))
      for k in ln {
        L.buttons.append(Button(act: specs[k].act, label: specs[k].label, rect: CGRect(x: bx, y: yy + (lineH - 18) / 2, width: bw[k], height: 18), danger: specs[k].danger))
        bx += bw[k] + 5
      }
      yy += lineH; if li + 1 < lines.count { yy += 4 }
    }
    if !i.selfLine.isEmpty {                                     // a remote desk: how the desk itself is restarted
      yy += 4
      let sh = Self.height(i.selfLine, Self.noteFont, cw)
      L.selfText = i.selfLine; L.selfRect = CGRect(x: cx, y: yy, width: cw, height: sh); yy += sh
    }
    yy += 5 + 1
    L.height = yy
    return L
  }

  override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: info.strip ? lay(width: bounds.width > 0 ? bounds.width : 300).height : 0) }
  override func setFrameSize(_ s: NSSize) {
    super.setFrameSize(s)
    if abs(s.width - lastWidth) > 0.5 { lastWidth = s.width; invalidateIntrinsicContentSize() }
    removeAllToolTips(); addToolTip(bounds, owner: self, userData: nil)
  }

  // ------------------------------------------------------------------ drawing
  override func draw(_ dirty: NSRect) {
    guard info.strip else { return }
    let i = info, L = layoutNow()
    let box = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height).insetBy(dx: 0.5, dy: 0.5)
    (i.offer ? Theme.rgb(0x0d1a10) : Theme.rgb(0x1a1608)).setFill(); box.fill()
    (i.offer ? Theme.rgb(0x1f6b33) : Theme.rgb(0x6b5518)).setStroke(); NSBezierPath(rect: box).stroke()
    let tc = i.offer ? Theme.green : i.settling ? Theme.fg : Theme.rgb(0xfbbf24)
    if !L.whereText.isEmpty { NSAttributedString(string: L.whereText, attributes: [.font: Self.rowFont, .foregroundColor: Theme.fg]).draw(with: L.whereRect, options: [.usesLineFragmentOrigin]) }
    if !L.selfText.isEmpty { NSAttributedString(string: L.selfText, attributes: [.font: Self.noteFont, .foregroundColor: Theme.rgb(0x8c8c8c)]).draw(with: L.selfRect, options: [.usesLineFragmentOrigin]) }
    NSAttributedString(string: L.title, attributes: [.font: Self.titleFont, .foregroundColor: tc]).draw(with: L.titleRect, options: [.usesLineFragmentOrigin])
    for r in L.rows {
      if hot == "row:" + r.id { Theme.rgb(0x2a2410).setFill(); r.rect.fill() }
      NSAttributedString(string: r.title, attributes: [.font: Self.rowFont, .foregroundColor: Theme.fg]).draw(with: r.tRect, options: [.usesLineFragmentOrigin])
      let p = NSMutableParagraphStyle(); p.alignment = .right
      NSAttributedString(string: r.why, attributes: [.font: Self.rowFont, .foregroundColor: Theme.fgDim, .paragraphStyle: p]).draw(with: r.wRect, options: [.usesLineFragmentOrigin])
    }
    if !L.note.isEmpty { NSAttributedString(string: L.note, attributes: [.font: Self.noteFont, .foregroundColor: Theme.rgb(0x8c8c8c)]).draw(with: L.noteRect, options: [.usesLineFragmentOrigin]) }
    for b in L.buttons {
      (hot == b.act ? Theme.rgb(0x333333) : Theme.btn).setFill(); b.rect.fill()
      (b.danger ? Theme.danger : Theme.btnBorder).setStroke(); NSBezierPath(rect: b.rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
      let p = NSMutableParagraphStyle(); p.alignment = .center
      let h = ceil(Self.btnFont.pointSize * 1.25)
      NSAttributedString(string: b.label, attributes: [.font: Self.btnFont, .foregroundColor: b.danger ? Theme.rgb(0xf2b3b3) : Theme.fg, .paragraphStyle: p])
        .draw(with: CGRect(x: b.rect.minX, y: b.rect.minY + (b.rect.height - h) / 2, width: b.rect.width, height: h), options: [.usesLineFragmentOrigin])
    }
  }

  // ------------------------------------------------------------------ the pointer
  private enum Hit { case row(String), button(String) }
  private func hit(at p: CGPoint) -> Hit? {
    let L = layoutNow()
    if let b = L.buttons.first(where: { $0.rect.contains(p) }) { return .button(b.act) }
    if let r = L.rows.first(where: { $0.rect.contains(p) }) { return .row(r.id) }
    return nil
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for t in trackingAreas { removeTrackingArea(t) }
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
  }
  override func mouseMoved(with e: NSEvent) {
    let h = hit(at: convert(e.locationInWindow, from: nil)).map { h -> String in switch h { case .row(let id): return "row:" + id; case .button(let a): return a } }
    if h != hot { hot = h; needsDisplay = true }
  }
  override func mouseExited(with e: NSEvent) { if hot != nil { hot = nil; needsDisplay = true } }
  override func mouseDown(with e: NSEvent) {
    guard let h = hit(at: convert(e.locationInWindow, from: nil)) else { return }
    switch h { case .row(let id): act("row", id); case .button(let a): act(a, "") }
  }
  func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
    switch hit(at: point) {
    case .row?: return "Show this session"
    case .button("pause")?: return "Open \u{201C}Send to several sessions\u{201D} on Pause until restart, with these sessions ticked"
    default: return ""
    }
  }

  /// the strip's clicks (app.cpp 5415-5436; 82-restart.js)
  func act(_ what: String, _ arg: String) {
    guard let c = controller else { return }
    let i = info
    switch what {
    case "row": if c.meta.tile(arg) != nil { c.activate(arg) }
    case "arm": RestartStrip.arm(c, i)
    case "cancel": RestartStrip.cancel(c)
    case "pause": SendMany.pauseBlockers(c)                      // the panel on Pause until restart, these sessions ticked; Send is the user's
    case "later": RestartStrip.send(c, "updateLater", [])
    case "now":
      // "Now" past a blocker takes a second click within four seconds: the button reads "Stop n and restart"
      let n = i.armed ? i.blockers.count : 0
      if n > 0 && Date() >= confirmUntil { confirm(seconds: 4); return }
      clearConfirm()
      RestartStrip.send(c, "restartNow", [])
    default: break
    }
  }

  // ------------------------------------------------------------------ the driver's zones (Windows kinds: `restart` row / arm / later / pause / now / cancel)
  func testZones() -> [TestZone] {
    guard info.strip, !isHidden else { return [] }
    superview?.layoutSubtreeIfNeeded()
    let L = layoutNow()
    var out = [TestZone("restart-strip", "", label: info.title, frame: testFrame(bounds))]
    for r in L.rows { out.append(TestZone("restart", "row", label: "Show this session", arg: r.id, frame: testFrame(r.rect), activate: { [weak self] in self?.act("row", r.id) })) }
    for b in L.buttons {
      out.append(TestZone("restart", b.act, label: b.label, frame: testFrame(b.rect), activate: { [weak self] in self?.act(b.act, "") }))
    }
    return out
  }
}

extension RestartStrip {
  /// SidebarView.testZones' one line: the strip's zones
  static func zones(_ sb: SidebarView) -> [TestZone] { sb.subviews.compactMap { $0 as? RestartStripView }.flatMap { $0.testZones() } }
}
