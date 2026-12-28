// core/deck/board.hpp — the board (2026-12-24): one list of short lines that every session in the deck can write to and
// read, so that sessions need not be connected pair by pair to tell each other things.
//
//   deck-board post "text"            a line on the board; the deck stamps who wrote it (tile, title, account, session)
//   deck-board post --to <who> ...    a line FOR one or more sessions (a tile's title or id, or group:<name>): on the
//                                     board for all to see, and TYPED to each of them, as a reply is
//   deck-board post --everyone ...    a line for EVERY session, when all of them must know it now: short (kBoardEveryoneMax),
//                                     typed to each session that is working; one that is idle is told when it next works
//   deck-board who                    the sessions a line can be addressed to
//   deck-board reply <id> "text"      a line that answers another; the deck TYPES it to the session that wrote that one
//   deck-board read [--all]           the lines this session has not read yet (--all: every line kept); a line that does
//                                     not concern it is shown as its first line
//   deck-board read <id>              one line in full
//
// Why a board the deck keeps and not a file the sessions append to: several writers at once damage a plain file, nobody
// could prove who wrote a line, there would be no read marks, and a Gemini or Codex tile's sandbox may not reach the path.
// The requests come in through the links' inbox with the tile's own key (links.hpp linkRequester), as bin/deck-ctl's do.
//
// READ, NOT PUSHED: nothing is typed into a session because a line was posted. Two things are typed:
//   - a REPLY, to the session whose line it answers (deck_board.cpp): "stop, I'm already doing that" has to arrive
//     before the work is done, so it goes in as a `typed` held prompt - between two of a working session's steps;
//   - with the setting boardHint (off by default), one line at an idle session's prompt saying how many lines are new.
// WHAT AN AUDIT OF THE SESSIONS' OWN MESSAGES CHANGED (2026-12-26, before the board's first release; the user: "as close to
// ideal as we can make now, from an audit ... we go on data"). 5,560 messages one session sent another between 12-01 and
// 12-26 (SendMessage and deck-link, every account of one PC; D:/scratchdir/26-12-26 BOARD AUDIT):
//   - they are ADDRESSED: 83 to 94 % involve a session with three or more counterparts that day (a control, an auditor,
//     a planner), and half are sent in bursts to three or more receivers - yet a burst's messages share one word in
//     ten: each receiver gets its own. Only 4 % are the same words to several. So a line can name who it is for
//     (--to), is typed to them, and `read` leaves out what was addressed to OTHER sessions (read --all shows it);
//   - the busiest day had 2,554 messages and three days of 53 had over 500: 3,000 lines are kept, not 500, and one
//     read shows at most kBoardReadMax (an hour had up to 227);
//   - 2.1 % were over 2,000 characters, 0.2 % over 4,000, none over 6,000: a line holds 4,000;
//   - an answer came back after 6 minutes at the median, a third within 2: an addressed line is typed between two
//     steps, never left for a read.
// What the audit could not settle stays as first built, and the record (kBoardLogFile) is there to settle it in use.
// WHAT THE RECORD OF THE FIRST 34 HOURS CHANGED (2026-12-28, the office deck: 57 lines, 38 of them replies, six of 22
// sessions posting, nothing refused, every addressed line and reply typed; an answer within a minute at the median):
//   - every line a session wrote was for ONE session or a reply; none was for all. the user: "perhaps they can address to
//     multiple (if they can't now) or everyone (if it's critical -- should still skip idle sessions, but when they
//     become not idle through other things, they get it)". Several was there (--to, as often as wanted, group:<name>)
//     and the skill hardly said so. EVERYONE is new: post --everyone, BoardLine::all. It costs every session a step,
//     so it is short (kBoardEveryoneMax) and rare (kBoardEveryonePerHour from one session), and behind the setting
//     boardEveryone (on). deck_board.cpp boardTellAll types it;
//   - the lines are long (432 characters at the median, 1,729 the longest) and two sessions that only followed a
//     thread read `--all` again and again, every line in full. A line that does not CONCERN the reader (concerns())
//     is now shown as its first line (brief()), and `read <id>` shows one in full. `read` lists those first lines
//     (the newest kBoardReadOthersMax) where it only counted them, so nobody needs --all to follow along.
// A line is another session's message, never the user's word (the skills say so). The person at the deck posts and
// replies from the board's pane; those lines are stamped `user` by the deck, never by a session.
//
// PURE: the list, its ids, the read marks, the file's shape. The deck gives the clock and the author.
#pragma once
#include "../third_party/nlohmann/json.hpp"
#include <cstdint>
#include <map>
#include <string>
#include <vector>

namespace deck { namespace core {

using json = nlohmann::json;

extern const char* const kBoardFile;                 // "board.json", in the deck's state folder
// THE RECORD (2026-12-26: the board goes out in the form that lets its real use be tested and audited, "we won't
// have a perfect idea of how it should look until we put it into use"): one JSON line per thing that happens on the
// board - a post or reply with its text and writer, a reply typed (to whom, and whether that session was working), a
// reply nobody could be told of (why), a read (who, how many lines), a hint, a refused request (why). Not cut at a
// week as the lines are: at kBoardLogMax the file becomes kBoardLogOld (replacing the one before) and a new one begins.
// Nobody reads it but a person or a session asked to audit the board's use; the deck only writes it.
extern const char* const kBoardLogFile;              // "board-log.jsonl", beside it
extern const char* const kBoardLogOld;               // "board-log.1.jsonl"
constexpr uint64_t kBoardLogMax = 2 * 1024 * 1024;
constexpr size_t kBoardTextMax = 4000;               // characters of one line (UTF-16 units, as the held prompts count)
constexpr size_t kBoardKeep = 3000;                  // lines kept
constexpr size_t kBoardToMax = 60;                   // sessions one line can be addressed to
constexpr size_t kBoardReadMax = 50;                 // lines one `read` shows (the newest); `read --all`: kBoardReadAllMax
constexpr size_t kBoardReadAllMax = 200;
constexpr double kBoardKeepMs = 7 * 24 * 3600000.0;  // ... and for how long
constexpr size_t kBoardEveryoneMax = 400;            // characters of a line for EVERY session (post --everyone)
constexpr size_t kBoardEveryonePerHour = 3;          // ... and how many of them one session may post in an hour
constexpr double kBoardEveryoneFreshMs = 12 * 3600000.0;   // ... and for how long one is still typed to a session that begins to work
constexpr size_t kBoardBriefMax = 200;               // characters of a line's first line, as a session it does not concern sees it
constexpr size_t kBoardReadOthersMax = 20;           // first lines of other sessions' lines one `read` shows (the newest)

struct BoardLine {
  int n = 0;                                         // its number: the id is b-<n>, four digits at least
  double at = 0;
  bool user = false;                                 // the person at the deck wrote it (the pane), not a session
  std::string tile, title, account, kind, session;   // who, as the deck knew the tile then ("" where it had none)
  int replyTo = 0;                                   // the line it answers; 0 = none
  std::vector<std::pair<std::string, std::string>> to;   // the sessions it is FOR (tile, its title then); empty = nobody in particular
  bool all = false;                                  // for EVERY session (post --everyone): typed to each as it works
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
  /// `all`: a line for every session - short, not a reply, with no --to, and kBoardEveryonePerHour an hour from one session.
  const BoardLine& post(const json& author, const std::string& text, int replyTo, double now, const std::vector<std::pair<std::string, std::string>>& to = {}, bool all = false);
  /// the lines a tile has not read (after its mark), its own left out, and those addressed to other sessions left out;
  /// `all`: every line kept
  std::vector<const BoardLine*> unread(const std::string& tile, bool all) const;
  /// how many lines after its mark were addressed to other sessions (what `read` does not show it)
  size_t forOthers(const std::string& tile) const;
  static bool isFor(const BoardLine& l, const std::string& tile) { for (const auto& t : l.to) if (t.first == tile) return true; return false; }
  /// the lines after its mark that are for OTHER sessions (what unread() leaves out): `read` shows their first lines
  std::vector<const BoardLine*> others(const std::string& tile) const;
  /// whether a line is a tile's business, and so shown to it in full: the person's, its own, one for it, one for nobody
  /// in particular or for every session, a reply to a line it wrote. A line for other sessions, or a reply in a thread
  /// that is not its own, is shown as its first line.
  bool concerns(const BoardLine& l, const std::string& tile) const;
  /// a line's first line, kBoardBriefMax characters at most (cut at a word's end when one is near); when something is
  /// left out it says how much, and how to read all of it
  static std::string brief(const BoardLine& l);
  /// LINES FOR EVERY SESSION. told: the newest line a tile needs no telling of. A tile the board meets for the first
  /// time starts at the newest line (startTold, true = it was new): a session that joins is not handed yesterday's.
  bool startTold(const std::string& tile);
  int told(const std::string& tile) const;
  void markTold(const std::string& tile) { if (!tile.empty()) told_[tile] = newest(); }
  /// the lines for every session a tile has neither been told of nor read, others' only, not older than kBoardEveryoneFreshMs
  std::vector<const BoardLine*> owed(const std::string& tile, double now) const;
  int seen(const std::string& tile) const;
  void markRead(const std::string& tile) { if (!tile.empty()) seen_[tile] = newest(); }
  int hinted(const std::string& tile) const;
  void markHinted(const std::string& tile) { if (!tile.empty()) hinted_[tile] = newest(); }
  /// lines past their time or past the count go; the marks of tiles the deck no longer has go. true = something went
  bool prune(double now, const std::vector<std::string>& liveTiles);
  /// one line as `deck-board read` prints it, for the tile `me` (its own lines say "you")
  static std::string show(const BoardLine& l, const std::string& me, double now, bool firstLineOnly = false);
  /// the line as json for the deck's meta (the pane)
  static json view(const BoardLine& l);

 private:
  std::vector<BoardLine> lines_;
  int next_ = 1;
  std::map<std::string, int> seen_, hinted_, told_;
};

}}  // namespace deck::core
