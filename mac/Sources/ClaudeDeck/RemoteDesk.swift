// mac/Sources/ClaudeDeck/RemoteDesk.swift — the rules of a REMOTE desk (this Mac showing a deck that runs on another
// machine), audit package M07: the left click that reaches a mouse-tracking session, a paste nobody was at the
// keyboard for (held until Enter), a picture pasted (the FILE goes to the deck, its saved path is pasted), the grid layout
// kept on THIS machine, the deck's `layout:evict` ignored and `grid:changed` re-fitted, files dropped on a remote, the
// "phone is driving" note. LOCAL mode is this box and is unchanged: every entry point here starts with the remote test.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain). VERIFY marks what to check on the first build.
// Windows counterpart: windows/src/app.cpp — sendClickReport (5664), pasteText / heldPasteKey (4075-4125), pastePicture /
// pastePicturePath / pasteClipboardPicture (3964-4045), persistLayout (1566), onDropFiles (5508), inputRefused (1172),
// the `layout:evict` / `grid:changed` cases (1113-1135), Shell::hand (216). Rules: windows/PARITY.md "A remote keeps to itself".
// JS mirrored: renderer/desk/bridge.js (deskClickThrough, clickAsked), 20-terminals.js savePastedImage / drop, 25-layout.js onInputRefused.
import AppKit
import DeckCoreBridge

enum RemoteDesk {
  // 2026-12-08: "unattended to 30 minutes"; a held paste is dropped after 60 s without an answer
  static let unattendedSeconds: TimeInterval = 30 * 60, heldSeconds: TimeInterval = 60
  static let pictureLimit = 20 * 1024 * 1024                       // the deck's own limit (main.js savePastedImage)

  /// Called once from Registries.bootstrap() (// M07).
  static func register() {
    startedAt = Date()
    // 25-layout.js onInputRefused: typing was refused because another screen drives
    DeckEvents.on("input:refused") { c, payload in
      let reason = (payload as? JSONObject)?.str("reason") ?? ""
      let t = refusedWords(reason, meta: c.meta)
      if TestHooks.active { TestHooks.note("input refused (\(reason)): note '\(t)'") }
      c.note(t, seconds: 6)
    }
    // a paste waiting for its answer owns Enter / Esc / any other key, before every other handler (App::onKeyDown: heldPasteKey first)
    WindowKeys.register("remote-held-paste", before: "panel", heldKey)
    // Shell::hand: a key, a mouse button or the wheel in any window of this process (never the pointer moving)
    handMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { e in RemoteDesk.hand(); return e }
  }

  // ------------------------------------------------------------------ the words of "typing was refused"
  /// ui.hpp newDriverWords: a deck that speaks the claim's words says so in its meta (`remoteDesk`, a driver of office / remote,
  /// or a `sizeBy` on a tile); the others speak `main`'s.
  static func newDriverWords(_ meta: DeckMeta) -> Bool {
    if meta.raw["remoteDesk"] != nil { return true }
    let d = meta.settings.str("driver")
    if d == "office" || d == "remote" { return true }
    return meta.tiles.contains { $0.raw["sizeBy"] != nil }
  }
  /// Two sets of sentences, word for word (25-layout.js; windows app.cpp inputRefused).
  static func refusedWords(_ reason: String, meta: DeckMeta) -> String {
    if newDriverWords(meta) {
      let t = reason == "phone" ? "The phone is driving, so typing here is ignored."
        : reason == "remote" ? "The remote desk is driving this session, so typing here is ignored."
        : reason == "remote-showing" ? "The remote desk is driving this session (it is on screen there), so typing here is ignored. Hide it there, or:"
        : "The phone is driving this session (it is open on the phone), so typing here is ignored. Close it on the phone, or:"
      return t + " Click the driver button at the bottom of the sidebar to drive from this Mac."
    }
    return reason == "phone" ? "The phone is driving, so typing here is ignored. Click the green phone button at the bottom of the sidebar to switch to desk."
      : "The phone is driving this session (it is open on the phone), so typing here is ignored. Close it on the phone, or set the driver to desk with the phone button at the bottom of the sidebar."
  }

  // ------------------------------------------------------------------ a hand at this machine (Shell::hand)
  // Input comes in runs; a run ends after 5 s of nothing. For a paste: a remote nobody has been at for a while asks first.
  private static var startedAt = Date(), handAt: Date?, handRunAt: Date?, handQuiet: TimeInterval = 0
  private static var handMonitor: Any?
  static func hand() {
    let now = Date()
    if handAt == nil || now.timeIntervalSince(handAt!) > 5 { handQuiet = now.timeIntervalSince(handAt ?? startedAt); handRunAt = now }
    handAt = now
  }
  /// the driver's `idle <min>`: as if nobody had been here for that long (windows script.hpp `idle`)
  static func testIdle(minutes: Double) {
    let now = Date()
    handQuiet = minutes * 60; handRunAt = now; handAt = now
    TestHooks.note("idle: as if nobody had been here for \(Int(minutes)) min")
  }

  // ------------------------------------------------------------------ the clipboard (a test reads its own, as the Windows `clip` / `clipfile` steps)
  static var fakeText = "", fakeFiles: [String] = []
  private static func clipboardText() -> String {
    if TestHooks.active { return fakeText }
    return NSPasteboard.general.string(forType: .string) ?? ""
  }
  /// files copied in Finder (public.file-url), full paths, at most 64
  private static func clipboardFiles() -> [String] {
    if TestHooks.active { return fakeFiles }
    let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    return urls.prefix(64).map { $0.path }
  }
  /// a picture on the clipboard (a screenshot to the clipboard is PNG or TIFF), as PNG bytes; nil = none
  private static func clipboardPNG() -> Data? {
    if TestHooks.active { return nil }
    let pb = NSPasteboard.general
    if let d = pb.data(forType: .png), !d.isEmpty { return d }
    if let t = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: t), let png = rep.representation(using: .png, properties: [:]) { return png }
    return nil
  }

  // ------------------------------------------------------------------ paste (App::paste)
  /// Cmd+V, the Edit menu's Paste and a right click, in REMOTE mode. THIS machine's clipboard text, as xterm's paste sends it. No
  /// text (empty, or only a picture or files): a picture goes to the deck. Never the key itself (0x16): the session would read the
  /// clipboard of the DECK's machine, not this one's.
  static func paste(_ c: DeckWindowController, _ id: String) {
    guard !c.conn.isLocal, c.panes[id] != nil else { return }
    var t = clipboardText()
    let files = clipboardFiles()
    // Finder puts the file's NAME on the clipboard as text beside the file itself: that is not text to paste
    if !files.isEmpty, t.isEmpty || t == files.map({ ($0 as NSString).lastPathComponent }).joined(separator: "\n") { t = "" }
    if t.isEmpty {
      if pasteClipboardPicture(c, id, files: files) { return }
      if TestHooks.active { TestHooks.note("paste: no text on this machine's clipboard, nothing sent (remote)") }
      c.note("Nothing to paste: the clipboard holds no text.", seconds: 3.5)
      return
    }
    if pastePicturePath(c, id, t) { return }
    pasteText(c, id, t)
  }
  static func bracketed(_ c: DeckWindowController, _ id: String) -> Bool { (c.panes[id]?.state.bracketed_paste ?? 0) != 0 }

  /// REMOTE, a paste with no text: a picture (a snip) or ONE picture file copied in Finder goes to the deck. Other files: the note
  /// says what can be pasted - never this machine's path, which the session on the deck's machine cannot open. false = nothing on
  /// the clipboard to take (the caller's "Nothing to paste").
  private static func pasteClipboardPicture(_ c: DeckWindowController, _ id: String, files: [String]) -> Bool {
    if let png = clipboardPNG() { pastePicture(c, id, png, mime: "image/png"); return true }
    if files.isEmpty { return false }
    if files.count == 1, pastePicturePath(c, id, files[0], copiedFile: true) { return true }
    if TestHooks.active { TestHooks.note("paste: \(files.count) copied file(s), not one picture file: nothing sent") }
    c.note("Only one picture file (png, jpeg, gif or webp) can be pasted here.", seconds: 4)
    return true
  }

  /// A picture pasted (the owner's list, 2026-11-19, item 6). The session's Claude Code cannot read THIS machine's clipboard, so the
  /// picture goes to the deck (`pasteImage [id, base64, mime]`: the deck saves it and answers its path) and THAT path is pasted;
  /// Claude Code takes a pasted image path as the picture. A deck from before the action says "unknown action".
  static func pastePicture(_ c: DeckWindowController, _ id: String, _ data: Data, mime: String) {
    if data.count > pictureLimit { c.note("The picture is over 20 MB: not sent.", seconds: 3.5); return }
    c.note("Sending the picture\u{2026}", seconds: 2.5)
    if TestHooks.active { TestHooks.note("paste: a picture (\(data.count) bytes, \(mime)) sent to the deck") }
    c.conn.call("pasteImage", [id, data.base64EncodedString(), mime]) { [weak c] r in
      guard let c = c else { return }
      switch r {
      case .failure(let e):
        // app.cpp pastePicture / 20-terminals.js deskPastePicture (parity A7): "The picture was not taken: <why>", or that the deck
        // needs its next restart
        let said = e.message.contains("unknown action") ? "This deck cannot take pictures yet: it needs its next restart." : "The picture was not taken: " + e.message
        if TestHooks.active { TestHooks.note("paste: the picture was refused: \(e.message) (note '\(said)')") }
        c.note(said, seconds: 4.5)
      case .success(let v):
        guard c.panes[id] != nil, let path = v as? String else { return }
        if TestHooks.active { TestHooks.note("paste: the deck saved it as \(path); that path pasted (note 'Picture pasted')") }
        c.areaSend(id, TerminalKeys.paste(path, bracketed: RemoteDesk.bracketed(c, id)), realKey: true)
        c.note("Picture pasted", seconds: 2.5)                                // (as the browser desk says it, once the path went in)
      }
    }
  }

  private static let pictureMimes = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp"]
  /// REMOTE: text that is only the path of a picture file on THIS machine (2026-11-24: his macro pastes the newest screenshot's
  /// path, which Claude Code on the same machine takes as the picture). The session's Claude Code is on the deck's machine, where
  /// that path is nothing, so the FILE goes the way a pasted picture does and the deck's saved path is pasted instead. One line,
  /// absolute, quotes allowed (and a Terminal-style backslash before a space), png / jpeg / gif / webp, a file that is there; anything
  /// else stays text. true = taken.
  static func pastePicturePath(_ c: DeckWindowController, _ id: String, _ text: String, copiedFile: Bool = false) -> Bool {
    guard !c.conn.isLocal else { return false }
    var p = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if p.count >= 2, let f = p.first, let l = p.last, f == l, f == "\"" || f == "'" { p = String(p.dropFirst().dropLast()) }
    p = p.replacingOccurrences(of: "\\ ", with: " ")
    guard p.count >= 4, p.count <= 1024, !p.contains("\n"), !p.contains("\r"), !p.contains("\""), p.hasPrefix("/") else { return false }
    guard let mime = pictureMimes[(p as NSString).pathExtension.lowercased()] else { return false }
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: p, isDirectory: &isDir), !isDir.boolValue else { return false }
    let size = ((try? FileManager.default.attributesOfItem(atPath: p))?[.size] as? NSNumber)?.intValue ?? 0
    guard size > 0 else { return false }
    if TestHooks.active { TestHooks.note("paste: the \(copiedFile ? "copied file" : "text") is a picture on this machine (\((p as NSString).lastPathComponent)): its file goes, not the path") }
    if size > pictureLimit { c.note("The picture is over 20 MB: not sent.", seconds: 3.5); return true }
    guard let data = FileManager.default.contents(atPath: p), data.count == size else { return false }
    pastePicture(c, id, data, mime: mime)
    return true
  }

  // ---- A paste into a session from a REMOTE nobody has been at (2026-12-08). A prompt written the night before for the home
  // machine's own session went into the office deck's On-call Desk from the home remote, with nobody there: a remote left open types
  // whatever is pasted into a live session on the deck's machine. So: when the first thing in more than 30 minutes is a paste of
  // more than one line, it is HELD and the pane asks. Enter pastes it; Esc, any other key or 60 s drops it. "First thing" = within
  // 3 s of the start of a run of input (hand): somebody who clicks the window, reads and then pastes is not asked. A paste while one
  // is held is dropped (a macro's own second paste, a newline). LOCAL never asks: its clipboard is the deck's machine's.
  private struct Held { weak var controller: DeckWindowController?; let id: String, text: String; let until: Date }
  private static var held: Held?
  /// a paste of this window waits for its answer (Enter / Esc): the Shift tap stands still meanwhile (app.cpp shiftTapFlags heldPaste)
  static func pasteWaiting(_ c: DeckWindowController) -> Bool {
    guard let h = held, h.controller === c else { return false }
    return Date() < h.until
  }

  static func pasteLines(_ t: String) -> Int {
    let s = Array(t.unicodeScalars)
    var ends = 0, i = 0
    while i < s.count {
      if s[i] == "\r" || s[i] == "\n" {
        if s[i] == "\r", i + 1 < s.count, s[i + 1] == "\n" { i += 1 }
        if i + 1 < s.count { ends += 1 }
      }
      i += 1
    }
    return s.isEmpty ? 0 : ends + 1
  }

  static func pasteText(_ c: DeckWindowController, _ id: String, _ t: String) {
    guard let pane = c.panes[id], !t.isEmpty else { return }
    let now = Date()
    if let h = held, now >= h.until { dropHeld("60 s without an answer") }
    if held != nil { log("paste: another paste while one waits for its answer: dropped"); return }
    let lines = pasteLines(t)
    if lines > 1, handQuiet >= unattendedSeconds, let run = handRunAt, now.timeIntervalSince(run) <= 3 {
      held = Held(controller: c, id: id, text: t, until: now.addingTimeInterval(heldSeconds))
      let title = c.meta.tile(id)?.displayTitle ?? id
      let mins = Int(handQuiet / 60)
      let quiet = mins >= 120 ? "\(mins / 60) hours" : "\(mins) minutes"
      log("paste: held - \(lines) lines (\(t.unicodeScalars.count) characters) for \"\(title)\" after \(quiet) without a key or a click here; Enter pastes, Esc drops")
      let say = "Paste \(lines) lines into \(title)? Nobody has used this window for \(quiet). Enter pastes it, Esc drops it."
      if TestHooks.active { TestHooks.note("note \(say)") }
      c.note(say, seconds: heldSeconds)
      return
    }
    c.areaSend(id, TerminalKeys.paste(t, bracketed: pane.state.bracketed_paste != 0), realKey: true)
  }
  private static func dropHeld(_ why: String) {
    guard let h = held else { return }
    held = nil
    log("paste: the held paste was dropped (\(why))")
    h.controller?.note("Not pasted.", seconds: 2)
  }
  /// a key while a paste is held. Enter pastes it; Esc drops it (and is the answer); any other key drops it and goes on to its own
  /// handler. A paste key is not an answer: the new paste is dropped where it is made (pasteText) and this one goes on waiting.
  static func heldKey(_ k: WindowKeyContext) -> WindowKeyResult {
    guard let h = held else { return .pass }
    guard let c = h.controller, c === k.controller else { if h.controller == nil { held = nil }; return .pass }
    if Date() >= h.until { dropHeld("60 s without an answer"); return .pass }
    let code = k.event.keyCode, f = k.flags
    if code == 9 && f.contains(.command) { return .pass }                      // Cmd+V (the Mac's paste; Ctrl+V and Shift+Insert are not Mac pastes)
    if code == 36 || code == 76 {                                              // Return / keypad Enter
      held = nil
      c.area.setNote(nil)
      if c.panes[h.id] != nil {
        log("paste: the held paste went in (Enter)")
        c.areaSend(h.id, TerminalKeys.paste(h.text, bracketed: bracketed(c, h.id)), realKey: true)
      }
      return .taken
    }
    dropHeld(code == 53 ? "Esc" : "another key")
    return code == 53 ? .taken : .pass
  }
  private static func log(_ s: String) { if TestHooks.active { TestHooks.note(s) } }

  // ------------------------------------------------------------------ the grid layout kept on THIS machine (App::persistLayout)
  // No `layout` frame goes to a remote deck (the deck's takeLayout would take the session out of the pane it has in the office
  // window: "a session shows in one window at a time" is a rule of one box), no `leaving` either: db_conn_layout / db_conn_leaving
  // send nothing on a remote connection (the bridge: 0). The layout is kept here, per deck: { tileId: [cells] } under host:port,
  // restored after deskInit (what is no longer a session of the deck is dropped by the window's own prune).
  static func layoutKey(_ c: DeckWindowController) -> String? {
    guard !c.conn.isLocal, let l = c.conn.remoteLink else { return nil }
    return "\(l.host):\(l.port ?? 0)"
  }
  /// DeckWindowController.init: a remote's connection tells this where its layout goes after every change
  static func attach(_ c: DeckWindowController) {
    guard !c.conn.isLocal else { return }
    c.conn.layoutKept = { [weak c] _ in if let c = c { persist(c) } }
  }
  static func persist(_ c: DeckWindowController) {
    guard let key = layoutKey(c) else { return }
    var o: JSONObject = [:]
    for id in c.layout.ids { o[id] = c.layout.cells(of: id) }
    let text = JSON.text(o)
    if TestHooks.active { TestHooks.note("own layout kept (not sent) \(text)") }
    Store.set(key, text)
  }
  /// after deskInit's own `layout.load`: a remote ignores what the deck answers and takes its own
  static func restore(_ c: DeckWindowController) {
    guard let key = layoutKey(c) else { return }
    c.layout.clear()
    guard let text = Store.get(key), JSON.parse(text) is JSONObject else { return }
    c.layout.load(json: text)      // VERIFY: db_layout_load_json takes { tileId: [cells] } (deskInit's own `layout` has that shape)
    if TestHooks.active { TestHooks.note("own layout restored \(text)") }
  }
  /// `grid:changed` on a remote: the SHAPE is the deck's; the layout is this machine's own - what still fits the new shape stays where
  /// it is, the rest leaves the grid (the zoom ends)
  static func regrid(_ c: DeckWindowController, rows: Int, cols: Int) {
    let before = c.layout.ids.map { ($0, c.layout.cells(of: $0)) }
    c.layout.clear(); c.layout.regrid(rows: rows, cols: cols); c.zoomed = nil
    let n = rows * cols
    for (id, cells) in before where c.meta.tile(id) != nil {
      let kept = cells.filter { $0 >= 1 && $0 <= n }
      if !kept.isEmpty { c.layout.place(id, cells: kept) }     // VERIFY: place legalises a rectangle that lost cells to the new shape (R1)
    }
    persist(c)
    c.relayout()
  }

  /// per-deck storage: UserDefaults (`remoteLayouts`: host:port -> JSON text); a driven run uses a file in its fake HOME instead, so
  /// two runs share a layout only when they are given the same --home (and no run touches the runner's own preferences)
  private enum Store {
    static var file: String? { TestHooks.active ? ((ProcessInfo.processInfo.environment["HOME"] ?? "/tmp") as NSString).appendingPathComponent("remote-layouts.json") : nil }
    static func all() -> [String: String] {
      if let f = file { return ((FileManager.default.contents(atPath: f)).flatMap { JSON.parse(String(decoding: $0, as: UTF8.self)) } as? [String: String]) ?? [:] }
      return UserDefaults.standard.dictionary(forKey: "remoteLayouts") as? [String: String] ?? [:]
    }
    static func get(_ key: String) -> String? { all()[key] }
    static func set(_ key: String, _ text: String) {
      var a = all()
      if a[key] == text { return }
      a[key] = text
      if let f = file { try? Data(JSON.text(a).utf8).write(to: URL(fileURLWithPath: f)) } else { UserDefaults.standard.set(a, forKey: "remoteLayouts") }
    }
  }
}

// ---------------------------------------------------------------------------------------------- the window's side (TerminalAreaDelegate)
extension DeckWindowController {
  /// A left click over a session that tracks the mouse (Claude Code's rating, yes / no and choice prompts): ONE SGR press and its
  /// release at the press's cell, sent on the release. R8 narrowed for a click (2026-11-19: "clicks in the remote don't work")
  /// - HIS CALL, flagged. The gate is the wheel's: the deck's meta says `mouseOn` and `sgrMouse` (a meta that carries neither word
  /// leaves it to this pane's own modes), the tile awake; the bridge adds that this pane's terminal tracks the mouse in SGR. A
  /// drag stays this machine's selection, the right button copy / paste, Shift+click extends: the view only calls this for a
  /// press and release on one cell with no selection made.
  func areaRemoteClick(_ id: String, px: Double, py: Double, cellW: Double, cellH: Double, ctrl: Bool, alt: Bool) {
    guard !conn.isLocal, let t = meta.tile(id), let pane = panes[id] else { return }
    let said = t.raw["mouseOn"] != nil || t.raw["sgrMouse"] != nil
    let wants = !t.asleep && !(said && !(t.mouseOn && t.sgrMouse))
    guard wants, conn.click(id, term: pane.term, x: px, y: py, cellW: cellW, cellH: cellH, ctrl: ctrl, alt: alt, deckWants: wants) else { return }
    // a real click: the tile is no longer fresh (Shell: noteInput -> userInput, at most every 5 s)
    let now = Date().timeIntervalSinceReferenceDate
    if pane.inputNotedAt == 0 || now - pane.inputNotedAt > 5 { pane.inputNotedAt = now; conn.fire("userInput", [id]) }
  }
  /// Cmd+V / Edit > Paste / a right click, REMOTE
  func areaPasteRemote(_ id: String) { RemoteDesk.paste(self, id) }
}
