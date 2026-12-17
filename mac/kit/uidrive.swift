// mac/kit/uidrive.swift - real mouse and keyboard events into ONE app, and pictures of that app's windows only.
// The app's own test driver (--do) hands its events to the window; these go through the system's event queue, as a
// hand's do. Built by kit.sh:  swiftc -O uidrive.swift -o uidrive
//
//   uidrive trust                         what macOS allows this terminal: "accessibility yes|no", "screen yes|no"
//   uidrive request                       ask macOS for both (its own dialogs)
//   uidrive windows <pid>                 the app's windows, front to back: id, layer, x y w h
//   uidrive info <pid>                    the main window: id, frame, the screen's scale
//   uidrive front <pid>                   bring the app forward
//   uidrive place <pid> <x> <y> <w> <h>   move and size the main window; `auto` = 1400x900, or what the screen has room for
//   uidrive ax <pid>                      the window's controls: role, name, centre (window points)
//   uidrive click <pid> <x> <y> [count] [right|cmd|shift|opt|ctrl]
//   uidrive move <pid> <x> <y>
//   uidrive drag <pid> <x1> <y1> <x2> <y2> [hold-ms]
//   uidrive scroll <pid> <x> <y> <lines> [times]        lines > 0 = back (up)
//   uidrive key <pid> <spec> [times]      cmd+shift+p, ctrl+c, opt+b, enter, esc, up, f5
//   uidrive chord <pid> <mods> <key> <key> ...          all the keys held together, then released (opt 1 3)
//   uidrive text <pid> <text>             typed key by key on the Mac's own keyboard layout
//   uidrive shot <pid> <png> [window|area]              window = the window alone; area = with its menus and sheets
//
// x y are points from the main window's top-left corner, title bar included: the same as pixels in kit.sh's 1x picture.
// SAFETY: nothing is sent unless the app is in front, and a click only where the app's own window is the top one. The
// area picture is refused when another app's window lies over it. Exit: 0 done, 1 usage, 3 not in front, 4 no app or
// window, 5 another app is at that point, 6 macOS has not allowed it.
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics

func die(_ text: String, _ code: Int32 = 1) -> Never {
  FileHandle.standardError.write((text + "\n").data(using: .utf8)!)
  exit(code)
}
func nap(_ ms: Int) { RunLoop.current.run(until: Date().addingTimeInterval(Double(ms) / 1000)) }

var args = Array(CommandLine.arguments.dropFirst())
guard !args.isEmpty else { die("usage: uidrive trust|request|windows|info|front|place|ax|click|move|drag|scroll|key|chord|text|shot ...") }
let cmd = args.removeFirst()
func num(_ i: Int) -> Double { guard i < args.count, let v = Double(args[i]) else { die("\(cmd): number \(i) is missing or not a number") }; return v }

// ------------------------------------------------------------------ windows
struct Win { let id: Int, pid: pid_t, rect: CGRect, layer: Int, alpha: Double, owner: String }
func windows() -> [Win] {                                  // front to back
  let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
  return raw.compactMap { d in
    guard let id = (d[kCGWindowNumber as String] as? NSNumber)?.intValue,
          let pid = (d[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
          let b = d[kCGWindowBounds as String] as? [String: Any],
          let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { return nil }
    return Win(id: id, pid: pid, rect: r, layer: (d[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0,
               alpha: (d[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1, owner: d[kCGWindowOwnerName as String] as? String ?? "?")
  }
}
func mainWindow(_ pid: pid_t) -> Win {
  if let w = windows().first(where: { $0.pid == pid && $0.layer == 0 && $0.rect.width > 200 && $0.rect.height > 120 }) { return w }
  die("no window of process \(pid) is on screen", 4)
}
func scale(of r: CGRect) -> CGFloat {
  var id = CGDirectDisplayID(0), n: UInt32 = 0
  guard CGGetDisplaysWithRect(r, 1, &id, &n) == .success, n > 0, let m = CGDisplayCopyDisplayMode(id), m.width > 0 else { return 1 }
  return CGFloat(m.pixelWidth) / CGFloat(m.width)
}

/// the window server's own, and the Dock's: one see-through window over the whole screen, whatever is under it
let overlays: Set<String> = ["Window Server", "Dock"]
/// ... so whether a point is on the Dock ITSELF is asked of accessibility, which sees the drawn part only
func onDock(_ p: CGPoint) -> Bool {
  var e: AXUIElement?, owner = pid_t(0)
  guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &e) == .success, let hit = e,
        AXUIElementGetPid(hit, &owner) == .success else { return false }
  return NSRunningApplication(processIdentifier: owner)?.bundleIdentifier == "com.apple.dock"
}
/// the screen without the menu bar and the Dock, in the top-left coordinates everything here uses
func freeArea() -> CGRect {
  guard let s = NSScreen.screens.first else { die("no screen", 4) }
  let v = s.visibleFrame
  return CGRect(x: v.minX, y: s.frame.height - v.maxY, width: v.width, height: v.height)
}

// ------------------------------------------------------------------ the app in front
func isFront(_ pid: pid_t) -> Bool {
  var v: CFTypeRef?
  let app = AXUIElementCreateApplication(pid)
  guard AXUIElementCopyAttributeValue(app, kAXFrontmostAttribute as CFString, &v) == .success, let b = v as? Bool else { return false }
  return b
}
func bringFront(_ pid: pid_t) {
  guard AXIsProcessTrusted() else { die("macOS has not allowed this terminal to control the Mac (Accessibility)", 6) }
  guard let app = NSRunningApplication(processIdentifier: pid) else { die("no app with process id \(pid)", 4) }
  for _ in 0..<30 {
    if isFront(pid) { return }
    app.activate(options: [.activateAllWindows])
    AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    nap(100)
  }
  die("the app would not come to the front", 3)
}
func point(_ pid: pid_t, _ x: Double, _ y: Double, check: Bool = true) -> CGPoint {
  let w = mainWindow(pid)
  let p = CGPoint(x: w.rect.minX + x, y: w.rect.minY + y)
  if check {
    guard let top = windows().first(where: { $0.rect.contains(p) && $0.alpha > 0 && !overlays.contains($0.owner) }) else { die("no window at \(x),\(y)", 5) }
    if top.pid != pid { die("\(top.owner) is at \(x),\(y), not the app: nothing sent", 5) }
    if onDock(p) { die("the Dock is at \(x),\(y): nothing sent (ui place auto keeps the window clear of it)", 5) }
  }
  return p
}

// ------------------------------------------------------------------ events
let source = CGEventSource(stateID: .hidSystemState)
func post(_ e: CGEvent?) { guard let e = e else { die("macOS made no event", 6) }; e.post(tap: .cghidEventTap) }
func mouse(_ t: CGEventType, _ p: CGPoint, _ b: CGMouseButton = .left, count: Int = 1, flags: CGEventFlags = []) {
  let e = CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: p, mouseButton: b)
  e?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
  e?.flags = flags
  post(e)
}
func keyEvent(_ code: Int, _ down: Bool, _ flags: CGEventFlags) {
  let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)
  e?.flags = flags
  post(e)
}
let modKeys: [String: (CGEventFlags, Int)] = [
  "cmd": (.maskCommand, kVK_Command), "shift": (.maskShift, kVK_Shift), "opt": (.maskAlternate, kVK_Option),
  "alt": (.maskAlternate, kVK_Option), "ctrl": (.maskControl, kVK_Control)]
let named: [String: Int] = [
  "enter": kVK_Return, "return": kVK_Return, "tab": kVK_Tab, "space": kVK_Space, "backspace": kVK_Delete, "delete": kVK_ForwardDelete,
  "esc": kVK_Escape, "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow,
  "pgup": kVK_PageUp, "pgdn": kVK_PageDown, "home": kVK_Home, "end": kVK_End, "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3,
  "f4": kVK_F4, "f5": kVK_F5, "f6": kVK_F6, "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10, "f11": kVK_F11, "f12": kVK_F12]

/// character -> key code and Shift, on the layout this Mac uses now
let layout: [String: (Int, Bool)] = {
  var out: [String: (Int, Bool)] = [:]
  guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
        let raw = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return out }
  let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
  data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
    guard let l = buf.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
    for shift in [false, true] {
      for code in 0..<51 where ![kVK_Return, kVK_Tab].contains(code) {
        var dead: UInt32 = 0, n = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let st = UCKeyTranslate(l, UInt16(code), UInt16(kUCKeyActionDown), shift ? UInt32(shiftKey >> 8) & 0xFF : 0,
                                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &n, &chars)
        if st == noErr, n > 0 { let s = String(utf16CodeUnits: chars, count: n); if out[s] == nil { out[s] = (code, shift) } }
      }
    }
  }
  return out
}()
func keySpec(_ spec: String) -> (Int, CGEventFlags, [Int]) {
  var parts = spec.lowercased().components(separatedBy: "+")
  if spec.hasSuffix("++") { parts = parts.filter { !$0.isEmpty } + ["+"] }
  guard let last = parts.popLast(), !last.isEmpty else { die("key: \(spec)?") }
  var flags: CGEventFlags = [], mods: [Int] = []
  for m in parts { guard let k = modKeys[m] else { die("key: \(m) is not cmd, shift, opt or ctrl") }; flags.insert(k.0); mods.append(k.1) }
  if let c = named[last] { return (c, flags, mods) }
  guard let c = layout[last] else { die("key: no \(last) on this keyboard layout") }
  if c.1 { flags.insert(.maskShift) }
  return (c.0, flags, mods)
}
func press(_ spec: String) {
  let (code, flags, mods) = keySpec(spec)
  for m in mods { keyEvent(m, true, flags); nap(8) }
  keyEvent(code, true, flags); nap(18); keyEvent(code, false, flags)
  for m in mods.reversed() { nap(8); keyEvent(m, false, []) }
}

// ------------------------------------------------------------------ the controls, by accessibility
func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil }
func frame(_ e: AXUIElement) -> CGRect? {
  guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute), CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
  var o = CGPoint.zero, z = CGSize.zero
  AXValueGetValue(p as! AXValue, .cgPoint, &o); AXValueGetValue(s as! AXValue, .cgSize, &z)
  return CGRect(origin: o, size: z)
}
var axLines = 0
func walk(_ e: AXUIElement, _ depth: Int, _ origin: CGPoint) {
  guard depth < 14, axLines < 400 else { return }
  let role = (attr(e, kAXRoleAttribute) as? String ?? "?").replacingOccurrences(of: "AX", with: "")
  let names = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXValueAttribute].compactMap { attr(e, $0) as? String }.filter { !$0.isEmpty }
  if !names.isEmpty || ["Button", "TextField", "CheckBox", "PopUpButton", "MenuItem", "Sheet"].contains(role), let f = frame(e), f.width > 0 {
    let text = names.joined(separator: " | ").replacingOccurrences(of: "\n", with: " ")
    print(String(repeating: " ", count: depth) + "\(role) \"\(text.prefix(110))\" at \(Int(f.midX - origin.x)) \(Int(f.midY - origin.y))")
    axLines += 1
  }
  for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(c, depth + 1, origin) }
}

// ------------------------------------------------------------------ the commands
func yes(_ b: Bool) -> String { b ? "yes" : "no" }
switch cmd {
case "trust":
  print("accessibility \(yes(AXIsProcessTrusted()))")
  print("screen \(yes(CGPreflightScreenCaptureAccess()))")
  exit(0)
case "request":
  _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
  _ = CGRequestPostEventAccess()
  _ = CGRequestScreenCaptureAccess()
  nap(500)
  exit(0)
default: break
}

guard !args.isEmpty, let pid = pid_t(args.removeFirst()), pid > 1 else { die("\(cmd): a process id comes first") }
switch cmd {
case "windows":
  for w in windows() where w.pid == pid { print("id=\(w.id) layer=\(w.layer) \(Int(w.rect.minX)) \(Int(w.rect.minY)) \(Int(w.rect.width)) \(Int(w.rect.height))") }
case "info":
  let w = mainWindow(pid)
  print("id=\(w.id) frame=\(Int(w.rect.minX)),\(Int(w.rect.minY)) \(Int(w.rect.width))x\(Int(w.rect.height)) scale=\(scale(of: w.rect)) front=\(yes(isFront(pid)))")
case "front":
  bringFront(pid)
case "place":
  bringFront(pid)
  guard let w = (attr(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement])?.first else { die("no window to place", 4) }
  var o = CGPoint.zero, z = CGSize.zero
  if args.first == "auto" {
    let f = freeArea(); z = CGSize(width: min(1400, f.width - 20), height: min(900, f.height - 20)); o = CGPoint(x: f.minX + 10, y: f.minY + 10)
  } else { o = CGPoint(x: num(0), y: num(1)); z = CGSize(width: num(2), height: num(3)) }
  AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &o)!)
  AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &z)!)
  nap(300)
  let r = mainWindow(pid).rect; print("\(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height))")
case "ax":
  guard AXIsProcessTrusted() else { die("macOS has not allowed this terminal to control the Mac (Accessibility)", 6) }
  let o = mainWindow(pid).rect.origin
  for w in (attr(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement]) ?? [] { walk(w, 0, o) }
case "move":
  bringFront(pid); mouse(.mouseMoved, point(pid, num(0), num(1)))
case "click":
  bringFront(pid)
  let p = point(pid, num(0), num(1)), rest = args.dropFirst(2)
  let count = rest.compactMap { Int($0) }.first ?? 1, right = rest.contains("right")
  var flags: CGEventFlags = []
  for r in rest { if let m = modKeys[r] { flags.insert(m.0) } }
  mouse(.mouseMoved, p); nap(60)
  for i in 1...max(1, min(count, 3)) {
    mouse(right ? .rightMouseDown : .leftMouseDown, p, right ? .right : .left, count: i, flags: flags); nap(35)
    mouse(right ? .rightMouseUp : .leftMouseUp, p, right ? .right : .left, count: i, flags: flags); nap(60)
  }
case "drag":
  bringFront(pid)
  let a = point(pid, num(0), num(1)), b = point(pid, num(2), num(3), check: false)
  let hold = args.count > 4 ? Int(num(4)) : 0
  mouse(.mouseMoved, a); nap(80); mouse(.leftMouseDown, a); nap(120)
  for i in 1...30 {
    let t = CGFloat(i) / 30
    mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)); nap(16)
  }
  nap(max(150, hold)); mouse(.leftMouseUp, b)
case "scroll":
  bringFront(pid)
  mouse(.mouseMoved, point(pid, num(0), num(1))); nap(60)
  for _ in 0..<(args.count > 3 ? max(1, Int(num(3))) : 1) {
    post(CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 1, wheel1: Int32(num(2)), wheel2: 0, wheel3: 0)); nap(30)
  }
case "key":
  guard let spec = args.first else { die("key: which?") }
  bringFront(pid)
  for _ in 0..<(args.count > 1 ? max(1, Int(num(1))) : 1) { press(spec); nap(40) }
case "chord":
  guard args.count >= 3 else { die("chord: <mods> <key> <key> ...") }
  bringFront(pid)
  var flags: CGEventFlags = [], mods: [Int] = []
  for m in args.removeFirst().lowercased().components(separatedBy: "+") { guard let k = modKeys[m] else { die("chord: \(m)?") }; flags.insert(k.0); mods.append(k.1) }
  let codes = args.map { keySpec($0).0 }
  for m in mods { keyEvent(m, true, flags); nap(20) }
  for c in codes { keyEvent(c, true, flags); nap(45) }
  nap(60)
  for c in codes { keyEvent(c, false, flags); nap(30) }
  for m in mods.reversed() { keyEvent(m, false, []); nap(20) }
case "text":
  bringFront(pid)
  for ch in args.joined(separator: " ") {
    let s = String(ch)
    if let (code, shift) = layout[s] {
      if shift { keyEvent(kVK_Shift, true, .maskShift); nap(4) }
      keyEvent(code, true, shift ? .maskShift : []); nap(8); keyEvent(code, false, shift ? .maskShift : [])
      if shift { keyEvent(kVK_Shift, false, []) }
    } else {                                              // not on this layout (an emoji): the event carries the character itself
      for down in [true, false] {
        let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down); var u = Array(s.utf16)
        e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: &u); e?.flags = []; post(e)
      }
    }
    nap(14)
  }
case "shot":
  guard let file = args.first else { die("shot: a file name") }
  guard CGPreflightScreenCaptureAccess() else { die("macOS has not allowed this terminal to record the screen", 6) }
  let w = mainWindow(pid), t = Process()
  t.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
  if args.count > 1, args[1] == "area" {
    for o in windows() {
      if o.id == w.id { break }
      if o.pid != pid, o.alpha > 0, !overlays.contains(o.owner), o.rect.intersects(w.rect) { die("\(o.owner) lies over the app: no picture taken", 5) }
    }
    t.arguments = ["-x", "-R", "\(Int(w.rect.minX)),\(Int(w.rect.minY)),\(Int(w.rect.width)),\(Int(w.rect.height))", file]
  } else { t.arguments = ["-x", "-o", "-l", String(w.id), file] }
  do { try t.run() } catch { die("screencapture: \(error)", 6) }
  t.waitUntilExit()
  guard t.terminationStatus == 0, FileManager.default.fileExists(atPath: file) else { die("screencapture gave no picture", 6) }
  print("\(Int(w.rect.width))x\(Int(w.rect.height)) scale=\(scale(of: w.rect))")
default: die("no command \(cmd)")
}
