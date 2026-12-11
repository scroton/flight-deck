// mac/Sources/DeckMacSeams/MacRunLog.cpp — core::Runner (one hidden process, its stdout captured) and core::Log (the
// deck's event log file) for macOS.
// UNBUILT, UNTESTED: written on Windows, never compiled. Plain POSIX.
// Windows counterpart: windows/host/winrun.{hpp,cpp} (WinRunner) and WinFileLog in windows/host/winseams.{hpp,cpp}.
// JS mirrored: lib/agyusage.js (execFile with windowsHide, maxBuffer, timeout) and main.js's console.log lines.
//
// RUNNER. The contract of core/deck/seams.hpp: the program, its arguments, its WHOLE environment, its folder; stdout
// captured up to maxOut bytes, ended after timeoutMs; `done` called once, later, on the DECK'S thread (here: handed to the
// inbox, as the Http seam does). Hidden by nature - a Mac has no console to open; stdin and stderr go to /dev/null (as the
// Windows body puts them on NUL). One worker thread per run; the process is its own process group so a timeout takes its
// children with it; destroying the runner kills what still runs and joins the threads (nothing of ours runs after the
// deck). Result texts are the Windows body's, word for word: "spawn failed", "timed out", "maxBuffer exceeded",
// "exit code N".
// LOG. One finished, timestamped line per call (the core stamps it): appended to <path>; once the file is at `cap` bytes
// (1 MB) it becomes <path>.1 (the older .1 replaced) and a new file starts. A line that cannot be written is dropped.
// The one difference from the Windows file: the line ends with LF, not CRLF.
#include "MacSeams.hpp"

#include <algorithm>
#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <set>
#include <thread>

#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

extern char** environ;

namespace deck { namespace mac {

namespace {
bool isExecutableFile(const std::string& p) { struct stat st; return ::stat(p.c_str(), &st) == 0 && S_ISREG(st.st_mode) && access(p.c_str(), X_OK) == 0; }
std::string envOf(const core::EnvList& env, const char* name) { for (const auto& kv : env) if (kv.first == name) return kv.second; return std::string(); }
// execvp's lookup against the CHILD's PATH (a bare name); a name with a slash is used as it is (a relative one against cwd)
std::string findProgram(const std::string& file, const core::EnvList& env, const std::string& cwd) {
  if (file.find('/') != std::string::npos) {
    if (file[0] == '/' || cwd.empty()) return isExecutableFile(file) ? file : std::string();
    const std::string rel = cwd + "/" + file; return isExecutableFile(rel) ? rel : std::string();
  }
  std::string path = envOf(env, "PATH"); if (path.empty()) { const char* p = getenv("PATH"); path = p ? p : "/usr/bin:/bin:/usr/sbin:/sbin"; }
  for (size_t p = 0; p <= path.size();) {
    const size_t q = std::min(path.find(':', p), path.size());
    const std::string full = (q > p ? path.substr(p, q - p) : std::string(".")) + "/" + file;
    if (isExecutableFile(full)) return full;
    p = q + 1;
  }
  return std::string();
}
double monoMs() { struct timeval tv; gettimeofday(&tv, nullptr); return (double)tv.tv_sec * 1000.0 + (double)tv.tv_usec / 1000.0; }
}  // namespace

struct MacRunner::Impl {
  std::shared_ptr<db::Inbox> inbox;
  std::mutex m;
  std::vector<std::thread> threads;
  std::set<pid_t> running;                                   // the process groups still going: killed at destruction
  std::shared_ptr<bool> alive = std::make_shared<bool>(true);
};

static core::RunResult runOne(const core::RunSpec& spec, MacRunner::Impl* d) {
  core::RunResult r;
  const std::string exe = findProgram(spec.file, spec.env, spec.cwd);
  if (exe.empty()) { r.error = "spawn failed (error " + std::to_string(ENOENT) + ")"; return r; }
  int fds[2];
  if (pipe(fds) != 0) { r.error = "spawn failed: no pipe"; return r; }
  fcntl(fds[0], F_SETFD, FD_CLOEXEC);
  posix_spawn_file_actions_t fa; posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_adddup2(&fa, fds[1], 1);                                   // stdout -> the pipe
  posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0);                 // stdin, stderr on the null device
  posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);
  posix_spawn_file_actions_addclose(&fa, fds[1]);
  if (!spec.cwd.empty()) posix_spawn_file_actions_addchdir_np(&fa, spec.cwd.c_str());   // VERIFY: addchdir_np needs macOS 10.15+ and <spawn.h>; else fork / chdir / execve
  posix_spawnattr_t at; posix_spawnattr_init(&at);
  posix_spawnattr_setflags(&at, POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT);   // its own group; no inherited descriptors  VERIFY: CLOEXEC_DEFAULT is Apple's (as in runCapture)
  posix_spawnattr_setpgroup(&at, 0);
  std::vector<char*> argv; argv.push_back(const_cast<char*>(spec.file.c_str()));
  for (const std::string& a : spec.args) argv.push_back(const_cast<char*>(a.c_str()));
  argv.push_back(nullptr);
  std::vector<std::string> envStore; std::vector<char*> envp;                           // an empty list = this process's environment, as the Windows body
  for (const auto& kv : spec.env) envStore.push_back(kv.first + "=" + kv.second);
  for (std::string& s : envStore) envp.push_back(&s[0]);
  envp.push_back(nullptr);
  pid_t pid = 0;
  const int rc = posix_spawn(&pid, exe.c_str(), &fa, &at, argv.data(), spec.env.empty() ? environ : envp.data());
  posix_spawn_file_actions_destroy(&fa); posix_spawnattr_destroy(&at);
  ::close(fds[1]);
  if (rc != 0) { ::close(fds[0]); r.error = "spawn failed (error " + std::to_string(rc) + ")"; return r; }
  { std::lock_guard<std::mutex> g(d->m); d->running.insert(pid); }
  const double until = monoMs() + std::max(0.0, spec.timeoutMs);
  bool timedOut = false, tooBig = false, killed = false;
  for (;;) {
    { std::lock_guard<std::mutex> g(d->m); if (!*d->alive) { killed = true; break; } }       // the runner is going down
    const double left = until - monoMs();
    if (left <= 0) { timedOut = true; break; }
    struct pollfd p = { fds[0], POLLIN, 0 };
    const int pr = poll(&p, 1, (int)std::min(left, 50.0));
    if (pr < 0) { if (errno == EINTR) continue; break; }
    if (pr == 0) continue;
    char b[4096]; const ssize_t n = ::read(fds[0], b, sizeof b);
    if (n < 0) { if (errno == EINTR) continue; break; }
    if (n == 0) break;                                                                   // the child closed its end
    r.out.append(b, (size_t)n);
    if (r.out.size() > spec.maxOut) { tooBig = true; break; }
  }
  if (timedOut || tooBig || killed) kill(-pid, SIGKILL);                                 // the group: its children too
  int status = 0; pid_t w;
  do { w = waitpid(pid, &status, 0); } while (w < 0 && errno == EINTR);
  { std::lock_guard<std::mutex> g(d->m); d->running.erase(pid); }
  ::close(fds[0]);
  int code = 1;
  if (w == pid) code = WIFEXITED(status) ? WEXITSTATUS(status) : (WIFSIGNALED(status) ? 128 + WTERMSIG(status) : 1);
  r.code = (timedOut || tooBig || killed) ? 1 : code;                                    // (the Windows body: TerminateProcess(h, 1))
  if (timedOut) r.error = "timed out";
  else if (tooBig) r.error = "maxBuffer exceeded";
  else if (code != 0) r.error = "exit code " + std::to_string(code);
  else r.ok = true;
  return r;
}

MacRunner::MacRunner(std::shared_ptr<db::Inbox> inbox) : d(new Impl) { d->inbox = std::move(inbox); }
MacRunner::~MacRunner() {
  std::vector<std::thread> threads;
  {
    std::lock_guard<std::mutex> g(d->m);
    *d->alive = false;                                                                   // each worker sees it within 50 ms and kills its group
    for (pid_t p : d->running) kill(-p, SIGKILL);                                        // nothing of ours runs after the deck
    threads.swap(d->threads);
  }
  for (std::thread& t : threads) if (t.joinable()) t.join();
}
void MacRunner::run(const core::RunSpec& spec, std::function<void(const core::RunResult&)> done) {
  std::shared_ptr<db::Inbox> inbox = d->inbox; std::shared_ptr<bool> alive = d->alive; Impl* impl = d.get();
  std::lock_guard<std::mutex> g(d->m);
  if (!*d->alive) return;
  d->threads.emplace_back([spec, done, inbox, alive, impl] {
    const core::RunResult r = runOne(spec, impl);
    inbox->task([r, done, alive] { if (*alive) done(r); });                              // on the deck's thread, at the next pump
  });
}

// ------------------------------------------------------------------------------------------------ the log
void MacFileLog::line(const std::string& text) {
  struct stat st;
  if (::stat(path_.c_str(), &st) == 0 && (uint64_t)st.st_size >= cap_) ::rename(path_.c_str(), (path_ + ".1").c_str());   // rename(2) replaces the older .1
  const int fd = ::open(path_.c_str(), O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0644);
  if (fd < 0) return;                                                                    // a line that cannot be written is dropped
  const std::string out = text + "\n";
  const ssize_t n = ::write(fd, out.data(), out.size()); (void)n;
  ::close(fd);
}

}}  // namespace deck::mac
