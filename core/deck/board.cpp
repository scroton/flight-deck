// core/deck/board.cpp — the board's list (board.hpp says what it is).
#include "board.hpp"
#include "../session/jsutil.hpp"
#include <algorithm>
#include <cmath>
#include <stdexcept>

namespace deck { namespace core {

namespace js = deck::session::js;

const char* const kBoardFile = "board.json";
const char* const kBoardLogFile = "board-log.jsonl";
const char* const kBoardLogOld = "board-log.1.jsonl";

namespace {
size_t units(const std::string& s) { size_t n = 0; for (size_t i = 0; i < s.size();) { n += js::nextCodePoint(s, i) >= 0x10000 ? 2 : 1; } return n; }
std::string str(const json& j, const char* k) { return j.is_object() && j.contains(k) && j[k].is_string() ? j[k].get<std::string>() : std::string(); }
double num(const json& j, const char* k) { return j.is_object() && j.contains(k) && j[k].is_number() && std::isfinite(j[k].get<double>()) ? j[k].get<double>() : 0; }
// a line of text for a terminal: no control character but the line break and the tab
std::string clean(const std::string& s) {
  std::string out; out.reserve(s.size());
  for (unsigned char c : s) { if (c == '\r') continue; out += (c < 0x20 && c != '\n' && c != '\t') || c == 0x7F ? ' ' : (char)c; }
  return js::trim(out);
}
std::string ago(double ms) {
  if (ms < 60000) return "just now";
  if (ms < 3600000) return std::to_string((int)(ms / 60000)) + " min ago";
  if (ms < 48 * 3600000.0) return std::to_string((int)(ms / 3600000)) + " h ago";
  return std::to_string((int)(ms / (24 * 3600000.0))) + " days ago";
}
}  // namespace

std::string Board::idOf(int n) { std::string d = std::to_string(n < 0 ? 0 : n); while (d.size() < 4) d = "0" + d; return "b-" + d; }
int Board::numOf(const std::string& id) {
  std::string s = js::trim(id);
  if (s.size() > 2 && (s[0] == 'b' || s[0] == 'B') && s[1] == '-') s = s.substr(2);
  else if (!s.empty() && (s[0] == '#' || s[0] == '@')) s = s.substr(1);
  if (s.size() > 2 && (s[0] == 'b' || s[0] == 'B') && s[1] == '-') s = s.substr(2);   // "@b-0007"
  if (s.empty() || s.size() > 9) return 0;
  for (char c : s) if (c < '0' || c > '9') return 0;
  return std::atoi(s.c_str());
}

void Board::load(const json& j) {
  lines_.clear(); seen_.clear(); hinted_.clear(); told_.clear(); next_ = 1;
  if (!j.is_object()) return;
  if (j.contains("lines") && j["lines"].is_array()) for (const json& x : j["lines"]) {
    if (!x.is_object()) continue;
    BoardLine l;
    l.n = (int)num(x, "n"); l.at = num(x, "at"); l.user = x.contains("user") && x["user"] == json(true);
    l.tile = str(x, "tile"); l.title = str(x, "title"); l.account = str(x, "account"); l.kind = str(x, "kind"); l.session = str(x, "session");
    l.replyTo = (int)num(x, "replyTo"); l.text = str(x, "text"); l.all = x.contains("all") && x["all"] == json(true);
    if (x.contains("to") && x["to"].is_array()) for (const json& t : x["to"]) if (!str(t, "tile").empty()) l.to.push_back({ str(t, "tile"), str(t, "title") });
    if (l.n <= 0 || l.text.empty() || (!lines_.empty() && l.n <= lines_.back().n)) continue;
    lines_.push_back(l);
  }
  next_ = std::max(newest() + 1, (int)num(j, "next"));
  if (next_ < 1) next_ = 1;
  auto marks = [&](const char* k, std::map<std::string, int>& into) {
    if (!j.contains(k) || !j[k].is_object()) return;
    for (auto it = j[k].begin(); it != j[k].end(); ++it) if (it.value().is_number()) into[it.key()] = (int)it.value().get<double>();
  };
  marks("seen", seen_); marks("hinted", hinted_); marks("told", told_);
}

json Board::toJSON() const {
  json L = json::array();
  for (const BoardLine& l : lines_) {
    json x = { { "n", l.n }, { "at", l.at }, { "text", l.text } };
    if (l.user) x["user"] = true;
    else { x["tile"] = l.tile; x["title"] = l.title; x["account"] = l.account; x["kind"] = l.kind; x["session"] = l.session; }
    if (l.replyTo) x["replyTo"] = l.replyTo;
    if (l.all) x["all"] = true;
    if (!l.to.empty()) { x["to"] = json::array(); for (const auto& t : l.to) x["to"].push_back({ { "tile", t.first }, { "title", t.second } }); }
    L.push_back(x);
  }
  json s = json::object(), h = json::object(), t = json::object();
  for (const auto& kv : seen_) s[kv.first] = kv.second;
  for (const auto& kv : hinted_) h[kv.first] = kv.second;
  for (const auto& kv : told_) t[kv.first] = kv.second;
  return { { "v", 1 }, { "next", next_ }, { "lines", L }, { "seen", s }, { "hinted", h }, { "told", t } };
}

const BoardLine* Board::line(int n) const {
  for (const BoardLine& l : lines_) if (l.n == n) return &l;
  return nullptr;
}

const BoardLine& Board::post(const json& author, const std::string& raw, int replyTo, double now, const std::vector<std::pair<std::string, std::string>>& to, bool all) {
  const std::string text = clean(raw);
  if (text.empty()) throw std::runtime_error("an empty line");
  if (units(text) > kBoardTextMax) throw std::runtime_error("over " + std::to_string(kBoardTextMax) + " characters: put the long part in a file and post its path");
  if (replyTo && !line(replyTo)) throw std::runtime_error("no line " + idOf(replyTo) + " on the board (it may be over a week old; deck-board read --all shows what is kept)");
  BoardLine l;
  if (to.size() > kBoardToMax) throw std::runtime_error("a line can be for " + std::to_string(kBoardToMax) + " sessions at most");
  const bool user = author.is_object() && author.contains("user") && author["user"] == json(true);
  if (!user && str(author, "id").empty()) throw std::runtime_error("the deck does not know who is posting");
  if (all) {                                           // for every session: it costs each of them a step, so short and rare
    if (replyTo) throw std::runtime_error("a reply goes to the session whose line it answers, not to every session");
    if (!to.empty()) throw std::runtime_error("a line is for every session (--everyone) or for the sessions named with --to, not both");
    if (units(text) > kBoardEveryoneMax) throw std::runtime_error("a line for every session holds " + std::to_string(kBoardEveryoneMax) + " characters (this one has " + std::to_string(units(text))
      + "): say what every session must know or do, and put the rest in a file or in a second line and name it");
    size_t mine = 0;
    if (!user) for (const BoardLine& o : lines_) if (o.all && !o.user && o.tile == str(author, "id") && now - o.at < 3600000.0) mine++;
    if (mine >= kBoardEveryonePerHour) throw std::runtime_error("a session posts " + std::to_string(kBoardEveryonePerHour) + " lines for every session in an hour at most: name who this one is for with --to, or post it for nobody in particular");
  }
  l.n = next_++; l.at = now; l.replyTo = replyTo; l.text = text; l.to = to; l.all = all;
  if (user) l.user = true;
  else {
    l.tile = str(author, "id"); l.title = str(author, "title"); l.account = str(author, "account"); l.kind = str(author, "kind"); l.session = str(author, "sessionId");
    seen_[l.tile] = std::max(seen(l.tile), 0);       // (its own line never counts as unread for it: unread() leaves it out)
  }
  lines_.push_back(l);
  return lines_.back();
}

int Board::seen(const std::string& tile) const { const auto it = seen_.find(tile); return it == seen_.end() ? 0 : it->second; }
int Board::hinted(const std::string& tile) const { const auto it = hinted_.find(tile); return it == hinted_.end() ? 0 : it->second; }

std::vector<const BoardLine*> Board::unread(const std::string& tile, bool all) const {
  std::vector<const BoardLine*> out;
  const int after = all ? 0 : seen(tile);
  for (const BoardLine& l : lines_) if (l.n > after && (all || ((l.user || l.tile != tile) && (l.to.empty() || isFor(l, tile))))) out.push_back(&l);
  return out;
}

std::vector<const BoardLine*> Board::others(const std::string& tile) const {
  std::vector<const BoardLine*> out; const int after = seen(tile);
  for (const BoardLine& l : lines_) if (l.n > after && !l.to.empty() && !isFor(l, tile) && (l.user || l.tile != tile)) out.push_back(&l);
  return out;
}

bool Board::concerns(const BoardLine& l, const std::string& tile) const {
  if (l.user || l.tile == tile || isFor(l, tile)) return true;
  if (!l.to.empty()) return false;                     // for other sessions
  if (!l.replyTo) return true;                         // for nobody in particular, or for every session
  const BoardLine* q = line(l.replyTo);                // a reply: its thread's own business, unless the thread is this tile's
  return q && !q->user && q->tile == tile;
}

std::string Board::brief(const BoardLine& l) {
  const std::string& s = l.text;
  size_t end = s.find('\n'); if (end == std::string::npos) end = s.size();
  size_t i = 0, n = 0, space = 0;
  while (i < end) {
    size_t j = i; const auto cp = js::nextCodePoint(s, j); const size_t u = cp >= 0x10000 ? 2 : 1;
    if (n + u > kBoardBriefMax) break;
    if (cp == ' ') space = i;
    n += u; i = j;
  }
  size_t cut = i;
  if (cut < end && space > cut * 3 / 4) cut = space;   // at a word's end, when one is near
  if (cut >= s.size()) return s;
  const std::string head = js::trim(s.substr(0, cut));
  return head + " [+" + std::to_string(units(s) - units(head)) + " characters: deck-board read " + idOf(l.n) + "]";
}

int Board::told(const std::string& tile) const { const auto it = told_.find(tile); return it == told_.end() ? 0 : it->second; }
bool Board::startTold(const std::string& tile) {
  if (tile.empty() || told_.count(tile)) return false;
  told_[tile] = newest();
  return true;
}
std::vector<const BoardLine*> Board::owed(const std::string& tile, double now) const {
  std::vector<const BoardLine*> out;
  const auto it = told_.find(tile);
  if (it == told_.end()) return out;                   // (a tile the board has not met: startTold comes first)
  const int after = std::max(it->second, seen(tile));
  for (const BoardLine& l : lines_) if (l.all && l.n > after && (l.user || l.tile != tile) && now - l.at <= kBoardEveryoneFreshMs) out.push_back(&l);
  return out;
}

size_t Board::forOthers(const std::string& tile) const {
  size_t n = 0; const int after = seen(tile);
  for (const BoardLine& l : lines_) if (l.n > after && !l.to.empty() && !isFor(l, tile) && (l.user || l.tile != tile)) n++;
  return n;
}

bool Board::prune(double now, const std::vector<std::string>& liveTiles) {
  bool changed = false;
  size_t drop = 0;
  while (drop < lines_.size() && (lines_.size() - drop > kBoardKeep || now - lines_[drop].at > kBoardKeepMs)) drop++;
  if (drop) { lines_.erase(lines_.begin(), lines_.begin() + (long long)drop); changed = true; }
  auto sweep = [&](std::map<std::string, int>& m) {
    for (auto it = m.begin(); it != m.end();) {
      if (std::find(liveTiles.begin(), liveTiles.end(), it->first) == liveTiles.end()) { it = m.erase(it); changed = true; } else ++it;
    }
  };
  sweep(seen_); sweep(hinted_); sweep(told_);
  return changed;
}

std::string Board::show(const BoardLine& l, const std::string& me, double now, bool firstLineOnly) {
  std::string who;
  if (l.user) who = "the person at the deck";
  else if (!me.empty() && l.tile == me) who = "you";
  else who = "\"" + (l.title.empty() ? std::string("(no title)") : l.title) + "\"" + (l.kind.empty() || l.kind == "claude" ? "" : " (" + l.kind + ")") + (l.account.empty() ? "" : " on " + l.account);
  std::string text = firstLineOnly ? brief(l) : l.text;
  for (size_t p = 0; (p = text.find('\n', p)) != std::string::npos; p += 6) text.replace(p, 1, "\n      ");
  std::string to;                                        // who it is for: you first, then up to three titles
  if (!l.to.empty()) {
    std::vector<std::string> names; size_t more = 0;
    if (!me.empty() && isFor(l, me)) names.push_back("you");
    for (const auto& t : l.to) { if (!me.empty() && t.first == me) continue; if (names.size() < 4) names.push_back("\"" + (t.second.empty() ? std::string("(no title)") : t.second) + "\""); else more++; }
    for (size_t i = 0; i < names.size(); i++) to += (i ? ", " : "") + names[i];
    if (more) to += " and " + std::to_string(more) + " more";
    to = "  (to " + to + ")";
  }
  if (l.all) to = "  (to every session)";
  return idOf(l.n) + "  " + ago(now - l.at) + "  " + who + (l.replyTo ? "  (reply to " + idOf(l.replyTo) + ")" : "") + to + ":\n      " + text;
}

json Board::view(const BoardLine& l) {
  return { { "id", idOf(l.n) }, { "n", l.n }, { "at", l.at }, { "user", l.user }, { "tile", l.user ? json() : json(l.tile) }, { "title", l.title }, { "account", l.account },
    { "kind", l.kind }, { "replyTo", l.replyTo ? json(idOf(l.replyTo)) : json() }, { "to", [&] { json a = json::array(); if (l.all) a.push_back("every session"); for (const auto& t : l.to) a.push_back(t.second.empty() ? std::string("(no title)") : t.second); return a; }() }, { "all", l.all }, { "text", l.text } };
}

}}  // namespace deck::core
