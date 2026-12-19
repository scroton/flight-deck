// mac/Sources/ClaudeDeck/LoginItem.swift — audit B13 (release 41): start the deck when I sign in to this Mac. Windows offers
// it as install.ps1 -AutoStart (a shortcut in the Startup folder); the Mac app has its own login item (SMAppService.mainApp,
// macOS 13), switched on and off from Settings > Layout at once, without Save. Only the app in its bundle can have one: a bare
// binary (the tests, `swift run`) shows the box off and greyed.
import AppKit
import ServiceManagement

enum LoginItem {
  static var inBundle: Bool { Bundle.main.bundleURL.pathExtension == "app" }
  // VERIFY: SMAppService.mainApp.status / register() / unregister() (ServiceManagement, macOS 13)
  static var isOn: Bool { inBundle && SMAppService.mainApp.status == .enabled }
  static var needsApproval: Bool { inBundle && SMAppService.mainApp.status == .requiresApproval }
  static let text = "Start the deck when I sign in to this Mac"
  static let tip = "macOS starts the app when you sign in (System Settings > General > Login Items lists it). Takes effect at once, without Save."
  /// on = register, off = unregister; what went wrong, in words, or nil
  static func set(_ on: Bool) -> String? {
    guard inBundle else { return "Only the app itself (Flight Deck.app) can start at sign-in." }
    do {
      if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    } catch { return "macOS refused: \(error.localizedDescription)" }
    return needsApproval ? "Approve it in System Settings > General > Login Items." : nil
  }
}
