// core/deck/runpage.hpp — A PAGE WHOSE BUTTON RUNS COMMANDS: the record's kind "run" (launchpages.hpp lists it, deck_run.cpp
// runs it). 2026-12-31: a session that a rule stops "should open a send page that will both open a tile in powershell
// and run the things they're blocked from and close themselves"; 2027-01-01, asked what such a page may run: "Build it for
// any command a session writes -- and instructions to be absolutely certain for the 'any session' version, and the version
// it presents for the 'any session' should look visually distinct (colors or other) so I know visually its a different case".
//
// TWO LOOKS, AND THE DECK DECIDES WHICH. A record only asks.
//   "cleanup"  the record says "tool": "clean-up" and names a page file that clean_up.py (skill end-session) made, with its
//              fingerprint. The deck runs ITS OWN copy of that tool on the file, never a program the record names; the tool
//              works each command out again from the thing it removes and skips a row whose command would be another.
//              A file with a row of kind "command" does not qualify: nothing checks such a row.
//   "any"      everything else: commands a session wrote. Nothing has checked them but the person who reads them. Each row's
//              command is the file <run>/<dir>/COMMAND.txt; beside it the page says what it changes, whether it can be
//              undone and what the session checked. Every row is ticked as read before Run is on.
//
// WHAT RUNS IS WHAT WAS ON SHOW. `sha` covers every word the pane draws; the press brings it back, the deck reads the files
// again and runs the text it then holds, handed over as an argument and not through a file that could still change.
// A command that cannot be shown truthfully (invisible characters, direction marks, long blanks, too long to read) is refused.
//
// PURE: files through Files.
#pragma once
#include "launchpages.hpp"
#include "seams.hpp"
#include <string>
#include <vector>

namespace deck { namespace core { namespace runpage {

constexpr size_t kRowsMax = 10;              // more than this nobody reads
constexpr size_t kCommandMax = 4000;         // one row's command, in characters
constexpr size_t kTotalMax = 10000;          // all of a page's (Windows takes 32,767 for a whole command line)
constexpr uint64_t kToolFileMax = 256 * 1024;

struct Row { std::string dir, what, does, changes, undo, checked, command; };
struct Shown {
  std::string look = "any";                  // "cleanup" or "any"
  std::string problem;                       // why it cannot be run ("" = it can)
  std::string sha;                           // of everything above and below that is drawn
  std::vector<Row> rows;
  bool tool = false;                         // it is run by the clean-up tool (also with the "any" look: a row nothing checks)
};
// "" = the command can be shown as it is, else what is wrong with it, in words
std::string commandProblem(const std::string& command);
// a text of the record as it may be drawn: what could mislead the eye becomes U+FFFD
std::string plainWords(const std::string& s);
// the page as it is on the disk now
Shown read(Files& files, const LaunchPage& page, bool win);

// what the tile runs. Windows: powershell.exe with the rows in one -Command argument; elsewhere /bin/zsh with each row as
// an argument of its own. Every row is parsed before the first one runs; each starts in `cwd`, in a shell of its own; the first that fails ends it.
struct Launch { std::string file; std::vector<std::string> args; };
Launch launch(const std::vector<Row>& rows, const std::string& cwd, bool win);
Launch toolLaunch(const std::string& python, const std::string& script, const LaunchPage& page);

// how it ended, from the exit code
constexpr int kDone = 90, kNotReadable = 99, kRowFailed = 100;     // kRowFailed + n: row n
constexpr int kLastLine = 213;                                     // (zsh: a row's own shell got past its last line)
struct End { bool ok = false; std::string text, word; };   // word: for its tile
End ended(int code, size_t rows, bool tool);

}}}  // namespace deck::core::runpage
