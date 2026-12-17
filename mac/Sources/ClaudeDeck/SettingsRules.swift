// mac/Sources/ClaudeDeck/SettingsRules.swift — package M09: Settings -> Accounts -> "What each account sees": each saved
// account with its labels and its "why" view, then the rules table (thing | name | way | who | note | ×). The deck sends
// `accountRules`, `accountLabels`, `ruleFeatures`, `accountWhy`, `ruleOwn`; Save sends `accountRules` and `accountLabels` back
// and the deck cleans them (drops a row with no name or nobody named). Only from a deck that sent the table.
// An extension of SettingsExtras (SettingsProviders.swift), which installs it and merges its payload.
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain).
// Windows counterpart: windows/src/settings.hpp whyLines / ruleWhoText / the rules block (:537-594), app.cpp rule-* clicks
// (:3809-3819). JS mirrored: renderer/js/50-settings.js paintRules / ruleRow. Core: core/deck/deck_rules.cpp, accountrules.hpp.
import AppKit

/// one row of the rules table
final class SettingsRuleRow {
  let view = NSStackView()
  var kind = "variable", way = "hide", feature = ""
  var kindPop: NSPopUpButton!, wayPop: NSPopUpButton!, featPop: NSPopUpButton!
  var name: NSTextField!, who: NSTextField!, note: NSTextField!
  var rm: NSButton!
}
/// one saved account's labels box and its "why" lines
final class SettingsLabelRow {
  let key: String                                  // "<provider>:<id>"
  let field: NSTextField
  let why: NSStackView
  var whyBtn: NSButton?
  var name = ""                                    // what the row is called ("Codex cx"; the m09 dump says it)
  init(key: String, field: NSTextField, why: NSStackView) { self.key = key; self.field = field; self.why = why }
}

enum SettingsRules {
  /// a provider's name as the rows say it (ui.hpp providerName): Codex's and Grok's accounts are theirs, not "Claude" (release 41)
  static func providerWord(_ p: String) -> String { p == "gemini" ? "Gemini" : p == "codex" ? "Codex" : p == "grok" ? "Grok" : "Claude" }
  /// the deck's accountWhy entry { hidden: [{ kind, name, rule, words, note, matches? }], shared } -> (text, dim) (settings.hpp whyLines)
  static func whyLines(_ w: JSONObject, own: [String]) -> [(String, Bool)] {
    var out: [(String, Bool)] = []
    let hidden = w.arr("hidden").compactMap { $0 as? JSONObject }
    if hidden.isEmpty { out.append(("Nothing is hidden from it.", false)) }
    for h in hidden {
      var what = h.str("name")
      if h.str("kind") == "variable", let mt = h["matches"] as? [Any] {
        let names = mt.compactMap { $0 as? String }
        if mt.isEmpty { what += " (not set on this Mac now)" }
        else if !(names.count == 1 && names[0] == h.str("name")) { what += " (here: " + names.joined(separator: ", ") + ")" }
      }
      var words = h.str("words")
      if let r = words.range(of: ": ") { words = String(words[r.upperBound...]) }
      let rule = h["rule"] is NSNumber ? String(h.int("rule") ?? 0) : "?"
      out.append(("Hidden: \(h.str("kind")) \(what) \u{2014} rule \(rule), \(words)" + (h.str("note").isEmpty ? "" : " \u{2014} \(h.str("note"))"), false))
    }
    if !own.isEmpty { out.append(("The deck's own (never passed to any session): " + own.joined(separator: ", "), true)) }
    if let n = (w["shared"] as? NSNumber)?.intValue { out.append(("Everything else is shared: \(n) \(n == 1 ? "variable" : "variables") of this deck's environment reach it.", true)) }
    return out
  }
  /// a selector as the table shows it: "provider:gemini" -> "provider gemini", "account:claude:vv" -> "account claude:vv"
  static func whoText(_ who: Any?) -> String {
    if let s = who as? String { return s }
    return (who as? [Any] ?? []).compactMap { $0 as? String }.map { t -> String in
      guard let c = t.firstIndex(of: ":") else { return t }
      var x = t; x.replaceSubrange(c...c, with: " "); return x
    }.joined(separator: ", ")
  }
}

extension SettingsExtras {
  /// the blocks for Accounts, after the table: sub heading, hint, each account's labels, the table, "+ add rule", the hint
  func rulesSection(_ s: JSONObject) -> [NSView] {
    ruleFeatures = s.arr("ruleFeatures").compactMap { $0 as? JSONObject }
    accountWhy = s.obj("accountWhy"); ruleOwn = s.arr("ruleOwn").compactMap { $0 as? String }
    var out: [NSView] = []
    out.append(subhead("What each account sees"))
    out.append(hint("Everything is shared unless a rule hides it. A rule hides a thing FROM the accounts it names, or keeps it TO them (every other account loses it); a hide always wins. Who: provider gemini, label test, account vv, or all; several with commas. Labels are your own words for an account; its provider is always one of them."))
    // each saved account: its labels, and a "why" view of what is hidden from it
    let labels = s.obj("accountLabels")
    for r in tableRows where !r.id.isEmpty {
      let key = r.provider + ":" + r.id
      let l = (labels[key] as? [Any] ?? []).compactMap { $0 as? String }.joined(separator: ", ")
      let own = (labels[key] as? String) ?? l
      let lab = (r.label?.stringValue ?? "").isEmpty ? r.id : (r.label?.stringValue ?? "")
      let nm = NSTextField(labelWithString: SettingsRules.providerWord(r.provider) + " " + lab); nm.font = NSFont.systemFont(ofSize: 11); nm.textColor = Theme.fgDim
      nm.widthAnchor.constraint(equalToConstant: min(max(60, width * 0.3), width * 0.4)).isActive = true
      nm.lineBreakMode = .byTruncatingTail
      let f = edit(nil, own, placeholder: "labels: company, test"); f.setContentHuggingPriority(.defaultLow, for: .horizontal)
      let why = NSStackView(); why.orientation = .vertical; why.alignment = .leading; why.spacing = 1; why.isHidden = true
      let lr = SettingsLabelRow(key: key, field: f, why: why)
      let btn = smallButton("why", tip: "What is hidden from this account, by which rule") { [weak self, weak lr] in
        guard let self = self, let lr = lr else { return }
        if lr.why.isHidden { self.paintWhy(lr) }
        lr.why.isHidden.toggle()
      }
      lr.whyBtn = btn; lr.name = nm.stringValue; labelRows.append(lr)
      let row = hrow([nm, f, btn]); row.distribution = .fill
      out.append(row); out.append(why)
    }
    // the table
    rulesStack = NSStackView(); rulesStack.orientation = .vertical; rulesStack.alignment = .leading; rulesStack.spacing = 5
    for r in s.arr("accountRules").compactMap({ $0 as? JSONObject }) { addRule(r) }
    out.append(rulesStack)
    out.append(smallButton("+ add rule", id: "rule-add") { [weak self] in self?.addRule(nil) })
    out.append(hint("variable: left out of what a session of that account starts with (a name, or a pattern with *; never a value). folder: not handed to it by the deck. feature: that account's sessions are left out of it. Never hidden, whatever a pattern says: the variables that tell a session its account and its home folder, and the ones the deck sets itself. \"why\" shows the rules as saved."))
    return out
  }

  /// the "why" lines of one account, from the deck's accountWhy as saved
  private func paintWhy(_ lr: SettingsLabelRow) {
    for v in lr.why.arrangedSubviews { lr.why.removeArrangedSubview(v); v.removeFromSuperview() }
    for (text, dim) in SettingsRules.whyLines(accountWhy.obj(lr.key), own: ruleOwn) {
      let l = NSTextField(wrappingLabelWithString: text); l.font = Theme.subFont; l.textColor = dim ? Theme.rgb(0x8c8c8c) : Theme.rgb(0xb4b4b4)
      l.preferredMaxLayoutWidth = width - 12
      lr.why.addArrangedSubview(l)
    }
  }

  /// a rule row from the deck's `{ kind, name, way, who, note }`, or a blank one (a variable, hidden)
  func addRule(_ r: JSONObject?) {
    let x = SettingsRuleRow()
    let firstFeature = ruleFeatures.first?.str("id") ?? "links"
    let k = r?.str("kind") ?? "variable"
    x.kind = k == "folder" ? "folder" : k == "feature" ? "feature" : "variable"
    x.way = r?.str("way") == "keep" ? "keep" : "hide"
    x.feature = x.kind == "feature" ? (r?.str("name") ?? firstFeature) : firstFeature
    x.kindPop = popup([("variable", "variable"), ("folder", "folder"), ("feature", "feature")], selected: x.kind, width: 84) { [weak self, weak x] in
      guard let self = self, let x = x else { return }
      x.kind = (x.kindPop.selectedItem?.representedObject as? String) ?? "variable"; self.paintRule(x)
    }
    x.featPop = popup(ruleFeatures.map { ($0.str("id"), $0.str("name").isEmpty ? $0.str("id") : $0.str("name")) }, selected: x.feature, width: 150) { [weak x] in
      if let x = x { x.feature = (x.featPop.selectedItem?.representedObject as? String) ?? x.feature }
    }
    x.wayPop = popup([("hide", "hidden from"), ("keep", "kept to")], selected: x.way, width: 104) { [weak x] in
      if let x = x { x.way = (x.wayPop.selectedItem?.representedObject as? String) ?? "hide" }
    }
    x.name = edit(nil, x.kind == "feature" ? "" : (r?.str("name") ?? ""), placeholder: "NAME or *_PATTERN")
    x.name.setContentHuggingPriority(.defaultLow, for: .horizontal)
    x.who = edit(nil, SettingsRules.whoText(r?["who"]), placeholder: "provider gemini", w: 120)
    x.note = edit(nil, r?.str("note") ?? "", placeholder: "note", w: 110)
    x.rm = smallButton("\u{00D7}", tip: "Remove this rule") { [weak self, weak x] in
      guard let self = self, let x = x else { return }
      self.ruleRows.removeAll { $0 === x }; self.rulesStack.removeArrangedSubview(x.view); x.view.removeFromSuperview()
    }
    x.rm.contentTintColor = Theme.danger
    x.view.orientation = .horizontal; x.view.spacing = 6; x.view.alignment = .centerY; x.view.distribution = .fill
    for v in [x.kindPop!, x.featPop!, x.name!, x.wayPop!, x.who!, x.note!, x.rm!] as [NSView] { x.view.addArrangedSubview(v) }
    paintRule(x)
    ruleRows.append(x)
    rulesStack.addArrangedSubview(x.view)
    x.view.widthAnchor.constraint(equalTo: rulesStack.widthAnchor).isActive = true
  }
  /// the thing's second cell: a name for a variable or a folder, the list of the deck's features for a feature
  private func paintRule(_ x: SettingsRuleRow) {
    let feat = x.kind == "feature"
    x.featPop.isHidden = !feat; x.name.isHidden = feat
    x.name.placeholderString = x.kind == "folder" ? "a folder" : "NAME or *_PATTERN"
  }

  /// accountRules / accountLabels for the payload (settings.hpp rulesToSave); a feature row sends its feature's id as the name
  func rulesPayload() -> JSONObject {
    var rules: [Any] = []
    for r in ruleRows {
      let name = r.kind == "feature" ? r.feature : r.name.stringValue
      rules.append(["kind": r.kind, "name": name, "way": r.way, "who": r.who.stringValue, "note": r.note.stringValue] as [String: Any])
    }
    var labels: JSONObject = [:]
    for l in labelRows { labels[l.key] = l.field.stringValue }
    return ["accountRules": rules, "accountLabels": labels]
  }

  func rulesZones() -> [TestZone] {
    func shown(_ v: NSView) -> Bool { v.window != nil && !v.isHiddenOrHasHiddenAncestor }
    var out: [TestZone] = []
    for (i, l) in labelRows.enumerated() {
      if shown(l.field) { out.append(TestZone("edit", "acct:\(i):labels", label: l.field.stringValue, arg: l.key, frame: l.field.testFrame(l.field.bounds))) }
      if let b = l.whyBtn, shown(b) { out.append(TestZone("set-btn", "acct-why:\(i)", label: "why", arg: l.key, frame: b.testFrame(b.bounds), activate: { [weak b] in b?.performClick(nil) })) }
    }
    for (i, r) in ruleRows.enumerated() {
      let n = String(i)
      for (id, p) in [("rule-kind:" + n, r.kindPop), ("rule-feat:" + n, r.featPop), ("rule-way:" + n, r.wayPop)] {
        if let p = p, shown(p) { out.append(TestZone("set-select", id, label: p.titleOfSelectedItem ?? "", frame: p.testFrame(p.bounds), activate: { [weak p] in SettingsExtras.next(p) })) }
      }
      for (id, f) in [("rule:" + n + ":name", r.name), ("rule:" + n + ":who", r.who), ("rule:" + n + ":note", r.note)] {
        if let f = f, shown(f) { out.append(TestZone("edit", id, label: f.stringValue, frame: f.testFrame(f.bounds))) }
      }
      if let b = r.rm, shown(b) { out.append(TestZone("set-btn", "rule-rm:" + n, label: b.title, frame: b.testFrame(b.bounds), activate: { [weak b] in b?.performClick(nil) })) }
    }
    return out
  }
  func rulesDump() -> [String] {
    var out: [String] = []
    for (i, r) in ruleRows.enumerated() {
      out.append("m09 rule \(i) kind=\(r.kind) way=\(r.way) name='\(r.kind == "feature" ? r.feature : r.name.stringValue)' who='\(r.who.stringValue)' note='\(r.note.stringValue)'")
    }
    for l in labelRows { out.append("m09 labels \(l.key)='\(l.field.stringValue)' name='\(l.name)'") }
    return out
  }
}
