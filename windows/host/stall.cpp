// windows/host/stall.cpp - see stall.hpp.
#include "stall.hpp"
#define PSAPI_VERSION 2          // EnumProcessModules and friends from kernel32 (K32...): no psapi.lib
#include <psapi.h>
#include <atomic>
#include <vector>
#include <algorithm>
#include <cstdio>
#include <cstring>
#include <cstdint>

namespace stall {
namespace {

constexpr int kDepth = 8, kMark = 220;
constexpr size_t kStackCopy = 96 * 1024;         // the top of the main thread's stack that is scanned
constexpr int kFrames = 36;

struct State {
  // the marks: written by the main thread only; the watchdog reads them while the main thread may be writing (a torn
  // read shows a half-old text, never runs off the slot: every slot ends in a 0 that is never overwritten)
  char marks[kDepth][kMark + 1] = {};
  std::atomic<int> depth{ 0 };
  std::atomic<unsigned> msg{ 0 };
  std::atomic<unsigned long long> msgW{ 0 }, handled{ 0 };
  std::atomic<unsigned> pingSeq{ 0 }, pongSeq{ 0 };
  std::atomic<unsigned long long> pingAt{ 0 }, handledAtPing{ 0 };
  DWORD mainTid = 0;
  HANDLE mainThread = nullptr, thread = nullptr, wake = nullptr;
  HWND hub = nullptr;
  std::wstring logFile;
  unsigned thresholdMs = 1000;
  std::atomic<bool> quit{ false };
  std::atomic<unsigned> seen{ 0 };
  unsigned char* stackCopy = nullptr;            // kStackCopy bytes, made once
};
State& S() { static State s; return s; }

void setMark(char* slot, const char* what, const char* detail) {
  size_t n = 0;
  if (what) for (; what[n] && n < kMark; n++) slot[n] = what[n];
  if (detail && *detail && n + 1 < kMark) { slot[n++] = ' '; for (size_t i = 0; detail[i] && n < kMark; i++, n++) slot[n] = detail[i]; }
  slot[n] = 0;
}

// ---- one line into deck.log: opened for append, written whole, closed (the deck's own log writer does the same)
void logLine(const std::string& text) {
  State& s = S();
  if (s.logFile.empty()) return;
  SYSTEMTIME t; GetLocalTime(&t);
  char ts[40]; snprintf(ts, sizeof ts, "%04d-%02d-%02d %02d:%02d:%02d ", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond);
  const std::string line = std::string(ts) + "[stall] " + text + "\r\n";
  HANDLE h = CreateFileW(s.logFile.c_str(), FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return;
  DWORD n = 0; WriteFile(h, line.data(), (DWORD)line.size(), &n, nullptr);
  CloseHandle(h);
}

const char* msgName(unsigned m) {
  switch (m) {
    case WM_PAINT: return "WM_PAINT"; case WM_TIMER: return "WM_TIMER"; case WM_SIZE: return "WM_SIZE"; case WM_MOUSEMOVE: return "WM_MOUSEMOVE";
    case WM_LBUTTONDOWN: return "WM_LBUTTONDOWN"; case WM_LBUTTONUP: return "WM_LBUTTONUP"; case WM_KEYDOWN: return "WM_KEYDOWN"; case WM_CHAR: return "WM_CHAR";
    case WM_MOUSEWHEEL: return "WM_MOUSEWHEEL"; case WM_APP + 1: return "WM_WS (a deck message for a window)"; case WM_APP + 2: return "WM_LOCALDECK (pty output or an exit)";
    case WM_APP + 3: return "WM_TOASTCLICK"; case WM_APP + 4: return "WM_SHELLTASK"; case WM_STALLPING: return "the ping itself";
    default: return "";
  }
}

// ---- the modules loaded now, and a module's exports (a system DLL's frames get the nearest exported name)
struct Mod { uintptr_t base = 0, size = 0; std::string name; bool own = false; std::vector<std::pair<uint32_t, std::string>> exports; bool parsed = false; };
std::vector<Mod> modules() {
  std::vector<Mod> out;
  HMODULE hs[512]; DWORD need = 0;
  if (!EnumProcessModules(GetCurrentProcess(), hs, sizeof hs, &need)) return out;
  const HMODULE self = GetModuleHandleW(nullptr);
  for (DWORD i = 0; i < need / sizeof(HMODULE) && i < 512; i++) {
    MODULEINFO mi = {}; char nm[160] = {};
    if (!GetModuleInformation(GetCurrentProcess(), hs[i], &mi, sizeof mi)) continue;
    GetModuleBaseNameA(GetCurrentProcess(), hs[i], nm, sizeof nm - 1);
    Mod m; m.base = (uintptr_t)mi.lpBaseOfDll; m.size = mi.SizeOfImage; m.name = nm; m.own = hs[i] == self;
    const size_t dot = m.name.rfind('.'); if (dot != std::string::npos) m.name.resize(dot);
    out.push_back(std::move(m));
  }
  return out;
}
void parseExports(Mod& m) {
  m.parsed = true;
  const unsigned char* b = (const unsigned char*)m.base;
  const IMAGE_DOS_HEADER* dos = (const IMAGE_DOS_HEADER*)b;
  if (m.size < sizeof(IMAGE_DOS_HEADER) || dos->e_magic != IMAGE_DOS_SIGNATURE || (size_t)dos->e_lfanew + sizeof(IMAGE_NT_HEADERS64) > m.size) return;
  const IMAGE_NT_HEADERS64* nt = (const IMAGE_NT_HEADERS64*)(b + dos->e_lfanew);
  if (nt->Signature != IMAGE_NT_SIGNATURE || nt->OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC) return;
  const IMAGE_DATA_DIRECTORY& d = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_EXPORT];
  if (!d.VirtualAddress || d.VirtualAddress + sizeof(IMAGE_EXPORT_DIRECTORY) > m.size) return;
  const IMAGE_EXPORT_DIRECTORY* ed = (const IMAGE_EXPORT_DIRECTORY*)(b + d.VirtualAddress);
  if ((size_t)ed->AddressOfNames + 4ull * ed->NumberOfNames > m.size || (size_t)ed->AddressOfNameOrdinals + 2ull * ed->NumberOfNames > m.size
      || (size_t)ed->AddressOfFunctions + 4ull * ed->NumberOfFunctions > m.size) return;
  const DWORD* names = (const DWORD*)(b + ed->AddressOfNames); const WORD* ords = (const WORD*)(b + ed->AddressOfNameOrdinals); const DWORD* funcs = (const DWORD*)(b + ed->AddressOfFunctions);
  for (DWORD i = 0; i < ed->NumberOfNames && i < 20000; i++) {
    if (names[i] >= m.size || ords[i] >= ed->NumberOfFunctions) continue;
    const uint32_t rva = funcs[ords[i]];
    if (rva >= d.VirtualAddress && rva < d.VirtualAddress + d.Size) continue;      // a forwarder, not code
    const char* n = (const char*)(b + names[i]); size_t len = 0; while (names[i] + len < m.size && n[len] && len < 80) len++;
    m.exports.emplace_back(rva, std::string(n, len));
  }
  std::sort(m.exports.begin(), m.exports.end());
}
std::string nameOf(std::vector<Mod>& mods, uintptr_t pc) {
  for (Mod& m : mods) {
    if (pc < m.base || pc >= m.base + m.size) continue;
    const uint32_t rva = (uint32_t)(pc - m.base);
    char buf[160];
    if (m.own) { snprintf(buf, sizeof buf, "%s+0x%x", m.name.c_str(), rva); return buf; }
    if (!m.parsed) parseExports(m);
    auto it = std::upper_bound(m.exports.begin(), m.exports.end(), std::make_pair(rva, std::string("\x7f")));
    if (it != m.exports.begin()) { --it; if (rva - it->first < 0x4000) { snprintf(buf, sizeof buf, "%s!%s+0x%x", m.name.c_str(), it->second.c_str(), rva - it->first); return buf; } }
    snprintf(buf, sizeof buf, "%s+0x%x", m.name.c_str(), rva); return buf;
  }
  return std::string();
}
// is `pc` a return address: inside a module's image, and the bytes before it are a call instruction
bool afterCall(const std::vector<Mod>& mods, uintptr_t pc) {
  for (const Mod& m : mods) {
    if (pc < m.base + 0x1000 + 8 || pc >= m.base + m.size) continue;
    MEMORY_BASIC_INFORMATION mbi;
    if (!VirtualQuery((LPCVOID)(pc - 8), &mbi, sizeof mbi) || mbi.State != MEM_COMMIT || !(mbi.Protect & (PAGE_EXECUTE | PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY))) return false;
    if ((uintptr_t)mbi.BaseAddress + mbi.RegionSize < pc) return false;
    const unsigned char* p = (const unsigned char*)pc;
    if (p[-5] == 0xE8) return true;                                           // call rel32
    for (int k : { 2, 3, 4, 6, 7 }) if (p[-k] == 0xFF && ((p[-k + 1] >> 3) & 7) == 2) return true;   // call r/m (FF /2), with or without a prefix byte before it
    return false;
  }
  return false;
}

// The main thread's stack, as names. Suspended only for the context and the copy.
std::string stackOf() {
  State& s = S();
  if (!s.mainThread || !s.stackCopy) return std::string();
#if !defined(__x86_64__) && !defined(_M_X64)
  return std::string();                              // the scan below reads x64 return addresses
#else
  CONTEXT ctx; memset(&ctx, 0, sizeof ctx); ctx.ContextFlags = CONTEXT_CONTROL | CONTEXT_INTEGER;
  size_t copied = 0; uintptr_t rip = 0;
  if (SuspendThread(s.mainThread) == (DWORD)-1) return std::string();
  if (GetThreadContext(s.mainThread, &ctx)) {
    rip = (uintptr_t)ctx.Rip;
    MEMORY_BASIC_INFORMATION mbi;
    const uintptr_t sp = (uintptr_t)ctx.Rsp & ~(uintptr_t)7;
    if (sp && VirtualQuery((LPCVOID)sp, &mbi, sizeof mbi) && mbi.State == MEM_COMMIT && !(mbi.Protect & (PAGE_GUARD | PAGE_NOACCESS))) {
      const uintptr_t end = (uintptr_t)mbi.BaseAddress + mbi.RegionSize;
      copied = std::min<size_t>(kStackCopy, end - sp);
      memcpy(s.stackCopy, (const void*)sp, copied);
    }
  }
  ResumeThread(s.mainThread);
  // from here on the main thread runs again: everything below may take any lock it likes
  std::vector<Mod> mods = modules();
  std::string out; int n = 0; uintptr_t last = 0;
  auto add = [&](uintptr_t pc) { if (pc == last) return; const std::string nm = nameOf(mods, pc); if (nm.empty()) return; if (!out.empty()) out += " < "; out += nm; last = pc; n++; };
  if (rip) add(rip);
  for (size_t i = 0; i + 8 <= copied && n < kFrames; i += 8) {
    uintptr_t v; memcpy(&v, s.stackCopy + i, 8);
    if (v > 0x10000 && afterCall(mods, v)) add(v);
  }
  return out;
#endif
}

std::string doing() {
  State& s = S();
  std::string out;
  const int d = std::min(std::max(s.depth.load(), 0), kDepth);
  for (int i = 0; i < d; i++) { char buf[kMark + 1]; memcpy(buf, s.marks[i], kMark + 1); buf[kMark] = 0; if (!buf[0]) continue; if (!out.empty()) out += " > "; out += buf; }
  return out;
}

std::string describe(unsigned long long waited) {
  State& s = S();
  const unsigned m = s.msg.load();
  char head[240];
  const unsigned long long handled = s.handled.load() - s.handledAtPing.load();
  const char* mn = msgName(m);
  snprintf(head, sizeof head, "%.1f s (%llu message%s handled since the ping); in message 0x%04x%s%s wParam %llu", waited / 1000.0, handled, handled == 1 ? "" : "s", m, *mn ? " " : "", mn, s.msgW.load());
  std::string out = head;
  const std::string d = doing();
  out += "; doing: " + (d.empty() ? std::string("(no mark)") : d);
  const std::string st = stackOf();
  out += "; stack: " + (st.empty() ? std::string("(not read)") : st);
  return out;
}

DWORD WINAPI run(LPVOID) {
  State& s = S();
  bool reported = false; int shots = 0; unsigned long long nextShot = 0, lastReportAt = 0, stalledSince = 0; unsigned skipped = 0;
  std::vector<unsigned long long> recent;          // when the stalls of the last hour were reported
  for (;;) {
    if (WaitForSingleObject(s.wake, 100) == WAIT_OBJECT_0 || s.quit.load()) break;
    const unsigned long long now = GetTickCount64();
    const unsigned ping = s.pingSeq.load(), pong = s.pongSeq.load();
    if (ping == pong) {
      if (reported) { char b[80]; snprintf(b, sizeof b, "the main thread answers again: the stall lasted %.1f s", (now - stalledSince) / 1000.0); logLine(b); reported = false; }
      if (now - s.pingAt.load() >= 250) {
        s.pingAt.store(now); s.handledAtPing.store(s.handled.load()); s.pingSeq.store(ping + 1);
        if (!PostMessageW(s.hub, WM_STALLPING, ping + 1, 0)) s.pongSeq.store(ping + 1);      // no hub any more (the process is leaving): nothing to watch
      }
      continue;
    }
    const unsigned long long waited = now - s.pingAt.load();
    if (!reported) {
      if (waited < s.thresholdMs) continue;
      s.seen.fetch_add(1);
      // rate limit: one report in 20 s, 30 in an hour; the rest are counted and said with the next report
      while (!recent.empty() && now - recent.front() > 3600000) recent.erase(recent.begin());
      if ((lastReportAt && now - lastReportAt < 20000) || recent.size() >= 30) { skipped++; reported = false; while (s.pingSeq.load() != s.pongSeq.load() && !s.quit.load()) { if (WaitForSingleObject(s.wake, 100) == WAIT_OBJECT_0) return 0; } continue; }
      lastReportAt = now; recent.push_back(now);
      logLine(std::string("the main thread has not answered for ") + describe(waited) + (skipped ? " (" + std::to_string(skipped) + " earlier stall(s) not logged: too close together)" : std::string()));
      skipped = 0; reported = true; shots = 1; nextShot = 3000; stalledSince = s.pingAt.load();
    } else if (shots < 3 && waited >= nextShot) {
      logLine(std::string("still not answering after ") + describe(waited));
      shots++; nextShot = shots == 2 ? 5000 : ~0ull;
    }
  }
  return 0;
}

}  // namespace

void mainThreadIs(DWORD tid) { S().mainTid = tid; }
bool onMainThread() { const DWORD m = S().mainTid; return !m || GetCurrentThreadId() == m; }
void message(UINT msg, WPARAM w) { State& s = S(); s.msg.store(msg, std::memory_order_relaxed); s.msgW.store((unsigned long long)w, std::memory_order_relaxed); s.handled.fetch_add(1, std::memory_order_relaxed); }
void pong(WPARAM seq) { S().pongSeq.store((unsigned)seq); }

Scope::Scope(const char* what, const char* detail) {
  State& s = S();
  if (!s.mainTid || GetCurrentThreadId() != s.mainTid) return;
  const int d = s.depth.load(std::memory_order_relaxed);
  if (d < 0 || d >= kDepth) { s.depth.store(d + 1, std::memory_order_relaxed); on_ = true; return; }   // deeper than the slots: counted, not shown
  setMark(s.marks[d], what, detail);
  s.depth.store(d + 1, std::memory_order_release);
  on_ = true;
}
Scope::Scope(const char* what, const std::string& detail) : Scope(what, detail.c_str()) {}
Scope::~Scope() { if (on_) { State& s = S(); s.depth.store(s.depth.load(std::memory_order_relaxed) - 1, std::memory_order_release); } }

void start(HWND hub, const std::wstring& logFile, unsigned thresholdMs) {
  State& s = S();
  if (s.thread || !hub) return;
  if (!s.mainTid) s.mainTid = GetCurrentThreadId();
  s.hub = hub; s.logFile = logFile; s.thresholdMs = thresholdMs < 100 ? 100 : thresholdMs;
  s.mainThread = OpenThread(THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION, FALSE, s.mainTid);
  s.stackCopy = (unsigned char*)VirtualAlloc(nullptr, kStackCopy, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
  s.wake = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  s.quit.store(false);
  s.pingAt.store(GetTickCount64());
  s.thread = CreateThread(nullptr, 0, run, nullptr, 0, nullptr);
}
void stop() {
  State& s = S();
  if (!s.thread) return;
  s.quit.store(true); SetEvent(s.wake);
  WaitForSingleObject(s.thread, 2000);
  CloseHandle(s.thread); s.thread = nullptr;
  if (s.wake) { CloseHandle(s.wake); s.wake = nullptr; }
  if (s.mainThread) { CloseHandle(s.mainThread); s.mainThread = nullptr; }
}
unsigned stallsSeen() { return S().seen.load(); }

}  // namespace stall
