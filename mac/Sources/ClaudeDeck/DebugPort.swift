// mac/Sources/ClaudeDeck/DebugPort.swift — THE DEBUG PORT of the Mac deck (0.9.2; 2026-12-19: "an easier --debug way to
// start the native decks that adds the debug port, it does not run this way by default but it should be available, in both the
// private and public releases"). The Electron deck had Chrome's (--remote-debugging-port): a tool could look at the running deck
// and drive it. A native deck has no browser inside, so this is its own, the same on the Mac as on Windows (docs/DEBUG-PORT.md
// is the reference):
//
//   ClaudeDeck --debug            listens on 127.0.0.1:9334 for this run              (9334: never an Electron deck's 9333)
//   ClaudeDeck --debug 9777       ...on that port (also --debug=9777)
//   open -a "Flight Deck" --args --debug
//
//   GET  /json/version     the product, its version and build, the edition, local or remote, the routes
//   GET  /json             what the first window knows of the deck: the tiles, the settings it was sent, its own layout
//   POST /call             {"fn":"closeTile","args":["<tile id>"]}: one call of the deck's own call table -> {ok, result | error}
//   POST /do               the test driver's steps as text ("dump tiles; shot /tmp/deck.png"): what they logged, as text
//
// OFF unless the app was started with --debug, or the palette's "Debug port: open for this run" opened it (until the app quits
// or the palette closes it). This computer only: the listener is bound to 127.0.0.1 (Network.framework's requiredLocalEndpoint,
// never "any address"), and a request that a web page could have made (it carries an Origin) or that names another host is
// refused, so a page open in a browser cannot reach it. There is no token: whoever can run a program as this person can already
// type into the deck's window. One answer a connection, then it is closed. The app answers it, with its FIRST window, in local
// and in remote mode alike. Everything here runs on the main queue (the listener's and every connection's queue), as the windows
// do. A request's body is never logged.
// /do runs its steps through the test driver's own step runner: the end of TestDriver.swift says what a /do can and cannot do
// in a run that is not a test.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain). Driven: mac/tools/ci-runs/mdbg-debugport.sh.
// Windows counterpart: windows/src/debugport.hpp (the listener, the allowed() rule) and "the debug port (debugport.hpp)" in
// windows/src/app.cpp (startDebugPort, debugRoutes, debugRequest, debugDoStep / debugDoEnd, debugTick, stopDebugPort, and the
// palette's two rows in paletteCommands).
import AppKit
import Network
import DeckCoreBridge

/// one connection to the port: the bytes so far, the request's head once it is in
private final class DebugClient {
  let id: UInt64
  let nw: NWConnection
  let since = Date()
  var buf = Data()
  var head: DebugHead?
  var handled = false                       // the whole request is in (or refused): nothing more is read
  var continued = false                     // "100 Continue" was sent
  var answered = false
  init(id: UInt64, nw: NWConnection) { self.id = id; self.nw = nw }
}
/// a request's head: method, target, the headers (names in lower case; the first of a name wins), the body's length
private struct DebugHead { var method = "", target = "", headers: [String: String] = [:], length = 0 }

final class DebugPort {
  static let defaultPort = 9334                     // windows/src/debugport.hpp kDebugPortDefault
  private static let maxHead = 16 * 1024, maxBody = 1024 * 1024, maxClients = 32
  private static let plain = "text/plain; charset=utf-8"
  /// what a request for no route is told (windows/src/app.cpp debugRoutes; the picture's path is a Mac one)
  static let routesText = "GET /json/version   what this deck is\n"
    + "GET /json           what this window knows: the tiles, the settings, its own layout\n"
    + "POST /call          {\"fn\":\"renameTile\",\"args\":[\"<tile id>\",\"a title\"]}: one call of the deck's own table\n"
    + "POST /do            the driver's steps as text, e.g. dump tiles; dump zones; shot /tmp/deck.png\n"

  let port: Int
  private weak var app: AppDelegate?
  private let fromPalette: Bool
  private weak var noteTo: DeckWindowController?           // the window whose palette opened it (its notes go there)
  private var listener: NWListener?
  private(set) var running = false                          // listening (the listener said `ready`)
  private(set) var problem = ""                             // why it could not listen
  private var clients: [UInt64: DebugClient] = [:]
  private var nextId: UInt64 = 1
  private var calls: [UInt64: Date] = [:]                   // a /call waiting for the deck's answer: the connection, since when
  private var doing = false                                 // a /do runs (one at a time)
  private var tick: Timer?

  init(app: AppDelegate, port: Int, fromPalette: Bool = false, noteTo: DeckWindowController? = nil) {
    self.app = app; self.port = port; self.fromPalette = fromPalette; self.noteTo = noteTo
  }

  // ------------------------------------------------------------------ listening
  /// Listen on 127.0.0.1:<port>. Network.framework answers later (the state handler): "listening" or "could not listen" is
  /// said then, in the words of the Windows shell.
  func start() {
    guard listener == nil else { return }
    problem = ""
    guard port > 0, port < 65536, let p = NWEndpoint.Port(rawValue: UInt16(port)) else { failed("\(port) is not a port number"); return }
    let params = NWParameters.tcp
    // THIS address only (Apple's netcat sample: a listener on one address sets the parameters' local endpoint and is made
    // without a port of its own). Never `NWListener(using:on:)` alone: that listens on every address of the Mac.
    params.requiredLocalEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host("127.0.0.1"), port: p)
    params.allowLocalEndpointReuse = true                   // a restart listens again at once (the old run's closed connections linger)
    let l: NWListener
    do { l = try NWListener(using: params) } catch { failed(String(describing: error)); return }
    l.newConnectionHandler = { [weak self] nw in
      if let me = self { me.accept(nw) } else { nw.cancel() }
    }
    l.stateUpdateHandler = { [weak self] st in self?.listenerState(st) }
    listener = l
    l.start(queue: .main)
  }
  private func listenerState(_ st: NWListener.State) {
    switch st {
    case .ready:
      if running { return }
      // (a listener made from parameters that did not take the local endpoint would have a port of the system's choosing)
      if let lp = listener?.port, lp.rawValue != UInt16(port) { failed("the listener took port \(lp.rawValue), not \(port)"); return }
      running = true
      DebugPort.say("debug port: listening on 127.0.0.1:\(port) (this computer only; --debug)")
      if fromPalette { noteTo?.note("The debug port is open on 127.0.0.1:\(port), this computer only", seconds: 5) }
      startTick()
    case .failed(let e): failed(String(describing: e))
    case .waiting(let e): failed(String(describing: e))     // a loopback address it cannot have now (in use) it will not have later
    default: break
    }
  }
  private func failed(_ why: String) {
    let was = running
    stop()
    problem = why.isEmpty ? "could not listen" : why
    if was { DebugPort.say("debug port: stopped on 127.0.0.1:\(port): \(problem)"); return }
    DebugPort.say("debug port: could not listen on 127.0.0.1:\(port): \(problem)")
    if !TestHooks.active { (noteTo ?? app?.testWindows.first)?.note("The debug port could not be opened: \(problem)", seconds: 6) }
  }
  /// The port goes (the app quits, or the palette closes it): every connection is closed, a /do that runs is stopped unanswered.
  func stop() {
    tick?.invalidate(); tick = nil
    if doing { TestDriver.portStop(); doing = false }
    calls.removeAll()
    for c in clients.values { c.nw.cancel() }
    clients.removeAll()
    listener?.cancel(); listener = nil
    running = false
  }
  /// windows/src/app.cpp: appLog(said, "debug"), and the test's log in a driven run. NEVER a request's body.
  static func say(_ s: String) {
    NSLog("%@", s)
    if TestHooks.active { TestDriver.log(s) }
  }

  // ------------------------------------------------------------------ connections: one request, one answer, closed
  private func accept(_ nw: NWConnection) {
    guard listener != nil, clients.count < DebugPort.maxClients else { nw.cancel(); return }
    let c = DebugClient(id: nextId, nw: nw)
    nextId += 1
    clients[c.id] = c
    nw.stateUpdateHandler = { [weak self, weak c] st in
      guard let me = self, let c = c else { return }
      switch st {
      case .failed(_): c.nw.cancel(); if me.clients[c.id] === c { me.clients[c.id] = nil }
      case .cancelled: if me.clients[c.id] === c { me.clients[c.id] = nil }
      default: break
      }
    }
    nw.start(queue: .main)
    receive(c)
  }
  private func receive(_ c: DebugClient) {
    c.nw.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self, weak c] data, _, isComplete, error in
      guard let me = self, let c = c, me.clients[c.id] === c else { return }
      if let d = data, !d.isEmpty, !c.handled { me.feed(c, d) }
      if c.handled { return }                                // the answer is on its way: nothing more is read
      if isComplete || error != nil { me.drop(c); return }   // gone before the request was whole
      me.receive(c)
    }
  }
  private func drop(_ c: DebugClient) {
    c.nw.cancel()
    if clients[c.id] === c { clients[c.id] = nil }
  }
  /// The request reader: the head up to the blank line (16 KB at most), then a Content-Length body (1 MB at most). A request
  /// the reader cannot take is answered "bad request" (413 when too large), as windows/src/debugport.hpp onEvent does.
  private func feed(_ c: DebugClient, _ d: Data) {
    c.buf.append(d)
    if c.head == nil {
      guard let end = c.buf.range(of: Data([13, 10, 13, 10])) else {
        if c.buf.count > DebugPort.maxHead { bad(c, 413) }
        return
      }
      if end.lowerBound - c.buf.startIndex > DebugPort.maxHead { bad(c, 413); return }
      guard let h = DebugPort.parseHead(c.buf[c.buf.startIndex..<end.lowerBound]) else { bad(c, 400); return }
      if h.length > DebugPort.maxBody { bad(c, 413); return }
      c.head = h
      c.buf = Data(c.buf[end.upperBound...])
      // curl asks before it sends a large body, and waits a second for this
      if h.length > c.buf.count, !c.continued, (h.headers["expect"] ?? "").lowercased() == "100-continue" {
        c.continued = true
        c.nw.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { _ in })
      }
    }
    guard let h = c.head, c.buf.count >= h.length else { return }
    c.handled = true
    let body = String(decoding: c.buf.prefix(h.length), as: UTF8.self)
    c.buf = Data()
    handle(c.id, h, body)
  }
  private func bad(_ c: DebugClient, _ status: Int) {
    c.handled = true
    reply(c.id, status, DebugPort.plain, "bad request\n")
  }
  private static func parseHead(_ bytes: Data) -> DebugHead? {
    let lines = String(decoding: bytes, as: UTF8.self).components(separatedBy: "\r\n")
    guard let first = lines.first else { return nil }
    let parts = first.split(separator: " ", omittingEmptySubsequences: true)
    guard parts.count == 3, parts[2].hasPrefix("HTTP/1.") else { return nil }
    var h = DebugHead()
    h.method = String(parts[0]); h.target = String(parts[1])
    for line in lines.dropFirst() where !line.isEmpty {
      guard let colon = line.firstIndex(of: ":") else { return nil }
      let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
      let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
      if name.isEmpty { return nil }
      if h.headers[name] == nil { h.headers[name] = value }
    }
    // a body comes with a Content-Length (curl's -d / --data-binary send one); a chunked one is not read here
    if let te = h.headers["transfer-encoding"], !te.isEmpty, te.lowercased() != "identity" { return nil }
    if let cl = h.headers["content-length"] {
      guard let n = Int(cl), n >= 0 else { return nil }
      h.length = n
    }
    return h
  }
  /// one answer, then the connection is closed (a tool asks one thing at a time)
  private func reply(_ id: UInt64, _ status: Int, _ type: String, _ body: String) {
    guard let c = clients[id], !c.answered else { return }
    c.answered = true; c.handled = true
    let b = Data(body.utf8)
    var out = Data("HTTP/1.1 \(status) \(DebugPort.reason(status))\r\ncontent-type: \(type)\r\ncache-control: no-store\r\ncontent-length: \(b.count)\r\nconnection: close\r\n\r\n".utf8)
    out.append(b)
    let nw = c.nw
    nw.send(content: out, completion: .contentProcessed { [weak self] _ in
      nw.cancel()
      if let me = self, me.clients[id] === c { me.clients[id] = nil }
    })
  }
  private func json(_ id: UInt64, _ status: Int, _ o: JSONObject) {
    var text = "{\"ok\":false,\"error\":\"the answer could not be written as JSON\"}"
    if JSONSerialization.isValidJSONObject(o), let d = try? JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes]) {
      text = String(decoding: d, as: UTF8.self)
    }
    reply(id, status, "application/json; charset=utf-8", text + "\n")
  }
  private static func reason(_ status: Int) -> String {
    switch status {
    case 200: return "OK"
    case 400: return "Bad Request"
    case 403: return "Forbidden"
    case 404: return "Not Found"
    case 409: return "Conflict"
    case 413: return "Payload Too Large"
    case 503: return "Service Unavailable"
    case 504: return "Gateway Timeout"
    default: return "Error"
    }
  }

  // ------------------------------------------------------------------ the routes (windows/src/app.cpp debugRequest)
  /// A request this port answers at all: made on this computer, to this computer, and not by a web page
  /// (windows/src/debugport.hpp allowed()). nil = answered; else why not.
  static func refusal(_ headers: [String: String]) -> String? {
    if !(headers["origin"] ?? "").isEmpty { return "a request from a web page (it carries an Origin) is not answered" }
    var host = headers["host"] ?? ""
    if let colon = host.lastIndex(of: ":") { host = String(host[..<colon]) }
    if host != "127.0.0.1" && host != "localhost" { return "this port answers 127.0.0.1 and localhost only" }
    return nil
  }
  private func handle(_ id: UInt64, _ h: DebugHead, _ body: String) {
    if let why = DebugPort.refusal(h.headers) { reply(id, 403, DebugPort.plain, why + "\n"); return }
    var path = h.target
    if let q = path.firstIndex(of: "?") { path = String(path[..<q]) }
    while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
    switch (h.method, path) {
    case ("GET", "/json/version"), ("GET", "/"): json(id, 200, version())
    case ("GET", "/json"): json(id, 200, windowJSON())
    case ("POST", "/call"): call(id, body)
    case ("POST", "/do"): runDo(id, body)
    default: reply(id, 404, DebugPort.plain, "not a route of the debug port. The routes:\n" + DebugPort.routesText)
    }
  }
  /// GET /json/version: what this deck is
  private func version() -> JSONObject {
    var o: JSONObject = [:]
    o["product"] = Edition.productName
    o["version"] = String(cString: db_core_version())               // the core's ("0.9.0-native"), as Windows' kDeckVersion
    o["number"] = AppVersion.version                                 // the number people see ("0.9.0")
    o["build"] = AppVersion.buildTag
    o["edition"] = Edition.isPublic ? "public" : "private"
    o["shell"] = "mac"
    o["mode"] = app?.localHost != nil ? "local" : "remote"
    o["pid"] = Int(ProcessInfo.processInfo.processIdentifier)
    o["port"] = port
    o["windows"] = app?.testWindows.count ?? 0
    o["routes"] = ["GET /json/version", "GET /json", "POST /call", "POST /do"]
    return o
  }
  /// GET /json: what the first window knows of the deck (its meta: the tiles and the settings), and its own selection, the
  /// tiles it shows, its layout (tile id -> the grid cells it takes) and its size in points
  private func windowJSON() -> JSONObject {
    let all = app?.testWindows ?? []
    guard let w = all.first else { return ["meta": NSNull(), "window": NSNull(), "windows": 0] }
    var layout: JSONObject = [:]
    for id in w.layout.ids { layout[id] = w.layout.cells(of: id) }
    let size = w.window.contentView?.bounds.size ?? .zero
    var win: JSONObject = [:]
    win["index"] = w.testWindowIndex
    win["selected"] = w.selected ?? ""
    win["shown"] = w.testVisibleIds
    win["layout"] = layout
    win["width"] = Int(size.width)
    win["height"] = Int(size.height)
    return ["meta": w.meta.raw, "window": win, "windows": all.count]
  }
  /// POST /call {"fn":"<name>","args":[...]}: one call of the deck's call table through the first window's connection, the
  /// way its own buttons call; a call the deck has not answered in 30 s is answered as late (the tick below)
  private func call(_ id: UInt64, _ body: String) {
    let input = JSON.parse(body) as? JSONObject
    let fn = input?["fn"] as? String ?? ""
    let argsAny: Any = input?["args"] ?? [Any]()
    guard !fn.isEmpty, let args = argsAny as? [Any] else { json(id, 400, ["ok": false, "error": "send {\"fn\":\"<name>\",\"args\":[...]}"]); return }
    guard let w = app?.testWindows.first else { json(id, 503, ["ok": false, "error": "no window is open"]); return }
    if !w.testReady { json(id, 503, ["ok": false, "error": "the deck has not answered this window yet"]); return }
    calls[id] = Date()
    w.conn.call(fn, args) { [weak self] r in
      guard let me = self, me.calls.removeValue(forKey: id) != nil else { return }      // answered as late already, or the port is gone
      switch r {
      case .success(let v): me.json(id, 200, ["ok": true, "result": v ?? NSNull()])
      case .failure(let e): me.json(id, 200, ["ok": false, "error": e.message])
      }
    }
  }
  /// POST /do: the steps, through the test driver's runner (TestDriver.portDo); the answer is what they logged
  private func runDo(_ id: UInt64, _ body: String) {
    if doing { reply(id, 409, DebugPort.plain, "another /do is still running\n"); return }
    guard let app = app, !app.testWindows.isEmpty else { reply(id, 503, DebugPort.plain, "no window is open: a /do drives the first window\n"); return }
    doing = true
    let refused = TestDriver.portDo(app: app, text: body) { [weak self] out in
      guard let me = self else { return }
      me.doing = false
      me.reply(id, 200, DebugPort.plain, out)
    }
    if let r = refused { doing = false; reply(id, 400, DebugPort.plain, r) }
  }

  // ------------------------------------------------------------------ the tick (windows/src/app.cpp debugTick, from its blink timer)
  private func startTick() {
    tick?.invalidate()
    let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.onTick() }
    RunLoop.main.add(t, forMode: .common)
    tick = t
  }
  private func onTick() {
    let now = Date()
    for (id, since) in calls where now.timeIntervalSince(since) >= 30 {         // no connection waits for ever
      calls[id] = nil
      json(id, 504, ["ok": false, "error": "the deck did not answer in 30 s"])
    }
    for c in clients.values where !c.handled && now.timeIntervalSince(c.since) > 30 { drop(c) }   // a request never finished
  }

  // ------------------------------------------------------------------ the palette (windows/src/app.cpp paletteCommands)
  /// "Debug port: open for this run" / "Debug port: close": opened and closed without a restart, for this run only. The row
  /// opens this Mac's own `debugPort` default (Windows: config.json `debugPort`), else 9334.
  static func paletteRows(controller c: DeckWindowController?) -> [(title: String, hint: String, run: () -> Void)] {
    guard let app = NSApp.delegate as? AppDelegate else { return [] }
    if let p = app.debugPort, p.running {
      return [("Debug port: close", "open on 127.0.0.1:\(p.port): a tool on this computer can look at this deck and drive it", { [weak c] in
        app.stopDebugPort()
        DebugPort.say("debug port: closed from the palette")
        c?.note("The debug port is closed", seconds: 2.5)
      })]
    }
    return [("Debug port: open for this run", "off: lets a tool on this computer look at this deck and drive it, until the deck is closed (the same as starting it with --debug)", { [weak c] in
      let mine = TestHooks.active ? 0 : UserDefaults.standard.integer(forKey: "debugPort")
      app.startDebugPort(mine > 0 && mine < 65536 ? mine : DebugPort.defaultPort, fromPalette: true, noteTo: c)
    })]
  }
}
