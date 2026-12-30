// windows/src/ui.hpp — what the views share: the view state and the sidebar's interface.
//
// The deck's snapshot (`meta`, main.js collectMeta) is kept as JSON and read by field name, the same
// names renderer/js/** reads, so a view here is checked against the JS line by line. Nothing in a view
// talks to the socket: a click comes back from hitTest() as a Hit and app.cpp turns it into a call.
#pragma once
#include "gfx.hpp"
#include "edit.hpp"
#include "../../core/third_party/nlohmann/json.hpp"
#include "../../core/deck/edition.hpp"               // the private edition or the public build (deck::edition::kPublic)
#include <string>
#include <vector>
#include <map>
#include <set>
#include <memory>

namespace deck { namespace ui {

// The order in which the sidebar's bottom-row icons LEAVE when the row is too narrow for them (they go into the "..."
// menu, sidebar.cpp tools()). 2026-12-08: "an order of which icons to hide when the pane is made smaller; it
// doesn't change its order in the pane, but it is the order in which they disappear". The row's own order is never
// touched. This PC keeps the order as short words (config.json `toolHideOrder`); Settings -> Tiles has the list with
// its up / down buttons. Listed here in the default order: the first goes first. Collapse, settings and "..." never go.
struct ToolHideName { const char* id; const char* word; const wchar_t* label; };
inline const std::vector<ToolHideName>& toolHideNames() {
  static const std::vector<ToolHideName> v = { { "sendmany-btn", "send", L"Send to sessions" }, { "moveall-btn", "move", L"Move sessions" },
    { "drive-btn", "drive", L"Who drives the size" }, { "restart-btn", "restart", L"Restart when quiet" }, { "groups-btn", "groups", L"Groups" },
    { "msgs-btn", "messages", L"Messages" }, { "bars-btn", "bars", L"Usage bars" }, { "search-btn", "search", L"Search" } };
  return v;
}
// every icon exactly once: the ones given first, in their order (unknown names and repeats dropped), then the rest in the default order
inline std::vector<std::string> toolHideClean(const std::vector<std::string>& given) {
  std::vector<std::string> out;
  auto have = [&](const std::string& id) { for (const std::string& o : out) if (o == id) return true; return false; };
  for (const std::string& g0 : given) {
    std::string g; for (char c : g0) g += (char)(c >= 'A' && c <= 'Z' ? c + 32 : c);
    for (const ToolHideName& n : toolHideNames()) {
      const std::string id = n.id, bare = id.substr(0, id.size() - 4);   // "sendmany-btn" -> "sendmany"
      if ((g == n.word || g == id || g == bare) && !have(id)) out.push_back(id);
    }
  }
  for (const ToolHideName& n : toolHideNames()) if (!have(n.id)) out.push_back(n.id);
  return out;
}
// "send, move drive;restart" -> the cleaned ids (words are split on anything that is not a letter or '-')
inline std::vector<std::string> toolHideFromText(const std::string& text) {
  std::vector<std::string> words; std::string w;
  for (char c : text + " ") {
    const bool in = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '-';
    if (in) w += c; else if (!w.empty()) { words.push_back(w); w.clear(); }
  }
  return toolHideClean(words);
}
inline std::vector<std::string> toolHideWords(const std::vector<std::string>& ids) {
  std::vector<std::string> out;
  for (const std::string& id : toolHideClean(ids)) for (const ToolHideName& n : toolHideNames()) if (id == n.id) out.push_back(n.word);
  return out;
}
inline std::string toolHideText(const std::vector<std::string>& ids) {
  std::string s; for (const std::string& w : toolHideWords(ids)) { if (!s.empty()) s += ", "; s += w; }
  return s;
}
// one step up (-1) or down (+1) in the list; false = it is at that end already, or not an icon of the list
inline bool toolHideMove(std::vector<std::string>& ids, const std::string& id, int by) {
  ids = toolHideClean(ids);
  for (size_t i = 0; i < ids.size(); i++) if (ids[i] == id) {
    const long j = (long)i + (by < 0 ? -1 : 1);
    if (j < 0 || j >= (long)ids.size()) return false;
    std::swap(ids[i], ids[(size_t)j]);
    return true;
  }
  return false;
}

using json = nlohmann::json;

// ---- who drives the size: the two sets of words a deck may speak (core/PROTOCOL.md "Who drives the size")
// An OLD deck (origin/main today): meta.settings.driver is auto | phone | desk, and the button cycles them.
// A NEW deck (branch native-remote-server, the driver as a CLAIM; not merged at the time of writing): it is
// auto | office | phone | remote, every tile carries `sizeBy`, and meta carries `remoteDesk` ({ name } or null).
// Told apart by what the meta itself says, so the exe works with either: any one of those three marks = new.
// (All three are on every meta a new deck sends, so nothing has to be remembered between metas.)
inline bool newDriverWords(const json& meta) {
  if (!meta.is_object()) return false;
  if (meta.contains("remoteDesk")) return true;
  auto s = meta.find("settings");
  if (s != meta.end() && s->is_object()) { auto d = s->find("driver"); if (d != s->end() && d->is_string()) { const std::string v = d->get<std::string>(); if (v == "office" || v == "remote") return true; } }
  auto t = meta.find("tiles");
  if (t != meta.end() && t->is_array()) for (const auto& x : *t) if (x.is_object() && x.contains("sizeBy")) return true;
  return false;
}
// 80-sidebar.js driverMode (the branch): one of the four words; 'desk' (the word before the claim) reads as 'office'
inline std::string driverMode(const std::string& v) { return v == "desk" ? "office" : (v == "auto" || v == "office" || v == "phone" || v == "remote") ? v : "auto"; }
// the name the connected remote desk gave (meta.remoteDesk.name), '' when none
inline std::string remoteDeskName(const json& meta) {
  if (!meta.is_object()) return "";
  auto r = meta.find("remoteDesk"); if (r == meta.end() || !r->is_object()) return "";
  auto n = r->find("name"); return n != r->end() && n->is_string() ? n->get<std::string>() : "";
}
// The computer whose deck a REMOTE desk's restart acts on (meta.pc, UTF-8, at most 24 characters; a deck of an earlier
// build sends none): every place that offers the restart there says whose it is (2026-12-23: at home he meant to
// restart the desk and armed the office deck's restart; nothing said it was not the desk's). "" on the deck's own window.
inline std::string restartPcName(const json& meta, bool officeScreen) {
  if (officeScreen || !meta.is_object()) return "";
  auto p = meta.find("pc"); if (p == meta.end() || !p->is_string()) return "";
  const std::string n = p->get<std::string>();
  size_t chars = 0, at = 0;
  for (; at < n.size(); at++) if ((static_cast<unsigned char>(n[at]) & 0xC0) != 0x80 && ++chars > 24) break;
  return at < n.size() ? n.substr(0, at) + "\xE2\x80\xA6" : n;
}
// "the deck" on its own window; on a remote desk "the deck on <computer>", or "the deck this desk shows" with no name
inline std::string restartDeckWords(const json& meta, bool officeScreen) {
  if (officeScreen) return "the deck";
  const std::string n = restartPcName(meta, false);
  return n.empty() ? "the deck this desk shows" : "the deck on " + n;
}
// The strip on a remote desk: its first line (whose restart this is), its last line (how the desk itself is
// restarted) and the confirm button, which names the computer (`named` false: "there", for a name the strip has no
// room for). "" / the plain label on the deck's own window. UTF-8.
inline std::string restartWhere(const json& meta, bool officeScreen) { return officeScreen ? std::string() : "This restarts " + restartDeckWords(meta, false) + ", not this desk."; }
inline std::string restartSelf(bool officeScreen) { return officeScreen ? "" : "This desk alone: close it and open it again."; }
inline std::string restartStopLabel(const json& meta, bool officeScreen, int n, bool named = true) {
  const std::string pc = restartPcName(meta, officeScreen), k = std::to_string(n);
  if (officeScreen) return "Stop " + k + " and restart";
  return named && !pc.empty() ? "Stop " + k + " on " + pc + " and restart" : "Stop " + k + " there and restart";
}

// Where a tooltip goes, in screen pixels: under the pointer and clear of the cursor (`under` px below it), as a page's
// title="" tip. A tip that would leave the monitor's WORK AREA there goes above the pointer (its bottom edge `above`
// px over it), and one that would pass a side is moved in. 2026-12-23: on a maximized window the tips of the
// sidebar's bottom icon row were put where the taskbar is, and showed under it or not at all. (w, h): the tip's size;
// (wl, wt, wr, wb): the work area. With no room above either, it is kept inside the area (over the pointer if need be).
struct TipAt { int x = 0, y = 0; bool above = false; };
inline TipAt tipPlace(int px, int py, int w, int h, int under, int above, int wl, int wt, int wr, int wb) {
  TipAt a; a.x = px; a.y = py + under;
  if (a.y + h > wb) {
    const int up = py - above - h;
    if (up >= wt) { a.y = up; a.above = true; } else a.y = wb - h > wt ? wb - h : wt;
  }
  if (a.x + w > wr) a.x = wr - w;
  if (a.x < wl) a.x = wl;
  return a;
}

// 30-tiles.js pauseWords: a tile's pause as its second line says it (UTF-8), "" when it has none. "‖ pausing" /
// "‖ paused", ", resume queued" / " until restart", "resuming", or "resume queued" (a Resume picked on a tile that was
// not paused, 2026-12-01). The mark stays until the session gets another
// prompt (lib/pause.js; 2026-11-24) - the deck's own PAUSE, a pasted one and a typed one alike; a remote draws
// it from the office deck's meta.pause.
inline std::string pauseWords(const json& t) {
  if (!t.is_object()) return "";
  auto ex = t.find("exited"); if (ex != t.end() && ex->is_boolean() && ex->get<bool>()) return "";
  auto p = t.find("pause"); if (p == t.end() || !p->is_object()) return "";
  auto s = p->find("state"); const std::string st = s != p->end() && s->is_string() ? s->get<std::string>() : "";
  if (st == "resuming") return "resuming";
  { auto b = p->find("by"); if (b != p->end() && b->is_string() && b->get<std::string>() == "resume") return "resume queued"; }   // Resume picked on a tile not paused
  auto flag = [&](const char* k) { auto f = p->find(k); return f != p->end() && f->is_boolean() && f->get<bool>(); };
  return "\xe2\x80\x96 " + st + (flag("want") ? ", resume queued" : flag("untilRestart") ? " until restart" : "");
}
// 30-tiles.js pauseTipOf: what the deck did, when the pointer rests on the pause mark (UTF-8; "" = the tile has no mark).
// The reasons' words are PAUSE_KINDS' `for` (lib/pause.js KINDS: deck, pc, account, wifi; anything else reads as deck).
inline std::string pauseTip(const json& t) {
  if (pauseWords(t).empty()) return "";
  const json& p = t["pause"];
  auto sv = [&](const char* k) { auto f = p.find(k); return f != p.end() && f->is_string() ? f->get<std::string>() : std::string(); };
  if (sv("state") == "resuming") return "the deck typed RESUME; plain again once that turn ends";
  const std::string k = sv("kind");
  const std::string why = k == "pc" ? "a PC restart" : k == "account" ? "an account switch" : k == "wifi" ? "a Wi-Fi drop" : "a deck restart";
  if (sv("by") == "resume") return "Resume picked (not paused): the RESUME for " + why + " goes when its turn ends";
  return (sv("by") == "prompt" ? std::string("a PAUSE prompt was sent to this session") : "paused by the deck for " + why) + "; the mark goes with the next prompt it gets (RESUME or any other)";
}
// 30-tiles.js: the state line's own title (line 3, where the conversation stands): what it is, then the line in full. `busy` =
// a turn is running (mid-turn the session's own words are "Working on").
inline std::string stateLineTip(const json& state, bool busy) {
  if (!state.is_object()) return "";
  auto sv = [&](const char* k) { auto f = state.find(k); return f != state.end() && f->is_string() ? f->get<std::string>() : std::string(); };
  const std::string text = sv("text"), from = sv("from");
  if (text.empty()) return "";
  auto nf = state.find("needsYou"); const bool needs = nf != state.end() && nf->is_boolean() && nf->get<bool>();
  const bool working = busy && from == "latest";
  return std::string(needs ? "Needs you" : from == "waiting" ? "Waiting on" : from == "recap" ? "Recap" : working ? "Working on" : "Last message") + ": " + text;
}

struct TextLayer;                        // textsel.hpp: the text the panels draw, selectable (parity row A15)
// renderer/js/00-state.js `state`, the parts a native view needs
struct State {
  std::string selected;                 // the selected tile id ('' = none)
  std::set<std::string> shown;          // tiles placed in a pane of THIS window
  std::string hover;                    // tile id under the mouse
  std::string hoverPart;                // the Hit.kind under the mouse (buttons light up)
  std::string hoverArg;                 // its Hit.arg (which button of a row)
  std::string pickFrom;                 // connect-picking (30-tiles.js connectPick): the tile it started from ('' = not picking)
  std::set<std::string> pickOk;         // ...and the tiles a click may connect it with (lit); every other tile is dimmed
  std::string pressed;                  // Hit.kind+id held down
  bool sidebarOpen = true;
  float sidebarWidth = 300;             // css: #sidebar width (dragged with the resizer)
  float scroll = 0;                     // the tile list's scroll offset, px
  bool showBars = true;                 // #bars-btn
  bool showMsgs = true;                 // #msgs-btn
  bool grouped = false;                 // #groups-btn
  std::set<std::string> collapsedGroups;
  std::string search;                   // #search-input ('' = no filter)
  bool searchOpen = false;
  bool focusInTerminal = false;         // 85-focus.js: false = the sidebar has the keys
  int windowIndex = 0;                  // this window's index (R5: tiles mark the window that holds them)
  long long clockSkew = 0;              // local now - meta.now at arrival, so ages keep ticking between metas
  bool connected = true;                // remote mode: the socket is up
  std::string notice;                   // a banner over the panes ("The deck is away — reconnecting…")
  std::string noticeDetail;

  // ---- what the Electron tile keeps in the DOM or in state.confirm (30-tiles.js)
  // state.confirm[tileId] = { kind: move | refresh | close | hold, account?, browser? }: the selected tile's
  // action row asks its question in place. browser: -1 = not said, 0 = off, 1 = on (the right-click variants).
  struct Confirm { std::string kind, account; int browser = -1; int remote = -1; };   // remote: -1 = as it is, 0 / 1 = without / with remote control (2026-12-17)
  std::map<std::string, Confirm> confirm;
  std::string renaming;                 // the tile whose title is an <input class="rename"> ('' = none)
  EditBox* renameEdit = nullptr;
  EditBox* searchEdit = nullptr;        // #search-input
  struct HoldForm* hold = nullptr;      // the Special prompt form of the tile in confirm kind `hold`
  EditBox* focusEdit = nullptr;         // the text field that has the caret (nullptr = none)
  bool blinkOn = true;                  // the caret's phase
  std::string dragging;                 // .tile.dragging: the tile being dragged (drawn at 45 %)
  std::string dropMark;                 // .tile.drop-before / .drop-after: the pinned tile the reorder would land at
  bool dropBefore = false;
  float mouseX = -1, mouseY = -1;       // the pointer, for the pin's corner zone (.t-pin-zone:hover + .t-pin)
  bool restartConfirming = false;       // 82-restart.js nowConfirmUntil: "Now" reads "Stop n and restart"
  bool asksFocus = false;               // the asks tile is the selection (49-asks.js)
  std::string asksPick;                 // the row picked in it (a session id, or __recent): .at-row.picked
  float toolsWidth = 0;                 // > 0: the tool row keeps this width (Settings widens the sidebar, the buttons stay put)
  std::vector<std::string> toolHide;    // the order in which the tool row's icons leave for "..." (ids); empty = the default (toolHideClean)
  int elsewhereCount = -1, pastCount = -1;   // "Elsewhere [n]" / "Past [n]" (45-elsewhere.js badges); -1 = not asked yet
  // LOCAL mode with the Claude launch switched off (core/deck DeckOptions::allowClaude — the core/host side's
  // switch, read by the shell, never set by it): what that deck then refuses — starting a Claude session, moving
  // sessions between accounts — is drawn the way the Electron UI draws a thing with nothing behind it (the 40 % of
  // `.pull-btn.none`, the faint icon of a tool that is off) with a tooltip that says why, instead of a live button
  // that answers with an error. Everything else the core deck answers (Elsewhere, Past, restart when quiet,
  // special prompts, triggers, sleep / wake) is live in local mode as it is on a remote deck.
  bool claudeOff = false;
  // REMOTE mode (2026-11-18): "it only shows one place" is a rule of ONE box. A remote is another box: no
  // tile is drawn as living in another window (no outlined glyph, no dimmed title), whatever `inWindow` says.
  bool ownLayoutOnly = false;
  // the kind of screen this window is in the driver claim's words (80-sidebar.js DRIVE_ME): false = a remote desk
  // ('remote'), true = the local deck's own window ('office'). Only read when the deck speaks those words.
  bool officeScreen = false;
  std::string shellName;                // state.platform.shellName: what an untitled terminal tile is called ('' = PowerShell)
  // css body.anim-on (meta.settings.animations !== false): the pulses, the hue drift and the turning icon run. Off =
  // the css's static variants. animMs is the ONE clock they all read: the app ticks it only while something that
  // animates is on screen, and a frame never reads the time itself (so a frame can be drawn twice and be the same).
  bool animOn = false;
  double animMs = 0;
  // css TRANSITIONS (not keyframe animations): the pin's 120 ms fade, a usage bar's 400 ms width ease, the group
  // chevron's 120 ms turn (and, in the app, the Settings panel's 160 ms rise). transMs is their clock: the app sets
  // it once per frame while transOn; false = every one of them jumps to its end state (Settings -> Animations off,
  // every test run that does not set the clock itself, the sidebar shot harness).
  bool transOn = false;
  double transMs = 0;
  // the app's record of the text its panels draw (textsel.hpp): a panel's painter adds what it draws between begin() and
  // end(); the sidebar's own tiles never do (they are not selectable, as in the Electron deck). nullptr = nothing recorded
  TextLayer* texts = nullptr;
};

// a zone of an overlay (a menu row, a popup's control): what a click there is
struct OZone { RectF rect; std::string kind, id, arg; std::wstring tip; };

// The Special prompt form (30-tiles.js renderHoldForm): a message plus a kind — next turn, at a time,
// recurring, triggered. The fields are text boxes holding what the <input>s hold: `time` "YYYY-MM-DD HH:MM"
// (datetime-local), `from` / `to` "HH:MM" (type=time), `every` a number of minutes.
struct HoldForm {
  std::string tile, kind = "next";
  EditBox text, time, every, from, to, trig;
  std::wstring err;
  struct Pick { std::wstring label; long long ms; };
  std::vector<Pick> picks;
  // The two popups the boxes open, drawn over everything (overlays.hpp drawHoldPop): 1 = the time box's calendar
  // (Chromium's date picker: the icon, or Alt+Down), 2 = the trigger box's list of known triggers (its <datalist>,
  // dropped from the box while it has the focus, narrowed by what is typed).
  int pop = 0;
  RectF timeBox, trigBox;              // where the painter last drew the two boxes: the popups hang from them
  int calY = 0, calM = 0;              // the month the calendar shows (calM 0..11)
  std::vector<std::string> trigList;   // the known triggers, narrowed (the painter fills it)
  int trigIndex = -1;                  // the highlighted row (arrow keys); -1 = none
  bool trigHidden = false;             // Esc put the list away until the next keystroke
  RectF popBox; std::vector<OZone> popZones;
};
void drawHoldPop(Gfx& g, const json& meta, const State& st, HoldForm& f, float viewW, float viewH);

// ---- overlays: small things drawn over the window, each a model the app fills and a painter in sidebar.cpp
// 35-groups.js showCtxMenu / promptInline (css .ctx-menu)
// sub: a submenu (35-groups.js `sub`): hovering its row a moment, a click, Right or Enter opens it as a panel beside the row,
// the menu it came from STAYS (2026-12-07); Left closes the deepest panel
struct MenuItem { std::wstring label; bool sep = false, checked = false, dim = false; std::function<void()> run; std::vector<MenuItem> sub;
  std::string icon; bool iconOff = false; Rgba iconColor;   // a sidebar tool icon before the label (the "..." menu); its colour
  std::wstring tip;                                         // 35-groups.js `title`: what the row does, shown when the pointer rests on it ('' = none)
};
struct CtxMenu {
  bool open = false, prompt = false;    // prompt: the menu is one text box (promptInline)
  float x = 0, y = 0;                   // where it was asked for (the click), before clamping to the window
  std::vector<MenuItem> items;
  int hover = -1;                       // the lit row: under the pointer, or walked to with the arrows
  int hover2 = -1;                      // a second lit row (a parent panel: the open row AND the row under the pointer)
  float anchorL = -1;                   // the left edge of the panel this one opened from (no room on the right: it opens to the left of it)
  // a parent panel, still on screen: where it was asked, its rows, the row whose submenu is open (hover), the row under the pointer (hot);
  // box and rows are what the painter drew last
  struct Level { float x = 0, y = 0; std::vector<MenuItem> items; int hover = -1, hot = -1; RectF box; std::vector<RectF> rows; };
  std::vector<Level> parents;           // the menus a submenu came from, shallowest first (Left closes the deepest panel, going back to the last)
  EditBox input; std::function<void(const std::wstring&)> onDone;
  bool allowEmpty = false;              // the prompt's Enter on an empty box still answers (35-groups.js promptInline opts.allowEmpty)
  std::string owner;                    // 'groups' = the groups button's menu (the button closes its own menu)
  RectF box; std::vector<RectF> rows;   // filled by the painter (rows[i] is empty for a separator)
  int itemAt(float px, float py) const { for (size_t i = 0; i < rows.size(); i++) if (rows[i].w > 0 && rows[i].has(px, py)) return (int)i; return -1; }
};
void drawCtxMenu(Gfx& g, const json& meta, const State& st, CtxMenu& m, float viewW, float viewH);

// 88-palette.js (css .palette): the filtered commands, the selected one, the list's scroll
struct PalItem { std::string group; std::wstring label, hint; std::function<void()> run; };
struct Palette {
  bool open = false; EditBox input; std::vector<PalItem> items; int index = 0; float scroll = 0;
  RectF box; std::vector<RectF> rows;   // filled by the painter (rows[i]: the visible part of item i)
};
void drawPalette(Gfx& g, const json& meta, const State& st, Palette& m, float viewW, float viewH);

// 48-cloud.js openCloudDialog (css .cloud-dlg-back / .cloud-dlg): "New cloud session": the task (its first prompt),
// the folder, Start / Cancel. The app fills the texts and acts on the zones; the painter writes back where things are.
struct CloudDlg {
  bool open = false, starting = false;
  std::string account, label, email;    // the account it is for (state.accounts)
  EditBox task, folder; std::wstring err;
  std::string hover;                    // cdlg-go | cdlg-cancel under the pointer
  RectF box; std::vector<OZone> zones;  // edit cdlg-task / cdlg-folder, cdlg-go, cdlg-cancel
};
void drawCloudDlg(Gfx& g, const json& meta, const State& st, CloudDlg& m, float viewW, float viewH);

// Settings' colour boxes (`<input type=color>`): the picker Chromium opens for one on Windows - a popup under the box
// with a saturation / value square, the current colour, a hue strip and the value as hex. Changes apply as they are
// made (the input event); a click outside or Enter keeps them, Esc puts the colour back. Chromium's eyedropper and
// its RGB / HSL formats are not drawn (PARITY.md "Controls: colour boxes").
struct ColorPick {
  bool open = false; std::string key, before;   // the box it is for (sset.colors), its value when opened
  float h = 0, s = 0, v = 0;                    // hue 0..360, saturation and value 0..1
  int drag = 0;                                 // 1 = the square, 2 = the hue strip
  EditBox hex; RectF anchor, box, sv, hue; std::vector<OZone> zones;
};
void drawColorPick(Gfx& g, const json& meta, const State& st, ColorPick& m, float viewW, float viewH);
// hue 0..360, s / v 0..1 <-> 0xRRGGBB
inline unsigned hsvToRgb(float h, float s, float v) {
  h = std::fmod(std::fmax(0.f, h), 360.f) / 60.f; const int i = (int)h; const float f = h - i;
  const float p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f));
  float r = v, g = t, b = p;
  switch (i) { case 1: r = q; g = v; b = p; break; case 2: r = p; g = v; b = t; break; case 3: r = p; g = q; b = v; break; case 4: r = t; g = p; b = v; break; case 5: r = v; g = p; b = q; break; default: break; }
  auto c = [](float x) { return (unsigned)std::lround(std::fmin(1.f, std::fmax(0.f, x)) * 255); };
  return (c(r) << 16) | (c(g) << 8) | c(b);
}
inline void rgbToHsv(unsigned rgb, float& h, float& s, float& v) {
  const float r = ((rgb >> 16) & 255) / 255.f, g = ((rgb >> 8) & 255) / 255.f, b = (rgb & 255) / 255.f;
  const float mx = std::fmax(r, std::fmax(g, b)), mn = std::fmin(r, std::fmin(g, b)), d = mx - mn;
  v = mx; s = mx > 0 ? d / mx : 0;
  if (d <= 0) return;                           // grey: the hue stays what it was
  if (mx == r) h = 60 * std::fmod((g - b) / d + 6, 6.f); else if (mx == g) h = 60 * ((b - r) / d + 2); else h = 60 * ((r - g) / d + 4);
}

// THE COLOURS OF EACH KIND OF AGENT, one table for every place that shows one: its tile and the tile's label, the pane's
// name, the New terminal squares, the rows of Elsewhere and Past (2026-12-17: "can they get the same colors as the
// tiles in the left panel"). `kind` is a tile's or a row's kind; "" and "cloud" are Claude's. A shell has none of these.
// Balanced 2026-12-17 (the user, ask page r43): one lightness and one strength per column, each agent its own hue, white on every
// square and hover at 4.5 to 1 or more. Change a value here and the others of its column with it.
struct Tone { unsigned label, rest, hover, sel, selBorder, square, squareHover; };
inline Tone toneOf(const std::string& kind) {
  if (kind == "agy") return { 0x92b5ef, 0x15181d, 0x191d23, 0x1e232c, 0xafbdd5, 0x3363bc, 0x4071cb };
  if (kind == "codex") return { 0xbfa6dc, 0x19171c, 0x1d1b22, 0x24212b, 0xc0b7d1, 0x794ec7, 0x865ed4 };
  if (kind == "grok") return { 0x9dcfc8, 0x121a18, 0x151f1d, 0x192624, 0xa2c5bf, 0x097773, 0x168581 };   // teal: Grok's own choice (asked 2026-12-17; its second was rose, square #7a2e4a)
  return { 0xd5a58d, 0x1c1613, 0x221b17, 0x2a211b, 0xd1b6a7, 0xac5233, 0xb75d3d };
}

// 45-elsewhere.js / 47-past.js (css #pull-menu): the rows shown, the one asking "bring it here?", the Past filter
struct PullRow { std::wstring label, title, status; bool busy = false, cloud = false; std::string kind; };
struct PullMenu {
  bool open = false; std::string which;             // elsewhere | past
  std::vector<PullRow> rows; int confirm = -1, hover = -1; float scroll = 0, contentH = 0;
  EditBox filter; std::wstring note, empty, question, yesLabel;
  RectF box; std::vector<OZone> zones;
};
void drawPullMenu(Gfx& g, const json& meta, const State& st, PullMenu& m, const RectF& sidebarArea, float bottomTop);

// 60-move.js (css #moveall-menu): open all sessions of one account as another
struct MoveAll {
  bool open = false, advanced = false, cont = false, asking = false;
  std::string from, to; std::map<std::string, bool> picked;   // advanced: tile id -> ticked (absent = ticked)
  std::wstring status, question;                    // #move-all-confirm: a line of text, or the question with its buttons
  float pickScroll = 0;
  RectF box; std::vector<OZone> zones;
};
void drawMoveAll(Gfx& g, const json& meta, const State& st, MoveAll& m, const RectF& sidebarArea);

// 61-sendmany.js (css #sendmany-menu, the move-all panel's look): send one thing to several sessions. The app fills
// rows / accts / the labels (smRebuild) before each paint; the painter only draws them.
struct SendManyRow { std::string id; std::wstring name, why, busy; bool on = false; };   // why: the reason this tile cannot take the action ('' = it can); busy: what keeps it active (the restart strip's reason; '' = quiet)
struct SendMany {
  bool open = false, asking = false, busy = false;
  std::string action = "compact"; std::map<std::string, std::string> sub;   // the chosen action; per action its sub-choice
  std::set<std::string> want;                       // ticked tile ids (a wish: a tile that cannot act shows unticked)
  std::vector<SendManyRow> rows; std::vector<std::pair<std::string, std::wstring>> accts;   // the list; the quick pick per account (id, label; "g:<id>" a Gemini account, "c:codex" the Codex tiles, "x:grok" the Grok tiles)
  bool anyPaused = false;                         // a session here is paused: the Paused quick pick is offered
  std::wstring actionLabel, subLabel, sendLabel, status, question; bool hasSub = true, canSend = false;
  std::map<std::string, std::wstring> refused;      // tile id -> why it refused, after a send
  EditBox text;                                     // "A prompt of my own"
  bool typed = false;                               // its checkbox "Don't wait for the turn to end": queue it as kind `typed`
  float pickScroll = 0;
  RectF box; std::vector<OZone> zones;
};
void drawSendMany(Gfx& g, const json& meta, const State& st, SendMany& m, const RectF& sidebarArea);

// 50-settings.js (index.html #settings): what the panel's controls hold, keyed by the page's element ids
// One row of Settings > Accounts, for an account of ANY provider (core/deck/providers.hpp accountRows): kw is its
// command (a Claude account's keywords; a Gemini account's own agy), dir its folder (config folder; home folder).
// fixed: only from a deck of an earlier build, whose Gemini had a built-in account (its label only, and no remove). No
// provider has one now: every row can be removed and moved (2026-12-08).
// labels: its own labels for the account rules ("company, test"); why: its "why" view is open (both under "What each
// account sees").
// remote: its remote control at every start ("" = as the program decides, "on", "off"; settings.accountRemote, 2026-12-17)
struct SettingsAcct { EditBox kw, dir, label, labels; std::string id, email, key, signedIn;   /* signedIn: a Gemini, Codex or Grok row - the email its sign-in names, "signed in", or "" */
  std::string provider = "claude"; bool fixed = false; bool why = false; std::string remote; };
// One row of Settings > Accounts > What each account sees (core/deck/accountrules.hpp; 50-settings.js ruleRow): a thing
// (kind + name; a feature's name is one of the deck's: `feature`), the way (hide = hidden from, keep = kept to), who, a note.
struct SettingsRule { EditBox name, who, note; std::string kind = "variable", way = "hide", feature; };
// One row of Settings > "Web pages on this computer" (name, url) or "Programs on this computer" (name, command, args - one
// a line -, cwd, the tick `remote`): this PC's own two lists (core/deck/owntiles.hpp). id "" = a new row (the deck makes
// it). A removed web row stays until Save, with its tick `forget` (delete what the site stored).
struct SettingsOwn { EditBox name, url, command, args, cwd; std::string id; bool remote = false, removed = false, forget = true; };
// The panel's groups, in its order, and a few words on each (a folded heading says them). A panel leaves out the ones
// this computer has nothing for (drawSettings): Settings::groups is what the last one drew.
struct SettingsGroup { const char* name; const wchar_t* says; };
inline const std::vector<SettingsGroup>& settingsGroups() {
  static const std::vector<SettingsGroup> g = {
    { "Accounts", L"the table of accounts, what each account sees" }, { "Providers", L"Claude, Gemini, Codex, Grok, the deck's skills" },
    { "Tiles", L"how tiles look, their buttons, this computer's own tiles" }, { "Layout", L"the grid, windows, keys" },
    { "Asks", L"ask pages, the asks tile" }, { "Sleep", L"idle sessions" }, { "Notifications", L"toasts, sound" },
    { "Graphs", L"the usage bars: labels, names, colours" }, { "Terminal", L"font, animations, what sessions may do" },
    { "Phone", L"the phone view" } };
  return g;
}
struct Settings {
  bool open = false; float scroll = 0, contentH = 0;
  bool newDriver = false;                        // the deck speaks the claim's words (newDriverWords): set-driver lists the four. Set BEFORE settingsFill
  std::map<std::string, bool> checks;            // set-one-window …, b-show:<bar>
  std::map<std::string, std::string> selects;    // set-effort … -> the option's value
  std::map<std::string, EditBox> edits;          // set-font …, b-name:<bar>, set-phone-url, set-phone-pages
  std::map<std::string, std::string> colors;     // <bar>:from / <bar>:to -> #rrggbb
  std::map<std::string, bool> folds;             // a <details> open (set-tb: Tiles -> Tile buttons). Not cleared by settingsFill: the page's element keeps its state between opens
  std::vector<std::string> toolHide;             // Tiles -> "Narrow sidebar": the list as the panel shows it (ids; this PC's own, set when the panel opens)
  std::vector<std::unique_ptr<SettingsAcct>> accts;
  std::vector<std::unique_ptr<SettingsRule>> rules;   // the account rules table, as typed
  bool rulesSent = false;                        // getSettings sent `accountRules`: the table shows and is saved (a deck of an earlier build sends none)
  bool own = false;                              // the deck runs in this process: the two blocks show and are saved. Set BEFORE settingsFill
  std::vector<std::unique_ptr<SettingsOwn>> webs, progs;
  json ruleFeatures, accountWhy, ruleOwn;        // the features a rule can hide [{ id, name }]; each account's "why" view as SAVED; what the deck removes for every session
  std::vector<std::string> fontNames; std::string fontSource = "select";   // 20-terminals.js setupFontControls
  std::vector<std::string> fontHistory;          // fonts used before on this machine (localStorage deck.fonthistory). Set BEFORE settingsFill
  bool providersSent = false;                    // getSettings sent `providers`: Settings > Providers shows (a deck of an earlier build sends none)
  bool agyFound = false;                         // getSettings agyFound: the Gemini (agy) section exists only while agy is installed (50-settings.js paintAgySettings)
  bool codexFound = false;                       // getSettings codexFound: the Codex section exists only while Codex is installed (2026-12-16)
  bool grokFound = false;                        // getSettings grokFound: the Grok section, likewise (2026-12-17)
  bool codexRows = false, grokRows = false;      // getSettings sent codexAccounts / grokAccounts: their accounts are rows of the table, saved back (2026-12-17)
  bool remoteSent = false;                       // getSettings sent accountRemote: each row has its remote control (2026-12-17)
  // release 41, "any AI": Claude Code on this computer (getSettings claudeFound; a deck of an earlier build sends none =
  // found): its own settings show only then. `programs`: where the deck looked for each of the four and what it found
  // (getSettings programs: { <kind>: { found, path, looked, typed, typedMissing } }); sent = Providers lists all four,
  // each with a path box (settings.programs), and Save sends them.
  bool claudeFound = true; json programs; bool programsSent = false;
  // Terminal -> Triggers (0.9.17): what the deck's triggersView() answered (core/deck/deck_more.cpp): `triggers`, a row
  // each with the deck's own line; null = not (yet) told, or a deck of an earlier build: the block is not there. The box
  // a new one's name is typed in, the answer of the last click, and what the meta said of triggers at the last ask
  json trigView; EditBox trigNew; std::wstring trigSaid; std::string trigAt;
  json skills;                                   // what the deck's deckSkills() answered (core/deck/skills.hpp view): `lines` a line for each kind of session; null = not (yet) told: nothing shows
  std::wstring skillsSaid; bool skillsBusy = false;   // under its button: the answer of the last click; a click is being carried out
  // skill drafts (0.9.12; core/deck/skilldrafts.hpp, `skills.drafts`): the answer of the last Read / Install / Discard,
  // one being carried out, and the hashes of the drafts whose text was opened from here: Install is offered for those
  std::wstring draftSaid; bool draftBusy = false; std::set<std::string> draftRead;
  bool bundledFonts = true;                      // the bundled fonts' files were found (Gfx::loadFontFolder): the hint under the control says so when not
  std::wstring status, phoneState;
  std::wstring about;                            // the last line: "Flight Deck 0.9.0, build 20261217-abcdef0" (the app fills it: openSettings)
  std::wstring phoneAssets;                      // phoneStatus.assets === 'missing' (the native deck's own field): the pages the server serves were not found
  RectF box; std::vector<OZone> zones;
  std::vector<OZone> tips;                       // the rows that carry a title="" of their own (index.html): the tooltip there, under any control's own
  std::map<std::string, float> where;            // "<kind> <id>" -> its place in the content (the last measuring pass): a test's `sscroll`
  // 0.9.11 (2026-12-27: "too many of them now in a single scroll page"): the groups shown one of three ways, this
  // PC's own choice (config.json settingsLayout; the menu on a right-click of the Settings button, and the panel's own
  // Layout button). "fold" = every group folds under its heading (the default); "tabs" = the names in rows under the
  // head, one group on the page; "list" = the names in a column on the left, one group beside it.
  std::string layout = "fold";
  std::set<std::string> secOpen;                 // fold: the groups left open (config.json settingsOpen)
  std::string group;                             // tabs / list: the group on the page; "" = the first there is (config.json settingsGroup)
  std::vector<std::string> groups;               // the groups this panel has, in order (the last measuring pass)
  std::map<std::string, std::string> whereGroup; // "<kind> <id>" -> the group that holds it, on the page or not: `sscroll` opens it
  std::map<std::string, int> groupCount;         // a group's boxes, lists and text boxes, counted by the measuring pass
  std::string pendingScroll;                     // `sscroll` of a control whose group was closed: scrolled to after the next measuring pass
  float headH = 39;                              // the head as last drawn: the tabs' rows are part of it
  // 0.9.14: Find a setting (the head's box; settings.hpp findNote). Every heading, label and hint of the panel tells
  // its words to the measuring pass; the ones that hold what is typed are the hits, and the panel goes to one of them:
  // its group opened (fold) or put on the page (tabs, list), the row 120 px under the head. Enter: the next hit,
  // Shift+Enter: the one before. Never part of what Save sends.
  EditBox find;
  struct Found { std::string group; std::wstring text; float y = -1; };   // y: its place in the content; -1 = its group is off the page
  std::vector<Found> findAll;                    // the last measuring pass, in the order of the page; lower case
  std::wstring findFor;                          // the words the hits were last found for (lower case, trimmed)
  int findAt = 0, findHits = 0;                  // which hit is the one gone to (0-based); how many there are
  bool findGo = false;                           // go to hit findAt at the next draw
  std::string findGroup;                         // that hit's group (a test's `dump settings`)
  int draftsAt = -1;                             // meta.skillDrafts when the list of drafts was last asked for (app.cpp applyMeta)
  std::vector<OZone> boxes;                      // what the last paint drew whole in view: a checkbox row's label + box, every hint (a test's overlap check)
};
void settingsFill(Settings& m, const json& s);                 // openSettings: the controls take the deck's values
// the providers a NEW account row can be (its provider button cycles through them): Claude, then Gemini, Codex and Grok
// where the deck has them (Codex and Grok only from a deck that keeps their accounts as rows)
inline std::vector<std::string> acctProviders(const Settings& m) {
  std::vector<std::string> out = { "claude" };
  if (m.agyFound) out.push_back("gemini");
  if (m.codexFound && m.codexRows) out.push_back("codex");
  if (m.grokFound && m.grokRows) out.push_back("grok");
  return out;
}
inline const wchar_t* providerName(const std::string& p) { return p == "gemini" ? L"Gemini" : p == "codex" ? L"Codex" : p == "grok" ? L"Grok" : L"Claude"; }
// what a row's remote control may be: Claude and Gemini all three; Grok "off" only (no start option switches it on); Codex
// none (its remote control is a service for the whole computer, `codex remote-control start`)
inline std::vector<std::string> remoteChoices(const std::string& provider) {
  if (provider == "codex") return {};
  if (provider == "grok") return { "", "off" };
  return { "", "on", "off" };
}
void settingsPhone(Settings& m, const json& phoneStatus);      // paintPhone
json settingsPayload(const Settings& m);                       // what Save sends, less `aliases`
const std::vector<std::pair<std::string, std::wstring>>& settingsOptions(const Settings& m, const std::string& key);   // a select's value/label pairs
void drawSettings(Gfx& g, const json& meta, const State& st, Settings& m, const RectF& sidebarArea);

// The ask mark of a session (49-asks.js paintAskMark / askMarkInfo), for the pane's name: draws it at x, top and
// answers its width; 0 = the session has no ask, or Settings hides the marks. draw = false only measures.
float paneAskMark(Gfx& g, const json& meta, const State& st, const std::string& sessionId, float x, float top, bool draw);
// The id a tile's ask pages carry (49-asks.js askIdOf): a Claude tile's session id, a Gemini tile's agy conversation id
// (its ask.py gives the page that id), lower case; "" = none.
std::string askIdOfTile(const json& t);

// The picture that follows the pointer while a tile is dragged (the browser's drag image: the tile itself, see-through)
void drawTileGhost(Gfx& g, const json& meta, const State& st, const std::string& tileId, float x, float y, float w);
// css .cloud-mark: the small cloud after a cloud session's account, `size` px square, on the pane's name
void drawCloudMark(Gfx& g, float x, float y, float size, const Rgba& c);

// the sidebar's kept measurements and laid-out lines, forgotten (the bench's "before" case; nothing else needs it)
void dropTextKept();
std::string textKeptNote();                    // what the sidebar keeps laid out (windows/test/soak.ps1 `dump mem`)
// 10-format.js / 30-tiles.js helpers the app needs for the rows it prepares
std::wstring fmtAgeMs(double ms);                           // fmtAge
std::wstring fmtHeldTimeMs(double ms, double now);          // fmtHeldTime: 06:30 today, 'tue 06:30' further out
bool parseTimeMs(const json& v, double& ms);                // an ISO time or a number of ms

// What is under a point. kind:
//   ""            nothing
//   "tile"        a session tile (id)                 "tile-close"  its × (id)
//   "tile-pin"    its pin (id)                        "tile-acct"   its account chip (id)
//   "group"       a group header (id = group name)    "asks"        the asks tile
//   "new-tile"    the New terminal tile               "new-acct"    an account button on it (id = account id)
//   "new-agy"     a Gemini (agy) square (meta allAccounts; id = "agy" for the install the deck found, else the Gemini account's id)
//   "new-codex"   the Codex square (meta codexOption; id = "codex")
//   "new-grok"    the Grok square (meta grokOption; id = "grok")
//   "new-web"     a web page's square (meta webTiles; id = the row's)   "new-program" a program's (meta programTiles)
//   "elsewhere" "past"                                the two links on the New terminal tile
//   "tool"        a button of #sb-tools (id = the element id: collapse, search-btn, groups-btn, msgs-btn,
//                 bars-btn, moveall-btn, drive-btn, restart-btn, settings-btn)
//   "restart"     a button of the restart strip (id = arm | later | now | cancel)
//   "resizer"     the sidebar's drag edge             "scrollbar"   the tile list's scrollbar
struct Hit {
  std::string kind, id, arg;
  RectF rect;
  explicit operator bool() const { return !kind.empty(); }
};

// ---- THE KEYBOARD THROUGH A PANEL (parity row A9; what Chromium's sequential focus navigation gives the Electron deck's
// real <input> / <select> / <button> elements). Settings, Move every session, Send to several and the special-prompt
// form: Tab / Shift+Tab go from control to control in the order a person reads them (rows top to bottom, a row left to
// right); Space ticks a box or presses a button; Up / Down (Left / Right) step a closed list, Alt+Down, F4, Space or Enter
// open it; Enter presses a button; a text box takes the caret with its text selected. Esc, and Enter anywhere else, do
// what they did. The ring (:focus-visible) shows only after a key moved the focus; a click moves the focus without it.
// Every panel's painter already records its controls as zones (kind, id, arg, rect): roleOf says which zones are
// controls and of what sort. That table is all a panel has to say; the walk, the order and the ring are these few lines.
enum class Role { None, Edit, Check, Select, Button };
struct FocusTarget { std::string kind, id, arg; RectF rect; Role role = Role::None; bool list = false; };   // list: a row of a list that scrolls by itself (the move / send panels' tick lists)
inline Role roleOf(const std::string& panel, const std::string& kind, const std::string& id, const std::string& arg) {
  if (panel == "settings") {
    if (kind == "edit") return Role::Edit;
    if (kind == "set-check") return Role::Check;
    if (kind == "set-select") return Role::Select;
    if (kind == "set-btn" || kind == "set-fold" || kind == "set-color" || kind == "tb-default") return Role::Button;
    if (kind == "set-sec" || kind == "set-tab" || kind == "set-side") return Role::Button;   // a group's heading, tab or name (0.9.11)
  } else if (panel == "moveall") {
    if (kind == "move-select") return Role::Select;
    if (kind == "move-pick" || kind == "move-continue") return Role::Check;
    if (kind == "move-mode" || kind == "move-yes" || kind == "move-no" || kind == "move-go") return Role::Button;
  } else if (panel == "sendmany") {
    if (kind == "edit") return Role::Edit;
    if (kind == "sm-select") return Role::Select;
    if (kind == "sm-pick" || kind == "sm-typed") return Role::Check;
    if (kind == "sm-quick" || kind == "sm-yes" || kind == "sm-no" || kind == "sm-send") return Role::Button;
  } else if (panel == "hold") {                          // the special-prompt form in the selected tile (30-tiles.js renderHoldForm)
    if (kind == "edit" && id.rfind("hold-", 0) == 0) return Role::Edit;
    if (kind == "hold" && arg != "cal") return Role::Button;   // the kinds, the reset-time picks, add, cancel (the calendar icon is the time box's own: Alt+Down)
  }
  (void)id; return Role::None;
}
// The controls in Tab order: one per control (a box and its label are one zone kind / id / arg: the first drawn is kept,
// the box itself), rows top to bottom (centres within 8 px are one row), a row left to right.
inline std::vector<FocusTarget> focusOrder(const std::vector<FocusTarget>& raw) {
  std::vector<FocusTarget> out;
  for (const FocusTarget& t : raw) {
    if (t.role == Role::None || t.rect.w <= 0 || t.rect.h <= 0) continue;
    bool seen = false; for (const FocusTarget& o : out) if (o.kind == t.kind && o.id == t.id && o.arg == t.arg) { seen = true; break; }
    if (!seen) out.push_back(t);
  }
  std::stable_sort(out.begin(), out.end(), [](const FocusTarget& a, const FocusTarget& b) { return a.rect.y + a.rect.h / 2 < b.rect.y + b.rect.h / 2; });
  std::vector<int> row(out.size(), 0); float top = 0; int r = -1;
  for (size_t i = 0; i < out.size(); i++) { const float c = out[i].rect.y + out[i].rect.h / 2; if (r < 0 || c - top > 8) { r++; top = c; } row[i] = r; }
  std::vector<size_t> ix(out.size()); for (size_t i = 0; i < ix.size(); i++) ix[i] = i;
  std::stable_sort(ix.begin(), ix.end(), [&](size_t a, size_t b) { return row[a] != row[b] ? row[a] < row[b] : out[a].rect.x < out[b].rect.x; });
  std::vector<FocusTarget> sorted; for (size_t i : ix) sorted.push_back(out[i]);
  return sorted;
}
// Which control has the keyboard in which panel. `ring`: it got there by a key (the ring shows). `pending`: a Tab that
// scrolled the panel first; it is taken once the panel has been drawn again (its zones are then the new ones).
struct KeyFocus {
  std::string panel, kind, id, arg; bool ring = false; int pending = 0;
  bool has() const { return !panel.empty() && !kind.empty(); }
  bool is(const FocusTarget& t) const { return kind == t.kind && id == t.id && arg == t.arg; }
  void set(const std::string& p, const FocusTarget& t, bool byKey) { panel = p; kind = t.kind; id = t.id; arg = t.arg; ring = byKey; pending = 0; }
  void clear() { panel.clear(); kind.clear(); id.clear(); arg.clear(); ring = false; pending = 0; }
};
inline int focusIndex(const std::vector<FocusTarget>& order, const KeyFocus& f) {
  for (size_t i = 0; i < order.size(); i++) if (f.is(order[i])) return (int)i;
  return -1;
}
// the next control from the focused one (dir +1 / -1), wrapping; from none: the first (or the last); -1 = the panel has none
inline int focusStep(const std::vector<FocusTarget>& order, const KeyFocus& f, int dir) {
  const int n = (int)order.size(); if (!n) return -1;
  const int i = focusIndex(order, f);
  if (i < 0) return dir > 0 ? 0 : n - 1;
  return ((i + dir) % n + n) % n;
}
// Chromium's default focus ring on a dark page, as the special-prompt form's text box already draws it: 1 px white, 1 px #101010 outside it
inline void drawFocusRing(Gfx& g, const RectF& r) {
  const RectF q(std::round(r.x), std::round(r.y), std::round(r.w), std::round(r.h));
  g.stroke(RectF(q.x - 1, q.y - 1, q.w + 2, q.h + 2), Rgba::hex(0xffffff), 1);
  g.stroke(RectF(q.x - 2, q.y - 2, q.w + 4, q.h + 4), Rgba::hex(0x101010), 1);
}

// css cubic-bezier(x1, y1, x2, y2): y for x in 0..1 (`ease` = .25 .1 .25 1, `ease-out` = 0 0 .58 1)
inline float cubicBezier(float x1, float y1, float x2, float y2, float x) {
  if (x <= 0) return 0; if (x >= 1) return 1;
  float t = x;
  for (int i = 0; i < 12; i++) {
    const float u = 1 - t, bx = 3 * u * u * t * x1 + 3 * u * t * t * x2 + t * t * t - x, dx = 3 * u * u * x1 + 6 * u * t * (x2 - x1) + 3 * t * t * (1 - x2);
    if (std::fabs(bx) < 1e-5f || dx == 0) break;
    t = std::max(0.f, std::min(1.f, t - bx / dx));
  }
  const float u = 1 - t;
  return 3 * u * u * t * y1 + 3 * u * t * t * y2 + t * t * t;
}

class Sidebar {
 public:
  // Draws the whole sidebar into `area` and records the rects hitTest() answers from.
  void draw(Gfx& g, const RectF& area, const json& meta, const State& st);
  Hit hitTest(float x, float y) const;
  std::wstring tooltipAt(float x, float y) const;   // the element's title="" text, '' when none
  float contentHeight() const { return contentH_; } // the tile list's full height
  float viewHeight() const { return viewH_; }       // the tile list's visible height
  float bottomTop() const { return bottomTop_; }    // the top edge of #sb-bottom (the Elsewhere / Past menu hangs above it)
  // the y range of a tile in list coordinates (for scrollIntoView on F11/F12); false when not listed
  bool tileSpan(const std::string& id, float& top, float& bottom) const;
  // tile ids in the order drawn (what F11/F12 step through: 80-sidebar.js)
  const std::vector<std::string>& order() const { return order_; }
  // a tile's whole box as last drawn (the reorder mark needs its middle); false when it was not drawn
  bool tileRect(const std::string& id, RectF& out) const;
  // the topmost zone of this kind / id / arg ("-" = any), for the scripted tests; nullptr when none
  const Hit* find(const std::string& kind, const std::string& id, const std::string& arg) const;
  // The tool-row icons that did not fit and went into the "..." button's menu, in row order, as the last draw() left them:
  // what a click on the icon does is the tool id; `icon` is the picture (the drive button's depends on who drives).
  struct Overflow { std::string id, icon; std::wstring label, tip; bool off = false; Rgba color; };
  const std::vector<Overflow>& overflow() const { return overflow_; }
  std::vector<Hit> all() const { std::vector<Hit> out; for (const auto& z : zones_) out.push_back(z.hit); return out; }
  // The parts that move with State::animMs, as the last draw() placed them (none with animations off or nothing
  // animated in view): a tile that pulses or drifts, the asks tile asking, the restart icon turning. When only the
  // clock moved, the app calls drawAnim: each part is drawn again by itself, where draw() put it and exactly as
  // draw() draws it, under a clip on device pixels; nothing is laid out again, and the zones draw() recorded stay.
  // Valid until anything else the sidebar is drawn from changes (then draw() runs and records them anew).
  size_t animCount() const { return anim_.size(); }
  // a css transition was still under way in the last draw(): the app keeps the frames coming until it settles
  bool transActive() const { return transBusy_; }
  int drawAnim(Gfx& g, const RectF& area, const json& meta, const State& st) const;   // -> how many parts it drew
  // The narrowest the sidebar may be (2026-11-23; a fixed 220 before): the widest tile strip at its natural size
  // (a Claude tile on each account in turn: sleep, one "↪ <label>" per other account, refresh, close, at 11px, nothing
  // shrunk) + the tile's border and padding + the list's padding, never under 160 (the title line). 80-sidebar.js
  // measureSidebarMin is the same rule. 0 when there is no target to measure with yet.
  static float minWidth(Gfx& g, const json& meta, const State& st);

 private:
  struct Zone { Hit hit; std::wstring tip; };
  std::vector<Zone> zones_;
  std::vector<Overflow> overflow_;
  std::vector<std::string> order_;
  std::map<std::string, std::pair<float, float>> spans_;
  float contentH_ = 0, viewH_ = 0, bottomTop_ = 0;
  struct AnimPart { int kind; std::string id; RectF region, clip; float x, y, w, h; };   // kind: 0 a tile, 1 the asks tile, 2 the tool row
  std::vector<AnimPart> anim_;
  // every tile and group bar draw() drew in the list, where it drew it, and the list's clip: what can lie UNDER a
  // moving part's rectangle without moving itself (the asks tile's pulse ring reaches 2 px into the list), so drawAnim
  // draws it again there too
  struct ListPart { bool group; std::string id; int count; float x, y, w, h; };   // id: the tile's id, or the group's name
  std::vector<ListPart> list_;
  RectF listView_;
  // one css transition per (element, property): where it came from, where it goes, when it turned (State::transMs)
  struct Trans { float from = 0, to = 0; double start = 0; bool seen = false; };
  std::map<std::string, Trans> trans_;
  bool transBusy_ = false;
  friend struct SidebarPainter;
};

} }  // namespace deck::ui
