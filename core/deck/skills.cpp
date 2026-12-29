// core/deck/skills.cpp - see skills.hpp. lib/skills.js is this file in JavaScript: change both.
#include "skills.hpp"
#include "hash.hpp"
#include "util.hpp"

#include <algorithm>
#include <set>

namespace deck { namespace core { namespace skills {

namespace {
const std::vector<std::string>& kindIds() { static const std::vector<std::string> k = { "claude", "gemini", "codex", "grok", "command" }; return k; }
std::string wordOf(const std::string& kind) { return kind == "claude" ? "Claude" : kind == "gemini" ? "Gemini" : kind == "codex" ? "Codex" : kind == "grok" ? "Grok" : "~/.local/bin"; }
const char* const kCommands[] = { "deck-link", "deck-tile-model", "deck-ctl", "deck-board" };   // (deck-ctl: 0.9.2, a session managing tiles)

// a '/' path under a folder, in the platform's own separators
std::string under(const std::string& dir, const std::string& rel) {
  std::string at = dir, part;
  for (size_t i = 0; i <= rel.size(); i++) {
    if (i == rel.size() || rel[i] == '/') { if (!part.empty()) at = joinPath(at, part); part.clear(); } else part += rel[i];
  }
  return at;
}
bool ships(const std::string& name, bool top) {
  if (name.empty() || name[0] == '.' || name == "tests" || name == "test" || name == "__pycache__") return false;
  if (name.size() > 4 && name.compare(name.size() - 4, 4, ".pyc") == 0) return false;
  return !(top && name == "settings.json");
}
void walk(const std::string& dir, const std::string& rel, int depth, Files& files, std::map<std::string, File>& out) {
  for (const std::string& n : files.list(dir)) {
    if (!ships(n, rel.empty())) continue;
    const std::string p = joinPath(dir, n), r = rel.empty() ? n : rel + "/" + n;
    const FileStat st = files.stat(p);
    if (!st.exists) continue;
    if (st.isDir) { if (depth < 8) walk(p, r, depth + 1, files, out); continue; }
    File f;
    if (files.read(p, f.bytes)) { f.hash = hashOf(f.bytes); out[r] = std::move(f); }
  }
}
std::string lf(const std::string& s) {
  std::string o; o.reserve(s.size());
  for (size_t i = 0; i < s.size(); i++) if (!(s[i] == '\r' && i + 1 < s.size() && s[i + 1] == '\n')) o += s[i];
  return o;
}

// ---------------------------------------------------------------- the marker
// { by, kind, version, files: { <path>: <hash> } } as installed; while files are being written also `next`, what they
// are going to be: an install cut off half way is then still the deck's own, and the next one finishes it.
// The commands share one file: { by, commands: { <name>: { version, files } } }.
std::string markerOf(const Item& i) { return joinPath(i.kind == "command" ? i.dir : i.path, kMarker); }
json readWhole(const std::string& file, Files& files) {
  std::string text;
  if (files.isLink(file) || !files.read(file, text)) return json();
  json j = json::parse(text, nullptr, false);
  return j.is_object() ? j : json();
}
json readMark(const Item& i, Files& files) {
  json m = readWhole(markerOf(i), files);
  if (!m.is_object()) return json();
  if (i.kind == "command") { const json all = m.value("commands", json()); m = all.is_object() && all.contains(i.name) ? all[i.name] : json(); }
  else if (m.value("kind", json()) != i.kind) return json();
  return m.is_object() && m.contains("files") && m["files"].is_object() ? m : json();
}
bool writeMark(const Item& i, const json& mark, Files& files) {
  const std::string file = markerOf(i);
  if (files.isLink(file)) return false;
  json whole;
  if (i.kind == "command") {
    whole = readWhole(file, files);
    if (!whole.is_object()) { if (files.stat(file).exists) return false; whole = json::object(); }   // not ours to overwrite
    if (!whole.contains("commands") || !whole["commands"].is_object()) whole["commands"] = json::object();
    whole["commands"][i.name] = mark;
  } else { whole = mark; whole["kind"] = i.kind; }
  whole["by"] = "Flight Deck";
  return files.writeAtomic(file, whole.dump(2, ' ', false, json::error_handler_t::replace) + "\n");
}
double versionOf(const json& mark) { return mark.contains("version") && mark["version"].is_number() ? mark["version"].get<double>() : 0; }
std::string strAt(const json& o, const std::string& k) { return o.is_object() && o.contains(k) && o[k].is_string() ? o[k].get<std::string>() : std::string(); }

// the hash of a file as it is now; "" = it is not there (a folder of that name: "?", no file's hash)
std::string hashAt(const std::string& path, Files& files) {
  const FileStat st = files.stat(path);
  if (!st.exists) return "";
  std::string b;
  if (st.isDir || !files.read(path, b)) return "?";
  return hashOf(b);
}
// where a skill's files start: the skill's folder, a command's: the folder it lies in
const std::string& baseOf(const Item& i) { return i.kind == "command" ? i.dir : i.path; }
// a link at the file, or at a folder between the skill's own and the file
bool linkedOn(const std::string& base, const std::string& rel, Files& files) {
  for (size_t p = rel.find('/'); p != std::string::npos; p = rel.find('/', p + 1)) if (files.isLink(under(base, rel.substr(0, p)))) return true;
  return files.isLink(under(base, rel));
}

// The state of one skill in one folder (skills.hpp THE RULES). `mark`: its marker when the state is "ours".
std::string stateOf(const Item& i, const Skill& sk, int version, Files& files, json* mark = nullptr) {
  if (files.isLink(i.path)) return "linked";
  const FileStat st = files.stat(i.path);
  if (!st.exists) return "missing";
  if (st.isDir != (i.kind != "command")) return "different";
  const std::string& base = baseOf(i);
  for (const auto& f : sk.files) if (linkedOn(base, f.first, files)) return "linked";
  // an empty folder is missing - but a listing that FAILED is empty too, so none of the files may be there either
  if (st.isDir && files.list(i.path).empty() && !files.stat(markerOf(i)).exists
    && std::none_of(sk.files.begin(), sk.files.end(), [&](const auto& f) { return files.stat(under(base, f.first)).exists; })) return "missing";
  bool same = true;
  for (const auto& f : sk.files) if (hashAt(under(base, f.first), files) != f.second.hash) { same = false; break; }
  if (same) return "same";
  const json m = readMark(i, files);
  if (!m.is_object()) return "different";
  const json was = m["files"], next = m.value("next", json());
  std::set<std::string> rels;
  for (const auto& kv : was.items()) rels.insert(kv.key());
  if (next.is_object()) for (const auto& kv : next.items()) rels.insert(kv.key());
  for (const std::string& r : rels) {
    if (linkedOn(base, r, files)) return "linked";
    const std::string h = hashAt(under(base, r), files);
    // gone: the person's doing, unless it was never written (an install cut off) or is no longer part of the skill
    if (h.empty()) { if (sk.files.count(r) && !strAt(was, r).empty()) return "different"; continue; }
    if (h != strAt(was, r) && h != strAt(next, r)) return "different";
  }
  // a file of the new version's name that the deck did not put there
  for (const auto& f : sk.files) if (!rels.count(f.first) && !hashAt(under(base, f.first), files).empty()) return "different";
  if (versionOf(m) > version) return "same";                           // a later deck's: never turned back
  if (mark) *mark = m;
  return "ours";
}

bool writeSkill(const Item& i, const Skill& sk, int version, const json& had, Files& files) {
  const std::string& base = baseOf(i);
  if (!files.makeDirs(base)) return false;
  json was = had.is_object() ? had["files"] : json::object(), next = json::object();
  // the files of an install that was cut off: each as it is now
  if (had.is_object() && had.contains("next") && had["next"].is_object()) for (const auto& kv : had["next"].items()) { const std::string h = hashAt(under(base, kv.key()), files); if (!h.empty()) was[kv.key()] = h; }
  for (const auto& f : sk.files) next[f.first] = f.second.hash;
  json mark = { { "version", had.is_object() ? json(versionOf(had)) : json(0) }, { "files", was }, { "next", next } };
  if (!writeMark(i, mark, files)) return false;
  for (const auto& f : sk.files) {
    const std::string to = under(base, f.first);
    if (linkedOn(base, f.first, files)) return false;
    if (hashAt(to, files) == f.second.hash) continue;
    if (!files.makeDirs(dirName(to))) return false;
    // a command is a script with a #! line: a shell refuses one that ends CR LF
    if (!files.writeAtomic(to, i.kind == "command" ? lf(f.second.bytes) : f.second.bytes)) return false;
    if (i.kind == "command") files.makeExecutable(to);
  }
  for (const auto& kv : next.items()) was[kv.key()] = kv.value();      // (a file no longer shipped stays, and stays the deck's)
  mark = { { "version", version }, { "files", was } };
  return writeMark(i, mark, files);
}

// the folder itself, links resolved, also when it is not there yet: its nearest parent that is, and the rest
std::string realOf(const std::string& dir, Files& files) {
  std::string at = dir, rest;
  for (int n = 0; n < 64 && !at.empty(); n++) {
    const std::string r = files.realPath(at);
    if (!r.empty()) { at = r; break; }
    const std::string up = dirName(at);
    if (up.empty() || up == at) break;
    rest = rest.empty() ? baseName(at) : joinPath(baseName(at), rest); at = up;
  }
  std::string out = rest.empty() ? at : joinPath(at, rest);
  if (pathSep() == '\\') { for (char& c : out) if (c == '/') c = '\\'; out = lowerAscii(out); }
  return out;
}
const Skill* skillOf(const Shipped& s, const Item& i) {
  const auto k = s.kinds.find(i.kind); if (k == s.kinds.end()) return nullptr;
  for (const Skill& sk : k->second) if (sk.name == i.name) return &sk;
  return nullptr;
}

// ---------------------------------------------------------------- the retired ones (skills.hpp RETIRED)
struct Retired { const char* name; const char* by; };
const Retired kRetired[] = { { "deck-link", "deck" }, { "deck-board", "deck" }, { "deck-tile-model", "deck" }, { "deck-triggers", "deck" } };
// Is the folder `dir` the deck's own copy of a skill for `kind`, as it installed it: its marker, every file the marker
// names gone or unchanged, no link in it, no install cut off. `rels`: the files the marker names.
bool oursUnchanged(const std::string& dir, const std::string& kind, Files& files, std::vector<std::string>* rels = nullptr) {
  if (files.isLink(dir)) return false;
  const FileStat st = files.stat(dir);
  if (!st.exists || !st.isDir) return false;
  Item i; i.kind = kind; i.path = dir;
  const json m = readMark(i, files);
  if (!m.is_object() || m.contains("next")) return false;
  for (const auto& kv : m["files"].items()) {
    if (linkedOn(dir, kv.key(), files)) return false;
    const std::string h = hashAt(under(dir, kv.key()), files);
    if (!h.empty() && h != strAt(m["files"], kv.key())) return false;
    if (rels) rels->push_back(kv.key());
  }
  return true;
}
// does this shipped skill replace one that is the deck's own copy in the same folder
bool replacesOurs(const Item& i, Files& files) {
  if (i.kind == "command") return false;
  for (const Retired& r : kRetired) if (i.name == r.by && oursUnchanged(joinPath(i.dir, r.name), i.kind, files)) return true;
  return false;
}
// The deck's own copy, removed: the files its marker names, the marker, then every folder that is empty afterwards,
// the deepest first. What the person added stays, and its folders with it. false = a file could not be removed (the
// marker then stays too, so the next run tries again).
bool removeOurs(const std::string& dir, const std::vector<std::string>& rels, Files& files) {
  std::set<std::string> dirs;
  for (const std::string& r : rels) {
    const std::string p = under(dir, r);
    if (files.stat(p).exists && !files.remove(p)) return false;
    for (size_t s = r.rfind('/'); s != std::string::npos && s > 0; s = r.rfind('/', s - 1)) dirs.insert(r.substr(0, s));
  }
  if (!files.remove(joinPath(dir, kMarker))) return false;
  std::vector<std::string> deep(dirs.begin(), dirs.end());
  std::sort(deep.begin(), deep.end(), [](const std::string& a, const std::string& b) { return a.size() != b.size() ? a.size() > b.size() : a < b; });
  for (const std::string& d : deep) files.removeDir(under(dir, d));       // (refused while anything is in it)
  files.removeDir(dir);
  return true;
}

// ---------------------------------------------------------------- the words
std::string plural(size_t n, const char* word) { return std::to_string(n) + " " + word + (n == 1 ? "" : "s"); }
json viewOf(const Shipped& s, const std::vector<Target>& targets, const std::vector<Item>& items) {
  json lines = json::array(); size_t missing = 0, older = 0;
  for (const std::string& kind : kindIds()) {
    const auto k = s.kinds.find(kind); if (k == s.kinds.end() || k->second.empty()) continue;
    size_t folders = 0, total = 0, gone = 0, old = 0, own = 0;
    for (const Target& t : targets) if (t.kind == kind) folders++;
    for (const Item& i : items) if (i.kind == kind) {
      total++;
      if (i.state == "missing") { gone++; if (!i.shared) missing++; }
      else if (i.state == "ours") { old++; if (!i.shared) older++; }
      else if (i.state == "different") own++;
    }
    if (!folders) { if (kind == "claude") lines.push_back("Claude: no account folder yet (Accounts, above)"); continue; }
    std::string l = kind == "command" ? "Commands in ~/.local/bin: " : wordOf(kind) + ": ";
    l += std::to_string(total - gone) + " of " + std::to_string(total) + " installed";
    if (kind != "command") l += " (" + plural(k->second.size(), "skill") + (folders > 1 ? ", " + std::to_string(folders) + " accounts" : std::string()) + ")";
    if (old) l += ", " + std::to_string(old) + " of them an older version";
    if (own) l += ", " + std::to_string(own) + " of them not the deck's copy";
    lines.push_back(l);
  }
  return { { "available", true }, { "version", s.version }, { "lines", lines }, { "missing", missing }, { "older", older } };
}
json itemJson(const Item& i) { return { { "kind", i.kind }, { "name", i.name }, { "label", i.label }, { "path", i.path }, { "state", i.state } }; }
// "ask-page (Claude vv, ms), deck-link (~/.local/bin)"
std::string names(const std::vector<Item>& items, const std::string& state = std::string()) {
  std::vector<std::pair<std::string, std::string>> o;                  // "<name> (<kind>" -> its labels
  for (const Item& i : items) {
    if (!state.empty() && i.state != state) continue;
    const std::string head = i.name + " (" + wordOf(i.kind);
    auto at = std::find_if(o.begin(), o.end(), [&](const std::pair<std::string, std::string>& x) { return x.first == head; });
    if (at == o.end()) { o.push_back({ head, std::string() }); at = o.end() - 1; }
    if (!i.label.empty()) at->second += (at->second.empty() ? " " : ", ") + i.label;
  }
  std::string s;
  for (const auto& x : o) s += (s.empty() ? "" : ", ") + x.first + x.second + ")";
  return s;
}
}  // namespace

std::string hashOf(const std::string& bytes) { return hexOf(sha256(lf(bytes))); }
bool Shipped::any() const { for (const auto& k : kinds) if (k.first != "command" && !k.second.empty()) return true; return false; }

Shipped shipped(const std::string& root, Files& files) {
  Shipped s;
  if (root.empty()) return s;
  { std::string text; json j;
    if (files.read(joinPath(joinPath(root, "skills"), "shipped.json"), text)) j = json::parse(text, nullptr, false);
    if (j.is_object() && j.contains("version") && j["version"].is_number_integer()) s.version = j["version"].get<int>(); }
  for (const std::string kind : { "claude", "gemini", "codex", "grok" }) {   // (skills-grok: row 3.3, 2026-12-17)
    const std::string dir = joinPath(root, kind == "claude" ? std::string("skills") : "skills-" + kind);
    for (const std::string& n : files.list(dir)) {
      if (!ships(n, false) || !files.isFile(joinPath(joinPath(dir, n), "SKILL.md"))) continue;
      Skill sk; sk.name = n;
      walk(joinPath(dir, n), std::string(), 0, files, sk.files);
      s.kinds[kind].push_back(std::move(sk));
    }
  }
  for (const char* n : kCommands) {
    Skill sk; sk.name = n; File f;
    if (!files.read(joinPath(joinPath(root, "bin"), n), f.bytes)) continue;
    f.hash = hashOf(f.bytes); sk.files[n] = std::move(f);
    s.kinds["command"].push_back(std::move(sk));
  }
  return s;
}

bool packaged(const std::string& root, Files& files) {
  return !root.empty() && files.isFile(joinPath(joinPath(root, "skills"), "shipped.json"))
    && !files.stat(joinPath(root, ".git")).exists && !files.isDir(joinPath(root, "core"));
}

std::vector<Item> plan(const Shipped& s, const std::vector<Target>& targets, Files& files) {
  std::vector<Item> out;
  std::map<std::string, std::string> seen;                             // a real folder -> the kind of the first target that is it
  for (const Target& t : targets) {
    const auto k = s.kinds.find(t.kind); if (k == s.kinds.end() || t.dir.empty()) continue;
    const bool dangling = files.isLink(t.dir) && files.realPath(t.dir).empty();  // a link to nowhere: nothing can be put there
    const auto was = seen.emplace(realOf(t.dir, files), t.kind);
    const bool shared = !was.second, other = shared && was.first->second != t.kind;
    for (const Skill& sk : k->second) {
      Item i; i.kind = t.kind; i.name = sk.name; i.label = t.label; i.dir = t.dir; i.path = joinPath(t.dir, sk.name); i.shared = shared;
      i.state = dangling || other ? "linked" : stateOf(i, sk, s.version, files);
      out.push_back(std::move(i));
    }
  }
  return out;
}

std::vector<std::string> hiddenLines(const Shipped& s, const std::vector<std::string>& folders, Files& files) {
  std::vector<std::string> out;
  const auto k = s.kinds.find("gemini");
  if (k == s.kinds.end() || k->second.empty()) return out;
  std::set<std::string> seen;
  for (const std::string& folder : folders) {
    if (folder.empty() || !seen.insert(pathSep() == '\\' ? lowerAscii(folder) : folder).second) continue;
    const std::string dir = joinPath(joinPath(folder, ".agents"), "skills");
    std::string names; size_t n = 0;
    for (const Skill& sk : k->second) {
      const std::string f = joinPath(joinPath(dir, sk.name), "SKILL.md");
      std::string text;
      if (!files.stat(f).exists || !files.read(f, text)) continue;
      const auto own = sk.files.find("SKILL.md");
      if (own != sk.files.end() && own->second.hash == hashOf(text)) continue;   // the deck's own text: nothing is hidden
      names += (names.empty() ? "" : ", ") + sk.name; n++;
    }
    if (n) out.push_back("Gemini: in " + folder + ", the folder's own " + names + " (.agents/skills) " + (n == 1 ? "is" : "are")
      + " read in place of the deck's. A Gemini session takes a folder's skill before yours of the same name: rename or remove the folder's copy to get the deck's.");
  }
  return out;
}

json view(const Shipped& s, const std::vector<Target>& targets, Files& files) {
  if (!s.any()) return { { "available", false }, { "version", s.version }, { "lines", json::array() }, { "missing", 0 }, { "older", 0 } };
  return viewOf(s, targets, plan(s, targets, files));
}

json apply(const Shipped& s, const std::vector<Target>& targets, Files& files, Mode mode) {
  size_t installed = 0, updated = 0; json done = json::array(), left = json::array(), failedJ = json::array();
  std::vector<Item> kept, failed;
  if (s.any()) for (const Item& i : plan(s, targets, files)) {
    if (i.shared) continue;
    if (i.state == "different" || i.state == "linked") { kept.push_back(i); left.push_back(itemJson(i)); continue; }
    // (the refresh installs nothing that is missing - but for a skill that replaces the deck's own old ones: RETIRED)
    const bool takesOver = i.state == "missing" && mode == Mode::Refresh && replacesOurs(i, files);
    if (i.state == "same" || (i.state == "missing" && mode == Mode::Refresh && !takesOver)) continue;
    const Skill* sk = skillOf(s, i); json mark;
    if (!sk || stateOf(i, *sk, s.version, files, &mark) != i.state) continue;   // it changed under the plan
    if (mode == Mode::Refresh && !takesOver && !(versionOf(mark) < s.version)) continue;
    if (!writeSkill(i, *sk, s.version, mark, files)) { failed.push_back(i); failedJ.push_back(itemJson(i)); continue; }
    (i.state == "missing" ? installed : updated)++;
    done.push_back(i.path);
  }
  // the retired ones: only where their replacement is the deck's installed copy NOW (after the writes above)
  size_t retired = 0; json gone = json::array();
  if (s.any()) for (const Item& i : plan(s, targets, files)) {
    if (i.shared || i.kind == "command" || i.state != "same") continue;
    for (const Retired& r : kRetired) {
      if (i.name != r.by) continue;
      const std::string old = joinPath(i.dir, r.name); std::vector<std::string> rels;
      if (!oursUnchanged(old, i.kind, files, &rels) || !removeOurs(old, rels, files)) continue;
      retired++; gone.push_back(old);
    }
  }
  std::string said = installed && updated ? "Installed " + std::to_string(installed) + ", updated " + std::to_string(updated) + "."
    : installed ? "Installed " + std::to_string(installed) + "." : updated ? "Updated " + std::to_string(updated) + "." : failed.empty() ? "Nothing to install." : "Nothing was installed.";
  const std::string own = names(kept, "different"), linked = names(kept, "linked"), bad = names(failed);
  if (!bad.empty()) said += " Could not be written: " + bad + ".";
  if (!own.empty()) said += " Left alone, not the deck's copy: " + own + ".";
  if (!linked.empty()) said += " Linked, left as they are: " + linked + ".";
  if (retired) said += " Removed " + std::to_string(retired) + " of the deck's own older " + (retired == 1 ? "copy" : "copies") + " that this version replaces.";
  json out = view(s, targets, files);
  out["retired"] = retired; out["gone"] = gone;
  out["installed"] = installed; out["updated"] = updated; out["done"] = done; out["left"] = left; out["failed"] = failedJ; out["said"] = said;
  return out;
}

bool writeApproved(const Item& i, const Skill& sk, const json& note, Files& files) {
  if (i.kind == "command" || i.shared || i.state == "linked" || files.isLink(i.path)) return false;
  const json had = readMark(i, files);                                 // an earlier approved copy's: its files stay named
  if (!writeSkill(i, sk, 0, had, files)) return false;
  json mark = readMark(i, files);
  if (!mark.is_object()) return false;
  mark["draft"] = note;
  return writeMark(i, mark, files);
}

}}}  // namespace deck::core::skills
