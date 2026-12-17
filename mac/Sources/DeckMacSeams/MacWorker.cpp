// mac/Sources/DeckMacSeams/MacWorker.cpp — see MacWorker.hpp. Built and driven on Windows by mac/Tests/build.ps1
// (bridge_test.cpp); the one Mac-only line, the threads' quality of service, is under __APPLE__.
#include "MacWorker.hpp"

#include <algorithm>
#include <condition_variable>
#include <deque>
#include <mutex>
#include <thread>
#include <vector>

#if defined(__APPLE__)
#include <pthread.h>
#include <pthread/qos.h>
#endif

namespace deck { namespace mac {

struct MacWorker::Impl {
  struct Job { std::function<void(const std::atomic<bool>&)> job; std::function<void()> done; };
  std::shared_ptr<db::Inbox> inbox;
  std::mutex m;
  std::condition_variable cv, cvQuick;
  std::deque<Job> queue, quick;                   // the long jobs; the short looks (one thread takes these and nothing else)
  std::vector<std::thread> threads;
  std::thread quickThread;
  std::atomic<bool> stop{ false };
  // read and written on the deck's thread only (inside the inbox's task, and in the destructor, which runs there too)
  std::shared_ptr<bool> alive = std::make_shared<bool>(true);

  void loop(std::deque<Job>& q, std::condition_variable& c) {
    for (;;) {
      Job j;
      {
        std::unique_lock<std::mutex> g(m);
        c.wait(g, [&] { return stop.load() || !q.empty(); });
        if (stop.load()) return;
        j = std::move(q.front()); q.pop_front();
      }
      try { j.job(stop); } catch (...) { /* a job that threw has no answer worth keeping; its done still says it is over */ }
      if (stop.load()) return;
      std::shared_ptr<bool> a = alive; std::function<void()> done = std::move(j.done);
      inbox->task([a, done] { if (*a && done) done(); });
    }
  }
};

MacWorker::MacWorker(std::shared_ptr<db::Inbox> inbox, int threads) : d(new Impl) {
  d->inbox = std::move(inbox);
  threads = std::max(1, std::min(threads, 8));
  Impl* impl = d.get();
  for (int i = 0; i < threads; i++) d->threads.emplace_back([impl] {
#if defined(__APPLE__)
    pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);     // the window and the terminals come first (WinWorker: below normal)
#endif
    impl->loop(impl->queue, impl->cv);
  });
  // the short looks: what they read is what the window shows, so a normal quality of service
  d->quickThread = std::thread([impl] {
#if defined(__APPLE__)
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
#endif
    impl->loop(impl->quick, impl->cvQuick);
  });
}
MacWorker::~MacWorker() {
  {
    std::lock_guard<std::mutex> g(d->m);
    d->stop.store(true);
    d->queue.clear(); d->quick.clear();
  }
  *d->alive = false;                              // (the deck's thread: a done already in the inbox finds it so and does nothing)
  d->cv.notify_all(); d->cvQuick.notify_all();
  for (std::thread& t : d->threads) if (t.joinable()) t.join();
  if (d->quickThread.joinable()) d->quickThread.join();
}
void MacWorker::run(std::function<void(const std::atomic<bool>& stop)> job, std::function<void()> done) {
  {
    std::lock_guard<std::mutex> g(d->m);
    if (d->stop.load()) return;
    d->queue.push_back({ std::move(job), std::move(done) });
  }
  d->cv.notify_one();
}
bool MacWorker::runQuick(std::function<void(const std::atomic<bool>& stop)> job, std::function<void()> done) {
  {
    std::lock_guard<std::mutex> g(d->m);
    if (d->stop.load()) return true;              // going down: taken, never answered (as run)
    d->quick.push_back({ std::move(job), std::move(done) });
  }
  d->cvQuick.notify_one();
  return true;
}

}}  // namespace deck::mac
