// core/deck/links.hpp - lib/links.js, ported: CONNECTED SESSIONS (2026-12-03: "point sessions at other sessions
// from within the deck"). Design and his words: docs/work/active/2026-12-03-feat-connect.md.
//
//   a link   { id, a, b, channel, by, purpose, at }  id = 6 hex, random, also the tag ⟦⇄ id⟧; a / b = tile ids;
//            channel "native" (both Claude, the same account, both with Claude Code's own messaging) | "deck";
//            by = "user" (the user, from the deck) | the tile id of the session that opened it
//   a party  what a session is told about a tile: { id, kind, title, account, cwd, sessionId, name, messaging, key }
//
// The request (bin/deck-link, the same inbox as the Electron deck's): <state folder>/links/<tile id>.<ms>-<6 hex>
// .request.json, written whole; the deck TAKES it (.taken.json), checks it, acts, and answers <same>.result.json
// { ok: true, note, at } | { ok: false, error, at }. One line per request in links/log.jsonl, never a message's text; at
// kLinksLogMax it becomes log.1.jsonl (replacing the one before) and a new one begins.
//
// PURE over the Files / Clock / Random seams. Checked against the REAL lib/links.js (core/test/deck/gen-links.js).
// One difference: a tile title is matched case-blind for ASCII letters only (JS lowers every script).
#pragma once
#include "seams.hpp"
#include <functional>
#include <map>
#include <string>
#include <vector>

namespace deck { namespace core {

extern const char* const kLinksDir;        // DIR: "links"
extern const char* const kLinksFile;       // FILE: "links.json"
extern const char* const kLinksKeyEnv;     // KEY_ENV: "CLAUDE_DECK_TILE_KEY"
// the same key under a name with no KEY, SECRET or TOKEN in it (2026-12-17, release 41): Codex and Grok keep every variable
// whose name holds one of those words out of the commands they run (their shell_environment_policy's default excludes;
// Grok: docs/18-sandbox.md "Shell environment policy"), so bin/deck-link in a Codex or Grok tile reads this one
extern const char* const kLinksProofEnv;   // "CLAUDE_DECK_TILE_PROOF"
// where bin/deck-link writes its request when the deck names a folder (2026-12-17): a Codex or Grok tile's own
// <start folder>/.flight-deck/links, the one place a sandboxed Codex (and Grok's sandbox on a Mac) may always write;
// else beside CLAUDE_DECK_STATE, as ever
extern const char* const kLinksDirEnv;     // "CLAUDE_DECK_LINKS"
constexpr size_t kLinksTextMax = 20000;    // UTF-16 units
constexpr size_t kLinksPurposeMax = 400;
constexpr double kLinksExpireMs = 10 * 60e3;
constexpr double kLinksPruneMs = 24 * 3600e3;
constexpr uint64_t kLinksLogMax = 2 * 1024 * 1024;
constexpr double kLinksPollMs = 1500;

std::string linkTag(const std::string& id);                      // ⟦⇄ id⟧
bool linkIdOk(const std::string& id);                            // ID_RE
bool linkRequestName(const std::string& name, std::string* base); // REQ_RE: <base>.request.json
std::string linkKindWord(const std::string& kind);               // "Gemini" for agy, "Codex", "Grok", else "Claude"
std::string linkChannelOf(const json& a, const json& b);         // "native" | "deck"
std::string linkCleanText(const json& v, size_t max = kLinksTextMax);
std::string linkCleanPurpose(const json& v);

class Links {
 public:
  explicit Links(const json& list = json::array());              // bad rows dropped, fields cleaned
  const json* get(const std::string& id) const;
  const json* between(const std::string& a, const std::string& b) const;
  std::vector<json> forTile(const std::string& t) const;
  static std::string other(const json& l, const std::string& t); // "" = not in it
  // -> { link, fresh }; throws std::invalid_argument on a bad pair. rand: Random::hex
  json open(const std::string& a, const std::string& b, const std::string& channel, const std::string& by, const json& purpose, double now, Random& rand);
  // THE ID EACH SIDE IS NAMED BY, fixed when the link opens (0.9.2; Alex 2026-12-18: a session saw a reply whose
  // "sender ID doesn't match the one the deck gave when the link opened"). A Gemini, Codex or Grok tile has no
  // conversation of its own until its first turn, so it was named by its tile's id in the CONNECTED message and by its
  // conversation's id in every message after. `named` { <tile id>: <the id promised> } is kept with the link; linkWho
  // reads it (a link from before this has none: the id as it is now, as before).
  void name(const std::string& id, const std::string& tile, const std::string& who);
  json close(const std::string& id);                             // the link, or null
  std::vector<json> dropTile(const std::string& t);
  std::vector<json> keepTiles(const std::function<bool(const std::string&)>& has);
  const json& toJSON() const { return list_; }
 private:
  json list_ = json::array();
};

std::string linkDescribe(const json& party);
std::string linkWho(const json& link, const json& party);     // the id `party` is named by on this link
std::string linkHeader(const json& link, const json& from);
// opener: null = the user from the deck; else the party that opened it. command: the deck-link command line as the session
// must type it ("" = `deck-link`, as a skill teaches it): a Grok session has no skill (the deck writes nothing under
// ~/.grok), so its CONNECTED message carries the whole of how to send, list and close (release 41)
std::string linkConnectText(const json& link, const json& me, const json& other, const json& opener, const std::string& command = std::string());
std::string linkMessageText(const json& link, const json& from, const json& body);
std::string linkClosedText(const json& link, const json& other, const std::string& why);
// other(id) -> the party, or null
std::string linkListText(const std::vector<json>& mine, const std::string& me, const std::function<json(const std::string&)>& other);
// -> { ok: true, op, ... } | { ok: false, error }; tiles: the deck's linkable tiles as parties (with key). kinds: the tile
// kinds a session may connect to (lib/links.js: Claude and Gemini; the native deck since release 41: Codex and Grok too)
// WHO SENT A REQUEST: the tile whose id and key it carries (a start's own key: no session can ask in another's name),
// not expired -> { ok: true, from: <its party> } | { ok: false, error }. linkCheckRequest's first checks, alone: the
// tile-management requests of bin/deck-ctl (deck_more.cpp handleCtlRequest) come the same way.
json linkRequester(const json& req, const json& tiles, double now, const char* command = "deck-link");
json linkCheckRequest(const json& req, const json& tiles, const Links& links, bool sessionsMayConnect, double now,
  const std::vector<std::string>& kinds = { "claude", "agy" });

class LinksInbox {
 public:
  // handle(raw) -> { ok, note } | { ok: false, error }; it may throw std::exception. logDir: where log.jsonl is kept ("" =
  // dir; a Codex or Grok tile's own folder keeps its log in the deck's links folder)
  LinksInbox(Files& files, Clock& clock, std::string dir, std::function<json(const json& raw)> handle, std::string logDir = std::string());
  void start();                 // mkdir + the first drain
  std::vector<json> drain();    // the answers written this pass
  // A handler that has to look at a file first (the board's archive) returns { later: true }: the request stays taken,
  // and its answer is given here, by the id the handler was handed with it (raw.inbox). false = not one of this inbox's
  bool answer(const std::string& id, const json& res);
  const std::string& dir() const { return dir_; }
 private:
  Files& files_; Clock& clock_;
  std::string dir_, logDir_;
  std::function<json(const json&)> handle_;
  bool busy_ = false;
  std::map<std::string, json> later_;
  json finish(const std::string& base, const json& raw, const json& res);   // the answer's file, the log's row
};

}}  // namespace deck::core
