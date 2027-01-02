// core/deck/skilldrafts.cpp - see skilldrafts.hpp.
#include "skilldrafts.hpp"
#include "hash.hpp"
#include "util.hpp"

#include <algorithm>
#include <cstdint>
#include <set>

namespace deck { namespace core { namespace skilldrafts {

namespace {
std::string wordOf(const std::string& kind) { return kind == "claude" ? "Claude" : kind == "gemini" ? "Gemini" : kind == "codex" ? "Codex" : kind == "grok" ? "Grok" : kind; }
std::string under(const std::string& dir, const std::string& rel) {
  std::string at = dir, part;
  for (size_t i = 0; i <= rel.size(); i++) {
    if (i == rel.size() || rel[i] == '/') { if (!part.empty()) at = joinPath(at, part); part.clear(); } else part += rel[i];
  }
  return at;
}
std::string bytesWord(size_t n) {
  std::string s = std::to_string(n), o;
  for (size_t i = 0; i < s.size(); i++) { if (i && (s.size() - i) % 3 == 0) o += ','; o += s[i]; }
  return o + (n == 1 ? " byte" : " bytes");
}
// not part of a skill: a dot file (so never the deck's own marker), a cache
bool counts(const std::string& name) {
  if (name.empty() || name[0] == '.' || name == "__pycache__") return false;
  return !(name.size() > 4 && name.compare(name.size() - 4, 4, ".pyc") == 0);
}

// What a draft folder holds. `bad` says why it cannot be taken (a link, too much); files read so far stay in `out`.
void walk(const std::string& dir, const std::string& rel, int depth, Files& files, Draft& d, std::string& bad) {
  for (const std::string& n : files.list(dir)) {
    if (!bad.empty()) return;
    if (!counts(n)) continue;
    const std::string p = joinPath(dir, n), r = rel.empty() ? n : rel + "/" + n;
    if (files.isLink(p)) { bad = "it holds a link (" + r + "); a draft is plain files only"; return; }
    const FileStat st = files.stat(p);
    if (!st.exists) continue;
    if (st.isDir) {
      if (depth >= kMaxDepth) { bad = "its folders go deeper than a skill's do (" + r + ")"; return; }
      walk(p, r, depth + 1, files, d, bad);
      continue;
    }
    if (d.files.size() >= kMaxFiles) { bad = "it has more than " + std::to_string(kMaxFiles) + " files"; return; }
    if (st.size > kMaxFileBytes) { bad = r + " is larger than " + bytesWord(kMaxFileBytes); return; }
    skills::File f;
    if (!files.read(p, f.bytes)) { bad = r + " could not be read"; return; }
    if (f.bytes.size() > kMaxFileBytes) { bad = r + " is larger than " + bytesWord(kMaxFileBytes); return; }
    d.bytes += f.bytes.size();
    if (d.bytes > kMaxBytes) { bad = "it is larger than " + bytesWord(kMaxBytes) + " in all"; return; }
    f.hash = skills::hashOf(f.bytes);
    d.files[r] = std::move(f);
  }
}

std::string trim(const std::string& s) {
  size_t a = 0, b = s.size();
  while (a < b && (s[a] == ' ' || s[a] == '\t' || s[a] == '\r')) a++;
  while (b > a && (s[b - 1] == ' ' || s[b - 1] == '\t' || s[b - 1] == '\r')) b--;
  return s.substr(a, b - a);
}
std::vector<std::string> linesOf(const std::string& text) {
  std::vector<std::string> out; std::string line;
  for (char c : text) { if (c == '\n') { if (!line.empty() && line.back() == '\r') line.pop_back(); out.push_back(line); line.clear(); } else line += c; }
  if (!line.empty()) { if (line.back() == '\r') line.pop_back(); out.push_back(line); }
  return out;
}
// The value of `key:` in the block between the two --- lines a SKILL.md starts with; "" = no such block, or no such key.
std::string frontOf(const std::string& text, const std::string& key) {
  std::string t = text;
  if (t.compare(0, 3, "\xEF\xBB\xBF") == 0) t.erase(0, 3);
  const std::vector<std::string> ls = linesOf(t);
  if (ls.empty() || trim(ls[0]) != "---") return std::string();
  for (size_t i = 1; i < ls.size(); i++) {
    if (trim(ls[i]) == "---") break;
    if (ls[i].compare(0, key.size() + 1, key + ":") != 0) continue;
    std::string v = trim(ls[i].substr(key.size() + 1));
    if (v.size() >= 2 && ((v.front() == '"' && v.back() == '"') || (v.front() == '\'' && v.back() == '\''))) v = v.substr(1, v.size() - 2);
    return v.empty() ? std::string("?") : v;                             // (a value on the next lines: there is one)
  }
  return std::string();
}
bool isText(const std::string& b) { return b.find('\0') == std::string::npos; }

// the draft as a shipped set of one skill, so skills.hpp's own plan says what stands in each folder of the kind
skills::Shipped asShipped(const Draft& d) {
  skills::Shipped s; skills::Skill sk; sk.name = d.name; sk.files = d.files;
  s.kinds[d.kind].push_back(std::move(sk));
  return s;
}
std::vector<skills::Item> itemsOf(const Draft& d, const std::vector<skills::Target>& targets, Files& files) { return skills::plan(asShipped(d), targets, files); }

// is the folder a skill the DECK installed (its marker, and not one put there from an approved draft)
bool decksOwn(const std::string& path, Files& files) {
  const std::string m = joinPath(path, skills::kMarker); std::string text;
  if (files.isLink(m) || !files.read(m, text)) return false;
  const json j = json::parse(text, nullptr, false);
  return j.is_object() && j.contains("files") && !j.contains("draft");
}

void stateOf(Draft& d, const skills::Shipped& shipped, const std::vector<skills::Target>& targets, Files& files) {
  const auto refuse = [&d](const std::string& why) { d.state = "refused"; d.why = why; };
  if (!nameOk(d.name)) return refuse("its folder's name is not a plain skill name (letters, digits, - and _)");
  const auto md = d.files.find("SKILL.md");
  if (md == d.files.end()) return refuse("it has no SKILL.md");
  const std::string named = frontOf(md->second.bytes, "name");
  if (named.empty() || frontOf(md->second.bytes, "description").empty()) return refuse("its SKILL.md does not start with a name and a description");
  if (named != d.name) return refuse("its SKILL.md names the skill \"" + named.substr(0, 80) + "\", not \"" + d.name + "\" as its folder does");
  static const char* const retired[] = { "deck-link", "deck-board", "deck-tile-model", "deck-triggers" };
  bool decks = false;
  { const auto k = shipped.kinds.find(d.kind); if (k != shipped.kinds.end()) for (const skills::Skill& sk : k->second) if (sk.name == d.name) decks = true; }
  for (const char* r : retired) if (d.name == r) decks = true;
  if (decks) return refuse("the deck ships a skill of this name; a draft never replaces one of the deck's own");
  size_t folders = 0, there = 0, same = 0;
  for (const skills::Item& i : itemsOf(d, targets, files)) {
    if (i.shared && i.state != "linked") continue;
    if (i.state == "linked") return refuse("the installed copy, or the skills folder, is a link (" + i.path + "); the deck writes through no link");
    if (i.state != "missing" && decksOwn(i.path, files)) return refuse("the deck installed a skill of this name there (" + i.path + ")");
    folders++;
    if (i.state != "missing") there++;
    if (i.state == "same") same++;
  }
  if (!folders) return refuse("there is no " + wordOf(d.kind) + " skills folder on this computer");
  d.state = same == folders ? "same" : there ? "changes" : "new";
}

std::string hashAll(const Draft& d) {
  std::string all;
  for (const auto& f : d.files) all += f.first + "\n" + f.second.hash + "\n";
  return hexOf(sha256(all));
}

// ---------------------------------------------------------------- what differs, line by line
// "-" lines only in `a`, "+" lines only in `b`, with two lines around each change. Long texts: the middle is compared
// only when it is small enough; otherwise both are given whole.
std::string diffOf(const std::string& a, const std::string& b) {
  const std::vector<std::string> x = linesOf(a), y = linesOf(b);
  size_t pre = 0; while (pre < x.size() && pre < y.size() && x[pre] == y[pre]) pre++;
  size_t suf = 0; while (suf < x.size() - pre && suf < y.size() - pre && x[x.size() - 1 - suf] == y[y.size() - 1 - suf]) suf++;
  const size_t n = x.size() - pre - suf, m = y.size() - pre - suf;
  struct Op { char c; std::string line; };
  std::vector<Op> ops;
  for (size_t i = 0; i < pre; i++) ops.push_back({ ' ', x[i] });
  if (n * m > 4000000) {
    for (size_t i = 0; i < n; i++) ops.push_back({ '-', x[pre + i] });
    for (size_t j = 0; j < m; j++) ops.push_back({ '+', y[pre + j] });
  } else {
    std::vector<std::vector<uint32_t>> l(n + 1, std::vector<uint32_t>(m + 1, 0));
    for (size_t i = n; i-- > 0;) for (size_t j = m; j-- > 0;) l[i][j] = x[pre + i] == y[pre + j] ? l[i + 1][j + 1] + 1 : std::max(l[i + 1][j], l[i][j + 1]);
    size_t i = 0, j = 0;
    while (i < n && j < m) {
      if (x[pre + i] == y[pre + j]) { ops.push_back({ ' ', x[pre + i] }); i++; j++; }
      else if (l[i + 1][j] >= l[i][j + 1]) ops.push_back({ '-', x[pre + i++] });
      else ops.push_back({ '+', y[pre + j++] });
    }
    while (i < n) ops.push_back({ '-', x[pre + i++] });
    while (j < m) ops.push_back({ '+', y[pre + j++] });
  }
  for (size_t i = 0; i < suf; i++) ops.push_back({ ' ', x[x.size() - suf + i] });
  std::vector<bool> show(ops.size(), false);
  for (size_t i = 0; i < ops.size(); i++) if (ops[i].c != ' ') for (size_t k = i >= 2 ? i - 2 : 0; k < ops.size() && k <= i + 2; k++) show[k] = true;
  std::string out; bool gap = false;
  for (size_t i = 0; i < ops.size(); i++) {
    if (!show[i]) { gap = true; continue; }
    if (gap && !out.empty()) out += "  ...\n";
    gap = false;
    out += std::string(1, ops[i].c) + " " + ops[i].line + "\n";
  }
  return out;
}

// every file under a folder, links left out, for the copy that is kept (dot files too: the marker goes along)
void everyFile(const std::string& dir, const std::string& rel, int depth, Files& files, std::vector<std::string>& out) {
  for (const std::string& n : files.list(dir)) {
    if (out.size() >= 400) return;
    const std::string p = joinPath(dir, n), r = rel.empty() ? n : rel + "/" + n;
    if (files.isLink(p)) continue;
    const FileStat st = files.stat(p);
    if (!st.exists) continue;
    if (st.isDir) { if (depth < 8) everyFile(p, r, depth + 1, files, out); } else out.push_back(r);
  }
}
// `from` copied whole to a new folder <keep>/<what>/<kind>-<name>-<stamp>[-n]; "" = it could not be
std::string keepCopy(const std::string& from, const std::vector<std::string>& rels, const std::string& keep, const std::string& what, const Draft& d, const std::string& stamp, Files& files) {
  const std::string base = joinPath(joinPath(keep, what), d.kind + "-" + d.name + "-" + stamp);
  std::string to = base;
  for (int n = 2; files.stat(to).exists && n < 100; n++) to = base + "-" + std::to_string(n);
  if (files.stat(to).exists || !files.makeDirs(to)) return std::string();
  for (const std::string& r : rels) {
    const std::string t = under(to, r);
    if (!files.makeDirs(dirName(t)) || !files.copy(under(from, r), t)) return std::string();
  }
  return to;
}
// the draft's own files removed from the session's folder, then the folders that are empty afterwards
bool clear(const Draft& d, Files& files) {
  bool all = true; std::set<std::string> dirs;
  for (const auto& f : d.files) {
    const std::string p = under(d.dir, f.first);
    if (files.stat(p).exists && !files.remove(p)) all = false;
    for (size_t s = f.first.rfind('/'); s != std::string::npos && s > 0; s = f.first.rfind('/', s - 1)) dirs.insert(f.first.substr(0, s));
  }
  std::vector<std::string> deep(dirs.begin(), dirs.end());
  std::sort(deep.begin(), deep.end(), [](const std::string& a, const std::string& b) { return a.size() != b.size() ? a.size() > b.size() : a < b; });
  for (const std::string& x : deep) files.removeDir(under(d.dir, x));
  files.removeDir(d.dir);                                                // (refused while anything else is in it: that stays)
  return all;
}
std::string tilesWord(const Draft& d) {
  std::string s;
  for (const TileRef& t : d.tiles) s += (s.empty() ? "" : ", ") + ("\"" + (t.title.empty() ? t.id : t.title) + "\"");
  return s;
}
}  // namespace

bool nameOk(const std::string& name) {
  if (name.empty() || name.size() > 64) return false;
  const auto word = [](char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9'); };
  if (!word(name[0])) return false;
  for (char c : name) if (!word(c) && c != '-' && c != '_') return false;
  return true;
}

std::vector<Draft> find(const std::vector<Source>& sources, const skills::Shipped& shipped, const std::vector<skills::Target>& targets, Files& files) {
  std::vector<Draft> out;
  for (const Source& s : sources) {
    if (s.dir.empty() || files.isLink(s.dir) || files.isLink(dirName(s.dir))) continue;   // (.flight-deck or the folder itself a link: not read)
    size_t seen = 0;
    for (const std::string& n : files.list(s.dir)) {
      if (!counts(n)) continue;
      if (++seen > kMaxDrafts) break;
      Draft d; d.kind = s.kind; d.name = n; d.dir = joinPath(s.dir, n); d.tiles = s.tiles;
      if (files.isLink(d.dir)) { d.state = "refused"; d.why = "it is a link; a draft is plain files only"; d.hash = hashAll(d); out.push_back(std::move(d)); continue; }
      const FileStat st = files.stat(d.dir);
      if (!st.exists || !st.isDir) continue;
      const std::string md = joinPath(d.dir, "SKILL.md");
      if (files.isLink(md) || !files.isFile(md)) { if (files.isLink(md)) { d.state = "refused"; d.why = "its SKILL.md is a link"; d.hash = hashAll(d); out.push_back(std::move(d)); } continue; }
      std::string bad;
      walk(d.dir, std::string(), 0, files, d, bad);
      d.hash = hashAll(d);
      if (!bad.empty()) { d.state = "refused"; d.why = bad; }
      else stateOf(d, shipped, targets, files);
      if (s.kind == "gemini" && nameOk(n)) {               // (the folder's own copy is read before the installed one, unless it is the draft's text already)
        const std::string f = joinPath(joinPath(joinPath(joinPath(dirName(dirName(s.dir)), ".agents"), "skills"), n), "SKILL.md");
        std::string text; const auto md2 = d.files.find("SKILL.md");
        if (files.isFile(f) && !(files.read(f, text) && md2 != d.files.end() && md2->second.hash == skills::hashOf(text))) d.own = f;
      }
      out.push_back(std::move(d));
    }
  }
  return out;
}

json listOf(const std::vector<Draft>& drafts) {
  json out = json::array();
  for (const Draft& d : drafts) {
    json tiles = json::array();
    for (const TileRef& t : d.tiles) tiles.push_back({ { "id", t.id }, { "title", t.title } });
    const std::string from = tilesWord(d);
    std::string line = d.name + " (" + wordOf(d.kind) + (from.empty() ? std::string() : ", from " + from) + "): ";
    line += d.state == "new" ? "a new skill" : d.state == "changes" ? "changes the installed skill" : d.state == "same" ? "the same as the installed skill" : "cannot be installed: " + d.why;
    if (d.state != "refused") line += ", " + std::to_string(d.files.size()) + (d.files.size() == 1 ? " file, " : " files, ") + bytesWord(d.bytes);
    if (d.state != "refused" && !d.own.empty()) line += ". Sessions in its folder go on with the folder's own copy: " + d.own;
    out.push_back({ { "kind", d.kind }, { "name", d.name }, { "dir", d.dir }, { "state", d.state }, { "why", d.why }, { "hash", d.hash },
      { "files", d.files.size() }, { "bytes", d.bytes }, { "tiles", tiles }, { "own", d.own }, { "line", line } });
  }
  return out;
}

Waiting waiting(const std::vector<Source>& sources, Files& files) {
  Waiting out;
  for (const Source& s : sources) {
    if (s.dir.empty() || files.isLink(s.dir) || files.isLink(dirName(s.dir))) continue;
    size_t n = 0, seen = 0;
    for (const std::string& name : files.list(s.dir)) {
      if (!counts(name)) continue;
      if (++seen > kMaxDrafts) break;
      const std::string dir = joinPath(s.dir, name);
      if (files.isLink(dir) || files.isFile(joinPath(dir, "SKILL.md"))) n++;
    }
    out.total += n;
    if (n) for (const TileRef& t : s.tiles) out.tiles[t.id] += n;
  }
  return out;
}

std::string review(const Draft& d, const std::vector<skills::Target>& targets, Files& files) {
  std::string o = "SKILL DRAFT: " + d.name + "  (for " + wordOf(d.kind) + ")\n";
  const std::string from = tilesWord(d);
  if (!from.empty()) o += "Written by a session in: " + from + "\n";
  o += "The draft's folder: " + d.dir + "\n\n";
  o += d.state == "new" ? "It is a NEW skill: none of this name is installed for " + wordOf(d.kind) + ".\n"
    : d.state == "changes" ? "It CHANGES a skill that is installed. What differs is at the end.\n"
    : d.state == "same" ? "The installed skill is this text already: there is nothing to install.\n"
    : "IT CANNOT BE INSTALLED: " + d.why + ".\n";
  const std::vector<skills::Item> items = d.state == "refused" ? std::vector<skills::Item>() : itemsOf(d, targets, files);
  for (const skills::Item& i : items) if (!i.shared) o += "It would go to: " + i.path + (i.state == "missing" ? "" : i.state == "same" ? "  (the same text is there)" : "  (replaces what is there; that copy is kept)") + "\n";
  if (d.state != "refused" && !d.own.empty()) o += "\nTHE FOLDER HAS A COPY OF ITS OWN: " + d.own + "\nA Gemini session there reads that file before an installed skill of the same name. Install does not change it: replace that file, or remove it.\n";
  o += "\nA skill is a standing instruction: every later " + wordOf(d.kind) + " session reads it and may act on it.\n";
  o += "Nothing is installed until you press Install in Settings > Providers > Deck skills. Discard removes the draft.\n";
  o += "\nFiles: ";
  { std::string l; for (const auto& f : d.files) l += (l.empty() ? "" : ", ") + f.first + " (" + bytesWord(f.second.bytes.size()) + ")"; o += (l.empty() ? "none read" : l) + "\n"; }
  for (const auto& f : d.files) {
    o += "\n==================== " + f.first + " ====================\n";
    if (!isText(f.second.bytes)) { o += "(not text: " + bytesWord(f.second.bytes.size()) + ")\n"; continue; }
    o += f.second.bytes;
    if (f.second.bytes.empty() || f.second.bytes.back() != '\n') o += "\n";
  }
  for (const skills::Item& i : items) {
    if (i.shared || i.state == "missing" || i.state == "same") continue;
    o += "\n==================== WHAT CHANGES in " + i.path + " ====================\n";
    o += "Lines with - are in the installed copy only, lines with + in the draft only.\n";
    std::vector<std::string> has; everyFile(i.path, std::string(), 0, files, has);
    for (const auto& f : d.files) {
      const std::string p = under(i.path, f.first); std::string was;
      if (!files.stat(p).exists) { o += "\n" + f.first + ": a new file\n"; continue; }
      if (!files.read(p, was)) { o += "\n" + f.first + ": the installed one could not be read\n"; continue; }
      if (skills::hashOf(was) == f.second.hash) { o += "\n" + f.first + ": the same\n"; continue; }
      o += "\n" + f.first + ": changed\n";
      o += isText(was) && isText(f.second.bytes) ? diffOf(was, f.second.bytes) : std::string("(not text)\n");
    }
    for (const std::string& r : has) if (!d.files.count(r) && r != skills::kMarker) o += "\n" + r + ": only in the installed copy; it stays\n";
  }
  return o;
}

json install(const Draft& d, const std::vector<skills::Target>& targets, const std::string& keep, const std::string& stamp, Files& files) {
  json installed = json::array(), kept = json::array(), failed = json::array();
  if (d.state != "new" && d.state != "changes")
    return { { "ok", false }, { "installed", installed }, { "kept", kept }, { "failed", failed }, { "cleared", false },
      { "said", d.state == "same" ? "Nothing to install: the installed skill is this text already." : "Not installed: " + d.why + "." } };
  const skills::Shipped one = asShipped(d);
  const skills::Skill& sk = one.kinds.at(d.kind)[0];
  json note = { { "at", stamp }, { "hash", d.hash } };
  { json tiles = json::array(); for (const TileRef& t : d.tiles) tiles.push_back(t.title.empty() ? t.id : t.title); note["from"] = tiles; }
  for (const skills::Item& i : skills::plan(one, targets, files)) {
    if (i.shared || i.state == "same") continue;
    if (i.state == "linked") { failed.push_back(i.path); continue; }
    if (i.state != "missing") {                                          // what is there now is kept first
      std::vector<std::string> has; everyFile(i.path, std::string(), 0, files, has);
      const std::string to = keepCopy(i.path, has, keep, "replaced", d, stamp, files);
      if (to.empty()) { failed.push_back(i.path); continue; }
      kept.push_back(to);
    }
    if (skills::writeApproved(i, sk, note, files)) installed.push_back(i.path); else failed.push_back(i.path);
  }
  const bool ok = failed.empty() && !installed.empty();
  const bool cleared = ok && clear(d, files);
  std::string said = installed.empty() ? "Not installed." : "Installed " + d.name + " for " + wordOf(d.kind) + (installed.size() > 1 ? " in " + std::to_string(installed.size()) + " folders." : ".");
  if (!kept.empty()) said += " The copy it replaced is kept in " + kept[0].get<std::string>() + (kept.size() > 1 ? " (and " + std::to_string(kept.size() - 1) + " more beside it)." : ".");
  if (!failed.empty()) { said += " Could not be written: "; for (size_t n = 0; n < failed.size(); n++) said += (n ? ", " : "") + failed[n].get<std::string>(); said += ". The draft stays."; }
  else if (ok && !cleared) said += " The draft could not be removed from the session's folder.";
  else if (ok) said += d.own.empty() ? std::string(" A session of that kind sees it from its next start.") : " A session in the draft's own folder does not see it: it reads " + d.own + " first.";
  return { { "ok", ok }, { "installed", installed }, { "kept", kept }, { "failed", failed }, { "cleared", cleared }, { "said", said } };
}

json discard(const Draft& d, const std::string& keep, const std::string& stamp, Files& files) {
  std::vector<std::string> rels;
  for (const auto& f : d.files) rels.push_back(f.first);
  std::string to;
  if (!rels.empty()) {
    to = keepCopy(d.dir, rels, keep, "discarded", d, stamp, files);
    if (to.empty()) return { { "ok", false }, { "kept", "" }, { "cleared", false }, { "said", "Not discarded: a copy of the draft could not be kept first." } };
  } else if (files.isLink(d.dir)) {
    return { { "ok", false }, { "kept", "" }, { "cleared", false }, { "said", "Not discarded: the draft is a link, and the deck removes no link. Remove it in the session's folder: " + d.dir } };
  }
  const bool cleared = clear(d, files);
  return { { "ok", cleared }, { "kept", to }, { "cleared", cleared },
    { "said", cleared ? "Discarded " + d.name + (to.empty() ? "." : ". A copy is kept in " + to + ".") : "The draft could not be removed from the session's folder: " + d.dir } };
}

json act(const std::string& what, const json& args, const std::vector<Source>& sources, const skills::Shipped& shipped,
  const std::vector<skills::Target>& targets, const std::string& keep, const std::string& stamp, Files& files) {
  const auto strOf = [&args](const char* k) { return args.is_object() && args.contains(k) && args[k].is_string() ? args[k].get<std::string>() : std::string(); };
  const std::string kind = strOf("kind"), name = strOf("name"), dir = strOf("dir"), hash = strOf("hash");
  const std::vector<Draft> ds = find(sources, shipped, targets, files);
  const Draft* d = nullptr;
  for (const Draft& x : ds) if (x.kind == kind && x.name == name && x.dir == dir) d = &x;
  if (!d) return { { "ok", false }, { "said", "That draft is no longer there." } };
  if (what == "read") {
    const std::string to = joinPath(joinPath(keep, "review"), d->kind + "-" + (nameOk(d->name) ? d->name : std::string("draft")) + ".txt");
    const std::string text = review(*d, targets, files);
    if (!files.makeDirs(dirName(to)) || !files.writeAtomic(to, text)) return { { "ok", false }, { "said", "The text to read could not be written: " + to } };
    return { { "ok", true }, { "path", to }, { "hash", d->hash }, { "text", text }, { "said", "" } };
  }
  if (hash.empty() || hash != d->hash) return { { "ok", false }, { "said", "The draft changed since you read it. Read it again first." } };
  if (what == "install") return install(*d, targets, keep, stamp, files);
  if (what == "discard") return discard(*d, keep, stamp, files);
  return { { "ok", false }, { "said", "Not a thing the deck does with a draft: " + what } };
}

}}}  // namespace deck::core::skilldrafts
