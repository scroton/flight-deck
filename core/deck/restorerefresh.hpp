// core/deck/restorerefresh.hpp — lib/restorerefresh.js: redraw every restored session's pane once the restore is done
// (2026-11-20 "refresh all sessions"; 2026-12-02 "redraw every pane once the restore is done": the same as
// clicking each pane's name, never the tile's refresh). Header-only, like QuietRestart: the deck hands step() the tiles
// as they are now and redraws the ids it hands back (D::redrawTiles). The rules are the JS file's header; the two must
// stay the same (test/restorerefresh-unit.js, the "restore redraw" scenario in core/test/deck/deck_scenarios.cpp).
#pragma once
#include <map>
#include <string>
#include <vector>

namespace deck { namespace core {

struct RestoreRefresh {
  // up: the session's own record was written after this process started (any status)
  struct View { std::string id, kind; bool asleep = false, exited = false, running = false, up = false; };
  double capMs = 180000;
  std::string phase = "off";               // off | restore | done
  std::vector<std::string> ids;
  std::map<std::string, std::string> result;   // redrawn | skipped
  double startAt = 0;

  void start(const std::vector<std::string>& list, double now) { ids = list; result.clear(); phase = ids.empty() ? "done" : "restore"; startAt = now; }
  void stop() { phase = "done"; }
  // a redraw replaces no process: nothing waits on it (Pause until restart's Resume, the auditors' deliveries)
  bool settled(const std::string&) const { return true; }
  int redrawn() const { int n = 0; for (const auto& kv : result) if (kv.second == "redrawn") n++; return n; }
  static bool nothingToRedraw(const View* v) { return !v || (v->kind != "claude" && v->kind != "agy" && v->kind != "codex" && v->kind != "grok") || v->asleep || v->exited || !v->running; }   // agy: a Gemini tile
  // false while the restore is still going on (restoring: the deck's restore guard holds); true once it is over, with
  // `out` the ids to redraw (possibly none), and the phase 'done'
  bool step(const std::vector<View>& views, double now, bool restoring, std::vector<std::string>& out) {
    out.clear();
    if (phase != "restore") return false;
    auto by = [&](const std::string& id) -> const View* { for (const View& v : views) if (v.id == id) return &v; return nullptr; };
    if (!(now - startAt >= capMs)) {
      if (restoring) return false;
      for (const std::string& id : ids) { const View* v = by(id); if (!nothingToRedraw(v) && !v->up) return false; }
    }
    phase = "done";
    for (const std::string& id : ids) {
      if (nothingToRedraw(by(id))) result[id] = "skipped";
      else { result[id] = "redrawn"; out.push_back(id); }
    }
    return true;
  }
};

}}  // namespace deck::core
