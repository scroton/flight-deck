// mac/Sources/ClaudeDeck/PullPanels.swift — package M12: Elsewhere and Past. Two lists in ONE panel over the sidebar, growing up
// from the tool row: "Elsewhere" = Claude sessions running in another window / deck (`externalSessions`, picked: `adoptSession`),
// "Past" = every session on disk that is not open (`pastSessions`, a filter box, 60 rows, picked: `newTile` resuming it). A picked
// row asks IN PLACE (the row stays as the title, the question and two buttons under it, one white 1px bound round both).
// The sidebar's two buttons wear their counts: "Elsewhere [n]" (asked every 10 s), "Past [n]" (every 60 s; it reads the disk).
// UNBUILT, UNTESTED on a Mac (written on Windows; the CI's `swift build` compiles it).
// JS mirrored: renderer/js/45-elsewhere.js, 47-past.js. Windows counterpart: windows/src/app.cpp openElsewhere / openPast /
// renderPastList / pullAsk / pullYes / refreshBadges (2873-2956), overlays.hpp drawPullMenu (78), ui.hpp PullRow / PullMenu.
// Test driver: steps `m12fake` `m12pick` `m12yes` `m12no` `m12filter` `m12badges`, dump `m12`; zones pull-row / pull-yes / pull-no /
// edit past-filter / panel elsewhere|past. The test deck lists nothing real: `m12fake` puts a list where the deck's answer would be.
// 2026-12-17 (release 41): each row looks as its agent's tile does in the sidebar (the user: "can they get the same colors as the tiles in
// the left panel"; windows/src/overlays.hpp drawPullMenu): background = the tile colour, label = the label colour, hover = the
// selected colour with the selected border at 45 %, 2 px between rows in both lists; a busy label stays green. The colours are
// AgentTone's (AgentTiles.swift). `dump m12` adds an `m12 tone` line per row. UNBUILT on a Mac.
import AppKit

enum PullPanels {
  /// 10-format.js / 45-elsewhere.js: the clocks of the two counts
  static let elsewhereEvery: TimeInterval = 10, pastEvery: TimeInterval = 60
  static let maxPast = 60                                       // 47-past.js: `slice(0, 60)`

  // ---------------------------------------------------------------------------------------------- the deck's two calls
  /// Driver only: a list standing in for the deck's answer, by call name (`externalSessions` / `pastSessions`). Never set in a normal run.
  static var fake: [String: [Any]] = [:]

  /// ask the deck (or, in a test with a fake list, answer from it — the call is still logged, as if it had been sent)
  static func fetch(_ fn: String, _ conn: DeckConnection, done: @escaping (Result<[Any], DeckError>) -> Void) {
    if TestHooks.active, let f = fake[fn] { TestHooks.note("call \(fn) []"); done(.success(f)); return }
    conn.call(fn, []) { r in
      switch r {
      case .success(let v): done(.success(v as? [Any] ?? []))
      case .failure(let e): done(.failure(e))
      }
    }
  }

  static func nowMs() -> Double { Date().timeIntervalSince1970 * 1000 }

  // ---------------------------------------------------------------------------------------------- one row of either list
  struct Item {
    let label: String, title: String, status: String
    let busy: Bool, cloud: Bool
    var kind = ""                                               // the row's agent ("" / claude, agy, codex, grok): its colours (AgentTone)
  }
  /// 45-elsewhere.js openPullMenu: the account's short name, the title (else the name, else the id's first 8), the status
  /// ("busy" / "waiting" / how long ago it changed)
  static func elsewhereItem(_ s: JSONObject, now: Double) -> Item {
    let st = s.str("status"), sid = s.str("sessionId")
    let title = !s.str("title").isEmpty ? s.str("title") : !s.str("name").isEmpty ? s.str("name") : String(sid.prefix(8))
    let at = s.num("statusUpdatedAt") ?? now
    return Item(label: s.str("label"), title: title, status: st == "busy" ? "busy" : (st == "waiting" ? "waiting" : Format.age(ms: now - at)),
                busy: st == "busy", cloud: s.bool("cloud"), kind: s.str("kind"))
  }
  /// 47-past.js pastRow: the account, the title (else the id's first 8), how long since the file changed
  static func pastItem(_ s: JSONObject, now: Double) -> Item {
    let title = !s.str("title").isEmpty ? s.str("title") : String(s.str("sessionId").prefix(8))
    return Item(label: s.str("label"), title: title, status: Format.age(ms: now - (s.num("mtime") ?? now)), busy: false, cloud: false, kind: s.str("kind"))
  }
  /// 47-past.js renderPastList: every word of the filter must be in "label title account"; at most 60 rows. Indexes into `list`.
  static func pastShown(_ list: [JSONObject], filter: String) -> [Int] {
    let words = filter.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
    var out: [Int] = []
    for (i, s) in list.enumerated() where out.count < maxPast {
      let kind = s.str("kind") == "agy" ? "gemini" : s.str("kind") == "codex" ? "codex" : s.str("kind") == "grok" ? "grok" : "claude"
      let hay = "\(s.str("label")) \(s.str("title")) \(s.str("account")) \(kind)".lowercased()
      if words.allSatisfy({ hay.contains($0) }) { out.append(i) }
    }
    return out
  }
  /// the row's colours (overlays.hpp drawPullMenu): its fill at rest / hovered / asking, the hover's border (the selected border at
  /// 45 %), the label's colour (green while busy)
  static func rowColours(_ it: Item, hover: Bool, asking: Bool) -> (fill: NSColor, border: NSColor?, label: NSColor) {
    let k = AgentTone.of(it.kind)
    let lit = hover && !asking
    return (Theme.rgb(lit ? k.sel : k.rest), lit ? Theme.rgb(k.selBorder, alpha: 0.45) : nil, it.busy ? Theme.green : Theme.rgb(k.label))
  }
  /// pullAsk: the question and the yes button of a picked row
  static func question(past: Bool, _ s: JSONObject, item: Item) -> (text: String, yes: String) {
    if past { return ("Open this \(s.str("label")) session here?", "Open here") }
    if item.cloud { return ("Open this cloud session here? It keeps running in the cloud.", "Open it here") }
    return ((item.busy ? "It is busy: the turn in progress will be lost. " : "") + "Close the copy in the other window and open it here?", "Bring it here")
  }

  // ---------------------------------------------------------------------------------------------- the counts on the buttons
  /// one per sidebar (attached from SidebarView.init); counts -1 = not asked yet
  final class Badges {
    weak var sidebar: SidebarView?
    var elsewhere = -1, past = -1
    var elsewhereAt = Date.distantPast, pastAt = Date.distantPast
    var elsewhereOff = false, pastOff = false              // a deck that refuses the listing is not asked again every ten seconds
    var timer: Timer?
    init(_ s: SidebarView) {
      sidebar = s
      // a 1 s tick checks the two clocks (the buttons are on screen all the time; a tick costs nothing)
      timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
        guard let self = self, self.sidebar != nil else { t.invalidate(); return }
        self.tick()
      }
    }
    deinit { timer?.invalidate() }
    var controller: DeckWindowController? { sidebar?.delegate as? DeckWindowController }     // VERIFY: SidebarView.delegate is the window controller (SidebarDelegate)

    func tick(force: Bool = false) {
      guard let c = controller else { return }
      // a test's deck is not asked by itself (the disk would decide the count): only a fake list is counted
      if TestHooks.active && PullPanels.fake.isEmpty { return }
      if !TestHooks.active && c.meta.now <= 0 { return }                                    // VERIFY: DeckMeta.now is 0 until the first meta
      let now = Date()
      if !elsewhereOff, force || now.timeIntervalSince(elsewhereAt) >= PullPanels.elsewhereEvery {
        elsewhereAt = now
        PullPanels.fetch("externalSessions", c.conn) { [weak self] r in
          switch r {
          case .success(let l): self?.elsewhere = l.count; self?.paint()
          case .failure(let e): if e.message != "not connected" { self?.elsewhereOff = true }   // a refusal is not said out loud; the button says why when pressed
          }
        }
      }
      if !pastOff, force || now.timeIntervalSince(pastAt) >= PullPanels.pastEvery {
        pastAt = now
        PullPanels.fetch("pastSessions", c.conn) { [weak self] r in
          switch r {
          case .success(let l): self?.past = l.count; self?.paint()
          case .failure(let e): if e.message != "not connected" { self?.pastOff = true }
          }
        }
      }
    }
    /// the panel just listed one: its count is the news (st.elsewhereCount = list.size in openElsewhere / openPast)
    func told(elsewhere n: Int?, past m: Int?) { if let n = n { elsewhere = n }; if let m = m { past = m }; paint() }

    static func text(_ name: String, _ n: Int) -> String { n > 0 ? "\(name) [\(n)]" : name }
    var elsewhereText: String { Badges.text("Elsewhere", elsewhere) }
    var pastText: String { Badges.text("Past", past) }
    /// 45-elsewhere.js refreshPullBadge: the button is dimmed when nothing is out there
    func paint() {
      guard let sb = sidebar else { return }
      for (id, text, n) in [("elsewhere", elsewhereText, elsewhere), ("past", pastText, past)] {
        guard let b = Badges.button(id, in: sb) else { continue }
        b.attributedTitle = NSAttributedString(string: " \(text) ", attributes: [.font: Theme.menuFont, .foregroundColor: n == 0 ? Theme.fgDim : Theme.fg])
      }
    }
    static func button(_ id: String, in v: NSView) -> NSButton? {
      for s in v.subviews {
        if let b = s as? NSButton, b.identifier?.rawValue == id { return b }
        if let f = button(id, in: s) { return f }
      }
      return nil
    }
  }
  private static var badges: [ObjectIdentifier: Badges] = [:]
  /// the one call SidebarView.init makes: this sidebar's buttons start counting
  static func attach(_ sidebar: SidebarView) { badges[ObjectIdentifier(sidebar)] = Badges(sidebar) }
  static func badges(for c: DeckWindowController) -> Badges? { badges[ObjectIdentifier(c.sidebar)] }

  // ---------------------------------------------------------------------------------------------- registration
  static func register() {
    DeckPanels.register(.elsewhere) { PullPanel(context: $0, past: false) }
    DeckPanels.register(.past) { PullPanel(context: $0, past: true) }
    TestSteps.step { cmd, rest, args, win in
      switch cmd {
      case "m12fake":                                   // m12fake externalSessions|pastSessions <json array>: stands in for the deck's answer
        guard args.count >= 2, let arr = JSON.parse(args[1...].joined(separator: " ").replacingOccurrences(of: "'", with: "\"")) as? [Any] else { return false }
        fake[args[0]] = arr; badges(for: win)?.tick(force: true); return true
      case "m12badges":                                 // m12badges: ask both counts now
        badges(for: win)?.tick(force: true); return true
      case "m12pick":                                   // m12pick <row index>: a click on that row
        guard let p = win.panel as? PullPanel, let i = args.first.flatMap({ Int($0) }) else { return false }
        return p.testPick(i)
      case "m12yes", "m12no":                           // the confirm's two buttons
        guard let p = win.panel as? PullPanel else { return false }
        return cmd == "m12yes" ? p.testYes() : p.testNo()
      case "m12filter":                                 // m12filter <text>: type into Past's filter box
        guard let p = win.panel as? PullPanel, p.isPast else { return false }
        p.testFilter(rest); return true
      default: return nil
      }
    }
    TestSteps.dump { what, win in
      guard what == "m12" else { return nil }
      var out: [String] = []
      if let b = badges(for: win) { out.append("m12 badge elsewhere=\(b.elsewhereText) past=\(b.pastText)") }
      out += (win.panel as? PullPanel)?.testDump() ?? ["m12 panel=closed"]
      return out
    }
  }
}

// ---------------------------------------------------------------------------------------------- small views
/// a button that runs a closure (an NSButton tracks the mouse in a loop: the driver runs the closure itself)
private final class PullButton: NSButton {
  var onClick: (() -> Void)?
  init(_ title: String, danger: Bool, _ onClick: @escaping () -> Void) {
    super.init(frame: .zero)
    self.onClick = onClick; isBordered = false; wantsLayer = true
    layer?.backgroundColor = (danger ? Theme.danger : Theme.btn).cgColor; layer?.borderColor = Theme.btnBorder.cgColor; layer?.borderWidth = 1
    attributedTitle = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: Theme.fg])
    target = self; action = #selector(fire)
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  @objc private func fire() { onClick?() }
  func fit() -> CGFloat { let w = (attributedTitle.string as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)]).width + 14; return ceil(w) }
}

/// one row (.pull-row): the account (600, green when busy) · the title (wraps) · the status (10.5, faint); asking = the question and
/// the buttons under it inside one white bound (confirmRow)
private final class PullRowView: NSView {
  override var isFlipped: Bool { true }
  let item: PullPanels.Item
  var asking: (text: String, yes: String)?
  var onClick: (() -> Void)?, onYes: (() -> Void)?, onNo: (() -> Void)?
  private(set) var yes: PullButton?, no: PullButton?
  private var hover = false
  static let rf = NSFont.systemFont(ofSize: 12), af = NSFont.systemFont(ofSize: 12, weight: .semibold), sf = NSFont.systemFont(ofSize: 10.5), qf = NSFont.systemFont(ofSize: 11.5)

  init(_ item: PullPanels.Item, asking: (text: String, yes: String)?) {
    self.item = item; self.asking = asking
    super.init(frame: .zero)
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeAlways], owner: self, userInfo: nil))
    if let a = asking {
      let y = PullButton(a.yes, danger: true) { [weak self] in self?.onYes?() }, n = PullButton("Cancel", danger: false) { [weak self] in self?.onNo?() }
      yes = y; no = n; addSubview(y); addSubview(n)
    }
  }
  required init?(coder: NSCoder) { fatalError("not used") }

  static func textH(_ s: String, _ f: NSFont, _ w: CGFloat) -> CGFloat {
    ceil((s as NSString).boundingRect(with: CGSize(width: max(1, w), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: f]).height)
  }
  static func textW(_ s: String, _ f: NSFont) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: f]).width) }
  private var lh: CGFloat { ceil(PullRowView.rf.ascender - PullRowView.rf.descender + PullRowView.rf.leading) }
  private var abbrW: CGFloat { PullRowView.textW(item.label, PullRowView.af) + (item.cloud ? 3 + 12 : 0) }
  private func titleW(_ w: CGFloat) -> CGFloat { max(20, w - 12 - abbrW - 6 - 6 - PullRowView.textW(item.status, PullRowView.sf)) }
  /// the row's own height at this width (without the question)
  func rowHeight(_ w: CGFloat) -> CGFloat { max(lh, PullRowView.textH(item.title, PullRowView.rf, titleW(w))) + 8 }
  private func questionH(_ w: CGFloat) -> CGFloat { asking.map { PullRowView.textH($0.text, PullRowView.qf, w - 12 - 2) } ?? 0 }
  /// 1 + row + 4 + question + 4 + 17 + 4 + 1 when asking (overlays.hpp drawPullMenu)
  func height(_ w: CGFloat) -> CGFloat {
    asking == nil ? rowHeight(w) : 1 + rowHeight(w - 2) + 4 + questionH(w) + 4 + 17 + 4 + 1
  }

  override func layout() {
    super.layout()
    guard asking != nil, let y = yes, let n = no else { return }
    let w = bounds.width, qy = 1 + rowHeight(w - 2) + 4 + questionH(w) + 4
    let yw = y.fit(), nw = n.fit()
    y.frame = CGRect(x: 1 + 6, y: qy, width: yw, height: 17); n.frame = CGRect(x: 1 + 6 + yw + 4, y: qy, width: nw, height: 17)
  }
  override func draw(_ dirtyRect: NSRect) {
    let w = bounds.width, ask = asking != nil
    let inset: CGFloat = ask ? 1 : 0, rw = w - 2 * inset, rh = rowHeight(rw)
    let row = CGRect(x: inset, y: inset, width: rw, height: rh)
    let tone = PullPanels.rowColours(item, hover: hover, asking: ask)           // its agent's tile colours (AgentTone)
    tone.fill.setFill(); row.fill()
    if let b = tone.border { b.setStroke(); NSBezierPath(rect: row.insetBy(dx: 0.5, dy: 0.5)).stroke() }
    let rf = PullRowView.rf, mid = row.minY + (rh - lh) / 2
    var x = row.minX + 6
    let abbrColor = tone.label
    (item.label as NSString).draw(at: CGPoint(x: x, y: mid), withAttributes: [.font: PullRowView.af, .foregroundColor: abbrColor])
    if item.cloud {                                           // cloud-mark: the glyph, as the Windows shell draws a path
      ("\u{2601}\u{FE0E}" as NSString).draw(at: CGPoint(x: x + PullRowView.textW(item.label, PullRowView.af) + 3, y: mid), withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: item.busy ? Theme.green : Theme.cloud])
    }
    x += abbrW + 6
    (item.title as NSString).draw(with: CGRect(x: x, y: row.minY + 4, width: titleW(rw), height: rh), options: [.usesLineFragmentOrigin], attributes: [.font: rf, .foregroundColor: Theme.fg])
    let sw = PullRowView.textW(item.status, PullRowView.sf)
    (item.status as NSString).draw(at: CGPoint(x: row.maxX - 6 - sw, y: mid + 1), withAttributes: [.font: PullRowView.sf, .foregroundColor: Theme.fgFaint])
    if let a = asking {
      let qy = row.maxY + 4
      (a.text as NSString).draw(with: CGRect(x: 1 + 6, y: qy, width: w - 12 - 2, height: questionH(w)), options: [.usesLineFragmentOrigin], attributes: [.font: PullRowView.qf, .foregroundColor: Theme.fgDim])
      NSColor.white.setStroke(); let p = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)); p.lineWidth = 1; p.stroke()
    }
  }
  override func mouseEntered(with event: NSEvent) { hover = true; needsDisplay = true }
  override func mouseExited(with event: NSEvent) { hover = false; needsDisplay = true }
  override func mouseDown(with event: NSEvent) { if asking == nil { onClick?() } }
}

/// the panel's own box and scrolling content: both flipped (y down) like the Windows menu
private final class PullBox: NSView { override var isFlipped: Bool { true } }

// ---------------------------------------------------------------------------------------------- the panel
final class PullPanel: NSObject, DeckPanel, NSTextFieldDelegate {
  let isPast: Bool
  let view: NSView = PullBox()
  private let ctx: DeckPanelContext
  private let head = NSView(), field = NSTextField(), noteLabel = NSTextField(labelWithString: "")
  private let scroll = NSScrollView(), doc = PullBox()
  private var list: [JSONObject] = [], shown: [Int] = [], items: [PullPanels.Item] = []
  private var confirm = -1, empty = "loading\u{2026}", note = "loading\u{2026}"
  private var rowViews: [PullRowView] = []
  private var monitor: Any?
  private var loaded = false

  init(context: DeckPanelContext, past: Bool) {
    ctx = context; isPast = past
    super.init()
    view.wantsLayer = true
    view.layer?.backgroundColor = Theme.menuBg.cgColor; view.layer?.borderColor = Theme.menuBorder.cgColor; view.layer?.borderWidth = 1
    view.layer?.cornerRadius = 6
    view.shadow = { let s = NSShadow(); s.shadowColor = NSColor.black.withAlphaComponent(0.66); s.shadowBlurRadius = 24; s.shadowOffset = NSSize(width: 0, height: -8); return s }()
    scroll.documentView = doc; scroll.drawsBackground = false; scroll.hasVerticalScroller = false; scroll.scrollerStyle = .overlay   // "scrolling with no bar"
    view.addSubview(scroll)
    if past {
      field.placeholderString = "filter past sessions"; field.font = PullRowView.rf; field.isBordered = true; field.focusRingType = .none
      field.backgroundColor = NSColor(white: 0.059, alpha: 1); field.textColor = Theme.fg; field.drawsBackground = true; field.delegate = self   // #0f0f0f
      field.wantsLayer = true; field.layer?.borderColor = NSColor(white: 0.2, alpha: 1).cgColor; field.layer?.borderWidth = 1
      noteLabel.font = Theme.subFont; noteLabel.textColor = Theme.fgFaint
      head.addSubview(field); head.addSubview(noteLabel); view.addSubview(head)
    }
    load()
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in self?.outside(e); return e }
  }
  deinit { if let m = monitor { NSEvent.removeMonitor(m) } }

  // ------------------------------------------------------------------ data
  /// openElsewhere / openPast: ask the deck, then show. A refusal closes the panel and is said in the window.
  private func load() {
    let fn = isPast ? "pastSessions" : "externalSessions"
    PullPanels.fetch(fn, ctx.conn) { [weak self] r in
      guard let self = self, self.view.superview != nil || !self.loaded else { return }
      switch r {
      case .failure(let e):
        self.ctx.controller?.closePanel()
        self.ctx.controller?.report(.failure(e))
      case .success(let l):
        self.list = l.compactMap { $0 as? JSONObject }
        self.loaded = true
        if self.isPast { self.note = "\(self.list.count) on disk"; self.noteLabel.stringValue = self.note }
        self.refill()
        if let c = self.ctx.controller, let b = PullPanels.badges(for: c) { b.told(elsewhere: self.isPast ? nil : self.list.count, past: self.isPast ? self.list.count : nil) }
      }
    }
  }
  /// renderPastList / the elsewhere list: rows from `list`, nothing asking
  private func refill() {
    let now = PullPanels.nowMs()
    confirm = -1
    if isPast { shown = PullPanels.pastShown(list, filter: field.stringValue); items = shown.map { PullPanels.pastItem(list[$0], now: now) } }
    else { shown = Array(list.indices); items = list.map { PullPanels.elsewhereItem($0, now: now) } }
    empty = !items.isEmpty ? "" : isPast ? (list.isEmpty ? "No past sessions found." : "No match.") : "No sessions running outside this window."
    rebuild()
  }

  // ------------------------------------------------------------------ the rows and the frame
  private func rebuild() {
    rowViews.forEach { $0.removeFromSuperview() }; rowViews = []
    doc.subviews.forEach { $0.removeFromSuperview() }
    let w = innerWidth
    var y: CGFloat = 4                                         // (Past's head is the panel's own, above the scroll area)
    for (i, it) in items.enumerated() {
      var ask: (text: String, yes: String)?
      if i == confirm { let q = PullPanels.question(past: isPast, list[shown[i]], item: it); ask = (q.text, q.yes) }
      let rv = PullRowView(it, asking: ask)
      rv.onClick = { [weak self] in self?.ask(i) }
      rv.onYes = { [weak self] in self?.yes(i) }
      rv.onNo = { [weak self] in self?.cancel() }
      let h = rv.height(w)
      rv.frame = CGRect(x: 5, y: y, width: w, height: h)
      doc.addSubview(rv); rowViews.append(rv)
      y += h + 2                                               // 2 px between rows in both lists: each row is its agent's colour (overlays.hpp)
    }
    if items.isEmpty && !empty.isEmpty {
      let l = NSTextField(labelWithString: empty); l.font = Theme.subFont; l.textColor = Theme.fgFaint
      l.frame = CGRect(x: 5 + 6, y: y + 6, width: w - 12, height: 16); doc.addSubview(l); y += 12 + 16
    }
    docHeight = y + 4
    reframe()
  }
  private var docHeight: CGFloat = 8
  private var innerWidth: CGFloat { max(100, panelWidth - 2 - 10) }
  private var panelWidth: CGFloat = 332
  private let headH: CGFloat = 2 + 19 + 4 + 4

  /// css #pull-menu: over the sidebar, its bottom 8 px above the tool row, growing up to the top of the sidebar
  private var anchor: (x: CGFloat, w: CGFloat, bottomVisual: CGFloat, maxH: CGFloat)? {
    guard let c = ctx.controller, let content = c.window.contentView else { return nil }
    let sb = c.sidebar
    let sbr = content.convert(sb.bounds, from: sb)
    var top = content.isFlipped ? sbr.maxY - 70 : sbr.minY + 70            // fallback: the account + tool rows
    for s in sb.subviews where s is NSStackView { let r = content.convert(s.bounds, from: s); top = content.isFlipped ? min(top, r.minY) : max(top, r.maxY) }
    let bottomTopVisual = content.isFlipped ? top : content.bounds.height - top      // the group's top edge, measured from the window's top
    let sbTopVisual = content.isFlipped ? sbr.minY : content.bounds.height - sbr.maxY
    return (sbr.minX + 4, sbr.width - 8, bottomTopVisual - 8, max(120, bottomTopVisual - sbTopVisual - 8))
  }
  func preferredFrame(in b: CGRect) -> CGRect {
    if let a = anchor { panelWidth = a.w } else { panelWidth = 332 }
    let h = min(anchor?.maxH ?? 420, contentHeight + 2)
    return frame(h: h, in: b)
  }
  private var contentHeight: CGFloat { docHeight + (isPast ? headH : 0) }
  /// the frame for a panel `h` tall, its bottom at the anchor (the content view may or may not be flipped)
  private func frame(h: CGFloat, in b: CGRect) -> CGRect {
    guard let a = anchor else { return CGRect(x: 4, y: 60, width: panelWidth, height: h) }
    let flipped = ctx.controller?.window.contentView?.isFlipped ?? false
    let yVisualTop = a.bottomVisual - h
    return CGRect(x: a.x, y: flipped ? yVisualTop : b.height - a.bottomVisual, width: a.w, height: h)
  }
  private func reframe() {
    guard let sup = view.superview else { return }
    let f = frame(h: min(anchor?.maxH ?? 420, contentHeight + 2), in: sup.bounds)
    view.frame = f; panelWidth = f.width
    let hh = isPast ? headH : 0
    head.frame = CGRect(x: 1, y: 1, width: f.width - 2, height: hh)
    if isPast {
      let nw = ceil((note as NSString).size(withAttributes: [.font: Theme.subFont]).width) + 4
      field.frame = CGRect(x: 5 + 2, y: 4 + 2, width: max(20, head.frame.width - 10 - 4 - 6 - nw), height: 19)
      noteLabel.frame = CGRect(x: field.frame.maxX + 6, y: 4 + 2, width: nw, height: 19)
    }
    scroll.frame = CGRect(x: 1, y: 1 + hh, width: f.width - 2, height: max(0, f.height - 2 - hh))
    doc.frame = CGRect(x: 0, y: 0, width: scroll.frame.width, height: max(scroll.frame.height, docHeight))
    for rv in rowViews { rv.frame = CGRect(x: 5, y: rv.frame.minY, width: innerWidth, height: rv.height(innerWidth)); rv.needsLayout = true; rv.needsDisplay = true }
  }

  func opened(in window: NSWindow) {
    reframe()
    if isPast { window.makeFirstResponder(field) }
  }

  // ------------------------------------------------------------------ asking and answering
  /// pullAsk: the clicked row stays, the question and the buttons sit under it
  private func ask(_ i: Int) {
    guard i >= 0, i < items.count else { return }
    confirm = i; rebuild()
  }
  private func cancel() { confirm = -1; rebuild() }
  /// pullYes: close, then start the session here. Elsewhere sends `adoptSession(<the listed object>)` (BLOCKED in a test: it would take
  /// a real session away from another window), Past sends `newTile` resuming it under its account.
  private func yes(_ i: Int) {
    guard i >= 0, i < shown.count, let c = ctx.controller else { return }
    let s = list[shown[i]]
    c.closePanel()
    let done: (Result<Any?, DeckError>) -> Void = { [weak c] r in
      guard let c = c else { return }
      if case .failure = r { c.report(r); return }
      if case .success(let v) = r, let id = v as? String { PullPanel.adopt(id, in: c) }
    }
    if isPast {
      var spec: JSONObject = ["kind": s.str("kind").isEmpty ? "claude" : s.str("kind"), "account": s.str("account"), "sessionId": s.str("sessionId")]
      if !s.str("cwd").isEmpty { spec["cwd"] = s.str("cwd") }
      ctx.conn.call("newTile", [spec], done: done)
    } else {
      if TestHooks.active { TestHooks.note("BLOCKED adoptSession \(JSON.text([s]))"); return }
      ctx.conn.call("adoptSession", [s], done: done)
    }
  }
  /// adoptPendingNew: the new tile is in the NEXT meta — place it (the first empty region) and select it when it arrives
  static func adopt(_ id: String, in c: DeckWindowController, tries: Int = 12) {
    if c.meta.tile(id) != nil { WalkAndFocus.placeNew(c, id); c.window.makeFirstResponder(c.area); return }
    guard tries > 0 else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak c] in if let c = c { adopt(id, in: c, tries: tries - 1) } }
  }

  // ------------------------------------------------------------------ keys, the filter, a click outside
  func handleKey(_ event: NSEvent) -> Bool { false }          // Esc is the window's (BuiltinKeys.panel); the filter's keys arrive as its commands
  func controlTextDidChange(_ obj: Notification) { if loaded { refill() } }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    if selector == #selector(NSResponder.cancelOperation(_:)) { ctx.controller?.closePanel(); return true }     // 47-past.js: Esc in the box
    return false
  }
  /// a click anywhere else closes it (45-elsewhere.js: `.closest('#pull-menu, #pull-btn, #past-btn')`)
  private func outside(_ e: NSEvent) {
    guard view.superview != nil, let w = view.window, e.window === w else { if view.superview == nil, let m = monitor { NSEvent.removeMonitor(m); monitor = nil }; return }
    if TestHooks.active { return }                              // the driver's clicks are its own; a test closes the panel by Esc or a step
    let p = view.convert(e.locationInWindow, from: nil)
    if view.bounds.contains(p) { return }
    if let cv = w.contentView, let hit = cv.hitTest(cv.superview?.convert(e.locationInWindow, from: nil) ?? e.locationInWindow),
       let b = hit as? NSButton, ["elsewhere", "past"].contains(b.identifier?.rawValue ?? "") { return }     // the two buttons act for themselves
    ctx.controller?.closePanel()
  }

  // ------------------------------------------------------------------ the test driver
  func testPick(_ i: Int) -> Bool { guard i >= 0, i < items.count, confirm != i else { return false }; ask(i); return true }
  func testYes() -> Bool { guard confirm >= 0 else { return false }; yes(confirm); return true }
  func testNo() -> Bool { guard confirm >= 0 else { return false }; cancel(); return true }
  func testFilter(_ s: String) { field.stringValue = s; if loaded { refill() } }
  func testDump() -> [String] {
    var out = ["m12 panel=\(isPast ? "past" : "elsewhere") rows=\(items.count) total=\(list.count) confirm=\(confirm) note=\(isPast ? note : "") empty=\(empty)"]
    for (i, it) in items.enumerated() { out.append("m12 row \(i) \(it.label) | \(it.title) | \(it.status)\(it.busy ? " busy" : "")\(it.cloud ? " cloud" : "")") }
    for (i, it) in items.enumerated() {                         // release 41: each row in its agent's colours (rest, hovered, the label)
      let rest = PullPanels.rowColours(it, hover: false, asking: false), lit = PullPanels.rowColours(it, hover: true, asking: false)
      out.append("m12 tone \(i) kind=\(it.kind.isEmpty ? "claude" : it.kind) fill=\(Providers.hexText(rest.fill)) hover=\(Providers.hexText(lit.fill)) hoverBorder=\(lit.border.map { Providers.hexText($0) } ?? "-") label=\(Providers.hexText(rest.label))")
    }
    if confirm >= 0, confirm < items.count { let q = PullPanels.question(past: isPast, list[shown[confirm]], item: items[confirm]); out.append("m12 ask \(confirm) question=\(q.text) yes=\(q.yes)") }
    return out
  }
}

extension PullPanel: TestZoneProviding {
  func testZones() -> [TestZone] {
    var out = [TestZone("panel", isPast ? "past" : "elsewhere", frame: view.testFrame(view.bounds))]
    if isPast { out.append(TestZone("edit", "past-filter", label: field.stringValue, frame: field.testFrame(field.bounds))) }
    for (i, rv) in rowViews.enumerated() {
      let vis = scroll.contentView.bounds, f = rv.frame
      guard f.maxY > vis.minY && f.minY < vis.maxY else { continue }          // only what is on screen (the menu scrolls)
      if i == confirm, let y = rv.yes, let n = rv.no {
        out.append(TestZone("pull-yes", String(i), label: y.attributedTitle.string, frame: y.testFrame(y.bounds), activate: { [weak self] in self?.yes(i) }))
        out.append(TestZone("pull-no", String(i), label: "Cancel", frame: n.testFrame(n.bounds), activate: { [weak self] in self?.cancel() }))
      } else {
        out.append(TestZone("pull-row", String(i), label: items[i].title, arg: items[i].label, frame: rv.testFrame(rv.bounds), activate: { [weak self] in self?.ask(i) }))
      }
    }
    return out
  }
}
