// mac/Sources/ClaudeDeck/Updater.swift — the Mac deck updates itself from its edition's releases (the twin of
// windows/src/update.hpp, for an .app).
//
// 2026-12-21 (ask page r50), of four ways: "Update itself, checked like the one-command install". So, off the
// main thread:
//   1. the latest release of the edition's releases repo (core/deck/edition.hpp kReleasesRepo, GitHub's API) - or, for a
//      test, the folder CLAUDE_DECK_UPDATE_FROM names, holding the same files. A release whose tag is this app's own
//      build ("native-" + the bundle's DeckBuildTag) = up to date;
//   2. its SHA256SUMS, and the Mac zip that list names (*-mac-universal.zip). The zip's name carries the version: one
//      that is not newer than this app's = up to date (a release may carry the previous Mac zip, when its Mac app was
//      not built: 0.9.2 of 2026-12-19 did);
//   3. THE SIGNATURE, WHERE THIS MAC CAN CHECK ONE: with gpg on the Mac (Homebrew's; macOS ships none) the list's
//      signature must be the edition's release key's (VALIDSIG <kReleaseKey>, in a throwaway keyring holding only the
//      KEYS file of this app's bundle), or nothing more happens. Without gpg the list is trusted as GitHub's HTTPS gave
//      it: what install.sh does. The outcome says which of the two it was;
//   4. the zip is downloaded, its SHA-256 must be the list's; unpacked with ditto beside the app (the same volume); the
//      app inside must be this edition's (its bundle id), at the version the name said, and its code signature must hold
//      (the ad-hoc one make-app.sh puts on it: a damaged copy fails it);
//   5. the app is swapped in at this app's own path (FileManager.replaceItemAt: one rename). The running program goes on
//      from the old files it has open; DeckHost's fingerprint (its program's size and time stamp) changes, so the CORE
//      offers the restart as it does on Windows (the restart strip: Restart when quiet / Later), and the palette has
//      "Restart to finish the update". The restart starts the program at the same path: the new one, sessions kept.
// A file this app downloads carries no quarantine mark, so macOS does not stop the new app at its first start (the
// app has no paid Apple signature: mac/INSTALL.md).
//
// By hand: the palette's "Check for updates" (only an app in its bundle has the row). By itself: a setting of this Mac
// (Settings > Layout, UserDefaults `autoUpdate`), OFF unless ticked - 30 s after the start, then every 6 hours.
// Never in a test run, except from a test's own folder.
// Proven by the release job of .github/workflows/mac.yml (a copy of the built app updated from a folder to a made-up
// 9.9.9; a wrong checksum; a release with nothing newer; where gpg is: a signature that is not the release key's, and
// the edition's latest real release, fetched by the job into a folder, taken on the release key's signature). Not seen
// on a real Mac; the app's OWN reading of GitHub (the API's answer, the downloads) was never run by a test.

import AppKit
import CryptoKit
import DeckCoreBridge

enum Updater {
  static let autoKey = "autoUpdate"
  static let text = "Look for a newer version by itself, and put it in place"
  static let tip = "On: half a minute after it starts, and every 6 hours, this deck looks at its releases on GitHub. A newer one is downloaded, checked (its checksum; its signature too when gpg is on this Mac) and put in place of this app; the deck then offers a restart, which keeps your sessions. Off: only when you ask (the command palette: Check for updates). A setting of this Mac only."
  static var auto: Bool { UserDefaults.standard.bool(forKey: autoKey) }

  enum Outcome { case upToDate(String), updated(String, String), failed(String) }     // updated: the version, how it was vouched for

  private(set) static var ready = false          // a newer app is in place: a restart finishes it
  private(set) static var busy = false
  private(set) static var last = "never looked"  // the last outcome, as said (`dump update`)
  private static var timer: Timer?

  /// this app, when it runs from its bundle (a bare program has nothing to replace)
  static var bundleURL: URL? { let u = Bundle.main.bundleURL; return u.pathExtension == "app" ? u : nil }
  static var testFolder: String { ProcessInfo.processInfo.environment["CLAUDE_DECK_UPDATE_FROM"] ?? "" }
  /// the palette shows the rows
  static var available: Bool { bundleURL != nil }

  // ------------------------------------------------------------------------------------------------ asking
  static func check(_ c: DeckWindowController?, byHand: Bool) {
    if busy { if byHand { c?.note("An update check is running already.", seconds: 4) }; return }
    guard let app = bundleURL else { finish(c, .failed("this deck does not run from an app bundle"), byHand); return }
    if TestHooks.active && testFolder.isEmpty { finish(c, .failed("a test run looks at no release"), byHand); return }
    busy = true
    let ownVersion = AppVersion.version, ownTag = AppVersion.buildTag
    DispatchQueue.global(qos: .utility).async {
      let o = run(app: app, ownVersion: ownVersion, ownTag: ownTag)
      let models = publishedModels()             // with the same look: the edition's published Claude models
      DispatchQueue.main.async { [weak c] in
        busy = false; finish(c, o, byHand)
        // (a local deck's own list only: a remote desk's deck fetches its own; the core keeps what has the shape of an id)
        if let c = c, c.conn.isLocal, let ids = models { c.conn.call("publishedModels", [ids]) }
      }
    }
  }
  /// The edition's published list of Claude model ids (windows/src/update.hpp fetchModels; core/deck/tilemodel.hpp
  /// buildModels; 2026-12-24): `models.json` on the release tagged `models` of the releases repo,
  /// { "claude": ["claude-opus-5-7", ...] }. A test reads its folder's. No such file: nil, and nothing is said.
  private static func publishedModels() -> [String]? {
    var data: Data?
    let folder = testFolder
    if !folder.isEmpty { data = try? Data(contentsOf: URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent("models.json")) }
    else if let u = URL(string: "https://github.com/\(String(cString: db_edition_releases_repo()))/releases/download/models/models.json") { data = http(u, cap: 1 << 16) }
    guard let d = data, let j = JSON.parse(String(decoding: d, as: UTF8.self)) as? JSONObject, let ids = j["claude"] as? [Any] else { return nil }
    return ids.compactMap { $0 as? String }
  }
  /// the setting's own checks: half a minute after the start, then every 6 hours (never in a test run)
  static func startAuto(_ window: @escaping () -> DeckWindowController?) {
    guard auto, available, !TestHooks.active, timer == nil else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 30) { check(window(), byHand: false) }
    timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in if auto && !ready { check(window(), byHand: false) } }
  }
  static func autoChanged(_ window: @escaping () -> DeckWindowController?) { if auto { startAuto(window) } else { timer?.invalidate(); timer = nil } }

  private static func finish(_ c: DeckWindowController?, _ o: Outcome, _ byHand: Bool) {
    switch o {
    case .updated(let v, let how):
      ready = true; last = "updated to \(v) (\(how))"
      c?.note("Updated to \(v): restart \(Edition.productName) to use it (palette: Restart to finish the update).", seconds: 9)
    case .upToDate(let what):
      last = "up to date (\(what))"
      if byHand { c?.note("\(Edition.productName) is up to date.", seconds: 6) }
    case .failed(let why):
      last = "not done: \(why)"
      if byHand { c?.note("No update: \(why)", seconds: 8) }
    }
    NSLog("%@ update: %@", Edition.productName, last)
    if TestHooks.active { TestDriver.log("update: \(last)") }
  }

  // ------------------------------------------------------------------------------------------------ the work (never on the main thread)
  private struct Source { let tag: String; let fetch: (_ name: String, _ cap: Int) -> Data? }

  private static func run(app: URL, ownVersion: String, ownTag: String) -> Outcome {
    // 1. the release
    let (found, why) = source()
    guard let src = found else { return .failed(why) }
    if !src.tag.isEmpty, !ownTag.isEmpty, src.tag == "native-" + ownTag { return .upToDate("this is the latest release") }
    // 2. the list, and the Mac zip it names
    guard let sums = src.fetch("SHA256SUMS", 1 << 20), let list = String(data: sums, encoding: .utf8) else { return .failed("the release has no SHA256SUMS") }
    guard let entry = macZip(in: list) else { return .failed("the release lists no Mac zip (*-mac-universal.zip)") }
    guard let version = versionIn(entry.name) else { return .failed("the Mac zip's name has no version: \(entry.name)") }
    let order = compare(version, ownVersion)
    if order < 0 { return .upToDate("the latest release's Mac app is \(version), older than this \(ownVersion)") }
    if order == 0 { return .upToDate("the latest release has no newer Mac app than \(ownVersion)") }
    // 3. the signature, where this Mac can check one
    var vouched = "its checksum, as GitHub's list gives it; no gpg on this Mac for the signature"
    if let gpg = findGpg() {
      let asc = src.fetch("SHA256SUMS.asc", 1 << 20)
      if asc == nil && src.tag.isEmpty {
        vouched = "its checksum; a folder with no signature file"          // (a test's folder: checked when it has one, as below)
      } else {
        guard let keys = Bundle.main.url(forResource: "KEYS", withExtension: nil), FileManager.default.fileExists(atPath: keys.path) else { return .failed("gpg is on this Mac, but this app has no KEYS file to check the signature with") }
        guard let asc = asc else { return .failed("the release has no SHA256SUMS.asc") }
        if let bad = badSignature(gpg: gpg, keys: keys, sums: sums, asc: asc) { return .failed(bad) }
        vouched = "the release key's signature and its checksum"
      }
    }
    // 4. the zip
    guard let zip = src.fetch(entry.name, 400 << 20) else { return .failed("\(entry.name) could not be downloaded") }
    let got = SHA256.hash(data: zip).map { String(format: "%02x", $0) }.joined()
    if got != entry.sha { return .failed("\(entry.name): its SHA-256 is not the list's; nothing was unpacked") }
    let fm = FileManager.default
    let work: URL
    do { work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true) }
    catch { return .failed("no place beside the app to unpack into: \(error.localizedDescription)") }
    defer { try? fm.removeItem(at: work) }
    let zipFile = work.appendingPathComponent(entry.name)
    do { try zip.write(to: zipFile) } catch { return .failed("the zip could not be written: \(error.localizedDescription)") }
    let unpacked = work.appendingPathComponent("unpacked")
    let dit = tool("/usr/bin/ditto", ["-x", "-k", zipFile.path, unpacked.path])
    if dit.code != 0 { return .failed("the zip did not unpack (ditto: \(dit.out.trimmingCharacters(in: .whitespacesAndNewlines)))") }
    let apps = ((try? fm.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "app" }
    guard apps.count == 1, let fresh = apps.first else { return .failed("the zip does not hold one app") }
    let info = NSDictionary(contentsOf: fresh.appendingPathComponent("Contents/Info.plist"))
    let id = info?["CFBundleIdentifier"] as? String ?? "", ver = info?["CFBundleShortVersionString"] as? String ?? ""
    if id != Edition.bundleId { return .failed("the app in the zip is not this edition's (\(id.isEmpty ? "no bundle id" : id))") }
    if ver != version { return .failed("the app in the zip says version \(ver.isEmpty ? "none" : ver), its name said \(version)") }
    let sig = tool("/usr/bin/codesign", ["--verify", "--deep", "--strict", fresh.path])
    if sig.code != 0 { return .failed("the app in the zip fails its code signature check: nothing was replaced") }
    // 5. the swap: this app's own path now holds the new one
    do { _ = try fm.replaceItemAt(app, withItemAt: fresh, backupItemName: nil, options: []) }
    catch { return .failed("\(app.path) could not be replaced: \(error.localizedDescription)") }
    return .updated(version, vouched)
  }

  /// where the release's files come from: a test's folder, or GitHub
  private static func source() -> (Source?, String) {
    let folder = testFolder
    if !folder.isEmpty {
      let dir = URL(fileURLWithPath: folder, isDirectory: true)
      var isDir: ObjCBool = false
      guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { return (nil, "CLAUDE_DECK_UPDATE_FROM names no folder: \(folder)") }
      return (Source(tag: "", fetch: { name, cap in
        guard let d = try? Data(contentsOf: dir.appendingPathComponent(name)), d.count <= cap else { return nil }
        return d
      }), "")
    }
    let repo = String(cString: db_edition_releases_repo())
    guard let api = URL(string: "https://api.github.com/repos/\(repo)/releases/latest"), let body = http(api, cap: 4 << 20),
          let rel = JSON.parse(String(decoding: body, as: UTF8.self)) as? JSONObject else { return (nil, "the latest release of \(repo) could not be read (no network, or GitHub said no)") }
    let tag = rel.str("tag_name")
    if tag.isEmpty { return (nil, "\(repo) has no release") }
    var urls: [String: URL] = [:]
    for a in rel.arr("assets").compactMap({ $0 as? JSONObject }) { if let u = URL(string: a.str("browser_download_url")) { urls[a.str("name")] = u } }
    return (Source(tag: tag, fetch: { name, cap in urls[name].flatMap { http($0, cap: cap) } }), "")
  }

  /// an https GET (redirects followed: a release file redirects to GitHub's storage), at most `cap` bytes; nil = not got
  private static func http(_ url: URL, cap: Int) -> Data? {
    guard url.scheme == "https" else { return nil }
    var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
    req.setValue("\(Edition.productName) updater", forHTTPHeaderField: "User-Agent")
    if url.host == "api.github.com" { req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept") }
    final class Got { var data: Data? }
    let got = Got()
    let done = DispatchSemaphore(value: 0)
    let task = URLSession.shared.dataTask(with: req) { data, resp, _ in
      if let d = data, (resp as? HTTPURLResponse)?.statusCode == 200, d.count <= cap { got.data = d }
      done.signal()
    }
    task.resume()
    if done.wait(timeout: .now() + 300) == .timedOut { task.cancel(); return nil }
    return got.data
  }

  // ------------------------------------------------------------------------------------------------ the pieces (the release job's test reads them through `dump update`)
  /// the Mac zip's line of a SHA256SUMS: "<64 hex>  <name>-mac-universal.zip"
  static func macZip(in list: String) -> (sha: String, name: String)? {
    for raw in list.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
      let parts = raw.split(separator: " ", omittingEmptySubsequences: true)
      guard parts.count == 2 else { continue }
      var name = String(parts[1]); if name.hasPrefix("*") { name.removeFirst() }
      let sha = parts[0].lowercased()
      if name.hasSuffix("-mac-universal.zip"), !name.contains("/"), sha.count == 64, sha.allSatisfy({ $0.isHexDigit }) { return (sha, name) }
    }
    return nil
  }
  /// "FlightDeck-0.9.3-mac-universal.zip" -> "0.9.3"
  static func versionIn(_ name: String) -> String? {
    guard name.hasSuffix("-mac-universal.zip") else { return nil }
    let stem = name.dropLast("-mac-universal.zip".count)
    guard let dash = stem.lastIndex(of: "-") else { return nil }
    let v = String(stem[stem.index(after: dash)...])
    let nums = v.split(separator: ".", omittingEmptySubsequences: false)
    return nums.count >= 2 && nums.allSatisfy({ !$0.isEmpty && $0.allSatisfy({ $0.isASCII && $0.isNumber }) }) ? v : nil
  }
  /// -1, 0, 1: number by number ("0.10.0" is after "0.9.9")
  static func compare(_ a: String, _ b: String) -> Int {
    let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
    for i in 0..<max(x.count, y.count) {
      let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
      if p != q { return p < q ? -1 : 1 }
    }
    return 0
  }
  private static func findGpg() -> String? {
    for p in ["/opt/homebrew/bin/gpg", "/usr/local/bin/gpg", "/usr/local/MacGPG2/bin/gpg", "/usr/bin/gpg"] where FileManager.default.isExecutableFile(atPath: p) { return p }
    return nil
  }
  /// nil = the list is signed by the edition's release key; else why not
  private static func badSignature(gpg: String, keys: URL, sums: Data, asc: Data) -> String? {
    let fm = FileManager.default
    // (a SHORT folder: gpg puts its sockets in its home, and a Mac's socket path holds 104 bytes - the per-user temporary
    //  folder plus a UUID is longer than that). /tmp is everybody's: the folder must be NEW (a folder that is already
    //  there is somebody else's, and gpg would read its options from it), so no "with intermediate directories" here.
    let home = URL(fileURLWithPath: "/tmp/dku-\(UUID().uuidString.prefix(8).lowercased())", isDirectory: true)
    do { try fm.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) } catch { return "no folder for the signature check" }
    defer { _ = tool(gpg + "conf", ["--homedir", home.path, "--kill", "all"]); try? fm.removeItem(at: home) }
    let s = home.appendingPathComponent("SHA256SUMS"), a = home.appendingPathComponent("SHA256SUMS.asc")
    do { try sums.write(to: s); try asc.write(to: a) } catch { return "the signature could not be written for the check" }
    let imp = tool(gpg, ["--homedir", home.path, "--batch", "--quiet", "--import", keys.path])
    if imp.code != 0 { return "this app's KEYS file could not be read by gpg (\(lastLine(imp.out)))" }
    let v = tool(gpg, ["--homedir", home.path, "--batch", "--status-fd", "1", "--verify", a.path, s.path])
    let key = String(cString: db_edition_release_key())
    return v.out.contains("[GNUPG:] VALIDSIG \(key) ") ? nil : "the release's signature is not the release key's (\(key.suffix(8))): nothing was downloaded"
  }
  private static func lastLine(_ text: String) -> String {
    let l = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).last.map { String($0) } ?? "it said nothing"
    return l.count > 160 ? String(l.prefix(160)) + "\u{2026}" : l
  }
  /// a program run to its end, hidden as every child of a Mac app is: its exit code and what it wrote to its output
  private static func tool(_ path: String, _ args: [String]) -> (code: Int32, out: String) {
    guard FileManager.default.isExecutableFile(atPath: path) else { return (-1, "no \(path)") }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path); p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe; p.standardError = pipe; p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return (-1, error.localizedDescription) }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
  }

  // ------------------------------------------------------------------------------------------------ the palette, the test driver
  /// "Restart to finish the update" (only once a newer app is in place), "Check for updates" (app.cpp's two rows)
  static func paletteRows(_ c: DeckWindowController?) -> [(title: String, detail: String, run: () -> Void)] {
    guard available, let c = c, c.conn.isLocal else { return [] }
    var rows: [(title: String, detail: String, run: () -> Void)] = []
    if ready { rows.append(("Restart to finish the update", "the new version is in place; this starts it when the deck is quiet", { [weak c] in if let c = c { RestartStrip.send(c, "restartWhenQuiet", [true, "update"]) } })) }
    rows.append(("Check for updates", "the releases (\(String(cString: db_edition_releases_repo())))", { [weak c] in check(c, byHand: true) }))
    return rows
  }
  static func register() {
    TestSteps.step { cmd, _, _, win in
      guard cmd == "updatecheck" else { return nil }            // updatecheck: the palette's "Check for updates"; its outcome is logged ("update: ...")
      check(win, byHand: true); return true
    }
    TestSteps.dump { what, _ in
      guard what.trimmingCharacters(in: .whitespaces) == "update" else { return nil }
      return ["update state available=\(available ? 1 : 0) ready=\(ready ? 1 : 0) busy=\(busy ? 1 : 0) auto=\(auto ? 1 : 0) version=\(AppVersion.version) last='\(last)'",
              "update pieces zip=\(macZip(in: "aa  x\n" + String(repeating: "0", count: 64) + "  *App-1.2.3-mac-universal.zip\n")?.name ?? "none") version=\(versionIn("App-1.2.3-mac-universal.zip") ?? "none") none=\(versionIn("App-mac-universal.zip") ?? "none") order=\(compare("0.10.0", "0.9.9")),\(compare("0.9.2", "0.9.2")),\(compare("0.9.1", "0.9.2"))"]
    }
  }
}
