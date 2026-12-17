// mac/Sources/ClaudeDeck/AppVersion.swift — release 41 (decided 2026-12-17: 0.9 for 41, 1.0 for 42): "Flight Deck 0.9.0, build
// <tag>" in Settings and in About, in native's words (windows/src/app.cpp aboutLine). The number is the app's
// CFBundleShortVersionString, which make-app.sh takes from the repo's VERSION file; the build is its DeckBuildTag (the release's
// tag, else <commit date>-<commit>), also handed to the deck (DBOptions.build: getSettings deckBuild, the pages' Settings). A
// binary run outside its bundle (the tests, `swift run`) has the core's number and no build (CLAUDE_DECK_BUILD_TAG names one).
import AppKit
import DeckCoreBridge

enum AppVersion {
  private static func info(_ k: String) -> String? {
    let v = (Bundle.main.infoDictionary?[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return v.isEmpty ? nil : v
  }
  /// the number ("0.9.0"): the bundle's, else the core's without its "-native" (version.hpp kNativeDeckNumber)
  static var version: String {
    if let v = info("CFBundleShortVersionString") { return v }
    let c = String(cString: db_core_version())
    return c.hasSuffix("-native") ? String(c.dropLast(7)) : c
  }
  /// the build's tag, "" = none
  static var buildTag: String { info("DeckBuildTag") ?? (ProcessInfo.processInfo.environment["CLAUDE_DECK_BUILD_TAG"] ?? "") }
  /// "Flight Deck 0.9.0, build <tag>" (no build: "Flight Deck 0.9.0")
  static var text: String { "\(Edition.productName) \(version)" + (buildTag.isEmpty ? "" : ", build \(buildTag)") }
  /// app.cpp aboutLine: this app's line; a deck of another number or build (a remote) says both
  static func aboutLine(_ s: JSONObject) -> String {
    let dv = s.str("deckVersion"), db = s.str("deckBuild")
    let deck = dv.isEmpty ? "" : "\(Edition.productName) \(dv)" + (db.isEmpty ? "" : ", build \(db)")
    if deck.isEmpty || deck == text { return text }
    return deck + " (the deck) \u{00B7} this window: " + text
  }

  /// the About panel (the app menu's first row): the standard panel, the number and the build said once
  static func showAbout() {
    // VERIFY: orderFrontStandardAboutPanel(options:) shows applicationVersion as "Version …" and leaves out "( )" for an empty version
    NSApp.orderFrontStandardAboutPanel(options: [
      .applicationName: Edition.productName,
      .applicationVersion: buildTag.isEmpty ? version : "\(version), build \(buildTag)",
      .version: "",
    ])
    NSApp.activate(ignoringOtherApps: true)
  }
}

/// the menu row's target (an NSMenuItem needs an object for its action)
final class AboutTarget: NSObject {
  static let shared = AboutTarget()
  @objc func show(_ sender: Any?) { AppVersion.showAbout() }
}
