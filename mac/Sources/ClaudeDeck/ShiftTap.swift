// mac/Sources/ClaudeDeck/ShiftTap.swift — a lone tap of Shift as another zoom key (audit package M04).
// Settings > Layout "A tap of Shift alone zooms" (`shiftTapZoom`, off by default; 2026-12-09: "the single press and
// the guards, but not double tapped"). The RULE is core/input/shifttap.hpp, reached through db_shifttap_* (bridge
// package M02, replays every vector of core/test/input/shifttap-vectors.json); this file is only what the window knows
// about the moment, as windows/src/app.cpp shiftTapFlags / shiftTapUp / shiftTapFire and renderer/js/85-focus.js
// (shiftTapFlags, the listeners) say it:
//   - any other key, a mouse button, the wheel or the window losing the keyboard ends a press in progress;
//   - Ctrl / Option / Cmd held, both Shift keys, a mouse button held: never a tap;
//   - not in a text box, not with a panel open, not while an input method composes, not behind the ask pane;
//   - it acts a moment after the RELEASE (db_shifttap_settle_ms), unless a key or a button goes down in that moment,
//     and then as the zoom key does: a walk is committed first, an open ask screen closes, else the pane zooms.
// Fed from NSEvent `flagsChanged` by WalkAndFocus's one local event monitor (installed in register()).
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
import AppKit
import DeckCoreBridge

/// one window's tap: the bridge's state machine, which Shift keys are down (1 left, 2 right), a tap waiting out its quiet moment
final class ShiftTapState {
  let handle: OpaquePointer = db_shifttap_create()          // VERIFY: DBShiftTap* imports as OpaquePointer! (as DBLayout* does in GridLayout)
  var sides = 0
  var waiting: Timer?
  var heldMs = 0.0
  deinit { waiting?.invalidate(); db_shifttap_destroy(handle) }
}

enum ShiftTapper {
  /// kVK_Shift / kVK_RightShift
  private static let leftShift: UInt16 = 56, rightShift: UInt16 = 60
  /// the other modifier keys' codes and flags: pressing one of them ends a tap in progress, releasing one does not
  private static let otherModifiers: [UInt16: NSEvent.ModifierFlags] = [
    59: .control, 62: .control, 58: .option, 61: .option, 55: .command, 54: .command, 57: .capsLock, 63: .function]

  private static func nowMs() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

  /// what is true at this moment (windows/src/app.cpp shiftTapFlags)
  static func flags(_ c: DeckWindowController, mods: NSEvent.ModifierFlags, sides: Int) -> Int32 {
    var f: Int32 = 0
    if mods.contains(.control) || mods.contains(.option) || mods.contains(.command) { f |= DB_SHIFTTAP_MODS }
    if sides == 3 { f |= DB_SHIFTTAP_BOTH }
    if NSEvent.pressedMouseButtons != 0 { f |= DB_SHIFTTAP_MOUSE }          // VERIFY: a button held shows here for a synthetic run too (a test posts none)
    if blocked(c) { f |= DB_SHIFTTAP_BLOCKED }
    return f
  }
  /// the place does not allow it: the setting off, a panel, a text box (the field editor is the first responder), a
  /// composition, the ask pane (its page is another document: no tap there)
  static func blocked(_ c: DeckWindowController) -> Bool {
    if !c.meta.setting.bool("shiftTapZoom") { return true }
    if c.panel != nil || c.askPane.isOpen { return true }
    if c.window.firstResponder !== c.area { return true }
    if c.area.hasMarkedText() { return true }
    return false
  }

  /// a key, a button, the wheel, the keyboard gone elsewhere: a press in progress is no tap, a tap waiting is dropped
  static func stop(_ c: DeckWindowController) {
    let s = c.m04.tap
    db_shifttap_cancel(s.handle)
    dropWaiting(s)
  }
  private static func dropWaiting(_ s: ShiftTapState) { s.waiting?.invalidate(); s.waiting = nil }

  /// NSEvent.flagsChanged. `flags` = the modifier flags AFTER the change.
  static func flagsChanged(_ c: DeckWindowController, keyCode: UInt16, flags now: NSEvent.ModifierFlags) {
    let s = c.m04.tap
    guard keyCode == leftShift || keyCode == rightShift else {
      if let f = otherModifiers[keyCode], now.contains(f) { stop(c) }          // another modifier went DOWN: not a lone Shift
      return
    }
    let bit = keyCode == leftShift ? 1 : 2
    let t = nowMs()
    if now.contains(.shift) && s.sides & bit == 0 {                            // this Shift went down
      dropWaiting(s)
      s.sides |= bit
      db_shifttap_down(s.handle, t, flags(c, mods: now, sides: s.sides))
    } else if s.sides & bit != 0 {                                             // it came up (flags are read BEFORE the side is cleared: "both")
      let f = flags(c, mods: now, sides: s.sides)
      s.sides = now.contains(.shift) ? s.sides & ~bit : 0
      up(c, f, t)
    } else if !now.contains(.shift) {
      s.sides = 0                                                              // a release we never saw the press of
    }
  }

  private static func up(_ c: DeckWindowController, _ f: Int32, _ t: Double) {
    let s = c.m04.tap
    var held = 0.0
    guard db_shifttap_up(s.handle, t, f, 0, &held) != 0 else { return }       // 0 = the default limit (300 ms)
    dropWaiting(s)
    s.heldMs = held
    s.waiting = Timer.scheduledTimer(withTimeInterval: Double(db_shifttap_settle_ms()) / 1000, repeats: false) { [weak c] _ in
      guard let c = c else { return }
      fire(c)
    }
  }

  private static func fire(_ c: DeckWindowController) {
    let s = c.m04.tap
    guard s.waiting != nil else { return }
    s.waiting = nil
    WalkAndFocus.log("a tap of Shift (held \(Int(s.heldMs)) ms): the zoom key")
    WalkAndFocus.commit(c)                                                     // as any key that is not a step does
    WalkAndFocus.zoomKey(c)
  }

  /// the test driver's `shift down|up`: the same path as a real flagsChanged
  static func testShift(_ c: DeckWindowController, down: Bool) {
    flagsChanged(c, keyCode: leftShift, flags: down ? [.shift] : [])
  }
}
