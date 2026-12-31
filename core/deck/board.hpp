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
//   deck-board read                   the lines this session has not read yet that CONCERN it; the lines of a conversation
//                                     it is in as their first line; those between other sessions only counted
//   deck-board read --others | --all  the newest first lines between other sessions | the newest of every line
//   deck-board read <id>              one line in full
//   deck-board find "words"           the newest lines that hold all of these words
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
// WHAT THE RECORD OF FOUR DAYS CHANGED (2026-12-30, the office deck: 2,175 lines, 1,830 of them that day; the user: "have read
// show only what concerns that session, with other sessions' lines on request", and more broadcasts "when warranted"):
//   - 87 % of the lines a plain read showed that day were between OTHER sessions: a reply has no `to`, so every reply
//     in everybody's threads counted as the reader's own to read, and took the places of its 50 lines. sorted() now
//     sorts a line: the reader's (in full), a conversation it is in (first line), between others (counted; --others).
//     The day's 762 plain reads would have printed 59 % less;
//   - when more than kBoardReadMax concern the reader, those that were TYPED to it anyway are left out first, so a line
//     for nobody, for everybody or from the person is never crowded out (short of kBoardReadMax of those alone);
//   - 261 of 290 `read --all` went through grep or tail for a word, a sender or a thread, and one session read 2,318
//     lines one by one to look for names: find() is that search;
//   - no session had ever posted a line for nobody in particular. The six that looked like it were `post --help`, posted
//     as text (bin/deck-board refuses an option as a text now);
//   - ten lines were posted twice, as a reply and again for a third session: a REPLY can name further sessions (--to);
//   - one line was for every session, and a rule for the whole PC (at most two heavy runs, 18:40) went to eight named
//     sessions while sixteen others were at work. So a line for kBoardWideHint sessions or more is answered with how
//     many were not told, and --to takes the start of a title (`--to "RUN 3*"`), so that a run is named whole.
// A line is another session's message, never the user's word (the skills say so). The person at the deck posts and
// replies from the board's pane; those lines are stamped `user` by the deck, never by a session.
//
// PURE: the list, its ids, the read marks, what is to leave, the file's shape. The deck gives the clock and the author.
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
// reply nobody could be told of (why), a read (who, how many lines), a hint, a refused request (why). At kBoardLogMax
// the file goes to the archive (below) and a new one begins.
// Nobody reads it but a person or a session asked to audit the board's use; the deck only writes it.
extern const char* const kBoardLogFile;              // "board-log.jsonl", beside it
extern const char* const kBoardLogOld;               // "board-log.1.jsonl": what a deck before the archive left; moved into it
// THE ARCHIVE (2026-12-30: "a plan for what gets archived, when to archive ... make sure it doesn't increase read
// time by getting larger and also that it doesn't get rid of anything ongoing, but also that there is a plan for it not
// growing continuously"). Until then a line past a week or past 3,000 was DELETED, and on 12-30 the office deck wrote
// 1,504 lines in one day: 3,000 was two days, not a week. What that day's 1,851 lines and their record said: a line is
// answered within a minute at the median, 99 in 100 within 50 minutes, one of 1,008 after more than a day (31 h); no
// line was read back by its id after more than 6 h; six conversations in all were for nobody in particular. So:
//   - a line LEAVES THE BOARD WITH ITS WHOLE CONVERSATION (the line and every reply under it), once nothing was said in
//     it for kBoardSettleMs. Not while one of its lines is among the newest kBoardFloor (what the pane shows);
//   - a conversation that is for nobody in particular or for every session ("I have taken X", "port 5544 is down"), or
//     in which the person wrote, stays the full week (kBoardKeepMs);
//   - more than kBoardKeep lines: the oldest leave, as before;
//   - NOTHING LEAVES BEFORE IT IS IN THE ARCHIVE (kBoardArchiveDir, one file a month: a line there is what it was in
//     board.json). When the archive cannot be written the lines stay, up to kBoardHardMax;
//   - an archived line is still there for whoever has its id: `read <id>` shows it, and `reply <id>` PUTS IT BACK on the
//     board and is typed to its writer as ever (deck_board.cpp boardFind). So archiving ends nothing that goes on;
//   - the archive has an end too: a month's lines go after kBoardArchiveMonths, a record file after kBoardRecordMs.
extern const char* const kBoardArchiveDir;           // "board-archive": lines-<yyyy-mm>.jsonl, record-<when>.jsonl
constexpr double kBoardSettleMs = 24 * 3600000.0;    // a conversation this long without a word is over
constexpr size_t kBoardFloor = 200;                  // the newest lines, which only the week takes away
constexpr size_t kBoardHardMax = 6000;               // lines kept while the archive cannot be written
constexpr size_t kBoardArchiveBatch = 1000;          // lines one write to the archive holds
constexpr int kBoardArchiveMonths = 12;
constexpr double kBoardRecordMs = 30 * 24 * 3600000.0;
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
constexpr size_t kBoardFindMax = 20;                 // lines one `find` shows (the newest)
constexpr size_t kBoardWideHint = 6;                 // a line for this many sessions: the answer says how many others were not told

struct BoardLine {
  int n = 0;                                         // its number: the id is b-<n>, four digits at least
  double at = 0;
  bool user = false;                                 // the person at the deck wrote it (the pane), not a session
  std::string tile, title, account, kind, session;   // who, as the deck knew the tile then ("" where it had none)
  int replyTo = 0;                                   // the line it answers; 0 = none
  std::vector<std::pair<std::string, std::string>> to;   // the sessions it is FOR (tile, its title then); empty = nobody in particular
  bool all = false;                                  // for EVERY session (post --everyone): typed to each as it works
  bool arch = false;                                 // it is in the archive (about to leave the board, or put back by a reply)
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
  /// WHOSE BUSINESS A LINE IS, for one tile. Mine: the person's line, one for it, one for nobody in particular or for
  /// every session, a reply to a line it wrote. Talk: another line of a conversation it is in (it wrote in it, or a line
  /// of it was for it). Others: between other sessions. Its own lines are Own.
  enum class Whose { Own, Mine, Talk, Others };
  /// every line after the tile's mark (`all`: every line kept) with whose it is, the oldest first
  std::vector<std::pair<const BoardLine*, Whose>> sorted(const std::string& tile, bool all) const;
  /// the lines a tile has not read that are its business (Whose::Mine)
  std::vector<const BoardLine*> unread(const std::string& tile) const;
  /// whether the deck TYPED this line to the tile when it was posted: one for it by name, or a reply to its line
  bool typedTo(const BoardLine& l, const std::string& tile) const;
  /// the lines that hold every one of these words (a word is looked for in the text, the writer's title, the titles it
  /// is for, its id and the id it answers; capitals do not matter), the oldest first. No words: none
  std::vector<const BoardLine*> find(const std::string& words) const;
  /// the piece of a line's text around the first of the words that its first line does not show; "" = nothing to add
  static std::string around(const BoardLine& l, const std::string& words);
  static bool isFor(const BoardLine& l, const std::string& tile) { for (const auto& t : l.to) if (t.first == tile) return true; return false; }
  /// whether a line is shown to a tile in full: its own, and Whose::Mine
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
  /// the lines that are to leave and are not in the archive yet, the oldest first, kBoardArchiveBatch at most
  std::vector<const BoardLine*> toArchive(double now) const;
  /// these are in the archive now: leave() may let them go
  void markArchived(const std::vector<int>& ids);
  /// the lines that are to leave AND are in the archive go (more than kBoardHardMax: the oldest go in any case; how
  /// many went that way is added to `lost`). true = something went
  bool leave(double now, size_t* lost = nullptr);
  /// an archived line back on the board, in its place, for the reply that is about to be posted to it
  void restore(BoardLine l);
  /// leave(), and the marks of tiles the deck no longer has go. true = something went
  bool prune(double now, const std::vector<std::string>& liveTiles, size_t* lost = nullptr);
  /// a line as board.json and the archive hold it, and back (n 0 = it is none)
  static json lineJSON(const BoardLine& l);
  static BoardLine lineOf(const json& x);
  bool was(int n) const { return n > 0 && n < next_; }   // an id the board has given out, whether or not its line is still here
  /// one line as `deck-board read` prints it, for the tile `me` (its own lines say "you")
  static std::string show(const BoardLine& l, const std::string& me, double now, bool firstLineOnly = false);
  /// the line as json for the deck's meta (the pane)
  static json view(const BoardLine& l);

 private:
  std::vector<char> due(double now) const;           // for each line, whether it is to leave
  std::vector<BoardLine> lines_;
  int next_ = 1;
  std::map<std::string, int> seen_, hinted_, told_;
};

}}  // namespace deck::core
