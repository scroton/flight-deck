// mac/Sources/ClaudeDeck/OwnTiles.swift — the person's OWN tiles on the Mac (core/deck/owntiles.hpp): a WEB TILE (kind
// "web": one https page of a list in THIS computer's settings, drawn by CloudPane.swift) and a PROGRAM TILE (kind
// "program": a command of another list, a terminal like a shell tile). Here: the address rules' twin, the two Settings
// blocks, the new-session squares, the palette and tile-menu rows, and deleting a removed web page's sign-in. The deck's
// side is the shared core's. The meta carries the lists' names only to the deck's OWN windows, and this shell drops them
// from a remote deck's meta too (DeckWindowController.apply), so a remote desk draws none of it.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
// Windows counterpart: windows/src/sidebar.cpp (the squares, the buttons), settings.hpp (the blocks), app.cpp (palette,
// menu, forgetOwn).
import AppKit
import WebKit

// ---------------------------------------------------------------------------------------------- the address rules (pure)
/// The twin of the inline functions of core/deck/owntiles.hpp: keep the two the same.
enum OwnRules {
  static func isOwn(_ kind: String) -> Bool { kind == "web" || kind == "program" }
  /// a row's id as the core makes them: [a-z0-9]{1,32}
  static func idOk(_ id: String) -> Bool {
    !id.isEmpty && id.utf8.count <= 32 && id.utf8.allSatisfy { ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) }
  }
  /// https:// (any case), a host of letters, digits, '-' and '.', an optional port, then the path. No sign-in inside the
  /// address, no blank, double quote, backslash or control character anywhere. nil = not such an address.
  static func webParts(_ url: String) -> (host: String, port: String)? {
    let b = Array(url.utf8)
    if b.count < 9 { return nil }
    func low(_ c: UInt8) -> UInt8 { c >= 65 && c <= 90 ? c + 32 : c }
    let scheme = Array("https://".utf8)
    for i in 0..<8 where low(b[i]) != scheme[i] { return nil }
    for c in b where c <= 0x20 || c == 0x7F || c == 0x22 || c == 0x5C { return nil }
    var i = 8
    var hostBytes: [UInt8] = []
    while i < b.count {
      let c = low(b[i])
      if !((c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 45 || c == 46) { break }
      hostBytes.append(c); i += 1
    }
    let host = String(decoding: hostBytes, as: UTF8.self)
    if host.isEmpty || host.hasPrefix(".") || host.hasSuffix(".") || host.contains("..") { return nil }
    var portBytes: [UInt8] = []
    if i < b.count && b[i] == 58 {
      i += 1
      while i < b.count && b[i] >= 48 && b[i] <= 57 { portBytes.append(b[i]); i += 1 }
      if portBytes.isEmpty || portBytes.count > 5 { return nil }
      var n = 0
      for d in portBytes { n = n * 10 + Int(d - 48) }
      if n < 1 || n > 65535 { return nil }
    }
    if i < b.count && b[i] != 47 && b[i] != 63 && b[i] != 35 { return nil }
    return (host, String(decoding: portBytes, as: UTF8.self))
  }
  static func webUrlOk(_ url: String) -> Bool { webParts(url) != nil }
  /// the host a row stands for, without a leading "www." ("" = not an address a row may have)
  static func webSite(_ rowUrl: String) -> String {
    guard let p = webParts(rowUrl) else { return "" }
    if p.host.hasPrefix("www.") && p.host.dropFirst(4).contains(".") { return String(p.host.dropFirst(4)) }
    return p.host
  }
  /// scheme, host and port ("" = not such an address)
  static func originOf(_ url: String) -> String {
    guard let p = webParts(url) else { return "" }
    return "https://" + p.host + (p.port.isEmpty || p.port == "443" ? "" : ":" + p.port)
  }
  /// may the page of the row `rowUrl` go to `url` (its top frame, by a click or a redirect)? Its own host and subdomains.
  static func webMayGo(_ rowUrl: String, _ url: String) -> Bool {
    let site = webSite(rowUrl)
    guard !site.isEmpty, let to = webParts(url), let row = webParts(rowUrl) else { return false }
    if to.host == site || to.host == row.host { return true }
    if !site.contains(".") { return false }
    return to.host.hasSuffix("." + site) && to.host.utf8.count > site.utf8.count + 1
  }
  /// ...and a frame inside the page: the schemes a page may load one with
  static func webFrameOk(_ url: String) -> Bool {
    guard let colon = url.firstIndex(of: ":") else { return false }
    return ["http", "https", "about", "blob", "data"].contains(url[..<colon].lowercased())
  }
}

// ---------------------------------------------------------------------------------------------- the tiles
enum OwnTiles {
  /// the two lists of the meta: [{ id, name }], only when they have a row, only in the deck's own windows
  static func rows(_ meta: DeckMeta, _ key: String) -> [(id: String, name: String)] {
    meta.list(key).compactMap { $0 as? JSONObject }.map { ($0.str("id"), $0.str("name")) }.filter { !$0.0.isEmpty }
  }
  /// what an own tile is called in words: its row's name; the tile's title when the row is gone
  static func name(_ t: Tile, _ meta: DeckMeta) -> String {
    let own = t.str("ownId")
    for r in rows(meta, t.kind == "web" ? "webTiles" : "programTiles") where r.id == own && !r.name.isEmpty { return r.name }
    return t.displayTitle
  }

  /// one new-session square a row, after every provider's (Providers.squares)
  static func squares(_ meta: DeckMeta) -> [ProviderSquareSpec] {
    var out: [ProviderSquareSpec] = []
    for r in rows(meta, "webTiles") { out.append(ProviderSquareSpec(provider: "web", id: r.id, zoneId: r.id, label: r.name, tip: "Open \(r.name) in a tile")) }
    for r in rows(meta, "programTiles") { out.append(ProviderSquareSpec(provider: "program", id: r.id, zoneId: r.id, label: r.name, tip: "Run \(r.name) in a tile")) }
    return out
  }

  /// "Start <name> again" / "Close the tile": the question is drawn on the selected tile (TileStrip)
  static func ask(_ c: DeckWindowController, _ id: String, _ kind: String) {
    c.activate(id)
    TileStrip.confirms[id] = TileStrip.Confirm(kind: kind)
    c.sidebar.list.relayout()
  }

  static func paletteRows(meta: DeckMeta, selected: String?, controller c: DeckWindowController, row: (String, String, String, @escaping () -> Void) -> Void) {
    if c.conn.isLocal {
      for r in rows(meta, "webTiles") { let own = r.id; row("New", "New web page: \(r.name)", "") { [weak c] in c?.newTile(["kind": "web", "ownId": own]) } }
      for r in rows(meta, "programTiles") { let own = r.id; row("New", "Run \(r.name)", "") { [weak c] in c?.newTile(["kind": "program", "ownId": own]) } }
    }
    guard let id = selected, let t = meta.tile(id), OwnRules.isOwn(t.kind) else { return }
    let name = OwnTiles.name(t, meta)
    if t.kind == "web" {
      row("This session", "Reload \(name)", "") { [weak c] in if let c = c { c.redraw(id); c.conn.call("refreshTile", [id]) } }
      if c.conn.isLocal && !t.str("webUrl").isEmpty { row("This session", "Open \(name) in the browser", "") { [weak c] in if let c = c, let tile = c.meta.tile(id) { CloudPanes.browser(c, tile) } } }
      row("This session", "Remove the tile", "your sign-in is kept") { [weak c] in c?.conn.call("closeTile", [id]) { [weak c] in c?.callDone($0) } }
    } else {
      row("This session", "Start \(name) again", "confirm on the tile") { [weak c] in if let c = c { OwnTiles.ask(c, id, "refresh") } }
      row("This session", "Close the tile", "confirm on the tile") { [weak c] in if let c = c { OwnTiles.ask(c, id, "close") } }
    }
  }

  // ---- plug in (Registries.bootstrap)
  static func register() {
    OwnStores.retry()                                   // sign-ins of removed pages not deleted last time, before any web view
    TileMenu.register("own-open", in: .layout) { t, meta, c in
      guard t.kind == "web", c.conn.isLocal, !t.str("webUrl").isEmpty else { return [] }
      let id = t.id
      return [TileMenuRow("Open \(OwnTiles.name(t, meta)) in the browser") { [weak c] in if let c = c, let tile = c.meta.tile(id) { CloudPanes.browser(c, tile) } }]
    }
    TileMenu.register("own-again", in: .refresh) { t, meta, c in
      let id = t.id, name = OwnTiles.name(t, meta)
      if t.kind == "web" { return [TileMenuRow("Reload \(name)") { [weak c] in if let c = c { c.redraw(id); c.conn.call("refreshTile", [id]) } }] }
      if t.kind == "program" { return [TileMenuRow("Start \(name) again") { [weak c] in if let c = c { OwnTiles.ask(c, id, "refresh") } }] }
      return []
    }
    TestSteps.step { cmd, rest, args, win in
      guard cmd == "ownrule" else { return nil }        // ownrule <row url> <url>: what the address rules say
      guard args.count >= 2 else { return false }
      let row = args[0], u = args[1]
      CloudPanes.of(win.testArea).log("own rule row=\(row) url=\(u) ok=\(OwnRules.webUrlOk(u) ? 1 : 0) may=\(OwnRules.webMayGo(row, u) ? 1 : 0) frame=\(OwnRules.webFrameOk(u) ? 1 : 0)")
      return true
    }
  }
}

// ---------------------------------------------------------------------------------------------- a removed page's sign-in
/// Settings > "Web pages on this computer", a row removed with its tick on: its data store is deleted. The id is kept in
/// the user defaults (`webForget`) until that is done; what is left there is tried again at the next start. On macOS 13
/// a web page's store is private to the run, so there is nothing on disk to delete.
enum OwnStores {
  private static let key = "webForget"
  static func forget(_ ownId: String) {
    if !OwnRules.idOk(ownId) { return }
    var left = UserDefaults.standard.stringArray(forKey: key) ?? []
    if !left.contains(ownId) { left.append(ownId); UserDefaults.standard.set(left, forKey: key) }
    delete(ownId)
  }
  static func retry() {
    for id in UserDefaults.standard.stringArray(forKey: key) ?? [] where OwnRules.idOk(id) { delete(id) }
  }
  private static func done(_ ownId: String) {
    let left = (UserDefaults.standard.stringArray(forKey: key) ?? []).filter { $0 != ownId }
    if left.isEmpty { UserDefaults.standard.removeObject(forKey: key) } else { UserDefaults.standard.set(left, forKey: key) }
    if TestHooks.active { TestHooks.note("web sign-in \(ownId) deleted") }
  }
  private static func delete(_ ownId: String) {
    CloudPanes.dropOwn(ownId)
    CloudStores.forget("web:" + ownId)
    if #available(macOS 14.0, *) {
      let store = CloudStores.uuid(for: "web:" + ownId)
      // (a moment for the closed web views to let go of the store: WebKit refuses to delete one in use)
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        WKWebsiteDataStore.remove(forIdentifier: store) { error in      // VERIFY: the class method's labels (macOS 14)
          DispatchQueue.main.async {
            if let e = error { if TestHooks.active { TestHooks.note("web sign-in \(ownId) not deleted: \(e.localizedDescription)") }; return }
            OwnStores.done(ownId)
          }
        }
      }
    } else { done(ownId) }
  }
}

// ---------------------------------------------------------------------------------------------- the Settings blocks
/// one row of a list: its controls live as long as the panel's blocks do, so what was typed survives a repaint
private final class OwnRow {
  var id = ""
  var removed = false
  var line = NSStackView()
  var gone = NSStackView()                              // a web row marked for removal
  var name = NSTextField(), url = NSTextField(), command = NSTextField(), cwd = NSTextField()
  var rm: NSButton?, undo: NSButton?
  var tick = NSStackView()
  var tickBox: NSButton?                                // web: `forget`; program: `remote`
  var argsBox = NSScrollView()
  var argsText: NSTextView?
}

/// "Web pages on this computer" and "Programs on this computer": two folds, last under Tiles, only in a window of this
/// Mac's own deck (SettingsExtras.install). Save sends both lists whole; the deck checks them before it keeps anything.
final class OwnSettings {
  private static let maxRows = 24
  private weak var extras: SettingsExtras?
  private var webs: [OwnRow] = [], progs: [OwnRow] = []
  private let webBody = NSStackView(), progBody = NSStackView()
  private var forgetting: [String] = []                 // the removed web rows of the last payload, their tick on

  init(extras: SettingsExtras, settings s: JSONObject) {
    self.extras = extras
    for r in s.arr("webTiles").compactMap({ $0 as? JSONObject }) { webs.append(webRow(r)) }
    for r in s.arr("programTiles").compactMap({ $0 as? JSONObject }) { progs.append(programRow(r)) }
    for body in [webBody, progBody] { body.orientation = .vertical; body.alignment = .leading; body.spacing = 4 }
    paintWebs(); paintProgs()
  }

  func blocks() -> [NSView] {
    guard let e = extras else { return [] }
    return [e.fold("set-own-web", "Web pages on this computer", webBody), e.fold("set-own-prog", "Programs on this computer", progBody)]
  }

  // ---- the rows
  private func box(_ value: String, _ placeholder: String, w: CGFloat = 0) -> NSTextField {
    guard let e = extras else { return NSTextField(string: value) }
    let f = e.edit(nil, value, placeholder: placeholder, w: w)
    f.lineBreakMode = .byClipping; f.cell?.isScrollable = true
    f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    if w <= 0 { f.setContentHuggingPriority(.defaultLow, for: .horizontal) }
    return f
  }
  /// a tick with its words, taken out of the panel's own table (its id is by the row's place: paint)
  private func tick(_ text: String, _ value: Bool, tip: String) -> (NSStackView, NSButton?) {
    guard let e = extras else { return (NSStackView(), nil) }
    let row = e.checkRow(text, "own-tick", value, tip: tip)
    return (row, e.checks.removeValue(forKey: "own-tick"))
  }
  private func webRow(_ r: JSONObject) -> OwnRow {
    let row = OwnRow(); row.id = r.str("id")
    guard let e = extras else { return row }
    row.name = box(r.str("name"), "Name", w: (e.width * 0.26).rounded())
    row.url = box(r.str("url"), "https://...")
    let rm = e.smallButton("\u{00D7}", tip: "Remove this page") { [weak self, weak row] in
      guard let self = self, let row = row else { return }
      if row.id.isEmpty { self.webs.removeAll { $0 === row } } else { row.removed = true; row.tickBox?.state = .on }   // (a new row goes at once)
      self.paintWebs()
    }
    row.rm = rm
    row.line = e.hrow([row.name, row.url, rm])
    let undo = e.smallButton("undo") { [weak self, weak row] in row?.removed = false; self?.paintWebs() }
    row.undo = undo
    let shown = r.str("name").isEmpty ? r.str("url") : r.str("name")
    row.gone = e.hrow([e.label("\(shown): removed when you save", width: (e.width * 0.7).rounded()), undo])
    let t = tick("Also delete what the site stored on this computer (you are signed out there)", true,
                 tip: "Off: its files stay on this computer. A page added again gets a new sign-in and does not find them.")
    row.tick = t.0; row.tickBox = t.1
    return row
  }
  private func programRow(_ r: JSONObject) -> OwnRow {
    let row = OwnRow(); row.id = r.str("id")
    guard let e = extras else { return row }
    row.name = box(r.str("name"), "Name", w: (e.width * 0.22).rounded())
    row.command = box(r.str("command"), "Program")
    row.cwd = box(r.str("cwd"), "Folder (blank = as a terminal)", w: (e.width * 0.28).rounded())
    let rm = e.smallButton("\u{00D7}", tip: "Remove this program") { [weak self, weak row] in
      guard let self = self, let row = row else { return }
      self.progs.removeAll { $0 === row }
      self.paintProgs()
    }
    row.rm = rm
    row.line = e.hrow([row.name, row.command, row.cwd, rm])
    let sv = NSTextView.scrollableTextView()
    if let tv = sv.documentView as? NSTextView {
      tv.isRichText = false; tv.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular); tv.textColor = Theme.fg; tv.backgroundColor = Theme.rgb(0x0f0f0f)
      tv.insertionPointColor = Theme.fg; tv.isAutomaticQuoteSubstitutionEnabled = false; tv.isAutomaticDashSubstitutionEnabled = false
      tv.isAutomaticTextReplacementEnabled = false; tv.isContinuousSpellCheckingEnabled = false
      tv.string = r.arr("args").compactMap { $0 as? String }.joined(separator: "\n")
      tv.delegate = e.panel                              // Esc closes the panel, as in the other boxes
      row.argsText = tv
    }
    sv.borderType = .bezelBorder; sv.hasVerticalScroller = true
    sv.heightAnchor.constraint(equalToConstant: 3 * 17 + 10).isActive = true
    row.argsBox = sv
    let remote = (r["remote"] as? Bool) == true
    let t = tick("Also on the phone and remote desks", remote, tip: "Off: this program's tile stays on this computer's own windows.")
    row.tick = t.0; row.tickBox = t.1
    return row
  }

  // ---- painting: the rows in order; the driver's ids are by the row's place, as the Windows driver's
  private func clear(_ body: NSStackView) {
    for v in body.arrangedSubviews { body.removeArrangedSubview(v); v.removeFromSuperview() }
  }
  private func put(_ v: NSView, in body: NSStackView, wide: Bool = true) {
    body.addArrangedSubview(v)
    if wide { v.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true }
  }
  private func paintWebs() {
    guard let e = extras else { return }
    clear(webBody)
    for k in Array(e.fields.keys) where k.hasPrefix("own:w:") { e.fields[k] = nil }
    for k in Array(e.checks.keys) where k.hasPrefix("own-forget:") { e.checks[k] = nil }
    for k in Array(e.btns.keys) where k.hasPrefix("own-web-") { e.btns[k] = nil }
    for (n, row) in webs.enumerated() {
      if row.removed {
        put(row.gone, in: webBody, wide: false); put(row.tick, in: webBody)
        if let b = row.tickBox { e.checks["own-forget:\(n)"] = b }
        if let b = row.undo { e.btns["own-web-undo:\(n)"] = b }
      } else {
        put(row.line, in: webBody)
        e.fields["own:w:\(n):name"] = row.name; e.fields["own:w:\(n):url"] = row.url
        if let b = row.rm { e.btns["own-web-rm:\(n)"] = b }
      }
    }
    if webs.filter({ !$0.removed }).count < OwnSettings.maxRows {
      let add = e.smallButton("+ add a web page", id: "own-web-add") { [weak self] in
        guard let self = self else { return }
        self.webs.append(self.webRow([:])); self.paintWebs()
      }
      put(add, in: webBody, wide: false)
    }
    put(e.hint("Each page gets its own square and its own sign-in, kept on this computer (on macOS 13 you sign in again after each start). Links to other sites open in your browser. The deck puts nothing into the page and reads nothing from it."), in: webBody, wide: false)
  }
  private func paintProgs() {
    guard let e = extras else { return }
    clear(progBody)
    for k in Array(e.fields.keys) where k.hasPrefix("own:p:") { e.fields[k] = nil }
    for k in Array(e.checks.keys) where k.hasPrefix("own-remote:") { e.checks[k] = nil }
    for k in Array(e.btns.keys) where k.hasPrefix("own-prog-") { e.btns[k] = nil }
    for (n, row) in progs.enumerated() {
      put(row.line, in: progBody)
      put(row.argsBox, in: progBody)
      put(row.tick, in: progBody)
      e.fields["own:p:\(n):name"] = row.name; e.fields["own:p:\(n):command"] = row.command; e.fields["own:p:\(n):cwd"] = row.cwd
      if let b = row.tickBox { e.checks["own-remote:\(n)"] = b }
      if let b = row.rm { e.btns["own-prog-rm:\(n)"] = b }
    }
    if progs.count < OwnSettings.maxRows {
      let add = e.smallButton("+ add a program", id: "own-prog-add") { [weak self] in
        guard let self = self else { return }
        self.progs.append(self.programRow([:])); self.paintProgs()
      }
      put(add, in: progBody, wide: false)
    }
    put(e.hint("Each program gets its own square and runs in a tile, as this computer's user. Arguments go one per line, without quotes. It starts again with the deck. Do not put a password or token here: this list is kept as plain text. A change counts from the program's next start."), in: progBody, wide: false)
  }

  // ---- Save
  private func blank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  /// both lists, whole (an empty one empties it); a new row left wholly blank is no row
  func payload() -> JSONObject {
    forgetting = []
    var w: [JSONObject] = []
    for r in webs {
      if r.removed {
        if !r.id.isEmpty && r.tickBox?.state == .on { forgetting.append(r.id) }
        continue
      }
      if r.id.isEmpty && blank(r.name.stringValue) && blank(r.url.stringValue) { continue }
      w.append(["id": r.id, "name": r.name.stringValue, "url": r.url.stringValue])
    }
    var p: [JSONObject] = []
    for r in progs {
      let lines = r.argsText?.string ?? ""
      if r.id.isEmpty && blank(r.name.stringValue) && blank(r.command.stringValue) && blank(lines) && blank(r.cwd.stringValue) { continue }
      let args = lines.components(separatedBy: .newlines).filter { !$0.isEmpty }
      var o: JSONObject = ["id": r.id, "name": r.name.stringValue, "command": r.command.stringValue]
      o["args"] = args; o["cwd"] = r.cwd.stringValue; o["remote"] = r.tickBox?.state == .on
      p.append(o)
    }
    return ["webTiles": w, "programTiles": p]
  }
  /// the deck kept what was sent: the sign-ins of the removed pages go (after the meta that drops their panes)
  func saved() {
    let ids = forgetting
    forgetting = []
    if ids.isEmpty { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { for id in ids { OwnStores.forget(id) } }
  }

  /// `dump m09`
  func dumpLines() -> [String] {
    var out: [String] = []
    for (i, r) in webs.enumerated() { out.append("m09 own web \(i) id='\(r.id)' name='\(r.name.stringValue)' url='\(r.url.stringValue)' removed=\(r.removed ? 1 : 0) forget=\(r.tickBox?.state == .on ? 1 : 0)") }
    for (i, r) in progs.enumerated() {
      let args = (r.argsText?.string ?? "").replacingOccurrences(of: "\n", with: "\\n")
      out.append("m09 own program \(i) id='\(r.id)' name='\(r.name.stringValue)' command='\(r.command.stringValue)' args='\(args)' cwd='\(r.cwd.stringValue)' remote=\(r.tickBox?.state == .on ? 1 : 0)")
    }
    return out
  }
}
