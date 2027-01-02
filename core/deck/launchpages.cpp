// core/deck/launchpages.cpp - session launch pages: the registry folder's look, the list, the deck's own marks
// (see launchpages.hpp).
#include "launchpages.hpp"
#include "hash.hpp"
#include "runpage.hpp"
#include "tilemodel.hpp"
#include "util.hpp"
#include "../session/jsutil.hpp"
#include <algorithm>
#include <cmath>
#include <set>

namespace deck { namespace core {

namespace js = deck::session::js;

namespace {
bool endsWith(const std::string& s, const char* suf) { const size_t n = std::char_traits<char>::length(suf); return s.size() >= n && s.compare(s.size() - n, n, suf) == 0; }
// a line of a record, as text: trimmed, spaces collapsed, at most `max` bytes (cut at a character's start)
std::string line(const json& v, size_t max, bool* cut = nullptr) {
  std::string s = v.is_string() ? js::trim(js::collapseSpaces(v.get<std::string>())) : v.is_number() ? js::numberText(v.get<double>()) : std::string();
  if (s.size() > max) { size_t n = max; while (n > 0 && ((unsigned char)s[n] & 0xC0) == 0x80) n--; s.resize(n); if (cut) *cut = true; }
  return s;
}
// a page's note for the person, as it was written: its line breaks kept (two in a row at most), every other control
// character a space, trimmed, at most `max` bytes (cut at a character's start)
std::string noteText(const json& v, size_t max, bool* cut = nullptr) {
  if (!v.is_string()) return std::string();
  std::string s; int breaks = 0;
  for (unsigned char c : v.get<std::string>()) {
    if (c == '\r') continue;
    if (c == '\n') { while (!s.empty() && s.back() == ' ') s.pop_back(); if (++breaks <= 2 && !s.empty()) s += '\n'; continue; }
    const char ch = c < 0x20 || c == 0x7F ? ' ' : (char)c;
    if (ch != ' ') breaks = 0;
    s += ch;
  }
  while (!s.empty() && (s.back() == '\n' || s.back() == ' ')) s.pop_back();
  if (s.size() > max) { size_t n = max; while (n > 0 && ((unsigned char)s[n] & 0xC0) == 0x80) n--; s.resize(n); if (cut) *cut = true; }
  return s;
}
// a folder as the record names it: trimmed, '\' or '/' kept as written, no trailing separator
std::string folder(const json& v) {
  std::string s = v.is_string() ? js::trim(v.get<std::string>()) : std::string();
  while (s.size() > 3 && (s.back() == '/' || s.back() == '\\')) s.pop_back();
  return s.size() > 1000 ? std::string() : s;
}
bool absolutePath(const std::string& p) {
  if (p.size() >= 3 && std::isalpha((unsigned char)p[0]) && p[1] == ':' && (p[2] == '/' || p[2] == '\\')) return true;
  return !p.empty() && p[0] == '/';
}
std::string under(const std::string& dir, const std::string& name) {
  const char sep = dir.find('\\') != std::string::npos && dir.find('/') == std::string::npos ? '\\' : '/';
  return dir + sep + name;
}
bool parsePage(const std::string& id, const json& j, LaunchPage& out) {
  if (!j.is_object() || !js::get(j, "sessions").is_array()) return false;
  LaunchPage p; p.id = id;
  p.run = folder(js::get(j, "run"));
  if (!absolutePath(p.run)) return false;
  // the kind: none or "start" = sessions to start; "send" = text for sessions that run. Any other is not this deck's to list.
  { const std::string kind = lowerAscii(line(js::get(j, "kind"), 40));
    if (kind == "send") p.send = true; else if (kind == "run") p.run_ = true; else if (!kind.empty() && kind != "start") return false; }
  p.idle = p.send && lowerAscii(line(js::get(j, "when"), 40)) == "idle";
  if (p.send || p.run_) {                              // who made it: a tile's id, or nothing
    std::string by = lowerAscii(line(js::get(j, "by"), 80));
    bool ok = by.size() >= 8 && by.size() <= 64;
    for (char c : by) if (!std::isalnum((unsigned char)c) && c != '-') ok = false;
    if (ok) p.by = by;
  }
  // a run page is read before it runs: what was cut off or left out of it would be missing there without a word, so such a
  // page says so and is not run
  const size_t words = p.run_ ? kRunWordsMax : 600, name = p.run_ ? kRunNameMax : 200;
  bool cut = false;
  p.note = noteText(js::get(j, "note"), kLaunchNoteMax, &cut);
  if (p.run_) {
    p.tool = lowerAscii(line(js::get(j, "tool"), 40)) == "clean-up";
    if (p.tool) { p.file = folder(js::get(j, "file")); p.sha = lowerAscii(line(js::get(j, "sha"), 80)); if (!absolutePath(p.file)) return false; }
    p.close = js::get(j, "close") == json(true);
    p.why = line(js::get(j, "why"), words, &cut);
    const std::string said = line(js::get(j, "cwd"), 4000);
    p.cwd = folder(js::get(j, "cwd"));
    if (!p.cwd.empty() && !absolutePath(p.cwd)) p.cwd.clear();
    if (p.cwd.empty() && !said.empty() && !p.tool) p.bad = "the deck cannot start commands in the folder it names: " + line(js::get(j, "cwd"), 300);
    std::string sid = lowerAscii(line(js::get(j, "session"), 80));
    for (char ch : sid) if (!std::isalnum((unsigned char)ch) && ch != '-') { sid.clear(); break; }
    if (sid.size() >= 8) p.bySession = sid;
  }
  p.title = line(js::get(j, "title"), name, &cut);
  if (p.title.empty()) p.title = baseName(p.run);
  p.page = folder(js::get(j, "page"));
  const json& b = js::get(j, "built");
  p.built = b.is_number() ? b.get<double>() : 0;
  double n = 0;
  for (const json& s : js::get(j, "sessions")) {
    if (!s.is_object() || p.rows.size() >= kLaunchRowsMax) continue;
    LaunchRow r;
    r.dir = js::get(s, "dir").is_string() ? js::get(s, "dir").get<std::string>() : js::get(s, "dir").is_number() ? js::numberText(js::get(s, "dir").get<double>()) : std::string();
    if (!launchDirOk(r.dir)) continue;
    bool twice = false; for (const LaunchRow& x : p.rows) if (x.dir == r.dir) twice = true;
    if (twice) continue;
    r.tile = line(js::get(s, "tile"), name, &cut);
    if (r.tile.empty()) r.tile = r.dir;
    r.session = p.send ? lowerAscii(line(js::get(s, "session"), 80)) : std::string();
    r.account = line(js::get(s, "account"), 120);
    if (!p.send) {
      const std::string ai = lowerAscii(line(js::get(s, "ai"), 40));
      r.ai = ai.empty() || ai == "claude" ? std::string() : ai == "gemini" || ai == "agy" ? "agy" : ai == "codex" || ai == "grok" ? ai : "?" + ai;
    }
    r.model = line(js::get(s, "model"), 80);
    r.does = line(js::get(s, "does"), words, &cut);
    if (p.run_) { r.changes = line(js::get(s, "changes"), words, &cut); r.undo = line(js::get(s, "undo"), words, &cut); r.checked = line(js::get(s, "checked"), words, &cut); }
    r.cwd = folder(js::get(s, "cwd"));
    if (!r.cwd.empty() && !absolutePath(r.cwd)) r.cwd.clear();
    const json& o = js::get(s, "order");
    r.order = o.is_number() ? o.get<double>() : ++n;
    n = std::max(n, r.order);
    p.rows.push_back(std::move(r));
  }
  if (p.rows.empty()) return false;
  if (p.run_ && !p.tool && p.bad.empty()) {            // (the clean-up tool's rows come from its own file)
    if (p.rows.size() != js::get(j, "sessions").size()) p.bad = "one of its rows cannot be shown (its folder's name, or the same name twice)";
    else if (cut) p.bad = "one of its texts is too long to be shown in full";
  }
  std::stable_sort(p.rows.begin(), p.rows.end(), [](const LaunchRow& a, const LaunchRow& b2) { return a.order < b2.order; });
  out = std::move(p);
  return true;
}
json num(double v) { return v == std::floor(v) ? json((int64_t)v) : json(v); }
// a record out of an agent's own folder (LaunchOwn): no commands, its folder inside the start folder, its maker a tile of it
std::string plainPath(std::string p) { for (char& c : p) if (c == '\\') c = '/'; while (p.size() > 1 && p.back() == '/') p.pop_back(); return lowerAscii(p); }
bool ownPage(const LaunchOwn& own, LaunchPage& p) {
  const std::string run = plainPath(p.run), root = plainPath(own.root);
  if (p.run_ || root.empty() || run.compare(0, root.size() + 1, root + "/") != 0 || (run + "/").find("/../") != std::string::npos) return false;
  bool mine = false; for (const std::string& t : own.tiles) if (lowerAscii(t) == p.by) mine = true;
  if (!mine) p.by.clear();
  p.own = own.dir;
  return true;
}
}  // namespace

std::string launchStateDir(Files& /*files*/, Env& env) {
  const std::string named = js::trim(env.get("LAUNCH_PAGE_STATE_DIR"));
  if (!named.empty()) return env.resolvePath(named);
  const std::string home = env.home();
  if (home.empty()) return std::string();
  return joinPath(joinPath(joinPath(home, ".local"), "state"), "launch-pages");
}
bool launchIdOk(const std::string& id) {
  if (id.size() < 4 || id.size() > 64) return false;
  for (unsigned char c : id) if (!(std::isalnum(c) || c == '_' || c == '-')) return false;
  return true;
}
bool launchDirOk(const std::string& dir) {
  if (dir.empty() || dir.size() > 80 || dir == "." || dir == "..") return false;
  for (unsigned char c : dir) if (c < 0x20 || c == '/' || c == '\\' || c == ':' || c == '*' || c == '?' || c == '"' || c == '<' || c == '>' || c == '|') return false;
  return true;
}

LaunchLook launchLookAt(Files& files, const LaunchLookPlan& plan) {
  LaunchLook look;
  if (plan.dir.empty()) return look;
  const FileStat ds = files.stat(plan.dir);
  look.dirThere = ds.exists && ds.isDir;
  look.own = plan.own;
  std::set<std::string> taken;
  const auto lookIn = [&](const std::string& dir, int own) { for (const std::string& n : files.list(dir)) {
    if (!endsWith(n, ".json") || n[0] == '.') continue;
    const std::string id = n.substr(0, n.size() - 5);
    if (!launchIdOk(id) || taken.count(id)) continue;
    const std::string f = joinPath(dir, n);
    const FileStat st = files.stat(f);
    if (!st.exists || st.isDir || st.size > kLaunchRecordMax) continue;
    taken.insert(id);
    LaunchLook::File lf; lf.id = id; lf.mtimeMs = st.mtimeMs; lf.size = st.size; lf.own = own;
    const auto had = plan.known.find(id);
    if (!(had != plan.known.end() && had->second.first == st.mtimeMs && had->second.second == st.size)) {
      std::string text;
      if (files.read(f, text)) { json j = parseState(text); if (!j.is_discarded()) { lf.fresh = true; lf.data = std::move(j); } }   // mid-write: the next look reads it
    }
    look.files.push_back(std::move(lf));
  } };
  if (look.dirThere) lookIn(plan.dir, -1);
  // (an agent's folder, or the .flight-deck it lies in, that is a link leads elsewhere: not read)
  for (size_t i = 0; i < plan.own.size(); i++) if (!files.isLink(plan.own[i].dir) && !files.isLink(dirName(plan.own[i].dir)) && files.isDir(plan.own[i].dir)) lookIn(plan.own[i].dir, (int)i);
  // the rows approved ahead: is each one's text still the text that was approved? (a file that cannot be read now
  // says nothing: the next look reads it)
  for (const auto& a : plan.asks) { std::string why; const std::string t = launchAskRead(files, a.second, why); if (!t.empty()) look.askHash[a.first] = launchTextHash(t); }
  return look;
}
std::string launchTextHash(const std::string& text) { return hexOf(sha256(text)); }

LaunchFeed::LaunchFeed(Files* files, Clock* clock, std::string dir, std::string stateFile)
  : files_(files), clock_(clock), dir_(std::move(dir)), stateFile_(std::move(stateFile)) { load(); }

void LaunchFeed::load() {
  std::string text;
  if (stateFile_.empty() || !files_->read(stateFile_, text)) return;
  const json j = parseState(text);
  if (j.is_discarded() || !js::get(j, "pages").is_object()) return;
  for (auto it = js::get(j, "pages").begin(); it != js::get(j, "pages").end(); ++it) {
    if (!launchIdOk(it.key()) || !it.value().is_object()) continue;
    State st;
    const json& d = js::get(it.value(), "dismissed");
    st.dismissed = d.is_number() ? d.get<double>() : 0;
    const json& s = js::get(it.value(), "started");
    if (s.is_object()) for (auto r = s.begin(); r != s.end(); ++r) {
      if (!launchDirOk(r.key()) || !r.value().is_object()) continue;
      Mark m; const json& at = js::get(r.value(), "at");
      m.at = at.is_number() ? at.get<double>() : 0; m.how = js::str(js::get(r.value(), "how")); m.tile = js::str(js::get(r.value(), "tile"));
      const json& ty = js::get(r.value(), "typed");
      m.held = js::str(js::get(r.value(), "held")); m.typed = ty.is_number() ? ty.get<double>() : 0; m.note = js::str(js::get(r.value(), "note"));
      m.by = js::str(js::get(r.value(), "by"));
      const json& ap = js::get(r.value(), "approved");
      m.approved = ap.is_number() ? ap.get<double>() : 0;
      st.started[r.key()] = std::move(m);
    }
    const json& a = js::get(it.value(), "approved");
    if (a.is_object()) for (auto r = a.begin(); r != a.end(); ++r) {
      if (!launchDirOk(r.key()) || !r.value().is_object()) continue;
      Approval ap; const json& at = js::get(r.value(), "at");
      ap.at = at.is_number() ? at.get<double>() : 0; ap.hash = js::str(js::get(r.value(), "hash")); ap.gone = js::get(r.value(), "void") == json(true);
      if (ap.at > 0 && ap.hash.size() == 64) st.approved[r.key()] = std::move(ap);
    }
    const json& run = js::get(it.value(), "run");
    if (run.is_object()) {
      const json& at = js::get(run, "at"); const json& en = js::get(run, "ended");
      st.run.at = at.is_number() ? at.get<double>() : 0; st.run.endedAt = en.is_number() ? en.get<double>() : 0;
      st.run.state = js::str(js::get(run, "state")); st.run.note = js::str(js::get(run, "note"));
      // a press that still waited ran nothing: the page is as it was. One that ran when the deck went away: how far it
      // got is not known, and it is never run again by itself
      if (st.run.state == "wait" || st.run.state == "closing") st.run = LaunchRun();
      else if (st.run.state == "running") { st.run.state = "lost"; st.run.note = "the deck was closed while it ran: how far it got is not known"; }
    }
    state_[it.key()] = std::move(st);
  }
}
void LaunchFeed::save() {
  if (stateFile_.empty()) return;
  json pages = json::object();
  for (const auto& kv : state_) {
    if (kv.second.started.empty() && kv.second.approved.empty() && !kv.second.dismissed && kv.second.run.state.empty()) continue;
    json s = json::object();
    for (const auto& m : kv.second.started) {
      json one = { { "at", num(m.second.at) }, { "how", m.second.how }, { "tile", m.second.tile } };
      if (!m.second.held.empty()) { one["held"] = m.second.held; if (m.second.typed) one["typed"] = num(m.second.typed); if (!m.second.note.empty()) one["note"] = m.second.note; }
      if (!m.second.by.empty()) one["by"] = m.second.by;
      if (m.second.approved) one["approved"] = num(m.second.approved);
      s[m.first] = one;
    }
    json one = { { "started", s } };
    if (!kv.second.approved.empty()) {
      json a = json::object();
      for (const auto& ap : kv.second.approved) { a[ap.first] = { { "at", num(ap.second.at) }, { "hash", ap.second.hash } }; if (ap.second.gone) a[ap.first]["void"] = true; }
      one["approved"] = a;
    }
    if (kv.second.dismissed) one["dismissed"] = num(kv.second.dismissed);
    if (!kv.second.run.state.empty()) {
      one["run"] = { { "at", num(kv.second.run.at) }, { "state", kv.second.run.state }, { "note", kv.second.run.note } };
      if (kv.second.run.endedAt) one["run"]["ended"] = num(kv.second.run.endedAt);
    }
    pages[kv.first] = one;
  }
  files_->writeAtomic(stateFile_, json{ { "v", 1 }, { "pages", pages } }.dump(1, ' ', false, json::error_handler_t::replace));
}

std::shared_ptr<LaunchLookPlan> LaunchFeed::lookPlan() const {
  auto p = std::make_shared<LaunchLookPlan>();
  p->dir = dir_; p->known = known_; p->own = own_;
  for (const auto& kv : state_) for (const auto& ap : kv.second.approved) {
    if (ap.second.gone || kv.second.started.count(ap.first)) continue;
    const std::string f = askPath(kv.first, ap.first);
    if (!f.empty()) p->asks.push_back({ kv.first + "\n" + ap.first, f });
  }
  return p;
}
bool LaunchFeed::apply(LaunchLook& look) {
  bool changed = false;
  std::map<std::string, std::pair<double, uint64_t>> now;
  std::vector<std::string> later;
  for (LaunchLook::File& f : look.files) {
    now[f.id] = { f.mtimeMs, f.size };
    if (!f.fresh) continue;
    // a page of commands made again after Run was pressed: while the press waits, it is taken back (what would run is not
    // what the page says now); once it runs, the page stays the one that was read, and the new one is looked at after the end
    if (const LaunchRun* r = pages_.count(f.id) && pages_[f.id].run_ ? runOf(f.id) : nullptr) {
      if (r->state == "closing" || r->state == "running") { later.push_back(f.id); continue; }
      if (r->state == "wait") clearRun(f.id);
    }
    LaunchPage p;
    if (parsePage(f.id, f.data, p) && (f.own < 0 || ownPage(look.own[(size_t)f.own], p))) {
      // a page of commands built again after its run: a new page, to be read and pressed anew
      if (p.run_) { const LaunchRun* r = runOf(f.id); if (r && p.built > r->at) clearRun(f.id); }
      if (p.run_ && p.tool) p.calm = runpage::read(*files_, p, true).look == "cleanup";
      pages_[f.id] = std::move(p); changed = true;
    }
    else if (pages_.erase(f.id)) changed = true;
  }
  // a record that is gone: its page goes, and (the folder itself being there) what the deck kept of it
  bool forgot = false;
  for (auto it = pages_.begin(); it != pages_.end();) {
    const std::string own = it->second.own;
    bool there = own.empty() && look.dirThere;
    for (const LaunchOwn& o : look.own) if (o.dir == own) there = true;
    if (!now.count(it->first) && (there || !own.empty())) { if (there && state_.erase(it->first)) forgot = true; it = pages_.erase(it); changed = true; } else ++it;   // (its tile is gone: what was started stays remembered)
  }
  if (look.dirThere || !look.own.empty()) { known_ = std::move(now); for (const std::string& id : later) known_.erase(id); }   // (not known = read again at the next look)
  // a row approved ahead whose text is not the approved text any more: the approval is void, and the row says so
  for (auto& kv : state_) for (auto& ap : kv.second.approved) {
    if (ap.second.gone) continue;
    const auto h = look.askHash.find(kv.first + "\n" + ap.first);
    if (h != look.askHash.end() && h->second != ap.second.hash) { ap.second.gone = true; forgot = true; changed = true; }
  }
  if (forgot) save();
  if (changed && !titles_.empty()) { const auto t = titles_; titles_.clear(); seeTiles(t); }
  return changed;
}
bool LaunchFeed::seeTiles(const std::map<std::string, std::string>& titles) {
  const bool same = titles == titles_;
  titles_ = titles;
  bool marked = false;
  for (const auto& kv : pages_) {
    if (kv.second.send || kv.second.run_) continue;    // text for tiles that are open already: a tile's being there says nothing
    State& st = state_[kv.first];
    for (const LaunchRow& r : kv.second.rows) {
      if (st.started.count(r.dir)) continue;
      const auto t = titles_.find(r.tile);
      if (t == titles_.end()) continue;
      st.started[r.dir] = Mark{ clock_->nowMs(), "seen", t->second };
      marked = true;
    }
  }
  if (marked) save();
  return marked || !same;
}

const LaunchPage* LaunchFeed::page(const std::string& id) const { const auto it = pages_.find(id); return it == pages_.end() ? nullptr : &it->second; }
const LaunchRow* LaunchFeed::row(const std::string& id, const std::string& dir) const {
  const LaunchPage* p = page(id);
  if (p) for (const LaunchRow& r : p->rows) if (r.dir == dir) return &r;
  return nullptr;
}
bool LaunchFeed::started(const std::string& id, const std::string& dir) const {
  const auto it = state_.find(id);
  return it != state_.end() && it->second.started.count(dir) > 0;
}
void LaunchFeed::markStarted(const std::string& id, const std::string& dir, const std::string& how, const std::string& tileId, const std::string& heldId, const std::string& by, double approvedAt) {
  if (!row(id, dir)) return;
  Mark m; m.at = clock_->nowMs(); m.how = how; m.tile = tileId; m.held = heldId; m.by = by; m.approved = approvedAt;
  state_[id].started[dir] = std::move(m);
  state_[id].approved.erase(dir);                      // (sent or ticked: an approval has nothing left to stand for)
  save();
}
bool LaunchFeed::approve(const std::string& id, const std::string& dir, const std::string& text) {
  if (!row(id, dir) || started(id, dir) || text.empty()) return false;
  Approval a; a.at = clock_->nowMs(); a.hash = launchTextHash(text);
  state_[id].approved[dir] = std::move(a);
  save();
  return true;
}
bool LaunchFeed::unapprove(const std::string& id, const std::string& dir) {
  const auto it = state_.find(id);
  if (it == state_.end() || !it->second.approved.erase(dir)) return false;
  save();
  return true;
}
int LaunchFeed::approval(const std::string& id, const std::string& dir, double* at) const {
  const auto it = state_.find(id);
  if (it == state_.end()) return 0;
  const auto a = it->second.approved.find(dir);
  if (a == it->second.approved.end()) return 0;
  if (at) *at = a->second.at;
  return a->second.gone ? 2 : 1;
}
bool LaunchFeed::approvalHolds(const std::string& id, const std::string& dir, const std::string& text) {
  const auto it = state_.find(id);
  if (it == state_.end()) return false;
  const auto a = it->second.approved.find(dir);
  if (a == it->second.approved.end() || a->second.gone) return false;
  if (launchTextHash(text) == a->second.hash) return true;
  a->second.gone = true;
  save();
  return false;
}
std::vector<std::string> LaunchFeed::heldOpen() const {
  std::vector<std::string> out;
  for (const auto& kv : state_) for (const auto& m : kv.second.started)
    if ((m.second.how == "sent" || m.second.how == "deck") && !m.second.held.empty() && !m.second.typed && m.second.note.empty()) out.push_back(m.second.held);
  return out;
}
bool LaunchFeed::heldDone(const std::string& heldId, double typedAt, const std::string& note) {
  if (heldId.empty()) return false;
  for (auto& kv : state_) for (auto& m : kv.second.started) {
    if (m.second.held != heldId) continue;
    m.second.typed = typedAt; m.second.note = note;
    save();
    return true;
  }
  return false;
}
void LaunchFeed::unmark(const std::string& id, const std::string& dir) {
  const auto it = state_.find(id);
  if (it == state_.end() || !it->second.started.erase(dir)) return;
  // (a tile with the row's title is still there: the next look at the tiles ticks it again - the tick says what is)
  save();
}
void LaunchFeed::dismiss(const std::string& id) {
  if (!page(id)) return;
  state_[id].dismissed = clock_->nowMs();
  save();
}
const LaunchRun* LaunchFeed::runOf(const std::string& id) const {
  const auto it = state_.find(id);
  return it == state_.end() || it->second.run.state.empty() ? nullptr : &it->second.run;
}
void LaunchFeed::setRun(const std::string& id, const LaunchRun& run) { if (!page(id) && !runOf(id)) return; state_[id].run = run; save(); }
void LaunchFeed::clearRun(const std::string& id) { const auto it = state_.find(id); if (it == state_.end()) return; it->second.run = LaunchRun(); save(); }
bool LaunchFeed::listed(const LaunchPage& p) const {
  const double now = clock_->nowMs();
  if (p.built > 0 && now - p.built > kLaunchKeepMs) return false;
  const auto it = state_.find(p.id);
  if (it == state_.end()) return true;
  if (it->second.dismissed && it->second.dismissed >= p.built) return false;
  if (p.run_) return it->second.run.state != "done";   // (one that failed stays until it is dismissed)
  for (const LaunchRow& r : p.rows) {
    const auto m = it->second.started.find(r.dir);
    if (m == it->second.started.end()) return true;
    // a row the deck started whose ask is not in yet, or did nothing: its page stays, or nobody would ever see it
    if (m->second.how == "deck" && !m->second.held.empty() && (!m->second.typed || !m->second.note.empty())) return true;
  }
  return false;                                        // every row is started, and every ask the deck held went in
}
json LaunchFeed::view(const std::function<json(const std::string& account)>& account, const ModelList* models, const std::function<json(const LaunchRow& row)>& target,
                      const std::function<json(const LaunchRow& row)>& agent) const {
  std::vector<const LaunchPage*> list;
  for (const auto& kv : pages_) if (listed(kv.second)) list.push_back(&kv.second);
  std::stable_sort(list.begin(), list.end(), [](const LaunchPage* a, const LaunchPage* b) { return a->built > b->built; });
  json out = json::array();
  for (const LaunchPage* p : list) {
    const auto st = state_.find(p->id);
    json rows = json::array(); int started = 0;
    if (p->run_) {
      // commands to run: how many, and what became of the press. The commands themselves are read when the page is opened
      // (deck_run.cpp runShow), and the caller says which look it has: nothing of the record decides that.
      const LaunchRun* r = runOf(p->id);
      json run = nullptr;
      if (r) run = { { "at", num(r->at) }, { "state", r->state }, { "note", r->note }, { "tile", r->tile.empty() ? json() : json(r->tile) }, { "ended", r->endedAt ? num(r->endedAt) : json() } };
      for (const LaunchRow& x : p->rows) rows.push_back({ { "dir", x.dir }, { "order", num(x.order) }, { "tile", x.tile }, { "does", x.does }, { "started", nullptr } });
      out.push_back({ { "id", p->id }, { "kind", "run" }, { "title", p->title }, { "note", p->note }, { "why", p->why }, { "run", p->run }, { "page", nullptr }, { "built", num(p->built) },
        { "close", p->close }, { "cwd", p->cwd }, { "by", p->by.empty() ? json() : json(p->by) }, { "total", (int)p->rows.size() }, { "started", r ? (int)p->rows.size() : 0 },
        { "waiting", r ? 0 : (int)p->rows.size() }, { "ran", run }, { "rows", rows } });
      continue;
    }
    for (const LaunchRow& r : p->rows) {
      json mark = nullptr;
      if (st != state_.end()) { const auto m = st->second.started.find(r.dir); if (m != st->second.started.end()) {
        mark = { { "at", num(m->second.at) }, { "how", m->second.how } }; started++;
        // a sent row (0.9.14), and a started one (its ask): what became of its held text. `wait`: it is held still; `typed`: when it went in;
        // `note`: why it was not typed, or the held prompt's own word on a text it typed
        if (!m->second.held.empty()) {
          mark["typed"] = m->second.typed ? num(m->second.typed) : json();
          mark["note"] = m->second.note.empty() ? json() : json(m->second.note);
          mark["wait"] = !m->second.typed && m->second.note.empty();
        }
        if (!m->second.by.empty()) mark["by"] = m->second.by;   // sent by the page's own session, not by the person (0.9.14)
        if (m->second.approved) mark["approved"] = num(m->second.approved);   // ...on the person's approval of that moment (0.9.15): typed as theirs
      } }
      if (p->send) {
        // text for a session that runs: who it is for, as the deck finds that session now (no account, model or rename)
        json to = target ? target(r) : json();
        if (!to.is_object()) to = nullptr;
        const json tid = to.is_object() && js::get(to, "id").is_string() ? js::get(to, "id") : json();
        rows.push_back({ { "dir", r.dir }, { "order", num(r.order) }, { "tile", r.tile }, { "session", r.session.empty() ? json() : json(r.session) }, { "does", r.does },
          { "started", mark }, { "to", to }, { "tileId", tid } });
        // approved ahead (0.9.15): when, and whether the text is still the approved one as far as the deck has looked
        if (st != state_.end() && !mark.is_object()) { const auto a = st->second.approved.find(r.dir); if (a != st->second.approved.end())
          rows.back()["approved"] = { { "at", num(a->second.at) }, { "void", a->second.gone } }; }
        continue;
      }
      const auto live = titles_.find(r.tile);
      if (!r.ai.empty()) {
        // a row for a Gemini, Codex or Grok session: the deck says which account it would start on, or why it starts
        // none. No model of the deck's list: the row's words are shown as written, and `modelId` / `effort` are what
        // Start would hand the program when the words are a name it takes (deck_launch.cpp agentRowModel; else its own).
        // "/rename" only where the program has it (Gemini); elsewhere a pasted "/rename ..." would be read as a prompt
        json a = agent ? agent(r) : json();
        json acct = js::get(a, "acct"), why = js::get(a, "why");
        if (!acct.is_object()) acct = nullptr;
        if (!why.is_string()) why = nullptr;
        rows.push_back({ { "dir", r.dir }, { "order", num(r.order) }, { "tile", r.tile }, { "account", r.account }, { "acct", acct },
          { "model", r.model }, { "modelId", js::get(a, "modelId").is_string() ? js::get(a, "modelId") : json() },
          { "effort", js::get(a, "effort").is_string() ? js::get(a, "effort") : json() }, { "does", r.does },
          { "started", mark }, { "tileId", live == titles_.end() ? json() : json(live->second) }, { "rename", r.ai == "agy" ? "/rename " + r.tile : std::string() },
          { "ai", r.ai[0] == '?' ? r.ai.substr(1) : r.ai }, { "why", why } });
        continue;
      }
      std::string model, effort; launchModel(r.model, model, effort, models);
      rows.push_back({ { "dir", r.dir }, { "order", num(r.order) }, { "tile", r.tile }, { "account", r.account }, { "acct", account ? account(r.account) : json() },
        { "model", r.model }, { "modelId", model.empty() ? json() : json(model) }, { "effort", effort.empty() ? json() : json(effort) }, { "does", r.does },
        { "started", mark }, { "tileId", live == titles_.end() ? json() : json(live->second) }, { "rename", "/rename " + r.tile } });
    }
    out.push_back({ { "id", p->id }, { "kind", p->send ? "send" : "start" }, { "title", p->title }, { "note", p->note }, { "run", p->run }, { "page", p->page.empty() ? json() : json(p->page) }, { "built", num(p->built) },
      { "total", (int)p->rows.size() }, { "started", started }, { "waiting", (int)p->rows.size() - started }, { "rows", rows } });
    if (p->send) { out.back()["when"] = p->idle ? "idle" : "now"; out.back()["by"] = p->by.empty() ? json() : json(p->by); }
  }
  return out;
}

std::string LaunchFeed::askPath(const std::string& id, const std::string& dir) const {
  const LaunchPage* p = page(id);
  if (!p || !row(id, dir)) return std::string();
  return under(under(p->run, dir), "ASK.md");
}
std::string LaunchFeed::askText(const std::string& id, const std::string& dir, std::string& why) const {
  why.clear();
  const std::string f = askPath(id, dir);
  if (f.empty()) { why = "no such row on that launch page"; return std::string(); }
  return launchAskRead(*files_, f, why);
}
std::string launchAskRead(Files& files, const std::string& f, std::string& why) {
  why.clear();
  const FileStat st = files.stat(f);
  if (!st.exists || st.isDir) { why = "there is no ASK.md at " + f; return std::string(); }
  if (st.size > kLaunchAskMax) { why = "the ASK.md at " + f + " is too large to be an ask"; return std::string(); }
  std::string text;
  if (!files.read(f, text)) { why = "the ASK.md at " + f + " could not be read"; return std::string(); }
  if (text.compare(0, 3, "\xEF\xBB\xBF") == 0) text.erase(0, 3);
  std::string out; out.reserve(text.size());
  for (char c : text) if (c != '\r') out += c;         // one kind of line end: it is typed as a paste
  while (!out.empty() && (out.back() == '\n' || out.back() == ' ' || out.back() == '\t')) out.pop_back();
  if (js::trim(out).empty()) { why = "the ASK.md at " + f + " is empty"; return std::string(); }
  return out;
}

void launchModel(const std::string& text, std::string& model, std::string& effort, const ModelList* models) {
  model.clear(); effort.clear();
  // the parts between commas, middots and slashes; each is a model (its name, id or word) or an effort
  std::vector<std::string> parts; std::string cur;
  auto flush = [&] { const std::string t = js::trim(cur); if (!t.empty()) parts.push_back(lowerAscii(t)); cur.clear(); };
  for (size_t i = 0; i < text.size(); i++) {
    if (text[i] == ',' || text[i] == '/' || text[i] == ';') { flush(); continue; }
    if (text.compare(i, 2, "\xC2\xB7") == 0) { flush(); i++; continue; }
    cur += text[i];
  }
  flush();
  for (const std::string& p : parts) {
    if (model.empty()) {
      if (models) {
        for (const ModelRow& m : *models) { bool is = p == m.id || p == lowerAscii(m.name); for (const std::string& w : m.words) if (p == w) is = true; if (is) { model = m.id; break; } }
      } else
      for (const ModelChoice& m : tileModels()) if (p == m.id || (m.alias[0] && p == m.alias) || p == lowerAscii(m.name)) { model = m.id; break; }
      if (!model.empty()) continue;
    }
    if (effort.empty()) for (const std::string& e : tileEfforts()) if (p == e || p == e + " effort") { effort = e; break; }
  }
}

}}  // namespace deck::core
