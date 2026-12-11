// windows/host/winwork.hpp — core::Worker on Windows: two threads that take jobs off one queue, so work that would
// hold the deck's thread (and with it the window) for seconds happens beside it. Its one user today: the read and
// parse of a long transcript (core/deck/deck.cpp pollTail; the stall logger named it, 2026-12-07).
// Two, not one: a session's transcript can be hundreds of MB (about 75 MB a second on one thread, measured), and the
// other tiles should not all wait behind it. Not more: they share the heap with the main thread.
// A job runs below normal priority and touches nothing of the deck's; when it is over its `done` is handed to `post`,
// which the shell runs on the deck's thread (the WinRunner / WinHttpGet pattern). Destroying it tells every job to
// stop (`stop` turns true), drops the jobs not begun, and joins the threads: nothing of ours runs after the deck.
#pragma once
#include "../../core/deck/seams.hpp"
#include <functional>
#include <memory>

namespace deck { namespace host {

class WinWorker : public core::Worker {
 public:
  using Post = std::function<void(std::function<void()>)>;     // run this on the deck's thread
  explicit WinWorker(Post post, int threads = 0);              // 0 = two; at most 8
  ~WinWorker() override;
  void run(std::function<void(const std::atomic<bool>& stop)> job, std::function<void()> done) override;
  // a thread of its own for the short jobs (2026-12-08): they never queue behind a transcript read
  bool runQuick(std::function<void(const std::atomic<bool>& stop)> job, std::function<void()> done) override;
  struct Impl;
  // The worker a deck gets: two threads. A test may ask for none (CLAUDE_DECK_TAIL_INLINE=1: everything in place, as it
  // was before there was one) or for more threads (CLAUDE_DECK_WORKERS). Null = none.
  static std::unique_ptr<WinWorker> forDeck(Post post);
 private:
  std::unique_ptr<Impl> d;
};

}}  // namespace deck::host
