// core/deck/trustscreen.cpp — see trustscreen.hpp.
#include "trustscreen.hpp"

namespace deck { namespace core {

static void putUtf8(std::string& out, char32_t c) {
  if (c < 0x80) out += (char)c;
  else if (c < 0x800) { out += (char)(0xC0 | (c >> 6)); out += (char)(0x80 | (c & 0x3F)); }
  else if (c < 0x10000) { out += (char)(0xE0 | (c >> 12)); out += (char)(0x80 | ((c >> 6) & 0x3F)); out += (char)(0x80 | (c & 0x3F)); }
  else { out += (char)(0xF0 | (c >> 18)); out += (char)(0x80 | ((c >> 12) & 0x3F)); out += (char)(0x80 | ((c >> 6) & 0x3F)); out += (char)(0x80 | (c & 0x3F)); }
}

TrustScreen::TrustScreen(int cols, int rows) : term_(new vt::Terminal(cols > 1 ? cols : 120, rows > 0 ? rows : 30, 0)) {}

void TrustScreen::feed(const std::string& d, int cols, int rows) {
  if (cols > 1 && rows > 0 && (cols != term_->cols() || rows != term_->rows())) term_->resize(cols, rows);
  term_->feed(d.data(), d.size());
  term_->takeReplies();             // (what a terminal answers - a cursor report, the device attributes - is the window's to send)
}

// xterm's translateToString(true) for each viewport row: a wide character once, an empty cell a space, the trailing
// blanks off (what the Electron renderer hands lib/trustprompt.js screenTrust)
std::vector<std::string> TrustScreen::lines() const {
  std::vector<std::string> out;
  const int n = term_->rows(), w = term_->cols();
  out.reserve((size_t)n);
  for (int y = 0; y < n; y++) {
    const vt::Line& l = term_->line(y);
    std::string s;
    for (int x = 0; x < w && x < (int)l.cells.size(); x++) {
      const vt::Cell& c = l.cells[(size_t)x];
      if (c.width == 0) continue;                       // the right half of a wide character
      if (!c.ch) { s += ' '; continue; }
      for (char32_t u : term_->cellText(c)) putUtf8(s, u);
    }
    while (!s.empty() && s.back() == ' ') s.pop_back();
    out.push_back(std::move(s));
  }
  return out;
}

}}  // namespace deck::core
