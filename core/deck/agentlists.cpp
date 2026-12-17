// core/deck/agentlists.cpp - see agentlists.hpp.
#include "agentlists.hpp"
#include "agy.hpp"
#include "codex.hpp"
#include "grok.hpp"
#include "util.hpp"
#include "../session/jsutil.hpp"
#include <algorithm>
#include <map>

namespace deck { namespace core { namespace agentlists {

namespace js = deck::session::js;

static std::string programOf(const ProcInfo& p) {           // "agy" | "codex" | "grok" | ""
  std::string n = lowerAscii(p.name.empty() ? baseName(p.path) : p.name);
  if (n.size() > 4 && n.compare(n.size() - 4, 4, ".exe") == 0) n.resize(n.size() - 4);
  return n == "agy" || n == "codex" || n == "grok" ? n : std::string();
}
static std::string lockDir(const Source& s) { return joinPath(dirName(s.dir), s.kind == "agy" ? "presence" : "thread-writer-locks"); }
static bool idOk(const Source& s, const std::string& id) { return s.kind == "agy" ? agy::isConversationId(id) : codex::isSessionId(id); }

namespace {
struct Lock { std::string id, path; double mtime; };
// which of locks[from..to) the processes `want` hold: the whole range is asked at once, and cut in two only while it has one
void findHeld(ProcessList& procs, const Source& src, const std::vector<Lock>& locks, size_t from, size_t to, const std::set<uint32_t>& want, std::vector<Live>& out) {
  if (from >= to) return;
  std::vector<std::string> paths;
  for (size_t i = from; i < to; i++) paths.push_back(locks[i].path);
  std::vector<uint32_t> pids;
  if (!procs.holders(paths, pids)) return;
  uint32_t hit = 0;
  for (uint32_t p : pids) if (want.count(p)) { hit = p; break; }
  if (!hit) return;
  if (to - from == 1) { out.push_back({ &src, locks[from].id, hit }); return; }
  const size_t mid = from + (to - from) / 2;
  findHeld(procs, src, locks, from, mid, want, out);
  findHeld(procs, src, locks, mid, to, want, out);
}
}

std::vector<Live> live(Files& files, ProcessList& procs, const std::vector<Source>& sources, const std::set<uint32_t>& ours) {
  std::vector<Live> out;
  if (sources.empty()) return out;
  std::vector<ProcInfo> all;
  if (!procs.programs(all)) return out;
  std::map<uint32_t, uint32_t> parent;
  for (const ProcInfo& p : all) parent[p.pid] = p.ppid;
  auto isOurs = [&](uint32_t pid) {                          // it, or one it was started by (a shell in a tile), is this deck's
    for (int hops = 0; pid && hops < 32; hops++) {
      if (ours.count(pid)) return true;
      const auto at = parent.find(pid); if (at == parent.end() || at->second == pid) return false;
      pid = at->second;
    }
    return false;
  };
  std::map<std::string, std::set<uint32_t>> running;
  for (const ProcInfo& p : all) { const std::string prog = programOf(p); if (!prog.empty() && !isOurs(p.pid)) running[prog].insert(p.pid); }
  for (const Source& s : sources) {
    const auto want = running.find(s.kind);
    if (want == running.end()) continue;
    if (s.kind == "grok") {
      // its own list, with the pid of the grok that has each session open: an entry counts while that pid is a grok
      // that runs outside this deck (a crash leaves its entry until the next start of a grok prunes it)
      std::string text;
      if (!files.read(s.index, text)) continue;
      std::set<std::string> seen;
      for (const grok::Active& a : grok::activeOf(text)) if (want->second.count(a.pid) && seen.insert(a.id).second) out.push_back({ &s, a.id, a.pid });
      continue;
    }
    const std::string dir = lockDir(s);
    std::vector<Lock> locks;
    for (const std::string& n : files.list(dir)) {
      if (n.size() < 6 || n.compare(n.size() - 5, 5, ".lock") != 0) continue;
      const std::string id = n.substr(0, n.size() - 5);
      if (!idOk(s, id)) continue;
      const std::string path = joinPath(dir, n);
      const FileStat st = files.stat(path);
      if (st.exists && !st.isDir) locks.push_back({ id, path, st.mtimeMs });
    }
    // the newest first, in growing pieces: what runs now was nearly always opened lately
    std::stable_sort(locks.begin(), locks.end(), [](const Lock& a, const Lock& b) { return b.mtime < a.mtime; });
    for (size_t from = 0, step = 8; from < locks.size(); from += step, step *= 4) findHeld(procs, s, locks, from, std::min(locks.size(), from + step), want->second, out);
  }
  return out;
}

// ---- what a session is called, and where it works
static std::string oneLine(const std::string& text) {
  const std::string t = js::trim(text);
  const size_t nl = t.find_first_of("\r\n");
  return js::sliceUnits(nl == std::string::npos ? t : t.substr(0, nl), 160);
}
static std::string fromFileUri(const std::string& uri, bool win) {   // file:///C:/Users/x%20y -> C:\Users\x y
  static const std::string head = "file://";
  if (uri.compare(0, head.size(), head) != 0) return std::string();
  std::string out;
  for (size_t i = head.size(); i < uri.size(); i++) {
    auto hex = [](char c) { return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1; };
    if (uri[i] == '%' && i + 2 < uri.size() && hex(uri[i + 1]) >= 0 && hex(uri[i + 2]) >= 0) { out += (char)(hex(uri[i + 1]) * 16 + hex(uri[i + 2])); i += 2; }
    else out += uri[i];
  }
  if (win) { if (out.size() > 2 && out[0] == '/' && out[2] == ':') out.erase(0, 1); for (char& c : out) if (c == '/') c = '\\'; }
  return out;
}
static json orNull(const std::string& s) { return s.empty() ? json() : json(s); }

namespace {
struct AgyIndex { json list; bool ok = false; };
AgyIndex agyIndex(Files& files, const Source& s) {
  AgyIndex x; std::string text;
  if (!files.read(joinPath(joinPath(dirName(s.dir), "cache"), "conversation_metadata.json"), text)) return x;
  const json j = json::parse(text, nullptr, false);
  if (js::get(j, "conversations").is_object()) { x.list = j["conversations"]; x.ok = true; }
  return x;
}
void agyTell(Files& files, const Source& s, const AgyIndex& index, const std::string& id, json& row) {
  const json& sum = js::get(js::get(index.list, id.c_str()), "summary");
  std::string title = agy::ownTitle(agy::titlePath(s.dir, id), nullptr, files).title;       // the name it gave its tile
  if (title.empty()) title = oneLine(js::str(js::get(sum, "Title")));
  if (title.empty()) title = oneLine(js::str(js::get(sum, "Preview")));
  row["title"] = orNull(title);
  const json& uris = js::get(sum, "WorkspaceURIs");
  const bool win = s.dir.find('\\') != std::string::npos;
  // the first of its folders that is not the deck's own pause folder (pause.hpp: every Gemini tile is started with that one
  // added, and agy often lists it first)
  row["cwd"] = json();
  if (uris.is_array()) for (const json& u : uris) {
    const std::string at = u.is_string() ? fromFileUri(u.get<std::string>(), win) : std::string();
    if (at.empty() || lowerAscii(at).find("flight-deck-pause") != std::string::npos) continue;
    row["cwd"] = at; break;
  }
}
// a Grok session's folder: its summary.json says its title and folder; "" = none to show
struct GrokSum { std::string title, cwd; bool hidden = false, husk = false; };
GrokSum grokSum(Files& files, const std::string& dir) {
  GrokSum g; std::string text;
  if (!files.read(joinPath(dir, "summary.json"), text)) { g.husk = true; return g; }
  grok::View v; grok::applySummary(v, text);
  const json s = json::parse(text, nullptr, false);
  g.title = v.title; g.cwd = v.cwd; g.hidden = v.hidden;
  // an unused start, never prompted and never named (persistence.rs:1391-1400 is_unused_optimistic_husk)
  g.husk = js::get(s, "num_messages") == json(0) && v.title.empty();
  return g;
}
void codexTell(Files& files, const std::string& indexText, const std::string& id, const std::string& file, json& row) {
  row["title"] = orNull(codex::plainTitle(codex::threadName(indexText, id)));
  row["cwd"] = file.empty() ? json() : orNull(codex::rolloutCwd(file, files));
}
// a subagent's file: session_meta's `source` is an object ({"subagent": ...}), a person's is a word ("cli", "vscode", "exec")
bool codexSubagent(Files& files, const std::string& file) {
  std::string head;
  if (!files.readRange(file, 0, 8192, head)) return false;
  const size_t end = head.find('\n'); if (end != std::string::npos) head.resize(end);
  size_t at = head.find("\"source\":");
  if (at == std::string::npos) return false;
  at += 9; while (at < head.size() && head[at] == ' ') at++;
  return at < head.size() && head[at] == '{';
}
double newest(Files& files, const std::string& base) {      // a SQLite file is written through its -wal
  double t = 0;
  for (const char* end : { "", "-wal" }) { const FileStat st = files.stat(base + end); if (st.exists && st.mtimeMs > t) t = st.mtimeMs; }
  return t;
}
}

std::vector<json> elsewhere(Files& files, ProcessList& procs, const std::vector<Source>& sources, const std::set<uint32_t>& ours, const std::set<std::string>& hosted, double now) {
  std::vector<json> out;
  std::map<const Source*, AgyIndex> agyOf; std::map<const Source*, std::string> codexOf;
  for (const Live& l : live(files, procs, sources, ours)) {
    if (hosted.count(l.id)) continue;
    const Source& s = *l.source;
    json row = { { "kind", s.kind }, { "sessionId", l.id }, { "account", s.account }, { "label", s.label }, { "pid", l.pid }, { "status", "idle" }, { "statusUpdatedAt", 0 }, { "cwd", nullptr }, { "name", nullptr }, { "title", nullptr } };
    if (s.kind == "grok") {
      const std::string dir = grok::sessionFolder(s.dir, l.id, std::string(), files);
      const grok::View v = grok::readView(dir, nullptr, files);
      row["title"] = orNull(!v.title.empty() ? v.title : v.firstPrompt); row["cwd"] = orNull(v.cwd);
      row["statusUpdatedAt"] = v.lastAt;
      const std::string turn = grok::turnOf(true, 0, now, &v, false, false, true);
      if (turn == "busy" || turn == "waiting") row["status"] = turn;
      out.push_back(row);
      continue;
    }
    if (s.kind == "agy") {
      if (!agyOf.count(&s)) agyOf[&s] = agyIndex(files, s);
      agyTell(files, s, agyOf[&s], l.id, row);
      row["statusUpdatedAt"] = newest(files, joinPath(s.dir, l.id + ".db"));
      const std::optional<agy::Status> st = agy::readStatus(agy::statusFileFor(s.statusDir, std::string(), l.id), std::nullopt, files);
      const std::string turn = agy::turnOf(true, false, st ? &*st : nullptr);
      if (turn == "busy" || turn == "waiting") row["status"] = turn;
    } else {
      if (!codexOf.count(&s)) files.read(s.index, codexOf[&s]);
      const std::string file = codex::findRollout(s.dir, l.id, files);
      codexTell(files, codexOf[&s], l.id, file, row);
      const codex::View v = codex::rolloutView(file, nullptr, files);
      row["statusUpdatedAt"] = v.lastAt;
      if (row["title"].is_null()) row["title"] = orNull(v.title);
      const std::string turn = codex::shownTurn(codex::turnOf(true, 0, now, &v, false), &v);
      if (turn == "busy" || turn == "waiting") row["status"] = turn;
    }
    out.push_back(row);
  }
  return out;
}

std::vector<json> past(Files& files, ProcessList& procs, const std::vector<Source>& sources, const std::set<uint32_t>& ours, const std::set<std::string>& hosted, size_t limit) {
  std::vector<json> out;
  std::set<std::string> open = hosted;
  for (const Live& l : live(files, procs, sources, ours)) open.insert(l.id);
  struct Row { std::string id, file; double mtime; uint64_t size; };
  for (const Source& s : sources) {
    std::vector<Row> rows;
    AgyIndex index; std::string names;
    if (s.kind == "grok") {
      // every session folder under every folder's: its summary.json's time; its size, what its conversation holds
      for (const std::string& c : files.list(s.dir)) {
        const std::string cd = joinPath(s.dir, c);
        for (const std::string& id0 : files.list(cd)) {
          const std::string id = lowerAscii(id0);
          if (!grok::isSessionId(id) || open.count(id)) continue;
          const std::string d = joinPath(cd, id0);
          const FileStat st = files.stat(joinPath(d, "summary.json"));
          if (!st.exists || st.isDir) continue;
          const FileStat up = files.stat(joinPath(d, "updates.jsonl"));
          rows.push_back({ id, d, st.mtimeMs, up.exists ? up.size : st.size });
        }
      }
      std::stable_sort(rows.begin(), rows.end(), [](const Row& x, const Row& y) { return y.mtime < x.mtime; });
      size_t n = 0;
      for (const Row& r : rows) {
        if (n >= limit) break;
        const GrokSum g = grokSum(files, r.file);
        if (g.hidden || g.husk) continue;                  // a subagent's, or a start that was never used
        out.push_back({ { "kind", s.kind }, { "sessionId", r.id }, { "account", s.account }, { "label", s.label }, { "mtime", r.mtime }, { "size", r.size }, { "title", orNull(g.title) }, { "cwd", orNull(g.cwd) } });
        n++;
      }
      continue;
    }
    if (s.kind == "agy") {
      index = agyIndex(files, s);
      for (const std::string& n : files.list(s.dir)) {
        if (n.size() < 4 || n.compare(n.size() - 3, 3, ".db") != 0) continue;
        const std::string id = n.substr(0, n.size() - 3);
        if (!agy::isConversationId(id) || open.count(id)) continue;
        // a subagent's, one put away in agy, or one agy's own list does not have yet (too new to be a past session)
        if (index.ok) { const json& e = js::get(index.list, id.c_str()); if (!e.is_object() || js::get(e, "is_internal") == json(true) || js::get(js::get(e, "summary"), "Archived") == json(true)) continue; }
        const std::string f = joinPath(s.dir, n);
        const FileStat st = files.stat(f);
        if (!st.exists || st.isDir) continue;
        rows.push_back({ id, f, std::max(st.mtimeMs, newest(files, f)), st.size });
      }
    } else {
      files.read(s.index, names);
      for (const auto& kv : codex::listRollouts(s.dir, codex::FileTimes(), files, 800)) {
        const std::string id = codex::rolloutId(baseName(kv.first));
        if (id.empty() || open.count(id)) continue;
        const FileStat st = files.stat(kv.first);
        if (st.exists && !st.isDir) rows.push_back({ id, kv.first, st.mtimeMs, st.size });
      }
    }
    std::stable_sort(rows.begin(), rows.end(), [](const Row& x, const Row& y) { return y.mtime < x.mtime; });
    size_t n = 0;
    for (const Row& r : rows) {
      if (n >= limit) break;
      if (s.kind == "codex" && codexSubagent(files, r.file)) continue;
      json row = { { "kind", s.kind }, { "sessionId", r.id }, { "account", s.account }, { "label", s.label }, { "mtime", r.mtime }, { "size", r.size } };
      if (s.kind == "agy") agyTell(files, s, index, r.id, row); else codexTell(files, names, r.id, r.file, row);
      out.push_back(row); n++;
    }
  }
  return out;
}

}}}  // namespace deck::core::agentlists
