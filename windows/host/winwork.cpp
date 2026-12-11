// windows/host/winwork.cpp — see winwork.hpp.
#ifndef UNICODE
#define UNICODE
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include "winwork.hpp"

#include <windows.h>

#include <algorithm>
#include <condition_variable>
#include <cstdlib>
#include <deque>
#include <mutex>
#include <thread>
#include <vector>

namespace deck { namespace host {

struct WinWorker::Impl {
  struct Job { std::function<void(const std::atomic<bool>&)> job; std::function<void()> done; };
  Post post;
  std::mutex m;
  std::condition_variable cv;
  std::deque<Job> queue;
  std::deque<Job> quick;                          // runQuick's: one thread takes these and nothing else
  std::condition_variable cvQuick;
  std::thread quickThread;
  std::vector<std::thread> threads;
  std::atomic<bool> stop{ false };
  std::shared_ptr<bool> alive = std::make_shared<bool>(true);   // read on the deck's thread only (inside `post`)

  void loop() {
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_BELOW_NORMAL);   // the window and the terminals come first
    for (;;) {
      Job j;
      {
        std::unique_lock<std::mutex> g(m);
        cv.wait(g, [this] { return stop.load() || !queue.empty(); });
        if (stop.load()) return;
        j = std::move(queue.front()); queue.pop_front();
      }
      try { j.job(stop); } catch (...) { /* a job that threw has no answer worth keeping; its done still says it is over */ }
      if (stop.load()) return;
      std::shared_ptr<bool> a = alive; std::function<void()> done = std::move(j.done);
      post([a, done] { if (*a) done(); });
    }
  }
  // the quick jobs' thread: normal priority (a few small files; what it reads is what the window shows)
  void loopQuick() {
    for (;;) {
      Job j;
      {
        std::unique_lock<std::mutex> g(m);
        cvQuick.wait(g, [this] { return stop.load() || !quick.empty(); });
        if (stop.load()) return;
        j = std::move(quick.front()); quick.pop_front();
      }
      try { j.job(stop); } catch (...) { }
      if (stop.load()) return;
      std::shared_ptr<bool> a = alive; std::function<void()> done = std::move(j.done);
      post([a, done] { if (*a) done(); });
    }
  }
};

WinWorker::WinWorker(Post post, int threads) : d(new Impl) {
  d->post = std::move(post);
  threads = threads <= 0 ? 2 : std::min(threads, 8);
  Impl* impl = d.get();
  for (int i = 0; i < threads; i++) d->threads.emplace_back([impl] { impl->loop(); });
  d->quickThread = std::thread([impl] { impl->loopQuick(); });
}
WinWorker::~WinWorker() {
  {
    std::lock_guard<std::mutex> g(d->m);
    d->stop.store(true);
    d->queue.clear(); d->quick.clear();
  }
  *d->alive = false;                                             // (the deck's thread: the same one `post` runs its tasks on)
  d->cv.notify_all(); d->cvQuick.notify_all();
  for (std::thread& t : d->threads) if (t.joinable()) t.join();
  if (d->quickThread.joinable()) d->quickThread.join();
}
std::unique_ptr<WinWorker> WinWorker::forDeck(Post post) {
  char off[8] = {}; const DWORD n = GetEnvironmentVariableA("CLAUDE_DECK_TAIL_INLINE", off, sizeof off);
  if (n == 1 && off[0] == '1') return nullptr;
  char wn[8] = {}; GetEnvironmentVariableA("CLAUDE_DECK_WORKERS", wn, sizeof wn);
  return std::unique_ptr<WinWorker>(new WinWorker(std::move(post), atoi(wn)));
}
void WinWorker::run(std::function<void(const std::atomic<bool>& stop)> job, std::function<void()> done) {
  {
    std::lock_guard<std::mutex> g(d->m);
    if (d->stop.load()) return;
    d->queue.push_back({ std::move(job), std::move(done) });
  }
  d->cv.notify_one();
}
bool WinWorker::runQuick(std::function<void(const std::atomic<bool>& stop)> job, std::function<void()> done) {
  {
    std::lock_guard<std::mutex> g(d->m);
    if (d->stop.load()) return true;                               // going down: taken, never answered (as run)
    d->quick.push_back({ std::move(job), std::move(done) });
  }
  d->cvQuick.notify_one();
  return true;
}

}}  // namespace deck::host
