// core/deck/seams.hpp — everything the deck (core/deck/deck.hpp) and its server (core/deck/server.hpp) need from
// an operating system, as small abstract interfaces. The core is pure C++17: it never opens a file, starts a
// process, reads a clock, sleeps or makes a thread. A shell implements these once (windows/host/ for Windows;
// the Swift shell supplies its own) and PUMPS the core: frames in, pty bytes in, tick(); frames out through a sink.
//
//   Clock        Date.now()
//   Files        read / write / atomic replace / list / stat — state, transcripts, session records, served assets
//   PtyHost/Pty  a process in a pseudo-terminal (node-pty): spawn, write, resize, kill; output and the exit come
//                back through Deck::onPtyData / onPtyExit, called by the shell ON THE DECK'S THREAD
//   ProcessList  is a pid running; pid -> parent pid (the shell-host scan); a pid's console host
//   Random       crypto.randomUUID / randomBytes
//   Env          the parent environment, home, the platform's name
//   Notifier     a toast, a taskbar flash
//   Http         one GET (the usage endpoint). Written against fakes only; no shell implements it yet
//   Runner       one hidden process, its output captured (Gemini's `agy usage --json`, core/deck/agy.hpp). Optional
//   Worker       a job on another thread, its answer back on the deck's thread (a long transcript read). Optional
//   Credentials  an account's OAuth token for the usage poll. Fakes only; NO shell implements it (the owner's word)
//   Listener     a listening TCP socket and its connections (the server's bytes in and out)
// Every callback into the core happens on the one thread that owns it. Paths are UTF-8.
#pragma once
#include "../third_party/nlohmann/json.hpp"
#include <atomic>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <string>
#include <utility>
#include <vector>

namespace deck { namespace core {

using json = nlohmann::json;
using EnvList = std::vector<std::pair<std::string, std::string>>;   // NAME, value — in order, names exact-case

class Clock {
 public:
  virtual ~Clock() {}
  virtual double nowMs() = 0;                       // ms since the epoch
  // minutes west of UTC subtracted: local time = utc + offset (ms). Only the special-prompt windows read it.
  virtual double localOffsetMs(double /*utcMs*/) { return 0; }
};

// birthMs: when the file was made (fs.Stats birthtimeMs), 0 where the shell cannot tell (then mtimeMs stands in)
struct FileStat { bool exists = false, isDir = false; uint64_t size = 0; double mtimeMs = 0; double birthMs = 0; };
class Files {
 public:
  virtual ~Files() {}
  virtual bool read(const std::string& path, std::string& out) = 0;                    // the whole file
  virtual bool readFrom(const std::string& path, uint64_t offset, std::string& out, uint64_t* sizeNow) = 0;   // [offset, end)
  // [offset, offset + length): a shell overrides this to read only that much
  virtual bool readRange(const std::string& path, uint64_t offset, uint64_t length, std::string& out) {
    if (!readFrom(path, offset, out, nullptr)) return false;
    if (out.size() > length) out.resize((size_t)length);
    return true;
  }
  // [offset, end) handed to `sink` a piece at a time (at most `piece` bytes each), until the file ends or sink returns
  // false: a long read that never holds more than one piece (a transcript's history, on the Worker). A shell overrides
  // it to open the file once. False when the file cannot be read at all.
  virtual bool readPieces(const std::string& path, uint64_t offset, uint64_t piece, const std::function<bool(const char*, size_t)>& sink) {
    for (;;) {
      std::string b;
      if (!readRange(path, offset, piece, b)) return false;
      if (b.empty()) return true;
      offset += b.size();
      if (!sink(b.data(), b.size()) || b.size() < piece) return true;
    }
  }
  virtual FileStat stat(const std::string& path) = 0;
  virtual std::vector<std::string> list(const std::string& dir) = 0;                  // names, sorted; empty when it cannot be read
  virtual bool makeDirs(const std::string& path) = 0;
  virtual bool remove(const std::string& path) = 0;
  // an EMPTY folder, removed; false when it is not empty, is no folder or cannot be removed. Never a tree.
  virtual bool removeDir(const std::string& /*path*/) { return false; }
  virtual bool copy(const std::string& from, const std::string& to) = 0;
  // through a temp file: flushed, then renamed over `path` (lib/statefile.js writeAtomic)
  virtual bool writeAtomic(const std::string& path, const std::string& text) = 0;
  virtual bool write(const std::string& path, const std::string& bytes) = 0;          // fs.writeFileSync
  // fs.appendFileSync, for a small record the deck alone writes (the board's: deck_board.cpp). The default reads the
  // file and writes it back longer, which is right everywhere and fine for a file kept under a few MB; a shell may
  // override it with a real append.
  // fs.appendFileSync: bytes added at the end of a file OTHER programs may have open to read (the board's record). This
  // default reads the file and writes all of it back - right for a test's files in memory, and wrong on a disk: on
  // Windows write() opens the file for itself alone, so a session that had board-log.jsonl open lost the deck its rows
  // for half an hour (2026-12-28 06:57 to 07:27). A shell overrides it with the system's own append.
  virtual bool append(const std::string& path, const std::string& bytes) { std::string was; read(path, was); return write(path, was + bytes); }
  // fs.truncateSync(path, 0) on a file ANOTHER process may hold open for append (a Gemini tile's stderr file, 2026-12-11):
  // the writer goes on from the new end. The default is write(path, ""); a shell whose write() opens the file for
  // itself alone (Windows) overrides it.
  virtual bool truncate(const std::string& path) { return write(path, std::string()); }
  // fs.renameSync: `from` becomes `to`, replacing a file already there; false when `from` is gone (the desk-open
  // inbox's "whoever renames first owns it"). The default is NOT atomic: a shell overrides it with a real rename.
  virtual bool rename(const std::string& from, const std::string& to) { if (!isFile(from) || !copy(from, to)) return false; return remove(from); }
  // ---- LINKS (core/deck/skills.hpp: a skill or a skills folder may be one, and is then not the deck's to write over).
  // A shell that has links answers these; the defaults are a file system without any.
  // fs.lstat(path).isSymbolicLink(): a symbolic link - on Windows a junction too - AT this path, wherever it points to
  virtual bool isLink(const std::string& /*path*/) { return false; }
  // fs.realpath: the path with every link in it resolved; "" when there is nothing there
  virtual std::string realPath(const std::string& path) { return stat(path).exists ? path : std::string(); }
  // chmod 755, for a script a person runs by its name; nothing to do on Windows
  virtual bool makeExecutable(const std::string& /*path*/) { return true; }
  bool isFile(const std::string& p) { const FileStat s = stat(p); return s.exists && !s.isDir; }
  bool isDir(const std::string& p) { const FileStat s = stat(p); return s.exists && s.isDir; }
};

struct PtySpawn {
  std::string file;                                 // looked up on the Path when it is a bare name
  std::vector<std::string> args;
  EnvList env;                                      // the child's WHOLE environment
  std::string cwd;
  int cols = 120, rows = 30;                        // main.js spawns every tile at 120 x 30
  // Windows only (other hosts ignore it): what is written to this child goes through input::unicodeAsKeyEvents
  // (core/input/keys.hpp): each character outside ASCII as a key event of its own. For a program that takes its
  // characters from key-DOWN events alone and so loses what the console layer hands over as an Alt+numpad chord: agy.
  bool unicodeKeys = false;
  // The child's STANDARD ERROR goes to this file (opened for append, made when missing), not to the terminal; stdin and
  // stdout stay on it. "" = the terminal, as ever. For a program whose libraries log to stderr under a full-screen UI
  // drawn on stdout: agy (2026-12-11: a refused remote-control link printed over a Gemini tile every few seconds).
  // A host that cannot open the file starts the child without it.
  std::string stderrFile;
};
class Pty {
 public:
  virtual ~Pty() {}
  virtual uint32_t pid() const = 0;
  virtual int cols() const = 0;                     // the size last given to it
  virtual int rows() const = 0;
  virtual bool write(const std::string& bytes) = 0; // false once it is gone
  virtual bool resize(int cols, int rows) = 0;
  virtual void kill() = 0;                          // p.kill() + platform.killTree(pid): returns at once, the exit follows
  virtual bool exited() const = 0;
  virtual std::vector<uint32_t> processTree() const { return {}; }   // diagnostics: the pids still alive under it
};
class PtyHost {
 public:
  virtual ~PtyHost() {}
  // Start a process. `token` names it in Deck::onPtyData(token, …) / onPtyExit(token, code); the exit is
  // delivered after its last byte. Null on failure, with `error` set (node-pty's wording where it has one).
  virtual std::unique_ptr<Pty> spawn(const PtySpawn& spec, uint64_t token, std::string* error) = 0;
};

struct ProcInfo { uint32_t pid = 0, ppid = 0; std::string name, path; };   // a process: its file's name and full path ("" = not told)
class ProcessList {
 public:
  virtual ~ProcessList() {}
  virtual bool alive(double pid) = 0;               // lib/sessions.js pidAlive
  // platform.processParents: pid -> parent pid for every process; false when the snapshot failed
  virtual bool parents(std::map<uint32_t, uint32_t>& /*out*/) { return false; }
  // platform.consoleHosts: pid -> its console host's pid, for the pids asked; false when it cannot be asked
  virtual bool consoleHosts(const std::vector<uint32_t>& /*pids*/, std::map<uint32_t, int64_t>& /*out*/) { return false; }
  // platform.killTree(pid) for a process the deck did not start (adoptSession)
  virtual void killTree(uint32_t /*pid*/) {}
  // the commit charge: used / limit bytes (memory guard); false when it cannot be read
  virtual bool commit(double& /*used*/, double& /*limit*/) { return false; }
  // every process with its parent, name and file (one deck at a time: the other deck's main process, the marker's pid
  // checked against its exe); false when the snapshot failed
  virtual bool snapshot(std::vector<ProcInfo>& /*out*/) { return false; }
  // the same list for agentlists.hpp (names and parents are enough). Its own call, so that a shell whose one-deck guard goes
  // without a snapshot (the Mac's) can answer this one
  virtual bool programs(std::vector<ProcInfo>& out) { return snapshot(out); }
  // the processes that have ANY of these files open, without opening one of them (agentlists.hpp: a session's lock file);
  // false when the system cannot say. Called on the Worker, as alive() and snapshot() may be
  virtual bool holders(const std::vector<std::string>& /*files*/, std::vector<uint32_t>& /*pids*/) { return false; }
};

class Random {
 public:
  virtual ~Random() {}
  virtual std::string uuid() = 0;                   // crypto.randomUUID()
  virtual std::string hex(int bytes) = 0;           // crypto.randomBytes(n).toString('hex')
};

class Env {
 public:
  virtual ~Env() {}
  virtual EnvList environment() = 0;                // { ...process.env }
  virtual std::string get(const std::string& name) = 0;   // "" when unset
  virtual std::string os() = 0;                     // process.platform: "win32" | "darwin" | "linux"
  virtual std::string home() = 0;                   // os.homedir()
  virtual uint32_t pid() { return 0; }              // process.pid (running.json)
  // path.resolve(cwd) as node-pty applies it to a spawn's folder
  virtual std::string resolvePath(const std::string& p) { return p; }
};

// The deck's own log: what the Electron deck writes with console.log ([follow], [pause], [restore-refresh], ...), one
// finished, timestamped line per event. The shell appends it to <state dir>/deck.log (windows/host/winseams: 1 MB,
// then deck.log.1). Optional: none = no log. Called on the deck's thread.
class Log {
 public:
  virtual ~Log() {}
  virtual void line(const std::string& text) = 0;
};

struct Toast { std::string title, body; bool silent = false; std::string kind; std::string tileId; std::string sessionId; };
class Notifier {
 public:
  virtual ~Notifier() {}
  virtual void toast(const Toast&) {}
  virtual void flash(int /*windowIndex*/) {}        // win.flashFrame(true) / dock.bounce
};

struct HttpResponse { int status = 0; std::map<std::string, std::string> headers; std::string body; std::string error; };
class Http {
 public:
  virtual ~Http() {}
  // One GET; `done` is called later, on the deck's thread (from the shell's pump).
  virtual void get(const std::string& url, const std::map<std::string, std::string>& headers, std::function<void(const HttpResponse&)> done) = 0;
};
class Credentials {
 public:
  virtual ~Credentials() {}
  // platform.readOAuth(dir): the parsed { claudeAiOauth: {…} } of one config dir, or null
  virtual json readOAuth(const std::string& configDir) = 0;
  // platform.credentialsStamp(dir): changes when the token does; "" when there is none
  virtual std::string stamp(const std::string& configDir) = 0;
};

// One hidden process (child_process.execFile with windowsHide): the program, its arguments, its WHOLE environment, its
// folder; stdout captured up to maxOut bytes, ended after timeoutMs. `done` is called later, on the deck's thread (from
// the shell's pump), exactly once: ok = it ran and exited 0. Never a console window.
struct RunSpec { std::string file; std::vector<std::string> args; EnvList env; std::string cwd; double timeoutMs = 30000; size_t maxOut = 1 << 20; };
struct RunResult { bool ok = false; int code = -1; std::string out; std::string error; };
class Runner {
 public:
  virtual ~Runner() {}
  virtual void run(const RunSpec& spec, std::function<void(const RunResult&)> done) = 0;
};

// Work that would hold the deck's thread for seconds (reading and parsing a long transcript: core/deck/deck.cpp
// pollTail; listing every past session: deck_more.cpp). `job` runs on another thread of the shell's and touches NOTHING
// of the deck's: only what it was handed (a Files call and ProcessList::alive from there must be safe beside the deck's
// own: the shell's promise). `stop` turns true when the shell
// is going down: the job then gives up. `done` is called later on the deck's thread (from the shell's pump), once,
// unless the shell went first. Optional: with none the deck does the work in place, as it always did.
class Worker {
 public:
  virtual ~Worker() {}
  virtual void run(std::function<void(const std::atomic<bool>& stop)> job, std::function<void()> done) = 0;
  // A SHORT job that must never wait behind the long ones (a transcript of hundreds of MB is a `run`): the deck's
  // look at the sessions' status files, several times a second. False = this worker has no place for such a job and
  // took nothing: the caller does the work in place, as it did before there was a worker.
  virtual bool runQuick(std::function<void(const std::atomic<bool>& stop)> job, std::function<void()> done) { (void)job; (void)done; return false; }
};

// The server's socket side. Connections are numbered by the listener; bytes arrive through
// Server::onAccept / onBytes / onClosed, called by the shell on the deck's thread.
class Listener {
 public:
  virtual ~Listener() {}
  // Bind `host` (an IPv4 address: "127.0.0.1", a Tailscale address, "0.0.0.0") and accept. False with `error`
  // set when it cannot (the port is taken, the address is not this machine's).
  virtual bool listen(const std::string& host, int port, std::string* error) = 0;
  virtual void stop() = 0;                          // every connection closed, the port free
  virtual void send(uint64_t conn, const std::string& bytes) = 0;
  virtual size_t buffered(uint64_t conn) = 0;       // bytes accepted by send() and not yet on the wire (ws.bufferedAmount)
  virtual void close(uint64_t conn, bool afterFlush) = 0;   // afterFlush: what was sent goes out first
};
// What the server asks of the network around it (lib/phone.js tailscaleAddress / tailscaleServeUrl).
class Net {
 public:
  virtual ~Net() {}
  // os.networkInterfaces(): every IPv4 address that is not internal (loopback)
  virtual std::vector<std::string> ipv4Addresses() = 0;
  // the output of `tailscale serve status --json` (run hidden), "" when it cannot be had
  virtual std::string tailscaleServeStatus() = 0;
};

}}  // namespace deck::core
