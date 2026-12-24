// mac/Sources/ClaudeDeck/Groups.swift — audit package M10, groups: the grouped view of the tile list (a divider bar per group
// with its count and a chevron, collapse), the group bar's menu (Rename / Remove), the groups button (left click = grouped
// view on / off, right click = its menu), the inline prompt ("group name", "new name", "new group name"), and the tile
// menu's group rows (the groups, No group, New group…) and halves. Applies to Claude AND Gemini (agy) tiles (release 32).
// Windows: windows/src/sidebar.cpp groupBar (:1545) and paint()'s section building (:2055-2090), app.cpp openTileMenu's group rows
// (:4729), openGroupMenu (:4738), openGroupsMenu (:4754), promptInline (:4340), the "group" click (:5435), the groups-btn (:5461, :5556).
// Electron (the specification): renderer/js/35-groups.js dividerEl, layoutGroups, openGroupMenu, openGroupsMenu, promptInline.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
//
// How it plugs in (nothing long was edited): ONE line in TileListView.relayout (`Groups.arrange`) reorders and divides the
// rows the loop above it made; the dividers are SUBVIEWS of the tile list (GroupBarView), so a click on one never reaches the
// list's own mouse code; the tile menu rows go through the TileMenu registry (`.groups`, and `.layout` for the halves); the
// groups button through SidebarTools; the test driver's words through TestSteps.
//
// Not here (see NOTES): the chevron's 120 ms turn, the search filter (there is no Search pane on the Mac yet: M16), the
// "..." overflow menu (the Mac tool row does not overflow), "dim" menu rows (a Mac menu has no such look).
import AppKit

// ================================================================================================ state, sections, layout
enum Groups {
  // `grouped` and the collapsed names are remembered (localStorage 'deck.grouped' / 'deck.groups.collapsed' in Electron; the
  // Windows shell keeps them per window). A driven run keeps them in memory only: nothing a test does reaches the user's defaults.
  private static var groupedOverride: Bool?, collapsedOverride: Set<String>?
  static var grouped: Bool {
    get { groupedOverride ?? (!TestHooks.active && UserDefaults.standard.bool(forKey: "deck.grouped")) }
    set { groupedOverride = newValue; if !TestHooks.active { UserDefaults.standard.set(newValue, forKey: "deck.grouped") } }
  }
  static var collapsed: Set<String> {
    get { collapsedOverride ?? (TestHooks.active ? [] : Set(UserDefaults.standard.stringArray(forKey: "deck.groups.collapsed") ?? [])) }
    set { collapsedOverride = newValue; if !TestHooks.active { UserDefaults.standard.set(newValue.sorted(), forKey: "deck.groups.collapsed") } }
  }

  /// the bar's height: padding 2, one line of 11 px text, padding 2, the 1 px border (sidebar.cpp groupBar: 2 + LN(11) + 2 + 1)
  static let lineHeight: CGFloat = 14
  static var barHeight: CGFloat { 2 + lineHeight + 2 + 1 }

  static func register() {
    TileMenu.register("groups", in: .groups, tileRows)
    TileMenu.register("halves", in: .layout, halfRows)      // after the built-in layout rows (Fill, Remove, Open in a new window): the registry can only append
    SidebarTools.insert(SidebarTool(id: "groups", label: "\u{2261}", tooltip: "Grouped view (left click) \u{00B7} new group (right click)",
                                    zoneKind: "tool", zoneId: "groups-btn", zoneLabel: "Groups") { _, b in toggleGrouped(b) }, before: "msgs")
    registerTest()
  }

  struct Section { let name: String; let tiles: [Tile] }
  /// 35-groups.js layoutGroups / sidebar.cpp paint(): "pinned" first, then each named group in the meta's order, then "ungrouped";
  /// a section with no tile has no bar. A tile whose group is not (any longer) in meta.groups is ungrouped.
  static func sections(_ meta: DeckMeta) -> [Section] {
    var names: [String] = []
    for g in meta.groups where !names.contains(g) { names.append(g) }
    var pinned: [Tile] = [], ungrouped: [Tile] = [], by: [String: [Tile]] = [:]
    for t in meta.ordered {
      if t.pinned { pinned.append(t); continue }
      if !t.group.isEmpty && names.contains(t.group) { by[t.group, default: []].append(t) } else { ungrouped.append(t) }
    }
    var out = [Section(name: "pinned", tiles: pinned)]
    for n in names { out.append(Section(name: n, tiles: by[n] ?? [])) }
    out.append(Section(name: "ungrouped", tiles: ungrouped))
    return out.filter { !$0.tiles.isEmpty }
  }

  private struct BarSpec { let name: String; let count: Int; let collapsed: Bool; let frame: CGRect }

  /// The ONE call in TileListView.relayout, after the loop that laid the tiles out in the meta's order: in grouped view the
  /// rows are put under their bars (a collapsed group's rows are dropped: 35-groups.js .in-collapsed) and `y` becomes the new
  /// height; otherwise the bars go away and nothing changes. `rects` is the list's own array, passed inout (the list's `rects`
  /// is private, and this function must not read it through `list`: exclusivity).
  static func arrange(_ rects: inout [(id: String, rect: CGRect)], _ y: inout CGFloat, in list: TileListView) {
    attachButton(list)
    guard grouped else { reconcile(list, []); return }
    let heights = Dictionary(rects.map { ($0.id, $0.rect.height) }, uniquingKeysWith: { a, _ in a })
    let w = list.bounds.width, hidden = collapsed
    var out: [(id: String, rect: CGRect)] = [], bars: [BarSpec] = []
    var top: CGFloat = 0
    for s in sections(list.meta) {
      let shut = hidden.contains(s.name)
      bars.append(BarSpec(name: s.name, count: s.tiles.count, collapsed: shut,
                          frame: CGRect(x: Theme.tilePadX, y: top, width: max(0, w - 2 * Theme.tilePadX), height: barHeight)))
      top += barHeight + Theme.tileGap
      if shut { continue }
      for t in s.tiles {
        guard let h = heights[t.id] else { continue }
        out.append((id: t.id, rect: CGRect(x: 0, y: top, width: w, height: h)))
        top += h + Theme.tileGap
      }
    }
    rects = out; y = top
    reconcile(list, bars)
  }

  private static func reconcile(_ list: TileListView, _ specs: [BarSpec]) {
    var have: [String: GroupBarView] = [:]
    for v in list.subviews {
      guard let b = v as? GroupBarView else { continue }
      if have[b.name] == nil { have[b.name] = b } else { b.removeFromSuperview() }
    }
    for s in specs {
      let b: GroupBarView
      if let e = have.removeValue(forKey: s.name) { b = e } else { b = GroupBarView(name: s.name); list.addSubview(b) }
      b.list = list
      b.set(count: s.count, collapsed: s.collapsed)
      if b.frame != s.frame { b.frame = s.frame }
    }
    for (_, b) in have { b.removeFromSuperview() }
  }

  /// the bar whose rectangle holds `p` (the list's coordinates), if any
  static func bar(at p: CGPoint, in list: TileListView) -> GroupBarView? {
    list.subviews.compactMap { $0 as? GroupBarView }.first { $0.frame.contains(p) }
  }

  static func relayoutAll() {
    for w in NSApp.windows { (w.delegate as? DeckWindowController)?.sidebar.list.relayout() }
  }
  /// a click on a bar (app.cpp: the "group" zone; 35-groups.js dividerEl click)
  static func toggle(_ name: String) {
    var c = collapsed
    if c.contains(name) { c.remove(name) } else { c.insert(name) }
    collapsed = c
    relayoutAll()
  }
  static func setGrouped(_ v: Bool) {
    grouped = v
    relayoutAll()
  }
  static func count(_ meta: DeckMeta, _ group: String) -> Int { meta.tiles.filter { $0.group == group }.count }

  // ============================================================================================ the groups button
  // SidebarView.init builds it from the SidebarTool above; the right click and the lit look are put on it the first time the
  // list is laid out (so the shared sidebar file needs no line for them).
  private static func findButton(_ v: NSView) -> NSButton? {
    for s in v.subviews {
      if let b = s as? NSButton, b.identifier?.rawValue == "groups" { return b }
      if let f = findButton(s) { return f }
    }
    return nil
  }
  static func button(of list: TileListView) -> NSButton? {
    guard let top = list.enclosingScrollView?.superview else { return nil }
    return findButton(top)
  }
  private static func attachButton(_ list: TileListView) {
    guard let b = button(of: list) else { return }
    if !b.gestureRecognizers.contains(where: { $0 is GroupsRightClick }) {
      let g = GroupsRightClick(target: GroupsRunner.shared, action: #selector(GroupsRunner.rightClick(_:)))
      g.buttonMask = 0x2                    // VERIFY: NSClickGestureRecognizer.buttonMask 0x2 = the right button; a hand-made rightMouseDown / Up (the test driver's rzone) reaches it
      b.addGestureRecognizer(g)
    }
    style(b)
  }
  /// .icon-btn.on (sidebar.cpp :1976): lit = the foreground colour on #262626
  static func style(_ b: NSButton) {
    let on = grouped
    b.layer?.backgroundColor = (on ? Theme.btn : NSColor.clear).cgColor
    b.layer?.borderColor = (on ? Theme.btnBorder : NSColor.clear).cgColor
    b.attributedTitle = NSAttributedString(string: " \u{2261} ", attributes: [.font: Theme.menuFont, .foregroundColor: on ? Theme.fg : Theme.fgDim])
  }
  private static func toggleGrouped(_ b: NSButton) {
    setGrouped(!grouped)
    style(b)
  }
  /// the button's own menu (35-groups.js openGroupsMenu): the grouped toggle, each group with its count (a submenu: Rename /
  /// Remove), a new group. A test deck keeps the menu for the driver's `menu` step instead of popping it.
  static func showGroupsMenu(from b: NSButton) {
    guard let c = b.window?.delegate as? DeckWindowController else { return }
    let m = menu(from: groupsRows(c))
    if TestHooks.active { TestHooks.lastMenu = m; return }
    m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.maxY), in: b)      // VERIFY: popUp(positioning:at:in:) on the button; the menu flips up when there is no room below
  }

  // ============================================================================================ the menus
  static func groupsRows(_ c: DeckWindowController) -> [TileMenuRow] {
    let meta = c.meta
    var rows = [TileMenuRow(grouped ? "List is grouped" : "Group the list", checked: grouped) { [weak c] in
      setGrouped(!grouped)
      if let b = c.flatMap({ button(of: $0.sidebar.list) }) { style(b) }
    }, TileMenuRow.separator]
    if meta.groups.isEmpty { rows.append(TileMenuRow("No groups yet", enabled: false)) }
    for g in meta.groups { rows.append(TileMenuRow("\(g)  (\(count(meta, g)))", submenu: groupRows(g, c))) }
    rows.append(TileMenuRow.separator)
    rows.append(TileMenuRow("New group\u{2026}") { [weak c] in
      guard let c = c else { return }
      prompt(c, "new group name") { n in
        var names = c.meta.groups
        if !names.contains(n) { names.append(n) }
        c.conn.call("setGroups", [names]) { [weak c] r in
          c?.report(r)
          if case .success = r { setGrouped(true); if let b = c.flatMap({ button(of: $0.sidebar.list) }) { style(b) } }
        }
      }
    })
    return rows
  }

  /// openGroupMenu: Rename "x" (a prompt, then setGroups with the new name and setGroup on each of its tiles), Remove "x" (setGroups without it)
  static func groupRows(_ name: String, _ c: DeckWindowController) -> [TileMenuRow] {
    [
      TileMenuRow("Rename \"\(name)\"") { [weak c] in
        guard let c = c else { return }
        prompt(c, "new name") { n in rename(name, to: n, c) }
      },
      TileMenuRow("Remove \"\(name)\"") { [weak c] in
        guard let c = c else { return }
        c.conn.call("setGroups", [c.meta.groups.filter { $0 != name }]) { [weak c] in c?.report($0) }
      },
    ]
  }
  static func groupMenu(_ name: String, _ c: DeckWindowController) -> NSMenu { menu(from: groupRows(name, c)) }

  private static func rename(_ name: String, to new: String, _ c: DeckWindowController) {
    guard !new.isEmpty, new != name else { return }
    var names: [String] = []
    for g in c.meta.groups { let v = g == name ? new : g; if !names.contains(v) { names.append(v) } }
    let moved = c.meta.tiles.filter { $0.group == name }.map { $0.id }
    c.conn.call("setGroups", [names]) { [weak c] r in
      guard let c = c else { return }
      c.report(r)
      guard case .success = r else { return }
      for id in moved { c.conn.call("setGroup", [id, new]) { [weak c] in c?.report($0) } }
      var shut = collapsed                                         // (Electron forgets it; a renamed group keeps its fold here)
      if shut.remove(name) != nil { shut.insert(new); collapsed = shut; relayoutAll() }
    }
  }

  /// the tile menu's group rows (app.cpp:4729; Claude, cloud and Gemini tiles): each group (ticked = this tile's; a click on the
  /// ticked one leaves it), "No group" when there are groups, "New group…" (a prompt; the deck makes the group)
  static func tileRows(_ t: Tile, _ meta: DeckMeta, _ c: DeckWindowController) -> [TileMenuRow] {
    guard ["claude", "cloud", "web", "program", "agy", "codex", "grok"].contains(t.kind) else { return [] }   // a Codex / Grok tile too (app.cpp openTileMenu), and the person's own
    let id = t.id
    var rows: [TileMenuRow] = []
    for g in meta.groups {
      let on = t.group == g
      rows.append(TileMenuRow(g, checked: on) { [weak c] in setGroup(c, id, on ? nil : g) })
    }
    if !meta.groups.isEmpty { rows.append(TileMenuRow("No group", checked: t.group.isEmpty) { [weak c] in setGroup(c, id, nil) }) }
    rows.append(TileMenuRow("New group\u{2026}") { [weak c] in
      guard let c = c else { return }
      prompt(c, "group name") { n in setGroup(c, id, n) }
    })
    return rows
  }
  private static func setGroup(_ c: DeckWindowController?, _ id: String, _ group: String?) {
    let v: Any = group.map { $0 as Any } ?? NSNull()                // null = no group
    c?.conn.call("setGroup", [id, v]) { [weak c] in c?.report($0) }
  }

  /// F1-F3 without the keyboard or a drag: the named halves are a 2x2 idea (app.cpp:4721); ticked when the tile holds exactly those cells
  static func halfRows(_ t: Tile, _ meta: DeckMeta, _ c: DeckWindowController) -> [TileMenuRow] {
    guard c.layout.grid.rows == 2 && c.layout.grid.cols == 2 else { return [] }
    let id = t.id, held = Set(c.layout.cells(of: id))
    var rows: [TileMenuRow] = []
    let halves: [(String, [Int])] = [("Top half", [1, 2]), ("Bottom half", [3, 4]), ("Left half", [1, 3]), ("Right half", [2, 4])]
    for h in halves {
      let cells = h.1
      rows.append(TileMenuRow(h.0, checked: held == Set(cells)) { [weak c] in
        c?.place(id, cells: cells)
        // fixup 1: a driven run places a made-up tile the deck does not know, so its layout may legalise it away; the window's
        // own note says what the row asked for and what the layout holds after (`dump calls`)
        if TestHooks.active, let c = c { TestHooks.note("place \(id) cells=\(cells) now=\(c.layout.cells(of: id))") }
      })
    }
    return rows
  }

  /// TileMenuRow list -> NSMenu, the way TileMenu.build makes one (its item(_:) is private to Registries.swift)
  static func menu(from rows: [TileMenuRow]) -> NSMenu {
    let m = NSMenu(); m.autoenablesItems = false
    for r in rows { m.addItem(item(r)) }
    return m
  }
  private static func item(_ row: TileMenuRow) -> NSMenuItem {
    if row.isSeparator { return NSMenuItem.separator() }
    let i = NSMenuItem(title: row.title, action: nil, keyEquivalent: "")
    if let sub = row.submenu {
      let sm = NSMenu(title: row.title); sm.autoenablesItems = false
      for r in sub { sm.addItem(item(r)) }
      i.submenu = sm
    } else if let run = row.action {
      i.action = #selector(TileMenuRunner.fire(_:)); i.target = TileMenuRunner.shared; i.representedObject = TileMenuAction(run)
    }
    i.state = row.checked ? .on : .off; i.isEnabled = row.enabled
    if !row.tip.isEmpty { i.toolTip = row.tip }
    return i
  }

  // ============================================================================================ the inline prompt
  /// 35-groups.js promptInline / app.cpp promptInline: a one-line box where the menu was (clamped inside the window);
  /// Enter answers (an empty box answers nothing), Esc or clicking away closes it.
  static func prompt(_ c: DeckWindowController, _ placeholder: String, _ done: @escaping (String) -> Void) {
    GroupPrompt.current?.close()
    guard let cv = c.window.contentView else { return }
    let p = GroupPrompt(controller: c, placeholder: placeholder, done: done)
    let at = cv.convert(c.window.mouseLocationOutsideOfEventStream, from: nil)       // where the menu row was clicked
    let topDown = cv.isFlipped ? at.y : cv.bounds.height - at.y
    let x = max(0, min(at.x, cv.bounds.width - p.frame.width)), y = max(0, min(topDown, cv.bounds.height - 40))
    p.frame.origin = CGPoint(x: x, y: cv.isFlipped ? y : cv.bounds.height - y - p.frame.height)
    cv.addSubview(p)
    GroupPrompt.current = p
    c.window.makeFirstResponder(p.field)
  }
}

// ================================================================================================ the divider bar
/// style.css .group-bar: a chevron (8 x 5, pointing down; turned to point right when the group is collapsed), the name
/// (11 px, semibold, 0.2 px apart; the foreground colour under the pointer, else dim), the count (faint) at the right edge, a 1 px
/// line under it. A click folds / unfolds; a right click opens the group's menu (not on "pinned" / "ungrouped").
final class GroupBarView: NSView, TestZoneProviding {
  let name: String
  private(set) var count = 0, collapsed = false
  weak var list: TileListView?
  private var hover = false
  private var tracking: NSTrackingArea?
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  init(name: String) { self.name = name; super.init(frame: .zero) }
  required init?(coder: NSCoder) { fatalError("not used") }

  func set(count: Int, collapsed: Bool) {
    if count != self.count || collapsed != self.collapsed { self.count = count; self.collapsed = collapsed; needsDisplay = true }
  }
  var label: String { "\(name)  (\(count))" }
  var isNamed: Bool { name != "pinned" && name != "ungrouped" }

  override func draw(_ dirtyRect: NSRect) {
    let ink = hover ? Theme.fg : Theme.fgDim
    Theme.rgb(0x262626).setFill()
    NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()                    // border-bottom
    let midY = 2 + Groups.lineHeight / 2, cx: CGFloat = 2 + 4
    let tri = NSBezierPath()
    if collapsed {          // the down triangle turned -90 degrees (css transform): points right
      tri.move(to: CGPoint(x: cx - 2.5, y: midY + 4)); tri.line(to: CGPoint(x: cx - 2.5, y: midY - 4)); tri.line(to: CGPoint(x: cx + 2.5, y: midY))
    } else {
      tri.move(to: CGPoint(x: cx - 4, y: midY - 2.5)); tri.line(to: CGPoint(x: cx + 4, y: midY - 2.5)); tri.line(to: CGPoint(x: cx, y: midY + 2.5))
    }
    tri.close(); ink.setFill(); tri.fill()
    let countS = NSAttributedString(string: String(count), attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular), .foregroundColor: Theme.fgFaint])
    let cw = ceil(countS.size().width)
    let nameX: CGFloat = 2 + 8 + 6, nameW = max(0, bounds.width - 4 - cw - 6 - nameX)
    let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail
    NSAttributedString(string: name, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: ink, .kern: 0.2, .paragraphStyle: p])
      .draw(with: CGRect(x: nameX, y: 2, width: nameW, height: Groups.lineHeight), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    countS.draw(at: CGPoint(x: bounds.width - 4 - cw, y: 2))
  }

  override func mouseDown(with event: NSEvent) { Groups.toggle(name) }
  override func rightMouseDown(with event: NSEvent) {
    // fixup 1: the controller is found through the window too (the list's weak `delegate` is the same object, but a bar whose
    // `list` was dropped by a relayout must still answer); a right click on "pinned" / "ungrouped" builds no menu, as before
    // VERIFY: fix-up 4 - the note below shows in `dump calls` when a right mouse-down reaches the bar; if a run still has no menu and no
    // note, the event did not arrive (hit-test); if the note is there and no menu, the guard below refused (isNamed / controller)
    if TestHooks.active { TestHooks.note("group-bar right click \(name) named=\(isNamed ? 1 : 0)") }
    guard isNamed, let c = (list?.delegate ?? window?.delegate) as? DeckWindowController else { return }
    TestHooks.pop(Groups.groupMenu(name, c), with: event, for: self)
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let t = tracking { removeTrackingArea(t) }
    let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
    addTrackingArea(t); tracking = t
  }
  override func mouseEntered(with event: NSEvent) { hover = true; needsDisplay = true }
  override func mouseExited(with event: NSEvent) { hover = false; needsDisplay = true }

  /// `group <name>` is the Windows zone kind (ui.hpp Hit "group"); `divider <name>` is the audit's word for the same bar. Both: the label is "name  (n)"
  func testZones() -> [TestZone] {
    // fix-up 4: the zone is the BAR's rectangle (its bounds) cut to what the list shows. The run's log (2026-12-10) had `group a`
    // at 0,45,623,811 - the whole list - from `visibleRect` alone, so `rzone group a` (a right mouse-down at the zone's centre,
    // 311,450) landed far below the bar, on a tile or on nothing, and no menu was built. The list's own visible rectangle is what the
    // tile zones use (SidebarView.testZones), so the two agree.
    guard window != nil else { return [] }
    var v = bounds
    if let l = list ?? (superview as? TileListView) { v = v.intersection(convert(l.visibleRect, from: l)) }
    guard !v.isNull, !v.isEmpty else { return [] }
    let f = testFrame(v)
    return [TestZone("group", name, label: label, frame: f, activate: { Groups.toggle(self.name) }),
            TestZone("divider", name, label: label, frame: f, activate: { Groups.toggle(self.name) })]
  }
}

// ================================================================================================ the button's right click, the prompt
final class GroupsRightClick: NSClickGestureRecognizer {}
final class GroupsRunner: NSObject {
  static let shared = GroupsRunner()
  @objc func rightClick(_ g: NSGestureRecognizer) { if let b = g.view as? NSButton { Groups.showGroupsMenu(from: b) } }
}

final class GroupPrompt: NSView, NSTextFieldDelegate {
  static var current: GroupPrompt?
  let field = NSTextField()
  let placeholder: String
  private var done: ((String) -> Void)?
  private weak var controller: DeckWindowController?
  private var closed = false

  init(controller: DeckWindowController, placeholder: String, done: @escaping (String) -> Void) {
    self.controller = controller; self.placeholder = placeholder; self.done = done
    super.init(frame: CGRect(x: 0, y: 0, width: 200, height: 26))
    wantsLayer = true
    layer?.backgroundColor = Theme.menuBg.cgColor; layer?.borderColor = Theme.menuBorder.cgColor; layer?.borderWidth = 1; layer?.cornerRadius = 4
    field.frame = CGRect(x: 6, y: 3, width: 188, height: 20)
    field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
    field.font = Theme.menuFont; field.textColor = Theme.fg
    field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [.font: Theme.menuFont, .foregroundColor: Theme.fgFaint])
    field.delegate = self
    addSubview(field)
  }
  required init?(coder: NSCoder) { fatalError("not used") }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    if selector == #selector(NSResponder.insertNewline(_:)) { commit(); return true }
    if selector == #selector(NSResponder.cancelOperation(_:)) { close(); return true }
    return false
  }
  /// leaving the box (a click elsewhere) closes it, as a click outside closes the Windows menu; the answer is not kept
  func controlTextDidEndEditing(_ obj: Notification) {
    if closed { return }
    DispatchQueue.main.async { [weak self] in self?.close() }
  }
  func commit() {
    let v = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let d = done
    close()
    if !v.isEmpty { d?(v) }
  }
  func close() {
    if closed { return }
    closed = true; done = nil
    if GroupPrompt.current === self { GroupPrompt.current = nil }
    removeFromSuperview()
    if let c = controller { c.window.makeFirstResponder(c.area) }
  }
}

// ================================================================================================ the test driver (mac/Tests/TESTDRIVER.md; steps and dumps named m10…)
extension Groups {
  /// steps: `m10prompt <text>` types the text into the open inline prompt and presses Enter; `m10groupsmenu` builds the groups
  /// button's menu for the `menu <row>` step (what a right click on the button does). dump: `dump m10`.
  fileprivate static func registerTest() {
    TestSteps.step { cmd, rest, args, win in
      switch cmd {
      case "m10prompt":
        guard let p = GroupPrompt.current else { TestDriver.log("NO PROMPT: m10prompt (no inline prompt is open)"); return false }
        p.field.stringValue = rest
        p.commit()
        return true
      case "m10groupsmenu":
        guard let b = button(of: win.sidebar.list) else { TestDriver.log("NO BUTTON: m10groupsmenu (the groups button is not in the tool row)"); return false }
        showGroupsMenu(from: b)
        return true
      default:
        return nil
      }
    }
    TestSteps.dump { what, win in
      guard what.trimmingCharacters(in: .whitespaces) == "m10" else { return nil }
      let list = win.sidebar.list, meta = win.testMeta
      let bars = list.subviews.compactMap { $0 as? GroupBarView }.sorted { $0.frame.minY < $1.frame.minY }
      let shown = Set(list.testRows.map { $0.id })
      var out = ["groups grouped=\(grouped ? 1 : 0) meta=\(meta.groups.isEmpty ? "-" : meta.groups.joined(separator: ",")) bars=\(bars.count) rows=\(list.testRows.count) collapsed=\(collapsed.isEmpty ? "-" : collapsed.sorted().joined(separator: ","))"]
      for b in bars {
        out.append("group-bar \(b.name) count=\(b.count) collapsed=\(b.collapsed ? 1 : 0) label='\(b.label)' frame=\(Int(b.frame.minX)),\(Int(b.frame.minY)),\(Int(b.frame.width)),\(Int(b.frame.height))")
      }
      for s in sections(meta) { for t in s.tiles { out.append("group-row \(t.id) section=\(s.name) visible=\(shown.contains(t.id) ? 1 : 0)") } }
      if let b = button(of: list) { out.append("groups-button on=\(grouped ? 1 : 0) title='\(b.attributedTitle.string.trimmingCharacters(in: .whitespaces))'") } else { out.append("groups-button none") }
      out.append(GroupPrompt.current.map { "prompt open placeholder='\($0.placeholder)' text='\($0.field.stringValue)'" } ?? "prompt none")
      return out
    }
  }
}
