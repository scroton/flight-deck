// mac/Sources/ClaudeDeck/AgyStatusMode.swift — `<the app's program> --agy-status`: the deck's own Gemini status bridge on a
// Mac (release 41, row 1.8; the rules are core/deck/agybridge.hpp, reached through the bridge's db_agy_bridge_*). agy runs it
// at each status refresh of a deck tile's session, as that tile's statusLine command (the deck passes it with --settings for
// that session only, nothing written into the person's agy settings), with the session's JSON on stdin and its own
// environment: DECK_TILE_ID, DECK_AGY_STATUS_DIR (the folder the tile reads), DECK_AGY_STATUS_NEXT (the person's OWN
// statusLine command, run after, its output printed as the line - theirs goes on working). It writes the status file
// atomically (a temp file, then a rename), removes the tile's own file once the conversation's exists, prunes files
// untouched for 7 days now and then, then runs the person's command (no shell, as agy would: split on blanks; at most 5 s)
// and prints what it printed. With none it prints nothing (agy's own default line stays). Nothing it does can fail agy.
//
// It runs from main.swift BEFORE anything else: no NSApplication, no window, no Dock icon.
// THE PATH: agy splits a statusLine command on blanks and knows no quotes, and on a Mac both the app ("Flight Deck.app") and
// the state folder ("Application Support") have one. So the deck names a symbolic link with no blank, made at each start:
// ~/.local/state/<the state folder's name>/agy-status -> this program (a translocated app's path changes per launch: the link
// follows it). A home with a blank in its path: no bridge, as the Windows shell does on a volume without short names.
// Windows counterpart: windows/src/agystatus.hpp and windows/host/localdeck.cpp (the 8.3 path).
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain). The pure half is tested on Windows (bridge_test.cpp "agy bridge:").
import Foundation
import DeckCoreBridge

enum AgyStatusMode {
  static let arg = "--agy-status"
  /// what DeckHost passed to the deck at its start ("" = none): `dump m22` says it
  private(set) static var lastCommand = ""

  /// main.swift's first line: the status mode when asked, and the process ends there
  static func runIfAsked() {
    guard CommandLine.arguments.dropFirst().contains(arg) else { return }
    exit(run())
  }

  static func isoNow() -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    f.timeZone = TimeZone(identifier: "UTC")
    return f.string(from: Date())
  }

  static func run() -> Int32 {
    signal(SIGPIPE, SIG_IGN)                                            // a statusLine command that never reads its stdin must not end us
    let input = FileHandle.standardInput.readDataToEndOfFile()
    let text = String(decoding: input.prefix(8 << 20), as: UTF8.self)
    let env = ProcessInfo.processInfo.environment
    let tile = env["DECK_TILE_ID"] ?? ""
    var dir = env["DECK_AGY_STATUS_DIR"] ?? ""
    if dir.isEmpty, let h = env["HOME"], !h.isEmpty { dir = h + "/.gemini/antigravity-cli/deck-status" }
    if !dir.isEmpty {
      let status = String(cString: db_agy_bridge_status(text, tile, isoNow()))
      let file = String(cString: db_agy_bridge_file(dir, status))
      if !file.isEmpty {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        if (try? Data(status.utf8).write(to: URL(fileURLWithPath: file), options: .atomic)) != nil {
          let own = String(cString: db_agy_bridge_tile_file(dir, tile))
          if !own.isEmpty && own != file { try? fm.removeItem(atPath: own) }
        }
        prune(dir)
      }
    }
    if let next = env["DECK_AGY_STATUS_NEXT"], !next.isEmpty {
      let out = runNext(next, input, seconds: 5)
      if !out.isEmpty { FileHandle.standardOutput.write(out) }
    }
    return 0
  }

  /// files untouched for 7 days, one start in fifty (as the owner's script did)
  static func prune(_ dir: String) {
    guard Int.random(in: 0..<50) == 0 else { return }
    let fm = FileManager.default
    guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return }
    let week = Date().addingTimeInterval(-7 * 24 * 3600)
    for n in names where n.hasSuffix(".json") {
      let p = dir + "/" + n
      if let d = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date, d < week { try? fm.removeItem(atPath: p) }
    }
  }

  /// the person's own statusLine command, as agy starts one: split on blanks, no shell (`/usr/bin/env` finds a bare name on
  /// the PATH, as an exec would), `input` on its stdin, its stdout returned; ended after `seconds`
  static func runNext(_ command: String, _ input: Data, seconds: Double) -> Data {
    let parts = (JSON.parse(String(cString: db_agy_split_command_json(command))) as? [Any])?.compactMap { $0 as? String } ?? []
    guard !parts.isEmpty else { return Data() }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = parts
    let inPipe = Pipe(), outPipe = Pipe()
    p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return Data() }
    let out = DataBox()                                                  // (a reference: the reader fills it on its own thread)
    let read = DispatchGroup(); read.enter()
    let reading = outPipe.fileHandleForReading
    DispatchQueue.global().async { out.set(reading.readDataToEndOfFile()); read.leave() }
    inPipe.fileHandleForWriting.write(input)
    try? inPipe.fileHandleForWriting.close()
    let end = Date().addingTimeInterval(seconds)
    while p.isRunning && Date() < end { usleep(10_000) }
    if p.isRunning { p.terminate() }
    _ = read.wait(timeout: .now() + 1)
    return out.get()
  }
  /// what the reader thread read, behind a lock (it may still be reading when a 1 s wait gives up)
  final class DataBox {
    private var data = Data()
    private let lock = NSLock()
    func set(_ d: Data) { lock.lock(); data = d; lock.unlock() }
    func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
  }

  /// DeckHost, before the deck is made: the command agy is to run ("" = none). This program by its own path when that has no
  /// blank; else a link with no blank in ~/.local/state/<the state folder's name>/ (made, or moved to this program, here)
  static func command(stateDir: String) -> String {
    lastCommand = ""
    guard let exe = Bundle.main.executablePath ?? CommandLine.arguments.first, exe.hasPrefix("/") else { return "" }
    if !exe.contains(" ") { lastCommand = exe + " " + arg; return lastCommand }
    let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
    var name = ((stateDir as NSString).deletingLastPathComponent as NSString).lastPathComponent
    if name.isEmpty || name.contains(" ") { name = "flight-deck" }
    let dir = home + "/.local/state/" + name
    let link = dir + "/agy-status"
    guard !link.contains(" ") else { return "" }
    let fm = FileManager.default
    if (try? fm.destinationOfSymbolicLink(atPath: link)) != exe {
      try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
      try? fm.removeItem(atPath: link)
      guard (try? fm.createSymbolicLink(atPath: link, withDestinationPath: exe)) != nil else { return "" }
    }
    lastCommand = link + " " + arg
    return lastCommand
  }
}
