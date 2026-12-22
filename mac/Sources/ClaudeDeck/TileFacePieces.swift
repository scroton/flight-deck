// mac/Sources/ClaudeDeck/TileFacePieces.swift — audit package M06, the tile's face: provider tint, the cloud mark, the
// link mark, the quad cells, the effort tag (restart pending, ultracode, max), the effort-colour border and its
// animations, the usage bars (session / week / Fable / context, labels, reset or countdown, the note), tooltips, the
// insertion bar on a reorder, and the pane name's own face (provider colour, cloud mark, ask mark, hover, tooltip).
// 2026-12-17 (release 41, "any AI"): every tint and label colour from AgentTone (AgentTiles.swift, the one table); a Codex or Grok
// tile's effort (Codex: the last word of codexModel when the meta has none), bars (Codex: its own limits; Grok: its context alone;
// the context bar in the three colours of codexContext / grokContext `level`) and tips; the per-level effort look
// (`settings.effortLook`: show tag / colour / both / none, an own colour, motion) over `effortStyle` (whose "none" is now
// honoured: no tag, no colour). UNBUILT on a Mac.
// (`TileFace` is the registry type in Registries.swift, so this file is TileFacePieces.)
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain). Windows counterpart: windows/src/sidebar.cpp `tile` / `bars`
// / `linkMark`, windows/src/app.cpp `drawPane` / `paneNameTip`. Electron: renderer/js/30-tiles.js updateTile, applyBars,
// paintLinkMark; 20-terminals.js paintPaneNames; style.css .tile.agy / .tile.claude, .t-effort, .t-quad, .t-bars.
import AppKit

enum TileFacePieces {
  /// Registries.bootstrap(): the replaced pieces keep their place in the order; the new ones go where line 1 / the box need them
  static func register() {
    TileFace.replace("abbr", with: TilePiece("abbr", abbr))                          // + the provider's colour, the cloud mark
    TileFace.insert(TilePiece("tint", tint), after: "background")                    // the provider's tint over the plain fill
    TileFace.insert(TilePiece("frame", frame), after: "tint")                        // effort colour, ultracode / attention pulses
    TileFace.insert(TilePiece("link-mark", linkMark), after: "ask-mark")             // ⇄ n
    TileFace.insert(TilePiece("age-tip", ageTip), after: "age")
    TileFace.replace("quad", with: TilePiece("quad", quad))                          // the cells
    TileFace.replace("effort", with: TilePiece("effort", effort))                    // restart pending, ultracode, max
    TileFace.replace("bars", with: TilePiece("bars", bars))                          // + Fable, context, labels, note
    TileFace.append(TilePiece("insertion", insertion))                               // the reorder's drop bar
  }

  // ------------------------------------------------------------------------------------------------ kinds and tints
  static func isClaude(_ t: Tile) -> Bool { t.kind == "claude" || t.kind == "cloud" }          // windows `hasA`
  static func isCloud(_ t: Tile) -> Bool { t.kind == "cloud" }
  static func isAgy(_ t: Tile) -> Bool { t.kind == "agy" }
  static func isCodex(_ t: Tile) -> Bool { t.kind == "codex" }
  static func isGrok(_ t: Tile) -> Bool { t.kind == "grok" }
  /// a tile that reports an effort and wears the tag (sidebar.cpp: claude, agy, codex, grok; a cloud tile as a Claude one here)
  static func hasEffort(_ t: Tile) -> Bool { isClaude(t) || isAgy(t) || isCodex(t) || isGrok(t) }

  /// style.css .tile.agy / .tile.claude (2026-12-09: "very slight and hint"), and Codex's and Grok's: rest, hover, selected fill,
  /// selected border, from the one table (AgentTone); nil = the neutral grey (a shell)
  static func palette(_ t: Tile) -> (rest: NSColor, hover: NSColor, sel: NSColor, selB: NSColor)? {
    guard let k = AgentTone.of(tile: t) else { return nil }
    return (Theme.rgb(k.rest), Theme.rgb(k.hover), Theme.rgb(k.sel), Theme.rgb(k.selBorder))
  }
  /// the label word's colour on the tile and on the pane's name: green while busy, else its agent's label colour
  static func abbrColor(_ t: Tile, busy: Bool) -> NSColor { busy ? Theme.green : AgentTone.of(tile: t).map { Theme.rgb($0.label) } ?? Theme.fgDim }

  // ------------------------------------------------------------------------------------------------ geometry shared with TileListView
  /// settings.effortStyle: "tag" (the default) or "color" (a coloured border instead of the tag); "none" = neither
  static func effortColorStyle(_ m: DeckMeta) -> Bool { m.setting.str("effortStyle") == "color" }
  /// the effort word a tile reports: its meta `effort`; a Codex tile's, when the deck sends none, the last word of its codexModel
  /// ("gpt-6.3-astra low", sidebar.cpp)
  static func effortWord(_ t: Tile) -> String {
    if !t.effort.isEmpty || !isCodex(t) { return t.effort }
    let m = t.str("codexModel")
    guard let sp = m.lastIndex(of: " "), m.index(after: sp) < m.endIndex else { return "" }
    return String(m[m.index(after: sp)...])
  }
  /// the level, lower case ("" for a tile that has none)
  static func level(_ t: Tile) -> String { hasEffort(t) ? effortWord(t).lowercased() : "" }
  static func effortText(_ t: Tile) -> String {
    guard hasEffort(t) else { return "" }
    if (isClaude(t) || isAgy(t)) && t.bool("modelPending") { return "restart pending" }       // a model / effort change waits for the next idle
    if t.kind == "claude" && t.ultracode { return "ultracode" }
    return effortWord(t)
  }

  // ---- the per-level look (settings.effortLook, 2026-12-17: "can we move more granular display of effort levels to user settings?")
  /// one level's look: the tag, the colour on the tile's edge (and its border when selected), a colour of the person's own (nil =
  /// the built-in one; max's rainbow and ultracode's purple ARE the built-in ones), and whether max drifts and ultracode pulses
  struct EffortLook { var tag = true, edge = false, motion = true; var color: NSColor? = nil }
  /// the levels Settings lists, in its order (the keys of settings.effortLook)
  static let effortLevels = ["low", "medium", "high", "xhigh", "max", "ultracode"]
  /// which entry a tile reads: "ultracode" for an ultracode tile, else its level; any other word a program reports reads high's;
  /// "" = none (no level reported: effortStyle alone, as core/deck/rules.cpp effortLookFor)
  static func lookKey(_ t: Tile) -> String {
    if t.ultracode && hasEffort(t) { return "ultracode" }
    let l = level(t)
    if l.isEmpty { return "" }
    return ["low", "medium", "high", "xhigh", "max"].contains(l) ? l : "high"
  }
  /// settings.effortLook[key] = { show: "" | "tag" | "color" | "both" | "none", color: "" | "#rrggbb", motion: Bool } over
  /// settings.effortStyle ("" show = as effortStyle). A missing object, key or field = exactly the look before (the core's settings
  /// check drops unknown words and bad colours; a bad one that reaches the shell is read as none).
  static func look(_ t: Tile, _ m: DeckMeta) -> EffortLook {
    let base = m.setting.str("effortStyle")
    var k = EffortLook(tag: base != "color" && base != "none", edge: base == "color")
    let key = lookKey(t)
    let e: JSONObject = key.isEmpty ? [:] : m.settings.obj("effortLook").obj(key)
    switch e.str("show") {
    case "tag": k.tag = true; k.edge = false
    case "color": k.tag = false; k.edge = true
    case "both": k.tag = true; k.edge = true
    case "none": k.tag = false; k.edge = false
    default: break
    }
    k.color = Providers.hex(e.str("color").lowercased())
    if let mo = e["motion"] as? Bool { k.motion = mo }
    return k
  }
  /// the colour on the tile's edge (unselected) and its border (selected) when its look shows the colour: the person's own, else
  /// low / medium / xhigh's built-in greys and white; nil = none of its own (high; max and ultracode draw their rainbow / purple)
  static func edgeColour(_ t: Tile, _ m: DeckMeta) -> NSColor? {
    let lk = look(t, m)
    guard lk.edge, hasEffort(t) else { return nil }
    if let own = lk.color { return own }
    switch level(t) {
    case "low": return Theme.rgb(0x4a4a4a)
    case "medium": return Theme.rgb(0x8a8a8a)
    case "xhigh": return .white
    default: return nil
    }
  }
  static func showsEffort(_ t: Tile, _ m: DeckMeta) -> Bool { look(t, m).tag && !effortText(t).isEmpty }
  static let effortAttrs: [NSAttributedString.Key: Any] = [.font: Theme.effortFont, .kern: 0.2]       // .t-effort { letter-spacing: 0.2px }
  /// the effort tag's outer width: its text + 4 + 4 padding
  static func effortWidth(_ t: Tile) -> CGFloat { ceil(NSAttributedString(string: effortText(t), attributes: effortAttrs).size().width) + 8 }
  /// 11 px cells, 15 px on a grid over 3 (.t-quad)
  static func quadSize(_ m: DeckMeta) -> CGFloat { (m.grid.rows > 3 || m.grid.cols > 3) ? 15 : 11 }
  /// "placed here" or "held by another window of this deck" (the outline)
  static func quadShown(_ l: TileListView, _ t: Tile) -> Bool { l.placed.contains(t.id) || elsewhere(l, t) }
  static func elsewhere(_ l: TileListView, _ t: Tile) -> Bool { !l.placed.contains(t.id) && t.inWindow != nil && t.inWindow! != l.windowIndex }
  /// what line 1 loses to the marks before the title: the cloud mark (after an abbreviation) and the link mark
  static func extraLeftWidth(_ l: TileListView, _ t: Tile) -> CGFloat {
    var w: CGFloat = 0
    if isCloud(t) && !l.abbr(t).isEmpty { w += 16 }                                  // .t-cloud: 13 px, margin-left -3, gap 6
    if let s = linkText(t) { w += NSAttributedString(string: s, attributes: [.font: linkFont]).size().width + 6 }
    return w
  }
  static let linkFont = NSFont.systemFont(ofSize: 11)
  static func linkText(_ t: Tile) -> String? {
    guard t.kind == "claude" || isAgy(t) else { return nil }
    let n = t.list("links").count
    return n == 0 ? nil : (n > 1 ? "\u{21C4} \(n)" : "\u{21C4}")                    // ⇄ and how many, from 2 (30-tiles.js paintLinkMark)
  }

  /// the driver's `dump face` line for a tile: kind, the fill it has now (the tint), the bars it shows
  static func describe(_ t: Tile, _ l: TileListView) -> String {
    let p = palette(t), active = t.id == l.selected
    let fill = p.map { active ? $0.sel : (l.hover == t.id ? $0.hover : $0.rest) } ?? (active ? Theme.tileActive : (l.hover == t.id ? Theme.tileHover : Theme.tile))
    let k = fill.usingColorSpace(.sRGB) ?? fill
    let hex = String(format: "#%02x%02x%02x", Int((k.redComponent * 255).rounded()), Int((k.greenComponent * 255).rounded()), Int((k.blueComponent * 255).rounded()))
    let rows = barsLayout(t, l.meta, width: 300)?.rows.map { $0.key }.joined(separator: ",") ?? "-"
    return "kind=\(t.kind) fill=\(hex) effort='\(effortText(t))' bars=\(rows) link=\(linkText(t) ?? "-") quad=\(quadShown(l, t) ? 1 : 0)"
  }

  // ------------------------------------------------------------------------------------------------ the box
  /// the plain fill and border, again in the provider's tint (the builtin background draws the neutral ones first)
  static func tint(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile, l = c.list
    TileHits.reset(l, t.id)
    guard let p = palette(t) else { return 0 }
    let active = t.id == l.selected
    (active ? p.sel : (l.hover == t.id ? p.hover : p.rest)).setFill(); c.rect.fill()
    if t.attention { Theme.attention.setStroke(); NSBezierPath(rect: c.rect.insetBy(dx: 0.5, dy: 0.5)).stroke() }
    else if active { p.selB.setStroke(); NSBezierPath(rect: c.rect.insetBy(dx: 0.5, dy: 0.5)).stroke() }
    return 0
  }

  /// Fill a rect with a gradient between two points (a gradient's own angle is relative to the flipped view: points are not)
  static func fillGradient(_ g: NSGradient?, _ r: CGRect, from a: CGPoint, to b: CGPoint) {
    guard let g = g, r.width > 0, r.height > 0 else { return }
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect: r).addClip()
    g.draw(from: a, to: b, options: [])
    NSGraphicsContext.restoreGraphicsState()
  }
  /// the effort colour (settings.effortStyle "color"), the ultracode / max looks, and the pulses of body.anim-on
  /// (style.css ultra-pulse-border, desk-attn-pulse, ask-pulse, rainbow-hue)
  static func frame(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile, l = c.list, r = c.rect, anim = DeckAnimation.shared
    let active = t.id == l.selected
    let level = self.level(t)
    let lk = look(t, c.meta), own = lk.color
    let an = anim.on && lk.motion                                               // effortLook motion: max's drift and ultracode's pulse
    let ultra = t.ultracode, maxLvl = level == "max"
    let fancyMax = maxLvl && own == nil, fancyUltra = ultra && own == nil      // an own colour replaces the rainbow / the purple
    let color = lk.edge, right = c.meta.setting.str("sidebarSide") == "right"
    var border: NSColor?, rainbowRing = false, moves = false
    if color {
      let lv = edgeColour(t, c.meta)
      if active {
        if let lv = lv { border = lv }
        if fancyMax { border = nil; rainbowRing = true }
        if ultra { border = own ?? Theme.rgb(0xa855f7); rainbowRing = false }
      } else if let lv = lv {                                                    // the outer edge only
        lv.setFill(); CGRect(x: right ? r.maxX - 1 : r.minX, y: r.minY, width: 1, height: r.height).fill()
      }
    }
    var ring: Double?
    if anim.on {
      if color && active && fancyUltra { if an { border = Tint.mix(Theme.rgb(0x6d28d9), Theme.rgb(0xd8b4fe), anim.pulse(2400)); moves = true } }
      else if t.attention { let p = anim.pulse(1600); border = Tint.mix(Theme.rgb(0x8a6a1c), Theme.attention, p); ring = p; moves = true }
    }
    if let b = border { b.setStroke(); NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)).stroke() }
    if let p = ring, p > 0.001 {                                                 // css ask-pulse: a ring 2p px wide round the box, alpha .55p
      let sp = CGFloat(2 * p)
      Theme.rgb(0xf0b429, alpha: CGFloat(0.55 * p)).setStroke()
      let ringPath = NSBezierPath(rect: r.insetBy(dx: -sp / 2, dy: -sp / 2)); ringPath.lineWidth = sp; ringPath.stroke()
    }
    let hue = an ? anim.hueDeg(4500) : 0, breath = CGFloat(an ? 0.45 + 0.55 * anim.pulse(2400) : 1)
    if rainbowRing {                                                             // .tile.active.effort-max::after: a 1 px 135° gradient border
      let path = NSBezierPath(rect: r); path.append(NSBezierPath(rect: r.insetBy(dx: 1, dy: 1))); path.windingRule = .evenOdd
      NSGraphicsContext.saveGraphicsState(); path.addClip()
      Tint.gradient(Tint.rainbow, hue: hue)?.draw(from: CGPoint(x: r.minX, y: r.minY), to: CGPoint(x: r.maxX, y: r.maxY), options: [])
      NSGraphicsContext.restoreGraphicsState()
      moves = moves || an
    }
    if color && !active && (fancyMax || fancyUltra) {                           // ::before strip on the outer edge
      let top = CGPoint(x: 0, y: r.minY), bottom = CGPoint(x: 0, y: r.maxY)
      if fancyUltra && fancyMax {                                                // 2 purple + 1 rainbow
        let px = right ? r.maxX - 2 : r.minX, rx = right ? r.maxX - 3 : r.minX + 2
        fillGradient(Tint.gradient(Tint.purple, alpha: breath), CGRect(x: px, y: r.minY, width: 2, height: r.height), from: top, to: bottom)
        fillGradient(Tint.gradient(Tint.rainbow, alpha: breath), CGRect(x: rx, y: r.minY, width: 1, height: r.height), from: top, to: bottom)
      } else {
        fillGradient(fancyUltra ? Tint.gradient(Tint.purple, alpha: breath) : Tint.gradient(Tint.rainbow, hue: hue),
                     CGRect(x: right ? r.maxX - 2 : r.minX, y: r.minY, width: 2, height: r.height), from: top, to: bottom)
      }
      moves = moves || an
    }
    if color && active && fancyMax && fancyUltra {                              // selected ultracode at max: a rainbow line just inside the purple edge
      fillGradient(Tint.gradient(Tint.rainbow, alpha: breath), CGRect(x: right ? r.maxX - 3 : r.minX + 1, y: r.minY + 1, width: 2, height: r.height - 2),
                   from: CGPoint(x: 0, y: r.minY), to: CGPoint(x: 0, y: r.maxY))
      moves = moves || an
    }
    if moves { anim.moving(l) }
    return 0
  }

  // ------------------------------------------------------------------------------------------------ line 1
  /// the abbreviation in the provider's colour (green while busy), and a cloud session's cloud mark after it
  static func abbr(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile, l = c.list
    let a = l.abbr(t)
    if !a.isEmpty {
      let s = NSAttributedString(string: a, attributes: [.font: Theme.abbrFont, .foregroundColor: abbrColor(t, busy: t.busy).withAlphaComponent(c.dim)])
      let w = s.size().width
      s.draw(at: CGPoint(x: c.x, y: c.y + 1))
      let who = isAgy(t) ? "Gemini (agy)" : isCodex(t) ? "Codex" : isGrok(t) ? "Grok" : ""
      if !who.isEmpty { TileHits.add(l, t.id, "abbr", CGRect(x: c.x, y: c.y, width: w, height: 17), who) }
      c.x += w + 6
      if isCloud(t) {                                                            // .t-cloud: 13 px, margin-left -3
        drawCloud(at: CGPoint(x: c.x - 3, y: c.y + 2), size: 13, color: (t.busy ? Theme.green : Theme.cloud).withAlphaComponent(c.dim))
        TileHits.add(l, t.id, "cloud", CGRect(x: c.x - 3, y: c.y, width: 13, height: 17), "cloud session: runs on claude.ai, not on this machine")
        c.x += 10 + 6
      }
    }
    return 0
  }
  /// 48-cloud.js CLOUD_SVG (viewBox 16) as three discs and a base: the same silhouette to within a pixel (VERIFY against the Windows picture)
  static func drawCloud(at p: CGPoint, size: CGFloat, color: NSColor) {
    let k = size / 16
    func disc(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> NSBezierPath { NSBezierPath(ovalIn: CGRect(x: p.x + (cx - r) * k, y: p.y + (cy - r) * k, width: 2 * r * k, height: 2 * r * k)) }
    color.setFill()
    disc(4.4, 9.75, 3.45).fill(); disc(8.3, 6.6, 4.4).fill(); disc(12, 10, 3.2).fill()
    CGRect(x: p.x + 4.4 * k, y: p.y + 9.75 * k, width: 7.6 * k, height: 3.45 * k).fill()
  }

  /// ⇄ (and how many, from 2) while the tile has connections (meta `links`); the tooltip names the other sides
  static func linkMark(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile
    guard let text = linkText(t) else { return 0 }
    let s = NSAttributedString(string: text, attributes: [.font: linkFont, .foregroundColor: Theme.rgb(0xa5b4fc)])      // .t-link: #a5b4fc, 11 px
    let w = s.size().width
    s.draw(at: CGPoint(x: c.x, y: c.y + 2))
    var names: [String] = []
    for case let link as JSONObject in t.list("links") {
      let other = c.meta.tile(link.str("other"))
      var n = other.map { $0.title.isEmpty ? String($0.str("sessionId").prefix(8)) : $0.title } ?? link.str("otherTitle")
      if n.isEmpty { n = "a session" }
      names.append(n)
    }
    TileHits.add(c.list, t.id, "link", CGRect(x: c.x, y: c.y, width: w, height: 15), "connected with " + names.joined(separator: ", "))
    c.x += w + 6
    return 0
  }

  /// the last tooltip each tile's age got (driven runs only)
  static var ageTips: [String: String] = [:]
  /// the age's tooltip (the age itself is the builtin piece): asleep since / awake / cloud / Gemini
  static func ageTip(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile, l = c.list
    let w = NSAttributedString(string: l.ageText(t), attributes: [.font: Theme.ageFont]).size().width
    var tip = ""
    if t.kind == "claude" {
      if t.asleep { tip = "asleep since " + (t.num("sleptAt").flatMap { $0 > 0 ? localTime($0) : nil } ?? "?") }
      else if !t.str("sleepBlocker").isEmpty { tip = "awake: " + t.str("sleepBlocker") }
      else { tip = "awake: may sleep at the next check" }
    } else if isCloud(t) {
      tip = t.str("cloudError").isEmpty ? "cloud session: runs on claude.ai, never sleeps" : "cloud session; its status could not be read: " + t.str("cloudError")
    } else if isAgy(t) {
      tip = t.str("conversationId").isEmpty ? "Gemini (agy): its conversation is kept from its first prompt on"
        : "Gemini (agy), conversation \(t.str("conversationId")): a refresh, a restart or its wake resumes it"
    } else if isCodex(t) {
      tip = t.str("codexSession").isEmpty ? "Codex: its session is kept once Codex has made it"
        : "Codex, session \(t.str("codexSession")): a refresh, a restart or its wake resumes it"
    } else if isGrok(t) {
      tip = t.str("grokSession").isEmpty ? "Grok: its session is kept from its start"
        : "Grok, session \(t.str("grokSession")): a refresh, a restart or its wake resumes it"
    }
    // a Gemini, Codex or Grok tile sleeps as a Claude tile does (release 41, feat/agent-links; sidebar.cpp :1543): the same words
    if isAgy(t) || isCodex(t) || isGrok(t) {
      if t.asleep { tip = "asleep since " + (t.num("sleptAt").flatMap { $0 > 0 ? localTime($0) : nil } ?? "?") + ": " + tip }
      else if !t.str("sleepBlocker").isEmpty { tip += "\nawake: " + t.str("sleepBlocker") }
      else { tip += "\nawake: may sleep at the next check" }
    }
    if TestHooks.active { ageTips[t.id] = tip }                               // (`dump m22` says it)
    if !tip.isEmpty { TileHits.add(l, t.id, "age", CGRect(x: c.right + 6, y: c.y, width: w, height: 17), tip) }
    return 0
  }
  /// toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }) in en-US
  static func localTime(_ ms: Double) -> String {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "h:mm a"
    return f.string(from: Date(timeIntervalSince1970: ms / 1000))
  }

  /// .t-quad: an R x C grid of cells, 1 px gaps, the occupied ones lit (windows: the cells of the layout; an outline when another window holds it)
  static func quad(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile, l = c.list
    guard quadShown(l, t) else { return 0 }
    let g = c.meta.grid, sz = quadSize(c.meta), elsewhere = self.elsewhere(l, t)
    let cells = (l.window?.delegate as? DeckWindowController)?.layout.cells(of: t.id) ?? []
    let r = CGRect(x: c.right - sz, y: c.y + (sz > 11 ? 1 : 3), width: sz, height: sz)
    let cw = (sz - CGFloat(g.cols - 1)) / CGFloat(g.cols), ch = (sz - CGFloat(g.rows - 1)) / CGFloat(g.rows)
    for row in 0..<g.rows {
      for col in 0..<g.cols {
        let k = row * g.cols + col + 1                                           // VERIFY: GridLayout.cells(of:) numbers the cells 1-based, row by row
        (cells.contains(k) ? Theme.rgb(0xbdbdbd) : Theme.rgb(0x2a2a2a)).setFill()
        CGRect(x: r.minX + CGFloat(col) * (cw + 1), y: r.minY + CGFloat(row) * (ch + 1), width: cw, height: ch).fill()
      }
    }
    if elsewhere { Theme.rgb(0x6f7fa0).setStroke(); NSBezierPath(rect: r.insetBy(dx: -0.5, dy: -0.5)).stroke() }
    TileHits.add(l, t.id, "quad", r, elsewhere ? "in deck window \((t.inWindow ?? 0) + 1) \u{2014} select to bring it here" : "where this session sits in the layout")
    c.right -= sz + 6
    return 0
  }

  /// .t-effort: the tag. restart pending, ultracode (purple, pulsing) and max (a rainbow, drifting) as the css has them
  static func effort(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile, l = c.list, anim = DeckAnimation.shared
    guard showsEffort(t, c.meta) else { return 0 }
    let lk = look(t, c.meta), own = lk.color
    let text = effortText(t), level = self.level(t)
    let ultra = t.ultracode, maxLvl = level == "max", an = anim.on && lk.motion
    let fancyMax = maxLvl && own == nil, fancyUltra = ultra && own == nil
    let w = effortWidth(t), er = CGRect(x: c.right - w, y: c.y + 1, width: w, height: 15)
    var ec = Theme.rgb(0xcfcbc4), eb = Theme.rgb(0x4a4a4a), ebg: NSColor? = Theme.rgb(0x1f1f1f)
    switch level {
    case "low": ec = Theme.rgb(0x7a7a7a); eb = Theme.rgb(0x3a3a3a)
    case "medium": ec = Theme.rgb(0xa8a8a8); eb = Theme.rgb(0x4a4a4a)
    case "high": ec = Theme.rgb(0xd8d4cc); eb = Theme.rgb(0x555555)
    case "xhigh": ec = .white; eb = Theme.rgb(0x8a8a8a); ebg = Theme.rgb(0x2a2a2a)
    case "max": eb = Theme.rgb(0x7a7a7a); ebg = nil                              // the background is clipped to the text
    default: break
    }
    if ultra { ec = Theme.rgb(0xd8b4fe); eb = Theme.rgb(0x7c3aed); ebg = Theme.rgb(0x1d1530) }
    if an && fancyUltra {                                                        // ultra-pulse-text
      let p = anim.pulse(2400)
      ec = Tint.mix(Theme.rgb(0xa78bfa), Theme.rgb(0xf3e8ff), p); eb = Tint.mix(Theme.rgb(0x5b21b6), Theme.rgb(0xc084fc), p)
    }
    if let o = own { ec = o; eb = Tint.mix(o, .black, 0.5); if ebg == nil { ebg = Theme.rgb(0x1f1f1f) } }   // the person's colour: the text, a darker border
    if let bg = ebg { bg.setFill(); er.fill() }
    if fancyMax && fancyUltra {                                                  // the ultracode text in a rainbow frame
      let ring = NSBezierPath(rect: er); ring.append(NSBezierPath(rect: er.insetBy(dx: 1, dy: 1))); ring.windingRule = .evenOdd
      NSGraphicsContext.saveGraphicsState(); ring.addClip()
      Tint.gradient(Tint.rainbow)?.draw(from: CGPoint(x: er.minX, y: 0), to: CGPoint(x: er.maxX, y: 0), options: [])
      NSGraphicsContext.restoreGraphicsState()
    } else { eb.setStroke(); NSBezierPath(rect: er.insetBy(dx: 0.5, dy: 0.5)).stroke() }
    let hue = an ? anim.hueDeg(4500) : 0
    let s = NSMutableAttributedString(string: text, attributes: effortAttrs.merging([.foregroundColor: ec]) { $1 })
    if fancyMax && !ultra {                                                      // a window onto a rainbow three boxes wide, the whole tag turning through the hues when animated
      let n = s.length, stops = Tint.rainbow + [(1.0, 0xff5f6d as UInt32)]
      for i in 0..<n {
        let f = n > 1 ? CGFloat(i) / CGFloat(n - 1) / 3 : 0
        s.addAttribute(.foregroundColor, value: Tint.hueRot(gradientColor(stops, f), hue), range: NSRange(location: i, length: 1))
      }
    }
    s.draw(at: CGPoint(x: er.minX + 5, y: er.minY + 1))
    if an && (fancyUltra || fancyMax) { anim.moving(l) }
    let model = isCodex(t) ? t.str("codexModel") : t.str("grokModel")
    let tip = isAgy(t) ? (t.str("agyModel").isEmpty ? "effort" : t.str("agyModel"))
      : (isCodex(t) || isGrok(t)) ? (model.isEmpty ? "effort" : model)
      : t.bool("modelPending") ? "a model / effort change takes effect when this tile next goes idle; the first answer after it re-reads its context"
      : ultra ? "ultracode on \u{00B7} effort " + (t.effort.isEmpty ? "?" : t.effort) : "effort level of the last answer"
    TileHits.add(l, t.id, "effort", er, tip)
    c.right -= w + 6
    return 0
  }
  static func gradientColor(_ stops: [(CGFloat, UInt32)], _ f: CGFloat) -> NSColor {
    guard let first = stops.first, let last = stops.last else { return .white }
    if f <= first.0 { return Theme.rgb(first.1) }
    for i in 1..<stops.count where f <= stops[i].0 {
      let a = stops[i - 1], b = stops[i]
      return Tint.mix(Theme.rgb(a.1), Theme.rgb(b.1), Double((f - a.0) / max(0.0001, b.0 - a.0)))
    }
    return Theme.rgb(last.1)
  }

  // ------------------------------------------------------------------------------------------------ the bars
  /// Settings -> bars hidden: the usage-bars toggle is the tile strip's (M05) and keeps its answer under this key (VERIFY with M05's pref name)
  static var barsShown: Bool { !UserDefaults.standard.bool(forKey: "hideBars") }

  struct BarCfg { var show = true; var name = "", from = "", to = "" }
  static func barCfg(_ key: String, _ m: DeckMeta) -> BarCfg {
    var c: BarCfg
    switch key {
    case "session": c = BarCfg(show: true, name: "Session (5 h)", from: "#22c55e", to: "#ef4444")
    case "week": c = BarCfg(show: true, name: "Week", from: "#22c55e", to: "#ef4444")
    case "fable": c = BarCfg(show: true, name: "Fable (if applicable)", from: "#22d3ee", to: "#d946ef")
    default: c = BarCfg(show: true, name: "Context", from: "#fbbf24", to: "#f97316")
    }
    let b = m.settings.obj("bars").obj(key)
    if !b.isEmpty { c.show = b.bool("show"); c.name = b.str("name"); c.from = b.str("from"); c.to = b.str("to") }
    return c
  }
  struct BarRow { let key: String; let cfg: BarCfg; let used: Double; let has: Bool }
  struct BarsLayout {
    var rows: [BarRow] = [], sLbl = false, wLbl = false, lblCol = false, ok = false, countdown = false
    /// a week read off the program's own screen (a Grok tile's footer, grokUsage.seen; sidebar.cpp :781): the week bar alone, its
    /// label the time it was seen (Grok says no reset time there)
    var seen = false
    var u: JSONObject = [:], note = "", noteH: CGFloat = 0, H: CGFloat = 0, rowsH: CGFloat = 0
    /// a Codex or Grok tile's context, by its own three levels (codexContext / grokContext: green | yellow | red; "" = the ramp) and
    /// the words its bar's tooltip adds (" used (Nk of Mk tokens): ...")
    var ctxLevel = "", ctxTip = ""
    var total: CGFloat { H + (note.isEmpty ? 0 : 6 + noteH) }
  }
  static let noteFont = NSFont.systemFont(ofSize: 10)
  /// 30-tiles.js applyBars: what the bars of this tile are, and how tall (`width` = the tile's inner width). nil = none.
  /// A Gemini tile's are agy's quota, a Codex tile's Codex's own limits (codexUsage, the tile's else the deck's); a Grok tile has its
  /// context alone (sidebar.cpp ctxOnly: Grok writes no limits on disk), with no reset labels.
  static func barsLayout(_ t: Tile, _ m: DeckMeta, width: CGFloat) -> BarsLayout? {
    guard barsShown, hasEffort(t) else { return nil }
    // a Grok tile: its week as its footer said it (grokUsage, 2026-12-17), else its context alone
    let ctxOnly = isGrok(t) && t.dict("grokUsage").isEmpty
    let own = isAgy(t) || isCodex(t) || (isGrok(t) && !ctxOnly)
    if ctxOnly && t.num("context") == nil { return nil }
    var u: JSONObject = [:]
    if isAgy(t) { u = t.dict("agyUsage").isEmpty ? m.dict("agyUsage") : t.dict("agyUsage") }
    else if isCodex(t) {                                                          // the tile's own, else its account's newest (2026-12-17)
      let acct = m.dict("codexUsageByAccount").dict(t.str("codexAccount"))
      u = !t.dict("codexUsage").isEmpty ? t.dict("codexUsage") : acct          // (none read for its account = no bars, never another account's: 2026-12-22)
    }
    else if isGrok(t) { u = t.dict("grokUsage") }
    else if !ctxOnly { u = m.usage.obj(t.account) }
    if own && u.isEmpty { return nil }
    if u["error"] != nil && own { u = ["state": "error", "error": u["error"] as Any] }
    var b = BarsLayout(); b.u = u
    let sess = u.obj("session"), week = u.obj("week")
    b.seen = !ctxOnly && u.bool("seen") && !week.isEmpty
    b.ok = ctxOnly || b.seen || (!sess.isEmpty && !week.isEmpty)
    let lbl = m.settings.obj("barLabels")
    let lTime = lbl.isEmpty ? true : lbl.bool("time"), lDay = lbl.isEmpty ? true : lbl.bool("day")
    b.countdown = m.settings.str("barLabelMode") == "countdown"
    var same = false
    if b.countdown && b.ok, let a = parseTime(sess["resetsAt"]), let w = parseTime(week["resetsAt"]) { same = abs(a - w) < 60000 }
    b.sLbl = lTime && !ctxOnly && !b.seen; b.wLbl = (lDay || b.seen) && !same && !ctxOnly; b.lblCol = (lTime || lDay || b.seen) && !ctxOnly
    var fable: JSONObject?                                                        // the Fable-scoped weekly window, only on a tile whose model is Fable
    if t.model.lowercased().contains("fable") { fable = u.arr("scoped").compactMap { $0 as? JSONObject }.first { $0.str("model").lowercased().contains("fable") } }
    func add(_ key: String, _ seg: JSONObject?, avail: Bool, isCtx: Bool = false) {
      let cfg = barCfg(key, m)
      if !cfg.show || (key == "fable" && seg == nil) || (isCtx && t.num("context") == nil) { return }
      var used = 0.0, has = false
      if isCtx { used = t.num("context") ?? 0; has = true }
      else if avail, let seg = seg, let v = seg.num("used") { used = v; has = true }
      b.rows.append(BarRow(key: key, cfg: cfg, used: max(0, min(100, used)), has: has))
    }
    if !ctxOnly {
      if !b.seen { add("session", sess.isEmpty ? nil : sess, avail: b.ok) }
      add("week", week.isEmpty ? nil : week, avail: b.ok)
      add("fable", fable, avail: b.ok)
    }
    add("context", nil, avail: true, isCtx: true)
    if isCodex(t) || isGrok(t) {                                                  // core/deck/codex.hpp contextOf; grok.hpp the same three levels
      let cx = t.dict(isGrok(t) ? "grokContext" : "codexContext")
      b.ctxLevel = cx.str("level")
      if !b.ctxLevel.isEmpty {
        let k = Int(((cx.num("tokens") ?? 0) / 1000).rounded()), wnd = Int(((cx.num("window") ?? 0) / 1000).rounded())
        b.ctxTip = " used (\(k)k of \(wnd)k tokens)" + (b.ctxLevel == "red" ? ": compact at the next safe moment" : b.ctxLevel == "yellow" ? ": prepare for compaction" : "")
      }
    }
    let lblsH: CGFloat = (b.sLbl ? 9 : 0) + (b.wLbl ? 9 : 0)
    b.rowsH = b.rows.isEmpty ? 0 : 4 * CGFloat(b.rows.count) + 3 * CGFloat(b.rows.count - 1)
    b.H = max(lblsH, b.rowsH)
    switch u.str("state") {
    case "expired": b.note = "usage unavailable: login expired, a running session in this account refreshes it"
    case "no-credentials": b.note = "usage unavailable: not logged in"
    case "error" where !b.ok: b.note = "usage unavailable: " + (u.str("error").isEmpty ? "error" : u.str("error"))
    case "rate-limited" where !b.ok: b.note = "usage: rate limited, retrying later"
    default: break
    }
    if !b.note.isEmpty {
      b.noteH = ceil(NSAttributedString(string: b.note, attributes: [.font: noteFont]).boundingRect(with: CGSize(width: width, height: 400), options: [.usesLineFragmentOrigin]).height)
    }
    return b
  }
  /// what TileListView.height adds for the bars: the 2 px margin, the block, 1 px
  static func barsHeight(_ t: Tile, _ m: DeckMeta, width: CGFloat) -> CGFloat {
    guard let b = barsLayout(t, m, width: width), b.total > 0 else { return 0 }
    return 2 + b.total + 1
  }
  static func bars(_ c: TileFaceContext) -> CGFloat {
    let t = c.tile, l = c.list
    guard let b = barsLayout(t, c.meta, width: c.inner.width), b.total > 0 else { return 0 }
    let x = c.inner.minX, w = c.inner.width, y = c.y + 2, now = l.nowMs
    let dim = c.dim
    var colW: CGFloat = 0                                                         // the label column: 34 (style.css .bars-lbls) or the widest label, whichever is more
    if b.lblCol {
      let lf = NSFont.systemFont(ofSize: 9)
      func label(_ seg: JSONObject, session: Bool) -> String {
        guard b.ok, !seg.isEmpty, seg.num("used") != nil else { return "\u{2014}" }
        if b.seen && !session { return seenClock(b.u.num("at")) }                // when it was seen (sidebar.cpp :841 fmtClock)
        let iso = seg["resetsAt"]
        if session { return b.countdown ? untilHours(iso, now) : resetTime(iso) }
        return b.countdown ? untilDays(iso, now) : resetDay(iso)
      }
      var texts: [(String, CGFloat)] = []                                         // column, space-between: the first at the top, the last at the bottom
      if b.sLbl { texts.append((label(b.u.obj("session"), session: true), y)) }
      if b.wLbl { texts.append((label(b.u.obj("week"), session: false), b.sLbl ? y + b.H - 9 : y)) }
      // fixup 1 (second Mac run): the css column is 34 wide and a long label ("631660h", "10h 59m") ran over the bars; the column is as
      // wide as its widest label (measured), at most half the block, and the bars start 6 after it
      let ink = Theme.fgDim.withAlphaComponent(dim)
      let widest = texts.map { ceil(NSAttributedString(string: $0.0, attributes: [.font: lf]).size().width) }.max() ?? 0
      colW = min(max(34, widest), max(34, (w / 2).rounded(.down)))
      let para = NSMutableParagraphStyle(); para.lineBreakMode = .byClipping
      for (s, yy) in texts {
        NSAttributedString(string: s, attributes: [.font: lf, .foregroundColor: ink, .paragraphStyle: para])
          .draw(with: CGRect(x: x, y: yy - 1, width: colW, height: 12), options: [.usesLineFragmentOrigin])   // VERIFY: the same top as draw(at:) gave (y - 1); the box clips a label wider than the column
      }
    }
    let bx = b.lblCol ? x + colW + 6 : x, bw = b.lblCol ? max(0, w - colW - 6) : w
    var ry = y + (b.H - b.rowsH) / 2
    for r in b.rows {
      let bar = CGRect(x: bx, y: ry, width: bw, height: 4)
      let alpha = dim * (b.ok ? 1 : 0.5)                                          // .t-bars.unavailable .bar { opacity: 0.5 }
      Theme.track.withAlphaComponent(alpha).setFill(); bar.fill()
      // .fill { transition: width 400ms ease, background 400ms ease }
      let usedNow = DeckAnimation.shared.trans("\(t.id)|bar|\(r.key)", r.has ? r.used : 0, dur: 400, in: l)
      if (r.has && r.used > 0) || usedNow > 0.01 {
        let fw = bar.width * CGFloat(usedNow / 100), fr = CGRect(x: bar.minX, y: bar.minY, width: fw, height: 4)
        let tt = usedNow / 100
        var c1 = Tint.ramp(r.cfg.from, r.cfg.to, max(0, tt - 0.12)), c2 = Tint.ramp(r.cfg.from, r.cfg.to, tt)
        if r.key == "context", let lv = contextLevelColour(b.ctxLevel) { c1 = lv; c2 = lv }      // a Codex (or Grok) tile's own three levels
        let g = NSGradient(starting: c1.withAlphaComponent(alpha), ending: c2.withAlphaComponent(alpha))
        fillGradient(g, fr, from: CGPoint(x: fr.minX, y: 0), to: CGPoint(x: max(fr.minX + 0.01, fr.maxX), y: 0))
      }
      TileHits.add(l, t.id, "bar-" + r.key, bar.insetBy(dx: 0, dy: -1.5), (r.has ? r.cfg.name + ": \(Int((r.used).rounded()))%" : r.cfg.name) + (r.key == "context" ? b.ctxTip : ""))
      ry += 7
    }
    if !b.note.isEmpty {
      NSAttributedString(string: b.note, attributes: [.font: noteFont, .foregroundColor: Theme.fgFaint.withAlphaComponent(dim)])
        .draw(with: CGRect(x: x, y: y + b.H + 6, width: w, height: b.noteH), options: [.usesLineFragmentOrigin])
    }
    return 2 + b.total + 1
  }

  /// codexContext / grokContext `level`: red, yellow, green (sidebar.cpp bars); nil = the bar's own ramp
  static func contextLevelColour(_ level: String) -> NSColor? {
    switch level {
    case "red": return Theme.rgb(0xef4444)
    case "yellow": return Theme.rgb(0xfbbf24)
    case "green": return Theme.rgb(0x22c55e)
    default: return nil
    }
  }

  // ---- the labels (windows/src/sidebar.cpp fmtResetTime / fmtResetDay / fmtUntilHours / fmtUntilDays; 30-tiles.js)
  static func parseTime(_ v: Any?) -> Double? {
    if let n = v as? NSNumber, !(v is Bool) { let d = n.doubleValue; return d > 1e11 ? d : d * 1000 }
    guard let s = v as? String, !s.isEmpty else { return nil }
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f.date(from: s) { return d.timeIntervalSince1970 * 1000 }
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: s).map { $0.timeIntervalSince1970 * 1000 }
  }
  /// sidebar.cpp fmtClock: "h:mm" of a time in ms
  static func seenClock(_ ms: Double?) -> String {
    guard let ms = ms else { return "\u{2014}" }
    let d = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: ms / 1000)), h = d.hour ?? 0
    return String(format: "%d:%02d", h % 12 == 0 ? 12 : h % 12, d.minute ?? 0)
  }
  static func resetTime(_ iso: Any?) -> String {
    guard let ms = parseTime(iso) else { return "\u{2014}" }
    let d = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: ms / 1000)), h = d.hour ?? 0
    return String(format: "%d:%02d%@", h % 12 == 0 ? 12 : h % 12, d.minute ?? 0, h >= 12 ? "p" : "a")
  }
  static func resetDay(_ iso: Any?) -> String {
    guard let ms = parseTime(iso) else { return "\u{2014}" }
    let d = Calendar.current.dateComponents([.month, .day], from: Date(timeIntervalSince1970: ms / 1000))
    return "\(d.month ?? 0).\(d.day ?? 0)"
  }
  static func untilHours(_ iso: Any?, _ now: Double) -> String {
    guard let t = parseTime(iso) else { return "\u{2014}" }
    let ms = t - now
    if ms <= 0 { return "now" }
    let m = Int((ms / 60000).rounded(.up)), h = m / 60
    return h >= 1 ? String(format: "%dh %02dm", h, m % 60) : "\(m)m"
  }
  static func untilDays(_ iso: Any?, _ now: Double) -> String {
    guard let t = parseTime(iso) else { return "\u{2014}" }
    let ms = t - now
    if ms < 24 * 3600000 { return untilHours(iso, now) }
    return "\(Int((ms / 86400000).rounded(.up)))d"
  }

  // ------------------------------------------------------------------------------------------------ the reorder's drop bar
  /// style.css .tile.drop-before / .drop-after: a 3 px bar of --fg-dim (inside the tile's edge here: the next tile is drawn after this one)
  static func insertion(_ c: TileFaceContext) -> CGFloat {
    let l = c.list
    guard l.dropMark == c.tile.id else { return 0 }
    Theme.fgDim.setFill()
    CGRect(x: c.rect.minX, y: l.dropBefore ? c.rect.minY : c.rect.maxY - 3, width: c.rect.width, height: 3).fill()
    return 0
  }
}

// ---------------------------------------------------------------------------------------------- tooltips: where the parts are
/// The rectangles the face pieces drew, per list and tile, with their words: TileListView.tip(at:) and the driver's `tile-tip` zones read them.
enum TileHits {
  struct Hit { let rect: CGRect; let part: String; let tip: String }
  private static var store: [ObjectIdentifier: [String: [Hit]]] = [:]
  static func reset(_ l: TileListView, _ id: String) { store[ObjectIdentifier(l), default: [:]][id] = [] }
  static func add(_ l: TileListView, _ id: String, _ part: String, _ rect: CGRect, _ tip: String) {
    if tip.isEmpty { return }
    store[ObjectIdentifier(l), default: [:]][id, default: []].append(Hit(rect: rect, part: part, tip: tip))
  }
  static func hits(_ l: TileListView, _ id: String) -> [Hit] { store[ObjectIdentifier(l)]?[id] ?? [] }
  static func tip(_ l: TileListView, _ id: String, at p: CGPoint) -> String? { hits(l, id).first { $0.rect.contains(p) }?.tip }
  /// the driver's zones: `tile-tip <tile id>`, arg = the part (age first)
  static func zones(_ l: TileListView, visible: CGRect) -> [TestZone] {
    var out: [TestZone] = []
    for (id, _, r) in l.testRows where r.intersects(visible) {
      let hs = hits(l, id).sorted { ($0.part == "age" ? 0 : 1, $0.part) < ($1.part == "age" ? 0 : 1, $1.part) }
      for h in hs { out.append(TestZone("tile-tip", id, label: h.tip, arg: h.part, frame: l.testFrame(h.rect))) }
    }
    return out
  }
}

// ---------------------------------------------------------------------------------------------- the pane name's face
/// 20-terminals.js paintPaneNames / windows/src/app.cpp drawPane: the abbreviation in the provider's colour, the cloud
/// mark, the title, the session's ask mark after it, a plate when hovered, a tooltip, the attention colour.
enum PaneNameFace {
  static func controller(_ v: NSView) -> DeckWindowController? { v.window?.delegate as? DeckWindowController }
  static func tip(_ t: Tile?, abbr: String, ask: AskModel.Mark?, title: String) -> String {
    (abbr.isEmpty ? "" : abbr + " ") + (t?.kind == "cloud" ? "(cloud) " : "") + title + (ask.map { " \u{00B7} " + $0.title } ?? "")
  }
  /// the pane's name band: returns the label's rectangle (for the hover and the tooltip)
  @discardableResult static func draw(_ pf: PaneFrame, _ f: CGRect, in chrome: PaneChromeView) -> CGRect {
    let ctl = controller(chrome), id = pf.pane.id, t = ctl?.meta.tile(id)
    let pn = Theme.paneNameSize, h = (pn * 1.2).rounded() + 3
    let hover = chrome.hoverName == id, attn = pf.attention
    let ask = ctl?.sidebar.list.askMarks[id]
    let nameFont = NSFont.systemFont(ofSize: pn), boldFont = NSFont.systemFont(ofSize: pn, weight: .semibold)
    let cloud = t.map(TileFacePieces.isCloud) ?? false
    // width first, for the plate
    let abbrS = NSAttributedString(string: pf.abbr, attributes: [.font: boldFont])
    let titleW = NSAttributedString(string: pf.title, attributes: [.font: nameFont]).size().width
    var lead: CGFloat = pf.abbr.isEmpty ? 0 : abbrS.size().width
    if cloud { lead += 3 + pn }
    if !pf.abbr.isEmpty || cloud { lead += 6 }
    let markW = ask.map { AsksTileView.markSize($0).width } ?? 0
    let maxW = f.width * 0.7
    let w = min(maxW, 8 + lead + titleW + (markW > 0 ? 6 + markW : 0) + 7)
    let label = CGRect(x: f.minX + 1, y: f.minY + 1, width: w, height: h)
    if hover { Theme.rgb(0x282828, alpha: 0.92).setFill(); label.fill() }          // the plate, as the css :hover
    var x = f.minX + Theme.panePadLeft
    let y = f.minY + 3
    let busy = pf.busy
    if !pf.abbr.isEmpty {
      let col = t.map { TileFacePieces.abbrColor($0, busy: busy) } ?? (busy ? Theme.green : Theme.fgDim)
      NSAttributedString(string: pf.abbr, attributes: [.font: boldFont, .foregroundColor: col]).draw(at: CGPoint(x: x, y: y))
      x += abbrS.size().width
    }
    if cloud { TileFacePieces.drawCloud(at: CGPoint(x: x + 3, y: y + (h - 3 - pn) / 2 + 1), size: pn, color: busy ? Theme.green : Theme.cloud); x += 3 + pn }
    if !pf.abbr.isEmpty || cloud { x += 6 }
    let tcol = attn ? Theme.attention : hover ? Theme.fg : Theme.fgDim
    let avail = max(0, label.maxX - 7 - x - (markW > 0 ? 6 + markW : 0))
    let t2 = NSAttributedString(string: pf.title, attributes: [.font: nameFont, .foregroundColor: tcol])
    t2.draw(with: CGRect(x: x, y: y, width: avail > 0 ? avail : max(0, f.maxX - x - Theme.panePadRight), height: pn * 1.3), options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin])
    if let m = ask, x + min(titleW, avail) + 6 + markW <= label.maxX - 6 {          // rides after the name (.pane-name .pane-ask)
      AsksTileView.drawMark(m, at: CGPoint(x: x + min(titleW, avail) + 6, y: label.minY + (h - 13) / 2 - 1))
    }
    return label
  }
  /// the colour of the attention frame round a pane: amber, pulsing between #8a6a1c and #f0b429 while animations are on (desk-attn-pulse, 1.6 s)
  static func attentionColor(for v: NSView) -> NSColor {
    let a = DeckAnimation.shared
    guard a.on else { return Theme.attention }
    a.moving(v)
    return Tint.mix(Theme.rgb(0x8a6a1c), Theme.attention, a.pulse(1600))
  }
  /// the tooltip rectangles are re-made with the labels (PaneChromeView.draw calls this after each label)
  static func labelTip(_ chrome: PaneChromeView, _ pf: PaneFrame, _ label: CGRect) -> String {
    let ctl = controller(chrome)
    return tip(ctl?.meta.tile(pf.pane.id), abbr: pf.abbr, ask: ctl?.sidebar.list.askMarks[pf.pane.id], title: pf.title)
  }
}

/// the pane names' tooltips, by where the pointer is
final class PaneNameTips: NSObject, NSViewToolTipOwner {
  weak var chrome: PaneChromeView?
  func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
    guard let c = chrome else { return "" }
    for pf in c.frames { if let r = c.nameRects[pf.pane.id], r.contains(point) { return PaneNameFace.labelTip(c, pf, r) } }
    return ""
  }
}
