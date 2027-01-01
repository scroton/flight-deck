// windows/src/settings.hpp — the Settings panel (renderer/index.html #settings, js/50-settings.js, css .panel …).
//
// Included by sidebar.cpp only, after overlays.hpp. The model (ui::Settings) holds what the panel's controls
// hold in the Electron page, under the SAME element ids (set-font, set-effort, …), so this file reads against
// index.html line by line: settingsFill() is openSettings(), settingsPayload() the object Save sends, and
// drawSettings() the panel. Controls the page leaves to the browser are drawn the way Chromium draws them on a
// page with no colour scheme: a <select> is a white box with a chevron (its list opens as a menu), a checkbox a
// 13px square, blue when ticked.

namespace {
typedef std::vector<std::pair<std::string, std::wstring>> Opts;
const Opts& optsOf(const Settings& m, const std::string& key) {
  static const std::map<std::string, Opts> table = {
    { "set-effort", { { "tag", L"tag" }, { "color", L"color (left border; whole border when selected)" }, { "none", L"nothing" } } },
    { "set-side", { { "left", L"left" }, { "right", L"right" } } },
    { "set-pinside", { { "edge", L"window edge" }, { "centre", L"terminal side" } } },
    { "set-newpane", { { "one", L"one free cell, the first" }, { "fill", L"every free cell it can, as one pane" }, { "none", L"no pane: a tile in the sidebar" } } },
    { "set-driver", { { "auto", L"the phone while it is attached" }, { "phone", L"the phone (I am on it)" }, { "desk", L"this desk (the phone views)" } } },
    { "set-ask-picker", { { "alongside", L"shown, with a page beside it" }, { "pane", L"not shown: its questions go on a page" } } },
    { "set-lbl-mode", { { "reset", L"reset time and reset day" }, { "countdown", L"time until reset (hours; days for the week, hours under 24 h; one line when both reset together)" } } },
    { "set-resume", { { "ask", L"ask me each time" }, { "full", L"always resume the full session" }, { "never", L"full session, and tell Claude not to ask again for that session" }, { "summary", L"always resume from summary" } } },
    { "set-phone-bind", { { "tailscale", L"the Tailscale interface only" }, { "all", L"every interface (the house LAN too)" }, { "localhost", L"localhost only (behind Tailscale Serve)" } } },
  };
  // a deck that speaks the claim's words (branch native-remote-server's index.html #set-driver): the four, by name
  static const Opts driverClaim = { { "auto", L"auto: whoever is looking (a phone, else a remote desk, else the office deck)" }, { "office", L"the office deck (the deck's own windows)" },
    { "phone", L"the phone" }, { "remote", L"the remote desk (for the sessions it shows)" } };
  if (key == "set-driver" && m.newDriver) return driverClaim;
  // Tiles > each effort level's row (core/deck/rules.hpp effortLook): how that level is shown
  static const Opts effShow = { { "", L"as above" }, { "tag", L"tag" }, { "color", L"colour" }, { "both", L"tag and colour" }, { "none", L"nothing" } };
  if (key.rfind("eff-show:", 0) == 0) return effShow;
  static Opts fonts;
  if (key == "set-fontsel") { fonts.clear(); for (auto& n : m.fontNames) fonts.push_back({ n == "Cascadia Mono (default)" ? std::string() : n, W(n) }); return fonts; }
  static const Opts none;
  auto it = table.find(key); return it == table.end() ? none : it->second;
}
std::wstring optLabel(const Settings& m, const std::string& key) {
  auto v = m.selects.find(key); const std::string val = v == m.selects.end() ? "" : v->second;
  const Opts& o = optsOf(m, key);
  for (auto& p : o) if (p.first == val) return p.second;
  return o.empty() ? L"" : o[0].second;
}
bool boolOr(const json& o, const char* k, bool d) { const json& v = O(o, k); return v.is_boolean() ? v.get<bool>() : d; }
// What each account sees (50-settings.js whyBox says the same words): the lines of one account's "why" view, from the
// deck's accountWhy entry { hidden: [{ kind, name, rule, words, note, matches? }], shared } -> (text, dim)
std::vector<std::pair<std::wstring, bool>> whyLines(const json& w, const json& own) {
  std::vector<std::pair<std::wstring, bool>> out;
  const json& hidden = O(w, "hidden");
  if (!hidden.is_array() || hidden.empty()) out.push_back({ L"Nothing is hidden from it.", false });
  else for (const json& h : hidden) {
    std::string what = S(h, "name");
    if (S(h, "kind") == "variable" && O(h, "matches").is_array()) {
      const json& mt = O(h, "matches");
      if (mt.empty()) what += " (not set on this PC now)";
      else if (!(mt.size() == 1 && mt[0] == json(S(h, "name")))) { std::string l; for (const json& x : mt) if (x.is_string()) { if (!l.empty()) l += ", "; l += x.get<std::string>(); } what += " (here: " + l + ")"; }
    }
    std::string words = S(h, "words"); { const size_t c = words.find(": "); if (c != std::string::npos) words = words.substr(c + 2); }
    const std::string rule = O(h, "rule").is_number_integer() ? std::to_string(O(h, "rule").get<int>()) : std::string("?");
    out.push_back({ W("Hidden: " + S(h, "kind") + " " + what + " \xE2\x80\x94 rule " + rule + ", " + words + (S(h, "note").empty() ? std::string() : " \xE2\x80\x94 " + S(h, "note"))), false });
  }
  if (own.is_array() && !own.empty()) { std::string l; for (const json& x : own) if (x.is_string()) { if (!l.empty()) l += ", "; l += x.get<std::string>(); } out.push_back({ W("The deck's own (never passed to any session): " + l), true }); }
  if (O(w, "shared").is_number_integer()) { const int n = O(w, "shared").get<int>(); out.push_back({ W("Everything else is shared: " + std::to_string(n) + (n == 1 ? " variable" : " variables") + " of this deck's environment reach it."), true }); }
  return out;
}
// a selector as the table shows it: "provider:gemini" -> "provider gemini", "account:claude:vv" -> "account claude:vv"
std::string ruleWhoText(const json& who) {
  std::string out;
  if (who.is_array()) for (const json& w : who) if (w.is_string()) {
    std::string t = w.get<std::string>(); const size_t c = t.find(':'); if (c != std::string::npos) t[c] = ' ';
    if (!out.empty()) out += ", "; out += t;
  }
  return out;
}
std::wstring featureName(const Settings& m, const std::string& id) {
  if (m.ruleFeatures.is_array()) for (const json& f : m.ruleFeatures) if (S(f, "id") == id) return W(S(f, "name"));
  return W(id);
}
// 50-settings.js TILE_BUTTONS: Settings -> Tiles -> Tile buttons, a row per button - the deck's name for it, what it shows
// (the words, or the icon). Which are on by default and the label's rules are the core's (core/deck/rules.cpp
// defaultTileButtons / cleanTileButtons, lib/tilebuttons.js); the strip reads the setting in sidebar.cpp actionButtons.
struct TileButtonRow { const char* id; const wchar_t* name; const wchar_t* shows; const char* icon; };
const TileButtonRow kTileButtonRows[] = {
  { "move", L"Move to another account", L"\x21AA vv (the account)", "" },
  { "refresh", L"Refresh (restart the process, resume)", L"refresh", "" },
  { "close", L"Close (Remove once it ended)", L"", "close" },
  { "sleep", L"Sleep", L"", "sleep" },
  { "special", L"Special prompt (next turn, at a time, recurring, on a trigger)", L"special", "" },
  { "wake", L"Wake (a sleeping session)", L"wake", "" },
  { "resume", L"Resume (a session that ended)", L"resume", "" },
  { "bringHere", L"Bring it here (a session open in another window)", L"bring it here", "" },
  { "restart", L"Restart (a terminal that ended)", L"restart", "" },
  { "reload", L"Reload (a cloud session's page)", L"reload", "" },
  { "browser", L"Open in the browser (a cloud session)", L"browser", "" },
  { "retry", L"Retry (a cloud session that did not start)", L"retry", "" },
};
const int kTileLabelMax = 24;   // index.html .tb-label maxlength (lib/tilebuttons.js LABEL_MAX)
std::string tbOn(const TileButtonRow& b) { return std::string("tb-on:") + b.id; }
std::string tbLabel(const TileButtonRow& b) { return std::string("tb-label:") + b.id; }
std::wstring numStr(const json& v, const wchar_t* d) { if (v.is_number_integer()) return std::to_wstring(v.get<long long>()); if (v.is_number()) { wchar_t b[32]; swprintf(b, 32, L"%g", v.get<double>()); return b; } if (v.is_string()) return W(v.get<std::string>()); return d; }
}  // namespace

const std::vector<std::pair<std::string, std::wstring>>& settingsOptions(const Settings& m, const std::string& key) { return optsOf(m, key); }

// 50-settings.js paintPhone: the link, and what the server is doing
static void fillPhone(Settings& m, const json& ph) {
  std::string url = S(ph, "url");
  if (url.empty() && !S(ph, "address").empty()) url = "http://" + S(ph, "address") + ":" + std::to_string((int)N(ph, "port")) + "/?t=" + S(ph, "token");
  m.edits["set-phone-url"].set(W(url)); m.edits["set-phone-url"].caret = m.edits["set-phone-url"].anchor = 0;
  const int clients = (int)N(ph, "clients"); const std::string port = std::to_string((int)N(ph, "port")), at = S(ph, "address") + ":" + port;
  const std::string n = std::to_string(clients) + " phone" + (clients == 1 ? "" : "s") + " connected";
  std::string st;
  if (truthy(ph, "error")) st = "Not serving: " + S(ph, "error");
  else if (!truthy(ph, "enabled")) st = truthy(ph, "tailscale") ? "Off. This machine is " + S(ph, "tailscale") + " on the tailnet." : "Off. Tailscale is not running, so there is no tailnet address to serve on.";
  else if (truthy(ph, "running") && S(ph, "bind") == "localhost" && truthy(ph, "serve")) st = "Behind Tailscale Serve: the link above is the HTTPS front door (" + S(ph, "serve") + "); the server itself listens on " + at + ". " + n + ". Open the link on the phone once; after that the app remembers it.";
  else if (truthy(ph, "running") && S(ph, "bind") == "localhost") st = "Serving on " + at + " \xC2\xB7 " + n + ". On no network of its own, and Tailscale Serve is not forwarding to this port, so the link above works only on this PC: run `tailscale serve --bg https / http://localhost:" + port + "` once, which gives the page HTTPS and lets Chrome install it as an app.";
  else if (truthy(ph, "running")) st = "Serving on " + at + " \xC2\xB7 " + n + ". Open the link on the phone once; after that it is installable from Chrome's menu (\"Install app\"), which needs HTTPS \xE2\x80\x94 see mobile.md.";
  else st = "Starting\xE2\x80\xA6";
  m.phoneState = W(st);
  // The native deck's own two fields (HOST-NOTES.md "Say so when the pages are not found"): `assets` 'ok' | 'missing'
  // and `assetRoot`, the folder that was tried ("" = none was found). An Electron deck sends neither: no line.
  m.phoneAssets.clear();
  if (S(ph, "assets") == "missing") {
    const std::string root = S(ph, "assetRoot");
    m.phoneAssets = W("The pages are not beside the exe (renderer\\phone\\index.html): "
      + (root.empty() ? std::string("no folder holding them was found") : "looked in " + root)
      + ". A phone or a remote desk that opens the link gets no page until the deck's renderer, lib and node_modules\\@xterm folders are next to " DECK_EDITION_EXE " (or --assets names them).");
  }
}

// openSettings(): every control takes the deck's value (and its default where the deck has none)
void settingsFill(Settings& m, const json& s) {
  m.accts.clear(); m.rules.clear(); m.checks.clear(); m.selects.clear(); m.edits.clear(); m.colors.clear(); m.status.clear(); m.scroll = 0;
  m.webs.clear(); m.progs.clear();
  // this computer's own two lists (a missing key = an empty list)
  if (m.own) {
    auto box = [](EditBox& e, const std::string& v, int maxLen) { e.set(W(v)); e.caret = e.anchor = 0; e.maxLen = maxLen; };
    if (O(s, "webTiles").is_array()) for (const json& r : O(s, "webTiles")) {
      std::unique_ptr<SettingsOwn> x(new SettingsOwn()); x->id = S(r, "id");
      box(x->name, S(r, "name"), (int)::deck::core::owntiles::MAX_NAME); box(x->url, S(r, "url"), (int)::deck::core::owntiles::MAX_URL);
      m.webs.push_back(std::move(x));
    }
    if (O(s, "programTiles").is_array()) for (const json& r : O(s, "programTiles")) {
      std::unique_ptr<SettingsOwn> x(new SettingsOwn()); x->id = S(r, "id"); x->remote = O(r, "remote") == json(true);
      box(x->name, S(r, "name"), (int)::deck::core::owntiles::MAX_NAME); box(x->command, S(r, "command"), (int)::deck::core::owntiles::MAX_COMMAND);
      box(x->cwd, S(r, "cwd"), (int)::deck::core::owntiles::MAX_COMMAND);
      std::string lines; if (O(r, "args").is_array()) for (const json& a : O(r, "args")) if (a.is_string()) { if (!lines.empty()) lines += "\n"; lines += a.get<std::string>(); }
      box(x->args, lines, 0); x->args.multiline = true;
      m.progs.push_back(std::move(x));
    }
  }
  m.skills = json(); m.skillsSaid.clear(); m.skillsBusy = false;   // (asked for apart: app.cpp openSettings)
  m.trigView = json(); m.trigSaid.clear(); m.trigAt.clear(); m.trigNew.set(L""); m.trigNew.maxLen = 64;   // (likewise: askTriggers)
  const json& aliases = O(s, "aliases");
  // ONE table for every provider's accounts (the deck's allAccountRows: core/deck/providers.hpp accountRows; the user
  // 2026-12-07). A deck of an earlier build sends only its Claude rows (accountRows, below).
  m.providersSent = O(s, "providers").is_array();
  m.claudeFound = O(s, "claudeFound") != json(false);
  m.programs = O(s, "programs"); m.programsSent = m.programs.is_object();
  for (const char* k : { "claude", "agy", "codex", "grok" }) m.edits[std::string("set-prog-") + k].set(W(S(O(m.programs, k), "typed")));
  if (O(s, "allAccountRows").is_array()) for (auto& r : O(s, "allAccountRows")) {
    std::unique_ptr<SettingsAcct> a(new SettingsAcct());
    a->provider = S(r, "provider").empty() ? std::string("claude") : S(r, "provider");
    a->id = S(r, "id"); a->email = S(r, "who"); a->signedIn = S(r, "signed"); a->key = a->email.empty() ? a->id : a->email; a->fixed = truthy(r, "fixed");
    a->kw.set(W(S(r, "command"))); a->dir.set(W(S(r, "dir"))); a->label.set(W(S(r, "label")));
    m.accts.push_back(std::move(a));
  }
  else if (O(s, "accountRows").is_array()) for (auto& r : O(s, "accountRows")) {
    std::unique_ptr<SettingsAcct> a(new SettingsAcct());
    std::string kw; if (O(r, "keywords").is_array()) for (auto& k : O(r, "keywords")) if (k.is_string()) { if (!kw.empty()) kw += ", "; kw += k.get<std::string>(); }
    a->id = S(r, "id"); a->email = S(r, "email"); a->key = a->email.empty() ? a->id : a->email;
    a->kw.set(W(kw)); a->dir.set(W(S(r, "dir"))); a->label.set(W(S(aliases, a->key.c_str())));
    m.accts.push_back(std::move(a));
  }
  // What each account sees (50-settings.js paintRules; the deck's accountRules / accountLabels / ruleFeatures /
  // accountWhy / ruleOwn): the table as saved, each saved account's own labels. A deck of an earlier build sends none.
  m.rulesSent = O(s, "accountRules").is_array();
  m.ruleFeatures = O(s, "ruleFeatures"); m.accountWhy = O(s, "accountWhy"); m.ruleOwn = O(s, "ruleOwn");
  if (m.rulesSent) {
    for (auto& a : m.accts) {
      if (a->id.empty()) continue;
      const json& l = O(O(s, "accountLabels"), (a->provider + ":" + a->id).c_str());
      std::string t; if (l.is_array()) for (const json& x : l) if (x.is_string()) { if (!t.empty()) t += ", "; t += x.get<std::string>(); }
      a->labels.set(W(t));
    }
    const std::string firstFeature = m.ruleFeatures.is_array() && !m.ruleFeatures.empty() ? S(m.ruleFeatures[0], "id") : std::string("links");
    for (const json& r : O(s, "accountRules")) {
      std::unique_ptr<SettingsRule> x(new SettingsRule());
      x->kind = S(r, "kind") == "folder" ? "folder" : S(r, "kind") == "feature" ? "feature" : "variable";
      x->way = S(r, "way") == "keep" ? "keep" : "hide";
      x->feature = x->kind == "feature" ? S(r, "name") : firstFeature;
      if (x->kind != "feature") x->name.set(W(S(r, "name")));
      x->who.set(W(ruleWhoText(O(r, "who")))); x->note.set(W(S(r, "note")));
      m.rules.push_back(std::move(x));
    }
  }
  auto E = [&](const char* k, const std::wstring& v) { m.edits[k].set(v); };
  E("set-font", numStr(O(s, "fontSize"), L"14")); E("set-zoomfont", numStr(O(s, "zoomFontSize"), L"0"));
  // 20-terminals.js setupFontControls: the bundled fonts; a font that is not one of them sits in the free-text box
  m.fontNames = { "Cascadia Mono (default)", "Reddit Mono", "JetBrains Mono", "Fira Code", "Source Code Pro", "IBM Plex Mono", "Inconsolata", "Ubuntu Mono" };
  // … and the ones used before on this machine (fontHistory), after them
  for (auto& h : m.fontHistory) { bool have = false; for (auto& n : m.fontNames) if (lower(n) == lower(h)) have = true; if (!have && !h.empty()) m.fontNames.push_back(h); }
  std::string cur = S(s, "fontFamily"); { size_t a = cur.find_first_not_of(" \t"), b = cur.find_last_not_of(" \t"); cur = a == std::string::npos ? std::string() : cur.substr(a, b - a + 1); }
  bool inList = cur.empty();
  for (auto& n : m.fontNames) if (lower(n) == lower(cur)) inList = true;
  m.selects["set-fontsel"] = inList ? cur : ""; E("set-fontfamily", W(cur)); m.fontSource = inList ? "select" : "box";
  auto Sel = [&](const char* k, const std::string& v, const char* d) { m.selects[k] = v.empty() ? d : v; };
  Sel("set-effort", S(s, "effortStyle"), "tag");
  // each effort level's own look (rules.hpp effortLook): its row's three controls; blank / "as above" / on = the built-in look
  for (const char* lv : ::deck::core::kEffortLevels) {
    const json& e = O(O(s, "effortLook"), lv); const std::string k = lv;
    const std::string sh = S(e, "show"); m.selects["eff-show:" + k] = (sh == "tag" || sh == "color" || sh == "both" || sh == "none") ? sh : "";
    m.colors["eff:" + k] = S(e, "color"); m.checks["eff-motion:" + k] = boolOr(e, "motion", true);
  } Sel("set-side", S(s, "sidebarSide"), "left"); Sel("set-pinside", S(s, "pinSide"), "edge"); Sel("set-newpane", S(s, "newSessionPane"), "one"); Sel("set-driver", m.newDriver ? driverMode(S(s, "driver")) : S(s, "driver"), "auto");
  E("set-msg-normal", numStr(O(O(s, "msgLines"), "normal"), L"3")); E("set-msg-wide", numStr(O(O(s, "msgLines"), "wide"), L"10"));
  E("set-away", numStr(O(s, "awayMinutes"), L"30"));   // 50-settings.js: s.awayMinutes ?? 30 (core/deck/presence.cpp: what the sessions read as "away")
  // paintTileButtons(s.tileButtons): the deck's (cleaned) setting; a deck that sends none, or some, gets the core's
  // defaults for the rest (all on but sleep and special, every custom label blank: no placeholder either)
  { const json tb = ::deck::core::cleanTileButtons(O(s, "tileButtons"));
    for (const auto& b : kTileButtonRows) { const json& cur = O(tb, b.id); m.checks[tbOn(b)] = boolOr(cur, "on", true); EditBox& e = m.edits[tbLabel(b)]; e.set(W(S(cur, "label"))); e.maxLen = kTileLabelMax; } }
  E("set-grid-rows", numStr(O(O(s, "grid"), "rows"), L"2")); E("set-grid-cols", numStr(O(O(s, "grid"), "cols"), L"2"));
  m.checks["set-one-window"] = boolOr(s, "oneWindow", true); m.checks["set-step-esc"] = boolOr(s, "stepEscape", true); m.checks["set-shift-zoom"] = boolOr(s, "shiftTapZoom", false);
  const json& ak = O(s, "asks");
  m.checks["set-ask-pages"] = boolOr(ak, "usePages", true);
  E("set-ask-threshold", O(ak, "deckThreshold").is_number_integer() ? numStr(O(ak, "deckThreshold"), L"") : L"");
  m.checks["set-ask-background"] = boolOr(ak, "background", true);
  m.selects["set-ask-picker"] = S(ak, "picker") == "pane" ? "pane" : "alongside";
  m.checks["set-ask-tile"] = boolOr(ak, "showTile", true); m.checks["set-ask-marks"] = boolOr(ak, "showMarks", true); m.checks["set-ask-close"] = boolOr(ak, "closeOnDone", true);
  const json& hb = O(s, "hibernate");
  m.checks["set-hib-enabled"] = boolOr(hb, "enabled", true); E("set-hib-idle", numStr(O(hb, "idleMinutes"), L"30")); m.checks["set-hib-pinned"] = boolOr(hb, "keepPinned", true);
  const json& nf = O(s, "notify");
  m.checks["set-notify-waiting"] = boolOr(nf, "waiting", true); m.checks["set-notify-done"] = boolOr(nf, "done", true); m.checks["set-notify-asks"] = boolOr(nf, "asks", true);
  E("set-notify-min", numStr(O(nf, "minTurnSec"), L"20")); m.checks["set-notify-sound"] = boolOr(nf, "sound", true);
  Sel("set-lbl-mode", S(s, "barLabelMode"), "reset");
  m.checks["set-lbl-time"] = boolOr(O(s, "barLabels"), "time", true); m.checks["set-lbl-day"] = boolOr(O(s, "barLabels"), "day", true);
  static const struct { const char* k; const char* name; const char* from; const char* to; } bars[4] = {
    { "session", "Session (5 h)", "#22c55e", "#ef4444" }, { "week", "Week", "#22c55e", "#ef4444" }, { "fable", "Fable (if applicable)", "#22d3ee", "#d946ef" }, { "context", "Context", "#fbbf24", "#f97316" } };
  for (auto& b : bars) {
    const json& c = O(O(s, "bars"), b.k); const std::string k = b.k;
    m.checks["b-show:" + k] = boolOr(c, "show", true);
    m.edits["b-name:" + k].set(W(O(c, "name").is_string() ? S(c, "name") : std::string(b.name)));
    m.colors[k + ":from"] = S(c, "from").empty() ? b.from : S(c, "from"); m.colors[k + ":to"] = S(c, "to").empty() ? b.to : S(c, "to");
  }
  E("set-cwd", W(S(s, "cwd"))); m.checks["set-autotrust"] = boolOr(s, "autoTrust", true); Sel("set-resume", S(s, "resumeChoice"), "ask"); m.checks["set-anim"] = boolOr(s, "animations", true); m.checks["set-state-line"] = boolOr(s, "stateLine", false);
  m.checks["set-auditor-autosend"] = boolOr(s, "auditorAutoSend", !deck::edition::kPublic);   // auditors (core/deck/auditors.hpp auditorAutoSendOn): off = Send on the child's tile
  if (deck::edition::kPublic) m.checks["set-usage-live"] = boolOr(s, "usageLive", false);   // the public build's opt-in (core/deck/edition.hpp)
  if (deck::edition::kPublic) m.checks["set-cloud-live"] = boolOr(s, "cloudLive", false);   // ... and the cloud list's (the same sign-in)
  // 50-settings.js paintAgySettings: Gemini (agy) tiles, only while the deck found agy (getSettings agyFound)
  m.agyFound = truthy(s, "agyFound");
  if (m.agyFound) {
    const json& a = O(s, "agy");
    m.checks["set-agy-on"] = boolOr(a, "enabled", true); m.checks["set-agy-rc"] = boolOr(a, "remoteControl", false); m.checks["set-agy-full"] = boolOr(a, "fullScreen", true);
    E("set-agy-cwd", W(S(a, "cwd")));
    std::string strip; if (O(a, "stripEnv").is_array()) for (auto& n : O(a, "stripEnv")) if (n.is_string()) { if (!strip.empty()) strip += " "; strip += n.get<std::string>(); }
    E("set-agy-strip", W(strip));
    // an earlier build's deck sends no allAccountRows: its Gemini accounts become rows here, so the table is whole
    if (!O(s, "allAccountRows").is_array()) {
      auto row = [&](const std::string& id, const std::string& label, const std::string& exe, const std::string& home, bool fixed) {
        std::unique_ptr<SettingsAcct> x(new SettingsAcct()); x->provider = "gemini"; x->id = id; x->key = id; x->fixed = fixed;
        x->kw.set(W(exe)); x->dir.set(W(home)); x->label.set(W(label)); m.accts.push_back(std::move(x)); };
      row("default", S(a, "label").empty() ? std::string("gm") : S(a, "label"), "", "", true);
      if (O(a, "accounts").is_array()) for (auto& x : O(a, "accounts")) row(S(x, "id"), S(x, "label").empty() ? S(x, "id") : S(x, "label"), S(x, "exe"), S(x, "home"), false);
    }
  }
  // Codex tiles (OpenAI's Codex CLI; 2026-12-16), only while the deck found Codex (getSettings codexFound): whether it is
  // offered, its session folder, its profile (codex -p <name>) and the variables kept out of its sessions
  m.codexFound = truthy(s, "codexFound");
  m.codexRows = O(s, "codexAccounts").is_array(); m.grokRows = O(s, "grokAccounts").is_array();   // (2026-12-17: their accounts are rows)
  m.remoteSent = O(s, "accountRemote").is_object();   // each account's remote control (2026-12-17)
  for (auto& a : m.accts) if (!a->id.empty()) { const std::string v = S(O(s, "accountRemote"), (a->provider + ":" + a->id).c_str()); a->remote = v == "on" || v == "off" ? v : std::string(); }
  if (m.codexFound) {
    const json& c = O(s, "codex");
    m.checks["set-codex-on"] = boolOr(c, "enabled", true);
    E("set-codex-cwd", W(S(c, "cwd"))); E("set-codex-profile", W(S(c, "profile")));
    std::string strip; if (O(c, "stripEnv").is_array()) for (auto& n : O(c, "stripEnv")) if (n.is_string()) { if (!strip.empty()) strip += ", "; strip += n.get<std::string>(); }
    E("set-codex-strip", W(strip));
  }
  // Grok tiles (xAI's Grok Build CLI; 2026-12-17), only while the deck found Grok (getSettings grokFound): whether it is
  // offered, its session folder, its model (grok -m <name>) and the variables kept out of its sessions
  m.grokFound = truthy(s, "grokFound");
  if (m.grokFound) {
    const json& g = O(s, "grok");
    m.checks["set-grok-on"] = boolOr(g, "enabled", true);
    E("set-grok-cwd", W(S(g, "cwd"))); E("set-grok-model", W(S(g, "model")));
    std::string strip; if (O(g, "stripEnv").is_array()) for (auto& n : O(g, "stripEnv")) if (n.is_string()) { if (!strip.empty()) strip += ", "; strip += n.get<std::string>(); }
    E("set-grok-strip", W(strip));
  }
  // the new-line keys of each kind of AI (core/input/newline.hpp; settings.newlineKeys, a missing key = on)
  for (const char* k : { "claude", "agy", "codex", "grok" }) {
    const json& e = O(O(s, "newlineKeys"), k);
    m.checks[std::string("set-nl-shift:") + k] = O(e, "shiftEnter") != json(false);
    m.checks[std::string("set-nl-bs:") + k] = O(e, "backslashEnter") != json(false);
  }
  // Settings > Providers: the variables kept out of Claude sessions (settings.claude.stripEnv; none by default)
  { std::string strip; const json& cs = O(O(s, "claude"), "stripEnv"); if (cs.is_array()) for (auto& n : cs) if (n.is_string()) { if (!strip.empty()) strip += " "; strip += n.get<std::string>(); }
    E("set-claude-strip", W(strip)); }
  m.checks["set-board-everyone"] = boolOr(s, "boardEveryone", true);   // ... a session may post a short line for every session (deck-board post --everyone)
  m.checks["set-board-hint"] = boolOr(s, "boardHint", false);   // the board (core/deck/board.hpp): one line at an idle session's prompt when the board has lines it has not read
  E("set-compact-nudge", numStr(O(s, "compactNudgeK"), L"0"));   // deck_more.cpp compactNudgeTick: thousands of tokens, 0 = never
  E("set-claude-models", W(S(s, "claudeModels")));   // the person's own Claude model rows (core/deck/tilemodel.hpp parseUserModelRows), as typed
  m.checks["set-sessions-run"] = boolOr(s, "sessionsMayRunPages", true);   // a page whose button runs commands (core/deck/runpage.hpp): off = listed, Run off
  m.checks["set-sessions-send"] = boolOr(s, "sessionsMaySend", true);   // bin/deck-ctl send (0.9.14): off = only the person's Send sends a send page
  m.checks["set-sessions-manage"] = boolOr(s, "sessionsMayManage", false);   // bin/deck-ctl (0.9.2): on = a session may list, end, sleep, wake, rename and close tiles
  m.checks["set-sessions-connect"] = boolOr(s, "sessionsMayConnect", true);   // core/deck/links.hpp: off = only the deck's Connect with… opens a connection
  m.checks["set-resume-after-restart"] = boolOr(s, "resumeAfterRestart", true);   // pause.hpp: off = only "Pause until restart" resumes by itself   // auditors (core/deck/auditors.hpp): off = Send on the child's tile
  const json& ph = O(s, "phoneStatus");
  m.checks["set-phone-on"] = truthy(ph, "enabled"); E("set-phone-port", numStr(O(ph, "port"), L"8788")); Sel("set-phone-bind", S(ph, "bind"), "tailscale");
  std::wstring pages; if (O(s, "pages").is_array()) for (auto& p : O(s, "pages")) { if (!pages.empty()) pages += L"\n"; pages += W(S(p, "label") + " = " + S(p, "file")); }
  E("set-phone-pages", pages); m.edits["set-phone-pages"].multiline = true; m.edits["set-phone-pages"].caret = m.edits["set-phone-pages"].anchor = 0;
  m.edits["set-phone-url"].multiline = true; m.edits["set-phone-url"].readOnly = true;
  fillPhone(m, ph);
}
void settingsPhone(Settings& m, const json& phoneStatus) { fillPhone(m, phoneStatus); }

// The object Save sends (50-settings.js), less `aliases`, which the app adds once saveAccounts has answered.
// A remote's phone block is ignored by the deck (main.js: saveSettings from a socket never changes it).
json settingsPayload(const Settings& m) {
  auto C = [&](const char* k) { auto it = m.checks.find(k); return it != m.checks.end() && it->second; };
  auto V = [&](const std::string& k) { auto it = m.edits.find(k); return it == m.edits.end() ? std::string() : narrow(it->second.text); };
  auto L = [&](const char* k) { auto it = m.selects.find(k); return it == m.selects.end() ? std::string() : it->second; };
  json bars = json::object();
  for (const char* k : { "session", "week", "fable", "context" }) {
    const std::string kk = k; auto cf = m.colors.find(kk + ":from"), ct = m.colors.find(kk + ":to");
    bars[k] = { { "show", C(("b-show:" + kk).c_str()) }, { "name", V("b-name:" + kk) }, { "from", cf == m.colors.end() ? "" : cf->second }, { "to", ct == m.colors.end() ? "" : ct->second } };
  }
  std::string th = V("set-ask-threshold"); { size_t a = th.find_first_not_of(" \t"), b = th.find_last_not_of(" \t"); th = a == std::string::npos ? "" : th.substr(a, b - a + 1); }
  json pages = json::array();
  { std::istringstream is(V("set-phone-pages")); std::string l;
    while (std::getline(is, l)) { size_t a = l.find_first_not_of(" \t\r"), b = l.find_last_not_of(" \t\r"); if (a == std::string::npos) continue; l = l.substr(a, b - a + 1);
      size_t i = l.find('='); auto tr = [](std::string x) { size_t a2 = x.find_first_not_of(" \t"), b2 = x.find_last_not_of(" \t"); return a2 == std::string::npos ? std::string() : x.substr(a2, b2 - a2 + 1); };
      if (i != std::string::npos && i > 0) pages.push_back({ { "label", tr(l.substr(0, i)) }, { "file", tr(l.substr(i + 1)) } }); else pages.push_back({ { "label", "" }, { "file", l } }); } }
  json out = {
    { "aliasesExplicit", true }, { "fontSize", V("set-font") }, { "zoomFontSize", V("set-zoomfont") }, { "fontFamily", m.fontSource == "select" ? L("set-fontsel") : V("set-fontfamily") },
    { "cwd", V("set-cwd") }, { "autoTrust", C("set-autotrust") }, { "resumeChoice", L("set-resume") }, { "animations", C("set-anim") }, { "stateLine", C("set-state-line") }, { "auditorAutoSend", C("set-auditor-autosend") }, { "resumeAfterRestart", C("set-resume-after-restart") }, { "sessionsMayConnect", C("set-sessions-connect") }, { "sessionsMayManage", C("set-sessions-manage") }, { "sessionsMaySend", C("set-sessions-send") }, { "sessionsMayRunPages", C("set-sessions-run") }, { "claudeModels", V("set-claude-models") }, { "boardHint", C("set-board-hint") }, { "boardEveryone", C("set-board-everyone") }, { "compactNudgeK", V("set-compact-nudge") },
    { "effortStyle", L("set-effort") }, { "effortLook", [&] {
      json o = json::object();
      for (const char* lv : ::deck::core::kEffortLevels) { const std::string k = lv; auto c = m.colors.find("eff:" + k);
        o[k] = { { "show", L(("eff-show:" + k).c_str()) }, { "color", c == m.colors.end() ? std::string() : c->second }, { "motion", C(("eff-motion:" + k).c_str()) } }; }
      return o; }() }, { "sidebarSide", L("set-side") }, { "pinSide", L("set-pinside") }, { "newSessionPane", L("set-newpane") }, { "driver", L("set-driver") }, { "bars", bars },
    { "barLabels", { { "time", C("set-lbl-time") }, { "day", C("set-lbl-day") } } }, { "barLabelMode", L("set-lbl-mode") },
    { "grid", { { "rows", V("set-grid-rows") }, { "cols", V("set-grid-cols") } } }, { "oneWindow", C("set-one-window") }, { "stepEscape", C("set-step-esc") }, { "shiftTapZoom", C("set-shift-zoom") },
    { "asks", { { "deckThreshold", th.empty() ? json() : json(th) }, { "picker", L("set-ask-picker") }, { "usePages", C("set-ask-pages") }, { "background", C("set-ask-background") },
                { "showTile", C("set-ask-tile") }, { "showMarks", C("set-ask-marks") }, { "closeOnDone", C("set-ask-close") } } },
    { "hibernate", { { "enabled", C("set-hib-enabled") }, { "idleMinutes", V("set-hib-idle") }, { "keepPinned", C("set-hib-pinned") } } },
    { "notify", { { "waiting", C("set-notify-waiting") }, { "done", C("set-notify-done") }, { "asks", C("set-notify-asks") }, { "minTurnSec", V("set-notify-min") }, { "sound", C("set-notify-sound") } } },
    { "msgLines", { { "normal", V("set-msg-normal") }, { "wide", V("set-msg-wide") } } },
    { "awayMinutes", V("set-away") },   // (as typed; the deck keeps 0..1440 and ignores a blank box)
    { "phone", { { "enabled", C("set-phone-on") }, { "port", V("set-phone-port") }, { "bind", L("set-phone-bind") } } },
    { "pages", pages },
  };
  if (deck::edition::kPublic) { out["usageLive"] = C("set-usage-live"); out["cloudLive"] = C("set-cloud-live"); }
  // tileButtonsFromForm(): { <id>: { on, label } } for every row (the deck cleans the labels: control characters out, trimmed, 24)
  { json tb = json::object(); for (const auto& b : kTileButtonRows) tb[b.id] = { { "on", C(tbOn(b).c_str()) }, { "label", V(tbLabel(b)) } }; out["tileButtons"] = tb; }
  // agySettingsToSave: Gemini's block of Settings > Providers, only while it is shown (the deck's settingsOf cleans the
  // values: the variables split on spaces and commas). Its accounts are rows of the Accounts table: core/deck/
  // providers.hpp splitRows gives them (a new row's id is its label's letters and digits), every one a row like the
  // others (`listed`: the list is whole). The Claude rows go out by saveAccounts (app.cpp saveSettingsNow).
  // A deck of an EARLIER build still has a built-in Gemini account (its row is `fixed`): that deck gets what it knows,
  // the built-in row's label and the other rows as accounts.
  json rows = json::array(); bool legacy = false;
  for (auto& a : m.accts) { if (a->fixed) legacy = true; rows.push_back({ { "provider", a->provider }, { "id", a->id.empty() ? json() : json(a->id) }, { "command", narrow(a->kw.text) }, { "dir", narrow(a->dir.text) }, { "label", narrow(a->label.text) } }); }
  const json split = deck::core::providers::splitRows(rows, m.agyFound, m.codexFound && m.codexRows, m.grokFound && m.grokRows);
  if (m.agyFound) {
    out["agy"] = { { "enabled", C("set-agy-on") }, { "remoteControl", C("set-agy-rc") }, { "fullScreen", C("set-agy-full") }, { "cwd", V("set-agy-cwd") } };
    if (!m.rulesSent) out["agy"]["stripEnv"] = V("set-agy-strip");   // (a deck with the rules table: its rows say it)
    if (legacy) {
      json others = json::array(); std::string label;
      for (auto& a : m.accts) { if (a->provider != "gemini") continue; if (a->fixed) { const std::string l = narrow(a->label.text); const size_t x = l.find_first_not_of(" \t"), y = l.find_last_not_of(" \t"); label = x == std::string::npos ? std::string() : l.substr(x, y - x + 1); continue; }
        others.push_back({ { "provider", "gemini" }, { "id", a->id.empty() ? json() : json(a->id) }, { "command", narrow(a->kw.text) }, { "dir", narrow(a->dir.text) }, { "label", narrow(a->label.text) } }); }
      json list = json::array();
      for (const json& g : deck::core::providers::splitRows(others, true)["gemini"]["accounts"]) if (!(g["exe"] == "" && g["home"] == "")) list.push_back(g);
      out["agy"]["accounts"] = list; if (!label.empty()) out["agy"]["label"] = label;
    } else if (split["gemini"].is_object()) { out["agy"]["accounts"] = split["gemini"]["accounts"]; out["agy"]["listed"] = true; }
  }
  // Codex's block of Settings > Providers, only while it is shown (the deck cleans the values: the variables split on
  // blanks and commas). Its list is always sent as typed; its accounts (2026-12-17) are rows of the table (below).
  if (m.codexFound) out["codex"] = { { "enabled", C("set-codex-on") }, { "cwd", V("set-codex-cwd") }, { "profile", V("set-codex-profile") }, { "stripEnv", V("set-codex-strip") } };
  // ...and Grok's, likewise (no accounts table, no rows in the rules table)
  // the new-line keys of each kind whose block is shown (a program found here); the deck keeps another kind's as it was
  { json nk = json::object();
    const std::pair<const char*, bool> kinds[] = { { "claude", m.claudeFound }, { "agy", m.agyFound }, { "codex", m.codexFound }, { "grok", m.grokFound } };
    for (const auto& k : kinds) {
      if (!k.second) continue;
      json e = { { "shiftEnter", C((std::string("set-nl-shift:") + k.first).c_str()) } };
      if (::deck::input::backslashBoxShown(k.first)) e["backslashEnter"] = C((std::string("set-nl-bs:") + k.first).c_str());
      nk[k.first] = e;
    }
    if (!nk.empty()) out["newlineKeys"] = nk; }
  if (m.grokFound) out["grok"] = { { "enabled", C("set-grok-on") }, { "cwd", V("set-grok-cwd") }, { "model", V("set-grok-model") }, { "stripEnv", V("set-grok-strip") } };
  // each account's remote control (2026-12-17; settings.accountRemote): the saved rows' values, "" left out
  if (m.remoteSent) { json rc = json::object(); for (auto& a : m.accts) if (!a->id.empty() && !a->remote.empty()) rc[a->provider + ":" + a->id] = a->remote; out["accountRemote"] = rc; }
  // Codex's and Grok's accounts (2026-12-17): rows of the table, to a deck that keeps them as rows (it sent the lists)
  if (m.codexFound && m.codexRows && split["codex"].is_array()) out["codexAccounts"] = split["codex"];
  if (m.grokFound && m.grokRows && split["grok"].is_array()) out["grokAccounts"] = split["grok"];
  // the programs' paths as typed (Settings > Providers; the deck trims them, "" = its own search)
  if (m.programsSent) out["programs"] = { { "claude", V("set-prog-claude") }, { "agy", V("set-prog-agy") }, { "codex", V("set-prog-codex") }, { "grok", V("set-prog-grok") } };
  // the rows' places, for the squares and the table (the deck keeps them as settings.accountOrder)
  out["accountOrder"] = split["order"];
  // claudeSettingsToSave: Claude's strip list, when the deck showed Settings > Providers
  if (m.providersSent && !m.rulesSent) out["claude"] = { { "stripEnv", V("set-claude-strip") } };
  // rulesToSave: the table as typed (the deck cleans it and drops a row with no name or nobody named), the labels by account
  if (m.rulesSent) {
    json rules = json::array();
    for (auto& r : m.rules) rules.push_back({ { "kind", r->kind }, { "name", r->kind == "feature" ? r->feature : narrow(r->name.text) }, { "way", r->way }, { "who", narrow(r->who.text) }, { "note", narrow(r->note.text) } });
    json labels = json::object();
    for (auto& a : m.accts) if (!a->id.empty()) labels[a->provider + ":" + a->id] = narrow(a->labels.text);
    out["accountRules"] = rules; out["accountLabels"] = labels;
  }
  // this computer's two lists, whole (an empty one empties it); only a local window has them
  if (m.own) {
    auto blank = [](const std::wstring& t) { return t.find_first_not_of(L" \t\r\n") == std::wstring::npos; };
    json webs = json::array();
    for (auto& r : m.webs) {
      if (r->removed || (r->id.empty() && blank(r->name.text) && blank(r->url.text))) continue;   // (a new row left blank is no row)
      webs.push_back({ { "id", r->id }, { "name", narrow(r->name.text) }, { "url", narrow(r->url.text) } });
    }
    json progs = json::array();
    for (auto& r : m.progs) {
      if (r->id.empty() && blank(r->name.text) && blank(r->command.text) && blank(r->args.text) && blank(r->cwd.text)) continue;
      json args = json::array();                          // one argument a line; an empty line is none
      std::istringstream is(narrow(r->args.text)); std::string l;
      while (std::getline(is, l)) { while (!l.empty() && l.back() == '\r') l.pop_back(); if (!l.empty()) args.push_back(l); }
      progs.push_back({ { "id", r->id }, { "name", narrow(r->name.text) }, { "command", narrow(r->command.text) }, { "args", args }, { "cwd", narrow(r->cwd.text) }, { "remote", r->remote } });
    }
    out["webTiles"] = webs; out["programTiles"] = progs;
  }
  return out;
}

// css .panel: over the sidebar, from just above the tool row up; #141414 with a 1px #2a2a2a line on top. The
// head (Settings · status · Cancel · Save) stays; the body scrolls with no bar.
void drawSettings(Gfx& g, const json& meta, const State& st, Settings& m, const RectF& area) {
  Sidebar scratch; SidebarPainter p(g, scratch, meta, st, area);
  m.zones.clear(); m.tips.clear(); m.boxes.clear();
  const float X = area.x, Wd = area.w; float bx = X + 14, bw = Wd - 28;   // (the rows' box: narrower beside the list of groups)
  const float bottom = area.b() - 34, maxH = area.h - 34, headH = 1 + 8 + 24 + 6;
  const Font ff = p.F(12.5f), hf = p.F(11.5f);
  const Rgba hintC = Rgba::hex(0x8c8c8c);
  const float lhF = p.LN(12.5f), inH = lhF + 6 + 2;
  const bool askOn = m.checks["set-ask-pages"];
  const RectF none;
  // ---- the groups, shown one of three ways (Settings::layout). A group that is not on the page - a folded one, another
  // tab's - still runs its rows, MUTED: nothing is drawn, no zone, tip or box is kept, and y goes back to where the
  // group began. So a row needs no rule of its own, and the measuring pass still learns which group holds each control.
  const bool fold = m.layout != "tabs" && m.layout != "list";
  float sideW = 0;
  for (const SettingsGroup& sg : settingsGroups()) sideW = std::max(sideW, p.tw(W(sg.name), ff));
  sideW = std::ceil(sideW) + 14 + 36;
  // (a panel too narrow or too low for the column of names shows them as tabs)
  const bool side = m.layout == "list" && Wd >= 480 && maxH - headH >= settingsGroups().size() * 26.f + 16;
  const bool tabs = !fold && !side;
  if (side) { bx = X + sideW + 14; bw = Wd - sideW - 28; }
  bool paint = false, muted = false, secFirst = true; float secY = 0;
  std::string cur, sel = m.group;                         // the group whose rows are running; tabs / list: the one on the page
  RectF view;                                            // the body's visible box (set before the painting pass)
  float y = 0; bool draw = false; bool first = true;
  auto vis = [&](const RectF& r) { return draw && r.b() > view.y && r.y < view.b(); };
  // a drawn block, kept when it is whole in view (Settings::boxes)
  auto keepBox = [&](const char* kind, const std::string& id, const RectF& r) { if (draw && r.y >= view.y && r.b() <= view.b()) oz(m.boxes, kind, id, r); };
  auto zoneIn = [&](const char* kind, const std::string& id, const RectF& r, const std::wstring& tip = L"") {
    if (muted || !paint) return;
    const float y0 = std::max(r.y, view.y), y1 = std::min(r.b(), view.b());
    if (y1 > y0) oz(m.zones, kind, id, RectF(r.x, y0, r.w, y1 - y0), tip);
  };
  auto gap = [&] { if (!first) y += 6; first = false; };
  // index.html: a row's own title="" (the Asks settings explain themselves on hover). The row from y0 down to here.
  auto title = [&](const wchar_t* text, float y0) {
    if (!draw) return;
    const float a = std::max(y0, view.y), b = std::min(y, view.b());
    if (b > a) oz(m.tips, "tip", "", RectF(bx, a, bw, b - a), text);
  };
  // ---- the browser's own controls
  // where each control is in the panel's content (the measuring pass), for a test's `sscroll` (a field below the fold)
  // (and which group holds it, on the page or not; a group's boxes, lists and text boxes are counted for its heading)
  auto where = [&](const char* kind, const std::string& id, float ry) {
    if (paint) return;
    const std::string key = std::string(kind) + " " + id, k = kind;
    if (m.whereGroup.emplace(key, cur).second && (k == "set-check" || k == "set-select" || k == "edit")) m.groupCount[cur]++;
    if (!muted) m.where[key] = ry;
  };
  // 0.9.14: Find a setting. A heading, a label or a hint tells its words here as it is laid out, its top at y. The
  // measuring pass keeps them (Settings::findAll); the painting pass draws a bar beside the ones that hold the typed
  // words, the one gone to brighter. Both passes run the same rows, so the n-th words of one are the n-th of the other.
  size_t findN = 0; std::vector<char> findLit;
  auto findNote = [&](const std::wstring& text, bool bar = true) {
    const size_t i = findN++;
    if (!paint) {
      decltype(m.findAll)::value_type f; f.group = cur; f.text = text; f.y = muted ? -1 : y;
      for (wchar_t& ch : f.text) ch = (wchar_t)towlower(ch);
      m.findAll.push_back(std::move(f));
      return;
    }
    if (!bar || !draw || i >= findLit.size() || !findLit[i]) return;
    const RectF r(bx - 9, y + 2, 3, lhF - 1);
    if (vis(r)) p.fill(r, findLit[i] == 2 ? Rgba::hex(0x3b9bff) : Rgba::hex(0x2a4a70));
  };
  auto checkbox = [&](const std::string& key, float cx, float cy, bool disabled = false) {
    const RectF r = p.snap(RectF(cx, cy, 13, 13));
    where("set-check", key, cy);
    if (!vis(r)) return;
    const bool on = m.checks[key];
    if (on) { g.fillRound(r, 2, Rgba::hex(0x0075ff)); SidebarPainter::Xf xf(p, r.x, r.y, 13.f / 24); p.strokeD("M5 12.5l4.5 4.5L19 7.5", 3, Rgba::hex(0xffffff)); }
    else { g.fillRound(r, 2, Rgba::hex(0xffffff)); g.strokeRound(r, 2, Rgba::hex(0x767676), 1); }
    if (!disabled) zoneIn("set-check", key, RectF(r.x - 3, r.y - 3, 19, 19));
    keepBox("check", key, r);
  };
  // a default <select>: white, 1px #767676, 13.33px text, a chevron; `dark` = the styled font select
  auto selW = [&](const std::string& key) { float w = 0; for (auto& o : optsOf(m, key)) w = std::max(w, p.tw(o.second, p.F(13.333f))); return std::ceil(w) + 4 + 14 + 2; };
  auto select = [&](const std::string& key, const RectF& r, bool dark = false, bool disabled = false) {
    where("set-select", key, r.y);
    if (!vis(r)) return;
    const std::wstring label = optLabel(m, key);
    if (dark) { p.fill(r, Rgba::hex(0x0f0f0f)); p.border(r, Rgba::hex(0x333333)); p.tIn(label, RectF(r.x + 9, r.y, r.w - 30, r.h), ff, kFg, Align::Left, true); }
    else { p.fill(r, Rgba::hex(0xffffff)); p.border(r, Rgba::hex(0x767676)); g.pushClip(RectF(r.x + 1, r.y + 1, r.w - 18, r.h - 2)); p.tIn(label, RectF(r.x + 5, r.y, 2000, r.h), p.F(13.333f), Rgba::hex(0x000000), Align::Left, false); g.popClip(); }
    { SidebarPainter::Xf xf(p, p.rnd(r.r() - 17), p.rnd(r.y + (r.h - 12) / 2), 12.f / 24); p.strokeD("M6 9l6 6 6-6", 2.6f, dark ? kFg : Rgba::hex(0x000000)); }
    if (!disabled) zoneIn("set-select", key, r, key == "set-fontsel" ? L"Bundled fonts and ones you have used before" : L"");
  };
  auto input = [&](const std::string& key, EditBox& e, const RectF& r, const wchar_t* ph = L"", bool dim = false) {
    where("edit", "set:" + key, r.y);
    if (!vis(r)) return;
    const bool foc = st.focusEdit == &e;
    if (dim) p.pushOpacity(RectF(r.x - 1, r.y - 1, r.w + 2, r.h + 2), 0.45f);
    if (foc) p.border(RectF(r.x - 1, r.y - 1, r.w + 2, r.h + 2), Rgba::hex(0x555555));
    p.fill(r, Rgba::hex(0x0f0f0f)); p.border(r, Rgba::hex(0x333333));
    e.placeholder = ph;
    e.draw(g, RectF(r.x + 7, r.y + 1, r.w - 14, r.h - 2), ff, kFg, Rgba::hex(0x757575), foc, st.blinkOn);
    if (dim) p.popOpacity();
    // index.html: the two "Preview lines" boxes carry a title each (title="normal", title="sidebar wider than 400px")
    zoneIn("edit", "set:" + key, r, key == "set-msg-normal" ? L"normal" : key == "set-msg-wide" ? L"sidebar wider than 400px"
      : key == "set-away" ? L"The sessions the deck hosts can read where you are (deck-state.json): the office PC, a remote desk, or the phone - wherever you typed last. After this long with no input anywhere it says 'away'." : L"");
  };
  auto smallBtn = [&](const char* id, const std::wstring& label, float rx, float cy, bool danger, bool alignRight, float bh = 19) {
    const float w = p.tw(label, p.F(11)) + (danger ? 10 : 14) + 2; const RectF r(alignRight ? rx - w : rx, cy, w, bh);
    where("set-btn", id, cy);
    if (vis(r)) { obtn(p, r, label, p.F(11), st.hoverPart == "set-btn" && st.hover == id, danger); zoneIn("set-btn", id, r); }
    return w;
  };
  // ---- the page's blocks
  // the group before this one ends: a muted one gives back the room its rows took
  auto endSec = [&] {
    if (muted) { y = secY; first = secFirst; }
    else if (fold && !cur.empty()) y += 8;               // an open group's foot
    muted = false; draw = paint; cur.clear();
  };
  // a group begins. fold: its heading is a bar across the panel - a triangle, the name, a few words on it, and on a
  // closed one how many controls it holds; a click opens or closes it. tabs / list: no heading, and only the chosen
  // group's rows are on the page.
  auto h3 = [&](const wchar_t* text) {
    endSec();
    cur = narrow(text);
    if (!paint) m.groups.push_back(cur);
    findNote(text, fold);                                // (tabs / list: the name is on its tab, not on the page)
    if (!fold) {
      if (sel.empty()) sel = cur;
      if (cur != sel) { muted = true; secY = y; secFirst = first; draw = false; }
      else { y += 8; first = true; }
      return;
    }
    const bool open = m.secOpen.count(cur) > 0;
    const float hh = 30; const RectF r(X, y, Wd, hh);
    where("set-sec", cur, y);
    if (vis(r)) {
      if (st.hoverPart == "set-sec" && st.hover == cur) p.fill(r, Rgba::hex(0x1c1c1c));
      p.fill(RectF(bx, r.b() - 1, bw, 1), Rgba::hex(0x2a2a2a));
      const float base = y + (hh - lhF) / 2 + p.baseIn(lhF, 12.5f);
      p.tb(open ? L"\x25BE" : L"\x25B8", bx, base, 14, ff, kDim, Align::Left, false);
      const Font nf = p.F(12.5f, 600); const float nw = std::ceil(p.tw(text, nf));
      p.tb(text, bx + 16, base, nw + 2, nf, kFg, Align::Left, false);
      float rx = bx + bw;
      if (!open) {
        const int n = m.groupCount[cur]; const std::wstring c = std::to_wstring(n) + (n == 1 ? L" setting" : L" settings");
        const float cw = std::ceil(p.tw(c, hf));
        p.tb(c, rx - cw, y + (hh - p.LN(11.5f)) / 2 + p.baseIn(p.LN(11.5f), 11.5f), cw + 2, hf, hintC, Align::Left, false);
        rx -= cw + 12;
      }
      const wchar_t* says = L""; for (const SettingsGroup& sg : settingsGroups()) if (cur == sg.name) says = sg.says;
      const float sx = bx + 16 + nw + 12;
      if (rx - sx > 40) p.tb(says, sx, y + (hh - p.LN(11.5f)) / 2 + p.baseIn(p.LN(11.5f), 11.5f), rx - sx, hf, hintC, Align::Left, true);
    }
    zoneIn("set-sec", cur, r, open ? L"Click to fold this group away" : L"Click to open this group");
    keepBox("sec", cur + (open ? ":open" : ":closed"), r);
    y += hh; first = false;
    if (!open) { muted = true; secY = y; secFirst = first; draw = false; }
  };
  auto subhead = [&](const wchar_t* text) {
    gap(); y += 10;
    findNote(text);
    if (vis(RectF(bx, y, bw, 15))) p.tb(text, bx, y + p.baseIn(p.LN(11), 11), bw, p.F(11, 600), kDim, Align::Left, false);
    y += p.LN(11) + 2;
  };
  auto hint = [&](const std::wstring& text, const Rgba& c = Rgba::hex(0x8c8c8c)) {
    gap();
    findNote(text);
    const float h = p.wrap(text, bx, y, bw, hf, c, p.LN(11.5f), 0, false, false);
    if (vis(RectF(bx, y, bw, h))) p.wrap(text, bx, y, bw, hf, c, p.LN(11.5f), 0, false, true);
    keepBox("hint", "", RectF(bx, y, bw, h));
    y += h;
  };
  // .field: the label on the left, the control(s) on the right; `rowH` is the control's height
  auto fieldLabel = [&](const std::wstring& label, float rowH, float maxW) {
    findNote(label);
    const float lw = p.tw(label, ff);
    if (lw <= maxW) { if (vis(RectF(bx, y, bw, rowH))) p.tb(label, bx, y + (rowH - lhF) / 2 + p.baseIn(lhF, 12.5f), lw + 2, ff, kFg, Align::Left, false); return rowH; }
    const float h = p.wrap(label, bx, y, std::max(30.f, maxW), ff, kFg, lhF, 0, false, vis(RectF(bx, y, bw, 60)));
    return std::max(rowH, h);
  };
  // The row is as tall as its label: a label that wraps (the auditor's, at any width) takes two lines or more, and the
  // hint under it starts below them (it was laid at a fixed 19px and the hint ran over the second line, 2026-11-24).
  auto checkField = [&](const wchar_t* label, const char* key, bool dep = false) {
    gap();
    const bool off = dep && !askOn;
    const float maxW = bw - 30, lw = p.tw(label, ff);
    const float h = lw <= maxW ? 19.f : std::max(19.f, p.wrap(label, bx, y, std::max(30.f, maxW), ff, kFg, lhF, 0, false, false));
    if (off && draw) p.pushOpacity(RectF(bx, y, bw, h), 0.45f);
    fieldLabel(label, 19, maxW);
    checkbox(key, bx + bw - 3 - 13, y + 3, off);
    if (!off && draw) zoneIn("set-check", key, RectF(bx, y, bw - 20, h));     // the label is the control's too
    if (off && draw) p.popOpacity();
    keepBox("label", key, RectF(bx, lw <= maxW ? y + (19 - lhF) / 2 : y, std::min(lw, maxW), lw <= maxW ? lhF : h));
    y += h;
  };
  auto selectField = [&](const wchar_t* label, const char* key, bool dep = false) {
    gap();
    const bool off = dep && !askOn;
    const float sw = selW(key), lw = p.tw(label, ff);
    float lblMax = bw - 8 - sw; float sx = bx + bw - sw;
    if (lw > lblMax) { lblMax = 0; for (size_t i = 0, j; i < wcslen(label); i = j + 1) { j = std::wstring(label).find(L' ', i); if (j == std::wstring::npos) j = wcslen(label); lblMax = std::max(lblMax, p.tw(std::wstring(label).substr(i, j - i), ff)); } lblMax = std::ceil(lblMax) + 1; sx = bx + lblMax + 8; }
    if (off && draw) p.pushOpacity(RectF(bx, y, bw, 34), 0.45f);
    const float h = fieldLabel(label, 19, lblMax);
    select(key, RectF(sx, y + (h - 19) / 2, std::min(sw, X + Wd - sx), 19), false, off);   // a list wider than the panel runs off its edge, as the page's does
    if (off && draw) p.popOpacity();
    y += h;
  };
  // label ... [number] hint [number] hint
  struct Num { const char* key; const wchar_t* after; const wchar_t* ph; };
  auto numField = [&](const wchar_t* label, std::vector<Num> nums, const wchar_t* between = nullptr, bool dep = false) {
    gap();
    const bool off = dep && !askOn;
    if (off && draw) p.pushOpacity(RectF(bx, y, bw, inH), 0.45f);
    fieldLabel(label, inH, bw);
    float rx = bx + bw;
    for (int i = (int)nums.size() - 1; i >= 0; i--) {
      if (nums[i].after && *nums[i].after) { const float w = p.tw(nums[i].after, hf); if (draw) p.tb(nums[i].after, rx - w, y + (inH - p.LN(11.5f)) / 2 + p.baseIn(p.LN(11.5f), 11.5f), w + 2, hf, hintC, Align::Left, false); rx -= w + 4; }
      input(nums[i].key, m.edits[nums[i].key], RectF(rx - 64, y, 64, inH), nums[i].ph ? nums[i].ph : L""); rx -= 64 + 4;
      if (i > 0 && between) { const float w = p.tw(between, hf); if (draw) p.tb(between, rx - w, y + (inH - p.LN(11.5f)) / 2 + p.baseIn(p.LN(11.5f), 11.5f), w + 2, hf, hintC, Align::Left, false); rx -= w + 4; }
    }
    if (off && draw) p.popOpacity();
    y += inH;
  };
  auto textField = [&](const wchar_t* label, const char* key, const wchar_t* ph = L"") {
    gap();
    const float lw = p.tw(label, ff);
    fieldLabel(label, inH, bw);
    input(key, m.edits[key], RectF(bx + lw + 8, y, bw - lw - 8, inH), ph);
    y += inH;
  };
  // .labels-field: the label, then ticks spread across the row
  auto checksField = [&](const wchar_t* label, std::vector<std::pair<const char*, const wchar_t*>> cs) {
    gap();
    const float lw = p.tw(label, ff); std::vector<float> ws; float sum = lw;
    for (auto& c : cs) { ws.push_back(8 + 20 + 4 + p.tw(c.second, p.F(12))); sum += ws.back(); }
    const float space = std::max(8.f, 8 + (bw - sum - 8 * cs.size()) / cs.size());
    const float lh = fieldLabel(label, 19, bw);
    float cx = bx + lw + space;
    for (size_t i = 0; i < cs.size(); i++) {
      checkbox(cs[i].first, cx + 8 + 4, y + 3);
      if (draw) p.tb(cs[i].second, cx + 8 + 20 + 4, y + 1 + p.baseIn(p.LN(12), 12), ws[i], p.F(12), kFg, Align::Left, false);
      if (draw) zoneIn("set-check", cs[i].first, RectF(cx + 8, y, ws[i] - 8, 19));
      cx += ws[i] + space;
    }
    y += std::max(19.f, lh);
  };
  // (a box of a row's own, not one of m.edits: textareaOf)
  auto textareaOf = [&](const std::string& key, EditBox& e, int rows, const wchar_t* ph) {
    gap();
    const Font mf = [&] { Font f; f.family = L"Consolas"; f.size = 12; return f; }();
    float th = rows * 12 * 1.4f;
    if (rows == 0) {                                      // the link: the box grows to its text (sizePhoneUrl)
      Com<IDWriteTextLayout> lay = g.layout(e.text.empty() ? std::wstring(L" ") : e.text, mf, bw - 14, 10000, true, false, 0);
      DWRITE_TEXT_METRICS tm{}; if (lay) { lay->SetWordWrapping((DWRITE_WORD_WRAPPING)2); lay->GetMetrics(&tm); }
      th = std::max(12 * 1.4f, std::ceil(tm.height));
    }
    const RectF r(bx, y, bw, th + 8 + 2);
    if (vis(r)) {
      const bool foc = st.focusEdit == &e, hot = st.hoverPart == "edit" && st.hover == "set:" + key;
      p.fill(r, Rgba::hex(0x0f0f0f)); p.border(r, rows == 0 && hot ? Rgba::hex(0x777777) : Rgba::hex(0x333333));
      if (foc) { p.border(RectF(r.x - 1, r.y - 1, r.w + 2, r.h + 2), Rgba::hex(0xffffff)); }
      e.placeholder = ph;
      e.draw(g, RectF(r.x + 7, r.y + 5, r.w - 14, r.h - 10), mf, kFg, Rgba::hex(0x757575), foc, st.blinkOn);
      zoneIn("edit", "set:" + key, r, rows == 0 ? L"Click to copy the link" : L"");
    }
    y += r.h;
  };
  auto textarea = [&](const char* key, int rows, const wchar_t* ph) { textareaOf(key, m.edits[key], rows, ph); };
  // a fold's summary (css .set-fold, as Tile buttons): answers whether it is open
  auto foldHead = [&](const char* key, const wchar_t* text) {
    gap();
    findNote(text);
    const bool open = m.folds[key];
    const std::wstring sum = std::wstring(open ? L"\x25BE " : L"\x25B8 ") + text;
    const float sh = lhF + 4;
    if (vis(RectF(bx, y, bw, sh))) p.tb(sum, bx, y + 2 + p.baseIn(lhF, 12.5f), bw, ff, kFg, Align::Left, false);
    where("set-fold", key, y);
    if (draw) zoneIn("set-fold", key, RectF(bx, y, bw, sh));
    keepBox("label", key, RectF(bx, y + 2, p.tw(sum, ff), lhF));
    y += sh;
    return open;
  };
  // a tick with its words after it, for a row's own box (not one of m.checks): its click is the app's (settingsClick, "own-")
  auto ownTick = [&](const std::string& id, bool on, const wchar_t* text, const wchar_t* tip) {
    findNote(text);
    const float tx = bx + 19, tw0 = std::max(30.f, bw - 19);
    const float h = std::max(19.f, p.wrap(text, tx, y, tw0, ff, kFg, lhF, 0, false, false));
    const RectF r = p.snap(RectF(bx + 1, y + 3, 13, 13));
    where("set-check", id, y);
    if (vis(r)) {
      if (on) { g.fillRound(r, 2, Rgba::hex(0x0075ff)); SidebarPainter::Xf xf(p, r.x, r.y, 13.f / 24); p.strokeD("M5 12.5l4.5 4.5L19 7.5", 3, Rgba::hex(0xffffff)); }
      else { g.fillRound(r, 2, Rgba::hex(0xffffff)); g.strokeRound(r, 2, Rgba::hex(0x767676), 1); }
      zoneIn("set-check", id, RectF(r.x - 3, r.y - 3, 19, 19), tip);
    }
    if (vis(RectF(tx, y, tw0, h))) p.wrap(text, tx, y + (19 - lhF) / 2, tw0, ff, kFg, lhF, 0, false, true);
    if (draw) zoneIn("set-check", id, RectF(tx, y, tw0, h), tip);
    keepBox("label", id, RectF(tx, y, tw0, h));
    y += h;
  };

  auto body = [&] {
    first = true;
    h3(L"Accounts");
    hint(L"One row per account of every provider. Claude: the keyword(s) you type to run it, its config folder, and the short label shown in the sidebar; saving writes the alias file that userswitch reads too. Gemini: one row per Google account's own agy install (its agy if it has its own, and its home folder; both blank = the agy the deck found, in your own home). Codex and Grok: one row per sign-in, each its own folder (Codex's CODEX_HOME, Grok's GROK_HOME; blank = ~/.codex or ~/.grok). Every account gets its own new-session square, in this table's order (the arrows move a row). Sign in from the row's button; a Claude account's email appears after.");
    { // #alias-rows: one grid for every row, so the columns line up. provider | command | folder | label | who | remove
      gap();
      float whoW = 60;
      for (auto& a : m.accts) {
        const bool gem = a->provider != "claude";   // (every provider but Claude signs in)
        // (a Gemini, Codex or Grok row that is signed in: who it is, then "open" - a session on it; 2026-12-22)
        whoW = std::max(whoW, a->email.empty() ? (a->id.empty() ? p.tw(gem ? L"save, then sign in" : L"save, then log in", p.F(11))
          : gem && !a->signedIn.empty() ? p.tw(W(a->signedIn), p.F(11)) + 6 + p.tw(L"open", p.F(11)) + 16 : p.tw(gem ? L"sign in" : L"log in", p.F(11)) + 16) : p.tw(W(a->email), p.F(11)));
      }
      whoW = std::ceil(whoW);
      const float pw = 62;
      const float rcW = m.remoteSent ? 64.f : 0.f;   // remote control: "rc auto" / "rc on" / "rc off" (2026-12-17)
      // A long email never pushes the row past the panel: the who column gives way first (its text is cut with an ellipsis),
      // so the two boxes keep their least widths and the row's last buttons stay inside. 2026-12-22, "clipping here":
      // with an account's 24-letter email in the column, the arrows at the end of every row were cut off.
      whoW = std::max(60.f, std::min(whoW, bw - (pw + 6 + 44 + 20 + 24 + 54 + (rcW > 0 ? rcW + 6 : 0)) - 80.f - 110.f));
      const float fr = std::max(0.f, bw - pw - 6 - 44 - whoW - 20 - 24 - 54 - (rcW > 0 ? rcW + 6 : 0)), c1 = std::max(80.f, fr * 1.1f / 2.6f), c2 = std::max(110.f, fr - c1);
      auto cellText = [&](const std::wstring& t, float cx, float w, Align al) { if (vis(RectF(cx, y, w, inH))) p.tb(t, cx, y + (inH - p.LN(11)) / 2 + p.baseIn(p.LN(11), 11), w, p.F(11), kDim, al, true); };
      for (size_t i = 0; i < m.accts.size(); i++) {
        SettingsAcct& a = *m.accts[i]; const std::string n = std::to_string(i);
        const bool gem = a.provider != "claude";   // (every provider but Claude signs in)
        const bool agent = a.provider == "codex" || a.provider == "grok";   // one program for every account: no command (2026-12-17)
        float cx = bx;
        // a saved row keeps its provider; a new row picks one (only when the deck has more than one to offer)
        if (a.id.empty() && acctProviders(m).size() > 1) smallBtn(("acct-prov:" + n).c_str(), std::wstring(providerName(a.provider)) + L" \x25BE", cx, y + (inH - 19) / 2, false, false);
        else cellText(providerName(a.provider), cx, pw, Align::Left);
        keepBox("acct-prov", n + ":" + a.provider + (a.fixed ? ":fixed" : ""), RectF(cx, y, pw, inH));
        cx += pw + 6;
        if (a.fixed) { cellText(L"the one the deck found", cx, c1, Align::Left); cx += c1 + 6; cellText(L"your home folder", cx, c2, Align::Left); cx += c2 + 6; }
        else if (agent) {
          cellText(L"the one found", cx, c1, Align::Left); cx += c1 + 6;   // (one program for every account)
          input("acct:" + n + ":dir", a.dir, RectF(cx, y, c2, inH), a.provider == "codex" ? L"its CODEX_HOME (blank = ~\\.codex)" : L"its GROK_HOME (blank = ~\\.grok)"); cx += c2 + 6;
        }
        else {
          input("acct:" + n + ":kw", a.kw, RectF(cx, y, c1, inH), gem ? L"its agy (blank = the one found)" : L"keyword(s)"); cx += c1 + 6;
          input("acct:" + n + ":dir", a.dir, RectF(cx, y, c2, inH), gem ? L"its home folder" : L"~\\.claude-name"); cx += c2 + 6;
        }
        input("acct:" + n + ":label", a.label, RectF(cx, y, 44, inH), L"label"); cx += 44 + 6;
        if (rcW > 0) {   // its remote control at every start (a saved row; Codex: a service for the whole computer, no choice)
          if (a.id.empty()) cellText(L"", cx, rcW, Align::Left);
          else if (remoteChoices(a.provider).empty()) cellText(L"rc: computer", cx, rcW, Align::Left);
          else smallBtn(("acct-rc:" + n).c_str(), a.remote == "on" ? L"rc on" : a.remote == "off" ? L"rc off" : L"rc auto", cx, y + (inH - 19) / 2, false, false);
          cx += rcW + 6;
        }
        // sign in: a new session on that account - the program's own sign-in runs in the tile
        if (!a.email.empty()) cellText(W(a.email), cx, whoW, Align::Right);
        else if (!a.id.empty()) {
          // a Gemini, Codex or Grok row: who is signed in (the email its sign-in file names, else "signed in"), and the
          // button - "sign in" while nobody is, "open" once somebody is (a session on that account either way). the user,
          // 2026-12-22: "I have signed in and none of them reflect that" - the button alone read as "you are not".
          const bool in = gem && !a.signedIn.empty();
          const float bwid = smallBtn(("acct-login:" + n).c_str(), in ? L"open" : gem ? L"sign in" : L"log in", cx + whoW, y + (inH - 19) / 2, false, true);
          if (in) { cellText(W(a.signedIn), cx, std::max(0.f, whoW - bwid - 6), Align::Right); keepBox("acct-signed", n + ":" + a.signedIn, RectF(cx, y, std::max(0.f, whoW - bwid - 6), inH)); }
        }
        else cellText(gem ? L"save, then sign in" : L"save, then log in", cx, whoW, Align::Right);
        cx += whoW + 6;
        // the row's place: the squares and this table follow the same order, yours (2026-12-08: nothing is first by rule)
        { float ux = cx; if (!a.fixed) ux += smallBtn(("acct-rm:" + n).c_str(), L"\x00D7", cx, y, true, false) + 4; else ux += 22;
          if (i > 0) smallBtn(("acct-up:" + n).c_str(), L"\x25B2", ux, y, false, false);
          ux += 25;
          if (i + 1 < m.accts.size()) smallBtn(("acct-down:" + n).c_str(), L"\x25BC", ux, y, false, false);
          keepBox("acct-end", n, RectF(ux, y, 21, inH)); }   // (where the row's last button ends: a test checks it is inside the panel)
        y += inH + (i + 1 < m.accts.size() ? 5 : 0);
      }
    }
    // a direct child of the scrolling column: with more settings than room it gives up its 19px for its text's 17
    gap(); y += 2; smallBtn("acct-add", L"+ add account", bx, y, false, false, 17); y += 17;
    // What each account sees (index.html #rules-section, 50-settings.js paintRules; core/deck/accountrules.hpp; the user
    // 2026-12-08: rules, not rank): each saved account with its labels and its "why" view, then the rules table -
    // thing | name | way | who | note | remove. Only from a deck that sent the table.
    if (m.rulesSent) {
      subhead(L"What each account sees");
      hint(L"Everything is shared unless a rule hides it. A rule hides a thing FROM the accounts it names, or keeps it TO them (every other account loses it); a hide always wins. Who: provider gemini, label test, account vv, or all; several with commas. Labels are your own words for an account; its provider is always one of them.");
      auto cellText = [&](const std::wstring& t, float cx, float w, const Rgba& c) { if (vis(RectF(cx, y, w, inH))) p.tb(t, cx, y + (inH - p.LN(11)) / 2 + p.baseIn(p.LN(11), 11), w, p.F(11), c, Align::Left, true); };
      auto acctName = [&](const SettingsAcct& a) { std::wstring l = a.label.text; if (l.empty()) l = W(a.id); return std::wstring(providerName(a.provider)) + L" " + l; };
      gap();
      float nameW = 60; for (auto& a : m.accts) if (!a->id.empty()) nameW = std::max(nameW, p.tw(acctName(*a), p.F(11)) + 6);
      nameW = std::min(std::ceil(nameW), bw * 0.4f);
      const float whyW = p.tw(L"why", p.F(11)) + 16;
      for (size_t i = 0; i < m.accts.size(); i++) {
        SettingsAcct& a = *m.accts[i]; if (a.id.empty()) continue;
        const std::string n = std::to_string(i);
        cellText(acctName(a), bx, nameW, kDim);
        input("acct:" + n + ":labels", a.labels, RectF(bx + nameW + 6, y, std::max(40.f, bw - nameW - 6 - whyW - 6), inH), L"labels: company, test");
        smallBtn(("acct-why:" + n).c_str(), L"why", bx + bw, y + (inH - 19) / 2, false, true);
        keepBox("acct-labels", a.provider + ":" + a.id, RectF(bx, y, bw, inH));
        y += inH + 5;
        if (a.why) {
          const float y0 = y;
          for (auto& ln : whyLines(O(m.accountWhy, (a.provider + ":" + a.id).c_str()), m.ruleOwn)) {
            const Rgba c = ln.second ? Rgba::hex(0x8c8c8c) : Rgba::hex(0xb4b4b4);
            const float h = p.wrap(ln.first, bx + 12, y, bw - 12, hf, c, p.LN(11.5f), 0, false, false);
            if (vis(RectF(bx + 12, y, bw - 12, h))) p.wrap(ln.first, bx + 12, y, bw - 12, hf, c, p.LN(11.5f), 0, false, true);
            y += h + 1;
          }
          if (vis(RectF(bx, y0, 2, y - y0))) p.fill(RectF(bx, y0, 2, y - y0 - 1), Rgba::hex(0x3a3a3a));
          keepBox("acct-why", a.provider + ":" + a.id, RectF(bx, y0, bw, y - y0));
          y += 5;
        }
      }
      // the table: one grid, so the columns line up
      const float kW = 74, wW = 92, rmW = 20;
      const float fr = std::max(0.f, bw - kW - wW - rmW - 5 * 6), nW = std::max(70.f, fr * 1.85f / 3.5f), whoW2 = std::max(70.f, fr * 1.1f / 3.5f), noteW = std::max(40.f, fr - nW - whoW2);
      if (!m.rules.empty()) {
        float cx = bx; const Rgba hc = Rgba::hex(0x8c8c8c);
        cellText(L"thing", cx, kW, hc); cx += kW + 6; cellText(L"name", cx, nW, hc); cx += nW + 6 + wW + 6; cellText(L"who", cx, whoW2, hc); cx += whoW2 + 6; cellText(L"note", cx, noteW, hc);
        y += inH;
      }
      for (size_t i = 0; i < m.rules.size(); i++) {
        SettingsRule& r = *m.rules[i]; const std::string n = std::to_string(i);
        float cx = bx; const float by = y + (inH - 19) / 2;
        smallBtn(("rule-kind:" + n).c_str(), W(r.kind) + L" \x25BE", cx, by, false, false); cx += kW + 6;
        if (r.kind == "feature") smallBtn(("rule-feat:" + n).c_str(), featureName(m, r.feature) + L" \x25BE", cx, by, false, false);
        else input("rule:" + n + ":name", r.name, RectF(cx, y, nW, inH), r.kind == "folder" ? L"a folder" : L"NAME or *_PATTERN");
        cx += nW + 6;
        smallBtn(("rule-way:" + n).c_str(), r.way == "keep" ? L"kept to \x25BE" : L"hidden from \x25BE", cx, by, false, false); cx += wW + 6;
        input("rule:" + n + ":who", r.who, RectF(cx, y, whoW2, inH), L"provider gemini"); cx += whoW2 + 6;
        input("rule:" + n + ":note", r.note, RectF(cx, y, noteW, inH), L"note"); cx += noteW + 6;
        smallBtn(("rule-rm:" + n).c_str(), L"\x00D7", cx, y, true, false);
        keepBox("rule-row", n + ":" + r.kind + ":" + r.way + ":" + (r.kind == "feature" ? r.feature : narrow(r.name.text)), RectF(bx, y, bw, inH));
        y += inH + 5;
      }
      y += 2; smallBtn("rule-add", L"+ add rule", bx, y, false, false, 17); y += 17;
      hint(L"variable: left out of what a session of that account starts with (a name, or a pattern with *; never a value). folder: not handed to it by the deck. feature: that account's sessions are left out of it. Never hidden, whatever a pattern says: the variables that tell a session its account and its home folder, and the ones the deck sets itself. \"why\" shows the rules as saved.");
    }
    // Settings > Providers (50-settings.js paintAgySettings): what each provider's sessions get. Claude: the variables
    // kept out of its sessions. Gemini (agy): the same, whether it is offered, its remote control, its session folder -
    // only while the deck found agy. A deck of an earlier build sends no `providers`: then only Gemini's block, if any.
    // The user's own prompts (2026-12-16): the deck reads one file per prompt from a folder of its state folder and says
    // where it is (meta `promptsDir`; a deck of an earlier build sends none: no line). Only the hint - the files are
    // edited outside the deck, and it looks at the folder again by itself.
    const std::string promptsDir = S(meta, "promptsDir");
    // release 41, "any AI": each of the four programs - where the deck found it, or where it looked - and a path of your
    // own (getSettings `programs`; a deck of an earlier build sends none: no such lines)
    auto program = [&](const char* kind, const wchar_t* name) {
      if (!m.programsSent) return;
      const json& pr = O(m.programs, kind);
      if (truthy(pr, "found")) hint(std::wstring(name) + L" found: " + W(S(pr, "path")));
      else {
        std::wstring where; for (const json& l : O(pr, "looked")) if (l.is_string()) { if (!where.empty()) where += L"; "; where += W(l.get<std::string>()); }
        hint(std::wstring(name) + L" not found on this computer. Looked in: " + (where.empty() ? std::wstring(L"nowhere") : where) + L".", Rgba::hex(0xb4b4b4));
      }
      if (truthy(pr, "typedMissing")) hint(L"The path below is not a program: the deck looked in its usual places instead.", Rgba::hex(0xd08a5a));
      textField(L"Program", (std::string("set-prog-") + kind).c_str(), L"blank = found by the deck (its install place, then the PATH)");
    };
    // the new-line keys of one kind of AI (2026-12-17; core/input/newline.hpp): Shift+Enter, and "\ then Enter" where
    // the deck makes it (Codex) or can stop it (Grok); where it can do neither, one sentence (Claude Code, agy)
    auto newlineBoxes = [&](const char* kind, const wchar_t* name) {
      checkField(L"Shift+Enter makes a new line (off: Shift+Enter sends the prompt, as Enter does)", (std::string("set-nl-shift:") + kind).c_str());
      const std::string k = kind;
      if (k == "codex") checkField(L"\\ then Enter makes a new line (Codex does not do this itself: the deck takes the \\ away and makes the new line)", "set-nl-bs:codex");
      else if (k == "grok") checkField(L"\\ then Enter makes a new line (Grok's own; off: the deck puts a blank between them, so Enter sends the prompt)", "set-nl-bs:grok");
      else hint(std::wstring(L"\\ then Enter makes a new line in ") + name + L" itself; the deck cannot turn that off.");
    };
    if (m.providersSent || m.agyFound || m.codexFound || m.grokFound || m.programsSent || !promptsDir.empty()) {
      h3(L"Providers");
      if (!promptsDir.empty()) hint(L"Your own prompts (Pause, Resume, Prepare for compaction, End session): one file per prompt in " + W(promptsDir) + L" (copy one from its defaults folder and edit it; delete it to go back). README.txt there lists them.");
      if (m.providersSent || m.programsSent) {
        subhead(L"Claude");
        program("claude", L"Claude Code");
        // Claude's own settings, only where Claude Code is on this computer (release 41: a person with only Codex never
        // sees "your Claude sessions" knobs)
        if (m.claudeFound) {
          // a deck with the rules table: what is kept out of a provider's sessions is rows of that table now
          if (!m.providersSent) {}
          else if (m.rulesSent) hint(L"What is kept out of Claude sessions is in Accounts, under \"What each account sees\": a rule \"hidden from provider claude\". None by default: Claude's own tools often need your variables.");
          else {
            textField(L"Kept out of Claude sessions (removed from their environment)", "set-claude-strip", L"none");
            hint(L"Variable names, separated by blanks. The deck starts every Claude session without them. None by default: Claude's own tools often need your variables.");
          }
          newlineBoxes("claude", L"Claude Code");
          textField(L"Folder for new Claude sessions", "set-cwd");
          checkField(L"Answer the home-folder trust prompt automatically", "set-autotrust");
          hint(L"Claude Code never remembers trust for a session rooted at your home folder, so it asks on every launch. With this on, the deck picks \"Yes, I trust this folder\" for you.");
          selectField(L"Large-session resume prompt", "set-resume");
          hint(L"Claude Code asks this whenever a big session is resumed, which the deck does on every restart, refresh and account move; the prompt itself costs nothing. Full keeps every detail (the first message afterwards re-reads the history once); summary shrinks the context so later turns cost less. Only \"don't ask again\" is remembered by Claude Code, per session.");
          if (deck::edition::kPublic) {
            checkField(L"Live usage bars", "set-usage-live");
            hint(L"Reads your Claude Code sign-in to fetch your usage from Anthropic; not an official API. Off (the default): the deck reads none of it and the usage bars stay empty.");
            checkField(L"Cloud session list", "set-cloud-live");
            hint(L"Reads your Claude Code sign-in to list your cloud sessions; not an official API. Off (the default): the deck reads none of it, lists no cloud session under Elsewhere and shows no cloud tile's status.");
          }
        }
      }
      if (m.programsSent && !m.agyFound) { subhead(L"Gemini (agy)"); program("agy", L"agy"); }
      if (m.agyFound) {
        subhead(L"Gemini (agy)");
        program("agy", L"agy");
        checkField(L"Offer Gemini sessions (their squares beside the accounts, and the palette)", "set-agy-on");
        newlineBoxes("agy", L"agy");
        checkField(L"Remote control: each Gemini session can also be reached from antigravity.google.com, a backup when the deck cannot be (agy --remote-control; off unless ticked: Google allows about ten such links on an account; from the next start or refresh)", "set-agy-rc");
        checkField(L"Full screen: the entry stays at the bottom of the pane and Gemini scrolls its own conversation, as a Claude pane does (agy's rendering mode, for the deck's tiles only; from the next start or refresh)", "set-agy-full");
        textField(L"Gemini session folder", "set-agy-cwd", L"blank = ~/gemini if it exists, else your home folder");
        if (m.rulesSent) hint(L"What is kept out of Gemini sessions is in Accounts, under \"What each account sees\": the rules \"hidden from provider gemini\". The deck starts agy without those variables, so a Gemini session never sees their values.");
        else {
          textField(L"Kept out of Gemini sessions (removed from their environment)", "set-agy-strip");
          hint(L"Variable names, separated by blanks. The deck starts agy without them, so a Gemini session never sees those values.");
        }
        hint(L"Gemini accounts are rows of the Accounts table, one per Google account's own agy install (its home folder, and its own agy if it has one; both blank = the agy the deck found, in your own home). A Gemini tile shows a move button for each other account; a move copies its conversation to that install and resumes it there. Built, not yet tried against a real second install.");
        hint(L"A Gemini tile runs Google's terminal agent, agy, and keeps its conversation from its first prompt on: a refresh, a deck restart or its wake from sleep resumes it (agy --conversation). Its bars show agy's own quota (the Gemini models' 5-hour and weekly limits), read every 5 minutes while a Gemini tile runs.");
      }
      // Codex (OpenAI's Codex CLI; 2026-12-16): only while the deck found it. One install, no accounts table.
      if (m.programsSent && !m.codexFound) { subhead(L"Codex"); program("codex", L"Codex"); }
      if (m.codexFound) {
        subhead(L"Codex");
        program("codex", L"Codex");
        checkField(L"Offer Codex sessions (its square beside the accounts, and the palette)", "set-codex-on");
        newlineBoxes("codex", L"Codex");
        textField(L"Codex session folder", "set-codex-cwd", L"blank = ~/codex if it exists, else your home folder");
        textField(L"Codex profile", "set-codex-profile", L"blank = none; a name starts Codex with <its account's CODEX_HOME>/<name>.config.toml (codex -p <name>): each account's folder needs the file");
        textField(L"Kept out of Codex sessions (removed from their environment)", "set-codex-strip");
        hint(L"Variable names, separated by blanks or commas. The deck starts Codex without them, so a Codex session never sees those values.");
        // its own remote control (2026-12-17): said, never switched on by the deck
        hint(L"Remote control of its own (OpenAI's app or website steering Codex sessions on this computer; the deck does not need it): run codex remote-control start, then codex remote-control pair for the pairing code (marked experimental by Codex). The deck never turns it on.", Rgba::hex(0x7a7a7a));
        hint(L"A Codex tile runs OpenAI's Codex CLI in its session folder, with the profile named here: the profile's file says what Codex may write and whether its commands reach the network. The deck keeps its session once Codex has made it: a refresh, a deck restart or its wake from sleep resumes it (codex resume). Its bars show Codex's own limits (5 hours and the week), as its session file last said them.");
      }
      // Grok (xAI's Grok Build CLI; 2026-12-17): only while the deck found it. One install, no accounts table.
      if (m.programsSent && !m.grokFound) { subhead(L"Grok"); program("grok", L"Grok"); }
      if (m.grokFound) {
        subhead(L"Grok");
        program("grok", L"Grok");
        checkField(L"Offer Grok sessions (its square beside the accounts, and the palette)", "set-grok-on");
        newlineBoxes("grok", L"Grok");
        textField(L"Grok session folder", "set-grok-cwd", L"blank = ~/grok (made when missing); never your home folder");
        textField(L"Grok model", "set-grok-model", L"blank = Grok's own; else the name it takes with -m");
        textField(L"Kept out of Grok sessions (removed from their environment)", "set-grok-strip");
        hint(L"Variable names, separated by blanks or commas. The deck starts Grok without them, so a Grok session never sees those values.");
        hint(L"Remote control of its own (xAI's app or website steering a Grok session on this computer; the deck does not need it): type /remote in a session. The deck never turns it on; an account's rc set to off starts its sessions with it off (Grok Build 2.0 and later).", Rgba::hex(0x7a7a7a));
        hint(L"A Grok tile runs xAI's Grok Build CLI in its session folder in ask mode (it asks before each command or edit; the deck types nothing while it asks). On Windows Grok's sandbox does nothing: ask mode and the folder are the only fence. While ~/.claude/settings.json exists, the deck starts no Grok tile until the account's config.toml says imported = true under [claude_compat] (Grok would otherwise apply Claude's permission rules and environment); an account with a folder of its own also needs skills, rules, agents, mcps, hooks and sessions = false under [compat.claude]. The deck never writes Grok's configuration.");
      }
      // Deck skills (2026-12-16; 50-settings.js paintDeckSkills): the skills the deck's menus and prompts ask a session
      // to run, shipped with it for each kind of session. The lines and the answer are the deck's own words
      // (core/deck/skills.hpp); a deck that ships none, or an earlier one, shows nothing here.
      if (truthy(m.skills, "available")) {
        subhead(L"Deck skills");
        for (const json& l : O(m.skills, "lines")) if (l.is_string()) hint(W(l.get<std::string>()));
        // (the button only while there is something for it to do: with every line "N of N" it still offered to install
        // the missing ones - 2026-12-27. `missing` and `older` are the deck's own counts: core/deck/skills.cpp)
        { const json& mi = m.skills.contains("missing") ? m.skills["missing"] : json(); const json& ol = m.skills.contains("older") ? m.skills["older"] : json();
          const bool nothing = !m.skillsBusy && mi.is_number() && ol.is_number() && mi.get<double>() == 0 && ol.get<double>() == 0;
          if (nothing) hint(L"All installed: nothing is missing, and nothing is older than this deck's copy.");
          else { gap(); y += 2; smallBtn("skills-install", m.skillsBusy ? L"Installing\x2026" : L"Install the missing ones", bx, y, false, false, 17); y += 17; } }
        if (!m.skillsSaid.empty()) hint(m.skillsSaid, Rgba::hex(0xb4b4b4));
        hint(L"What the deck's menus and prompts ask a session to run, shipped with the deck for each kind of session. A skill of your own, or one you changed, is never touched; nothing is deleted.");
        // Skill drafts (0.9.12; core/deck/skilldrafts.hpp): a skill a Codex, Gemini or Grok session wrote into its own
        // start folder. The lines are the deck's own words. Nothing is installed but by the Install button, and that
        // button is there only for a draft whose text was opened with Read it (the deck installs the text as shown).
        { const json dr = m.skills.contains("drafts") ? m.skills["drafts"] : json();
          if (dr.is_array() && !dr.empty()) {
            subhead(L"Skill drafts waiting for you");
            int n = 0;
            for (const json& d : dr) {
              const std::string id = std::to_string(n++);
              if (!d.is_object()) continue;
              const std::string state = d.value("state", std::string()), hash = d.value("hash", std::string());
              hint(W(d.value("line", std::string())), Rgba::hex(0xd0d0d0));
              gap(); y += 2;
              float x = bx;
              x += smallBtn(("draft-read:" + id).c_str(), L"Read it", x, y, false, false, 17) + 6;
              if ((state == "new" || state == "changes") && m.draftRead.count(hash))
                x += smallBtn(("draft-install:" + id).c_str(), m.draftBusy ? L"Working\x2026" : L"Install", x, y, false, false, 17) + 6;
              smallBtn(("draft-discard:" + id).c_str(), L"Discard", x, y, true, false, 17);
              y += 17;
            }
            if (!m.draftSaid.empty()) hint(m.draftSaid, Rgba::hex(0xb4b4b4));
            hint(L"A session does not install a skill by itself: it writes a draft, and the draft is installed only when you press Install here. Install appears once you pressed Read it, and installs exactly the text that was shown. A skill is a standing instruction for every later session of that kind; Discard keeps a copy in the deck's own folder.");
          }
        }
      }
    }
    h3(L"Tiles");
    selectField(L"Effort level shown as", "set-effort");
    { // each level's own look (2026-12-17: "can we move more granular display of effort levels to user settings?";
      // core/deck/rules.hpp effortLook): one compact row each - the level, shown as, its colour, its motion (max and
      // ultracode), and a button back to the built-in look
      static const struct { const char* id; const wchar_t* name; uint32_t builtin; } rows[6] = {
        { "low", L"low", 0x7a7a7a }, { "medium", L"medium", 0xa8a8a8 }, { "high", L"high", 0xd8d4cc }, { "xhigh", L"xhigh", 0xffffff }, { "max", L"max", 0xb388ff }, { "ultracode", L"ultracode", 0xd8b4fe } };
      const Font rf = p.F(12); float nameW = 0; for (const auto& r : rows) nameW = std::max(nameW, p.tw(r.name, rf));
      nameW = std::ceil(nameW) + 10;
      const float showW = selW("eff-show:low"), rh = 21;
      for (const auto& r : rows) {
        gap();
        const std::string k = r.id;
        const float cy = y + (rh - 19) / 2;
        if (vis(RectF(bx, y, bw, rh))) p.tb(r.name, bx + 4, y + (rh - p.LN(12)) / 2 + p.baseIn(p.LN(12), 12), nameW, rf, kFg, Align::Left, false);
        float cx = bx + 4 + nameW;
        select("eff-show:" + k, RectF(cx, cy, std::min(showW, bw - nameW - 150), 19));
        cx += std::min(showW, bw - nameW - 150) + 8;
        // the colour box: the person's colour, else the built-in one shown faint (a click picks one; Esc puts it back)
        const RectF cr = p.snap(RectF(cx, y + (rh - 20) / 2, 34, 20));
        where("set-color", "eff:" + k, cr.y);
        if (vis(cr)) {
          const std::string hx = m.colors["eff:" + k]; const bool ownC = hx.size() == 7;
          const unsigned rgb = ownC ? (unsigned)strtoul(hx.c_str() + 1, nullptr, 16) : r.builtin;
          p.fill(cr, Rgba::hex(0x0f0f0f)); p.border(cr, Rgba::hex(0x333333));
          const RectF in(cr.x + 3, cr.y + 4, cr.w - 6, cr.h - 8);
          if (!ownC) p.pushOpacity(in, 0.35f);
          p.fill(in, Rgba::hex(rgb)); p.border(in, Rgba::hex(0x777777));
          if (!ownC) p.popOpacity();
          zoneIn("set-color", "eff:" + k, cr, ownC ? std::wstring(L"this level's colour: the tag's text and the edge") : std::wstring(L"the built-in colour; click to pick one of your own"));
        }
        cx += 34 + 10;
        if (k == "max" || k == "ultracode") {
          checkbox("eff-motion:" + k, cx, y + (rh - 13) / 2);
          if (vis(RectF(cx, y, 60, rh))) p.tb(L"motion", cx + 13 + 5, y + (rh - p.LN(11.5f)) / 2 + p.baseIn(p.LN(11.5f), 11.5f), 60, hf, hintC, Align::Left, false);
          if (draw) zoneIn("set-check", "eff-motion:" + k, RectF(cx + 13, y, 50, rh));
        }
        smallBtn(("eff-reset:" + k).c_str(), L"built-in", bx + bw, cy, false, true);
        keepBox("eff-row", k, RectF(bx, y, bw, rh));
        y += rh;
      }
      hint(L"Each level: shown as the setting above says, or as a tag, a colour, both or nothing; its colour (the faint box is the built-in one) is the tag's text and the tile's edge, in place of max's rainbow and ultracode's purple too; motion is max's drift and ultracode's pulse. \"built-in\" puts the row back. A level a program names otherwise looks as high does.");
    }
    selectField(L"Sidebar on the", "set-side");
    { // Narrow sidebar: the order in which the bottom icons hide (2026-12-08, his pick of the mockup). A folding
      // section as Tile buttons is; one row per icon: its turn, its picture, its name, up and down. This PC's own
      // (config.json toolHideOrder, ui.hpp toolHideNames): it is not in the payload the deck is sent.
      gap();
      const bool open = m.folds["set-toolhide"];
      const std::wstring sum = std::wstring(open ? L"\x25BE" : L"\x25B8") + L" Narrow sidebar: order in which the bottom icons hide";
      const float sh = lhF + 4;
      if (vis(RectF(bx, y, bw, sh))) p.tb(sum, bx, y + 2 + p.baseIn(lhF, 12.5f), bw, ff, kFg, Align::Left, false);
      where("set-fold", "set-toolhide", y);
      if (draw) zoneIn("set-fold", "set-toolhide", RectF(bx, y, bw, sh));
      keepBox("label", "set-toolhide", RectF(bx, y + 2, p.tw(sum, ff), lhF));
      y += sh;
      if (open) {
        y += 4;
        hint(L"When the sidebar is too narrow for its bottom row the clock goes, then these icons move into the \x2026 menu one at a time, from the top of this list. Their places in the row do not change. Kept on this PC; it shows in the row as you move them.");
        gap();
        const Font rf = p.F(12), nf = p.F(11);
        const float rl = p.LN(12), rh = 21;
        const std::vector<std::string> ids = toolHideClean(m.toolHide);
        float nameW = 0;
        for (const ToolHideName& n : toolHideNames()) nameW = std::max(nameW, p.tw(n.label, rf));
        nameW = std::ceil(nameW);
        const float cN = bx + 14, cI = cN + 22, cName = cI + 15 + 8, cUp = cName + nameW + 14;
        for (size_t i = 0; i < ids.size(); i++) {
          const wchar_t* label = L"";
          for (const ToolHideName& n : toolHideNames()) if (ids[i] == n.id) label = n.label;
          if (vis(RectF(bx, y, bw, rh))) {
            const std::wstring num = std::to_wstring(i + 1);
            p.tb(num, cN + 14 - p.tw(num, nf), y + (rh - p.LN(11)) / 2 + p.baseIn(p.LN(11), 11), 20, nf, kFaint, Align::Left, false);
            p.toolIcon(ids[i], p.rnd(cI), p.rnd(y + (rh - 15) / 2), kDim, false);
            p.tb(label, cName, y + (rh - rl) / 2 + p.baseIn(rl, 12), nameW + 2, rf, kFg, Align::Left, false);
          }
          // up, down: a button at the end of the list is drawn faint and is no zone
          float xx = cUp;
          for (int dir = -1; dir <= 1; dir += 2) {
            const bool can = dir < 0 ? i > 0 : i + 1 < ids.size();
            const std::wstring arrow = dir < 0 ? L"\x25B2" : L"\x25BC";
            const std::string zid = std::string(dir < 0 ? "toolhide-up:" : "toolhide-down:") + ids[i];
            if (can) xx += smallBtn(zid.c_str(), arrow, xx, y + (rh - 19) / 2, false, false) + 4;
            else {
              const float w = p.tw(arrow, p.F(11)) + 14 + 2; const RectF r(xx, y + (rh - 19) / 2, w, 19);
              if (vis(r)) { p.border(r, Rgba::hex(0x222222)); p.tIn(arrow, r, p.F(11), Rgba::hex(0x3a3a3a)); }
              xx += w + 4;
            }
          }
          if ((i == 0 || i + 1 == ids.size()) && vis(RectF(xx, y, 80, rh)))
            p.tb(i == 0 ? L"hides first" : L"hides last", xx + 4, y + (rh - p.LN(11)) / 2 + p.baseIn(p.LN(11), 11), 90, nf, kFaint, Align::Left, false);
          keepBox("toolhide-row", ids[i], RectF(bx, y, bw, rh));
          y += rh + (i + 1 < ids.size() ? 2 : 0);
        }
      }
      y += 4;
    }
    selectField(L"Pin sits on the", "set-pinside");
    selectField(L"A new session takes", "set-newpane");
    hint(L"When panes are laid out on the grid. One free cell: the first, so the next new session finds the one beside it. Every free cell it can: the first free cell and each free cell that makes a rectangle with it (how it was before 0.9.18). No pane: it is a tile in the sidebar until you place it, and what is on show stays. The sessions a start page starts follow the same choice.");
    selectField(L"Size is driven by", "set-driver");
    numField(L"Away after", { { "set-away", L"minutes with no input on any screen (0 = never); what sessions read as \"away\"", nullptr } });
    numField(L"Preview lines", { { "set-msg-normal", L"normal", nullptr }, { "set-msg-wide", L"wide", nullptr } });
    checkField(L"A line under each tile's name: where its conversation stands", "set-state-line");
    { // <details id="set-tb" class="set-fold"><summary>Tile buttons</summary> (css .set-fold: margin 6px 0 4px; the summary
      // 12.5px, padding 2px 0, the browser's disclosure triangle before it; closed until clicked, and kept as it was
      // between opens, as the page's element is)
      gap();
      const bool open = m.folds["set-tb"];
      const std::wstring sum = std::wstring(open ? L"\x25BE" : L"\x25B8") + L" Tile buttons";
      const float sh = lhF + 4;
      if (vis(RectF(bx, y, bw, sh))) p.tb(sum, bx, y + 2 + p.baseIn(lhF, 12.5f), bw, ff, kFg, Align::Left, false);
      where("set-fold", "set-tb", y);
      if (draw) zoneIn("set-fold", "set-tb", RectF(bx, y, bw, sh));
      keepBox("label", "set-tb", RectF(bx, y + 2, p.tw(sum, ff), lhF));
      y += sh;
      if (open) {
        y += 4;   // .set-fold[open] > summary { margin-bottom: 4px }
        hint(L"The buttons a session tile shows when it is selected. Tick the ones you want. A button shows only when the tile is in a state it can act on: wake on a sleeping session, resume on one that ended. Your own words replace the button's (blank = its own); on the move button the account's name still follows them.");
        // #tb-rows (css .tb-settings): a grid of 18px | 1fr | auto | 96px, gaps 3px x 8px, rows centred, 12px; a head row
        // ('' | button | shows | your words) in 10.5px faint; the name is the checkbox's too (name.onclick = on.click())
        gap();
        const Font rf = p.F(12), headF = p.F(10.5f);
        const float rl = p.LN(12), hl = p.LN(10.5f);
        float autoW = p.tw(L"shows", headF);
        for (const auto& b : kTileButtonRows) autoW = std::max(autoW, b.icon[0] ? 18.f : p.tw(b.shows, rf));   // .tb-default { min-width: 18px }
        autoW = std::ceil(autoW);
        const float c3w = 96, c3 = bx + bw - c3w, c2 = c3 - 8 - autoW, c1 = bx + 18 + 8, c1w = std::max(20.f, c2 - 8 - c1);
        if (vis(RectF(bx, y, bw, hl))) {
          const float base = y + p.baseIn(hl, 10.5f);
          p.tb(L"button", c1, base, c1w, headF, kFaint, Align::Left, false);
          p.tb(L"shows", c2, base, autoW + 2, headF, kFaint, Align::Left, false);
          p.tb(L"your words", c3, base, c3w, headF, kFaint, Align::Left, false);
        }
        y += hl + 3;
        const size_t n = sizeof kTileButtonRows / sizeof kTileButtonRows[0];
        for (size_t i = 0; i < n; i++) {
          const TileButtonRow& b = kTileButtonRows[i];
          const std::string on = tbOn(b), lab = tbLabel(b);
          const float nh = p.wrap(b.name, c1, y, c1w, rf, kFg, rl, 0, false, false);
          const float rh = std::max(inH, nh), ny = y + (rh - nh) / 2;
          checkbox(on, bx + 2, y + (rh - 13) / 2);
          if (vis(RectF(c1, ny, c1w, nh))) p.wrap(b.name, c1, ny, c1w, rf, kFg, rl, 0, false, true);
          if (draw) zoneIn("set-check", on, RectF(c1, ny, c1w, nh));
          keepBox("label", on, RectF(c1, ny, std::min(p.tw(b.name, rf), c1w), nh));
          if (b.icon[0]) {   // .tb-default svg: 12px, the dim colour, centred in its column; title="an icon"
            const RectF ir(p.rnd(c2 + (autoW - 12) / 2), p.rnd(y + (rh - 12) / 2), 12, 12);
            if (vis(ir)) p.drawIcon(b.icon, ir.x, ir.y, 12, kDim, Rgba::hex(0x141414));
            if (draw) zoneIn("tb-default", b.id, ir, L"an icon");
          } else {
            const float w = p.tw(b.shows, rf);
            if (vis(RectF(c2, y, autoW, rh))) p.tb(b.shows, c2 + (autoW - w) / 2, y + (rh - rl) / 2 + p.baseIn(rl, 12), w + 2, rf, kDim, Align::Left, false);
          }
          input(lab, m.edits[lab], RectF(c3, y + (rh - inH) / 2, c3w, inH), L"");
          y += rh + (i + 1 < n ? 3 : 0);
        }
      }
      y += 4;   // .set-fold { margin-bottom: 4px }
    }
    hint(L"The question a session asks you (its DECIDE, and the tile turns orange), else what it is waiting on, else Claude Code's recap, else the last paragraph of its last answer. The name is written from the first message and never changes; this line follows the conversation.");
    // "Copy a selection even when the program does not" (2026-12-17; app.cpp ProgramDrag): this PC's own (config.json
    // copyWhenProgramDoesNot), one box per kind of AI, set when the panel opens and kept by Save; not in the deck's payload.
    // Last in Tiles: the rows above keep their places
    gap();
    hint(L"Copy a selection even when the program does not. In a tile whose program takes the mouse (its full-screen view), a drag is the program's to select and copy. Ticked, the deck copies what you dragged across when the program did not: never over a copy it made, never when the screen moved under the drag, never a key. This PC's own.");
    checkField(L"Claude Code tiles (its own copy can take a second to land)", "set-copyany-claude");
    checkField(L"Gemini tiles", "set-copyany-agy");
    checkField(L"Codex tiles", "set-copyany-codex");
    checkField(L"Grok tiles", "set-copyany-grok");
    // the person's own tiles (core/deck/owntiles.hpp): two lists of THIS computer, folded shut; only in a local window
    if (m.own) {
      size_t shown = 0; for (auto& r : m.webs) if (!r->removed) shown++;
      if (foldHead("set-own-web", L"Web pages on this computer")) {
        y += 4;
        const float nameW = std::min(130.f, bw * 0.3f), rmW = 20;
        for (size_t i = 0; i < m.webs.size(); i++) {
          SettingsOwn& r = *m.webs[i]; const std::string n = std::to_string(i);
          if (r.removed) {
            gap();
            const std::wstring name = r.name.text.empty() ? r.url.text : r.name.text;
            if (vis(RectF(bx, y, bw, inH))) p.tb(name + L": removed when you save", bx, y + (inH - lhF) / 2 + p.baseIn(lhF, 12.5f), std::max(30.f, bw - 50), ff, kDim, Align::Left, true);
            smallBtn(("own-web-undo:" + n).c_str(), L"undo", bx + bw, y + (inH - 19) / 2, false, true);
            keepBox("own-web-row", n, RectF(bx, y, bw, inH));
            y += inH + 2;
            ownTick("own-forget:" + n, r.forget, L"Also delete what the site stored on this computer (you are signed out there)",
                    L"Off: its files stay on this computer. A page added again gets a new sign-in and does not find them.");
            continue;
          }
          gap();
          input("own:w:" + n + ":name", r.name, RectF(bx, y, nameW, inH), L"Name");
          input("own:w:" + n + ":url", r.url, RectF(bx + nameW + 6, y, std::max(40.f, bw - nameW - 6 - rmW - 6), inH), L"https://...");
          smallBtn(("own-web-rm:" + n).c_str(), L"\x00D7", bx + bw - rmW, y + (inH - 19) / 2, true, false);
          keepBox("own-web-row", n, RectF(bx, y, bw, inH));
          y += inH;
        }
        if (shown < ::deck::core::owntiles::MAX_ROWS) { gap(); y += 2; smallBtn("own-web-add", L"+ add a web page", bx, y, false, false, 17); y += 17; }
        hint(L"Each page gets its own square and its own sign-in, kept on this computer. Links to other sites open in your browser. The deck puts nothing into the page and reads nothing from it. The browser's download warnings are off in these pages: open unknown files in your browser.");
        y += 4;
      }
      if (foldHead("set-own-prog", L"Programs on this computer")) {
        y += 4;
        const float rmW = 20, fr = std::max(0.f, bw - rmW - 3 * 6), nameW = fr * 0.24f, cmdW = fr * 0.42f, dirW = std::max(40.f, fr - nameW - cmdW);
        for (size_t i = 0; i < m.progs.size(); i++) {
          SettingsOwn& r = *m.progs[i]; const std::string n = std::to_string(i);
          gap(); if (i > 0) y += 6;
          input("own:p:" + n + ":name", r.name, RectF(bx, y, nameW, inH), L"Name");
          input("own:p:" + n + ":command", r.command, RectF(bx + nameW + 6, y, cmdW, inH), L"Program");
          input("own:p:" + n + ":cwd", r.cwd, RectF(bx + nameW + cmdW + 12, y, dirW, inH), L"Folder (blank = as a terminal)");
          smallBtn(("own-prog-rm:" + n).c_str(), L"\x00D7", bx + bw - rmW, y + (inH - 19) / 2, true, false);
          keepBox("own-prog-row", n, RectF(bx, y, bw, inH));
          y += inH;
          textareaOf("own:p:" + n + ":args", r.args, 3, L"Arguments, one per line");
          gap(); ownTick("own-remote:" + n, r.remote, L"Also on the phone and remote desks", L"Off: this program's tile stays on this computer's own windows.");
        }
        if (m.progs.size() < ::deck::core::owntiles::MAX_ROWS) { gap(); y += 2; smallBtn("own-prog-add", L"+ add a program", bx, y, false, false, 17); y += 17; }
        hint(L"Each program gets its own square and runs in a tile, as this computer's user. It starts again with the deck. Do not put a password or token here: this list is kept as plain text. A change counts from the program's next start.");
        y += 4;
      }
    }
    h3(L"Layout");
    hint(L"The terminal area is a grid of up to 4\x00D7" L"4. Place a session with the number keys (hold the cells you want, in reading order \x2014 1\x00A0" L"2\x00A0" L"3 top row, 4\x00A0" L"5\x00A0" L"6 next \x2014 and release) or by dragging a tile onto it. One shape for the whole deck; changing it clears the current arrangement.");
    numField(L"Grid", { { "set-grid-rows", L"rows", nullptr }, { "set-grid-cols", L"cols", nullptr } }, L"\x00D7");
    checkField(L"A session shows in one window at a time", "set-one-window");
    hint(L"On: moving a session to another window removes it from the one it was in (growing into a neighbouring region never removes). Off: it can be on screen in several windows; the focused window drives its size.");
    checkField(L"Esc during an F11 / F12 walk returns to where you started", "set-step-esc");
    hint(L"Stepping with F11 / F12 (or Up / Down) is a preview until you click or type; the first Esc undoes the walk and reaches no session.");
    checkField(L"A tap of Shift alone zooms, as the zoom key does", "set-shift-zoom");
    hint(L"Press and let go of Shift by itself, within a third of a second. It does nothing while you type capitals, hold Shift with another key or the mouse, or are in a text box. It can still act on a Shift you press and release for nothing, and when another program takes a Shift shortcut for itself.");
    // the ask pages, only where a kind of session that can use them is on this computer (Claude, Gemini, Codex; release 41)
    if (m.claudeFound || m.agyFound || m.codexFound) {
    h3(L"Asks");
    hint(L"Sessions (Claude, Gemini and Codex, with the deck's ask-page skill) can put their questions for you on an ask page instead of in their terminal: one card per question, answered with a click or a note. The asks tile at the top of the sidebar lists every session's, sessions outside the deck included: click it to answer them (F6 or F7 closes); F7 on a session shows just its own. Done types your answers into the session.");
    subhead(L"How sessions in the deck ask you");
    { const float t0 = y; checkField(L"Use ask pages", "set-ask-pages"); title(L"On: sessions use ask pages, by the rules below.\r\nOff: sessions in the deck never make a page; every question is asked in their terminal, Claude Code's own picker included. Nothing new shows in the asks tile (the recently answered stay).", t0 + (first ? 0 : 0)); }
    { const float t0 = y; numField(L"A page when a session has more than", { { "set-ask-threshold", L"questions", L"3" } }, nullptr, true); title(L"A session puts its questions on a page when it has MORE than this many at once; at or under it, it asks in its terminal.\r\nBlank = the skill's own number (3). 0 = always the page, never the terminal. A big number (99) = practically never a page by itself.", t0 + (first ? 0 : 0)); }
    { const float t0 = y; checkField(L"Also list terminal questions in the asks tile", "set-ask-background", true); title(L"On: a question asked in the terminal (at or under the number above, or in Claude Code's own picker) also gets a page in the asks tile. Answer it in either place; answered from the tile, Done types your answers into the session and it carries on.\r\nOff: terminal questions stay in the terminal only.", t0 + (first ? 0 : 0)); }
    if (m.claudeFound) { const float t0 = y; selectField(L"Claude Code's own question picker", "set-ask-picker", true); title(L"Claude Code's own question picker (the numbered options in the terminal).\r\nShown: it appears as usual, with the same questions on a page beside it (F7); answer either one.\r\nNot shown: the session puts its questions on a page instead, and waits for your Done.", t0 + (first ? 0 : 0)); }
    { const float t0 = y; hint(L"\x24D8 Questions in the terminal, answers from the asks tile too: hover here for the settings that do it.", kAsk); title(L"Every question in the terminal, every one answerable from the asks tile:\r\n1. Use ask pages: on\r\n2. A page when more than: 99 (no page on its own)\r\n3. Also list terminal questions in the asks tile: on\r\n4. Claude Code's own question picker (a Claude session): shown\r\nEach question then appears in its session's terminal AND in the asks tile. Answer in the terminal as usual, or in the tile: Done saves your answers to a file and tells the session where it is in one line; it reads them and carries on.", t0 + (first ? 0 : 0)); }
    subhead(L"What the deck shows");
    { const float t0 = y; checkField(L"The asks tile at the top of the sidebar", "set-ask-tile"); title(L"The asks tile at the top of the sidebar: every session's waiting questions and the recently answered ones. Off hides it; F7 on a session and the palette still open the asks.", t0 + (first ? 0 : 0)); }
    { const float t0 = y; checkField(L"Ask marks on session tiles and panes", "set-ask-marks"); title(L"A small ? mark with the number of questions on a session's tile and on its pane name: hollow = waiting, filled = answers in progress, a tick = sent and not yet read. Off hides the marks (the asks tile keeps its own).", t0 + (first ? 0 : 0)); }
    subhead(L"After Done");
    { const float t0 = y; checkField(L"Close the ask (F7 shows your answers again, read-only)", "set-ask-close"); title(L"On: Done closes a session's ask. F7 on that session shows what you sent, read-only, until it asks again. In the every-session view (F6 on the asks tile) it closes only when no other session is waiting.\r\nOff: it stays open, showing your answers read-only.", t0 + (first ? 0 : 0)); }
    hint(L"Sessions in the deck read the first four at their next question (the deck writes them to deck.json in the skill's state folder). Sessions outside the deck keep the skill's own settings.");
    }
    // (the new-session folder, the trust prompt, the resume prompt and the public build's two Claude sign-in
    // opt-ins are Claude's own: Settings > Providers > Claude, only where Claude Code is found; release 41. Sleep is every
    // kind's since release 41 (feat/agent-links): its own section, below)
    // (shown while any of the four is found: with none there is no session to put to sleep)
    if (m.claudeFound || m.agyFound || m.codexFound || m.grokFound) {
      h3(L"Sleep");
      hint(L"A session nobody is looking at has its process killed and comes back with --resume the moment it is wanted \x2014 on screen, typed into, or holding a prompt that is due. The conversation is untouched and resuming costs no tokens; a Claude process is about 244\x00A0MB, so this is where the deck\x2019s memory goes. A session that is busy, waiting on you, or holding a prompt never sleeps. Gemini, Codex and Grok sessions sleep the same way (agy --conversation, codex resume, grok --resume), once their session is on disk, and never with a job of theirs running or text typed into their prompt and not sent.");
      checkField(L"Sleep idle sessions", "set-hib-enabled");
      numField(L"After", { { "set-hib-idle", L"minutes idle", nullptr } });
      checkField(L"Keep pinned sessions awake", "set-hib-pinned");
    }
    h3(L"Notifications");
    hint(L"Windows toasts while the deck is not the focused window. Clicking a toast brings the session up.");
    checksField(L"Toast when", { { "set-notify-waiting", L"a session waits for you" }, { "set-notify-done", L"a turn finishes" }, { "set-notify-asks", L"a session asks you on a page" } });
    numField(L"Only turns longer than", { { "set-notify-min", L"seconds", nullptr } });
    checkField(L"Sound", "set-notify-sound");
    h3(L"Graphs");
    checksField(L"Labels", { { "set-lbl-time", L"session" }, { "set-lbl-day", L"week" } });
    selectField(L"Labels show", "set-lbl-mode");
    { // #bar-rows: show | name | from -> to
      gap();
      int i = 0;
      for (const char* k : { "session", "week", "fable", "context" }) {
        const std::string kk = k;
        checkbox("b-show:" + kk, bx + 4, y + (inH - 13) / 2);
        input("b-name:" + kk, m.edits["b-name:" + kk], RectF(bx + 24, y, bw - 24 - 80, inH));
        for (int c = 0; c < 2; c++) {
          const std::string ck = kk + (c ? ":to" : ":from");
          const RectF r = p.snap(RectF(bx + bw - (c ? 34 : 74), y + (inH - 20) / 2, 34, 20));
          if (vis(r)) {
            p.fill(r, Rgba::hex(0x0f0f0f)); p.border(r, Rgba::hex(0x333333));
            unsigned rgb = 0; const std::string hx = m.colors[ck]; if (hx.size() == 7) rgb = (unsigned)strtoul(hx.c_str() + 1, nullptr, 16);
            p.fill(RectF(r.x + 3, r.y + 4, r.w - 6, r.h - 8), Rgba::hex(rgb)); p.border(RectF(r.x + 3, r.y + 4, r.w - 6, r.h - 8), Rgba::hex(0x777777));
            zoneIn("set-color", ck, r, c ? L"color at 100 %" : L"color at 0 %");
          }
        }
        y += inH + (++i < 4 ? 4 : 0);
      }
    }
    h3(L"Terminal");
    numField(L"Font size", { { "set-font", L"", nullptr } });
    { const float t0 = y; numField(L"Zoomed pane font size", { { "set-zoomfont", L"", nullptr } }); title(L"Font size while a pane is zoomed to fill the terminal area (double-click its name / F6). 0 = same as Font size.", t0 + (first ? 0 : 0)); }
    { // Font: the dropdown and the free-text box; the one touched last counts, the other is greyed
      gap();
      const float lw = p.tw(L"Font", ff), avail = bw - lw - 16, sw = std::max(60.f, (avail - 140) / 2);
      fieldLabel(L"Font", inH, bw);
      const RectF sr(bx + lw + 8, y, sw, inH);
      if (m.fontSource != "select" && draw) p.pushOpacity(RectF(sr.x - 1, sr.y - 1, sr.w + 2, sr.h + 2), 0.45f);
      select("set-fontsel", sr, true);
      if (m.fontSource != "select" && draw) p.popOpacity();
      input("set-fontfamily", m.edits["set-fontfamily"], RectF(sr.r() + 8, y, avail - sw, inH), L"or type a font name", m.fontSource != "box");
      y += inH;
    }
    // (this exe is one file: the bundled fonts are the deck's files, read from an assets\fonts folder beside it. When
    // that folder is not there the hint says what to do, instead of promising fonts that will not show)
    if (m.bundledFonts) hint(L"Bundled with the deck (no install needed): Reddit Mono, JetBrains Mono, Fira Code, Source Code Pro, IBM Plex Mono, Inconsolata, Ubuntu Mono. Any font installed on this machine works too. Blank = Cascadia Mono. Licenses: assets/fonts/LICENSES.md.");
    else hint(L"The deck's bundled fonts (Reddit Mono, JetBrains Mono, Fira Code, Source Code Pro, IBM Plex Mono, Inconsolata, Ubuntu Mono) are files: copy the deck's assets\\fonts folder next to " DECK_EDITION_EXE L" (as assets\\fonts) and they need no install. It is not there now, so only fonts installed on this machine work. Blank = Cascadia Mono.");
    checkField(L"Animations (rainbow drift for max, purple pulse for ultracode)", "set-anim");
    checkField(L"Type each file an auditor writes into its child without asking (off: each waits on the child's tile for Send)", "set-auditor-autosend");
    if (!deck::edition::kPublic) hint(L"An auditor session (tile menu: Prompts, Make, Auditor) writes to-<n>.md in its inbox for its child n; the deck types that file into the child as your own message once the child is idle, and moves it to sent. A to-<n>.now.md file is typed at once, interrupting the child's turn (Esc). The inbox's log.md has one line per delivery or refusal.");
    else hint(L"An auditor session (tile menu: Prompts, Make, Auditor) writes to-<n>.md in its inbox for its child n. You delegate that writing to it: each file waits on the child's tile until you press Send (or, with this box ticked, is typed in for you once the child is idle), then moves to sent. A to-<n>.now.md file interrupts the child's turn (Esc). The inbox's log.md has one line per delivery or refusal.");
    checkField(L"Send RESUME after a restart to paused sessions", "set-resume-after-restart");
    hint(L"At the deck's next start, each tile still marked paused (the deck's Pause, or a PAUSE pasted into the session) gets the RESUME prompt by itself once its session is up and idle. Off: only \"Pause until restart\" tiles do; the others keep their mark until their next prompt.");
    checkField(L"Sessions may connect themselves to another session (deck-link connect)", "set-sessions-connect");
    checkField(L"Sessions may manage tiles: list, end, sleep, wake, rename, close (deck-ctl)", "set-sessions-manage");
    checkField(L"Sessions may send their own Send pages: each text is typed with a first line saying which session sent it, not you (deck-ctl send)", "set-sessions-send");
    checkField(L"Sessions may make pages that run commands: you read them in the asks tile, and only your press on this computer runs them", "set-sessions-run");
    checkField(L"Tell idle sessions about new lines on the board (a reply to a session's own line is always typed to it)", "set-board-hint");
    checkField(L"Sessions may post a short line for every session (typed to each as it works; an idle one is not woken for it)", "set-board-everyone");
    hint(L"A tile's menu has Connect with\x2026: the two sessions are each told who the other is and how to message it, and every message the deck carries says which session sent it, never you. With this on, a session can also open a connection itself; it must say why, and both sessions are told a session opened it. Off: only your Connect with\x2026 does.");
    numField(L"Tell a working session to think about compacting past", { { "set-compact-nudge", L"thousand tokens of context (0 = never)", nullptr } });
    hint(L"A Claude, Gemini or Codex session whose context has passed this size gets a note from the deck while it works, typed between two of its steps: think about compacting, at a point that suits the work. The session chooses the moment, saves its state and asks the deck for the compaction (deck-ctl compact); the deck forces nothing. One note per fill, none to an idle session and none into a question. Its words: claude.compact-nudge (gemini., codex.) in the prompts folder. A Grok session gets none. A Claude session is measured against its own auto-compact size (Claude Code's setting: 400 unless you raised it). Its note comes at three quarters of that size where that is less than the size here, and a second, firmer note at 85 % of it, shortly before Claude Code would compact the session by itself. With an auto-compact size of 1M, 400 is a sensible size here.");
    textField(L"Claude models of your own", "set-claude-models", L"Name = model-id ; -model-id ; opus = model-id");
    hint(L"Rows of your own for a Claude tile's Model menu, with ; between them. \"Name = model-id\" adds a row, or renames one that is there. \"-model-id\" takes a row out of the menu. \"opus = model-id\" says what a word means for deck-tile-model (any one lower-case word, so one of your own works too). The deck adds rows by itself for models its own sessions run and for the ones on the published list, and opus, sonnet, haiku and fable mean the newest row of their kind unless you say otherwise here. A tile keeps the full id it was given, so nothing here moves a tile.");
    // Triggers (0.9.17; 2026-12-28, of the parked projects: "The list of triggers in Settings"): the deck's named
    // switches. A special prompt of the kind Triggered is typed when its trigger turns on; a session turns one on with
    // deck-trigger. The rows and their lines are the deck's own (core/deck/deck_more.cpp triggersView). LIVE, not on
    // Save: each button is a call to the deck (app.cpp settingsClick), and the list is asked for again when the deck's
    // triggers change. A deck of an earlier build does not know the call, and the block is not there.
    if (m.trigView.is_object()) {
      subhead(L"Triggers");
      const json& rows = O(m.trigView, "triggers");
      if (!rows.is_array() || rows.empty()) hint(L"None yet.");
      else for (const json& t : rows) {
        if (!t.is_object()) continue;
        const std::string n = S(t, "name"); const bool on = truthy(t, "value");
        if (n.empty()) continue;
        gap(); y += 4;
        const float rh = 17; const std::wstring name = W(n);
        findNote(name);
        float rx = bx + bw;
        rx -= smallBtn(("trig-del:" + n).c_str(), L"Remove", rx, y, true, true, rh) + 6;
        rx -= smallBtn(((on ? "trig-off:" : "trig-on:") + n).c_str(), on ? L"Turn off" : L"Turn on", rx, y, false, true, rh) + 10;
        if (vis(RectF(bx, y, bw, rh))) {
          const float base = y + (rh - lhF) / 2 + p.baseIn(lhF, 12.5f);
          p.tb(on ? L"\x25CF" : L"\x25CB", bx, base, 14, ff, on ? Rgba::hex(0x6cc070) : kDim, Align::Left, false);
          p.tb(name, bx + 16, base, std::max(20.f, rx - bx - 16), on ? p.F(12.5f, 600) : ff, on ? kFg : Rgba::hex(0xb4b4b4), Align::Left, true);
        }
        keepBox("trig", n + (on ? ":on" : ":off"), RectF(bx, y, bw, rh));
        y += rh;
        hint(W(S(t, "line")));
      }
      { gap(); y += 4;
        const float aw = p.tw(L"Add", p.F(11)) + 16, iw = std::max(80.f, std::min(300.f, bw - aw - 8));
        input("trig-new", m.trigNew, RectF(bx, y, iw, inH), L"a new trigger's name");
        smallBtn("trig-add", L"Add", bx + iw + 8, y + (inH - 19) / 2, false, false);
        y += inH; }
      if (!m.trigSaid.empty()) hint(m.trigSaid, Rgba::hex(0xb4b4b4));
      hint(L"A trigger is a named switch the deck keeps. A special prompt of the kind Triggered (a tile's menu: Special prompt\x2026) waits for one and is typed each time it turns on. A session turns one on with deck-trigger, and Turn on here does the same: the prompts that wait for it are typed. Turn off types nothing; the prompts are typed again the next time it turns on. Remove takes the name away; a prompt that named it stays on its tile. These buttons act at once, without Save.");
    }
    h3(L"Phone");
    hint(L"Serves this deck as a phone-sized page: the same tiles, usage bars and account moves, plus the terminals themselves. It listens on the Tailscale interface only \x2014 not the house LAN, never the internet \x2014 and the token in the link guards it anyway. The sessions stay on this PC; the phone is a second view of them.");
    checkField(L"Serve the phone view", "set-phone-on");
    numField(L"Port", { { "set-phone-port", L"", nullptr } });
    selectField(L"Listen on", "set-phone-bind");
    { gap(); fieldLabel(L"Link", 19, bw); float rx = bx + bw; rx -= smallBtn("phone-newtoken", L"new token", rx, y, true, true) + 4; smallBtn("phone-copy", L"copy", rx, y, false, true); y += 19; }
    if (!m.edits["set-phone-url"].text.empty()) textarea("set-phone-url", 0, L"");
    hint(m.phoneState);
    if (!m.phoneAssets.empty()) hint(m.phoneAssets, Rgba::hex(0xf87171));
    { gap(); fieldLabel(L"Pages on the phone", lhF, bw); y += lhF; }
    textarea("set-phone-pages", 3, L"Report = C:\\Users\\you\\report.html");
    hint(L"One per line, Label = full path of an .html file. Each becomes a button in the phone's top bar that opens the file as it is on this PC now (and any .html file beside it that the page links to). For self-contained pages, like a report a scheduled job rewrites.");
    endSec();                                            // (the last line is no group's: it shows whatever is folded)
    if (!m.about.empty()) hint(m.about);                 // index.html #set-about: the number and the build (release 41)
    y += 14;
  };
  // measure, then paint. The panel is as high as its room in every layout (0.9.11): a heading or a tab that is clicked
  // stays under the pointer, whatever its group's length.
  auto measure = [&] {
    m.where.clear(); m.whereGroup.clear(); m.groupCount.clear(); m.groups.clear();
    m.findAll.clear(); findN = 0;
    paint = false; muted = false; cur.clear(); y = 0; draw = false; body();
    return y;
  };
  float content = measure();
  // (tabs / list: a chosen group this panel does not have - a name kept from another deck - is the first one instead)
  if (!fold && !m.groups.empty() && std::find(m.groups.begin(), m.groups.end(), sel) == m.groups.end()) { sel = m.groups[0]; content = measure(); }
  if (!fold) m.group = sel;
  // ---- Find a setting: which of the words the measuring pass kept hold what is typed; and, when the words changed or
  // Enter stepped, the one to go to - its group opened (fold) or put on the page (tabs, list), 120 px under the head
  {
    std::wstring q = m.find.text;
    for (wchar_t& ch : q) ch = (wchar_t)towlower(ch);
    while (!q.empty() && q.back() == L' ') q.pop_back();
    while (!q.empty() && q.front() == L' ') q.erase(q.begin());
    if (q != m.findFor) { m.findFor = q; m.findAt = 0; m.findGo = !q.empty(); }
    const auto hitsOf = [&] { std::vector<int> h; if (!q.empty()) for (size_t i = 0; i < m.findAll.size(); i++) if (m.findAll[i].text.find(q) != std::wstring::npos) h.push_back((int)i); return h; };
    std::vector<int> hits = hitsOf();
    const int nh = (int)hits.size();
    m.findAt = nh ? ((m.findAt % nh) + nh) % nh : 0;
    if (m.findGo && nh) {
      const std::string grp = m.findAll[(size_t)hits[(size_t)m.findAt]].group;
      bool again = false;
      if (fold) { if (!grp.empty() && !m.secOpen.count(grp)) { m.secOpen.insert(grp); again = true; } }
      else if (!grp.empty() && grp != sel) { sel = grp; m.group = sel; again = true; }
      if (again) { content = measure(); hits = hitsOf(); }
      if ((size_t)m.findAt < hits.size()) { const float fy = m.findAll[(size_t)hits[(size_t)m.findAt]].y; if (fy >= 0) m.scroll = std::max(0.f, fy - 120); }
    }
    m.findGo = false;
    m.findHits = (int)hits.size();
    m.findGroup = (size_t)m.findAt < hits.size() ? m.findAll[(size_t)hits[(size_t)m.findAt]].group : std::string();
    findLit.assign(m.findAll.size(), 0);
    for (size_t k = 0; k < hits.size(); k++) findLit[(size_t)hits[k]] = (int)k == m.findAt ? 2 : 1;
  }
  if (!m.pendingScroll.empty()) {                        // a test's `sscroll` whose control was in a closed group: it is laid out now
    const auto it = m.where.find(m.pendingScroll); if (it != m.where.end()) m.scroll = std::max(0.f, it->second - 120);
    m.pendingScroll.clear();
  }
  // the tabs: the names in rows under the head, as many rows as the panel's width needs
  std::vector<RectF> tabR; float tabsH = 0;
  if (tabs) {
    float tx = X + 10, ty = 0;
    for (const std::string& n : m.groups) {
      const float w = std::ceil(p.tw(W(n), ff)) + 20;
      if (tx + w > X + Wd - 10 && tx > X + 10) { tx = X + 10; ty += 26; }
      tabR.push_back(RectF(tx, ty, w, 26)); tx += w + 2;
    }
    tabsH = ty + 26 + 3;
  }
  const float head = headH + tabsH;
  if (side) content = std::max(content, m.groups.size() * 26.f + 16);
  const float h = maxH, top = bottom - h;
  const RectF box = p.snap(RectF(X, top, Wd, h));
  view = RectF(X, top + head, Wd, h - head);
  m.headH = head;
  m.contentH = content; m.scroll = std::max(0.f, std::min(std::max(0.f, content - view.h), m.scroll));
  shadow(g, RectF(box.x, box.y, box.w, 8), -8, 30, 0.667f);
  p.fill(box, Rgba::hex(0x141414)); p.fill(RectF(box.x, box.y, box.w, 1), Rgba::hex(0x2a2a2a));
  // .panel-head
  {
    const float hy = top + 1 + 8;
    p.tb(L"Settings", X + 14, hy + (24 - p.LN(14)) / 2 + p.baseIn(p.LN(14), 14), 120, p.F(14), kFg, Align::Left, false);
    // the layout's own button (0.9.11): the menu a right-click on the Settings button opens
    const std::wstring lb = L"Layout \x25BE";
    const RectF layR(X + 14 + std::ceil(p.tw(L"Settings", p.F(14))) + 12, hy + 3, p.tw(lb, p.F(11)) + 14 + 2, 19);
    obtn(p, layR, lb, p.F(11), st.hoverPart == "set-btn" && st.hover == "layout", false);
    oz(m.zones, "set-btn", "layout", layR, L"How Settings shows its groups: folding sections, tabs along the top, or a list on the left. Kept on this computer. A right-click on the Settings button opens the same menu.");
    const float sw = p.tw(L"Save", p.F(12.5f, 600)) + 24 + 2, cw = p.tw(L"Cancel", ff) + 24 + 2;
    const RectF save(X + Wd - 12 - sw, hy, sw, 24), cancel(save.x - 8 - cw, hy, cw, 24);
    const bool sh = st.hoverPart == "set-btn" && st.hover == "save", ch = st.hoverPart == "set-btn" && st.hover == "cancel";
    p.fill(save, sh ? Rgba::hex(0xffffff) : Rgba::hex(0xf0f0f0)); p.tIn(L"Save", save, p.F(12.5f, 600), Rgba::hex(0x111111));
    p.fill(cancel, ch ? Rgba::hex(0x303030) : kBtn); p.border(cancel, kBtnBorder); p.tIn(L"Cancel", cancel, ff, kFg);
    oz(m.zones, "set-btn", "save", save); oz(m.zones, "set-btn", "cancel", cancel);
    // 0.9.14: Find a setting - a box after the Layout button (where the head has room for one), and beside it which
    // hit is the one gone to and how many there are
    float statusL = layR.r() + 8;
    {
      const float fx = layR.r() + 10, room = cancel.x - 10 - fx;
      if (room >= 110) {
        const RectF fr(fx, hy + 1, std::min(170.f, room), 22);
        const bool foc = st.focusEdit == &m.find;
        if (foc) p.border(RectF(fr.x - 1, fr.y - 1, fr.w + 2, fr.h + 2), Rgba::hex(0x555555));
        p.fill(fr, Rgba::hex(0x0f0f0f)); p.border(fr, Rgba::hex(0x333333));
        m.find.placeholder = L"Find a setting";
        m.find.draw(g, RectF(fr.x + 7, fr.y + 1, fr.w - 14, fr.h - 2), p.F(11.5f), kFg, Rgba::hex(0x757575), foc, st.blinkOn);
        oz(m.zones, "edit", "set:find", fr, L"Type a word: Settings goes to the first row that has it. Enter: the next one. Shift+Enter: the one before. Esc: clear.");
        statusL = fr.r() + 8;
        if (!m.findFor.empty()) {
          const std::wstring said = m.findHits ? std::to_wstring(m.findAt + 1) + L" of " + std::to_wstring(m.findHits) : std::wstring(L"no match");
          const float w = std::ceil(p.tw(said, hf));
          if (statusL + w < cancel.x - 8) { p.tb(said, statusL, hy + (24 - p.LN(11.5f)) / 2 + p.baseIn(p.LN(11.5f), 11.5f), w + 2, hf, hintC, Align::Left, false); statusL += w + 8; }
        }
      }
    }
    if (!m.status.empty()) { const float stw = std::max(0.f, std::min(260.f, cancel.x - 8 - statusL)); p.tb(m.status, cancel.x - 8 - stw, hy + (24 - p.LN(11.5f)) / 2 + p.baseIn(p.LN(11.5f), 11.5f), stw, hf, hintC, Align::Right, true); }
  }
  // the tabs (css of the sketch the user chose from, 2026-12-27): the chosen one white with a blue line under it
  if (tabs) {
    for (size_t i = 0; i < tabR.size() && i < m.groups.size(); i++) {
      const std::string& n = m.groups[i]; const RectF r(tabR[i].x, top + headH + tabR[i].y, tabR[i].w, tabR[i].h);
      const bool on = n == sel, hot = st.hoverPart == "set-tab" && st.hover == n;
      p.tIn(W(n), r, ff, on ? Rgba::hex(0xffffff) : hot ? Rgba::hex(0xd0d0d0) : Rgba::hex(0x8c8c8c));
      if (on) p.fill(RectF(r.x + 6, r.b() - 2, r.w - 12, 2), Rgba::hex(0x0075ff));
      oz(m.zones, "set-tab", n, r);
      if (r.y >= box.y && r.b() <= box.b()) oz(m.boxes, "tab", n + (on ? ":on" : ""), r);
    }
    p.fill(RectF(X, top + head - 1, Wd, 1), Rgba::hex(0x2a2a2a));
  }
  // the list: the names in a column of its own, which does not scroll; the chosen one lit, each with its count
  if (side) {
    p.fill(RectF(X + sideW, view.y, 1, view.h), Rgba::hex(0x2a2a2a));
    float sy = view.y + 8;
    for (const std::string& n : m.groups) {
      const RectF r(X, sy, sideW, 26);
      const bool on = n == sel, hot = st.hoverPart == "set-side" && st.hover == n;
      if (on) { p.fill(r, Rgba::hex(0x1f1f1f)); p.fill(RectF(X, sy, 2, 26), Rgba::hex(0x0075ff)); }
      else if (hot) p.fill(r, Rgba::hex(0x1a1a1a));
      const std::wstring c = std::to_wstring(m.groupCount[n]); const float cw = std::ceil(p.tw(c, p.F(11)));
      p.tb(W(n), X + 14, sy + (26 - lhF) / 2 + p.baseIn(lhF, 12.5f), sideW - 14 - cw - 16, ff, on ? kFg : hot ? Rgba::hex(0xd0d0d0) : Rgba::hex(0x8c8c8c), Align::Left, true);
      p.tb(c, X + sideW - 10 - cw, sy + (26 - p.LN(11)) / 2 + p.baseIn(p.LN(11), 11), cw + 2, p.F(11), Rgba::hex(0x6a6a6a), Align::Left, false);
      oz(m.zones, "set-side", n, r);
      oz(m.boxes, "side", n + (on ? ":on" : ""), r);
      sy += 26;
    }
  }
  g.pushClip(view);
  if (st.texts) st.texts->begin("settings", view, m.scroll);   // the panel's text is selectable (textsel.hpp, A15)
  findN = 0;
  paint = true; muted = false; cur.clear(); y = view.y - m.scroll; draw = true; body();
  if (st.texts) st.texts->end();
  g.popClip();
  m.box = box;
}
