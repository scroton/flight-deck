// windows/src/debugport.hpp — THE DEBUG PORT of the native deck (0.9.2; 2026-12-19: "an easier --debug way to start
// the native decks that adds the debug port, it does not run this way by default but it should be available, in both the
// private and public releases"). The Electron deck had Chrome's (--remote-debugging-port): a tool could look at the
// running deck and drive it. A native deck has no browser inside, so this is its own, and the same on Windows and the
// Mac (mac/Sources/ClaudeDeck/DebugPort.swift; docs/DEBUG-PORT.md is the reference):
//
//   FlightDeck.exe --debug            listens on 127.0.0.1:9334 for this run            (9334: never an Electron deck's 9333)
//   FlightDeck.exe --debug 9777       ...on that port
//
//   GET  /json/version     the product, its version and build, the edition, local or remote, the routes
//   GET  /json             what this window knows of the deck: the tiles, the settings it was sent, its own layout
//   POST /call             {"fn":"closeTile","args":["<tile id>"]}: one call of the desk's own call table -> {ok, result | error}
//   POST /do               the test driver's steps as text ("dump zones; shot C:\x.png"): what they logged, as text
//
// OFF unless the deck was started with --debug. This computer only: it binds 127.0.0.1, and a request that a web page
// could have made (it carries an Origin) or that names another host is refused, so a page open in a browser cannot
// reach it. There is no token: whoever can run a program as this person can already type into the deck's window.
// A script that only needs to list and close tiles does not need this at all: bin/deck-ctl asks the deck from inside
// a tile, with nothing listening.
#pragma once
#include "../../core/deck/http.hpp"
#include "../host/listener.hpp"
#include <windows.h>
#include <functional>
#include <map>
#include <memory>
#include <string>

namespace deck {

constexpr int kDebugPortDefault = 9334;

struct DebugPort {
  struct Event { uint64_t conn = 0; int what = 0; std::string bytes; };
  using Handler = std::function<void(uint64_t conn, const core::HttpRequest& req)>;

  HWND hwnd = nullptr; UINT msg = 0; int port = 0; std::string error;
  std::unique_ptr<host::WinListener> listener;
  std::map<uint64_t, core::RequestReader> readers;

  bool running() const { return listener != nullptr && error.empty() && port > 0; }
  // The listener's thread hands every event to the window: everything else here runs on the window's own thread.
  bool start(HWND h, UINT m, int p) {
    hwnd = h; msg = m; port = p; error.clear();
    listener.reset(new host::WinListener([this](uint64_t c, int what, const char* b, size_t n) {
      Event* e = new Event; e->conn = c; e->what = what; if (b && n) e->bytes.assign(b, n);
      if (!PostMessageW(hwnd, msg, 0, (LPARAM)e)) delete e;
    }));
    if (!listener->listen("127.0.0.1", port, &error)) { if (error.empty()) error = "could not listen"; listener.reset(); return false; }
    return true;
  }
  void stop() { if (listener) listener->stop(); listener.reset(); readers.clear(); }
  // what: 0 accepted, 1 bytes, 2 closed (listener.hpp)
  void onEvent(Event* e, const Handler& h) {
    std::unique_ptr<Event> own(e);
    if (!listener) return;
    if (e->what == 2) { readers.erase(e->conn); return; }
    if (e->what == 0) { readers[e->conn]; return; }
    auto it = readers.find(e->conn); if (it == readers.end()) return;
    const core::RequestReader::Result r = it->second.feed(e->bytes.data(), e->bytes.size());
    if (r == core::RequestReader::More) return;
    if (r != core::RequestReader::Ready) { reply(e->conn, r == core::RequestReader::TooLarge ? 413 : 400, "text/plain; charset=utf-8", "bad request\n"); return; }
    const core::HttpRequest req = it->second.request();
    h(e->conn, req);
  }
  // one answer a connection, then it is closed (a tool asks one thing at a time)
  void reply(uint64_t conn, int status, const std::string& type, const std::string& body) {
    if (!listener) return;
    listener->send(conn, core::writeResponse(status, { { "content-type", type }, { "cache-control", "no-store" } }, body, false, true));
    listener->close(conn, true);
    readers.erase(conn);
  }
  // A request this port answers at all: made on this computer, to this computer, and not by a web page
  static bool allowed(const core::HttpRequest& req, std::string* why) {
    if (!req.header("origin").empty()) { if (why) *why = "a request from a web page (it carries an Origin) is not answered"; return false; }
    std::string host = req.header("host"); const size_t colon = host.rfind(':'); if (colon != std::string::npos) host.erase(colon);
    if (host != "127.0.0.1" && host != "localhost") { if (why) *why = "this port answers 127.0.0.1 and localhost only"; return false; }
    return true;
  }
};

}  // namespace deck
