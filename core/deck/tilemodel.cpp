// core/deck/tilemodel.cpp - see tilemodel.hpp. lib/tilemodel.js, function for function.
#include "tilemodel.hpp"
#include "util.hpp"
#include "../session/jsutil.hpp"
#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdio>
#include <map>
#include <tuple>

namespace deck { namespace core {

namespace js = deck::session::js;
using ojson = nlohmann::ordered_json;

const char* const kTileModelDir = "tile-model";

namespace {
inline bool isDigit(char c) { return c >= '0' && c <= '9'; }
inline bool isHex(char c) { return isDigit(c) || ((c | 32) >= 'a' && (c | 32) <= 'f'); }
std::string lowerTrim(const json& v) {
  std::string s;
  if (v.is_string()) s = v.get<std::string>();
  else if (v.is_number() || v.is_boolean()) s = v.dump();
  size_t a = 0, b = s.size();
  while (a < b && std::isspace((unsigned char)s[a])) a++;
  while (b > a && std::isspace((unsigned char)s[b - 1])) b--;
  s = s.substr(a, b - a);
  for (char& c : s) c = (char)std::tolower((unsigned char)c);
  return s;
}
bool defaultWord(const std::string& s) { return s == "default" || s == "account" || s == "account-default" || s == "none" || s == "clear"; }
bool endsWith(const std::string& s, const std::string& suf) { return s.size() >= suf.size() && s.compare(s.size() - suf.size(), suf.size(), suf) == 0; }
json refusal(const std::string& why) { return { { "ok", false }, { "error", why } }; }
}  // namespace

const std::vector<ModelChoice>& tileModels() {
  // `opus` and `sonnet` are the newest of their kind (5.6 since 2026-12-24); the one before stays under its full id only (no alias: "")
  static const std::vector<ModelChoice> m = { { "claude-opus-5-6", "Opus 5.6", "opus" }, { "claude-opus-5-5", "Opus 5.5", "" },
    { "claude-sonnet-5-6", "Sonnet 5.6", "sonnet" }, { "claude-sonnet-5-5", "Sonnet 5.5", "" },
    { "claude-haiku-5-5", "Haiku 5.5", "haiku" }, { "claude-fable-5-2", "Fable 5.2", "fable" } };
  return m;
}
const std::vector<std::string>& tileEfforts() {
  static const std::vector<std::string> e = { "low", "medium", "high", "xhigh", "max" };
  return e;
}

// ---------------------------------------------------------------- the list grows (lib/tilemodel.js, the same names)
namespace {
constexpr size_t kListMax = 40, kNameMax = 40;
bool userIdOk(const std::string& s) {            // USER_ID_RE /^[a-z0-9][a-z0-9._:\[\]-]{1,79}$/
  if (s.size() < 2 || s.size() > 80) return false;
  auto an = [](char c) { return (c >= 'a' && c <= 'z') || isDigit(c); };
  if (!an(s[0])) return false;
  for (size_t i = 1; i < s.size(); i++) { const char c = s[i]; if (!(an(c) || c == '.' || c == '_' || c == ':' || c == '[' || c == ']' || c == '-')) return false; }
  return true;
}
bool familyWord(const std::string& s) {          // FAMILY_RE /^[a-z]{3,16}$/
  if (s.size() < 3 || s.size() > 16) return false;
  for (char c : s) if (c < 'a' || c > 'z') return false;
  return true;
}
std::string trimSp(const std::string& s) { size_t a = 0, b = s.size(); while (a < b && std::isspace((unsigned char)s[a])) a++; while (b > a && std::isspace((unsigned char)s[b - 1])) b--; return s.substr(a, b - a); }
std::string lowerAsc(std::string s) { for (char& c : s) c = (char)std::tolower((unsigned char)c); return s; }
size_t utf16Len(const std::string& s) {           // what a JS string's .length says
  size_t n = 0;
  for (unsigned char c : s) { if ((c & 0xC0) == 0x80) continue; n += c >= 0xF0 ? 2 : 1; }
  return n;
}
int familyRank(const std::string& f) { static const char* const order[] = { "opus", "sonnet", "haiku", "fable" }; for (int i = 0; i < 4; i++) if (f == order[i]) return i; return -1; }
}  // namespace

bool parseModelId(const std::string& id, ModelIdParts* out) {   // /^claude-([a-z]{3,16})-(\d{1,2})-(\d{1,2})$/
  if (id.compare(0, 7, "claude-") != 0) return false;
  size_t i = 7; const size_t a = i;
  while (i < id.size() && id[i] >= 'a' && id[i] <= 'z') i++;
  if (i - a < 3 || i - a > 16 || i >= id.size() || id[i] != '-') return false;
  const size_t b = ++i;
  while (i < id.size() && isDigit(id[i])) i++;
  if (i - b < 1 || i - b > 2 || i >= id.size() || id[i] != '-') return false;
  const size_t c = ++i;
  while (i < id.size() && isDigit(id[i])) i++;
  if (i - c < 1 || i - c > 2 || i != id.size()) return false;
  if (out) { out->family = id.substr(a, b - 1 - a); out->major = std::atoi(id.substr(b, c - 1 - b).c_str()); out->minor = std::atoi(id.substr(c).c_str()); }
  return true;
}
std::string derivedModelName(const std::string& id) {
  ModelIdParts p;
  if (!parseModelId(id, &p)) return id;
  std::string f = p.family; f[0] = (char)std::toupper((unsigned char)f[0]);
  return f + " " + std::to_string(p.major) + "." + std::to_string(p.minor);
}
json parseUserModelRows(const json& textIn) {
  json rows = json::array(), hide = json::array(), pins = json::array(), bad = json::array();
  const std::string text = textIn.is_string() ? textIn.get<std::string>() : (textIn.is_number() || textIn.is_boolean()) ? textIn.dump() : std::string();
  size_t at = 0;
  while (at <= text.size()) {
    size_t end = text.find_first_of("\r\n;", at);
    if (end == std::string::npos) end = text.size();
    std::string line = text.substr(at, end - at);
    at = end + 1;
    for (char& ch : line) if ((unsigned char)ch < 0x20 || ch == 0x7f) ch = ' ';
    line = trimSp(line);
    if (line.empty()) continue;
    if (line[0] == '-') {
      const std::string id = lowerAsc(trimSp(line.substr(1)));
      if (userIdOk(id)) { bool have = false; for (const json& h : hide) if (h == json(id)) have = true; if (!have) hide.push_back(id); } else bad.push_back(line);
      continue;
    }
    const size_t eq = line.rfind('=');
    const std::string id = lowerAsc(trimSp(eq == std::string::npos ? line : line.substr(eq + 1)));
    std::string left;
    if (eq != std::string::npos) { bool sp = false; for (char ch : line.substr(0, eq)) { if (std::isspace((unsigned char)ch)) { sp = true; continue; } if (sp && !left.empty()) left += ' '; sp = false; left += ch; } }
    // (an id alone must have the shape, so a stray word is not taken for one; with a name before it, any id Claude Code takes)
    if (!userIdOk(id) || utf16Len(left) > kNameMax || (eq == std::string::npos && !parseModelId(id))) { bad.push_back(line); continue; }
    if (familyWord(left)) pins.push_back({ { "word", left }, { "id", id } });
    else rows.push_back({ { "id", id }, { "name", left } });
  }
  return { { "rows", rows }, { "hide", hide }, { "pins", pins }, { "bad", bad } };
}
ModelList buildModels(const json& published, const json& learned, const json& user) {
  struct Row { ModelRow m; size_t n; bool proven; };
  std::vector<Row> by;
  auto find = [&](const std::string& id) -> Row* { for (Row& r : by) if (r.m.id == id) return &r; return nullptr; };
  // proven: a built-in row, one a session of this deck ran, or the person's own (a row only on the published list is not)
  auto add = [&](const std::string& id, const std::string& name, const char* from) { Row r; r.m.id = id; r.m.name = name; r.m.from = from; r.n = by.size(); r.proven = std::string(from) != "published"; by.push_back(r); };
  for (const ModelChoice& m : tileModels()) add(m.id, m.name, "built-in");
  auto take = [&](const json& ids, const char* from) {
    if (!ids.is_array()) return;
    size_t n = 0;
    for (const json& v : ids) {
      if (!v.is_string() || n >= kListMax) continue;
      const std::string id = lowerAsc(trimSp(v.get<std::string>()));
      if (!parseModelId(id)) continue;
      n++;
      if (Row* had = find(id)) { if (std::string(from) != "published") had->proven = true; }
      else add(id, derivedModelName(id), from);
    }
  };
  take(published, "published");
  take(learned, "learned");
  const json u = parseUserModelRows(user);
  { size_t k = 0;
    for (const json& r : u["rows"]) {
      if (k++ >= kListMax) break;
      const std::string id = js::str(js::get(r, "id")), name = js::str(js::get(r, "name"));
      if (Row* had = find(id)) { if (!name.empty()) had->m.name = name; had->proven = true; }
      else add(id, name.empty() ? derivedModelName(id) : name, "yours");
    } }
  for (const json& h : u["hide"]) if (Row* r = find(js::str(h))) r->m.hidden = true;
  // the order: by family (the menu's four, then any other by name), the newest first; an id of no such shape after them, as given
  using Rank = std::tuple<int, std::string, int, int, size_t>;
  auto rank = [](const Row& r) -> Rank {
    ModelIdParts p;
    if (!parseModelId(r.m.id, &p)) return Rank(2, "", 0, 0, r.n);
    const int f = familyRank(p.family);
    return Rank(f < 0 ? 1 : 0, f < 0 ? p.family : std::string(1, (char)('a' + f)), -p.major, -p.minor, r.n);
  };
  std::stable_sort(by.begin(), by.end(), [&](const Row& a, const Row& b) { return rank(a) < rank(b); });
  // the family words: the person's own choice, else the newest shown row of the family that is proven here, else the newest
  // shown, else the newest (a family the deck knows from the published list alone, or with every row hidden, keeps its word)
  std::vector<std::pair<std::string, size_t>> words;      // in the order they came to be (a JS Map)
  auto word = [&](const std::string& w) -> std::pair<std::string, size_t>* { for (auto& x : words) if (x.first == w) return &x; return nullptr; };
  { std::vector<std::pair<std::string, std::vector<size_t>>> fams;
    for (size_t i = 0; i < by.size(); i++) {
      ModelIdParts p;
      if (!parseModelId(by[i].m.id, &p)) continue;
      bool put = false; for (auto& f : fams) if (f.first == p.family) { f.second.push_back(i); put = true; }
      if (!put) fams.push_back({ p.family, { i } });
    }
    for (const auto& f : fams) {
      size_t pick = f.second[0]; bool got = false;
      for (size_t i : f.second) if (!by[i].m.hidden && by[i].proven) { pick = i; got = true; break; }
      if (!got) for (size_t i : f.second) if (!by[i].m.hidden) { pick = i; break; }
      words.push_back({ f.first, pick });
    } }
  for (const json& pin : u["pins"]) {
    const std::string id = js::str(js::get(pin, "id")), w = js::str(js::get(pin, "word"));
    for (size_t i = 0; i < by.size(); i++) if (by[i].m.id == id) { if (auto* cur = word(w)) cur->second = i; else words.push_back({ w, i }); break; }
  }
  for (const auto& x : words) by[x.second].m.words.push_back(x.first);
  ModelList out;
  for (Row& r : by) { r.m.alias = r.m.words.empty() ? std::string() : r.m.words[0]; out.push_back(r.m); }
  return out;
}
json modelsJson(const ModelList& list) {
  json a = json::array();
  for (const ModelRow& m : list) a.push_back({ { "id", m.id }, { "name", m.name }, { "alias", m.alias }, { "words", m.words }, { "hidden", m.hidden }, { "from", m.from } });
  return a;
}

Clean cleanModel(const json& v, std::string& out, const ModelList* list) {
  out.clear();
  if (v.is_null()) return Clean::Default;
  const std::string s = lowerTrim(v);
  if (s.empty()) return Clean::Unknown;
  if (defaultWord(s)) return Clean::Default;
  if (list) {
    for (const ModelRow& m : *list) if (s == m.id) { out = m.id; return Clean::Value; }
    for (const ModelRow& m : *list) for (const std::string& w : m.words) if (s == w) { out = m.id; return Clean::Value; }
    return Clean::Unknown;
  }
  for (const ModelChoice& m : tileModels()) if (s == m.id || s == m.alias) { out = m.id; return Clean::Value; }
  return Clean::Unknown;
}
Clean cleanEffort(const json& v, std::string& out) {
  out.clear();
  if (v.is_null()) return Clean::Default;
  const std::string s = lowerTrim(v);
  if (s.empty()) return Clean::Unknown;
  if (defaultWord(s)) return Clean::Default;
  for (const std::string& e : tileEfforts()) if (s == e) { out = e; return Clean::Value; }
  return Clean::Unknown;
}
std::string storedModel(const json& v, const ModelList* list) { std::string o; return cleanModel(v, o, list) == Clean::Value ? o : std::string(); }
std::string storedEffort(const json& v) { std::string o; return cleanEffort(v, o) == Clean::Value ? o : std::string(); }
std::string modelName(const std::string& id, const ModelList* list) {
  if (list) { for (const ModelRow& m : *list) if (id == m.id) return m.name; return id; }
  for (const ModelChoice& m : tileModels()) if (id == m.id) return m.name;
  return id;
}

json tileModelPlan(const std::string& curModel, const std::string& curEffort, const json& change, const ModelList* list) {
  std::string model = curModel, effort = curEffort;
  const json empty = json::object();
  const json& c = change.is_object() ? change : empty;
  if (js::get(c, "default") == json(true)) { model.clear(); effort.clear(); }
  if (c.find("model") != c.end()) {
    std::string m;
    const Clean k = cleanModel(c["model"], m, list);
    if (k == Clean::Unknown) {
      std::string words = "opus, sonnet, haiku, fable";
      if (list) { words.clear(); for (const ModelRow& r : *list) for (const std::string& w : r.words) words += (words.empty() ? "" : ", ") + w; }
      return refusal("unknown model " + c["model"].dump() + " (" + words + (words.empty() ? "" : ", ") + "or default)");
    }
    model = m;
  }
  if (c.find("effort") != c.end()) {
    std::string e;
    const Clean k = cleanEffort(c["effort"], e);
    if (k == Clean::Unknown) return refusal("unknown effort " + c["effort"].dump() + " (low, medium, high, xhigh, max, or default)");
    effort = e;
  }
  return { { "ok", true }, { "model", model }, { "effort", effort }, { "changed", model != curModel || effort != curEffort } };
}

json tileModelStep(const std::vector<std::string>& pending, const json& views, double now) {
  std::map<std::string, json> by;
  if (views.is_array()) for (const json& v : views) if (v.is_object()) by[js::str(js::get(v, "id"))] = v;
  json refresh = json::array(), drop = json::array();
  for (const std::string& id : pending) {
    auto it = by.find(id);
    if (it == by.end()) { drop.push_back(id); continue; }
    const json& v = it->second;
    // a Gemini tile waits like a Claude one: its `ready` is agy idle at its prompt
    // (a Codex or Grok tile's own model and effort since release 41: restarted at its next idle as the others are)
    const json& k = js::get(v, "kind");
    if ((k != json("claude") && k != json("agy") && k != json("codex") && k != json("grok")) || js::truthy(js::get(v, "asleep"))) { drop.push_back(id); continue; }
    if (!js::truthy(js::get(v, "running"))) { refresh.push_back(id); continue; }
    const json& lk = js::get(v, "lastKeyAt");
    const bool typed = lk.is_number() && lk.get<double>() != 0 && now - lk.get<double>() < kTileModelTypingMs;
    const json& bg = js::get(v, "background");
    if (js::truthy(js::get(v, "ready")) && !(bg.is_number() && bg.get<double>() > 0) && !js::truthy(js::get(v, "talking")) && !typed) refresh.push_back(id);
  }
  return { { "refresh", refresh }, { "drop", drop } };
}

bool tileModelIdOk(const std::string& id) {
  // /^tm-\d{8}T\d{6}Z-[0-9a-f]{4}$/i
  if (id.size() != 3 + 8 + 1 + 6 + 1 + 1 + 4 || id.compare(0, 3, "tm-") != 0) return false;
  for (size_t i = 3; i < 11; i++) if (!isDigit(id[i])) return false;
  if ((id[11] | 32) != 't') return false;
  for (size_t i = 12; i < 18; i++) if (!isDigit(id[i])) return false;
  if ((id[18] | 32) != 'z' || id[19] != '-') return false;
  for (size_t i = 20; i < 24; i++) if (!isHex(id[i])) return false;
  return true;
}
static bool tileIdOk(const std::string& s) {      // /^[0-9a-f-]{8,64}$/i
  if (s.size() < 8 || s.size() > 64) return false;
  for (char c : s) if (!(isHex(c) || c == '-')) return false;
  return true;
}

json tileModelCheckRequest(const json& raw, const std::string& id, double now, const ModelList* list) {
  if (!raw.is_object()) return refusal("not a request");
  if (js::str(js::get(raw, "id")) != id || !tileModelIdOk(id)) return refusal("the request names another id");
  if (js::get(raw, "kind") != json("tile-model")) return refusal("unknown kind " + (raw.contains("kind") ? raw["kind"].dump() : std::string("undefined")));
  const json& ex = js::get(raw, "expiresAt");
  if (ex.is_string()) {
    // Date.parse of an ISO stamp: YYYY-MM-DDTHH:MM:SS(.mmm)Z
    const std::string s = ex.get<std::string>();
    int Y = 0, M = 0, D = 0, h = 0, mi = 0, se = 0;
    if (std::sscanf(s.c_str(), "%d-%d-%dT%d:%d:%d", &Y, &M, &D, &h, &mi, &se) == 6) {
      auto days = [](int y, int m, int d) { y -= m <= 2; const int era = (y >= 0 ? y : y - 399) / 400; const unsigned yoe = (unsigned)(y - era * 400); const unsigned doy = (153u * (unsigned)(m + (m > 2 ? -3 : 9)) + 2) / 5 + (unsigned)d - 1; const unsigned doe = yoe * 365 + yoe / 4 - yoe / 100 + doy; return (double)era * 146097 + (double)doe - 719468; };
      const double t = ((days(Y, M, D) * 24 + h) * 60 + mi) * 60000.0 + se * 1000.0;
      if (now > t) return refusal("expired: the session stopped waiting for it");
    }
  }
  const std::string tile = js::str(js::get(raw, "tile"));
  if (!tileIdOk(tile)) return refusal("no tile id (CLAUDE_DECK_TILE)");
  json change = json::object();
  if (js::get(raw, "default") == json(true)) change["default"] = true;
  for (const char* k : { "model", "effort" }) {
    const json& v = js::get(raw, k);
    if (raw.contains(k) && !v.is_null() && !(v.is_string() && v.get<std::string>().empty())) change[k] = v;
  }
  if (change.empty()) return refusal("nothing asked: give a model, an effort or default");
  const json p = tileModelPlan("", "", change, list);
  if (!js::truthy(js::get(p, "ok"))) return p;
  std::string lower = tile; for (char& c : lower) c = (char)std::tolower((unsigned char)c);
  std::string by = js::str(js::get(raw, "by"));
  std::string collapsed; bool sp = false;
  for (char c : by) { if (std::isspace((unsigned char)c)) { sp = true; continue; } if (sp && !collapsed.empty()) collapsed += ' '; sp = false; collapsed += c; }
  if (collapsed.size() > 80) collapsed.resize(80);
  return { { "ok", true }, { "req", { { "id", id }, { "tile", lower }, { "change", change }, { "by", collapsed } } } };
}

// ---------------------------------------------------------------- the inbox
TileModelInbox::TileModelInbox(Files& files, Clock& clock, std::string dir, std::function<json(const json&)> apply, std::function<const ModelList*()> models)
  : files_(files), clock_(clock), dir_(std::move(dir)), apply_(std::move(apply)), models_(std::move(models)) {}

void TileModelInbox::start() { files_.makeDirs(dir_); drain(); }

std::vector<json> TileModelInbox::drain() {
  std::vector<json> done;
  if (busy_) return done;
  busy_ = true;
  struct Free { bool& b; ~Free() { b = false; } } freeIt{ busy_ };
  const std::vector<std::string> names = files_.list(dir_);
  static const char kRequest[] = ".request.json";
  for (const std::string& n : names) {
    if (!endsWith(n, kRequest)) continue;
    const std::string id = n.substr(0, n.size() - (sizeof kRequest - 1));
    if (!tileModelIdOk(id)) continue;
    const std::string taken = joinPath(dir_, id + ".taken.json"), ackFile = joinPath(dir_, id + ".ack.json");
    if (!files_.rename(joinPath(dir_, n), taken)) continue;
    json raw;
    { std::string body;
      if (files_.read(taken, body)) {
        if (body.compare(0, 3, "\xEF\xBB\xBF") == 0) body.erase(0, 3);
        raw = json::parse(body, nullptr, false);
        if (raw.is_discarded()) raw = json();
      } }
    const double nowMs = clock_.nowMs();
    const json c = tileModelCheckRequest(raw, id, nowMs, models_ ? models_() : nullptr);
    const bool checked = js::truthy(js::get(c, "ok"));
    json res;
    if (!checked) res = refusal(js::str(js::get(c, "error")));
    else {
      try { res = apply_ ? apply_(c["req"]) : json(); if (!js::truthy(res)) res = refusal("nothing applied"); }
      catch (const std::exception& e) { std::string w = e.what(); if (w.size() > 300) w.resize(300); res = refusal(w.empty() ? "Error" : w); }
      catch (...) { res = refusal("refused"); }
    }
    const std::string at = isoTime(clock_.nowMs());
    ojson ack;
    ack["id"] = id;
    if (js::truthy(js::get(res, "ok"))) {
      ack["ok"] = true;
      ack["tileId"] = js::truthy(js::get(res, "tileId")) ? ojson(js::get(res, "tileId")) : ojson();
      ack["model"] = js::truthy(js::get(res, "model")) ? ojson(js::get(res, "model")) : ojson();
      ack["effort"] = js::truthy(js::get(res, "effort")) ? ojson(js::get(res, "effort")) : ojson();
      ack["applies"] = js::truthy(js::get(res, "applies")) ? ojson(js::get(res, "applies")) : ojson("at the next idle");
    } else { ack["ok"] = false; ack["error"] = js::truthy(js::get(res, "error")) ? ojson(js::get(res, "error")) : ojson("refused"); }
    ack["at"] = at;
    if (files_.write(ackFile + ".tmp", ack.dump())) files_.rename(ackFile + ".tmp", ackFile);
    files_.remove(taken);
    ojson row;
    row["at"] = isoTime(clock_.nowMs()); row["id"] = id;
    row["tile"] = checked ? ojson(c["req"]["tile"]) : ojson(); row["by"] = checked ? ojson(c["req"]["by"]) : ojson();
    row["ok"] = ack["ok"];
    if (ack["ok"].get<bool>()) { row["model"] = ack["model"]; row["effort"] = ack["effort"]; row["applies"] = ack["applies"]; } else row["error"] = ack["error"];
    { const std::string file = joinPath(dir_, "log.jsonl"); std::string all; if (!files_.read(file, all)) all.clear(); files_.write(file, all + row.dump() + "\n"); }
    done.push_back(json::parse(ack.dump()));
  }
  // answers nobody read and stranded taken files older than a day
  for (const std::string& n : names) {
    if (!endsWith(n, ".ack.json") && !endsWith(n, ".taken.json")) continue;
    const std::string p = joinPath(dir_, n);
    const FileStat st = files_.stat(p);
    if (st.exists && !st.isDir && clock_.nowMs() - st.mtimeMs > kTileModelPruneMs) files_.remove(p);
  }
  return done;
}

}}  // namespace deck::core
