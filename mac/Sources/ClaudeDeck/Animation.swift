// mac/Sources/ClaudeDeck/Animation.swift — the one animation clock (audit package M06): css `body.anim-on` keyframes
// (ultra-pulse, rainbow-hue, ask-pulse / desk-attn-pulse) and css transitions (the bars' width ease), for the tile face,
// the asks tile and the pane names. UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
// Windows counterpart: windows/src/sidebar.cpp `trans` / `pulse` / `hueDeg` / `easeInOut` / `animRegion`, ui.hpp
// `State::animMs` / `transMs`. Electron: renderer/style.css keyframes ultra-pulse, rainbow-hue, ask-pulse, desk-attn-pulse.
//
// ONE timer. A view that draws something moving calls `DeckAnimation.shared.moving(self)` from its draw; the timer asks
// every such view to repaint (`needsDisplay`) and forgets them; the repaint registers them again. A tick that finds no
// view stops the timer, so an idle deck has no timer at all (the driver's `dump anim` says `timer 0`).
import AppKit

final class DeckAnimation {
  static let shared = DeckAnimation()
  /// Settings -> Animations (meta.settings.animations; a missing key is ON, as windows/src/app.cpp animOn())
  private(set) var on = true
  private let epoch = Date()
  /// the driver can stop the clock so a picture is the same every run (`anim freeze <ms>`)
  var frozenMs: Double?
  private var timer: Timer?
  private let views = NSHashTable<NSView>.weakObjects()
  private(set) var ticks = 0
  var timerRunning: Bool { timer != nil }
  var movingCount: Int { views.count }

  /// called with every meta's settings (TileListView.set)
  func configure(_ settings: JSONObject) {
    let v = (settings["animations"] as? Bool) ?? ((settings["animations"] as? NSNumber)?.boolValue ?? true)
    if v == on { return }
    on = v
    if !on { stop() }
  }
  var ms: Double { frozenMs ?? Date().timeIntervalSince(epoch) * 1000 }

  // ---- phases (all from the one clock)
  /// css `ease-in-out` = cubic-bezier(0.42, 0, 0.58, 1): y for x
  static func easeInOut(_ x: Double) -> Double { Bezier.solve(0.42, 0, 0.58, 1, x) }
  /// a keyframe pair `0%, 100% { a } 50% { b }` with ease-in-out on each half: 0 at the ends, 1 in the middle
  func pulse(_ periodMs: Double) -> Double {
    let q = ms.truncatingRemainder(dividingBy: periodMs) / periodMs
    return DeckAnimation.easeInOut(q < 0.5 ? q * 2 : (1 - q) * 2)
  }
  /// `rainbow-hue … linear infinite`: the angle now, in 2 degree steps
  func hueDeg(_ periodMs: Double) -> Double { (ms.truncatingRemainder(dividingBy: periodMs) / periodMs * 180).rounded(.down) * 2 }

  // ---- the timer
  /// the view draws something that moves: it is asked to repaint on the next tick (a no-op with animations off)
  func moving(_ v: NSView) {
    guard on else { return }
    views.add(v)
    if timer == nil { start() }
  }
  private func start() {
    let t = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(t, forMode: .common)               // .common: it keeps going while a menu or a drag tracks
    timer = t
  }
  private func stop() { timer?.invalidate(); timer = nil; views.removeAllObjects(); transitions.removeAll() }
  private func tick() {
    ticks += 1
    let vs = views.allObjects
    views.removeAllObjects()
    if vs.isEmpty { stop(); return }
    for v in vs where v.window != nil { v.needsDisplay = true }   // their draw() calls moving() again while they still move
  }

  // ---- css transitions: `transition: width 400ms ease`
  private struct Trans { var from: Double, to: Double, start: Double }
  private var transitions: [String: Trans] = [:]
  /// The value `key` has now on its way to `target` over `dur` ms with css `ease`. A value seen for the first time is
  /// simply there (an element's first style never transitions); a changed target turns from wherever the value is now.
  /// Animations off: the target, at once. `view` is repainted until the value arrives.
  func trans(_ key: String, _ target: Double, dur: Double, in view: NSView) -> Double {
    guard on else { return target }
    let now = ms
    guard var t = transitions[key] else { transitions[key] = Trans(from: target, to: target, start: now); return target }
    func at(_ t: Trans) -> Double {
      let q = dur > 0 ? (now - t.start) / dur : 1
      if q >= 1 || t.from == t.to { return t.to }
      return t.from + (t.to - t.from) * Bezier.solve(0.25, 0.1, 0.25, 1, max(0, q))
    }
    if t.to != target { t = Trans(from: at(t), to: target, start: now); transitions[key] = t }
    let v = at(t)
    if v != t.to { moving(view) }
    return v
  }
}

enum Bezier {
  /// css cubic-bezier(x1, y1, x2, y2): y for x (Newton, then bisection)
  static func solve(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ x: Double) -> Double {
    if x <= 0 { return 0 }
    if x >= 1 { return 1 }
    func bx(_ t: Double) -> Double { let u = 1 - t; return 3 * u * u * t * x1 + 3 * u * t * t * x2 + t * t * t }
    func by(_ t: Double) -> Double { let u = 1 - t; return 3 * u * u * t * y1 + 3 * u * t * t * y2 + t * t * t }
    var t = x
    for _ in 0..<8 {
      let u = 1 - t
      let err = bx(t) - x
      let d = 3 * u * u * x1 + 6 * u * t * (x2 - x1) + 3 * t * t * (1 - x2)
      if abs(err) < 1e-5 || d == 0 { break }
      t = max(0, min(1, t - err / d))
    }
    return by(t)
  }
}

// ---------------------------------------------------------------------------------------------- colour helpers
enum Tint {
  static func mix(_ a: NSColor, _ b: NSColor, _ p: Double) -> NSColor {
    let x = a.usingColorSpace(.sRGB) ?? a, y = b.usingColorSpace(.sRGB) ?? b, q = CGFloat(p)
    return NSColor(srgbRed: x.redComponent + (y.redComponent - x.redComponent) * q, green: x.greenComponent + (y.greenComponent - x.greenComponent) * q,
                   blue: x.blueComponent + (y.blueComponent - x.blueComponent) * q, alpha: x.alphaComponent + (y.alphaComponent - x.alphaComponent) * q)
  }
  /// css filter hue-rotate(deg) on one colour (windows/src/sidebar.cpp hueRot)
  static func hueRot(_ c: NSColor, _ deg: Double) -> NSColor {
    if deg == 0 { return c }
    let k = c.usingColorSpace(.sRGB) ?? c
    let a = deg * .pi / 180, co = cos(a), si = sin(a)
    let r = Double(k.redComponent), g = Double(k.greenComponent), b = Double(k.blueComponent)
    func cl(_ v: Double) -> CGFloat { CGFloat(max(0, min(1, v))) }
    return NSColor(srgbRed: cl(r * (0.213 + co * 0.787 - si * 0.213) + g * (0.715 - co * 0.715 - si * 0.715) + b * (0.072 - co * 0.072 + si * 0.928)),
                   green: cl(r * (0.213 - co * 0.213 + si * 0.143) + g * (0.715 + co * 0.285 + si * 0.140) + b * (0.072 - co * 0.072 - si * 0.283)),
                   blue: cl(r * (0.213 - co * 0.213 - si * 0.787) + g * (0.715 - co * 0.715 + si * 0.715) + b * (0.072 + co * 0.928 + si * 0.072)), alpha: k.alphaComponent)
  }
  /// the max-effort rainbow and the ultracode purple (30-tiles.js / style.css), as gradient stops
  static let rainbow: [(CGFloat, UInt32)] = [(0, 0xff5f6d), (0.25, 0xffc371), (0.5, 0xc4f26a), (0.75, 0x4fd1ff), (1, 0xb388ff)]
  static let purple: [(CGFloat, UInt32)] = [(0, 0xc084fc), (1, 0x6d28d9)]
  static func gradient(_ stops: [(CGFloat, UInt32)], hue: Double = 0, alpha: CGFloat = 1) -> NSGradient? {
    NSGradient(colors: stops.map { hueRot(Theme.rgb($0.1, alpha: alpha), hue) }, atLocations: stops.map { $0.0 }, colorSpace: .sRGB)   // VERIFY: init(colors:atLocations:colorSpace:) takes a [CGFloat] (it is a pointer parameter in the header)
  }
  /// `rampAt`: the bar's colour at `t` (0…1) between two css hex colours, in HSL like the JS (hsl() written with toFixed(0))
  static func ramp(_ from: String, _ to: String, _ t: Double) -> NSColor {
    guard let a = hsl(from), let b = hsl(to) else { return Theme.green }
    var dh = b.h - a.h
    if dh > 180 { dh -= 360 }
    if dh < -180 { dh += 360 }
    let h = (a.h + dh * t + 360).truncatingRemainder(dividingBy: 360), s = a.s + (b.s - a.s) * t, l = a.l + (b.l - a.l) * t
    return fromHSL(h.rounded(), s.rounded(), l.rounded())
  }
  static func hsl(_ hex: String) -> (h: Double, s: Double, l: Double)? {
    var s = hex.trimmingCharacters(in: .whitespaces)
    if s.hasPrefix("#") { s.removeFirst() }
    if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
    guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
    let r = Double((v >> 16) & 0xFF) / 255, g = Double((v >> 8) & 0xFF) / 255, b = Double(v & 0xFF) / 255
    let mx = max(r, g, b), mn = min(r, g, b), l = (mx + mn) / 2, d = mx - mn
    var h = 0.0, sat = 0.0
    if d != 0 {
      sat = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
      if mx == r { h = (g - b) / d + (g < b ? 6 : 0) } else if mx == g { h = (b - r) / d + 2 } else { h = (r - g) / d + 4 }
      h *= 60
    }
    return (h, sat * 100, l * 100)
  }
  static func fromHSL(_ h: Double, _ s: Double, _ l: Double) -> NSColor {
    let s = s / 100, l = l / 100
    func f(_ n: Double) -> Double { let k = (n + h / 30).truncatingRemainder(dividingBy: 12); return l - s * min(l, 1 - l) * max(-1, min(k - 3, min(9 - k, 1))) }
    return NSColor(srgbRed: CGFloat(f(0)), green: CGFloat(f(8)), blue: CGFloat(f(4)), alpha: 1)
  }
}

// ---------------------------------------------------------------------------------------------- ages tick without a meta
/// "5m" becomes "6m" with no new meta (30-tiles.js refreshes the ages on its own timer): every tile list is laid out again
/// every 20 s (the age's width, and with it the title's, can change). TileListView.ageText measures against `nowMs`.
final class AgeTicker {
  static let shared = AgeTicker()
  private let lists = NSHashTable<TileListView>.weakObjects()
  private var timer: Timer?
  var seconds: TimeInterval = 20
  func watch(_ l: TileListView) {
    lists.add(l)
    if timer != nil { return }
    let t = Timer(timeInterval: seconds, repeats: true) { [weak self] _ in self?.lists.allObjects.forEach { $0.relayout() } }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }
  var running: Bool { timer != nil }
}
