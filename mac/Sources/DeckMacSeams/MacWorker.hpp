// mac/Sources/DeckMacSeams/MacWorker.hpp — core::Worker for the macOS shell (2026-12-17): the jobs that would hold the deck's
// thread on a busy disk (a long transcript, the past sessions' listing) on two threads, and the deck's short looks at
// small files and folders (the sessions' status files, the Gemini / Codex / Grok tiles' files, the inboxes, the ask
// pages, the heartbeat's reads: core/deck/deck_impl.hpp lookBeside) on a thread of their own, so they never wait behind a
// long one. A job touches nothing of the deck's (PosixFiles and MacProcessList hold no state: safe beside it); its `done`
// is handed to the bridge's inbox and so runs on the deck's thread, at its next pump.
// Pure C++17 (std::thread): no macOS API but the threads' quality of service, so mac/Tests/build.ps1 builds and drives it
// on Windows too. Windows counterpart: windows/host/winwork.{hpp,cpp} (WinWorker).
// Destroying it (MacHost::quiesce, AFTER the deck's shutdown: db_deck_shutdown) tells every job to stop (`stop` turns
// true), drops the jobs not begun, joins the threads, and no `done` runs after that: nothing of ours runs after the deck.
#pragma once
#include "core/deck/seams.hpp"
#include "DeckBridgeHost.hpp"

#include <memory>

namespace deck { namespace mac {

class MacWorker : public core::Worker {
 public:
  explicit MacWorker(std::shared_ptr<db::Inbox> inbox, int threads = 2);   // threads: the long jobs' (1..8)
  ~MacWorker() override;
  void run(std::function<void(const std::atomic<bool>& stop)> job, std::function<void()> done) override;
  bool runQuick(std::function<void(const std::atomic<bool>& stop)> job, std::function<void()> done) override;
  struct Impl;
 private:
  std::unique_ptr<Impl> d;
};

}}  // namespace deck::mac
