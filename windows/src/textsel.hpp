// windows/src/textsel.hpp — the text a panel draws can be selected and copied with the mouse (parity row A15; the user,
// 2026-12-17). In the Electron deck every panel's text is the page's and Chromium selects it: a drag, a double-click (a
// word), a triple-click (the paragraph), Ctrl+C, the right-click menu's Copy, a click elsewhere clears it. Only the
// tiles, the pane names, the group bars and the fold headers are `user-select: none` (style.css). Here the panels are
// drawn, so the painter's two text calls (sidebar.cpp SidebarPainter::tb and ::wrap) record what they draw while a panel
// is being drawn (begin / end), with the layout they drew it with, and this layer answers the mouse from that.
//
// THE RECORD IS ALSO WHAT A SCREEN READER WILL READ (a later UI Automation layer): every text drawn in a panel this
// frame, with the panel it is in, a name (what it labels, when the painter knows; else ""), the text and its rectangle
// on screen (`accessible()`).
//
// A press on a control (a button, a tick box's label, a row of a list) is still a click when the pointer does not move;
// a press that moves 4 px or more over a control's text starts a selection instead (the app decides that: App::textPress).
// No copy on select here (the terminals' rule is not the panels'). A selection belongs to one panel; it is kept while
// the panel scrolls (texts are known by where they are in the panel's content, not on screen) and copies what it
// covers, texts scrolled out of view included.
#pragma once
#include "gfx.hpp"
#include <algorithm>
#include <cmath>
#include <cwctype>
#include <functional>
#include <map>
#include <string>
#include <vector>

namespace deck { namespace ui {

struct DrawnText {
  std::string panel, key;       // key: the same text in the same place of the panel's content, frame after frame
  std::wstring name, text;      // name: what it labels ("" = plain text); text: as drawn (one line, or a wrapped block)
  RectF rect;                   // on screen, cut to what shows (the panel's own clip)
  float docY = 0, docX = 0;     // where in the panel's content: its reading order
  Com<IDWriteTextLayout> lay;   // the layout it was drawn with (hit tests and the highlight use it)
  float ox = 0, oy = 0;         // the layout's origin on screen
  RectF clip;                   // the panel's visible box when it was drawn
};
struct AccText { std::string panel; std::wstring name, text; RectF rect; };   // what a reader is given

struct TextLayer {
  // ---- recording: on while a panel is drawn (the painters call add() through State::texts)
  bool on = false; std::string panel; RectF clip; float scrollY = 0;
  std::vector<DrawnText> frame;                 // this frame's texts, in the order drawn
  std::map<std::string, DrawnText> known;       // by key: every text seen while a selection lasts (copy reaches texts scrolled away)
  std::map<std::string, int> seenKeys;          // (a key twice in one frame: the second gets a number)
  void newFrame() { frame.clear(); seenKeys.clear(); if (!hasSel()) known.clear(); }
  void begin(const std::string& p, const RectF& visible, float scroll) { on = true; panel = p; clip = visible; scrollY = scroll; }
  void end() { on = false; }
  void add(const std::wstring& text, IDWriteTextLayout* lay, float ox, float oy, const std::wstring& name = L"") {
    if (!on || !lay || text.empty()) return;
    DWRITE_TEXT_METRICS m{}; if (FAILED(lay->GetMetrics(&m))) return;
    const float x0 = std::max(ox + m.left, clip.x), y0 = std::max(oy + m.top, clip.y);
    const float x1 = std::min(ox + m.left + m.widthIncludingTrailingWhitespace, clip.r()), y1 = std::min(oy + m.top + m.height, clip.b());
    if (x1 <= x0 || y1 <= y0) return;           // nothing of it shows
    DrawnText d; d.panel = panel; d.text = text; d.name = name; d.rect = RectF(x0, y0, x1 - x0, y1 - y0);
    d.docY = oy + scrollY; d.docX = ox; d.lay.p = lay; lay->AddRef(); d.ox = ox; d.oy = oy; d.clip = clip;
    d.key = panel + "|" + std::to_string((long)std::lround(d.docY)) + "|" + std::to_string((long)std::lround(d.docX)) + "|" + std::to_string(std::hash<std::wstring>()(text));
    const int n = seenKeys[d.key]++; if (n) d.key += "#" + std::to_string(n);
    known[d.key] = d;
    frame.push_back(std::move(d));
  }
  std::vector<AccText> accessible() const { std::vector<AccText> o; for (const auto& d : frame) o.push_back({ d.panel, d.name, d.text, d.rect }); return o; }

  // ---- hits
  const DrawnText* at(float x, float y) const {
    for (auto it = frame.rbegin(); it != frame.rend(); ++it) if (it->rect.has(x, y)) return &*it;
    return nullptr;
  }
  static int posIn(const DrawnText& d, float x, float y) {
    BOOL trailing = FALSE, inside = FALSE; DWRITE_HIT_TEST_METRICS hm{};
    if (!d.lay || FAILED(d.lay->HitTestPoint(x - d.ox, y - d.oy, &trailing, &inside, &hm))) return 0;
    return std::max(0, std::min((int)d.text.size(), (int)hm.textPosition + (trailing ? (int)hm.length : 0)));
  }
  // where a character of a text is on screen (its middle), for a test's scripted drag; false = not drawn this frame
  bool pointOf(const DrawnText& d, int pos, float& x, float& y) const {
    FLOAT px = 0, py = 0; DWRITE_HIT_TEST_METRICS hm{};
    if (!d.lay || FAILED(d.lay->HitTestTextPosition((UINT32)std::max(0, std::min((int)d.text.size(), pos)), FALSE, &px, &py, &hm))) return false;
    x = d.ox + px + 0.5f; y = d.oy + py + hm.height / 2; return true;
  }

  // ---- the selection: anchor and focus, each a text (by key) and a place in it
  std::string sPanel, aKey, fKey; int aPos = 0, fPos = 0; bool dragging = false;
  bool hasSel() const { return !aKey.empty() && !fKey.empty() && !(aKey == fKey && aPos == fPos); }
  void clear() { sPanel.clear(); aKey.clear(); fKey.clear(); aPos = fPos = 0; dragging = false; }
  void start(const DrawnText& d, int pos) { sPanel = d.panel; aKey = fKey = d.key; aPos = fPos = pos; known[d.key] = d; }
  void extendTo(const DrawnText& d, int pos) { if (d.panel != sPanel) return; fKey = d.key; fPos = pos; known[d.key] = d; }
  static bool wordCh(wchar_t c) { return iswalnum(c) || c == L'_' || c > 0x7f; }
  void selectWord(const DrawnText& d, int pos) {
    int a = pos, b = pos; const std::wstring& t = d.text;
    if (a < (int)t.size() && !wordCh(t[(size_t)a]) && a > 0 && wordCh(t[(size_t)a - 1])) a--, b--;
    while (a > 0 && wordCh(t[(size_t)a - 1])) a--;
    while (b < (int)t.size() && wordCh(t[(size_t)b])) b++;
    if (a == b && b < (int)t.size()) b++;          // a space or a sign alone
    start(d, a); fPos = b;
  }
  void selectAll(const DrawnText& d) { start(d, 0); fPos = (int)d.text.size(); }
  // the panel's known texts in reading order: rows by content y (3 px is one row), a row left to right
  std::vector<const DrawnText*> ordered(const std::string& p) const {
    std::vector<const DrawnText*> v; for (const auto& kv : known) if (kv.second.panel == p) v.push_back(&kv.second);
    std::sort(v.begin(), v.end(), [](const DrawnText* a, const DrawnText* b) { if (std::fabs(a->docY - b->docY) > 3) return a->docY < b->docY; return a->docX < b->docX; });
    return v;
  }
  // first and last (index into `ordered`, position), in reading order; false = no selection, or a text of it is gone
  bool span(const std::vector<const DrawnText*>& v, int& i0, int& p0, int& i1, int& p1) const {
    if (!hasSel()) return false;
    int ia = -1, ifo = -1; for (size_t i = 0; i < v.size(); i++) { if (v[i]->key == aKey) ia = (int)i; if (v[i]->key == fKey) ifo = (int)i; }
    if (ia < 0 || ifo < 0) return false;
    if (ia < ifo || (ia == ifo && aPos <= fPos)) { i0 = ia; p0 = aPos; i1 = ifo; p1 = fPos; } else { i0 = ifo; p0 = fPos; i1 = ia; p1 = aPos; }
    return true;
  }
  std::wstring selectedText() const {
    const auto v = ordered(sPanel); int i0, p0, i1, p1;
    if (!span(v, i0, p0, i1, p1)) return std::wstring();
    std::wstring out;
    for (int i = i0; i <= i1; i++) {
      const std::wstring& t = v[(size_t)i]->text;
      const int a = i == i0 ? p0 : 0, b = i == i1 ? p1 : (int)t.size();
      if (i > i0) out += std::fabs(v[(size_t)i]->docY - v[(size_t)i - 1]->docY) > 3 ? L"\r\n" : L" ";
      if (b > a) out += t.substr((size_t)a, (size_t)(b - a));
    }
    return out;
  }
  // the highlight, over what is drawn of it this frame (Chromium's selection blue, see-through: the text stays readable)
  void drawSelection(Gfx& g) const {
    const auto v = ordered(sPanel); int i0, p0, i1, p1;
    if (!span(v, i0, p0, i1, p1)) return;
    for (const DrawnText& d : frame) {
      int i = -1; for (size_t k = 0; k < v.size(); k++) if (v[k]->key == d.key) { i = (int)k; break; }
      if (i < i0 || i > i1 || !d.lay) continue;
      const int a = i == i0 ? p0 : 0, b = i == i1 ? p1 : (int)d.text.size();
      if (b <= a) continue;
      DWRITE_HIT_TEST_METRICS hm[64]; UINT32 n = 0;
      if (FAILED(d.lay->HitTestTextRange((UINT32)a, (UINT32)(b - a), d.ox, d.oy, hm, 64, &n))) continue;
      g.pushClip(d.clip);
      for (UINT32 k = 0; k < n; k++) g.fill(RectF(hm[k].left, hm[k].top, std::max(2.f, hm[k].width), hm[k].height), Rgba::hex(0x3390ff, 0.42f));
      g.popClip();
    }
  }
};

} }  // namespace deck::ui
