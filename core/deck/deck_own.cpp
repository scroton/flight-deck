// core/deck/deck_own.cpp — the person's own tiles on Deck::Impl (owntiles.hpp: a web tile and a program tile):
//   - their two lists in this computer's settings: read, checked and kept;
//   - LEFT OUT of everything a phone or a remote desk gets: a web tile always, a program tile unless its row says
//     "also on the phone and remote desks" (one question, localOnly, asked live, so a changed tick counts at once);
//   - a program's start, its end and its Enter, its own title and bell. (The start itself is spawnTile's: deck.cpp.)
#include "deck_impl.hpp"

#include <algorithm>

namespace deck { namespace core {

using D = Deck::Impl;

static void envPut(EnvList& env, const std::string& k, const std::string& v) {
  for (auto& kv : env) if (kv.first == k) { kv.second = v; return; }
  env.emplace_back(k, v);
}

// ---------------------------------------------------------------- the two lists
json D::ownRow(const std::string& kind, const std::string& ownId) const {
  const json& list = js::get(settings, owntiles::listOf(kind));
  if (!ownId.empty() && list.is_array()) for (const json& r : list) if (js::str(js::get(r, "id")) == ownId) return r;
  return json();
}
// settings.json as it was read: a hand-edited list is cleaned (a row that cannot be kept is said in the log, and stays in
// the file until the next save). A row that had no id gets one now, and that is saved: its tiles and a web page's
// sign-in are kept under it.
void D::loadOwnLists() {
  bool made = false;
  for (const char* kind : { "web", "program" }) {
    const char* const key = owntiles::listOf(kind);
    if (!settings.contains(key)) continue;
    const json was = settings[key];
    std::vector<std::string> dropped;
    const json rows = owntiles::cleanList(kind, was, [this] { return sm.random->hex(4); }, &dropped);
    for (const std::string& why : dropped) logEvent("settings", std::string(key) + ": left out - " + why);
    std::set<std::string> had;
    if (was.is_array()) for (const json& r : was) had.insert(js::str(js::get(r, "id")));
    for (const json& r : rows) if (!had.count(js::str(js::get(r, "id")))) made = true;
    if (rows.empty()) settings.erase(key); else settings[key] = rows;
  }
  if (made) saveSettings();
}
// what a Settings save sent for the two lists: "" = it may be kept, else why not (nothing is changed then)
std::string D::ownListsRefusal(const json& s) const {
  if (!s.is_object()) return std::string();
  if (s.contains("webTiles") && !s["webTiles"].is_null()) { const std::string no = owntiles::checkWeb(s["webTiles"]); if (!no.empty()) return no; }
  if (s.contains("programTiles") && !s["programTiles"].is_null()) { const std::string no = owntiles::checkPrograms(s["programTiles"]); if (!no.empty()) return no; }
  return std::string();
}
// ...kept: each list that came is the whole of it; an empty one leaves no key at all. A renamed row renames its tiles.
void D::takeOwnLists(const json& s) {
  if (!s.is_object()) return;
  bool took = false;
  for (const char* kind : { "web", "program" }) {
    const char* const key = owntiles::listOf(kind);
    if (!js::get(s, key).is_array()) continue;
    const json rows = owntiles::cleanList(kind, js::get(s, key), [this] { return sm.random->hex(4); });
    if (rows.empty()) settings.erase(key); else settings[key] = rows;
    took = true;
  }
  if (!took) return;
  bool named = false;
  for (auto& t : tiles) if (owntiles::isOwnKind(t->s.kind) && ownNamed(*t)) named = true;
  if (named) saveState();                       // (tiles.json keeps the name, for a tile whose row is removed later)
}
// the row's name as it is now, on the tile (a row that is gone: the name it last had). True = it changed
bool D::ownNamed(Tile& t) {
  const json row = ownRow(t.s.kind, t.ownId);
  if (!row.is_object() || js::str(js::get(row, "name")) == t.s.ownName) return false;
  t.s.ownName = js::str(js::get(row, "name"));
  return true;
}

// ---------------------------------------------------------------- the meta
// A LOCAL window's: forRemotes takes all of it out again. Never a command, an argument or a row's folder.
void D::ownMeta(Tile& t) {
  const json row = ownRow(t.s.kind, t.ownId);
  t.meta["ownId"] = t.ownId;
  t.meta["cwd"] = "";
  if (t.s.kind == "web") t.meta["webUrl"] = row.is_object() ? json(js::str(js::get(row, "url"))) : json("");
  const std::string problem = row.is_object() ? t.ownProblem : std::string("removed in Settings");
  if (!problem.empty()) t.meta["ownProblem"] = problem;
}
// the deck meta's two lists, for the squares and the palette: names and ids; no key at all for an empty list
void D::ownDeckMeta(json& meta) const {
  for (const char* key : { "webTiles", "programTiles" }) {
    const json& list = js::get(settings, key);
    if (!list.is_array() || list.empty()) continue;
    json out = json::array();
    for (const json& r : list) out.push_back({ { "id", js::get(r, "id") }, { "name", js::get(r, "name") } });
    meta[key] = out;
  }
}

// ---------------------------------------------------------------- left out of every phone and remote desk
bool D::localOnly(const Tile& t) const {
  if (t.s.kind == "web") return true;
  if (t.s.kind != "program") return false;
  return js::get(ownRow("program", t.ownId), "remote") != json(true);     // no row = this computer only
}
bool D::localOnlyId(const std::string& id) const {
  if (id.empty()) return false;
  for (const auto& t : tiles) if (t->s.id == id) return localOnly(*t);
  return false;
}
// the groups that ONLY such tiles are in, or were in (ownGroups: closed since, or not yet back after a start): their names
// are this computer's too. A name a tile that may leave is in now is not one.
std::set<std::string> D::localOnlyGroups() const {
  std::set<std::string> local = ownGroups, shared;
  for (const auto& t : tiles) if (t->s.group && !t->s.group->empty()) (localOnly(*t) ? local : shared).insert(*t->s.group);
  for (const std::string& g : shared) local.erase(g);
  return local;
}
// The meta as a phone or a remote desk may have it. A ticked program tile goes as a plain terminal (kind "shell"): every
// remote view, of any age, already draws one rightly.
json D::forRemotes(const json& meta) const {
  json out = meta;
  if (!out.is_object()) return out;
  out.erase("webTiles"); out.erase("programTiles");
  // a page that runs commands (runpage.hpp): a remote runs none, and an older view would take it for sessions to start
  if (js::get(out, "launches").is_array()) { json L = json::array(); for (const json& l : out["launches"]) if (js::get(l, "kind") != json("run")) L.push_back(l); out["launches"] = L; }
  if (js::get(out, "groups").is_array()) out["groups"] = remoteGroups(js::get(meta, "groups"));   // (also with no such tile there now)
  bool own = false; for (const auto& t : tiles) if (owntiles::isOwnKind(t->s.kind)) own = true;
  if (!own || !js::get(out, "tiles").is_array()) return out;
  json kept = json::array();
  for (json& t : out["tiles"]) {
    const std::string kind = js::str(js::get(t, "kind"));
    if (owntiles::isOwnKind(kind)) {
      if (kind == "web" || localOnlyId(js::str(js::get(t, "id")))) continue;
      t["kind"] = "shell"; t.erase("ownId"); t.erase("ownProblem");
    }
    kept.push_back(t);
  }
  out["tiles"] = kept;
  return out;
}
json D::remoteGroups(const json& names) const {
  const std::set<std::string> local = localOnlyGroups();
  if (local.empty() || !names.is_array()) return names;
  json out = json::array();
  for (const json& n : names) if (!local.count(js::str(n))) out.push_back(n);
  return out;
}
// setGroups from a remote, which was never told of those names: they are put back where they stood, or its save would
// delete them. Its answer leaves them out again.
json D::setGroupsFromRemote(const json& names) {
  const std::set<std::string> local = localOnlyGroups();
  json all = names.is_array() ? names : json::array();
  for (size_t i = 0; i < groups.size(); i++) {
    if (!local.count(groups[i])) continue;
    std::vector<json> list(all.begin(), all.end());
    list.insert(list.begin() + (std::ptrdiff_t)std::min(i, list.size()), json(groups[i]));
    all = json(list);
  }
  json out = json::array();
  for (const json& g : setGroups(all)) if (!local.count(js::str(g))) out.push_back(g);
  return out;
}
// a layout a remote sent (or one of its that was saved) without the places of such tiles
json D::remoteLayout(const json& layoutIn) const {
  json out = json::object();
  if (layoutIn.is_object()) for (auto it = layoutIn.begin(); it != layoutIn.end(); ++it) if (!localOnlyId(it.key())) out[it.key()] = it.value();
  return out;
}
// The tick went off, or a row was removed, while a remote had the tile open: it has it no more. (Else the office would go
// on obeying a phone that no longer shows the tile: the driver rules.)
void D::dropFromRemotes() {
  bool layoutChanged = false; json desk;
  bool named = false;                          // a tile that just became this computer's: so is its group's name, also once it is closed
  for (auto& t : tiles) if (t->s.group && !t->s.group->empty() && localOnly(*t) && ownGroups.insert(*t->s.group).second) named = true;
  for (auto& c : clients) {
    if (!c->remote) continue;
    if (c->hasAttached && localOnlyId(c->attached)) { c->hasAttached = false; c->attached.clear(); }
    for (std::set<std::string>* ids : { &c->attachedSet, &c->shownSet })
      for (auto it = ids->begin(); it != ids->end();) { if (localOnlyId(*it)) it = ids->erase(it); else ++it; }
    if (!c->entry) continue;
    std::vector<std::string>& shown = c->entry->shown;
    shown.erase(std::remove_if(shown.begin(), shown.end(), [this](const std::string& id) { return localOnlyId(id); }), shown.end());
    layout::LayoutMap& l = c->entry->layout;
    const size_t before = l.size();
    l.erase(std::remove_if(l.begin(), l.end(), [this](const std::pair<std::string, layout::Cells>& kv) { return localOnlyId(kv.first); }), l.end());
    if (l.size() != before) { layoutChanged = true; desk = layoutJson(l); }
  }
  for (auto& t : tiles) if (t->s.phoneSize && localOnly(*t)) t->s.phoneSize.reset();   // the size a remote last showed it at
  if (layoutChanged) saveState({ { "deskLayout", desk } });
  else if (named) saveState();
}

// ---------------------------------------------------------------- a program tile
// the folder it starts in: its row's, "~" and all; "" = where a terminal tile starts (spawnTile)
std::string D::ownFolder(const json& row) const { return owntiles::expandHome(js::str(js::get(row, "cwd")), home); }
// Its launch, from its row as it is NOW: the program found, the arguments as they are listed, the folder, and an
// environment with the tile's id and the state file and nothing else of the deck's (no folder of the deck's own, no key
// with which a session asks deck-ctl or deck-link). "" = ps is ready, else why not, in words for the tile.
std::string D::programLaunch(const Tile& t, const json& row, PtySpawn& ps) {
  if (!row.is_object()) return owntiles::kProgramGone;
  const owntiles::Program p = owntiles::findProgram(js::str(js::get(row, "command")), *sm.env, *sm.files);
  if (p.path.empty()) return p.why;
  if (const std::string dir = ownFolder(row); !dir.empty()) {
    ps.cwd = sm.env->resolvePath(dir);
    if (!sm.files->isDir(ps.cwd)) return "the folder " + dir + " is not there.";
  }
  ps.file = p.path; ps.args.clear();
  const json& args = js::get(row, "args");
  if (args.is_array()) for (const json& a : args) if (a.is_string()) ps.args.push_back(js::str(a));
  ps.env = baseEnv(sm.env->environment());
  for (const auto& kv : tileEnv(t.s.id, presenceFile())) envPut(ps.env, kv.first, kv.second);
  return std::string();
}
// a line of the deck's own in a tile's terminal: in its replay, and to everyone who has the tile open
void D::say(Tile& t, const std::string& text) {
  t.replay.push(text);
  t.s.modes.track(text);
  const std::string id = t.s.id;
  const bool local = localOnly(t);
  const json frame = { { "t", "data" }, { "id", id }, { "d", text } };
  // (index, not iterators: a refused send may drop a client from inside the sink)
  for (size_t i = 0; i < clients.size(); i++) {
    Client* c = clients[i].get();
    if (c->remote && local) continue;
    if (c->attachedSet.count(id) || (c->remote && c->hasAttached && c->attached == id)) send(c->id, frame);
  }
}
// It has ended by itself: said in the tile, never started again by the deck. (In place of the `exit` frame, at which a
// view prints a line of its own that is in no replay and knows no Enter.)
void D::programEnded(Tile& t) {
  t.ownWatch = owntiles::StreamWatch();
  say(t, std::string(owntiles::kStraighten) + owntiles::endedText(t.s.exitCode ? *t.s.exitCode : 0));
}
// Something typed into a program tile that has no process: Enter starts it again, every other key does nothing.
// (An `input` frame has no answer: a start that failed says so in the tile.)
void D::programKey(Tile& t, const std::string& data) {
  if (!t.s.exited || data != "\r") return;
  const std::string id = t.s.id;
  try { restartTile(id); } catch (const std::exception& e) { logEvent("spawn", "tile " + id8(id) + " (program): " + e.what()); }
}
// its output: the title it gives its window, and its bell (the attention mark, unless a focused window shows the tile)
void D::programWatch(Tile& t, const std::string& d) {
  const owntiles::StreamWatch::Seen seen = t.ownWatch.feed(d);
  bool changed = false;
  // (a new title goes out with the next meta, 2 s at most, as a terminal tile's does: a program that renames its window
  // ten times a second costs nothing)
  if (seen.title) t.s.oscTitle = *seen.title;
  if (seen.bell) {
    bool looking = false;
    for (Entry* w : winEntries()) if (w->focused && winVisible(*w) && std::find(w->shown.begin(), w->shown.end(), t.s.id) != w->shown.end()) looking = true;
    if (!looking) { t.s.attentionAt = now(); if (js::get(t.meta, "attention") != json(true)) changed = true; }
  }
  // (never pushed back while one waits: a program that rings on and on would hold every view up)
  if (changed && !metaSoonTimer) pushMetaSoon();
}

}}  // namespace deck::core
