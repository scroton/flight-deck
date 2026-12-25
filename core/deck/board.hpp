// core/deck/board.hpp — the board (2026-12-24): one list of short lines that every session in the deck can write to and
// read, so that sessions need not be connected pair by pair to tell each other things.
//
//   deck-board post "text"            a line on the board; the deck stamps who wrote it (tile, title, account, session)
//   deck-board reply <id> "text"      a line that answers another; the deck TYPES it to the session that wrote that one
//   deck-board read [--all]           the lines this session has not read yet (--all: every line kept)
//
// Why a board the deck keeps and not a file the sessions append to: several writers at once damage a plain file, nobody
// could prove who wrote a line, there would be no read marks, and a Gemini or Codex tile's sandbox may not reach the path.
// The requests come in through the links' inbox with the tile's own key (links.hpp linkRequester), as bin/deck-ctl's do.
//
// READ, NOT PUSHED: nothing is typed into a session because a line was posted. Two things are typed:
//   - a REPLY, to the session whose line it answers (deck_board.cpp): "stop, I'm already doing that" has to arrive
//     before the work is done, so it goes in as a `typed` held prompt - between two of a working session's steps;
//   - with the setting boardHint (off by default), one line at an idle session's prompt saying how many lines are new.
// A line is another session's message, never the user's word (the skills say so). The person at the deck posts and
// replies from the board's pane; those lines are stamped `user` by the deck, never by a session.
//
// PURE: the list, its ids, the read marks, the file's shape. The deck gives the clock and the author.
#pragma once
#include "../third_party/nlohmann/json.hpp"
#include <map>
#include <string>
#include <vector>

namespace deck { namespace core {

using json = nlohmann::json;

extern const char* const kBoardFile;                 // "board.json", in the deck's state folder
constexpr size_t kBoardTextMax = 2000;               // characters of one line (UTF-16 units, as the held prompts count)
constexpr size_t kBoardKeep = 500;                   // lines kept
constexpr double kBoardKeepMs = 7 * 24 * 3600000.0;  // ... and for how long

struct BoardLine {
  int n = 0;                                         // its number: the id is b-<n>, four digits at least
  double at = 0;
  bool user = false;                                 // the person at the deck wrote it (the pane), not a session
  std::string tile, title, account, kind, session;   // who, as the deck knew the tile then ("" where it had none)
  int replyTo = 0;                                   // the line it answers; 0 = none
  std::string text;
};

class Board {
 public:
  void load(const json& j);                          // the file's content (anything else: an empty board)
  json toJSON() const;
  static std::string idOf(int n);                    // 7 -> "b-0007"
  static int numOf(const std::string& id);           // "b-0007", "b-7", "#7", "7" -> 7; 0 = not an id
  const BoardLine* line(int n) const;
  int newest() const { return lines_.empty() ? 0 : lines_.back().n; }
  size_t size() const { return lines_.size(); }
  const std::vector<BoardLine>& lines() const { return lines_; }
  /// a new line. `author`: { user: true } or a tile's party (id, title, account, kind, sessionId). Throws
  /// std::runtime_error with the words for whoever asked (empty, too long, a reply to a line that is not there).
  const BoardLine& post(const json& author, const std::string& text, int replyTo, double now);
  /// the lines a tile has not read (after its mark), its own left out; `all`: every line kept
  std::vector<const BoardLine*> unread(const std::string& tile, bool all) const;
  int seen(const std::string& tile) const;
  void markRead(const std::string& tile) { if (!tile.empty()) seen_[tile] = newest(); }
  int hinted(const std::string& tile) const;
  void markHinted(const std::string& tile) { if (!tile.empty()) hinted_[tile] = newest(); }
  /// lines past their time or past the count go; the marks of tiles the deck no longer has go. true = something went
  bool prune(double now, const std::vector<std::string>& liveTiles);
  /// one line as `deck-board read` prints it, for the tile `me` (its own lines say "you")
  static std::string show(const BoardLine& l, const std::string& me, double now);
  /// the line as json for the deck's meta (the pane)
  static json view(const BoardLine& l);

 private:
  std::vector<BoardLine> lines_;
  int next_ = 1;
  std::map<std::string, int> seen_, hinted_;
};

}}  // namespace deck::core
