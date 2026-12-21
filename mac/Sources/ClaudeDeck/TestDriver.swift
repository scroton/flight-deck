// mac/Sources/ClaudeDeck/TestDriver.swift — the test driver of `ClaudeDeck --do "<steps>" --shot <png> …`: runs a script
// against the real window through the same handlers a hand reaches (mouse events built and handed to the window, key
// events through the app's own key monitor and then the window), writes pictures and a log `<png>.log.txt`, exits.
// The step words are those of windows/src/script.hpp, so one test list can read for both shells.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain). Documented in mac/Tests/TESTDRIVER.md.
// Windows counterpart: App::runStep / execStep / dumpZones in windows/src/app.cpp, windows/test/shell.ps1.
//
// Everything here does nothing in a normal run: `TestHooks.active` is set only when AppDelegate's options say `driven`
// (--do or --shot), and every hook in the other files is behind it.
// One door is open in a normal run started with `--debug`: the debug port's `/do` (DebugPort.swift) runs its steps through
// this file's own step runner (`exec`), on a driver of its own that writes no log file and never ends the run, and answers
// with the lines they logged. `TestHooks.active` stays off for it: see "the debug port's /do" at the end of this file.
import AppKit
import DeckCoreBridge

// ---------------------------------------------------------------------------------------------- zones
/// One thing a person could click, in the window's CONTENT coordinates, y down (like the Windows shell's zones).
struct TestZone {
  let kind: String, id: String, label: String, arg: String
  let frame: CGRect
  let activate: (() -> Void)?        // set where a synthetic click cannot work (an NSButton / NSTableView tracks in a loop; a menu row)
  init(_ kind: String, _ id: String, label: String = "", arg: String = "", frame: CGRect = .zero, activate: (() -> Void)? = nil) {
    self.kind = kind; self.id = id; self.label = label; self.arg = arg; self.frame = frame; self.activate = activate
  }
  /// a tile: its title line (the middle of a tall row may be a button), as the Windows driver does
  var center: CGPoint { CGPoint(x: frame.midX, y: kind == "tile" ? min(frame.minY + 13, frame.midY) : frame.midY) }
}

protocol TestZoneProviding { func testZones() -> [TestZone] }

extension NSView {
  /// `r` (in this view's coordinates) as the driver reports it: the window's content view, y down
  func testFrame(_ r: CGRect) -> CGRect {
    guard let cv = window?.contentView else { return r }
    let c = cv.convert(r, from: self)
    return cv.isFlipped ? c : CGRect(x: c.minX, y: cv.bounds.height - c.maxY, width: c.width, height: c.height)
  }
}

// ---------------------------------------------------------------------------------------------- the hooks the other files call
enum TestHooks {
  static var active = false
  static var lastMenu: NSMenu?                  // the menu the last right-click WOULD have popped up (never popped in a test: tracking blocks the run loop)
  static var calls: [String] = []
  static var inputCount = 0
  static var metaSeen = false
  static var onMeta: (() -> Void)?
  // M06: meta the driver makes up (`faketile`, `fakeset`, `fakeusage`); put on top of every real meta as it arrives, so a periodic meta does not wipe it
  static var fakeTiles: [JSONObject] = [], fakeSettings: JSONObject = [:], fakeUsage: JSONObject = [:]
  static var reapplyFakes: (() -> Void)?
  // `faketile` / `fakeset` (windows/src/app.cpp fakeTile / fakeMeta): fields laid over EVERY meta the window applies, so a fake
  // state survives the deck's next snapshot. Only ever set by the driver.
  static var fakeTile: [String: JSONObject] = [:]       // tile id -> fields
  static var fakeMeta: JSONObject = [:]                 // `key` or `section.key` -> value
  static func overlaid(_ m: JSONObject) -> JSONObject {
    if !active || (fakeTile.isEmpty && fakeMeta.isEmpty && fakeTiles.isEmpty && fakeSettings.isEmpty && fakeUsage.isEmpty) { return m }
    var out = m
    // the made-up tiles first (`addtile`: by id, in place of a real one), laid over the meta BEFORE the window applies it.
    // They used to be put back after each real meta, so a real meta dropped the tile and the next step brought it back: its
    // pane went and came, and attached twice (2026-12-11, the public runs: m18-trust-* counted one resize too many).
    var tiles = m.arr("tiles")
    for f in fakeTiles {
      if let i = tiles.firstIndex(where: { ($0 as? JSONObject)?.str("id") == f.str("id") }) { tiles[i] = f } else { tiles.append(f) }
    }
    out["tiles"] = tiles.map { t -> Any in
      guard var o = t as? JSONObject, let f = fakeTile[o.str("id")] else { return t }
      for (k, v) in f { o[k] = v }
      return o
    }
    if !fakeSettings.isEmpty { var st = out.obj("settings"); for (k, v) in fakeSettings { st[k] = v }; out["settings"] = st }
    if !fakeUsage.isEmpty { var us = out.obj("usage"); for (k, v) in fakeUsage { us[k] = v }; out["usage"] = us }
    for (k, v) in fakeMeta {
      if let dot = k.firstIndex(of: ".") { let a = String(k[..<dot]); var o = out.obj(a); o[String(k[k.index(after: dot)...])] = v; out[a] = o } else { out[k] = v }
    }
    return out
  }

  /// NSMenu.popUpContextMenu in a real run; kept for the `menu` step in a driven one
  static func pop(_ menu: NSMenu, with event: NSEvent, for view: NSView) {
    if active { lastMenu = menu } else { NSMenu.popUpContextMenu(menu, with: event, for: view) }
  }
  static func note(_ s: String) { if calls.count < 5000 { calls.append(s) } }
  static func noteInput(_ id: String, _ bytes: [UInt8]) { inputCount += 1; note("input \(id) \(escaped(bytes))") }
  static func metaApplied() {
    if metaSeen { return }                        // (the made-up tiles, settings and usage ride on every meta: overlaid above)
    metaSeen = true
    onMeta?()
  }
  static func escaped(_ bytes: [UInt8]) -> String {
    var s = ""
    for b in bytes {
      switch b {
      case 0x1b: s += "\\e"
      case 0x0d: s += "\\r"
      case 0x0a: s += "\\n"
      case 0x20..<0x7f: s += String(UnicodeScalar(b))
      default: s += String(format: "\\x%02x", b)
      }
    }
    return s
  }
  /// the last menu's rows as zones (no frame: a menu is never on screen in a test); a submenu's rows follow it, id = the index path
  static func menuZones() -> [TestZone] {
    guard let m = lastMenu else { return [] }
    var out: [TestZone] = []
    func walk(_ menu: NSMenu, _ path: String, _ parent: String) {
      for (i, item) in menu.items.enumerated() where !item.isSeparatorItem {
        let id = path.isEmpty ? String(i) : "\(path).\(i)"
        if let sub = item.submenu { walk(sub, id, item.title); continue }
        out.append(TestZone("menu-row", id, label: item.title, arg: parent + (item.isEnabled ? "" : " [disabled]"), activate: { TestHooks.run(item) }))
      }
    }
    walk(m, "", "")
    return out
  }
  static func run(_ item: NSMenuItem) {
    guard item.isEnabled, let action = item.action else { return }
    NSApp.sendAction(action, to: item.target, from: item)
  }
}

// ---------------------------------------------------------------------------------------------- the driver
private struct TestError: Error { let message: String; init(_ m: String) { message = m } }
private struct Step { var cmd = "", rest = "", args: [String] = [] }

/// A driven run's window: AppKit keeps a titled window inside the screen's height; a test asks for 1400 x 900 on whatever
/// screen the runner has, and reads its pictures offscreen, so the window may hang off the bottom.
final class TestWindow: NSWindow {
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Steps and dumps a PACKAGE adds from its own file, so this file is not edited by two packages at once (2026-12-10:
/// five packages each added cases to the switches below and every merge collided there).
///   TestSteps.step { cmd, rest, args, win in            // nil = not mine; true = done; false = it failed (say why with TestDriver.log)
///     guard cmd == "m08pick" else { return nil }
///     ...; return true }
///   TestSteps.dump { what, win in what == "providers" ? ["provider claude accounts=2", ...] : nil }
/// Give every new step and dump a name no other package would pick (its package id in front is the easy way).
enum TestSteps {
  typealias StepFn = (_ cmd: String, _ rest: String, _ args: [String], _ win: DeckWindowController) -> Bool?
  typealias DumpFn = (_ what: String, _ win: DeckWindowController) -> [String]?
  static var steps: [StepFn] = [], dumps: [DumpFn] = []
  static func step(_ f: @escaping StepFn) { steps.append(f) }
  static func dump(_ f: @escaping DumpFn) { dumps.append(f) }
}

final class TestDriver {
  private(set) static var shared: TestDriver?
  private static var logPath = ""
  // the debug port's /do (the extension at the end of this file): what its steps say while one runs (nil = none runs), and its driver
  private static var debugOut: String?
  private static var portDriver: TestDriver?

  private let app: AppDelegate
  private let options: LaunchOptions
  private let steps: [Step]
  private let base: String                          // the png path the log is named after
  private var at = 0, failed = 0, executed = 0
  private var started = false, finished = false, closed = false
  private var eventNo = 100
  // set only on the driver a /do of the debug port makes (init(debugPortOf:steps:)): when it began and who takes the answer
  private var forDebugPort = false
  private var portRun: (since: Date, done: (String) -> Void)?

  // ---- before anything else (AppDelegate.applicationDidFinishLaunching, first line)
  static func prepare(_ o: LaunchOptions) {
    TestHooks.active = true
    // --shell: the core reads $SHELL for the shell tile's program (core/deck/platform.cpp shellCommand); with a test run's
    // login_environment = 0 the children get this process's own environment, so setting it here is enough
    // VERIFY: DeckMacSeams' Env.get reads the process environment when login_environment is 0 (PosixSeams.cpp), so this reaches the core
    if !o.shell.isEmpty { setenv("SHELL", o.shell, 1) }
    // --home: the deck's accounts (DBOptions.home) AND the HOME the shells and Foundation see, so a run never touches the runner's own
    // VERIFY: setting HOME this early moves NSHomeDirectory() / UserDefaults too (it should, for an unsandboxed app); if not, only the shells see it
    if !o.home.isEmpty { setenv("HOME", o.home, 1) }
    NSSetUncaughtExceptionHandler { e in
      TestDriver.log("UNCAUGHT EXCEPTION \(e.name.rawValue): \(e.reason ?? "") @ \(e.callStackSymbols.prefix(14).joined(separator: " | "))")
    }
  }
  static func begin(app: AppDelegate, options: LaunchOptions) {
    let d = TestDriver(app: app, options: options)
    shared = d
    d.start()
  }

  private init(app: AppDelegate, options: LaunchOptions) {
    self.app = app; self.options = options
    steps = TestDriver.parse(options.doSteps ?? "")
    base = options.shot.isEmpty ? (NSTemporaryDirectory() as NSString).appendingPathComponent("deck-test.png") : options.shot
    TestDriver.logPath = base + ".log.txt"
    try? FileManager.default.createDirectory(atPath: (base as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: TestDriver.logPath, contents: nil)          // a fresh log
  }
  /// the debug port's driver (DebugPort.swift, `/do`): these steps against the first window, in a run that need not be a test.
  /// It touches no log file (what its steps say is caught in `debugOut`), sets no hooks and never ends the run. A picture is
  /// taken offscreen unless the run was started with `--shot-mode screencapture`: screencapture in a real run would make macOS
  /// ask this person for the Screen Recording permission.
  private init(debugPortOf app: AppDelegate, steps: [Step]) {
    var o = app.options
    if o.shotMode == "auto" { o.shotMode = "offscreen" }
    self.app = app; options = o; self.steps = steps
    base = (NSTemporaryDirectory() as NSString).appendingPathComponent("deck-test.png")
    forDebugPort = true
  }

  // ---- the log
  static func log(_ s: String) {
    if let n = debugOut?.utf8.count, n < 8 << 20 { debugOut?.append(s + "\n") }     // a /do of the debug port answers with what its steps said
    guard !logPath.isEmpty else { return }
    if let h = FileHandle(forWritingAtPath: logPath) {
      h.seekToEndOfFile(); h.write(Data((s + "\n").utf8)); try? h.close()
    }
    FileHandle.standardError.write(Data(("[test] " + s + "\n").utf8))
  }
  private func log(_ s: String) { TestDriver.log(s) }
  private func fail(_ s: String) { failed += 1; log(s) }

  // ---- the script (windows/src/script.hpp parseScript: steps by `;`, words by spaces, 'quoted words' may hold spaces)
  private static func parse(_ src: String) -> [Step] {
    var out: [Step] = []
    for raw in src.split(separator: ";", omittingEmptySubsequences: true) {
      let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if s.isEmpty { continue }
      var st = Step()
      if let sp = s.firstIndex(of: " ") { st.cmd = String(s[..<sp]); st.rest = String(s[s.index(after: sp)...]) } else { st.cmd = s }
      let r = st.rest
      var i = r.startIndex
      while i < r.endIndex {
        if r[i] == " " { i = r.index(after: i); continue }
        if r[i] == "'" {
          let from = r.index(after: i)
          let j = r[from...].firstIndex(of: "'") ?? r.endIndex
          st.args.append(String(r[from..<j]))
          i = j < r.endIndex ? r.index(after: j) : r.endIndex
          continue
        }
        let j = r[i...].firstIndex(of: " ") ?? r.endIndex
        st.args.append(String(r[i..<j])); i = j
      }
      out.append(st)
    }
    return out
  }

  // ---- start: the window, the size, then the steps once the first meta has had `--after` ms to settle
  private var win: DeckWindowController { app.testWindows[0] }
  private func start() {
    log("test driver: steps=\(steps.count) size=\(Int(options.size.width))x\(Int(options.size.height)) after=\(options.afterMs) shot-mode=\(options.shotMode) shot=\(options.shot.isEmpty ? "-" : options.shot) home=\(options.home.isEmpty ? "-" : options.home) shell=\(options.shell.isEmpty ? "-" : options.shell) state-dir=\(options.stateDir.isEmpty ? "-" : options.stateDir)")
    guard let w = app.testWindows.first else { fail("NO WINDOW: the deck opened none"); finish(); return }
    w.window.setContentSize(options.size)
    w.window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    let go: () -> Void = { [weak self] in
      guard let me = self, !me.started else { return }
      me.started = true
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(me.options.afterMs)) { me.next() }
    }
    TestHooks.onMeta = go
    if TestHooks.metaSeen { go() }
    // no meta ever: say so and run anyway; and a hard stop, whatever a step does (the runner's own alarm is 60 s)
    DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in if let me = self, !me.started { me.log("NO META in 20 s; running the steps anyway"); go() } }
    DispatchQueue.main.asyncAfter(deadline: .now() + 50) { [weak self] in if let me = self, !me.finished { me.fail("TIMEOUT: 50 s"); me.finish() } }
  }

  private func next() {
    if finished { return }
    if at >= steps.count { finish(); return }
    let s = steps[at]; at += 1; executed += 1
    var delay = 120
    do { delay = try exec(s) } catch let e as TestError { fail("ERROR \(s.cmd): \(e.message)") } catch { fail("ERROR \(s.cmd): \(error)") }
    if finished { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) { [weak self] in self?.next() }
  }
  private func finish() {
    if finished || forDebugPort { return }                       // (the debug port's driver never ends the run)
    finished = true
    if !options.shot.isEmpty && !closed && !app.testWindows.isEmpty { do { try takeShot(options.shot) } catch { fail("ERROR final shot: \(error)") } }
    log("DONE steps=\(executed) failed=\(failed)")
    app.testFinish(code: failed > 0 ? 1 : 0)
  }

  // ---------------------------------------------------------------------------------------------- the steps
  private func num(_ s: Step, _ i: Int) -> Double { i < s.args.count ? (Double(s.args[i]) ?? 0) : 0 }
  private func exec(_ s: Step) throws -> Int {
    switch s.cmd {
    case "wait": return max(0, Int(num(s, 0)))
    case "click", "dbl", "rclick", "move":
      guard s.args.count >= 2, Double(s.args[0]) != nil, Double(s.args[1]) != nil else { fail("BAD STEP: \(s.cmd) \(s.rest)"); return 120 }
      try mouse(s.cmd, CGPoint(x: num(s, 0), y: num(s, 1)))
    case "zone", "dzone", "rzone":
      guard let z = findZone(s.args) else { fail("NO ZONE: \(s.cmd) \(s.rest)"); return 120 }
      if s.cmd == "zone", let a = z.activate { a() } else { try mouse(s.cmd == "zone" ? "click" : (s.cmd == "dzone" ? "dbl" : "rclick"), z.center) }
    case "menu": try menuStep(s.rest)
    case "key", "keyup", "tap":
      guard let k = KeySpec(s.rest) else { fail("NO KEY: \(s.rest)"); return 120 }
      if s.cmd != "keyup" { try deliver(k.event(.keyDown, win.window)) }
      if s.cmd != "key" { try deliver(k.event(.keyUp, win.window)) }
    case "text": try typeText(s.rest)
    case "sel":
      if let id = tileId(forTitle: s.rest) { win.testActivate(id) } else { fail("NO TILE: \(s.rest)") }
    case "shot":
      guard !s.rest.isEmpty else { fail("BAD STEP: shot needs a name"); return 120 }
      try takeShot(((base as NSString).deletingLastPathComponent as NSString).appendingPathComponent("n-\(s.rest).png"))
    case "dump": dump(s.rest)
    case "size":
      guard s.args.count >= 2 else { fail("BAD STEP: size <w> <h>"); return 120 }
      win.window.setContentSize(NSSize(width: num(s, 0), height: num(s, 1)))
      return 300
    case "call": callStep(s)
    case "addtile", "fakesetting", "fakeusage": fakeStep(s)               // M06: a made-up tile, a setting, an account's usage (faketile / fakeset below are the Windows driver's words)
    case "anim": animStep(s)                                              // M06
    case "feed":
      if !win.testFeed(Array(unescape(s.rest).utf8)) { fail("NO PANE: feed (nothing selected, or its pane is not on screen)") }
    case "refeed":                                                   // as `feed`, but as a REPLAY of old output (0.9.2, ProgramCopy)
      if !win.testFeed(Array(unescape(s.rest).utf8), replay: true) { fail("NO PANE: refeed (nothing selected, or its pane is not on screen)") }
    case "faketile", "fakeset":                                     // faketile <field> <json> (selected tile) | fakeset <key|section.key> <json>
      guard let key = s.args.first, let sp = s.rest.firstIndex(of: " "),
            let v = JSON.parse(String(s.rest[s.rest.index(after: sp)...]).replacingOccurrences(of: "'", with: "\"")) else { fail("BAD \(s.cmd.uppercased()): \(s.rest)"); return 120 }
      if s.cmd == "faketile" {
        guard let id = win.testSelected else { fail("NO TILE: faketile (nothing selected)"); return 120 }
        TestHooks.fakeTile[id, default: [:]][key] = v
      } else { TestHooks.fakeMeta[key] = v }
      win.connection(win.conn, meta: win.testMeta.raw)             // apply at once (the overlay is applied inside); VERIFY: connection(_:meta:) is internal
      return 300
    case "close":
      log("close: the window's own close, as the red button does; the run ends here")
      closed = true
      win.window.performClose(nil)
      finish()
    // ---- M07 (RemoteDesk.swift): the remote desk's rules. A test reads its own clipboard, as the Windows `clip` / `clipfile` / `idle` / `event` steps do
    case "idle":                                                     // idle <minutes>: as if nobody had used this machine for that long (the held paste's clock)
      RemoteDesk.testIdle(minutes: num(s, 0))
    case "clip":                                                     // clip <text> (\n, \r, \s ...): what a paste reads (M07); `clip` alone empties it;
      if s.rest == "clear" { TerminalSelection.pasteboard.clearContents(); RemoteDesk.fakeText = ""; log("clip cleared") }   // `clip clear`: also what a copy wrote (M03)
      else { RemoteDesk.fakeText = unescape(s.rest) }
    case "clipfile": RemoteDesk.fakeFiles = s.rest.split(separator: "|").map { String($0) }     // clipfile <path>|<path>: files "copied in Finder"; alone = none
    case "paste": win.testArea.paste(nil)                            // Cmd+V's action, as the Edit menu sends it
    case "event":                                                    // event <name> [<json, ' for ", $sel = the selected tile>]: a deck event as the core sends it (DeckEvents)
      guard let name = s.args.first, !name.isEmpty else { fail("BAD STEP: event <name> [json]"); return 120 }
      var payload: Any?
      if let sp = s.rest.firstIndex(of: " ") { payload = JSON.parse(String(s.rest[s.rest.index(after: sp)...]).replacingOccurrences(of: "'", with: "\"").replacingOccurrences(of: "$sel", with: win.testSelected ?? "")) }
      DeckEvents.dispatch(name, payload: payload, from: win)
    // ---- package M04 (WalkAndFocus.swift, ShiftTap.swift): the Shift tap, the keyboard's owner, a tile dragged over / onto the area
    case "shift":                                      // shift down | shift up: the two halves of a lone Shift tap (a real flagsChanged cannot be built)
      guard let w = s.args.first, w == "down" || w == "up" else { fail("BAD STEP: shift down|up"); return 120 }
      ShiftTapper.testShift(win, down: w == "down")
    case "focus":                                      // focus chrome | terminal: who has the keyboard (85-focus.js)
      guard let w = s.args.first, w == "chrome" || w == "terminal" else { fail("BAD STEP: focus chrome|terminal"); return 120 }
      WalkAndFocus.testFocus(win, chrome: w == "chrome")
    case "dropover", "dropat":                         // dropover|dropat <tile|sel|other> <x> <y>: a tile over / dropped on the area (content points, y down)
      guard s.args.count >= 3, let x = Double(s.args[1]), let y = Double(s.args[2]) else { fail("BAD STEP: \(s.cmd) <tile|sel|other> <x> <y>"); return 120 }
      let id = s.args[0] == "sel" ? (win.testSelected ?? "") : s.args[0] == "other" ? (win.testMeta.ordered.first { $0.id != win.testSelected }?.id ?? "") : s.args[0]
      if win.testMeta.tile(id) == nil { fail("NO TILE: \(s.cmd) \(s.args[0])"); return 120 }
      WalkAndFocus.testDrop(win, id: id, content: CGPoint(x: x, y: y), commit: s.cmd == "dropat")
    case "dropend": WalkAndFocus.testDropEnd(win)
    default:
      if try m03Step(s) { break }                                 // M03's steps: TestDriver's extension at the end of this file
      var taken = false                                           // a package's own steps (TestSteps, registered from its own file)
      for f in TestSteps.steps {
        if let ok = f(s.cmd, s.rest, s.args, win) { taken = true; if !ok { failed += 1 }; break }
      }
      if !taken { fail("UNKNOWN STEP: \(s.cmd) \(s.rest)") }
    }
    return 120
  }

  /// `\e` ESC, `\r`, `\n`, `\s` a semicolon (which would end the step), `\t`, `\\`
  private func unescape(_ t: String) -> String {
    var out = "", esc = false
    for c in t {
      if esc {
        switch c {
        case "e": out.append("\u{1b}")
        case "a": out.append("\u{07}")
        case "r": out.append("\r")
        case "n": out.append("\n")
        case "s": out.append(";")
        case "t": out.append("\t")
        default: out.append(c)
        }
        esc = false
      } else if c == "\\" { esc = true } else { out.append(c) }
    }
    return out
  }

  // ---- zones (windows/src/app.cpp zonePoint: kind [id [arg]]; id may be `sel`, `title:<prefix>`, `-`)
  private func tileId(forTitle prefix: String) -> String? {
    let p = prefix.lowercased()
    return win.testMeta.ordered.first { $0.displayTitle.lowercased().hasPrefix(p) }?.id
  }
  private func findZone(_ args: [String]) -> TestZone? {
    guard let k = args.first else { return nil }
    let alias = ["new-shell": "new-tile", "new": "new-acct"]            // the words of the brief, for the Windows kinds
    let kind = alias[k] ?? k
    var id = args.count > 1 ? args[1] : "-"
    let arg = args.count > 2 ? args[2...].joined(separator: " ") : "-"
    var titlePrefix: String?
    if id == "sel" { id = win.testSelected ?? "" } else if id.hasPrefix("title:") { titlePrefix = String(id.dropFirst(6)).lowercased(); id = "-" }
    return win.testZones().first { z in
      z.kind == kind && (id == "-" || z.id == id) && (arg == "-" || z.arg == arg) && (titlePrefix.map { z.label.lowercased().hasPrefix($0) } ?? true)
    }
  }

  // ---- mouse: events built and handed to the window as AppKit would. Where a control would track the mouse in a loop
  //      (NSButton, NSTableView) the click is that control's own action instead: a synthetic mouse-down would never return.
  // VERIFY: contentView.convert(_, to: nil) gives the window-base point NSEvent wants, and the theme frame's hitTest takes a point in ITS coordinates (flip handled by isFlipped)
  private func windowLocation(_ p: CGPoint) throws -> NSPoint {
    guard let cv = win.window.contentView else { throw TestError("no content view") }
    return cv.convert(NSPoint(x: p.x, y: cv.isFlipped ? p.y : cv.bounds.height - p.y), to: nil)
  }
  private func viewAt(_ loc: NSPoint) -> NSView? {
    guard let top = win.window.contentView?.superview else { return nil }
    return top.hitTest(top.convert(loc, from: nil))
  }
  private func ancestor<T: NSView>(_ v: NSView?, _ t: T.Type) -> T? {
    var c = v
    while let x = c { if let y = x as? T { return y }; c = x.superview }
    return nil
  }
  private func mouse(_ kind: String, _ p: CGPoint) throws {
    let w = win.window
    if !w.isKeyWindow { w.makeKeyAndOrderFront(nil) }
    let loc = try windowLocation(p)
    let hit = viewAt(loc)
    func post(_ type: NSEvent.EventType, _ clicks: Int) throws {
      eventNo += 1
      guard let ev = NSEvent.mouseEvent(with: type, location: loc, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                        context: nil, eventNumber: eventNo, clickCount: clicks, pressure: type == .mouseMoved ? 0 : 1) else { throw TestError("NSEvent.mouseEvent gave nil") }
      w.sendEvent(ev)
    }
    // VERIFY: NSWindow.sendEvent routes a hand-made .mouseMoved to the view's mouseMoved(with:) (tracking areas may need real mouse events: hover lights may not show)
    if kind == "move" { try post(.mouseMoved, 0); return }
    // M03: a button held across steps (a selection drag, the scrollbar's thumb): down, drag, up
    // VERIFY: NSWindow.sendEvent routes a hand-made .leftMouseDragged to the view that took the .leftMouseDown (it should, as for a real one)
    if kind == "down" || kind == "drag" || kind == "up" { try post(kind == "down" ? .leftMouseDown : (kind == "drag" ? .leftMouseDragged : .leftMouseUp), 1); return }
    if kind != "rclick" {
      if let b = ancestor(hit, NSButton.self) { b.performClick(nil); return }
      if ancestor(hit, NSTableView.self) != nil {
        if let z = win.testZones().last(where: { $0.activate != nil && $0.frame.contains(p) }) { z.activate?() } else { log("no activatable row at \(Int(p.x)),\(Int(p.y))") }
        return
      }
      if hit is NSTextField || hit is NSTextView { w.makeFirstResponder(hit); return }      // (a text box's own click tracks too)
    }
    if kind == "rclick" { try post(.rightMouseDown, 1); try post(.rightMouseUp, 1); return }
    try post(.leftMouseDown, 1); try post(.leftMouseUp, 1)
    if kind == "dbl" { try post(.leftMouseDown, 2); try post(.leftMouseUp, 2) }
  }

  /// `menu <label prefix>`: the row of the menu the last right-click would have opened; its own action is run
  private func menuStep(_ prefix: String) throws {
    guard let m = TestHooks.lastMenu else { fail("NO MENU: \(prefix) (no right-click has built one)"); return }
    let want = prefix.lowercased()
    var found: NSMenuItem?
    func walk(_ menu: NSMenu) {
      for item in menu.items where found == nil && !item.isSeparatorItem {
        if let sub = item.submenu { walk(sub) } else if item.title.lowercased().hasPrefix(want) { found = item }
      }
    }
    walk(m)
    guard let item = found else {
      fail("NO MENU ROW: \(prefix)  (rows: \(TestHooks.menuZones().map { $0.label }.joined(separator: " | ")))"); return
    }
    if !item.isEnabled { fail("MENU ROW DISABLED: \(item.title)"); return }
    log("menu row: \(item.title)")
    TestHooks.run(item)                                              // VERIFY: NSApp.sendAction reaches the window controller's `@objc private` menu methods (the runtime does not care about private)
    TestHooks.lastMenu = nil
  }

  // ---- keys. PATH: a key-down with Cmd goes first through the app's own key monitor (AppDelegate.monitorKey — the deck's
  //      Cmd keys live there, not in the menu), the rest to NSWindow.sendEvent, which hands it to the first responder
  //      (the terminal area, or the palette's text box). NSApp.sendEvent is not used: whether it runs the local monitors
  //      for a hand-made event is not something to bet on, and a Cmd+Q / Cmd+W through the menu bar would end the run.
  // VERIFY: NSWindow.sendEvent(keyDown) reaches the first responder's keyDown(with:) for a window that is key but whose app is not active (a runner); a first click on an inactive window may be swallowed
  private func deliver(_ ev: NSEvent) throws {
    let w = win.window
    if !w.isKeyWindow { w.makeKeyAndOrderFront(nil) }
    if ev.type == .keyDown, ev.modifierFlags.contains(.command), app.monitorKey(ev) == nil { return }      // consumed, as a real one would be
    w.sendEvent(ev)
  }
  private func typeText(_ text: String) throws {
    for ch in text {
      let before = TestHooks.inputCount
      let k = KeySpec(character: ch)
      try deliver(k.event(.keyDown, win.window)); try deliver(k.event(.keyUp, win.window))
      // the terminal's text path is interpretKeyEvents -> insertText; if the input system did not take a hand-made event,
      // say so once and hand the character over as the input method would
      if TestHooks.inputCount == before, win.testFirstResponder === win.testArea {
        log("text: key event for '\(ch)' produced no input; insertText direct (VERIFY the input context takes synthetic key events)")
        win.testArea.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0))
      }
    }
  }

  // ---- call <fn> <json array>
  private func callStep(_ s: Step) {
    guard let fn = s.args.first, !fn.isEmpty else { fail("BAD CALL: \(s.rest)"); return }
    var js = "[]"
    if let sp = s.rest.firstIndex(of: " ") { js = String(s.rest[s.rest.index(after: sp)...]) }
    js = js.replacingOccurrences(of: "'", with: "\"").replacingOccurrences(of: "$sel", with: win.testSelected ?? "")
    guard let args = JSON.parse(js) as? [Any] else { fail("BAD CALL: \(s.rest)"); return }
    win.conn.call(fn, args) { r in
      switch r {
      case .success(let v): TestDriver.log("ok \(fn) \(String(JSON.text(v ?? NSNull()).prefix(160)))")
      case .failure(let e): TestDriver.log("err \(fn) \(e.message)")
      }
    }
  }

  // ---------------------------------------------------------------------------------------------- M06: made-up meta, the animation clock
  private var faking = false
  /// `addtile <json>` a made-up tile (by id: replaces the real one with that id) / `addtile clear`; `fakesetting <key> <json>` a setting / `fakesetting clear`;
  /// `fakeusage <account> <json>` an account's usage / `fakeusage clear`. `'` is `"`. Applied through the window's own meta handler.
  private func fakeStep(_ s: Step) {
    func parse(_ text: String) -> Any? { JSON.parse(text.replacingOccurrences(of: "'", with: "\"")) }
    switch s.cmd {
    case "addtile":
      if s.rest == "clear" { TestHooks.fakeTiles = [] }
      else if let o = parse(s.rest) as? JSONObject, !o.str("id").isEmpty { TestHooks.fakeTiles.removeAll { $0.str("id") == o.str("id") }; TestHooks.fakeTiles.append(o) }
      else { fail("BAD STEP: addtile <json with an id> | clear"); return }
    case "fakesetting":
      if s.rest == "clear" { TestHooks.fakeSettings = [:] }
      else if let sp = s.rest.firstIndex(of: " "), let v = parse(String(s.rest[s.rest.index(after: sp)...])) { TestHooks.fakeSettings[String(s.rest[..<sp])] = v }
      else { fail("BAD STEP: fakesetting <key> <json> | clear"); return }
    default:
      if s.rest == "clear" { TestHooks.fakeUsage = [:] }
      else if let sp = s.rest.firstIndex(of: " "), let v = parse(String(s.rest[s.rest.index(after: sp)...])) { TestHooks.fakeUsage[String(s.rest[..<sp])] = v }
      else { fail("BAD STEP: fakeusage <account> <json> | clear"); return }
    }
    TestHooks.reapplyFakes = { [weak self] in
      guard let me = self, !me.faking else { return }
      me.faking = true; defer { me.faking = false }
      let w = me.win
      w.connection(w.conn, meta: w.testMeta.raw)        // the window's own meta handler lays the made-up values over it (TestHooks.overlaid)
    }
    TestHooks.reapplyFakes?()
    log("\(s.cmd) ok: tiles=\(TestHooks.fakeTiles.count) settings=\(TestHooks.fakeSettings.keys.sorted().joined(separator: ",")) usage=\(TestHooks.fakeUsage.keys.sorted().joined(separator: ","))")
  }
  /// `anim freeze <ms>` stops the clock at that time (a picture is the same every run); `anim run` lets it go on
  private func animStep(_ s: Step) {
    switch s.args.first ?? "" {
    case "freeze": DeckAnimation.shared.frozenMs = num(s, 1)
    case "run": DeckAnimation.shared.frozenMs = nil
    default: fail("BAD STEP: anim freeze <ms> | run")
    }
  }

  // ---------------------------------------------------------------------------------------------- dumps
  private func dump(_ what: String) {
    let w = win
    log("dump \(what)")
    switch what.trimmingCharacters(in: .whitespaces) {
    case "zones":
      w.window.contentView?.layoutSubtreeIfNeeded()
      let zs = w.testZones()
      for z in zs {
        var line = "zone \(z.kind) \(z.id.isEmpty ? "-" : z.id) \(Int(z.frame.minX.rounded())) \(Int(z.frame.minY.rounded())) \(Int(z.frame.width.rounded())) \(Int(z.frame.height.rounded()))"
        if !z.arg.isEmpty || !z.label.isEmpty { line += "  # arg=\(z.arg.isEmpty ? "-" : z.arg) label='\(z.label)'" }
        log(line)
      }
      log("zones: \(zs.count)")
    case "state":
      let win = w.window, cv = win.contentView
      log("state window='\(win.title)' content=\(Int(cv?.bounds.width ?? 0))x\(Int(cv?.bounds.height ?? 0)) scale=\(win.backingScaleFactor) key=\(win.isKeyWindow) visible=\(win.isVisible)")
      log("state selected=\(w.testSelected ?? "-") zoomed=\(w.testZoomed ?? "-") ready=\(w.testReady) windowIndex=\(w.testWindowIndex) panel=\(w.testPanelName) askOpen=\(w.testAskOpen)")
      log("state firstResponder=\(w.testFirstResponder.map { String(describing: type(of: $0)) } ?? "-") lastMenu=\(TestHooks.lastMenu == nil ? "none" : "open")")
      log("state tiles=\(w.testMeta.tiles.count) grid=\(w.testLayout.grid.rows)x\(w.testLayout.grid.cols) live=\(app.localHost?.liveCount ?? -1) home='\(w.testHome)' stateDir='\(app.localHost?.stateDir ?? "-")'")
    case "tiles":
      for t in w.testMeta.ordered {
        log("tile \(t.id) kind=\(t.kind) account=\(t.account.isEmpty ? "-" : t.account) status=\(t.status) asleep=\(t.asleep) exited=\(t.exited) busy=\(t.busy)\(t.id == w.testSelected ? " SELECTED" : "") title='\(t.displayTitle)'")
      }
      log("tiles: \(w.testMeta.tiles.count)")
    case "layout":
      let l = w.testLayout
      log("layout grid=\(l.grid.rows)x\(l.grid.cols) empty=\(l.isEmpty) zoomed=\(w.testZoomed ?? "-")")
      for id in l.ids { log("layout \(id) cells=\(l.cells(of: id))") }
      for id in w.testVisibleIds {
        let f = w.testFrame(of: id), p = w.testPanes[id]
        log("visible \(id) frame=\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width)),\(Int(f.height)) term=\(p.map { "\($0.cols)x\($0.rows)" } ?? "-")")
      }
    case "screen":
      guard let id = w.testSelected, let p = w.testPanes[id] else { log("screen: no selected pane on screen"); return }
      log("screen \(id) \(p.cols)x\(p.rows)")
      for line in p.testScreen() { log("|" + line) }
    case "face":                                              // M06: what each tile's face is made of (the fill is the tint)
      for t in w.testMeta.ordered { log("face \(t.id) \(TileFacePieces.describe(t, w.sidebar.list))") }
      log("face pieces: \(TileFace.names.joined(separator: " "))")
    case "anim":                                              // M06 (windows/src/app.cpp `dump anim`)
      let a = DeckAnimation.shared
      log("anim: on \(a.on ? 1 : 0) clock \(Int(a.ms)) ms, timer \(a.timerRunning ? 1 : 0), views that move \(a.movingCount), ticks \(a.ticks), age timer \(AgeTicker.shared.running ? 1 : 0)")
      log("anim timer \(a.timerRunning ? 1 : 0)")
    case "calls":
      log("calls: \(TestHooks.calls.count)")
      for (i, c) in TestHooks.calls.enumerated() { log("  \(i) \(c)") }
    case "walk": for line in WalkAndFocus.testDump(w) { log(line) }          // M04: the walk, the empty slot, the keyboard's owner, the rail, the title
    default:
      if m03Dump(what) { break }                                  // M03's dumps: the extension at the end of this file
      var lines: [String]?                                        // a package's own dumps (TestSteps)
      for f in TestSteps.dumps { if let l = f(what, w) { lines = l; break } }
      if let lines = lines { for l in lines { log(l) } } else { fail("BAD DUMP: \(what)") }
    }
  }

  // ---------------------------------------------------------------------------------------------- pictures
  /// PNG of the window's content. --shot-mode offscreen | screencapture | auto (offscreen; screencapture when it throws or the terminal area is all black)
  private func takeShot(_ path: String) throws {
    try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    let mode = options.shotMode
    var blackNote = ""
    var offscreenOk = false
    if mode != "screencapture" {
      do {
        let black = try offscreenPNG(path)
        offscreenOk = true
        blackNote = black ? "terminal-area-black" : ""
        if !(mode == "auto" && black) { log("shot \(path) via=offscreen mode=\(mode) terminal-black=\(black)"); return }
        log("shot offscreen: the terminal area came out all black; trying screencapture")
      } catch { log("shot offscreen failed: \(error)") }
    }
    if mode != "offscreen" {
      let tmp = path + ".sc.png"
      do {
        try screenCapture(tmp)
        try? FileManager.default.removeItem(atPath: path)
        try FileManager.default.moveItem(atPath: tmp, toPath: path)
        log("shot \(path) via=screencapture mode=\(mode)\(blackNote.isEmpty ? "" : " (offscreen was \(blackNote))")")
        return
      } catch {
        log("shot screencapture failed: \(error)")
        try? FileManager.default.removeItem(atPath: tmp)
      }
    }
    if offscreenOk { log("shot \(path) via=offscreen mode=\(mode) terminal-black=true (screencapture gave nothing; the offscreen picture is kept)"); return }
    throw TestError("no picture could be made (mode \(mode))")
  }

  /// the AppKit views by cacheDisplay (with the Metal view hidden, so nothing opaque sits over it), over the Metal
  /// view's last frame re-rendered offscreen by the same pipeline, over the window colour. Returns "the terminal area is black".
  private func offscreenPNG(_ path: String) throws -> Bool {
    guard let cv = win.window.contentView else { throw TestError("no content view") }
    cv.layoutSubtreeIfNeeded()
    let area = win.testArea, metal = area.metal
    area.refresh()                                                 // copy any damage into the instance buffer first
    let scale = win.window.backingScaleFactor
    let pxW = Int((cv.bounds.width * scale).rounded()), pxH = Int((cv.bounds.height * scale).rounded())
    guard pxW > 0, pxH > 0 else { throw TestError("empty window") }
    // 1. AppKit. VERIFY: cacheDisplay paints a layer-backed view's layer.backgroundColor (the sidebar's) and leaves the hidden Metal area transparent; if the sidebar comes out empty, draw through cv.layer.render(in:) instead
    let was = metal.isHidden
    metal.isHidden = true
    guard let rep = cv.bitmapImageRepForCachingDisplay(in: cv.bounds) else { metal.isHidden = was; throw TestError("bitmapImageRepForCachingDisplay gave nil") }
    cv.cacheDisplay(in: cv.bounds, to: rep)
    metal.isHidden = was
    // 2. Metal. VERIFY: drawableSize is the view's pixel size (bounds x backing scale) once the window is on screen
    guard let renderer = area.renderer else { throw TestError("no renderer (no Metal device?)") }
    let mw = Int(metal.drawableSize.width), mh = Int(metal.drawableSize.height)
    guard let px = renderer.testSnapshot(width: mw, height: mh) else { throw TestError("Metal snapshot failed (\(mw)x\(mh))") }
    var black = true
    var i = 0
    while i + 3 < px.count { if px[i] > 16 || px[i + 1] > 16 || px[i + 2] > 16 { black = false; break }; i += 4 }
    // 3. composite
    let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue          // BGRA, as the texture
    guard let ctx = CGContext(data: nil, width: pxW, height: pxH, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: info) else { throw TestError("CGContext gave nil") }
    ctx.setFillColor(Theme.bg.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: pxW, height: pxH))
    let mr = cv.convert(metal.bounds, from: metal)
    let rect = CGRect(x: mr.minX * scale, y: (cv.isFlipped ? cv.bounds.height - mr.maxY : mr.minY) * scale, width: mr.width * scale, height: mr.height * scale)
    if let provider = CGDataProvider(data: Data(px) as CFData),
       let img = CGImage(width: mw, height: mh, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: mw * 4, space: cs, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) {
      ctx.draw(img, in: rect)
    } else { throw TestError("CGImage of the Metal frame gave nil") }
    if let cg = rep.cgImage { ctx.draw(cg, in: CGRect(x: 0, y: 0, width: pxW, height: pxH)) }
    guard let out = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]) else { throw TestError("PNG encoding failed") }
    try png.write(to: URL(fileURLWithPath: path))
    return black
  }

  private func screenCapture(_ path: String) throws {
    // VERIFY: the runner grants screen recording (else screencapture exits non-zero or yields a blank desktop); -l takes the CGWindowID, which equals NSWindow.windowNumber
    try? FileManager.default.removeItem(atPath: path)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", "-l", String(win.window.windowNumber), path]       // -x no sound, -l a window by number
    let err = Pipe(); p.standardError = err
    try p.run(); p.waitUntilExit()
    let said = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: path) else { throw TestError("screencapture exit \(p.terminationStatus) \(said)") }
  }
}

// ---------------------------------------------------------------------------------------------- terminal text
extension TerminalPane {
  /// the viewport as text, one string per row, trailing blanks cut (`dump screen`)
  func testScreen() -> [String] {
    var cells = [DBCell](repeating: DBCell(), count: max(1, cols))
    var lines: [String] = []
    for r in 0..<rows {
      let n = cells.withUnsafeMutableBufferPointer { readRow(r, into: $0.baseAddress!) }
      var s = ""
      for i in 0..<max(0, min(n, cols)) where cells[i].width != 0 {
        s.unicodeScalars.append(Unicode.Scalar(cells[i].ch == 0 ? 32 : cells[i].ch) ?? " ")
      }
      while s.hasSuffix(" ") { s.removeLast() }
      lines.append(s)
    }
    return lines
  }
}

// ---------------------------------------------------------------------------------------------- key specs
/// "cmd+shift+P", "ctrl+c", "F5", "enter", "esc", "up" … as a hardware key (Carbon's kVK_* positions, as TerminalKeys reads them)
/// and the characters AppKit would report for it.
private struct KeySpec {
  var code: UInt16 = 0
  var base = "", shifted = ""            // the key's character without / with Shift
  var flags: NSEvent.ModifierFlags = []
  var special: String?                   // the characters of a non-text key (Return, an arrow …)
  var isText: Bool { special == nil }

  private static let letters: [Character: UInt16] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
    "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33,
    "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50, " ": 49]
  private static let shiftedDigits: [Character: String] = ["1": "!", "2": "@", "3": "#", "4": "$", "5": "%", "6": "^", "7": "&", "8": "*", "9": "(", "0": ")"]
  private static func fn(_ n: Int) -> String { String(UnicodeScalar(UInt32(0xF700 + n))!) }      // NSUpArrowFunctionKey … (private-use code points)
  private static let named: [String: (UInt16, String)] = [
    "enter": (36, "\r"), "return": (36, "\r"), "esc": (53, "\u{1b}"), "escape": (53, "\u{1b}"), "tab": (48, "\t"), "space": (49, " "),
    "back": (51, "\u{7f}"), "backspace": (51, "\u{7f}"), "del": (117, fn(0x28)), "delete": (117, fn(0x28)), "ins": (114, fn(0x27)),
    "up": (126, fn(0)), "down": (125, fn(1)), "left": (123, fn(2)), "right": (124, fn(3)),
    "home": (115, fn(0x29)), "end": (119, fn(0x2B)), "pgup": (116, fn(0x2C)), "pgdn": (121, fn(0x2D))]
  private static let fkeys: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]

  /// one typed character: its own key where the table has one (Shift for an upper-case letter), else an unmapped code
  init(character c: Character) {
    let s = String(c), low = s.lowercased()
    if low.count == 1, let lc = low.first, let k = KeySpec.letters[lc] {
      code = k; base = low; shifted = KeySpec.shiftedDigits[lc] ?? s.uppercased()
      if s != low { flags.insert(.shift) }                                // an upper-case letter is Shift + the key
      return
    }
    code = 0xFF; base = s; shifted = s                                  // unmapped: the characters are what counts
  }
  init?(_ spec: String) {
    let parts = spec.split(separator: "+", omittingEmptySubsequences: false).map { String($0) }
    guard let last = parts.last, !last.isEmpty else { return nil }
    for m in parts.dropLast() {
      switch m.lowercased() {
      case "ctrl", "control": flags.insert(.control)
      case "shift": flags.insert(.shift)
      case "alt", "opt", "option": flags.insert(.option)
      case "cmd", "command", "meta", "super", "win": flags.insert(.command)
      default: return nil
      }
    }
    let l = last.lowercased()
    if let (c, ch) = KeySpec.named[l] {
      code = c; special = ch; base = ch; shifted = ch
      if ["up", "down", "left", "right"].contains(l) { flags.formUnion([.function, .numericPad]) }
      else if ["del", "delete", "ins", "home", "end", "pgup", "pgdn"].contains(l) { flags.insert(.function) }
      return
    }
    if l.count >= 2, l.first == "f", let n = Int(l.dropFirst()), n >= 1, n <= 12 {
      code = KeySpec.fkeys[n - 1]; special = KeySpec.fn(3 + n); base = special!; shifted = special!; flags.insert(.function)
      return
    }
    if l.count == 1, let ch = l.first, let k = KeySpec.letters[ch] {
      code = k; base = l; shifted = KeySpec.shiftedDigits[ch] ?? last.uppercased()
      if last != l && !flags.contains(.shift) { flags.insert(.shift) }       // "P" alone is Shift+p
      return
    }
    return nil
  }

  func event(_ type: NSEvent.EventType, _ window: NSWindow) -> NSEvent {
    let shift = flags.contains(.shift)
    let ignoring = special ?? (shift ? shifted : base)                         // charactersIgnoringModifiers keeps Shift
    var chars = ignoring
    if special == nil, flags.contains(.control), let a = base.unicodeScalars.first, a.value >= 0x61, a.value <= 0x7a { chars = String(UnicodeScalar(a.value - 0x60)!) }   // Ctrl+C is "\u{03}"
    // VERIFY: with Option held a real event's `characters` is the Option glyph (Option+B = "∫"); the terminal area reads
    // charactersIgnoringModifiers for Option-as-Meta, so the base character stands in here
    return NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                            context: nil, characters: chars, charactersIgnoringModifiers: ignoring, isARepeat: false, keyCode: code)!
  }
}

// ---------------------------------------------------------------------------------------------- M03: the terminal view's steps and dumps
// Steps: down / drag / up <x> <y> (the left button held across steps; `up` alone = where the last one was), downzone <kind> [id] [arg],
// dragby <dx> <dy>, downcell / dragcell / upcell / dblcell <row> <col> (a cell of the selected pane), wheel <lines> (positive = back
// into the scrollback), clip clear. Dumps: pane, selection, clipboard, cell <row> <col>, block <hex> <w> <h>.
private var m03Last = CGPoint.zero
extension TestDriver {
  fileprivate func m03Step(_ s: Step) throws -> Bool {
    switch s.cmd {
    case "down", "drag", "up":
      var p = m03Last
      if s.args.count >= 2, let x = Double(s.args[0]), let y = Double(s.args[1]) { p = CGPoint(x: x, y: y) }
      else if s.cmd != "up" { fail("BAD STEP: \(s.cmd) <x> <y>"); return true }
      m03Last = p
      try mouse(s.cmd, p)
    case "downzone":
      guard let z = findZone(s.args) else { fail("NO ZONE: downzone \(s.rest)"); return true }
      m03Last = z.center
      try mouse("down", z.center)
    case "dragby":
      guard s.args.count >= 2 else { fail("BAD STEP: dragby <dx> <dy>"); return true }
      m03Last = CGPoint(x: m03Last.x + num(s, 0), y: m03Last.y + num(s, 1))
      try mouse("drag", m03Last)
    case "downcell", "dragcell", "upcell", "dblcell":
      var p = m03Last
      if s.args.count >= 2, let r = Int(s.args[0]), let c = Int(s.args[1]) {
        guard let q = win.testArea.testCellPoint(row: r, col: c) else { fail("NO CELL: \(s.cmd) \(s.rest) (no selected pane on screen)"); return true }
        p = q
      } else if s.cmd != "upcell" { fail("BAD STEP: \(s.cmd) <row> <col>"); return true }
      m03Last = p
      try mouse(s.cmd == "downcell" ? "down" : (s.cmd == "dragcell" ? "drag" : (s.cmd == "upcell" ? "up" : "dbl")), p)
    case "wheel":
      if !win.testArea.testWheel(lines: Int(num(s, 0))) { fail("NO PANE: wheel (nothing selected, or its pane is not on screen)") }
    case "clip":
      if s.args.first == "clear" { TerminalSelection.pasteboard.clearContents(); log("clip cleared") } else { fail("BAD STEP: clip clear") }
    default: return false
    }
    return true
  }

  fileprivate func m03Dump(_ what: String) -> Bool {
    let w = win
    let words = what.split(separator: " ").map(String.init)
    switch words.first ?? "" {
    case "pane":
      guard let id = w.testSelected, let p = w.testPanes[id] else { log("pane: no selected pane on screen"); return true }
      let st = p.state
      log("pane \(id) \(p.cols)x\(p.rows) scrollback=\(p.scrollback) offset=\(p.scrollOffset) alt=\(st.alt_screen) sync=\(st.synchronized_output) held=\(p.isHeld ? 1 : 0) pending=\(p.takeDirtyPeek() ? 1 : 0) selection=\(p.hasSelection ? "yes" : "none")")
    case "selection":
      guard let id = w.testSelected, let p = w.testPanes[id] else { log("selection: no selected pane on screen"); return true }
      var i = DBSelection()
      db_term_selection_info(p.term, &i)
      log("selection \(id) active=\(i.active) empty=\(i.empty) a=\(i.ax),\(i.ay) b=\(i.bx),\(i.by) dragging=\(i.dragging) kept=\(i.kept) held=\(i.held) text=[\(TestHooks.escaped(Array(p.selectedText.utf8)))]")
    case "atlas":
      // (0.9.2) the glyph atlas this window draws with, and the rule that windows of another scale or font size get
      // their OWN: asked for scale 1 and 2 and another size, three more atlases, each sized for itself, none of them this one
      guard let r = w.testArea.renderer else { fail("NO RENDERER: dump atlas"); return true }
      let mine = r.atlas
      log("atlas mine font='\(mine.fontName)' size=\(mine.fontSize) scale=\(mine.scale) cell=\(mine.cellW)x\(mine.cellH)")
      if let a1 = TerminalRenderer.atlas(family: mine.fontName, size: 14, scale: 1), let a2 = TerminalRenderer.atlas(family: mine.fontName, size: 14, scale: 2),
         let a3 = TerminalRenderer.atlas(family: mine.fontName, size: 21, scale: 1), let again = TerminalRenderer.atlas(family: mine.fontName, size: 14, scale: 2) {
        let distinct = a1 !== a2 && a1 !== a3 && a2 !== a3, same = again === a2
        let doubled = abs(a2.cellW - 2 * a1.cellW) <= 1 && abs(a2.cellH - 2 * a1.cellH) <= 2
        let untouched = r.atlas === mine && mine.cellW == r.atlas.cellW
        log("atlas rule: scale1=\(a1.cellW)x\(a1.cellH) scale2=\(a2.cellW)x\(a2.cellH) size21=\(a3.cellW)x\(a3.cellH) distinct=\(distinct) sameKeySameAtlas=\(same) scale2IsTwiceScale1=\(doubled) thisWindowUntouched=\(untouched) live=\(TerminalRenderer.liveAtlases)")
      } else { log("atlas rule: NO DEVICE") }
    case "fit":
      // a pane at another screen's size: its own font size, its cell, what is lifted out of view (PaneFit.swift)
      for line in w.testArea.testFitLines() { log(line) }
    case "clipboard":
      log("clipboard [\(TestHooks.escaped(Array((TerminalSelection.pasteboard.string(forType: .string) ?? "").utf8)))]")
    case "cell":
      guard words.count >= 3, let r = Int(words[1]), let c = Int(words[2]), let id = w.testSelected, let p = w.testPanes[id] else { fail("BAD DUMP: cell <row> <col>"); return true }
      w.testArea.refresh()                                                  // copy any damage into the instance buffer first
      var cells = [DBCell](repeating: DBCell(), count: max(1, p.cols))
      let n = cells.withUnsafeMutableBufferPointer { p.readRow(r, into: $0.baseAddress!) }
      let ch = c < n ? cells[c].ch : 0
      guard let i = w.testArea.renderer?.testCell(paneId: id, row: r, col: c) else { log("cell \(r) \(c): not in the renderer"); return true }
      log("cell \(r) \(c) ch=U+\(String(format: "%04X", ch)) block=\(i.flags & TerminalRenderer.blockFlag != 0 ? 1 : 0) flags=0x\(String(i.flags, radix: 16)) size=\(Int(i.w))x\(Int(i.h)) fg=\(String(format: "%06x", i.fg)) bg=\(String(format: "%06x", i.bg))")
    case "block":
      guard words.count >= 4, let ch = UInt32(words[1], radix: 16), let bw = Int(words[2]), let bh = Int(words[3]) else { fail("BAD DUMP: block <hex> <w> <h>"); return true }
      let parts = BlockGlyphs.parts(ch, w: bw, h: bh)
      log("block U+\(String(format: "%04X", ch)) \(bw)x\(bh): \(parts.isEmpty ? "none" : parts.map { "\($0.x0),\($0.y0),\($0.x1),\($0.y1)@\($0.alpha)" }.joined(separator: " "))")
    default: return false
    }
    return true
  }
}

extension TerminalPane {
  /// M03 (driver): is there damage the renderer has not copied yet (a held pane keeps it)? Does not take it.
  func takeDirtyPeek() -> Bool { dirty != nil }
}

// ---------------------------------------------------------------------------------------------- the debug port's /do (DebugPort.swift)
// `POST /do` runs its steps HERE, through `exec`, the runner `--do` uses, against the first window: one step at a time with
// the wait each asks for (the window goes on working in between), and the answer is every line logged while it ran
// (`TestDriver.log`: the steps' own lines, their `fail` lines, and anything else said through it meanwhile). Two minutes at
// most, then "STOPPED: ...". windows/src/app.cpp debugDoStep / debugDoEnd do the same with the Windows runner.
// In a NORMAL run TestHooks.active stays off: the whole app is not turned into a test run, so the test-only hooks stay quiet
// (`dump calls` lists nothing, no made-up meta is laid over the real one, the real pasteboard and the saved defaults are
// used). Windows sets its `scripting` flag for each step instead; the Mac has no such middle flag, and turning `active` on
// for a step would swap the pasteboard, the link store and the saved settings under the person's feet. So a /do there:
//   CAN    dump <anything the driver dumps> (tiles, zones, state, layout, screen, face, anim, walk, pane, selection,
//          clipboard, cell, block, atlas, a package's own), click / dbl / move / down / drag / up / zone / dzone / downzone /
//          dragby / downcell / dragcell / upcell / dblcell / wheel, key / keyup / tap / text (typed into the real session,
//          as a person would), sel, size, call, feed / refeed, paste (the real clipboard), event, shift, focus, dropover /
//          dropat / dropend, anim, the packages' own steps, wait, and `shot <absolute path of a .png>` (the window's
//          picture, offscreen); `close` closes the window as its red button does, and the /do ends there
//   CANNOT rclick / rzone / menu (a context menu would really open and hold the window until it is dismissed; `menu` reads
//          the menu a test keeps instead), clip / clipfile / idle (a test's own clipboard and clock: `clip clear` would
//          empty the person's real clipboard), addtile / fakesetting / fakeusage / faketile / fakeset (made-up meta is laid
//          over the real one only in a test run). Each says so in one line, and the /do goes on with the next step.
// In a driven run (--do / --shot: TestHooks.active is on) a /do takes every step, as the test's own script would.
extension TestDriver {
  private static let portRefused: [String: String] = [
    "rclick": "a right-click would really open its menu and hold the window until it is dismissed",
    "rzone": "a right-click would really open its menu and hold the window until it is dismissed",
    "menu": "it reads the menu a test run keeps; a normal run keeps none",
    "clip": "a test run's own clipboard; here it would be the person's real one",
    "clipfile": "a test run's own clipboard; here it would be the person's real one",
    "idle": "a test run's own clock",
    "addtile": "made-up meta is laid over the real one only in a test run",
    "fakesetting": "made-up meta is laid over the real one only in a test run",
    "fakeusage": "made-up meta is laid over the real one only in a test run",
    "faketile": "made-up meta is laid over the real one only in a test run",
    "fakeset": "made-up meta is laid over the real one only in a test run",
  ]

  /// `POST /do`: `text` is the request's body (steps split by `;`, or one a line). nil = started: `done` gets the answer once,
  /// on the main queue. Otherwise the refusal, as the answer's text (DebugPort answers it with 400).
  static func portDo(app: AppDelegate, text: String, done: @escaping (String) -> Void) -> String? {
    let src = text.replacingOccurrences(of: "\r\n", with: ";").replacingOccurrences(of: "\r", with: ";").replacingOccurrences(of: "\n", with: ";")
    let steps = parse(src)
    if steps.isEmpty { return "no steps: send them as the body, e.g. dump tiles; dump zones\n" }
    if steps.count > 400 { return "too many steps (400 at most)\n" }
    portStop()
    let d = TestDriver(debugPortOf: app, steps: steps)
    d.portRun = (Date(), done)
    debugOut = ""
    portDriver = d
    d.portStep()
    return nil
  }
  /// the debug port is going away (the deck quits, or the palette closed it): a /do that runs stops, unanswered
  static func portStop() {
    portDriver?.portRun = nil
    portDriver = nil
    debugOut = nil
  }

  private func portStep() {
    guard let run = portRun else { return }
    let left = 120 - Date().timeIntervalSince(run.since)
    if at >= steps.count || left <= 0 { portEnd(at < steps.count ? "STOPPED: a /do may run for two minutes\n" : ""); return }
    if app.testWindows.isEmpty { portEnd("no window is open: the /do stops here\n"); return }
    let s = steps[at]; at += 1; executed += 1
    var delay = 120
    if !TestHooks.active, let why = TestDriver.portRefused[s.cmd] {
      log("\(s.cmd): not in a /do of a normal run (\(why))")
    } else if s.cmd == "close" {
      log("close: the window's own close, as the red button does; the /do ends here")
      win.window.performClose(nil)
      portEnd("")
      return
    } else if s.cmd == "shot" {
      portShot(s.rest)
    } else {
      do { delay = try exec(s) } catch let e as TestError { fail("ERROR \(s.cmd): \(e.message)") } catch { fail("ERROR \(s.cmd): \(error)") }
    }
    if portRun == nil { return }                                     // stopped meanwhile (the port was closed)
    let ms = max(1, min(delay, Int(left * 1000) + 1))                // a long wait never runs past the two minutes
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms)) { [weak self] in self?.portStep() }
  }
  private func portEnd(_ last: String) {
    guard let run = portRun else { return }
    portRun = nil
    let out = (TestDriver.debugOut ?? "") + last
    TestDriver.debugOut = nil
    if TestDriver.portDriver === self { TestDriver.portDriver = nil }
    run.done(out)
  }
  /// `shot <path of a .png>` (windows/src/app.cpp: in a real window the step names the file): the window's picture there
  private func portShot(_ rest: String) {
    let path = (rest.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
    guard path.hasPrefix("/") else { log("shot: name the .png to write, with its folder"); return }
    do { try takeShot(path); log("shot saved \(path)") }
    catch let e as TestError { log("shot NOT saved \(path): \(e.message)") }
    catch { log("shot NOT saved \(path): \(error)") }
  }
}
