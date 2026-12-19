// mac/Sources/ClaudeDeck/LocalExtras.swift — package M18, local-mode extras: the real run's switches (persist shells, usage /
// cloud polling, cloud creation, driver claim), the stall logger, the sidebar side, the trust-prompt size re-send, a sleeping
// tile's replies, the maximised window.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
// Windows counterparts: windows/host/localdeck.cpp shippingOwnerSwitchesHere (+ localdeck.hpp defaults), windows/host/stall.{hpp,cpp},
// windows/src/app.cpp leftStarting (1258) and the reply guard (1042), `maximized` in the window place (app.cpp 645, 7038).
// The deck's log itself (deck.log, the Log seam) was wired by DeckHost.swift (M02): the stall logger writes into the same file.
import AppKit
import ObjectiveC

enum LocalExtras {
  // ------------------------------------------------------------------ the real run's switches
  /// DeckHost.Options as the shipping app decides them (localdeck.hpp: usagePolling / cloudPolling / allowCloudCreate /
  /// driverClaim all default to shippingOwnerSwitchesHere(); persistShells is the flag or the saved choice).
  /// AppDelegate calls this once, right after it fills the options it already filled.
  static func configure(_ o: inout DeckHost.Options, from l: LaunchOptions) {
    let owner = l.shippingOwnerSwitches                       // the real app on its own state folder, never a test, never --state-dir
    o.persistShells = l.persistShells || (!l.test && UserDefaults.standard.bool(forKey: "persistShells"))   // app.cpp 788: the flag or config.json persistShells
    o.usagePolling = owner
    o.cloudPolling = owner
    o.allowCloudCreate = owner
    o.driverClaim = owner || l.driverClaim                    // --driver-claim: (tests) the deck runs with the driver as a claim
  }

  /// The stall logger's start (stall.cpp `start`): a real run watches at 1 s; a test run only when `--stall-ms` says so.
  static func startRun(host: DeckHost, options l: LaunchOptions) {
    let ms = l.stallMs > 0 ? l.stallMs : (l.test ? 0 : 1000)
    if ms > 0 { StallWatch.shared.start(logPath: host.stateDir + "/deck.log", thresholdMs: ms) }
  }

  static func register() {
    TestSteps.step { cmd, rest, args, win in
      switch cmd {
      case "m18block":                                        // m18block <ms>: the main thread does nothing for that long (the stall logger's case)
        Thread.sleep(forTimeInterval: (Double(rest.trimmingCharacters(in: .whitespaces)) ?? 1000) / 1000); return true
      case "m18query":                                        // m18query: the selected tile's pty "writes" a cursor-position query, as through the deck's data frame
        guard let id = win.testSelected, win.testPanes[id] != nil else { TestDriver.log("NO TILE: m18query"); return false }
        let q = Array("\u{1b}[6n".utf8CString)
        q.withUnsafeBufferPointer { b in win.connection(win.conn, data: id, bytes: b.baseAddress!, count: b.count - 1, replay: false) }
        return true
      case "m18zoom":                                         // m18zoom: the green button (the window's zoom)
        win.window.zoom(nil); return true
      default: return nil
      }
    }
    TestSteps.dump { what, win in
      switch what.trimmingCharacters(in: .whitespaces) {
      case "m18": return dump(win)
      case "m18log": return logLines(win)
      default: return nil
      }
    }
  }

  // ------------------------------------------------------------------ one window's hook (DeckWindowController.apply(meta:), after relayout)
  static func metaApplied(_ c: DeckWindowController) {
    let st = WindowExtras.of(c)
    trustResize(c, st)
    sidebarSide(c, st)
    maximised(c, st)
  }

  /// app.cpp leftStarting: a Claude tile's pty is still the size it had before the trust prompt; when its status leaves
  /// `starting` the size is said again (the window's own dedupe would not, the pane did not change). A mirrored tile is
  /// another screen's; a tile this window does not show has no size to say.
  private static func trustResize(_ c: DeckWindowController, _ st: WindowExtras) {
    var now: [String: String] = [:]
    for t in c.meta.tiles { now[t.id] = t.status }
    defer { st.statusSeen = now }
    guard c.conn.isLocal, !c.window.isMiniaturized, c.window.isVisible else { return }
    let shown = Set(c.testVisibleIds)
    for (id, status) in now {
      guard let was = st.statusSeen[id], was == "starting", status != "starting" else { continue }
      guard shown.contains(id), c.meta.tile(id)?.mirror == nil, let pane = c.panes[id] else { continue }
      let cols = pane.cols, rows = pane.rows
      if cols > 1 && rows > 1 { c.conn.resize(id, cols: cols, rows: rows) }
    }
  }

  /// A sleeping tile is not woken by its own terminal's replies (app.cpp 1042: any input wakes a sleeping tile in the core).
  static func replyAllowed(_ t: Tile?) -> Bool {
    guard let t = t, t.asleep || t.status == "asleep" else { return true }
    if TestHooks.active { TestHooks.note("reply NOT sent for \(t.id): the tile is asleep") }
    return false
  }

  // ------------------------------------------------------------------ the sidebar's side
  /// settings.sidebarSide "right" puts the sidebar after the terminal area. The split view's delegate stays the window for
  /// the left; for the right a small delegate answers the divider limits mirrored (the window's own would pin the TERMINAL
  /// area to the sidebar's limits).
  private static func sidebarSide(_ c: DeckWindowController, _ st: WindowExtras) {
    let want = c.meta.setting.str("sidebarSide") == "right" ? "right" : "left"
    if st.side == nil && want == "left" { st.side = "left"; return }            // the usual case: nothing to move
    guard st.side != want, let split = c.window.contentView?.subviews.compactMap({ $0 as? NSSplitView }).first else { return }
    st.side = want
    let sidebar = c.sidebar
    let saved = UserDefaults.standard.double(forKey: "sidebarWidth")
    let w = !sidebar.isHidden && sidebar.frame.width > 1 ? sidebar.frame.width : (saved > 0 ? CGFloat(saved) : Theme.sidebarWidth)
    split.removeArrangedSubview(sidebar); sidebar.removeFromSuperview()
    if want == "right" {
      split.addArrangedSubview(sidebar)
      split.setHoldingPriority(NSLayoutConstraint.Priority(250), forSubviewAt: 0)
      split.setHoldingPriority(NSLayoutConstraint.Priority(260), forSubviewAt: 1)
      let d = SideSplit(c); st.sideDelegate = d; split.delegate = d
    } else {
      split.insertArrangedSubview(sidebar, at: 0)
      split.setHoldingPriority(NSLayoutConstraint.Priority(260), forSubviewAt: 0)
      split.setHoldingPriority(NSLayoutConstraint.Priority(250), forSubviewAt: 1)
      split.delegate = c; st.sideDelegate = nil
    }
    split.adjustSubviews()
    if !sidebar.isHidden { split.setPosition(want == "right" ? split.bounds.width - w - split.dividerThickness : w, ofDividerAt: 0) }
    else { WalkAndFocus.sidebarToggled(c) }                       // collapsed: its rail goes to the new side too
    c.relayout()
    // VERIFY: removeArrangedSubview + removeFromSuperview + re-adding keeps the sidebar's own autoresizing / tracking areas, and
    // the split view re-lays out at once (adjustSubviews + setPosition); if the sidebar comes back at width 0, set its frame first.
  }

  // ------------------------------------------------------------------ the maximised window
  /// main.js keeps `maximized` with the window's place; a Mac's "maximised" is the zoomed state (the green button). The
  /// FIRST window remembers it (a UserDefaults flag, never in a driven run) and zooms again when it comes back.
  private static func maximised(_ c: DeckWindowController, _ st: WindowExtras) {
    guard !TestHooks.active, !st.maxChecked, c.testWindowIndex == 0 else { return }
    st.maxChecked = true
    let w = c.window
    if UserDefaults.standard.bool(forKey: "windowMaximized"), !w.isZoomed { w.zoom(nil) }
    st.resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: w, queue: .main) { [weak w] _ in
      guard let w = w else { return }
      UserDefaults.standard.set(w.isZoomed, forKey: "windowMaximized")
    }
  }

  // ------------------------------------------------------------------ the driver's dumps
  private static func dump(_ w: DeckWindowController) -> [String] {
    var out: [String] = []
    if let h = (NSApp.delegate as? AppDelegate)?.localHost {
      let o = h.options
      out.append("m18 options persist=\(o.persistShells ? 1 : 0) usage=\(o.usagePolling ? 1 : 0) cloud=\(o.cloudPolling ? 1 : 0) cloudCreate=\(o.allowCloudCreate ? 1 : 0) driverClaim=\(o.driverClaim ? 1 : 0) claude=\(o.allowClaude ? 1 : 0) accountEdit=\(o.allowAccountEdit ? 1 : 0)")
    }
    let split = w.window.contentView?.subviews.compactMap { $0 as? NSSplitView }.first
    let first = split?.arrangedSubviews.first === w.sidebar ? "sidebar" : "area"
    out.append("m18 side want=\(w.meta.setting.str("sidebarSide").isEmpty ? "left" : w.meta.setting.str("sidebarSide")) first=\(first) sidebarX=\(Int(w.sidebar.frame.minX)) areaX=\(Int(w.area.frame.minX)) sidebarW=\(Int(w.sidebar.frame.width))")
    if let rail = w.m04.rail { out.append("m18 rail shown=1 right=\(rail.right ? 1 : 0) x=\(Int(rail.frame.minX)) splitX=\(Int(split?.frame.minX ?? -1)) windowW=\(Int(w.window.contentView?.bounds.width ?? 0))") }
    else { out.append("m18 rail shown=0") }
    out.append("m18 window zoomed=\(w.window.isZoomed ? 1 : 0)")
    let s = StallWatch.shared
    out.append("m18 stall running=\(s.running ? 1 : 0) thresholdMs=\(s.thresholdMs) seen=\(s.seen)")
    return out
  }
  /// the lines of <state dir>/deck.log that name a spawn or a stall (the file's presence is the point)
  private static func logLines(_ w: DeckWindowController) -> [String] {
    guard let dir = (NSApp.delegate as? AppDelegate)?.localHost?.stateDir else { return ["m18log no local deck"] }
    let path = dir + "/deck.log"
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return ["m18log exists=0"] }
    let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
    var out = ["m18log exists=1 lines=\(lines.count)"]
    for l in lines where l.contains("[spawn]") || l.contains("[stall]") { out.append("m18log \(l.prefix(300))") }
    return out
  }
}

/// What one window keeps for the package; hung on the controller so no registry of windows needs cleaning.
final class WindowExtras {
  var statusSeen: [String: String] = [:]
  var side: String?
  var sideDelegate: SideSplit?
  var maxChecked = false
  var resizeObserver: Any?
  deinit { if let o = resizeObserver { NotificationCenter.default.removeObserver(o) } }
  private static var key = 0
  static func of(_ c: DeckWindowController) -> WindowExtras {
    if let e = objc_getAssociatedObject(c, &key) as? WindowExtras { return e }
    let e = WindowExtras(); objc_setAssociatedObject(c, &key, e, .OBJC_ASSOCIATION_RETAIN); return e
  }
}

/// The split view's delegate while the sidebar is on the right: the window's own limits, mirrored.
final class SideSplit: NSObject, NSSplitViewDelegate {
  private weak var c: DeckWindowController?
  init(_ c: DeckWindowController) { self.c = c }
  func splitViewDidResizeSubviews(_ n: Notification) { c?.splitViewDidResizeSubviews(n) }          // remembers the sidebar's width
  func splitView(_ s: NSSplitView, shouldAdjustSizeOfSubview v: NSView) -> Bool { v !== c?.sidebar }
  func splitView(_ s: NSSplitView, constrainMinCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat { s.bounds.width * (1 - Theme.sidebarMaxFraction) }
  func splitView(_ s: NSSplitView, constrainMaxCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat { s.bounds.width - Theme.sidebarMinWidth - s.dividerThickness }
}

// ---------------------------------------------------------------------------------------------- the stall logger
/// windows/host/stall.{hpp,cpp}: a watchdog on its own queue pings the main queue four times a second; a ping not answered
/// within the threshold is a stall, and a line goes into deck.log (the Windows format: `yyyy-MM-dd HH:mm:ss [stall] …`), again at
/// 3 s and 5 s if it lasts, and one line when the main thread answers again. Rate-limited: one report per 20 s, 30 an hour.
/// What it says about the stall: how long, how many run-loop turns the main thread took since the ping, the last event it
/// dispatched, and the marks (`StallWatch.scope("deck pump") { … }`, main thread only). There is NO stack: another thread's
/// stack cannot be read on macOS without a signal handler, which is left out on purpose.
final class StallWatch {
  static let shared = StallWatch()
  private let lock = NSLock()
  private let queue = DispatchQueue(label: "deck.stall", qos: .utility)
  private var timer: DispatchSourceTimer?
  private var observer: CFRunLoopObserver?
  private var monitor: Any?
  private(set) var running = false
  private(set) var thresholdMs = 0
  private(set) var seen = 0
  private var logPath = ""
  // shared with the main thread (under `lock`)
  private var pingSeq = 0, pongSeq = 0
  private var pingAt: UInt64 = 0, handled = 0, handledAtPing = 0
  private var lastEvent = "(none yet)"
  private var marks: [String] = []
  // the watchdog's alone
  private var reported = false, skipping = false
  private var shots = 0, nextShot: UInt64 = 0, lastReportAt: UInt64 = 0, stalledSince: UInt64 = 0, skipped = 0
  private var recent: [UInt64] = []

  private static func nowMs() -> UInt64 { DispatchTime.now().uptimeNanoseconds / 1_000_000 }       // does not count a sleeping Mac: no false stall on wake

  func start(logPath: String, thresholdMs: Int) {
    guard Thread.isMainThread, !running else { return }
    self.logPath = logPath; self.thresholdMs = max(100, thresholdMs)
    pingAt = StallWatch.nowMs()
    // main thread: count run-loop turns, remember the event being dispatched (the Windows `message()`)
    observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, 0) { [weak self] _, _ in
      guard let s = self else { return }
      s.lock.lock(); s.handled += 1; s.lock.unlock()
    }
    if let o = observer { CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes) }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .any) { [weak self] e in
      if let s = self { let n = StallWatch.eventName(e); s.lock.lock(); s.lastEvent = n; s.lock.unlock() }
      return e
    }
    running = true
    let t = DispatchSource.makeTimerSource(queue: queue)
    t.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100))
    t.setEventHandler { [weak self] in self?.tick() }
    t.resume(); timer = t
  }
  func stop() {
    guard running else { return }
    running = false
    timer?.cancel(); timer = nil
    if let o = observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), o, .commonModes); observer = nil }
    if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
  }

  /// "what I am doing", until `body` returns. Main thread only; anywhere else it just runs the body.
  static func scope<T>(_ what: String, _ detail: String = "", _ body: () throws -> T) rethrows -> T {
    let s = shared
    guard s.running, Thread.isMainThread else { return try body() }
    s.lock.lock(); s.marks.append(detail.isEmpty ? what : what + " " + detail); s.lock.unlock()
    defer { s.lock.lock(); _ = s.marks.popLast(); s.lock.unlock() }
    return try body()
  }

  private static func eventName(_ e: NSEvent) -> String {
    switch e.type.rawValue {
    case 1: return "leftMouseDown"; case 2: return "leftMouseUp"; case 3: return "rightMouseDown"; case 4: return "rightMouseUp"
    case 5: return "mouseMoved"; case 6: return "leftMouseDragged"; case 10: return "keyDown"; case 11: return "keyUp"; case 12: return "flagsChanged"
    case 22: return "scrollWheel"; default: return "event type \(e.type.rawValue)"
    }
  }

  private func pong(_ seq: Int) { lock.lock(); pongSeq = seq; lock.unlock() }

  private func tick() {
    let now = StallWatch.nowMs()
    lock.lock(); let ping = pingSeq, pong = pongSeq, at = pingAt; lock.unlock()
    if ping == pong {
      skipping = false
      if reported { log(String(format: "the main thread answers again: the stall lasted %.1f s", Double(now - stalledSince) / 1000)); reported = false }
      if now - at >= 250 {
        lock.lock(); pingAt = now; handledAtPing = handled; pingSeq = ping + 1; lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.pong(ping + 1) }
      }
      return
    }
    if skipping { return }
    let waited = now - at
    if !reported {
      if waited < UInt64(thresholdMs) { return }
      seen += 1
      // rate limit: one report in 20 s, 30 in an hour; the rest are counted and said with the next report
      recent.removeAll { now - $0 > 3_600_000 }
      if (lastReportAt != 0 && now - lastReportAt < 20_000) || recent.count >= 30 { skipped += 1; skipping = true; return }
      lastReportAt = now; recent.append(now)
      log("the main thread has not answered for " + describe(waited) + (skipped > 0 ? " (\(skipped) earlier stall(s) not logged: too close together)" : ""))
      skipped = 0; reported = true; shots = 1; nextShot = 3000; stalledSince = at
    } else if shots < 3 && waited >= nextShot {
      log("still not answering after " + describe(waited))
      shots += 1; nextShot = shots == 2 ? 5000 : UInt64.max
    }
  }

  private func describe(_ waited: UInt64) -> String {
    lock.lock(); let n = handled - handledAtPing, ev = lastEvent, doing = marks.joined(separator: " > "); lock.unlock()
    return String(format: "%.1f s (%d run-loop turn%@ since the ping); last event %@; doing: %@", Double(waited) / 1000, n, n == 1 ? "" : "s", ev, doing.isEmpty ? "(no mark)" : doing)
  }

  /// one line, appended whole (the deck's own log writer appends the same way); this thread only
  private func log(_ text: String) {
    guard !logPath.isEmpty else { return }
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; f.locale = Locale(identifier: "en_US_POSIX")
    let line = f.string(from: Date()) + " [stall] " + text + "\n"
    if let fp = fopen(logPath, "a") { fputs(line, fp); fclose(fp) }
  }
}
