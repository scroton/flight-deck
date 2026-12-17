// mac/Sources/DeckMacSeams/MacHost.cpp — dms_host_create: every macOS seam, wired to one inbox, as a DBHost.
// UNBUILT, UNTESTED: written on Windows, never compiled.
// Windows counterpart: the seam members and constructor of windows/host/localdeck.cpp (LocalDeck::Impl) /
// windows/src/deckhost.hpp (DeckHost::create). JS mirrored: main.js's requires (node-pty, fs, http, lib/platform.js).
#include "MacSeams.hpp"
#include "MacWorker.hpp"
#include "DeckMacSeams.h"

#include <atomic>
#include <signal.h>

namespace {
struct MacHost : DBHost {
  deck::mac::MacClock clockS;
  deck::mac::PosixFiles filesS;
  deck::mac::MacRandom randomS;
  deck::mac::MacProcessList procsS;
  std::unique_ptr<deck::mac::MacEnv> envS;
  std::unique_ptr<deck::mac::MacPtyHost> ptysS;
  std::unique_ptr<deck::mac::MacListener> listenerS;
  std::unique_ptr<deck::mac::MacNet> netS;
  std::unique_ptr<deck::core::Http> httpS;
  std::unique_ptr<deck::core::Credentials> credentialsS;
  std::unique_ptr<deck::mac::MacRunner> runnerS;       // the Gemini quota poll's hidden process (windows: WinRunner)
  std::unique_ptr<deck::mac::MacFileLog> logS;         // <state dir>/deck.log (windows: WinFileLog)
  std::unique_ptr<deck::mac::MacWorker> workerS;       // the deck's file looks and long reads, beside its thread (windows: WinWorker)

  explicit MacHost(const DMSOptions& o) {
    envS.reset(new deck::mac::MacEnv(o.login_environment != 0));
    ptysS.reset(new deck::mac::MacPtyHost(inbox));
    clock = &clockS; files = &filesS; random = &randomS; procs = &procsS; env = envS.get(); ptys = ptysS.get();
    runnerS.reset(new deck::mac::MacRunner(inbox)); runner = runnerS.get();   // only USED by a Gemini tile; starts nothing by itself
    workerS.reset(new deck::mac::MacWorker(inbox)); worker = workerS.get();   // (2026-12-17: no file look waits on a busy disk on the main thread)
    if (o.log_path && *o.log_path) { logS.reset(new deck::mac::MacFileLog(o.log_path)); log = logS.get(); }
    if (o.server) {
      listenerS.reset(new deck::mac::MacListener(inbox, o.test_port_low, o.test_port_high));
      netS.reset(new deck::mac::MacNet(o.test_port_low > 0));
      listener = listenerS.get(); net = netS.get();
    }
    if (o.http_and_credentials) {
      httpS = deck::mac::makeUrlSessionHttp(inbox);
      credentialsS = deck::mac::makeKeychainCredentials(clockS);
      http = httpS.get(); credentials = credentialsS.get();
    }
  }
  // db_deck_shutdown: the listener was stopped by the bridge (its thread joined); a request in flight is dropped.
  // The pty reader threads end by themselves when their children do (Deck::shutdown killed them).
  // The runner ends a run still going (its process group killed, its thread joined); no `done` is called after that.
  // The worker is told to stop, its jobs not begun dropped, its threads joined: no `done` of it runs after this.
  void quiesce() override { httpS.reset(); http = nullptr; runnerS.reset(); runner = nullptr; workerS.reset(); worker = nullptr; }
};
}  // namespace

DBHost* dms_host_create(const DMSOptions* options) {
  // a pty or a socket whose other end went away must be an EPIPE, not the end of the deck
  static std::atomic<bool> once{ false };
  if (!once.exchange(true)) signal(SIGPIPE, SIG_IGN);
  DMSOptions o{}; if (options) o = *options;
  return new MacHost(o);
}
