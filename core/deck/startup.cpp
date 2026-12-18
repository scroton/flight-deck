// core/deck/startup.cpp — see startup.hpp. The regular expressions of lib/startupprompts.js, written out by
// hand (std::regex recurses per character and these run over kilobytes of screen text on every chunk).
#include "startup.hpp"
#include "../session/jsutil.hpp"
#include "../session/replay.hpp"
#include <algorithm>

namespace deck { namespace core {

namespace js = deck::session::js;
static const size_t npos = std::string::npos;
static const double QUIET_MS = 4000;
static const int MAX_ANSWERS = 3;
static const size_t KEEP = 12000;

static bool isDigit(char c) { return c >= '0' && c <= '9'; }
// skip \s* at i (JavaScript's \s)
static size_t skipSpace(const std::string& s, size_t i) {
  while (i < s.size()) { size_t j = i; if (!js::isSpace(js::nextCodePoint(s, j))) break; i = j; }
  return i;
}
// words[0] \s* words[1] \s* … at exactly `at`: the end of the match, or npos
static size_t matchWords(const std::string& s, size_t at, std::initializer_list<const char*> words) {
  size_t i = at; bool first = true;
  for (const char* w : words) {
    if (!first) i = skipSpace(s, i);
    first = false;
    const size_t n = std::char_traits<char>::length(w);
    if (s.compare(i, n, w) != 0) return npos;
    i += n;
  }
  return i;
}
static size_t findWords(const std::string& s, size_t from, std::initializer_list<const char*> words, size_t* end = nullptr) {
  const char* first = *words.begin();
  for (size_t p = s.find(first, from); p != npos; p = s.find(first, p + 1)) {
    const size_t e = matchWords(s, p, words);
    if (e != npos) { if (end) *end = e; return p; }
  }
  return npos;
}

std::string startupScreenText(const std::string& in) {
  std::string a, b;
  // 1. OSC: \x1b\][^\x07\x1b]*(?:\x07|\x1b\\)
  for (size_t i = 0; i < in.size();) {
    if (in[i] == '\x1b' && i + 1 < in.size() && in[i + 1] == ']') {
      size_t j = i + 2;
      while (j < in.size() && in[j] != '\x07' && in[j] != '\x1b') j++;
      if (j < in.size() && in[j] == '\x07') { i = j + 1; continue; }
      if (j + 1 < in.size() && in[j] == '\x1b' && in[j + 1] == '\\') { i = j + 2; continue; }
    }
    a += in[i++];
  }
  // 2. cursor forward = blanks: \x1b\[(\d*)C
  for (size_t i = 0; i < a.size();) {
    if (a[i] == '\x1b' && i + 1 < a.size() && a[i + 1] == '[') {
      size_t j = i + 2; long n = 0; bool any = false;
      while (j < a.size() && isDigit(a[j])) { if (n < 100000) n = n * 10 + (a[j] - '0'); any = true; j++; }
      if (j < a.size() && a[j] == 'C') { b.append((size_t)std::min<long>((any && n) ? n : 1, 200), ' '); i = j + 1; continue; }
    }
    b += a[i++];
  }
  a.clear();
  // 3. cursor position = new line: \x1b\[\d*(?:;\d*)?[Hf]
  for (size_t i = 0; i < b.size();) {
    if (b[i] == '\x1b' && i + 1 < b.size() && b[i + 1] == '[') {
      size_t j = i + 2;
      while (j < b.size() && isDigit(b[j])) j++;
      if (j < b.size() && b[j] == ';') { j++; while (j < b.size() && isDigit(b[j])) j++; }
      if (j < b.size() && (b[j] == 'H' || b[j] == 'f')) { a += '\n'; i = j + 1; continue; }
    }
    a += b[i++];
  }
  b.clear();
  // 4. every other CSI: \x1b\[[0-9;?<>=]*[ -\/]*[@-~]
  for (size_t i = 0; i < a.size();) {
    if (a[i] == '\x1b' && i + 1 < a.size() && a[i + 1] == '[') {
      size_t j = i + 2;
      while (j < a.size() && (isDigit(a[j]) || a[j] == ';' || a[j] == '?' || a[j] == '<' || a[j] == '>' || a[j] == '=')) j++;
      // [ -\/]* then [@-~]: greedy with backtracking only matters when the final could be in ' '..'/', which it cannot
      while (j < a.size() && a[j] >= ' ' && a[j] <= '/') j++;
      if (j < a.size() && a[j] >= '@' && a[j] <= '~') { i = j + 1; continue; }
    }
    b += a[i++];
  }
  a.clear();
  // 5. \x1b[=>]
  for (size_t i = 0; i < b.size();) {
    if (b[i] == '\x1b' && i + 1 < b.size() && (b[i + 1] == '=' || b[i + 1] == '>')) { i += 2; continue; }
    a += b[i++];
  }
  return a;
}

std::pair<std::string, std::string> splitIncomplete(const std::string& s) {
  const size_t last = s.rfind('\x1b');
  if (s.size() > 4096 && (last == npos || last < s.size() - 4096)) return { s, "" };
  const size_t osc = s.rfind("\x1b]");
  if (osc != npos && s.size() - osc < 4096) {
    const std::string tail = s.substr(osc + 2);
    if (tail.find('\x07') == npos && tail.find("\x1b\\") == npos) return { s.substr(0, osc), s.substr(osc) };
  }
  if (last != npos) {
    // complete when: ESC [ params intermediates final | ESC ] … (BEL | ESC \) | ESC + one char that is not [ ] ESC
    bool complete = false;
    if (last + 1 < s.size()) {
      const char c = s[last + 1];
      if (c == '[') {
        size_t j = last + 2;
        while (j < s.size() && (isDigit(s[j]) || s[j] == ';' || s[j] == '?' || s[j] == '<' || s[j] == '>' || s[j] == '=')) j++;
        while (j < s.size() && s[j] >= ' ' && s[j] <= '/') j++;
        complete = j < s.size() && s[j] >= '@' && s[j] <= '~';
      } else if (c == ']') {
        const std::string tail = s.substr(last + 2);
        complete = tail.find('\x07') != npos || tail.find("\x1b\\") != npos;
      } else complete = c != '\x1b';
    }
    if (!complete) return { s.substr(0, last), s.substr(last) };
  }
  return { s, "" };
}

static std::string prose(const std::string& s) { return js::trim(js::collapseSpaces(s)); }

static json joinWrapped(const std::vector<std::string>& lines, const ExistsFn& exists) {
  std::vector<std::string> parts;
  for (const std::string& l : lines) { const std::string t = js::trim(l); if (!t.empty()) parts.push_back(t); }
  if (parts.empty()) return json();
  const int breaks = (int)std::min<size_t>(parts.size() - 1, 6);
  std::vector<std::string> ways;
  for (int mask = 0; mask < (1 << breaks); mask++) {
    std::string p = parts[0];
    for (size_t i = 1; i < parts.size(); i++) p += (((int)i <= breaks && ((mask >> (i - 1)) & 1)) ? " " : "") + parts[i];
    ways.push_back(p);
  }
  if (exists) for (const std::string& p : ways) if (exists(p)) return p;
  return ways[0];
}

static const char* MARK = "\xE2\x9D\xAF";    // ❯
static const char* ELBOW = "\xE2\x94\x94";   // └

json classifyStartup(const std::string& s, const ExistsFn& exists) {
  if (findWords(s, 0, { "Enter", "to", "confirm" }) == npos) return json();
  size_t swEnd = 0;
  const size_t sw = findWords(s, 0, { "Settings", "Warning" }, &swEnd);
  if (sw != npos && findWords(s, 0, { "Exit", "and", "fix", "manually" }) != npos) {
    json out = { { "kind", "settings-warning" }, { "title", "settings warning" } };
    // /❯\s*1\.\s*Continue/
    bool cont = false;
    for (size_t p = s.find(MARK); p != npos && !cont; p = s.find(MARK, p + 1)) {
      size_t i = skipSpace(s, p + 3);
      if (s.compare(i, 2, "1.") == 0) { i = skipSpace(s, i + 2); cont = s.compare(i, 8, "Continue") == 0; }
    }
    out["continueSelected"] = cont;
    json rules = json::array();
    { size_t from = 0, e = 0;
      for (;;) {
        const size_t p = findWords(s, from, { "Invalid", "permission", "rule" }, &e);
        if (p == npos) break;
        size_t i = skipSpace(s, e);
        if (i < s.size() && s[i] == '"') { const size_t q = s.find('"', i + 1); if (q != npos && q > i + 1) { rules.push_back(prose(s.substr(i + 1, q - i - 1))); from = q + 1; continue; } }
        from = p + 1;
      } }
    out["rules"] = rules;
    json errors = json::array();
    for (size_t p = s.find(ELBOW); p != npos;) {
      const size_t start = p + 3;
      size_t stop = s.size();
      for (size_t k = start; k < s.size(); k++) {
        if (s.compare(k, 3, ELBOW) == 0 || s.compare(k, 3, MARK) == 0 || matchWords(s, k, { "The", "values", "listed" }) != npos || matchWords(s, k, { "Enter", "to", "confirm" }) != npos) { stop = k; break; }
      }
      errors.push_back(prose(s.substr(start, stop - start)));
      p = stop < s.size() ? s.find(ELBOW, stop) : npos;
    }
    out["errors"] = errors;
    // head: /Settings\s*Warning([\s\S]*?)└/ — the first └ after the first "Settings Warning"
    const size_t el = s.find(ELBOW, swEnd);
    if (el != npos) {
      std::vector<std::string> lines; std::string head = s.substr(swEnd, el - swEnd);
      size_t a = 0; for (;;) { const size_t nl = head.find('\n', a); if (nl == npos) { lines.push_back(head.substr(a)); break; } lines.push_back(head.substr(a, nl - a)); a = nl + 1; }
      out["file"] = joinWrapped(lines, exists);
    } else out["file"] = nullptr;
    return out;
  }
  // /Yes,\s*I\s*trust\s*this\s*folder/
  if (trustOptionSeen(s)) return { { "kind", "trust" }, { "title", "trust prompt" } };
  if (findWords(s, 0, { "MCP", "server" }) != npos) return { { "kind", "mcp" }, { "title", "MCP server prompt" } };
  return { { "kind", "other" }, { "title", "a prompt" } };
}

std::string describeWarning(const json& p) {
  if (!js::truthy(p)) return std::string();
  std::string what;
  const json& rules = js::get(p, "rules"); const json& errors = js::get(p, "errors");
  if (rules.is_array() && !rules.empty()) { for (size_t i = 0; i < rules.size(); i++) { if (i) what += ", "; what += "\"" + js::toString(rules[i]) + "\""; } }
  else if (errors.is_array() && !errors.empty() && js::truthy(errors[0])) what = js::toString(errors[0]);
  else what = "an entry it could not read";
  return what + (js::truthy(js::get(p, "file")) ? " in " + js::toString(js::get(p, "file")) : std::string());
}

void StartupWatch::feed(const std::string& d, double now) {
  if (done) return;
  auto sp = splitIncomplete(carry_ + d);
  carry_ = sp.second;
  text_ += startupScreenText(sp.first);
  const size_t units = deck::session::utf16Length(text_);
  if (units > KEEP) text_ = deck::session::sliceFromUtf16(text_, units - KEEP);
  prompt = classifyStartup(text_, exists_);
  lastDataAt = now;
}
json StartupWatch::waitingOn(double now) const {
  if (done || !js::truthy(prompt) || pending) return json();
  return now - lastDataAt >= QUIET_MS ? prompt : json();
}
bool StartupWatch::wantsContinue(bool enabled, double lastKeyAt) const {
  if (done || pending || !enabled || !js::truthy(prompt) || js::get(prompt, "kind") != "settings-warning" || !js::truthy(js::get(prompt, "continueSelected"))) return false;
  if (lastKeyAt != 0 && lastKeyAt >= since) return false;
  return answers < MAX_ANSWERS;
}

// ---------------------------------------------------------------- the trust prompt (main.js trustWatch)
std::string trustAppend(const std::string& text, const std::string& d) {
  std::string out = text;
  for (size_t i = 0; i < d.size();) {                       // d.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, '')
    if (d[i] == '\x1b' && i + 1 < d.size() && d[i + 1] == '[') {
      size_t j = i + 2;
      while (j < d.size() && (isDigit(d[j]) || d[j] == ';' || d[j] == '?')) j++;
      if (j < d.size() && ((d[j] >= 'A' && d[j] <= 'Z') || (d[j] >= 'a' && d[j] <= 'z'))) { i = j + 1; continue; }
    }
    out += d[i++];
  }
  const size_t units = deck::session::utf16Length(out);
  return units > 8000 ? deck::session::sliceFromUtf16(out, units - 8000) : out;
}
bool trustOptionSeen(const std::string& s) { return findWords(s, 0, { "Yes,", "I", "trust", "this", "folder" }) != npos; }
bool trustPromptSeen(const std::string& s) { return findWords(s, 0, { "Quick", "safety", "check" }) != npos || trustOptionSeen(s); }
std::string trustMarkerLine(const std::string& s) {
  // /\n[ \t]*[❯>][ \t]*(No,|Yes,\s*I\s*trust)/g — the last match (lib/trustprompt.js streamMarker). The gap after
  // the marker is optional: Claude Code 2.1.260 draws it with a cursor move (ESC[4G), not spaces, so once the CSI
  // sequences are stripped the marker and the option touch ("❯No, exit"). Alex, on the Mac, 2026-09. Any "No,"
  // option is No: 2.1.334 says "No, continue without these permissions" in a folder whose settings carry hooks or
  // permissions (and lists No first, with the focus on it).
  std::string found;
  for (size_t p = s.find('\n'); p != npos; p = s.find('\n', p + 1)) {
    size_t i = p + 1;
    while (i < s.size() && (s[i] == ' ' || s[i] == '\t')) i++;
    if (i < s.size() && s[i] == '>') i++;
    else if (s.compare(i, 3, MARK) == 0) i += 3;
    else continue;
    size_t j = i;
    while (j < s.size() && (s[j] == ' ' || s[j] == '\t')) j++;
    if (matchWords(s, j, { "No," }) != npos) found = "no";
    else if (matchWords(s, j, { "Yes,", "I", "trust" }) != npos) found = "yes";
  }
  return found;
}
// /[❯>]\s*Yes,\s*I\s*trust/ and /[❯>]\s*No,/ anywhere in one line of the screen
static void lineMarker(const std::string& s, bool& yes, bool& no) {
  for (size_t p = 0; p < s.size(); p++) {
    size_t q;
    if (s[p] == '>') q = p + 1;
    else if (s.compare(p, 3, MARK) == 0) q = p + 3;
    else continue;
    q = skipSpace(s, q);
    if (matchWords(s, q, { "Yes,", "I", "trust" }) != npos) yes = true;
    else if (matchWords(s, q, { "No," }) != npos) no = true;
  }
}
// ---- where a dialog stands, and the input box (the native deck's own: screenTrust's standing / composer)
// a screen row without its leading blanks (spaces, tabs, no-break spaces) and box sides (U+2502)
static std::string rowBody(const std::string& s) {
  size_t i = 0;
  for (;;) {
    if (i < s.size() && (s[i] == ' ' || s[i] == '\t')) { i++; continue; }
    if (s.compare(i, 2, "\xC2\xA0") == 0) { i += 2; continue; }
    if (s.compare(i, 3, "\xE2\x94\x82") == 0) { i += 3; continue; }
    break;
  }
  return s.substr(i);
}
// a rule: nothing but box-drawing characters (U+2500..U+257F) and blanks, at least 8 of them horizontal
static bool isRule(const std::string& s) {
  int across = 0;
  for (size_t i = 0; i < s.size();) {
    if (s[i] == ' ') { i++; continue; }
    if (i + 2 < s.size() && (unsigned char)s[i] == 0xE2 && ((unsigned char)s[i + 1] == 0x94 || (unsigned char)s[i + 1] == 0x95)) {
      const unsigned b = (unsigned char)s[i + 1], c = (unsigned char)s[i + 2];
      if ((b == 0x94 && (c == 0x80 || c == 0x81 || c == 0x84 || c == 0x85 || c == 0x88 || c == 0x89)) || (b == 0x95 && (c == 0x90 || c == 0x8C || c == 0x8D))) across++;
      i += 3; continue;
    }
    return false;
  }
  return across >= 8;
}
// after the marker (U+276F / ">") and the blanks after it
static std::string afterMarker(const std::string& body) {
  size_t i = 0;
  if (body.compare(0, 3, "\xE2\x9D\xAF") == 0) i = 3; else if (!body.empty() && body[0] == '>') i = 1;
  while (i < body.size() && (body[i] == ' ' || body[i] == '\t' || body.compare(i, 2, "\xC2\xA0") == 0)) i += body[i] == '\xC2' ? 2 : 1;
  return body.substr(i);
}
// one of a dialog's options: "Yes, ...", "No, ...", "1. ..." (with or without its marker)
static bool isOption(const std::string& body) {
  const std::string a = afterMarker(body);
  if (a.compare(0, 4, "Yes,") == 0 || a.compare(0, 3, "No,") == 0) return true;
  size_t i = 0; while (i < a.size() && isDigit(a[i])) i++;
  return i > 0 && i < a.size() && a[i] == '.';
}
// the dialog's footer, in either case: "Enter to confirm · Esc to cancel" (2.1.334), "enter to confirm · esc to cancel"
// (2.1.352)
static bool isFooter(const std::string& body) {
  std::string b = body; for (char& c : b) if (c >= 'A' && c <= 'Z') c = (char)(c + 32);
  return b.find("enter to confirm") != std::string::npos || b.compare(0, 6, "esc to") == 0;
}
// a row of the dialog that names something: a short label (a capital, then letters and blanks, 24 characters at most) and
// a colon - "Folder: C:\Users\me", the last row of 2.1.352's dialog. A long value wraps: at most 3 more rows after it.
static bool isLabelRow(const std::string& body) {
  if (body.empty() || body[0] < 'A' || body[0] > 'Z') return false;
  size_t i = 1;
  while (i < body.size() && i <= 24 && ((body[i] >= 'a' && body[i] <= 'z') || (body[i] >= 'A' && body[i] <= 'Z') || body[i] == ' ')) i++;
  return i < body.size() && i <= 24 && body[i] == ':' && (i + 1 == body.size() || body[i + 1] == ' ');
}
bool composerSeen(const std::vector<std::string>& lines) {
  for (size_t i = 0; i < lines.size(); i++) {
    const std::string b = rowBody(lines[i]);
    if (b.compare(0, 15, "? for shortcuts") == 0) return true;
    size_t m = 0;
    if (b.compare(0, 3, "\xE2\x9D\xAF") == 0) m = 3; else if (!b.empty() && b[0] == '>') m = 1; else continue;
    if (m < b.size() && b[m] != ' ' && b[m] != '\t' && b.compare(m, 2, "\xC2\xA0") != 0) continue;   // (">>" and the like: not the box)
    if (isOption(b)) continue;
    if (i == 0 || !isRule(lines[i - 1])) continue;
    for (size_t j = i + 1; j < lines.size() && j <= i + 12; j++) if (isRule(lines[j])) return true;
  }
  return false;
}
ScreenTrust screenTrust(const std::vector<std::string>& lines) {
  ScreenTrust r;
  size_t at = lines.size();                                  // the last marker line
  for (size_t k = 0; k < lines.size(); k++) {
    const std::string& s = lines[k];
    if (s.empty()) continue;
    if (trustPromptSeen(s)) r.prompt = true;
    bool yes = false, no = false;
    lineMarker(s, yes, no);
    if (yes) r.marker = "yes";                               // (a line with both: Yes, as the JS's if / else if)
    else if (no) r.marker = "no";
    if (yes || no) at = k;
  }
  if (!r.marker.empty()) {
    // below the marked option: only the dialog's own rows (its other options, its footer), at most 4, a box's bottom
    // edge only as the last thing on the screen, and its label rows ("Folder: ...", 2.1.352; at most 3, each with at
    // most 3 rows of a wrapped value). The first row that is none of these: `odd` (said in the log when the deck gives up)
    size_t last = lines.size(); while (last > at + 1 && rowBody(lines[last - 1]).empty()) last--;
    int rows = 0, labels = 0, wrapped = 0; bool ok = true, afterLabel = false;
    for (size_t k = at + 1; k < last && ok; k++) {
      const std::string b = rowBody(lines[k]);
      if (b.empty()) { afterLabel = false; continue; }
      if (isOption(b) || isFooter(b) || (k + 1 == last && isRule(lines[k]))) { rows++; afterLabel = false; }
      else if (isLabelRow(b)) { labels++; afterLabel = true; wrapped = 0; }
      else if (afterLabel && ++wrapped <= 3) { }
      else { ok = false; r.odd = b; }
    }
    r.standing = ok && rows <= 4 && labels <= 3;
  }
  r.composer = composerSeen(lines);
  return r;
}
bool trustOddLook(OddLooks& o, const ScreenTrust& sc, const std::vector<std::string>& lines) {
  if (!sc.prompt || sc.marker.empty() || sc.standing || sc.composer) { o.sig.clear(); o.n = 0; return false; }
  std::string sig; for (const std::string& l : lines) { sig += l; sig += '\n'; }
  if (sig == o.sig) o.n++; else { o.sig = sig; o.n = 1; }
  return o.n >= TRUST_ODD_LOOKS;
}
std::string trustScreenStep(const ScreenTrust& sc, bool entered, bool tolerant) {
  if (sc.composer) return "opened";
  if (!sc.prompt) return entered ? "answered" : "wait";
  if (!sc.standing && !tolerant) return "wait";
  if (sc.marker == "yes") return "enter";
  if (sc.marker == "no") return "down";
  return "wait";
}
std::string trustStreamStep(const std::string& s, bool entered) {
  if (trustOptionSeen(s)) { const std::string at = trustMarkerLine(s); return at == "yes" ? "enter" : at == "no" ? "down" : "wait"; }
  std::string body;                                          // s.replace(/[ \t\r\n]+/g, '')
  for (char c : s) if (c != ' ' && c != '\t' && c != '\r' && c != '\n') body += c;
  if (entered) return body.empty() ? "wait" : "answered";
  if (trustPromptSeen(s)) return "wait";                     // the dialog's top is there, its options not yet
  return deck::session::utf16Length(body) >= 200 ? "quiet" : "wait";   // lib/trustprompt.js QUIET_MIN
}

}}  // namespace deck::core
