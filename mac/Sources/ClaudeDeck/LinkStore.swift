// mac/Sources/ClaudeDeck/LinkStore.swift — audit package M21: where this Mac remembers a remote deck's link (the desk URL
// with its token) and which deck it was last on (this PC, or the remote one).
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain). Windows counterpart: the DPAPI-protected link in
// config.json (windows/src/config.hpp: cfg.link / setLink / forgetLink, and `mode`); the Electron deck has no such thing.
//
// THE LINK is a token that lets anyone act as a desk of that deck, so it lives in the login Keychain as a generic
// password (service = the edition's bundle id + ".link", account "deck-link"): never in UserDefaults, never logged,
// never in a dump (a dump says "link: remembered" or "link: none").
//
// WHY the Security framework and not /usr/bin/security (as MacCredentials.cpp does for the account sign-ins): that
// file READS an item Claude Code made, so `security` is already on the item's access list and reads it silently; a
// framework call would be a new requester and macOS would ask. Here it is the other way round: THIS app creates and
// reads its own item, so SecItem* is silent for it, and writing through `security add-generic-password -w <token>`
// would put the token on a command line that any process can list (`ps`). SecItem* keeps it in this process.
//
// THE MODE ("local" | "remote") is not a secret: UserDefaults key `deckMode`.
//
// A DRIVEN TEST RUN never touches the real Keychain or the real defaults (TestHooks.active): the store is a
// dictionary in memory, seeded from the environment (DECK_TEST_LINK, DECK_TEST_MODE) so "a link written before launch
// is read at launch" can be tested without a Keychain.
import Foundation
import Security

enum LinkStore {
  /// the Keychain service: <bundle id>.link (Edition.bundleId is the id make-app.sh writes into Info.plist)
  static var service: String { Edition.bundleId + ".link" }
  static let account = "deck-link"
  private static let modeKey = "deckMode"

  // the in-memory twin for a driven run
  private static var mem: [String: String] = [:]
  private static var seeded = false
  private static var memory: Bool {
    guard TestHooks.active else { return false }
    if !seeded {
      seeded = true
      let env = ProcessInfo.processInfo.environment
      if let l = env["DECK_TEST_LINK"], !l.isEmpty { mem["link"] = l }
      if let m = env["DECK_TEST_MODE"], !m.isEmpty { mem["mode"] = m }
    }
    return true
  }
  /// what the dump says about where the store is
  static var where_: String { TestHooks.active ? "memory" : "keychain" }

  private static func query() -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
  }

  // ------------------------------------------------------------------------------------------------ the link
  /// the remembered link's text, or nil (none, or the Keychain said no: then the first-run box asks again)
  static func read() -> String? {
    if memory { return mem["link"] }
    var q = query()
    q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
    var out: CFTypeRef?
    // VERIFY: SecItemCopyMatching with kSecReturnData answers a CFData in `out` (errSecSuccess); errSecItemNotFound = none
    guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data, let s = String(data: d, encoding: .utf8), !s.isEmpty else { return nil }
    return s
  }
  /// remember `link` (adds the item, or updates it when there is one). false = the Keychain refused (a locked or missing login keychain).
  @discardableResult static func write(_ link: String) -> Bool {
    if memory { mem["link"] = link; return true }
    let data = Data(link.utf8)
    var add = query()
    add[kSecValueData as String] = data
    add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
    let r = SecItemAdd(add as CFDictionary, nil)
    if r == errSecSuccess { return true }
    if r == errSecDuplicateItem { return SecItemUpdate(query() as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess }
    return false
  }
  /// forget it (`--forget`); nothing there is fine
  static func delete() {
    if memory { mem["link"] = nil; return }
    SecItemDelete(query() as CFDictionary)
  }
  /// the dump's words; never the link itself
  static var status: String { read() == nil ? "link: none" : "link: remembered" }

  // ------------------------------------------------------------------------------------------------ the mode
  /// "local", "remote", or nil (never chosen: the first-run box)
  static var mode: String? {
    get {
      if memory { return mem["mode"] }
      let m = UserDefaults.standard.string(forKey: modeKey)
      return m == "local" || m == "remote" ? m : nil
    }
    set {
      if memory { mem["mode"] = newValue; return }
      if let v = newValue { UserDefaults.standard.set(v, forKey: modeKey) } else { UserDefaults.standard.removeObject(forKey: modeKey) }
    }
  }
}
