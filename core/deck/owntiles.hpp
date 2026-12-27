// core/deck/owntiles.hpp — the person's OWN tiles: a WEB TILE (kind "web": one https page, drawn by the shell in a web
// view, no process in the core) and a PROGRAM TILE (kind "program": a command of this computer, drawn as a terminal).
// Both come from two lists in THIS computer's settings (settings.webTiles / settings.programTiles; onedeck.hpp
// LOCAL_SETTINGS: never shared, never changed from a phone or a remote desk). A tile names a row by its id; the address
// or the command is looked up in the row at every start and is in no tile and no meta of a remote.
// PURE: the rules for the two lists, which addresses a web tile may show, how a program's name becomes a path, what is
// said in a program tile, and the reader of a program's title and bell. The deck around them: deck_own.cpp.
// The address functions are inline and need nothing else of the core: the Windows shell's web views use them too
// (mac/Sources/ClaudeDeck has a Swift twin).
#pragma once
#include "../third_party/nlohmann/json.hpp"
#include <cstddef>
#include <functional>
#include <optional>
#include <string>
#include <vector>

namespace deck { namespace core {

class Env;                                          // seams.hpp
class Files;

namespace owntiles {

using json = nlohmann::json;

constexpr size_t MAX_ROWS = 24;                     // per list
constexpr size_t MAX_NAME = 24;                     // UTF-16 units
constexpr size_t MAX_URL = 2000;                    // of a row (a page may go to a longer one by itself)
constexpr size_t MAX_COMMAND = 1000;
constexpr size_t MAX_ARGS = 32;
constexpr size_t MAX_ARG = 2000;
constexpr size_t MAX_TITLE = 200;                   // UTF-16 units of a program's own title

inline bool isOwnKind(const std::string& kind) { return kind == "web" || kind == "program"; }
inline const char* listOf(const std::string& kind) { return kind == "web" ? "webTiles" : "programTiles"; }

// ---------------------------------------------------------------- which addresses a web tile may show
inline char lowerChar(char c) { return c >= 'A' && c <= 'Z' ? (char)(c - 'A' + 'a') : c; }
struct WebParts { bool ok = false; std::string host, port; };
// https:// (any case), a host of letters, digits, '-' and '.', an optional port, then the path. No sign-in inside the
// address (an '@' before the path), no blank, double quote, backslash or control character anywhere.
inline WebParts webParts(const std::string& url) {
  WebParts p;
  static const char kScheme[] = "https://";
  if (url.size() < 9) return p;
  for (size_t i = 0; i < 8; i++) if (lowerChar(url[i]) != kScheme[i]) return p;
  for (char ch : url) { const unsigned char c = (unsigned char)ch; if (c <= 0x20 || c == 0x7F || c == '"' || c == '\\') return p; }
  size_t i = 8;
  for (; i < url.size(); i++) {
    const char c = lowerChar(url[i]);
    if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '.')) break;
    p.host += c;
  }
  if (p.host.empty() || p.host.front() == '.' || p.host.back() == '.' || p.host.find("..") != std::string::npos) return p;
  if (i < url.size() && url[i] == ':') {
    for (i++; i < url.size() && url[i] >= '0' && url[i] <= '9'; i++) p.port += url[i];
    if (p.port.empty() || p.port.size() > 5) return p;
    int n = 0; for (char c : p.port) n = n * 10 + (c - '0');
    if (n < 1 || n > 65535) return p;
  }
  if (i < url.size() && url[i] != '/' && url[i] != '?' && url[i] != '#') return p;
  p.ok = true;
  return p;
}
inline bool webUrlOk(const std::string& url) { return webParts(url).ok; }
// the host a row stands for, lower case, without a leading "www." ("" = not an address a row may have). "www.x" with
// nothing but one label after it keeps its www: the rest would be a whole top-level domain.
inline std::string webSite(const std::string& rowUrl) {
  const WebParts p = webParts(rowUrl);
  if (!p.ok) return std::string();
  if (p.host.compare(0, 4, "www.") == 0 && p.host.find('.', 4) != std::string::npos) return p.host.substr(4);
  return p.host;
}
// scheme, host and port: "https://a.example" or "https://a.example:8443" ("" = not such an address)
inline std::string originOf(const std::string& url) {
  const WebParts p = webParts(url);
  if (!p.ok) return std::string();
  return "https://" + p.host + (p.port.empty() || p.port == "443" ? std::string() : ":" + p.port);
}
// may the page of the row `rowUrl` go to `url` (its top frame, by a click or by a server's redirect)? The row's own
// host and its subdomains; anything else is opened in the person's browser. A one-word host has no subdomains here.
inline bool webMayGo(const std::string& rowUrl, const std::string& url) {
  const std::string site = webSite(rowUrl);
  const WebParts to = webParts(url);
  if (site.empty() || !to.ok) return false;
  if (to.host == site || to.host == webParts(rowUrl).host) return true;
  if (site.find('.') == std::string::npos) return false;
  const std::string end = "." + site;
  return to.host.size() > end.size() && to.host.compare(to.host.size() - end.size(), end.size(), end) == 0;
}
// ...and a frame INSIDE the page: the schemes a page may load one with
inline bool webFrameOk(const std::string& url) {
  std::string scheme;
  for (char c : url) { if (c == ':') { return scheme == "http" || scheme == "https" || scheme == "about" || scheme == "blob" || scheme == "data"; } scheme += lowerChar(c); if (scheme.size() > 8) break; }
  return false;
}

// ---------------------------------------------------------------- the two lists of the settings
//   webTiles     [{ id, name, url }]
//   programTiles [{ id, name, command, args, cwd, remote }]
// check*: "" = the list may be saved, else why not, naming the row ("\"Calendar\": the address must start with https://").
std::string checkWeb(const json& list);
std::string checkPrograms(const json& list);
// clean*: the list as it is kept: only the fields above, names trimmed and cut (an empty one takes the address's host, or
// the program's file name), a row that may not be kept left out (`dropped`, when given, gets why), 24 rows at most, and
// an id for each row whose own is empty, malformed or used twice (`newId`: a few random hex digits). An id never changes.
json cleanWeb(const json& list, const std::function<std::string()>& newId, std::vector<std::string>* dropped = nullptr);
json cleanPrograms(const json& list, const std::function<std::string()>& newId, std::vector<std::string>* dropped = nullptr);
json cleanList(const std::string& kind, const json& list, const std::function<std::string()>& newId, std::vector<std::string>* dropped = nullptr);

// ---------------------------------------------------------------- starting a program
// "~/x" and "~\x": in the home folder; anything else as it is
std::string expandHome(const std::string& path, const std::string& home);
// `command` (one program, never a command line) -> the file to start, or why not in words for the tile. A bare name is
// looked for on the PATH; on Windows "node" means node.exe or node.com, and a script (.cmd, .bat, .ps1, .js, .mjs, .py)
// is refused with what to write instead. One stat a place, nothing is run.
struct Program { std::string path, why; };
Program findProgram(const std::string& command, Env& env, Files& files);
// how a program is called in words: its file's name, never its folder or its arguments
std::string programName(const std::string& command);

// what the deck itself writes into a program tile: "\r\n[claude-deck] ...\r\n"
std::string deckLine(const std::string& text);
// What a person can do about a program that would not start, from the reason the host gave (Windows: "Cannot create
// process, error code: N"). "" for a reason that needs no more words. Starts with a blank.
std::string startHint(const std::string& why);
std::string endedText(int exitCode);
extern const char* const kProgramGone;              // its row was removed in Settings
extern const char* const kTryAgain;                 // " Press Enter to try again."
// puts a terminal straight after a program that ended in full screen: colours, the screen buffer, the cursor, mouse,
// focus and paste reports, synchronised output, the cursor and number keys
extern const char* const kStraighten;

// ---------------------------------------------------------------- a program's title and bell, read off its output
// The deck reads these itself, for this kind: a window reads a title only from a tile it shows. A BEL that ends a control
// string (a window title usually ends with one) is no bell. Works across pieces cut anywhere.
class StreamWatch {
 public:
  struct Seen { std::optional<std::string> title; bool bell = false; };   // title: the newest one in this piece, cleaned
  Seen feed(const std::string& text);               // whole UTF-8 characters (session::Utf8Decoder's output)
 private:
  enum class At { Text, Esc, Osc, OscEsc, String, StringEsc };
  At at_ = At::Text;
  std::string osc_;                                 // the OSC string so far (its first bytes: a title is cut anyway)
};

}}}  // namespace deck::core::owntiles
