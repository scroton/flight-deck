// mac/Sources/ClaudeDeck/SearchPane.swift — M16: the search pane over the tiles (renderer/js/46-search.js; windows/src/sidebar.cpp
// searchPane / matches / searchWords, app.cpp openSearch / closeSearch / the searchEdit keys).
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
//
// What it is: a button in the tool row (the magnifier) opens a one-line pane above the account squares; typing hides the tiles
// that do not match EVERY word (title, last message, account label, effort, a kind word), "n / total" says how many are left,
// x clears, Enter selects the first tile left and hands its terminal the keys, Esc closes the pane (the filter goes with it).
//
// How it plugs in (nothing in the long functions is rewritten):
//   - the button: SidebarTools.insert (register() below), before "palette";
//   - the pane: a view added to the SidebarView the first time it is opened (install), the way RestartStrip adds its strip: the
//     list's bottom constraint is moved from the account row to the pane's top;
//   - the filter: ONE inserted line in TileListView.relayout (after Groups.arrange) calls SearchPane.filter, which drops the
//     rectangles of the tiles that do not match and closes the gaps (the group bars below them move up too);
//   - the zones: ONE inserted line in SidebarView.testZones calls SearchPane.zones.
import AppKit

enum SearchPane {
  static let paneHeight: CGFloat = 4 + 26 + 2                  // sidebar.cpp searchPane: 4 above, the 26 px row, 2 below
  static let placeholder = "search sessions (title, message, account)"

  static func register() {
    SidebarTools.insert(SidebarTool(id: "search", label: "\u{2315}", tooltip: "Search sessions (local)", zoneKind: "tool", zoneId: "search-btn", zoneLabel: "Search sessions") { d, _ in
      guard let c = d as? DeckWindowController else { return }
      if isOpen(c) { SearchPane.close(c, focusTerminal: false) } else { SearchPane.open(c) }            // app.cpp: search-btn toggles
    }, before: "palette")
    TestSteps.step { cmd, rest, args, win in
      switch cmd {
      case "m16search":                                        // m16search <text>: open the pane (if shut) and type that text; no text = clear it
        SearchPane.open(win)
        guard let v = view(of: win.sidebar) else { return false }
        v.field.stringValue = rest; v.textChanged(); return true
      case "m16searchkey":                                     // m16searchkey enter|esc|clear: the field's own keys, and the x
        guard let v = view(of: win.sidebar), let k = args.first else { return false }
        switch k {
        case "enter": v.pressEnter(); return true
        case "esc": v.pressEscape(); return true
        case "clear": v.pressClear(); return true
        default: return false
        }
      case "m16pal":                                           // m16pal <text>: type into the open palette's box
        guard let p = win.panel as? PalettePanel, let f = p.view.subviews.compactMap({ $0 as? NSTextField }).first else { return false }
        f.stringValue = rest
        p.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: f)); return true
      default: return nil
      }
    }
    TestSteps.dump { what, win in what.trimmingCharacters(in: .whitespaces) == "m16" ? testDump(win) : nil }
  }

  // ------------------------------------------------------------------ matching (46-search.js tileMatches / searchWords)
  static func words(_ s: String) -> [String] {
    s.lowercased().split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }).map(String.init)
  }
  static func matches(_ t: Tile, _ meta: DeckMeta, _ words: [String]) -> Bool {
    if words.isEmpty { return true }
    // the Windows shell adds the shell's own name too; the Mac deck sends none (sidebar.cpp:705: Codex and Grok tiles have their words)
    var kind = t.isShell ? "shell terminal" : t.kind == "agy" ? "gemini agy" : t.kind == "codex" ? "codex openai" : t.kind == "grok" ? "grok xai" : "claude"
    if t.kind == "web" { kind = "web page " + OwnRules.webSite(t.str("webUrl")) }     // the person's own tiles
    if t.kind == "program" { kind = "program" }
    let acct = AgentTiles.isAgent(t) ? AgentTiles.label(t.kind, meta) : TileStrip.acctLabel(t.account, meta)
    let hay = [t.title, t.lastText, acct, TileFacePieces.effortWord(t), kind].joined(separator: " ").lowercased()
    return words.allSatisfy { hay.contains($0) }
  }

  // ------------------------------------------------------------------ the pane's lookups
  static func view(of sb: SidebarView) -> SearchPaneView? { sb.subviews.compactMap { $0 as? SearchPaneView }.first }
  static func view(of list: TileListView) -> SearchPaneView? { (list.enclosingScrollView?.superview as? SidebarView).flatMap { view(of: $0) } }
  static func isOpen(_ c: DeckWindowController) -> Bool { view(of: c.sidebar).map { !$0.isHidden } ?? false }

  // ------------------------------------------------------------------ open / close (app.cpp openSearch / closeSearch)
  static func open(_ c: DeckWindowController) {
    Connect.pickEnd(c)                                         // app.cpp openSearch: connectPickEnd()
    guard let v = view(of: c.sidebar) ?? install(in: c.sidebar) else { return }
    v.controller = c
    if v.isHidden { v.setShown(true); c.sidebar.list.relayout() }
    c.window.makeFirstResponder(v.field)
    v.field.selectText(nil)
    setButtonLook(c.sidebar, on: true)
  }
  static func close(_ c: DeckWindowController, focusTerminal: Bool) {
    guard let v = view(of: c.sidebar), !v.isHidden else { return }
    v.field.stringValue = ""                                   // closeSearch: the filter goes with the pane
    v.setShown(false)
    c.sidebar.list.relayout()
    setButtonLook(c.sidebar, on: false)
    if focusTerminal || c.window.firstResponder === v.field.currentEditor() { c.window.makeFirstResponder(c.area) }
  }
  /// sidebar.cpp: `search-btn` while the pane is open wears the lighter fill (0x262626)
  private static func setButtonLook(_ sb: SidebarView, on: Bool) {
    guard let b = sb.subviews.compactMap({ $0 as? NSStackView }).flatMap({ $0.arrangedSubviews }).first(where: { $0.identifier?.rawValue == "search" }) else { return }
    b.layer?.backgroundColor = (on ? Theme.rgb(0x262626) : Theme.btn).cgColor
  }

  // ------------------------------------------------------------------ the one call TileListView.relayout makes
  /// Drops the rectangles of the tiles the words do not match and pulls everything below them up (the tiles' and the group bars'
  /// frames; app.cpp: the shown list is built from the matches, grouped or not). Also gives the pane its count and the order Enter uses.
  static func filter(_ rects: inout [(id: String, rect: CGRect)], _ y: inout CGFloat, in list: TileListView) {
    guard let v = view(of: list), !v.isHidden else { return }
    let meta = list.meta, ws = v.words
    v.total = meta.tiles.count
    v.shown = ws.isEmpty ? v.total : meta.tiles.filter { matches($0, meta, ws) }.count      // all the matches, a shut group's too (46-search.js counts every tile)
    if !ws.isEmpty {
      var keep: [(id: String, rect: CGRect)] = [], gone: [CGRect] = []
      for r in rects {
        if let t = meta.tile(r.id), matches(t, meta, ws) { keep.append(r) } else { gone.append(r.rect) }
      }
      func lift(_ top: CGFloat) -> CGFloat { gone.filter { $0.minY < top }.reduce(0) { $0 + $1.height + Theme.tileGap } }
      rects = keep.map { r in
        var q = r.rect; q.origin.y -= lift(r.rect.minY); return (id: r.id, rect: q)
      }
      for b in list.subviews.compactMap({ $0 as? GroupBarView }) { var f = b.frame; f.origin.y -= lift(f.minY); b.frame = f }
      y = max(0, y - gone.reduce(0) { $0 + $1.height + Theme.tileGap })
    }
    v.order = rects.sorted { $0.rect.minY < $1.rect.minY }.map { $0.id }
    v.updateCount()
  }

  // ------------------------------------------------------------------ the one call SidebarView.testZones makes
  static func zones(_ sb: SidebarView) -> [TestZone] { view(of: sb)?.testZones() ?? [] }

  // ------------------------------------------------------------------ install (the way RestartStrip.install does)
  /// The pane goes between the list and the account squares: the list's bottom constraint (scroll.bottom = accounts.top - 4) is
  /// replaced by scroll.bottom = pane.top - 4 and pane.bottom = accounts.top. Shut, the pane is 0 high with no gap: the sidebar is
  /// what it was.
  private static func install(in sb: SidebarView) -> SearchPaneView? {
    guard let scroll = sb.subviews.first(where: { $0 is NSScrollView }),
          let old = sb.constraints.first(where: { ($0.firstItem as AnyObject?) === scroll && $0.firstAttribute == .bottom }),
          let below = old.secondItem as? NSView else { NSLog("SearchPane: the list's bottom constraint was not found; no search pane"); return nil }    // VERIFY: found (SidebarView.init: scroll.bottom = accounts.top - 4)
    let v = SearchPaneView(frame: .zero)
    v.translatesAutoresizingMaskIntoConstraints = false
    sb.addSubview(v)
    old.isActive = false
    v.heightConstraint = v.heightAnchor.constraint(equalToConstant: 0)
    v.bottomConstraint = v.bottomAnchor.constraint(equalTo: below.topAnchor, constant: 0)
    NSLayoutConstraint.activate([
      v.leadingAnchor.constraint(equalTo: sb.leadingAnchor, constant: 4), v.trailingAnchor.constraint(equalTo: sb.trailingAnchor, constant: -4),
      v.heightConstraint, v.bottomConstraint,
      scroll.bottomAnchor.constraint(equalTo: v.topAnchor, constant: old.constant),
    ])
    return v
  }

  // ------------------------------------------------------------------ the driver's dump
  static func testDump(_ c: DeckWindowController) -> [String] {
    var out: [String] = []
    let v = view(of: c.sidebar)
    let open = v.map { !$0.isHidden } ?? false
    out.append("m16 search open=\(open ? 1 : 0) text='\(v?.text ?? "")' count='\(v?.countText ?? "")' shown=\(v?.shown ?? 0) total=\(v?.total ?? 0) tiles=\(c.sidebar.list.testRows.map { $0.id }.joined(separator: ","))")
    out.append("m16 search focus=\(v.map { c.window.firstResponder === $0.field.currentEditor() ? 1 : 0 } ?? 0) selected=\(c.testSelected ?? "-")")
    if let p = c.panel as? PalettePanel {
      let rows = p.testZones().filter { $0.kind == "palette-row" }
      out.append("m16 palette rows=\(rows.count)")
      for z in rows { out.append("m16 palette row \(z.id) \(z.arg) | \(z.label)") }
    } else { out.append("m16 palette rows=closed") }
    return out
  }
}

// ==================================================================================================== the pane's view
final class SearchPaneView: NSView, NSTextFieldDelegate, TestZoneProviding {
  weak var controller: DeckWindowController?
  let field = NSTextField()
  private let count = NSTextField(labelWithString: "")
  private let clear = NSButton()
  var heightConstraint: NSLayoutConstraint!, bottomConstraint: NSLayoutConstraint!
  var shown = 0, total = 0
  var order: [String] = []                                     // the tiles as they are on screen now, top first: Enter takes the first
  var text: String { field.stringValue }
  var words: [String] { SearchPane.words(field.stringValue) }
  var countText: String { count.stringValue }

  override init(frame: NSRect) {
    super.init(frame: frame)
    isHidden = true
    // css .search-pane input: #0f0f0f, 1px #333, 12.5 px; the count 11.5 px #8c8c8c; the x 13 px
    field.isBordered = false; field.focusRingType = .none; field.drawsBackground = true
    field.backgroundColor = Theme.rgb(0x0f0f0f); field.textColor = Theme.fg; field.font = NSFont.systemFont(ofSize: 12.5)
    field.placeholderAttributedString = NSAttributedString(string: SearchPane.placeholder, attributes: [.font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: Theme.rgb(0x757575)])
    field.wantsLayer = true; field.layer?.borderColor = Theme.rgb(0x333333).cgColor; field.layer?.borderWidth = 1
    field.delegate = self
    field.setAccessibilityIdentifier("search-input")
    count.font = NSFont.systemFont(ofSize: 11.5); count.textColor = Theme.rgb(0x8c8c8c)
    count.setContentHuggingPriority(.required, for: .horizontal); count.setContentCompressionResistancePriority(.required, for: .horizontal)
    clear.isBordered = false; clear.target = self; clear.action = #selector(clearTapped); clear.toolTip = "Clear"
    clear.attributedTitle = NSAttributedString(string: "\u{00D7}", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Theme.fgDim])
    clear.setAccessibilityIdentifier("search-clear")
    for sub in [field, count, clear] as [NSView] { sub.translatesAutoresizingMaskIntoConstraints = false; addSubview(sub) }
    NSLayoutConstraint.activate([
      field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2), field.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 1),
      field.heightAnchor.constraint(equalToConstant: 22),
      count.leadingAnchor.constraint(equalTo: field.trailingAnchor, constant: 6), count.centerYAnchor.constraint(equalTo: field.centerYAnchor),
      clear.leadingAnchor.constraint(equalTo: count.trailingAnchor, constant: 6), clear.trailingAnchor.constraint(equalTo: trailingAnchor),
      clear.widthAnchor.constraint(equalToConstant: 26), clear.heightAnchor.constraint(equalToConstant: 26), clear.centerYAnchor.constraint(equalTo: field.centerYAnchor),
    ])
  }
  required init?(coder: NSCoder) { fatalError("not used") }

  func setShown(_ on: Bool) {
    isHidden = !on
    heightConstraint.constant = on ? SearchPane.paneHeight : 0
    bottomConstraint.constant = on ? -4 : 0                    // shut: the list's old 4 px above the account row, no more
    updateCount()
  }
  func updateCount() { count.stringValue = words.isEmpty ? "" : "\(shown) / \(total)" }     // 46-search.js applySearchFilter: "" with no words

  // typing (app.cpp searchEdit.onChange: the filter changes, the list goes back to its top)
  func controlTextDidChange(_ obj: Notification) { textChanged() }
  func textChanged() {
    controller?.sidebar.list.relayout()
    controller?.sidebar.list.scrollToVisible(NSRect(x: 0, y: 0, width: 1, height: 1))
  }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    switch selector {
    case #selector(NSResponder.cancelOperation(_:)): pressEscape(); return true
    case #selector(NSResponder.insertNewline(_:)): pressEnter(); return true
    default: return false
    }
  }
  /// Enter: the first tile left is selected and its terminal takes the keys (46-search.js; app.cpp: activate(order()[0]))
  func pressEnter() {
    guard let c = controller, let id = order.first else { return }
    c.activate(id)
    c.window.makeFirstResponder(c.area)
  }
  /// Esc: the pane shuts (and the filter with it), the terminal takes the keys
  func pressEscape() { if let c = controller { SearchPane.close(c, focusTerminal: true) } }
  func pressClear() { clearTapped() }
  @objc private func clearTapped() {                           // the x: empty box, filter off, the box keeps the keys; the pane stays
    field.stringValue = ""; textChanged()
    window?.makeFirstResponder(field)
  }

  // zones: Windows names (`tool search-input`, `tool search-clear`; the button is `tool search-btn`)
  func testZones() -> [TestZone] {
    guard !isHidden else { return [] }
    return [
      TestZone("tool", "search-input", label: field.stringValue, frame: field.testFrame(field.bounds), activate: { [weak self] in
        guard let s = self else { return }; s.window?.makeFirstResponder(s.field) }),
      TestZone("tool", "search-clear", label: "Clear", frame: clear.testFrame(clear.bounds), activate: { [weak self] in self?.clearTapped() }),
    ]
  }
}
