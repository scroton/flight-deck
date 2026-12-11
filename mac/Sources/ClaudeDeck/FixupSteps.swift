// mac/Sources/ClaudeDeck/FixupSteps.swift - fix-up 1 (found on the macOS runners): the test driver's words for the sidebar's tool row.
// `mfx1sidebar <width>`  the sidebar's width in points (the split view's divider; the least is Theme.sidebarMinWidth)
// `dump mfx1`            `toolrow ...` : settings=<0|1> inside=<0|1> order-ok=<0|1> some-hidden=<0|1> sidebar=<w> hidden=<keys>
//                        inside = every shown tool button's right edge is within the sidebar; order-ok = what the narrow rule hid
//                        is the FIRST k of the hide order (the Settings > Tiles order, then Past, Elsewhere, New terminal, palette)
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
import AppKit

enum FixupSteps {
  private static var done = false
  /// called from SidebarView.init; a second window must not register the words twice
  static func registerOnce() {
    if done { return }
    done = true
    TestSteps.step { cmd, rest, args, win in
      guard cmd == "mfx1sidebar" else { return nil }
      guard let w = args.first.flatMap({ Double($0) }) else { TestDriver.log("BAD STEP: mfx1sidebar <width>"); return false }
      // VERIFY: the sidebar's superview is the split view and setPosition moves its divider (the delegate's constrain* clamp it to 220...)
      guard let split = win.sidebar.superview as? NSSplitView else { TestDriver.log("NO SPLIT: mfx1sidebar (the sidebar's superview is not the split view)"); return false }
      split.setPosition(CGFloat(max(Double(Theme.sidebarMinWidth), w)), ofDividerAt: 0)
      split.adjustSubviews()
      win.sidebar.layoutSubtreeIfNeeded()
      return true
    }
    TestSteps.dump { what, win in
      guard what.trimmingCharacters(in: .whitespaces) == "mfx1" else { return nil }
      return toolRow(win.sidebar)
    }
  }

  private static func toolRow(_ sb: SidebarView) -> [String] {
    sb.layoutSubtreeIfNeeded()
    var out: [String] = []
    let side = sb.testFrame(sb.bounds)                              // the sidebar in the driver's coordinates (content, y down)
    let toolKinds: Set<String> = ["tool", "new-tile", "elsewhere", "past"]
    let zones = sb.testZones().filter { toolKinds.contains($0.kind) && $0.frame.height > 0 && $0.frame.height < 60 }
    let shown = Set(zones.map { $0.id.isEmpty ? $0.kind : $0.id })    // "new-tile" / "elsewhere" / "past" have no id
    var inside = true
    for z in zones {
      if z.frame.maxX > side.maxX + 0.5 || z.frame.minX < side.minX - 0.5 { inside = false }
      out.append("toolrow-zone \(z.kind) \(z.id.isEmpty ? "-" : z.id) x=\(Int(z.frame.minX)) right=\(Int(z.frame.maxX))")
    }
    // what is NOT shown, from the registry (the restart button is also off while the deck offers no restart: not the narrow rule's doing)
    let keys = SidebarTools.all.map { t -> String in t.zoneId.isEmpty ? t.id : t.zoneId }
    let supported = RestartStrip.info(sb.list.meta).supported
    let hidden = Set(keys.filter { !shown.contains($0 == "terminal" ? "new-tile" : $0) && ($0 != "restart-btn" || supported) })
    // the narrow rule's order, limited to the tools there are: what is hidden must be exactly the first k of it
    let order = (SettingsExtras.toolHideClean(SettingsExtras.toolHideOrder) + SidebarView.toolFallback).filter { keys.contains($0) && ($0 != "restart-btn" || supported) }
    let orderOK = Set(order.prefix(hidden.count)) == hidden
    let list = order.filter { hidden.contains($0) }
    out.insert("toolrow settings=\(shown.contains("settings-btn") ? 1 : 0) inside=\(inside ? 1 : 0) order-ok=\(orderOK ? 1 : 0) some-hidden=\(hidden.isEmpty ? 0 : 1) sidebar=\(Int(side.width)) hidden=\(list.isEmpty ? "-" : list.joined(separator: ","))", at: 0)
    return out
  }
}
