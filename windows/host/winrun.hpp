// windows/host/winrun.hpp — core::Runner on Windows: one short program run to its end, hidden (CREATE_NO_WINDOW,
// SW_HIDE, stdin and stderr on NUL), its stdout read through a pipe on a worker thread, killed after spec.timeoutMs.
// The answer is handed to `post`, which the shell runs on the deck's thread (the WinHttpGet pattern). A .cmd / .bat goes
// through `cmd.exe /d /s /c`, as Node's execFile with shell: true (lib/agyusage.js); anything else is started directly.
// Its one user: the Gemini (agy) tiles' quota poller, `agy usage --json` every 5 min while an agy tile runs
// (core/deck/deck_agy.cpp). Destroying it ends every run still going (TerminateProcess) and joins the threads.
#pragma once
#include "../../core/deck/seams.hpp"
#include <functional>
#include <memory>

namespace deck { namespace host {

class WinRunner : public core::Runner {
 public:
  using Post = std::function<void(std::function<void()>)>;     // run this on the deck's thread
  explicit WinRunner(Post post);
  ~WinRunner() override;
  void run(const core::RunSpec& spec, std::function<void(const core::RunResult&)> done) override;
  struct Impl;                                                 // defined in winrun.cpp only (its worker function takes it)
 private:
  std::unique_ptr<Impl> d;
};

}}  // namespace deck::host
