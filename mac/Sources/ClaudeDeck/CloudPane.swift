// mac/Sources/ClaudeDeck/CloudPane.swift — package M17, the cloud panes: a cloud tile's pane is its claude.ai page in a
// WKWebView laid over the tile's terminal, below the pane's name. One WKWebsiteDataStore per ACCOUNT (one login, kept),
// what may load (main.js guardWebview / paneUrl / signInUrl), the sign-in hint, the keyboard, reload, the page closed
// after 15 minutes off screen (two before release 41) and made again (loaded afresh) when it comes back.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain; the CI's `swift build` compiles it). Every API shape not
// known to be right is marked VERIFY.
// Windows counterpart: windows/src/cloud.hpp (CloudPanes, Geo, hintBox) + app.cpp cloudSync / cloudViews; JS mirrored:
// renderer/js/48-cloud.js (paintCloudPanes, buildCloudPane, focusCloud, cloudRedraw, openCloudOutside) and main.js
// guardWebview / cloudPartition / paneUrl / signInUrl.
//
// HOW IT HANGS ON THE WINDOW: ONE call in TerminalAreaView.setPanes (`CloudPanes.sync`) tells the manager where every pane
// on show is; the manager puts one container view per cloud pane in the area, BELOW the area's chrome view (so the
// pane's border, the attention frame, the drop preview and the note draw over the page: AppKit z-order, what the
// Windows shell needs a still picture for), and keeps it on the rectangle under the pane's name band. Whatever the
// window opens as a panel (palette, dialog) is a sibling above the area. The terminal under a page is never hidden: the
// opaque page covers it.
//
// TESTS never load claude.ai and never open a browser: a driven run makes a web view only when it is given a local
// stand-in (`--cloud-base http://127.0.0.1:<port>`, loopback only; read here from the command line, LaunchOptions is not
// touched), every address under https://claude.ai is mapped onto it, anything that is not that stand-in is refused and
// logged, and the rules are evaluated on the address as it would have been. `--web-grace <ask ms>,<cloud ms>` shortens
// the 15 minutes. Driver: steps m17rule / m17age / m17focus / m17reload / m17tick, dump m17, zones cloud-pane,
// cloud-link, cloud-hint, acct-menu.
//
// A WEB TILE (kind "web"; core/deck/owntiles.hpp, the twin of its address rules: OwnTiles.swift OwnRules) is a second kind
// of page pane, held by the same classes: one https page the person added in THIS computer's settings. What differs:
//   - a pane is made for it only while the deck runs in this process (`conn.isLocal`): a remote deck's meta can never make
//     this Mac open an address in a signed-in web view;
//   - https only, and the top page stays on the row's own host and its subdomains, a server's redirect included;
//     everything else, and every new window, goes to the default browser. No popup, no hint;
//   - the data store is the row's ("web:<ownId>"), so two rows share no sign-in and two tiles of one row do;
//   - media is paused when the page is hidden; a file box opens a sheet; a page process that dies is loaded again;
//   - nothing is put into the page and nothing of it is read.
// A test maps the row's origin onto `--web-base` as https://claude.ai goes onto `--cloud-base`.
import AppKit
import WebKit
import CryptoKit

// ---------------------------------------------------------------------------------------------- the rules (pure)
enum CloudRules {
  /// main.js hostOf: an https address's host, lower case; "" for anything else (cloud.hpp hostOf)
  static func hostOf(_ url: String) -> String {
    guard url.count >= 9, url.lowercased().hasPrefix("https://") else { return "" }
    var h = String(url.dropFirst(8))
    if let e = h.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) { h = String(h[..<e]) }
    if let at = h.lastIndex(of: "@") { h = String(h[h.index(after: at)...]) }
    if h.hasPrefix("[") { return "" }                                   // an IPv6 literal is none of the names below
    if let c = h.firstIndex(of: ":") { h = String(h[..<c]) }
    h = h.lowercased()
    while h.hasSuffix(".") { h.removeLast() }
    for c in h.unicodeScalars where !((c.value >= 97 && c.value <= 122) || (c.value >= 48 && c.value <= 57) || c == "-" || c == ".") { return "" }
    return h
  }
  static func under(_ h: String, _ d: String) -> Bool { h == d || h.hasSuffix("." + d) }
  static func signInUrl(_ url: String) -> Bool {
    let h = hostOf(url)
    return !h.isEmpty && ["accounts.google.com", "appleid.apple.com", "login.microsoftonline.com", "login.live.com", "okta.com", "auth0.com"].contains { under(h, $0) }
  }
  /// where the top document may go by itself: claude.ai, claude.com, anthropic.com and the sign-in pages
  static func paneUrl(_ url: String) -> Bool {
    let h = hostOf(url)
    return !h.isEmpty && (["claude.ai", "claude.com", "anthropic.com"].contains { under(h, $0) } || signInUrl(url))
  }
  /// main.js guardWebview: only https://claude.ai/ may be a pane's page
  static func pageUrlOk(_ url: String) -> Bool { url.hasPrefix("https://claude.ai/") }
  /// 48-cloud.js onNav: the page is a sign-in page, or has left claude.ai: the hint shows
  static func signInPage(_ url: String) -> Bool {
    for p in ["https://claude.ai/login", "https://claude.ai/signup", "https://claude.ai/magic-link"] where url.hasPrefix(p) { return true }
    if !url.hasPrefix("https://") { return true }
    guard let slash = url.dropFirst(8).firstIndex(of: "/") else { return true }     // the js wants the slash after the host
    let h = String(url[url.index(url.startIndex, offsetBy: 8)..<slash])
    for c in h.unicodeScalars where !((c.value >= 97 && c.value <= 122) || (c.value >= 48 && c.value <= 57) || c == "-" || c == ".") { return true }
    return !under(h, "claude.ai")
  }
  static func suffix(_ id: String) -> String {
    for p in ["session_", "cse_"] where id.hasPrefix(p) { return String(id.dropFirst(p.count)) }
    return id
  }
  static func hintText(email: String, label: String) -> String {
    "Sign in as \(email)\(!label.isEmpty && label != email ? " (\(label))" : ""). Once is enough: every cloud pane of this account shares the login."
  }
}

/// One login per account, kept: a named persistent data store whose id is made from the account's email (else its id), so
/// two panes of an account share it and two accounts never do (cloud.hpp profileName).
enum CloudStores {
  private static var made: [String: WKWebsiteDataStore] = [:]
  /// a UUID that is the same every run for the same key (the first 16 bytes of a SHA-256, version 5 / variant bits set)
  static func uuid(for key: String) -> UUID {
    var b = Array(SHA256.hash(data: Data(("claude-deck-cloud:" + key.lowercased()).utf8)).prefix(16))
    b[6] = (b[6] & 0x0f) | 0x50; b[8] = (b[8] & 0x3f) | 0x80
    let x = b.map { String(format: "%02x", $0) }.joined()
    let s = "\(x.prefix(8))-\(x.dropFirst(8).prefix(4))-\(x.dropFirst(12).prefix(4))-\(x.dropFirst(16).prefix(4))-\(x.dropFirst(20).prefix(12))"
    return UUID(uuidString: s) ?? UUID()
  }
  /// the store and the words the driver prints for it: the identifier, or "nonpersistent:<key>" where the OS cannot name one
  static func store(for key: String) -> (store: WKWebsiteDataStore, label: String) {
    let id = uuid(for: key)
    if let s = made[id.uuidString] { return (s, id.uuidString) }
    if let s = made["np:" + id.uuidString] { return (s, "nonpersistent:" + id.uuidString) }   // macOS 13: the one made this run
    if #available(macOS 14.0, *) {
      let s = WKWebsiteDataStore(forIdentifier: id)            // VERIFY: the initialiser's label (macOS 14: WKWebsiteDataStore(forIdentifier: UUID))
      made[id.uuidString] = s
      return (s, id.uuidString)
    }
    // macOS 13 has no named persistent store: a private one per account keeps the logins apart, but a sign-in does not
    // survive a restart there (the deployment floor is 13; the alternative, the shared default store, would mix accounts)
    let s = WKWebsiteDataStore.nonPersistent()
    made["np:" + id.uuidString] = s
    return (s, "nonpersistent:" + id.uuidString)
  }
  /// this run holds the store of `key` no longer (it is about to be deleted: OwnStores)
  static func forget(_ key: String) {
    let id = uuid(for: key).uuidString
    made[id] = nil; made["np:" + id] = nil
  }
}

// ---------------------------------------------------------------------------------------------- the views
/// The page's web view: tells the manager when it takes the keyboard (a click in the page selects the tile, as a click in a
/// terminal does) and offers it the window's own non-Cmd keys first (Option+digit chord, Esc undoing a walk). The Cmd keys
/// reach the window through the app's key monitor whatever has the keyboard.
final class CloudWebView: WKWebView {
  var onFocus: (() -> Void)?
  var onKey: ((NSEvent) -> Bool)?
  override func becomeFirstResponder() -> Bool { let r = super.becomeFirstResponder(); if r { onFocus?() }; return r }   // VERIFY: the web view itself (not an inner view) is the window's first responder
  override func keyDown(with event: NSEvent) {
    if !event.modifierFlags.contains(.command), onKey?(event) == true { return }
    super.keyDown(with: event)
  }
}

/// css `.cloud-hint`: centred under the pane's name, at most 80 % wide; #1c2a3a, 1px #3e6a9a, #dbe8f6, 12.5px, padding 6px 10px.
/// The pointer goes through it (pointer-events: none).
final class CloudHintView: NSView {
  private let label = NSTextField(wrappingLabelWithString: "")
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.backgroundColor = Theme.rgb(0x1c2a3a).cgColor; layer?.borderColor = Theme.rgb(0x3e6a9a).cgColor; layer?.borderWidth = 1
    label.font = NSFont.systemFont(ofSize: 12.5); label.textColor = Theme.rgb(0xdbe8f6); label.isSelectable = false
    addSubview(label)
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  var text: String { label.stringValue }
  /// sets the words and the frame: centred in `pageWidth`, `top` points down from the page's top (8: cloud.hpp hintBox)
  func place(_ s: String, pageWidth: CGFloat, top: CGFloat) {
    label.stringValue = s
    let maxW = max(60, (pageWidth * 0.8).rounded()), font = NSFont.systemFont(ofSize: 12.5)
    let one = ceil((s as NSString).size(withAttributes: [.font: font]).width) + 22
    let w = min(maxW, one)
    let h = ceil((s as NSString).boundingRect(with: NSSize(width: max(1, w - 22), height: 2000), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height) + 14
    frame = CGRect(x: ((pageWidth - w) / 2).rounded(), y: top, width: w, height: max(h, 17 + 14))
    label.frame = CGRect(x: 11, y: 7, width: w - 22, height: frame.height - 14)
  }
}

/// the pane of a tile with no page here (css `.cloud-card`, the browser desk's card): a link to the page, and why there is none
final class CloudCardView: NSView {
  var onOpen: (() -> Void)?
  let link = NSButton(title: "", target: nil, action: nil)
  private let head = NSTextField(labelWithString: "\u{2601}\u{FE0E} Cloud session")
  private let what = NSTextField(wrappingLabelWithString: "It runs on claude.ai, not on the deck's machine. Open it there to read it and answer it.")
  private let whyLabel = NSTextField(wrappingLabelWithString: "")
  private(set) var linkTitle = "Open on claude.ai"
  override var isFlipped: Bool { true }
  override init(frame: NSRect) {
    super.init(frame: frame)
    head.font = NSFont.systemFont(ofSize: 15, weight: .semibold); head.textColor = Theme.cloud
    what.font = NSFont.systemFont(ofSize: 13.5); what.textColor = Theme.fgDim
    whyLabel.font = NSFont.systemFont(ofSize: 12); whyLabel.textColor = Theme.fgFaint
    link.isBordered = false; link.wantsLayer = true; link.target = self; link.action = #selector(open)
    link.layer?.borderColor = Theme.rgb(0x3e6a9a).cgColor; link.layer?.borderWidth = 1
    setLink(linkTitle)
    for v in [head, what, whyLabel, link] as [NSView] { addSubview(v) }
  }
  private func setLink(_ s: String) {
    linkTitle = s
    link.attributedTitle = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 13.5), .foregroundColor: Theme.rgb(0x9cc7f5)])
  }
  /// a web tile's card: the row's name, the reason, and the way out ("" = no link). No cloud mark.
  func page(name: String, text: String, linkText: String) {
    head.stringValue = name; head.textColor = Theme.fg
    what.stringValue = text
    setLink(linkText); link.isHidden = linkText.isEmpty
    needsLayout = true
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  @objc private func open() { onOpen?() }
  var why: String { get { whyLabel.stringValue } set { whyLabel.stringValue = newValue; needsLayout = true } }
  override func layout() {
    super.layout()
    let x: CGFloat = 28, w = max(40, min(46 * 8, bounds.width - 56))
    head.frame = CGRect(x: x, y: 24, width: max(0, bounds.width - 56), height: 20)
    let wh = ceil((what.stringValue as NSString).boundingRect(with: NSSize(width: w, height: 400), options: [.usesLineFragmentOrigin], attributes: [.font: what.font as Any]).height)
    what.frame = CGRect(x: x, y: 54, width: w, height: wh)
    let lw = ceil((linkTitle as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13.5)]).width) + 22
    link.frame = CGRect(x: x, y: 54 + wh + 10, width: lw, height: 28)
    whyLabel.frame = CGRect(x: x, y: link.frame.maxY + 10, width: w, height: 60)
  }
}

/// the rectangle a cloud pane's page fills (css `.term .cloud-pane`, background #262624): holds the web view, the card, the hint
final class CloudPageView: NSView {
  let hint = CloudHintView(frame: .zero)
  var card: CloudCardView?
  override var isFlipped: Bool { true }
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true; layer?.backgroundColor = Theme.rgb(0x262624).cgColor
    hint.isHidden = true; addSubview(hint)
  }
  required init?(coder: NSCoder) { fatalError("not used") }
}

// ---------------------------------------------------------------------------------------------- one pane
final class CloudPane: NSObject, WKNavigationDelegate, WKUIDelegate {
  let id: String, cloudId: String, account: String, url: String      // url: the session's page as the deck names it (https://claude.ai/…), a web tile's: its row's address
  let key: String                                                    // what the pane was made for (CloudPanes.keyFor)
  let ownId: String                                                  // a web tile's row; "" = a cloud pane
  var name = ""                                                      // ... and what it is called in words
  var own: Bool { !ownId.isEmpty }
  private(set) var arrived = false                                   // a page has been committed in this view
  private var reloadedAt = Date.distantPast
  let page = CloudPageView(frame: .zero)
  private(set) var web: CloudWebView?
  private var urlObs: NSKeyValueObservation?
  private(set) var why = ""
  private(set) var storeLabel = "none"
  private(set) var hintOn = false
  private(set) var loaded = false
  private var redirecting = false
  var shownAt = Date()
  var selfFocusAt = Date.distantPast
  weak var owner: CloudPanes?

  init(owner: CloudPanes, id: String, cloudId: String, account: String, url: String, key: String, ownId: String, name: String) {
    self.owner = owner; self.id = id; self.cloudId = cloudId; self.account = account; self.url = url
    self.key = key; self.ownId = ownId; self.name = name
    super.init()
    build()
  }

  // ---- a web tile's page maps its row's origin onto the test's stand-in; a cloud pane's, claude.ai
  func realUrl(_ u: String) -> String { own ? (owner?.realWeb(OwnRules.originOf(url), u) ?? u) : (owner?.real(u) ?? u) }
  func canonUrl(_ u: String) -> String { own ? (owner?.canonWeb(OwnRules.originOf(url), u) ?? u) : (owner?.canon(u) ?? u) }
  private var tag: String { own ? "web" : "cloud" }
  /// off screen: a web tile's sound and video stop at once (WebKit has no suspend: the script runs until the pane closes)
  func setHidden(_ h: Bool) {
    if page.isHidden == h { return }
    page.isHidden = h
    guard own, let w = web else { return }
    if h { w.pauseAllMediaPlayback(completionHandler: nil) }
    w.setAllMediaPlaybackSuspended(h, completionHandler: nil)           // VERIFY: macOS 12's label; nothing new starts to play while hidden
    owner?.log("web pane \(id) \(h ? "hidden: media paused" : "shown")")
  }

  var isCard: Bool { web == nil }
  var focused: Bool { guard let w = web else { return false }; return w.window?.firstResponder === w }

  private func build() {
    guard let o = owner else { return }
    if own {
      if url.isEmpty { why = "This page was removed in Settings."; showCard(); return }
      if !OwnRules.idOk(ownId) || !OwnRules.webUrlOk(url) { why = "This address cannot be shown: it must start with https://"; o.log("web: refused a pane for \(url)"); showCard(); return }
      if o.test && o.webBase.isEmpty { why = "(a test run: no web site is ever loaded)"; o.log("web: NOT LOADED in a test (no stand-in page): \(url)"); showCard(); return }
    } else {
      // main.js guardWebview: only https://claude.ai/ in an account's own store may be a pane
      if !CloudRules.pageUrlOk(url) { why = "This session's address is not a claude.ai page."; o.log("cloud: refused a pane for \(url)"); showCard(); return }
      if o.test && o.base.isEmpty { why = "(a test run: claude.ai is never loaded)"; o.log("cloud: NOT LOADED in a test (no stand-in page): \(url)"); showCard(); return }
    }
    let (store, label) = CloudStores.store(for: own ? "web:" + ownId : o.accountKey(account))
    storeLabel = label
    let cfg = WKWebViewConfiguration()
    cfg.websiteDataStore = store
    cfg.preferences.javaScriptCanOpenWindowsAutomatically = !own          // sign-in popups; createWebViewWith lets only sign-in pages open as one
    let w = CloudWebView(frame: .zero, configuration: cfg)
    w.autoresizingMask = [.width, .height]
    w.navigationDelegate = self; w.uiDelegate = self
    w.allowsBackForwardNavigationGestures = false
    w.setValue(false, forKey: "drawsBackground")                           // VERIFY: the page's #262624 shows until it paints (as the ask pane does)
    w.onFocus = { [weak self] in self.map { $0.owner?.pageFocused($0.id) } }
    w.onKey = { [weak self] e in self.flatMap { $0.owner?.pageKey($0.id, e) } ?? false }
    w.frame = page.bounds
    page.addSubview(w, positioned: .below, relativeTo: page.hint)
    web = w
    urlObs = w.observe(\.url, options: [.new]) { [weak self] _, _ in self?.urlChanged() }
    let real = realUrl(url)
    o.log("\(tag) pane built \(id) -> \(real) (as \(url)), store \(label)")
    if let u = URL(string: real) { w.load(URLRequest(url: u)) }
  }
  private func showCard() {
    let c = CloudCardView(frame: page.bounds)
    c.autoresizingMask = [.width, .height]
    if own { paintCard(c) } else { c.why = why }
    c.onOpen = { [weak self] in self.map { $0.owner?.openOutsideTile($0.id) } }
    page.addSubview(c, positioned: .below, relativeTo: page.hint)
    page.card = c
  }
  private func paintCard(_ c: CloudCardView) {
    c.page(name: name, text: why.isEmpty ? "The page shows here, in a deck window." : why,
           linkText: OwnRules.webUrlOk(url) ? "Open \(name) in the browser" : "")
  }
  /// the row was renamed
  func rename(_ to: String) {
    if to == name { return }
    name = to
    if let c = page.card { paintCard(c) }
  }
  /// the first load was sent to another host: the pane would stay blank, so it says where (not from inside the delegate call)
  func sentAway(_ host: String) {
    DispatchQueue.main.async { [weak self] in
      guard let me = self, me.web != nil else { return }
      me.why = "This page sends you to \(host). Put that address in Settings if that is the page you want."
      me.closeWeb()
      me.showCard()
    }
  }

  /// 48-cloud.js onNav: a sign-in page, or one off claude.ai, shows the hint of the login this pane wants
  private func urlChanged() {
    guard let o = owner, let w = web else { return }
    let at = canonUrl(w.url?.absoluteString ?? "")
    if at.isEmpty { return }
    if own { if o.test { o.log("web at \(id) \(at)") }; return }       // (a signed-in third party's address is not kept outside a test)
    let si = CloudRules.signInPage(at)
    hintOn = si
    if si { let a = o.accountInfo(account); page.hint.place(CloudRules.hintText(email: a.email, label: a.label), pageWidth: page.bounds.width, top: 8) }
    page.hint.isHidden = !si
    o.log("cloud at \(id) \(at)\(si ? "  -> the sign-in hint" : "")")
  }
  func layoutHint() { if hintOn { page.hint.place(page.hint.text, pageWidth: page.bounds.width, top: 8) } }

  /// the page drops: its web view closes (a web view is a process); the pane object goes with it
  func close() {
    closeWeb()
    page.removeFromSuperview()
  }
  /// the web view alone: the pane stays and draws its card
  private func closeWeb() {
    urlObs?.invalidate(); urlObs = nil
    if let w = web { w.navigationDelegate = nil; w.uiDelegate = nil; w.stopLoading(); w.removeFromSuperview() }
    web = nil
  }

  // ---- navigation (main.js will-navigate: the top document goes only where paneUrl allows; anything else opens outside)
  func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) { redirecting = true }
  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { arrived = true }
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    loaded = true
    if !own || owner?.test == true { owner?.log("\(tag) page \(id) loaded: \(canonUrl(webView.url?.absoluteString ?? ""))") }
  }
  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { owner?.log("\(tag) page \(id) did not load: \(error.localizedDescription)") }
  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { owner?.log("\(tag) page \(id) did not load: \(error.localizedDescription)") }
  /// a web tile stays open for days: a page process that died would leave it blank. Loaded again, once in 30 s at most.
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    guard own, Date().timeIntervalSince(reloadedAt) > 30 else { return }
    reloadedAt = Date(); owner?.log("web page \(id): its process ended, loaded again"); webView.reload()
  }
  /// a web tile's file box (an upload button): the Mac's own open sheet. A test answers "nothing chosen".
  func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
    guard own, let o = owner, !o.test, let window = webView.window else { owner?.log("\(tag) upload \(id): answered nil"); completionHandler(nil); return }
    let p = NSOpenPanel()
    p.canChooseFiles = true; p.canChooseDirectories = parameters.allowsDirectories; p.allowsMultipleSelection = parameters.allowsMultipleSelection
    p.beginSheetModal(for: window) { r in completionHandler(r == .OK ? p.urls : nil) }
  }
  func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    guard let o = owner else { decisionHandler(.cancel); return }
    let raw = navigationAction.request.url?.absoluteString ?? ""
    // a link with target=_blank has no target frame: whether a window opens is createWebViewWith's decision
    guard let frame = navigationAction.targetFrame else { decisionHandler(.allow); return }
    let main = frame.isMainFrame
    let redirect = redirecting && main; if main { redirecting = false }      // VERIFY: a server redirect asks decidePolicyFor again, after didReceiveServerRedirect (Electron does not ask will-navigate for one)
    // a web tile: its row's host, a redirect too (so whether it is one is not asked); a frame by its scheme
    if own { decisionHandler(o.webNavDecision(self, raw, main: main) ? .allow : .cancel); return }
    decisionHandler(o.navDecision(raw, main: main, redirect: redirect) ? .allow : .cancel)
  }

  // ---- a new window: only a sign-in page opens as one (same store); the rest goes to the default browser
  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    guard let o = owner else { return nil }
    let raw = navigationAction.request.url?.absoluteString ?? ""
    if own { o.outside(o.test ? canonUrl(raw) : raw); return nil }     // a web tile opens no window at all
    return o.popup(raw, configuration: configuration)
  }
  /// no camera, microphone or screen: the page gets the clipboard and the storage a sign-in asks for, nothing more (main.js ALLOWED)
  @available(macOS 12.0, *)
  func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) { decisionHandler(.deny) }   // VERIFY: the delegate method's label
}

/// a sign-in popup (same store): a small window around the web view WebKit gave back
final class CloudPopup: NSObject, NSWindowDelegate {
  let window: NSWindow, web: WKWebView
  init(configuration: WKWebViewConfiguration, owner: WKUIDelegate) {
    let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 520, height: 720), configuration: configuration)
    web = w
    window = NSWindow(contentRect: w.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    super.init()
    web.uiDelegate = owner
    window.contentView = web; window.title = "Sign in"; window.delegate = self; window.isReleasedWhenClosed = false
    window.center(); window.makeKeyAndOrderFront(nil)
    CloudPopup.open.append(self)
  }
  static var open: [CloudPopup] = []
  func windowWillClose(_ n: Notification) { CloudPopup.open.removeAll { $0 === self } }
}

// ---------------------------------------------------------------------------------------------- the manager (one per window's terminal area)
final class CloudPanes {
  private static var all: [ObjectIdentifier: CloudPanes] = [:]
  static var lines: [String] = []

  weak var area: TerminalAreaView?
  var panes: [String: CloudPane] = [:]
  private var frames: [PaneFrame] = []
  private var timer: Timer?
  private var lastSelected: String?
  private var wantFocus = false
  /// tests: a loopback stand-in for claude.ai (`--cloud-base`); "" = none (a test then makes no web view at all)
  let test = TestHooks.active
  let base: String
  /// ...and for a web tile's site (`--web-base`), likewise a test's and loopback only: a live deck has none, whatever it is
  /// started with, so no option puts another address into a pane where a person types a password
  let webBase: String
  /// a page off screen this long is closed; built again, and its page loaded again, when shown. 15 minutes (the user's ruling for
  /// 41, 2026-12-17; it was cloud.hpp CLOUD_OFFSCREEN_CLOSE_MS, 2 minutes - the Windows shell's own constant, not a shared one)
  static let offscreenDefault: TimeInterval = 15 * 60
  var offscreenSeconds: TimeInterval = CloudPanes.offscreenDefault
  private var popups: [CloudPopup] = []

  private init(area: TerminalAreaView) {
    self.area = area
    var b = "", wb = ""
    if TestHooks.active {
      let a = CommandLine.arguments
      if let i = a.firstIndex(of: "--web-base"), i + 1 < a.count { wb = a[i + 1] }
      while wb.hasSuffix("/") { wb.removeLast() }
      if !wb.hasPrefix("http://127.0.0.1:") { wb = "" }                  // loopback, or nothing
      if let i = a.firstIndex(of: "--cloud-base"), i + 1 < a.count { b = a[i + 1] }
      while b.hasSuffix("/") { b.removeLast() }
      if !b.hasPrefix("http://127.0.0.1:") { b = "" }                    // loopback, or nothing
      if let i = a.firstIndex(of: "--web-grace"), i + 1 < a.count {
        let p = a[i + 1].split(separator: ",").compactMap { Double($0) }
        if p.count >= 2, p[1] > 0 { offscreenSeconds = p[1] / 1000 }
      }
    }
    base = b
    webBase = wb
  }

  // ---- which tiles have a page: a cloud tile with its session; a web tile of THIS Mac's own deck (its row gone or not).
  // "" = none; else what the pane is made for (a change makes it again)
  static func keyFor(_ t: Tile, local: Bool) -> String {
    if t.kind == "cloud" { return t.str("cloudId").isEmpty ? "" : "cloud:\(t.str("cloudId"))|\(t.str("account"))|\(t.str("cloudUrl"))" }
    if t.kind == "web" && local { return "web:\(t.str("ownId"))|\(t.str("webUrl"))" }
    return ""
  }
  static func isWeb(_ c: DeckWindowController, _ id: String) -> Bool { c.conn.isLocal && c.meta.tile(id)?.kind == "web" }
  // a test's stand-in for a web tile's site: an address as it really is <-> as it would have been
  func realWeb(_ origin: String, _ url: String) -> String {
    if webBase.isEmpty || origin.isEmpty || OwnRules.originOf(url) != origin { return url }
    let rest = url.dropFirst(8)
    guard let i = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) else { return webBase + "/" }
    let tail = String(rest[i...])
    return webBase + (tail.hasPrefix("/") ? tail : "/" + tail)
  }
  func canonWeb(_ origin: String, _ url: String) -> String {
    guard !webBase.isEmpty, url.hasPrefix(webBase) else { return url }
    let rest = url.dropFirst(webBase.count)
    return rest.isEmpty || rest.first == "/" || rest.first == "?" ? origin + rest : url
  }
  /// a web tile's page: the top stays on the row's host and subdomains (by a click or a redirect), a frame on a page's
  /// schemes. A refused top address goes to the browser; refused before anything arrived, the card says where it pointed.
  func webNavDecision(_ p: CloudPane, _ raw: String, main: Bool) -> Bool {
    let as_ = p.canonUrl(raw)
    let ok = main ? OwnRules.webMayGo(p.url, as_) : OwnRules.webFrameOk(as_)
    let here = (!webBase.isEmpty && raw.hasPrefix(webBase + "/")) || (!main && !raw.hasPrefix("http"))     // (what a test may load)
    if test { log("web nav \(main ? "top" : "frame") \(as_)\(ok ? ": allowed by the rule" : ": refused by the rule")\(ok && !here ? " (not loaded: a test loads only its stand-in)" : "")") }
    if !ok && main {
      outside(test ? as_ : raw)
      if !p.arrived { p.sentAway(OwnRules.webParts(as_)?.host ?? "another address") }
    }
    return test ? ok && here : ok
  }
  /// a removed web row's panes, in every window (its data store is about to be deleted)
  static func dropOwn(_ ownId: String) {
    for m in all.values { for id in Array(m.panes.keys) where m.panes[id]?.ownId == ownId && m.panes[id]?.web != nil { m.drop(id) } }
  }

  static func of(_ area: TerminalAreaView) -> CloudPanes {
    if let m = all[ObjectIdentifier(area)] { return m }
    let m = CloudPanes(area: area); all[ObjectIdentifier(area)] = m; return m
  }
  static func existing(_ area: TerminalAreaView) -> CloudPanes? { all[ObjectIdentifier(area)] }
  static func existing(_ c: DeckWindowController) -> CloudPanes? { existing(c.area) }

  var controller: DeckWindowController? { area?.delegate as? DeckWindowController }

  func log(_ s: String) { if CloudPanes.lines.count < 300 { CloudPanes.lines.append(s) } }

  // ---- the address as it would have been <-> as it is (a test's stand-in)
  func real(_ url: String) -> String { !base.isEmpty && url.hasPrefix("https://claude.ai") ? base + url.dropFirst(17) : url }
  func canon(_ url: String) -> String {
    guard !base.isEmpty, url.hasPrefix(base) else { return url }
    let rest = url.dropFirst(base.count)
    return rest.isEmpty || rest.first == "/" || rest.first == "?" ? "https://claude.ai" + rest : url
  }
  func standIn(_ url: String) -> Bool { !base.isEmpty && url.hasPrefix(base + "/") }
  /// the account's login key: its email, else its id (cloud.hpp acctEmail)
  func accountKey(_ id: String) -> String { let a = accountInfo(id); return a.email.isEmpty ? id : a.email }
  func accountInfo(_ id: String) -> (email: String, label: String) {
    let a = controller?.meta.account(id)
    let email = a?.str("email") ?? ""
    return (email.isEmpty ? id : email, a?.label ?? id)                  // 48-cloud.js cloudAcctEmail / acctLabel
  }

  // ---- what may load: main.js will-navigate (the top document only; a frame is the page's own business)
  /// true = let it load
  func navDecision(_ raw: String, main: Bool, redirect: Bool) -> Bool {
    let as_ = canon(raw)
    let ok = !main || redirect || CloudRules.paneUrl(as_)
    if test {                                                            // a test loads its stand-in page and nothing else, whatever the rule says
      log("cloud nav \(main ? "top" : "frame") \(as_)\(ok ? ": allowed by the rule" : ": refused by the rule")\(ok && !standIn(raw) ? " (not loaded: a test loads only its stand-in)" : "")")
      if !ok { outside(as_) }
      return ok && standIn(raw)
    }
    if !ok { outside(raw) }
    return ok
  }
  /// main.js openOutside: http(s) only; a test logs where the browser would have been asked
  func outside(_ url: String) {
    let low = url.lowercased()
    guard low.hasPrefix("http://") || low.hasPrefix("https://") else { return }
    if test { log("OPEN \(url)"); TestHooks.note("OPEN \(url)"); return }
    if let u = URL(string: url) { NSWorkspace.shared.open(u) }
  }
  /// a new window: a sign-in page only (the runtime's own popup, same store); the rest goes outside
  func popup(_ raw: String, configuration: WKWebViewConfiguration) -> WKWebView? {
    let as_ = canon(raw)
    let ok = CloudRules.signInUrl(as_)
    if test { log("cloud popup \(as_)\(ok ? ": a sign-in page, allowed as a popup (not opened: a test opens no window)" : ": not a sign-in page")"); if !ok { outside(as_) }; return nil }
    if ok { return CloudPopup(configuration: configuration, owner: ClosePopupDelegate.shared).web }
    outside(raw); return nil
  }

  // ---- 48-cloud.js openCloudOutside: the page in the default browser (the URL carries no deck secret)
  func openOutsideTile(_ id: String) { if let c = controller, let t = c.meta.tile(id) { _ = CloudPanes.browser(c, t) } }
  /// the tile's `browser` button, its menu row, and the card's link. true = handled here (always, for a cloud tile)
  @discardableResult static func browser(_ c: DeckWindowController, _ t: Tile) -> Bool {
    if t.kind == "web" {                                               // its row's address: this Mac's own deck only, and only an address a row may have
      let url = t.str("webUrl")
      if !c.conn.isLocal || !OwnRules.webUrlOk(url) { return true }
      if TestHooks.active { existing(c)?.log("OPEN \(url)"); TestHooks.note("OPEN \(url)"); return true }
      if let u = URL(string: url) { NSWorkspace.shared.open(u) }
      return true
    }
    guard t.kind == "cloud" else { return false }
    let url = t.str("cloudUrl")
    if url.isEmpty { return true }
    if !url.hasPrefix("https://claude.ai/") { c.note("only claude.ai links open from here", seconds: 4); return true }
    if TestHooks.active { existing(c)?.log("OPEN \(url)"); TestHooks.note("OPEN \(url)"); return true }
    if let u = URL(string: url) { NSWorkspace.shared.open(u) }
    return true
  }

  // ---- the window tells where every pane on show is (TerminalAreaView.setPanes); also every half second from the timer
  static func sync(_ area: TerminalAreaView, _ frames: [PaneFrame]) {
    let local = area.delegate?.areaIsLocal ?? false
    func isPage(_ id: String) -> Bool { area.delegate?.areaTile(id).map { !CloudPanes.keyFor($0, local: local).isEmpty } ?? false }
    if existing(area) == nil && !frames.contains(where: { isPage($0.pane.id) }) { return }      // no page tile has ever shown here: nothing to do
    of(area).sync(frames)
  }

  func sync(_ f: [PaneFrame]) {
    frames = f
    guard let area = area, let c = controller else { return }
    let meta = c.meta
    let hiddenAll = c.askPane.isOpen || c.window.isMiniaturized || !c.window.isVisible       // the ask pane covers the whole area; a minimised window shows nothing
    let now = Date()
    let band = Theme.paneNameBand
    var seen = Set<String>()
    let local = c.conn.isLocal
    // 48-cloud.js paintCloudPanes: a pane whose tile went, or became another session or another account's (a web tile:
    // whose row got another address), is dropped
    for (id, have) in Array(panes) where have.key != (meta.tile(id).map { CloudPanes.keyFor($0, local: local) } ?? "") { drop(id) }
    for pf in f {
      let id = pf.pane.id
      guard let t = meta.tile(id) else { continue }
      let key = CloudPanes.keyFor(t, local: local)
      if key.isEmpty { continue }
      seen.insert(id)
      let own = t.kind == "web"
      var p = panes[id]
      if own, let have = p { have.rename(OwnTiles.name(t, meta)) }
      if p == nil {
        if hiddenAll { continue }
        let np = CloudPane(owner: self, id: id, cloudId: own ? "" : t.str("cloudId"), account: own ? "" : t.str("account"),
                           url: t.str(own ? "webUrl" : "cloudUrl"), key: key, ownId: own ? t.str("ownId") : "", name: own ? OwnTiles.name(t, meta) : "")
        panes[id] = np; p = np
        let chrome = area.subviews.first { $0 is PaneChromeView }
        area.addSubview(np.page, positioned: .below, relativeTo: chrome)            // below the chrome: its border and note draw over the page
      }
      guard let pane = p else { continue }
      let page = CGRect(x: pf.frame.minX, y: pf.frame.minY + band, width: pf.frame.width, height: max(0, pf.frame.height - band))
      if pane.page.frame != page { pane.page.frame = page; pane.layoutHint() }
      pane.setHidden(hiddenAll)
      if !hiddenAll { pane.shownAt = now }
    }
    for id in Array(panes.keys) where !seen.contains(id) { panes[id]?.setHidden(true) }           // left the screen: not shown, its clock runs
    if let sel = c.selected { if sel != lastSelected { lastSelected = sel; wantFocus = seen.contains(sel) || (meta.tile(sel).map { !CloudPanes.keyFor($0, local: local).isEmpty } ?? false) } }
    else { lastSelected = nil; wantFocus = false }
    // an old selection's page gives the keyboard back to the terminal area
    if let r = c.window.firstResponder, let owner = panes.first(where: { $0.value.web === r }), owner.key != c.selected, !wantFocus { c.window.makeFirstResponder(area) }
    dropIdle(now)
    handFocus()
    armTimer()
  }
  private func dropIdle(_ now: Date) {
    for (id, p) in panes where p.page.isHidden && now.timeIntervalSince(p.shownAt) > offscreenSeconds {
      log("\(p.own ? "web" : "cloud") pane closed (off screen \(Int(now.timeIntervalSince(p.shownAt))) s): \(id)")
      drop(id)
    }
  }
  func drop(_ id: String) { panes.removeValue(forKey: id)?.close() }
  private func armTimer() {
    if panes.isEmpty { timer?.invalidate(); timer = nil; return }
    if timer != nil { return }
    timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
      guard let me = self else { return }
      if me.area?.window == nil { for id in Array(me.panes.keys) { me.drop(id) }; me.timer?.invalidate(); me.timer = nil; return }
      me.sync(me.frames)
    }
  }

  // ---- focus (48-cloud.js focusCloud): the selected cloud tile's page has the keyboard instead of the terminal under it
  private func handFocus() {
    guard wantFocus, let c = controller, let sel = c.selected, let p = panes[sel], let w = p.web, !p.page.isHidden else { return }
    guard c.window.isKeyWindow, c.panel == nil, !c.askPane.isOpen else { return }
    if c.window.firstResponder is NSText { return }                       // somebody is typing in a field (rename, a panel)
    p.selfFocusAt = Date()
    if c.window.makeFirstResponder(w) { wantFocus = false }
  }
  /// the page has the keyboard now (tests: asUser = as a click in the page would, which a synthetic one cannot make)
  @discardableResult func focus(_ id: String, asUser: Bool = false) -> Bool {
    guard let c = controller, let p = panes[id], let w = p.web, !p.page.isHidden else { return false }
    if !asUser { p.selfFocusAt = Date() }
    return c.window.makeFirstResponder(w)
  }
  /// a click in the page is a click in the pane: it selects the tile (48-cloud.js: wv 'focus' -> activate)
  func pageFocused(_ id: String) {
    guard let c = controller, let p = panes[id] else { return }
    let byUser = Date().timeIntervalSince(p.selfFocusAt) > 0.8
    if TestHooks.active { log("cloud page \(id) has the keyboard\(byUser ? " (a click in the page)" : " (handed over)")") }
    if c.selected != id, byUser { c.activate(id) }
  }
  /// a key the page is about to type with, offered to the window first (main.js: the guest's before-input-event -> windowKeys)
  func pageKey(_ id: String, _ e: NSEvent) -> Bool {
    guard let c = controller else { return false }
    return c.areaWindowKey(e)
  }

  // ---- F5, a tap on the pane's name, the tile's `reload` (48-cloud.js cloudRedraw): the page again — back to the session if it wandered
  /// false = no page here (the caller redraws the terminal, as the js does)
  static func redraw(_ c: DeckWindowController, _ id: String) -> Bool { existing(c)?.redraw(id) ?? isWeb(c, id) }
  static func redrawFromButton(_ c: DeckWindowController, _ id: String) { if redraw(c, id) { WalkAndFocus.flash(c, id) } }   // 30-tiles.js: cloudRedraw(t.id); deck.refreshTile(t.id)
  func redraw(_ id: String) -> Bool {
    if let c = controller, CloudPanes.isWeb(c, id) {
      guard let p = panes[id] else { return true }                     // (no terminal under it to attach again or nudge)
      // a card (the first load was sent elsewhere, the view was not made): the pane is made again
      guard let w = p.web else { log("web redraw \(id): built again"); drop(id); sync(frames); return true }
      let at = p.canonUrl(w.url?.absoluteString ?? "")
      let on = OwnRules.webMayGo(p.url, at)                            // back to the row's address if it is somewhere else
      log("web redraw \(id): \(on ? "reload" : "load \(p.url)")\(test ? " (was at \(at))" : "")")
      if on { w.reload() } else if let u = URL(string: p.realUrl(p.url)) { w.load(URLRequest(url: u)) }
      return true
    }
    guard let c = controller, let p = panes[id], let t = c.meta.tile(id), t.kind == "cloud", let w = p.web else { return false }
    let at = canon(w.url?.absoluteString ?? "")
    let same = !at.isEmpty && at.contains(CloudRules.suffix(t.str("cloudId")))
    log("cloud redraw \(id): \(same ? "reload" : "load \(p.url)") (was at \(at))")
    if same { w.reload() } else if let u = URL(string: real(p.url)) { w.load(URLRequest(url: u)) }
    return true
  }

  // ---- the driver
  static func zones(_ area: TerminalAreaView) -> [TestZone] {
    var out: [TestZone] = []
    if let m = existing(area) {
      for (id, p) in m.panes where !p.page.isHidden {
        let title = m.controller?.meta.tile(id)?.displayTitle ?? ""
        out.append(TestZone("cloud-pane", id, label: title, arg: p.isCard ? "card" : "web", frame: p.page.testFrame(p.page.bounds)))
        if !p.page.hint.isHidden { out.append(TestZone("cloud-hint", id, label: p.page.hint.text, frame: p.page.hint.testFrame(p.page.hint.bounds))) }
        if let card = p.page.card, !card.link.isHidden { out.append(TestZone("cloud-link", id, label: card.linkTitle, frame: card.link.testFrame(card.link.bounds), activate: { [weak m] in m?.openOutsideTile(id) })) }
      }
    }
    out += CloudAccountMenu.zones()
    return out
  }
  func dump() -> [String] {
    var o = ["m17 cloud panes=\(panes.count) web=\(panes.values.filter { $0.web != nil }.count) base='\(base)' grace=\(Int(offscreenSeconds * 1000))ms"]
    for (id, p) in panes.sorted(by: { $0.key < $1.key }) {
      let f = p.page.frame
      let read = !p.own || test                                        // (a web tile's page is read only in a test run)
      let named = p.own ? p.key : p.cloudId
      let at = read ? p.canonUrl(p.web?.url?.absoluteString ?? "") : ""
      let title = read ? (p.web?.title ?? "") : ""
      o.append("m17 pane \(id) cloudId=\(named) account=\(p.account) store=\(p.storeLabel) web=\(p.web == nil ? 0 : 1) card=\(p.isCard ? 1 : 0) hidden=\(p.page.isHidden ? 1 : 0) focused=\(p.focused ? 1 : 0) loaded=\(p.loaded ? 1 : 0) hint=\(p.hintOn ? "'" + p.page.hint.text + "'" : "-") url='\(at)' title='\(title)' why='\(p.why)' frame=\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width)),\(Int(f.height))")
    }
    for l in CloudPanes.lines { o.append("m17 log \(l)") }
    return o
  }
}

/// the sign-in popup's own delegate: it closes with the page's `window.close()`
final class ClosePopupDelegate: NSObject, WKUIDelegate {
  static let shared = ClosePopupDelegate()
  func webViewDidClose(_ webView: WKWebView) { CloudPopup.open.first { $0.web === webView }?.window.close() }
}

// ---------------------------------------------------------------------------------------------- plug in
enum CloudPaneRegistry {
  static func register() {
    // the tile menu: "Open on claude.ai in the browser", after "Open in a new window" (app.cpp:4728)
    TileMenu.register("cloud-open", in: .layout) { t, _, c in
      guard t.kind == "cloud", !t.str("cloudUrl").isEmpty else { return [] }
      return [TileMenuRow("Open on claude.ai in the browser") { [weak c] in if let c = c, let tile = c.meta.tile(t.id) { CloudPanes.browser(c, tile) } }]
    }
    TestSteps.step { cmd, rest, args, win in
      switch cmd {
      case "m17rule":                                                   // m17rule <url>: what the load rules say of an address
        let u = rest
        CloudPanes.of(win.testArea).log("rule \(u) pane=\(CloudRules.paneUrl(u) ? 1 : 0) signin=\(CloudRules.signInUrl(u) ? 1 : 0) pageok=\(CloudRules.pageUrlOk(u) ? 1 : 0) signinpage=\(CloudRules.signInPage(u) ? 1 : 0)")
        return true
      case "m17age":                                                    // m17age <tile> <seconds>: the pane's off-screen clock wound on
        guard args.count >= 2, let p = CloudPanes.existing(win.testArea)?.panes[args[0]], let s = Double(args[1]) else { return false }
        p.shownAt = p.shownAt.addingTimeInterval(-s); return true
      case "m17tick":                                                   // m17tick: look at every pane again now (what the half-second timer does)
        guard let m = CloudPanes.existing(win.testArea) else { return false }
        m.sync(m.frameList); return true
      case "m17focus":                                                  // m17focus <tile>: the page takes the keyboard, as a click in it would
        guard let id = args.first, let m = CloudPanes.existing(win.testArea) else { return false }
        return m.focus(id, asUser: true)
      case "m17reload":                                                 // m17reload <tile>: F5 / a tap on the name / the reload button
        guard let id = args.first, let m = CloudPanes.existing(win.testArea) else { return false }
        return m.redraw(id)
      default: return nil
      }
    }
    TestSteps.dump { what, win in
      guard what == "m17" else { return nil }
      var o = CloudPanes.existing(win.testArea)?.dump() ?? ["m17 cloud panes=0"]
      o.append("m17 closeAfter=\(Int(CloudPanes.offscreenDefault))s")             // a pane off screen this long is closed (no --web-grace)
      o += CloudDialog.dump(win)
      return o
    }
  }
}

extension CloudPanes { var frameList: [PaneFrame] { frames } }
