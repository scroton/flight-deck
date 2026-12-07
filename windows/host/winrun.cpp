// windows/host/winrun.cpp — see winrun.hpp.
#ifndef UNICODE
#define UNICODE
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include "winrun.hpp"
#include "conpty.hpp"      // widen / narrow / argsToCommandLine / environmentBlock

#include <windows.h>

#include <algorithm>
#include <mutex>
#include <set>
#include <thread>
#include <vector>

namespace deck { namespace host {

struct WinRunner::Impl {
  Post post;
  std::mutex m;
  std::vector<std::thread> threads;
  std::set<HANDLE> running;                                    // the processes still going: ended at destruction
  std::shared_ptr<bool> alive = std::make_shared<bool>(true);
};

static bool endsWithI(const std::wstring& s, const wchar_t* tail) {
  const size_t n = wcslen(tail);
  if (s.size() < n) return false;
  for (size_t i = 0; i < n; i++) if (towlower(s[s.size() - n + i]) != tail[i]) return false;
  return true;
}

static core::RunResult runOne(const core::RunSpec& spec, WinRunner::Impl* d) {
  core::RunResult r;
  const std::wstring file = widen(spec.file);
  std::vector<std::wstring> args; for (const std::string& a : spec.args) args.push_back(widen(a));
  std::wstring cmd;
  std::wstring app;                                            // lpApplicationName: the program itself, never a Path search
  if (endsWithI(file, L".cmd") || endsWithI(file, L".bat")) {
    // Node's execFile(`"${exe}"`, args, { shell: true }): cmd.exe /d /s /c ""<exe>" args"
    wchar_t sys[MAX_PATH] = {};
    const UINT n = GetSystemDirectoryW(sys, MAX_PATH);
    app = (n && n < MAX_PATH) ? std::wstring(sys) + L"\\cmd.exe" : std::wstring(L"C:\\Windows\\System32\\cmd.exe");
    std::wstring line = L"\"" + file + L"\"";
    for (const std::wstring& a : args) line += L" " + a;
    cmd = L"\"" + app + L"\" /d /s /c \"" + line + L"\"";
  } else {
    app = file;
    cmd = argsToCommandLine(file, args);
  }
  std::vector<std::wstring> env; for (const auto& kv : spec.env) env.push_back(widen(kv.first + "=" + kv.second));
  std::wstring envBlock = environmentBlock(env);

  SECURITY_ATTRIBUTES sa = { sizeof sa, nullptr, TRUE };
  HANDLE rd = nullptr, wr = nullptr;
  if (!CreatePipe(&rd, &wr, &sa, 0)) { r.error = "spawn failed: no pipe"; return r; }
  SetHandleInformation(rd, HANDLE_FLAG_INHERIT, 0);
  HANDLE nul = CreateFileW(L"NUL", GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, &sa, OPEN_EXISTING, 0, nullptr);
  STARTUPINFOW si; ZeroMemory(&si, sizeof si); si.cb = sizeof si;
  si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW; si.wShowWindow = SW_HIDE;
  si.hStdOutput = wr; si.hStdError = nul; si.hStdInput = nul;
  PROCESS_INFORMATION pi; ZeroMemory(&pi, sizeof pi);
  std::vector<wchar_t> mutableCmd(cmd.begin(), cmd.end()); mutableCmd.push_back(L'\0');
  const std::wstring cwd = widen(spec.cwd);
  const BOOL ok = CreateProcessW(app.c_str(), mutableCmd.data(), nullptr, nullptr, TRUE, CREATE_NO_WINDOW | CREATE_UNICODE_ENVIRONMENT,
    envBlock.empty() ? nullptr : (LPVOID)envBlock.data(), cwd.empty() ? nullptr : cwd.c_str(), &si, &pi);
  CloseHandle(wr);
  if (nul != INVALID_HANDLE_VALUE) CloseHandle(nul);
  if (!ok) { r.error = "spawn failed (error " + std::to_string(GetLastError()) + ")"; CloseHandle(rd); return r; }
  CloseHandle(pi.hThread);
  { std::lock_guard<std::mutex> g(d->m); d->running.insert(pi.hProcess); }
  const ULONGLONG until = GetTickCount64() + (ULONGLONG)std::max(0.0, spec.timeoutMs);
  bool timedOut = false, tooBig = false;
  for (;;) {
    DWORD avail = 0;
    if (!PeekNamedPipe(rd, nullptr, 0, nullptr, &avail, nullptr)) break;            // the child closed its end
    if (avail) {
      char b[4096]; DWORD n = 0;
      if (!ReadFile(rd, b, sizeof b, &n, nullptr) || !n) break;
      r.out.append(b, n);
      if (r.out.size() > spec.maxOut) { tooBig = true; break; }
      continue;
    }
    if (WaitForSingleObject(pi.hProcess, 20) == WAIT_OBJECT_0) { if (!PeekNamedPipe(rd, nullptr, 0, nullptr, &avail, nullptr) || !avail) break; continue; }
    if (GetTickCount64() > until) { timedOut = true; break; }
  }
  if (timedOut || tooBig) TerminateProcess(pi.hProcess, 1);
  WaitForSingleObject(pi.hProcess, 2000);
  DWORD code = 1; GetExitCodeProcess(pi.hProcess, &code);
  { std::lock_guard<std::mutex> g(d->m); d->running.erase(pi.hProcess); }
  CloseHandle(pi.hProcess);
  CloseHandle(rd);
  r.code = (int)code;
  if (timedOut) r.error = "timed out";
  else if (tooBig) r.error = "maxBuffer exceeded";
  else if (code != 0) r.error = "exit code " + std::to_string((int)code);
  else r.ok = true;
  return r;
}

WinRunner::WinRunner(Post post) : d(new Impl) { d->post = std::move(post); }
WinRunner::~WinRunner() {
  std::vector<std::thread> threads;
  {
    std::lock_guard<std::mutex> g(d->m);
    *d->alive = false;
    for (HANDLE h : d->running) TerminateProcess(h, 1);       // nothing of ours runs after the deck
    threads.swap(d->threads);
  }
  for (std::thread& t : threads) if (t.joinable()) t.join();
}
void WinRunner::run(const core::RunSpec& spec, std::function<void(const core::RunResult&)> done) {
  Post post = d->post; std::shared_ptr<bool> alive = d->alive; Impl* impl = d.get();
  std::lock_guard<std::mutex> g(d->m);
  if (!*d->alive) return;
  d->threads.emplace_back([spec, done, post, alive, impl] {
    const core::RunResult r = runOne(spec, impl);
    post([r, done, alive] { if (*alive) done(r); });
  });
}

}}  // namespace deck::host
