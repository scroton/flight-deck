// windows/host/stall.hpp - the stall logger (2026-12-07: the native deck's window went "Not Responding" for some
// seconds, several times a morning, and nothing recorded why).
//
// A watchdog thread posts a ping to the process's hub window four times a second. A ping the main thread has not
// answered after one second is a stall: the window is not taking input either. The watchdog then writes to deck.log
//   - how long, and how many messages the main thread handled since the ping (0 or 1 = stuck inside one call;
//     many = a backlog of messages),
//   - the message it is in, and what it said it was doing (the marks below: "deck pump > file write C:\...\tiles.json"),
//   - its stack: the return addresses found on it, as module+offset, a system DLL's with the nearest exported name.
// Again at 3 s and 5 s if it lasts, and one line when the main thread answers again. Rate-limited.
//
// Marks: `stall::Scope s("file write", path);` on the main thread says what it is busy with until the scope ends.
// They cost a string copy into a fixed slot; on any other thread they do nothing.
//
// The stack is taken without the unwinder: the main thread is suspended only for a GetThreadContext and a copy of its
// stack's top (no lock is taken while it is suspended, so the watchdog cannot deadlock with it), resumed, and the
// copy is then scanned for values that are return addresses (they point just behind a call instruction inside a
// loaded module). A scan can list a stale frame; it never stops the deck. An offset in ClaudeDeckNative.exe is
// resolved with the link map of that build (windows/tools/stall-symbols.ps1).
#pragma once
#include <windows.h>
#include <string>

namespace stall {

constexpr UINT WM_STALLPING = WM_APP + 60;       // to the hub: wParam = the ping's number (answer with pong())

// ---- the main thread's side
void mainThreadIs(DWORD tid);                    // call once, on the main thread, before anything else here
void message(UINT msg, WPARAM w);                // the message about to be dispatched (the main loop)
void pong(WPARAM seq);                           // the hub got a ping
struct Scope {                                   // "what I am doing", until it goes out of scope
  explicit Scope(const char* what, const char* detail = nullptr);
  Scope(const char* what, const std::string& detail);
  ~Scope();
  Scope(const Scope&) = delete; Scope& operator=(const Scope&) = delete;
 private:
  bool on_ = false;
};

// ---- the watchdog
// hub: the window the pings go to; logFile: deck.log (a line is appended whole, by this thread only);
// thresholdMs: 1000 in a real run (a test asks for less)
void start(HWND hub, const std::wstring& logFile, unsigned thresholdMs = 1000);
void stop();
// (tests) what the watchdog logged so far, and how many stalls it saw
unsigned stallsSeen();
bool onMainThread();                            // false on any other thread once the main one is known

}  // namespace stall
