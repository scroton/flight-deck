"""What did this session make on this PC, and what of it can go? (skill end-session, section 4; Windows, Python 3.12 or newer)

  python clean_up.py find [--session ID]     lists what the session's own commands made and what is still there -> items.json
  python clean_up.py check  <items.json>     GO / STAYS / ASK for every item, each with its reason. Removes nothing
  python clean_up.py remove <items.json>     looks again at each item and removes the GO ones
  python clean_up.py page   <items.json>     the ASK ones: a page in the Flight Deck's asks tile, where the person presses Run;
                                             outside the deck its text, with one line for the person to copy
  python clean_up.py run <page.json> --sha X what that press runs: shows each command, looks once more, runs exactly these

The session fills in items.json: "need": "yes" or "no", and "why" in its own words. Kinds and their fields:
  worktree path | folder path | file path | scratch path (the session's own scratch folder, emptied) | branch repo, name | server path (a Postgres data folder) | database port, name [, user]
  program pid, started | command command, what, size (only for the page: nothing here can check it)
Any item may carry "blocked": "<the rule that stops the session>": it is checked like the others, never removed here, and goes on
the page. "moved_to": "<path>" on a folder or file the person was told about: the same files must be there.

GO needs every one of these; when something cannot be read, the item stays:
  made by this session  it was born while one of the session's own commands ran, and that command names its very path
  nobody else uses it   no running program names it, stands in it or holds a file of it; no other session that is open, or worked in
                        the last 24 hours, names it; no link, scheduled task, setting or tool on this PC leads into it
  nothing is lost       git: nothing changed or new, no ignored file that git would delete in silence, every commit on GitHub (asked
                        now, not from memory); a folder: no file somebody else wrote, none the person was pointed to
Links are taken off first, as links. Nothing is ever forced. Log: ~/.local/state/end-session/<session>/log.txt
"""
import argparse, bisect, ctypes, datetime, filecmp, glob, hashlib, json, mmap, os, re, shutil, stat, subprocess, sys, time, unicodedata
from concurrent.futures import ThreadPoolExecutor

HOME = os.path.expanduser("~")
STATE = os.path.join(HOME, ".local", "state", "end-session")
GITHUB = os.path.join(HOME, "Documents", "GitHub")
SOURCES = os.path.join(HOME, ".claude-skill-sources")
TEMP = os.environ.get("TEMP", os.path.join(HOME, "AppData", "Local", "Temp"))
PAGES = os.path.expanduser(os.environ.get("LAUNCH_PAGE_STATE_DIR") or os.path.join(HOME, ".local", "state", "launch-pages"))   # the deck reads its pages here
FLAT_HOME, FLAT_TEMP = (re.sub(r"[\\/]+", "/", x).lower() for x in (HOME, TEMP))
REGROWS = re.compile(r"^(node_modules|\.next|next-env\.d\.ts|.*\.tsbuildinfo|\.turbo|__pycache__|\.pytest_cache|\.eslintcache|coverage|test-results|playwright-report)$")
MOVES = re.compile(r"(?<![\w-])(mv|move|move-[\w-]+(\.ps1)?|/move?|/mir)(?![\w-])")
TIERS = ("main", "master", "dev", "beta", "stable")
ORDER = ("program", "server", "database", "file", "worktree", "folder", "scratch", "branch", "command")
NOWIN = 0x08000000
SLACK = 3                                   # seconds between a command's own clock and the disk's
POWERSHELL = os.path.join(os.environ.get("SystemRoot", r"C:\Windows"), "System32", "WindowsPowerShell", "v1.0", "powershell.exe")
os.environ["NoDefaultCurrentDirectoryInExePath"] = "1"       # git, psql, cmd: never one that lies in the folder this starts in
LOCAL_REMOTE_OK = os.environ.get("CLEAN_UP_TEST") == "1"     # the tests' GitHub is a folder


class Stays(Exception):
    """The reason an item is left alone."""


# ---------------------------------------------------------------------------------------------------- small things
def run(args, timeout=300, **kw):
    return subprocess.run(args, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=timeout, creationflags=NOWIN, **kw)


def powershell(script, timeout=120):
    r = run([POWERSHELL, "-NoProfile", "-NonInteractive", "-Command", "[Console]::OutputEncoding=[Text.Encoding]::UTF8; " + script], timeout)
    if r.returncode:
        raise Stays("Windows did not answer: " + (r.stderr.strip().splitlines() or ["no reason given"])[0][:120])
    return r.stdout


def long(p):
    p = os.path.abspath(p)
    return p if p.startswith("\\\\") else "\\\\?\\" + p


def flat(text):
    """Lower case, one kind of slash, /c/ as c:/ : the form in which paths are compared."""
    t = re.sub(r"[\\/]+", "/", text).lower()
    t = re.sub(r"(?<![\w.:/])/([a-z])/", r"\1:/", t)
    return re.sub(r"(?<![\w.:/])/tmp/", lambda m: FLAT_TEMP + "/", t).replace("~/", FLAT_HOME + "/").replace("$home/", FLAT_HOME + "/")


def word(name):
    """The name as a whole: _wt-a is not found in _wt-a-2 or in x_wt-a."""
    return re.compile(r"(?<![\w-])(?<!\w\.)" + re.escape(name.lower()) + r"(?![\w-]|\.\w)")


def inside(child, parent):
    c, p = flat(child).rstrip("/"), flat(parent).rstrip("/")
    return c == p or c.startswith(p + "/")


def is_link(p):
    return os.path.isjunction(p) or os.path.islink(p)


def target(link):
    return os.path.normpath(os.path.join(os.path.dirname(link), os.readlink(link).replace("\\\\?\\", "")))


def clock(t):
    return f"{datetime.datetime.fromtimestamp(t):%m-%d %H:%M}"


def size_text(n):
    return f"{n / 2**30:.1f} GB" if n >= 2**30 else f"{n / 2**20:.0f} MB" if n >= 2**20 else f"{n / 1024:.0f} KB" if n >= 1024 else f"{n} bytes"


def walk(p):
    """(links, files as (path, size, changed, born)) below p. A link is never entered. What cannot be read raises."""
    links, files, todo = [], [], [long(p)]
    while todo:
        for e in os.scandir(todo.pop()):
            if e.is_junction() or e.is_symlink():
                links.append(e.path)
            elif e.is_dir(follow_symlinks=False):
                todo.append(e.path)
            else:
                s = e.stat(follow_symlinks=False)
                files.append((e.path, s.st_size, s.st_mtime, s.st_birthtime))
    return [x.replace("\\\\?\\", "") for x in links], files


# ------------------------------------------------------------------------------------------------- the transcripts
def transcripts():
    """Every Claude transcript on this PC, each file once (some accounts' folders are links to another's)."""
    roots = {os.path.realpath(d) for d in glob.glob(os.path.join(HOME, ".claude*", "projects"))}
    for r in roots:
        for d, _, fs in os.walk(r):
            for f in fs:
                if f.endswith(".jsonl"):
                    yield os.path.join(d, f)


def gemini_records(sid):
    """What a Gemini session keeps of itself, one line for each answer, result and message."""
    return glob.glob(os.path.join(HOME, ".gemini*", "*", "brain", sid, ".system_generated", "logs", "transcript_full.jsonl"))


def when(stamp):
    return datetime.datetime.fromisoformat(stamp.replace("Z", "+00:00")).timestamp()


def texts(content, kinds):
    if isinstance(content, str):
        return content if "text" in kinds else ""
    return "\n".join(b.get("text") or "" for b in content or [] if isinstance(b, dict) and b.get("type") in kinds)


class Session:
    """What this session did: its commands, each with the time it ran, and what it wrote to the person."""

    def __init__(self, sid):
        self.id, self.commands, self.told = sid, [], []
        self.scratch = None
        known = re.fullmatch(r"[0-9a-f-]{36}", sid)
        self.files, self.gemini = [f for f in transcripts() if sid in f] if known else [], []
        if known and not self.files:
            self.gemini = gemini_records(sid)
        if not self.files and not self.gemini:
            sys.exit(f"no transcript of session {sid} on this PC: nothing can be shown to be its own, so nothing is removed")
        open_, now = {}, time.time()
        for f in self.gemini:
            self.read_gemini(f, now)
        for f in self.files:
            sub = os.path.basename(f) != sid + ".jsonl"
            for line in open(f, encoding="utf-8", errors="replace"):
                if not self.scratch and "Scratchpad directory: " in line:
                    m = re.search(r"Scratchpad directory: (.+?[\\/]scratchpad)\b", line)
                    self.scratch = os.path.normpath(m[1].replace("\\\\", "\\")) if m and sid in os.path.basename(f) else None
                if "task-notification" in line:                          # a background command ends here
                    for i in re.findall(r"toolu_\w+", line):
                        m = re.search(r'"timestamp":"([^"]+)"', line)
                        if i in open_ and open_[i].get("bg") and m:
                            open_[i]["end"] = min(open_[i]["end"], when(m[1]))
                try:
                    o = json.loads(line)
                    t, content = when(o["timestamp"]), o["message"]["content"]
                except (ValueError, KeyError, TypeError):
                    continue
                if o.get("type") == "assistant" and not sub:
                    self.told.append((t, flat(texts(content, ("text",)))))
                for b in content if isinstance(content, list) else []:
                    if b.get("type") == "tool_use":
                        i = b.get("input") or {}
                        raw = "\n".join(str(v) for v in i.values())
                        open_[b["id"]] = c = {"start": t, "end": now, "text": flat(raw + "\n" + (o.get("cwd") or "")), "raw": raw,
                                              "bg": bool(i.get("run_in_background")), "out": "", "tool": b.get("name")}
                        self.commands.append(c)
                    elif b.get("type") == "tool_result" and b.get("tool_use_id") in open_:
                        c = open_[b["tool_use_id"]]
                        out = b.get("content")
                        out = out if isinstance(out, str) else texts(out, ("text",))
                        c["out"] = flat(out[:200000])
                        if re.match(r"Command (was moved to|running in) (the )?background", out):
                            c["bg"] = True
                        if not c["bg"]:
                            c["end"] = t
        self.commands.sort(key=lambda c: c["start"])
        spans = []
        for c in self.commands:                                         # merged, for a quick "was I at work then?"
            a, b = c["start"] - SLACK, c["end"] + SLACK
            if spans and a <= spans[-1][1]:
                spans[-1][1] = max(b, spans[-1][1])
            else:
                spans.append([a, b])
        self.spans = spans

    def read_gemini(self, f, now):
        """A Gemini session's record. The results of an answer's calls follow it, in their order; where the two do not match, its calls
        prove nothing. The start folder is not in it, so only a path a command names in full counts."""
        kinds, calls, results, tasks = {"run_command": "PowerShell", "write_file": "Write", "edit_file": "Edit"}, [], [], {}

        def settle(last=False):
            fits = len(results) == len(calls) or last and len(results) < len(calls)
            for c, r in zip(calls, results if fits else []):
                a, b = (re.search(rf"^{w} At: (\S+)", r[:200], re.M) for w in ("Created", "Completed"))
                task = re.search(r"^Tool is running as a background task with task id: (\S+)", r, re.M)
                c["start"], c["out"] = when(a[1]) if a else c["start"], flat(r[:200000])
                if task:
                    c["bg"], tasks[task[1]] = True, c
                else:
                    c["end"] = when(b[1]) if b else c["start"]
            if not fits:
                for c in calls:
                    c["end"], c["tool"] = c["start"], "not known"
            self.commands.extend(calls)
            calls.clear()
            results.clear()

        for line in open(f, encoding="utf-8", errors="replace"):
            try:
                o = json.loads(line)
                t, kind, said = when(o["created_at"]), o["type"], str(o.get("content") or "")
            except (ValueError, KeyError, TypeError):
                continue
            if kind == "GENERIC":
                results.append(said)
                continue
            settle()
            if kind == "PLANNER_RESPONSE":
                self.told.append((t, flat(said)))
                for c in o.get("tool_calls") or []:
                    raw = "\n".join(str(v) for v in (c.get("args") or {}).values())
                    calls.append({"start": t, "end": now, "text": flat(raw), "raw": raw, "bg": False, "out": "", "tool": kinds.get(c.get("name"), c.get("name"))})
            elif kind == "SYSTEM_MESSAGE" and o.get("source") == "SYSTEM":      # a background command ends here
                for stamp, i in re.findall(r'timestamp=(\S+) sender=\S+ priority=\S+ content=Task id "([^"]+)" finished', said):
                    if i in tasks:
                        tasks[i]["end"] = min(tasks[i]["end"], when(stamp))
        settle(last=True)
        self.scratch = os.path.normpath(os.path.join(os.path.dirname(f), "..", "..", "scratch"))

    def asks(self):
        """A Gemini session has no id in its environment. It is the one that asks when its own record shows it running this tool now."""
        return any(c["start"] > time.time() - 1800 and "clean_up.py" in c["text"] and c["tool"] == "PowerShell" for c in self.commands) if self.gemini else False

    def at_work(self, t):
        i = bisect.bisect_right(self.spans, [t, float("inf")]) - 1
        return i >= 0 and self.spans[i][0] <= t <= self.spans[i][1]

    def then(self, born):
        """The commands that ran at that moment and could have made something (one that only waits for a file did not)."""
        for c in self.commands:
            if c["start"] - SLACK <= born <= c["end"] + SLACK and c["tool"] in ("Bash", "PowerShell", "Write", "Edit", "EnterWorktree"):
                if not re.search(r"\b(until|while)\b.*\bsleep\b", c["text"], re.S):
                    yield c

    def made(self, path, born):
        """The command that made it: it ran at the moment of birth and names this very path: in full, or a folder above it in full and
        the rest as it goes on from there. A bare name is not enough (12-31: "skills" was in the text, and it was another session's),
        but for a worktree that a `worktree add` names. None = not shown to be this session's."""
        parts = flat(path).rstrip("/").split("/")
        for c in self.then(born):
            add = "worktree add" in c["text"] or c["tool"] == "EnterWorktree"
            text = c["text"] + ("\n" + c["out"] if add or "mktemp" in c["text"] else "")
            if add and len(parts[-1]) >= 6 and word(parts[-1]).search(text) or word("/".join(parts)).search(text):
                return f"made {clock(born)} by this session's own command"
            for k in range(2, len(parts)):
                if word("/".join(parts[:k])).search(text) and re.search(r"(?<![\w-])" + re.escape("/".join(parts[k:])) + r"(?![\w-]|\.\w)", text):
                    return f"made {clock(born)} by this session's own command"
        return None

    def made_name(self, name, born, verb):
        """The same for what has a name and no path: a branch, a database."""
        for c in self.then(born):
            if word(name).search(c["text"]) and re.search(verb, c["text"]):
                return f"made {clock(born)} by this session's own command"
        return None

    def told_about(self, path):
        if not hasattr(self, "all_told"):
            self.all_told = "\n".join(x for _, x in self.told)
        name = os.path.basename(path).lower()
        if name not in self.all_told:                                    # quick: a scratch folder can hold thousands of files
            return None
        full, base = flat(path), word(name)
        for t, x in self.told:
            if full in x or (len(os.path.basename(path)) >= 8 and base.search(x)):
                return clock(t)
        return None


# ------------------------------------------------------------------------------------------------- this PC, read once
class PC:
    def __init__(self, session, claude_pid=0):
        self.s, self.claude_pid, self._p, self._l, self._t, self._o = session, claude_pid, None, {}, None, {}

    def programs(self, fresh=False):
        """pid -> parent, name, command line, start, folder it stands in. Command lines are compared, never printed."""
        if self._p is None or fresh:
            out = powershell("Get-CimInstance Win32_Process | Select-Object ProcessId,ParentProcessId,Name,CommandLine,"
                             "@{n='t';e={if($_.CreationDate){([DateTimeOffset]$_.CreationDate).ToUnixTimeMilliseconds()}}} | ConvertTo-Json -Compress")
            self._p = {x["ProcessId"]: {"parent": x["ParentProcessId"], "name": x["Name"] or "?", "line": flat(x["CommandLine"] or ""),
                                        "start": (x["t"] or 0) / 1000, "cwd": flat(cwd_of(x["ProcessId"]))} for x in json.loads(out)}
        return self._p

    def above(self, pid):
        """The pid and every program it was started by (a parent younger than its child is a reused number)."""
        p, out = self.programs(), []
        while pid in p and pid not in out:
            out.append(pid)
            up = p[pid]["parent"]
            if up in p and p[up]["start"] > p[pid]["start"] + 1:
                break
            pid = up
        return out

    def users(self, path, going=()):
        p, me, full, out = self.programs(), self.above(os.getpid()), flat(path), []
        w = re.compile(re.escape(full) + r"(?![\w.-])")
        for pid, x in p.items():
            if pid in going or not x["name"] or pid == 0:
                continue
            if x["cwd"] and inside(x["cwd"], path):
                out.append(f"{x['name']} ({pid}) stands in it")
            elif pid not in me and w.search(x["line"]):
                out.append(f"{x['name']} ({pid}) was started with it")
        return out

    def places(self):
        """Where links to somebody's folder are found on this PC."""
        out = set(glob.glob(os.path.join(HOME, ".claude*", "skills"))) | {os.path.join(HOME, ".claude"), HOME} | set(work_folders())
        for d in work_folders():
            for x in real_dirs(d):
                out |= {x} | set(real_dirs(x + r"\.worktrees"))
                if os.path.basename(x).lower() in ("wt", "work", "worktrees", "repos", "src"):
                    out |= set(real_dirs(x))
        for s in real_dirs(os.path.join(TEMP, "claude", "s")):
            out |= {s + r"\scratchpad"} | set(real_dirs(s + r"\scratchpad"))
        return out

    def links_into(self, path):
        """Links anywhere else that lead into path, every hop counted (a link to a link needs the one in the middle too)."""
        def one(d):
            found, look = [], [d]
            for q in real_dirs(d):
                n = os.path.basename(q)
                look += [q] if n in ("apps", "packages", "db") else []
                look += real_dirs(q) if n in ("apps", "packages") else []
            for q in look:
                try:
                    found += [e.path for e in os.scandir(q) if e.is_junction() or e.is_symlink()]
                except OSError:
                    pass
            return [(x, h) for x in found for h in hops(x)]

        def all_of(places):
            with ThreadPoolExecutor(8) as ex:
                return {y for x in ex.map(one, places) for y in x}
        near = os.path.dirname(path)
        if "all" not in self._l:
            self._l["all"] = all_of(self.places())
        if near not in self._l:                                          # and its neighbours, wherever it lies
            self._l[near] = all_of([near] + real_dirs(near)[:3000])
        return sorted({x for x, h in self._l["all"] | self._l[near] if inside(h, path) and not inside(x, path)})

    def named_by_windows(self, path):
        """Scheduled tasks, hooks, settings, start-up items and the small tools in ~/.local/bin that name the path."""
        if self._t is None:
            t = [("the scheduled task " + x["n"], flat(x["a"] or "")) for x in many(powershell(
                "Get-ScheduledTask | ForEach-Object { [pscustomobject]@{ n=$_.TaskName; a=(($_.Actions | ForEach-Object { \"$($_.Execute) $($_.Arguments) $($_.WorkingDirectory)\" }) -join ' ') } } | ConvertTo-Json -Compress"))]
            start = os.path.join(HOME, r"AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup")
            for f in glob.glob(os.path.join(HOME, ".claude*", "settings*.json")) + glob.glob(os.path.join(HOME, ".local", "bin", "*")) + glob.glob(start + r"\*") + [os.path.join(HOME, ".bashrc"), os.path.join(HOME, ".gitconfig")]:
                if os.path.isfile(f) and os.path.getsize(f) < 400000:
                    raw = open(f, "rb").read()
                    t.append((f, flat(raw.decode("utf-8", "replace") + "\n" + raw.decode("utf-16-le", "replace"))))
            self._t = t
        w = re.compile(re.escape(flat(path)) + r"(?![\w.-])")
        return [n for n, x in self._t if w.search(x)]

    def open_sessions(self):
        out = set()
        for f in glob.glob(os.path.join(HOME, ".claude*", "sessions", "*.json")):
            try:
                o = json.load(open(f, encoding="utf-8"))
                if o["pid"] in self.programs():
                    out.add(o["sessionId"])
            except (OSError, ValueError, KeyError):
                pass
        return out

    def other_sessions(self, key, since, path=""):
        """Another session (open now, or at work in the last 24 hours) that used or was given this name after it was made."""
        if not self._o:
            day, live = time.time() - 86400, self.open_sessions()
            me = os.environ.get("CLAUDE_CODE_SESSION_ID") or self.s.id  # cleaning up for a closed session: its own looks are no use
            self._o["claude"] = [f for f in transcripts() if self.s.id not in f and me not in f and (os.path.getmtime(f) > day or any(x in f for x in live))]
            self._o["other"] = [f for g in (r".gemini\antigravity-cli\conversations\*", r".codex*\sessions\**\*.jsonl", r".grok\sessions\**\*")
                                for f in glob.glob(os.path.join(HOME, g), recursive=True) if self.s.id not in f and os.path.isfile(f) and changed(f) > day]
        w, raw = word(key), key.encode()
        for f in self._o["other"]:
            if changed(f) >= since and any(works_with(a, b, path) for a, b in around(f, raw)):
                return f"a {'Gemini' if '.gemini' in f else 'Codex or Grok'} session of the last 24 hours worked with it"
        for f in self._o["claude"]:
            if changed(f) < since:
                continue
            for line in hits(f, raw, since):
                try:
                    o = json.loads(line)
                    t, m = when(o["timestamp"]), o["message"]["content"]
                except (ValueError, KeyError, TypeError):
                    continue
                said = texts(m, ("text",)) if o.get("type") == "user" else ""
                for b in m if isinstance(m, list) else []:
                    if b.get("type") == "tool_use":
                        said += "\n" + "\n".join(str(v) for v in (b.get("input") or {}).values())
                if t >= since and w.search(flat(said)):
                    return f"session {re.search(r'[0-9a-f]{8}(?=-)', f)[0] if re.search(r'[0-9a-f]{8}(?=-)', f) else os.path.basename(f)} named it {clock(t)}"
        return None


def changed(f):
    try:
        return os.path.getmtime(f)
    except FileNotFoundError:
        return 0


def many(text):
    x = json.loads(text or "[]")
    return x if isinstance(x, list) else [x]


def real_dirs(p):
    try:
        return [e.path for e in os.scandir(p) if e.is_dir(follow_symlinks=False) and not e.is_junction()]
    except OSError:
        return []


def other_drives():
    """The disks of this PC but the one the home folder is on. A cloud service's drive letter is no disk, whatever Windows calls it."""
    if LOCAL_REMOTE_OK:
        return []
    k = ctypes.WinDLL("kernel32")
    bits, here = k.GetLogicalDrives(), os.path.splitdrive(HOME)[0].upper()
    all_ = [chr(65 + i) + ":" for i in range(26) if bits >> i & 1]

    def disk(d):
        buf = ctypes.create_unicode_buffer(300)
        return k.GetDriveTypeW(d + "\\") == 3 and k.QueryDosDeviceW(d, buf, 300) and buf.value.startswith("\\Device\\HarddiskVolume")
    return [d + "\\" for d in all_ if d != here and disk(d)]


def work_folders(got=[]):
    """Where people keep repositories and work: the folders in the home folder, and those at the top of every other drive."""
    if not got:
        tops = [x for x in real_dirs(HOME) if os.path.basename(x)[0] != "."] + [x for d in other_drives() for x in real_dirs(d)]
        skip = re.compile(r"^(appdata|onedrive.*|my drive|google ?drive.*|dropbox.*|icloud.*|windows|program files.*|programdata|perflogs|recovery|system volume information|.*keys|.*secrets?|\$.*)$", re.I)
        got += list(dict.fromkeys([GITHUB, SOURCES] + [x for x in tops if not skip.match(os.path.basename(x))]))
    return got


def hops(link):
    out = []
    while is_link(link) and len(out) < 10:
        link = target(link)
        out.append(link)
    return out + [os.path.realpath(link)]


def around(f, raw):
    """What stands before and after each place where a file holds raw (Gemini keeps its sessions in a database: no lines to read)."""
    try:
        h = open(f, "rb")
    except FileNotFoundError:
        return
    with h:
        if os.fstat(h.fileno()).st_size:
            with mmap.mmap(h.fileno(), 0, access=mmap.ACCESS_READ) as m:
                i = m.find(raw)
                while i >= 0:
                    yield m[max(0, i - 300):i].decode("utf-8", "replace"), m[i + len(raw):i + len(raw) + 60].decode("utf-8", "replace")
                    i = m.find(raw, i + 1)


def works_with(before, after, path):
    """A printed list of all worktrees or folders names a thing too. Use is its path, or a step into it; for a branch a git command on it."""
    if re.match(r"[\w-]", after) or re.match(r"[\w./-]*\s+[0-9a-f]{7,40}\b", after) or re.search(r"worktree \S*$", before):
        return False
    b = flat(before.replace("\\\\", "\\"))
    if path:
        up = flat(os.path.dirname(path))
        return b.endswith(up + "/") or bool(re.search(r"(\.\./|\b(cd|-c)\s+[\"']?)$", b))
    return bool(re.search(r"\b(checkout|switch|worktree|merge|rebase|push|-p|port|:)[^\n]{0,40}$", b))


def hits(path, raw, since):
    """The lines of a transcript that hold raw, from about `since` on (a transcript grows at its end, so the start is skipped)."""
    try:
        f = open(path, "rb")
    except FileNotFoundError:                                            # a database's side file, gone again
        return
    with f:
        if not os.fstat(f.fileno()).st_size:
            return
        with mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as m:
            lo, hi = 0, len(m)
            while since and hi - lo > 1 << 20:
                mid = (lo + hi) // 2
                i = m.find(b'"timestamp":"2', mid, hi)
                try:
                    early = i >= 0 and when(m[i + 13:i + 37].decode()) < since - 60
                except ValueError:
                    early = False
                if early:
                    lo = mid
                else:
                    hi = mid
            i = m.find(raw, lo)
            while i >= 0:
                a, b = m.rfind(b"\n", 0, i) + 1, m.find(b"\n", i)
                b = b if b >= 0 else len(m)
                yield m[a:b].decode("utf-8", "replace") if b - a < 1 << 26 else ""
                i = m.find(raw, b)


def cwd_of(pid):
    """The folder a program stands in, from its own memory ('' when Windows does not say)."""
    k, n = ctypes.WinDLL("kernel32"), ctypes.WinDLL("ntdll")
    k.OpenProcess.restype = ctypes.c_void_p
    h = k.OpenProcess(0x0410, False, pid)
    if not h:
        return ""
    try:
        def read(at, size):
            buf = ctypes.create_string_buffer(size)
            return buf.raw if k.ReadProcessMemory(ctypes.c_void_p(h), ctypes.c_void_p(at), buf, ctypes.c_size_t(size), None) else None
        info = (ctypes.c_void_p * 6)()
        if n.NtQueryInformationProcess(ctypes.c_void_p(h), 0, info, ctypes.sizeof(info), None) or not info[1]:
            return ""
        par = read(info[1] + 0x20, 8)
        us = read(int.from_bytes(par, "little") + 0x38, 16) if par else None
        raw = read(int.from_bytes(us[8:], "little"), int.from_bytes(us[:2], "little")) if us else None
        return raw.decode("utf-16-le", "replace") if raw else ""
    finally:
        k.CloseHandle(ctypes.c_void_p(h))


# ------------------------------------------------------------------------------------------------------------- git
def git(d, *a, input=None, timeout=600):
    return run(["git", "-C", d, *a], timeout, input=input, env=dict(os.environ, GIT_OPTIONAL_LOCKS="0"))


def must(d, *a, **kw):
    r = git(d, *a, **kw)
    if r.returncode:
        raise Stays(f"git {a[0]} failed: {(r.stderr.strip().splitlines() or ['no reason given'])[-1][:120]}")
    return r.stdout


def not_on_github(repo, *tips):
    """Commits of the tips that no branch or tag on GitHub holds, by what GitHub says now."""
    url = git(repo, "remote", "get-url", "origin").stdout.strip()
    if not url:
        raise Stays("the repository is only on this PC (no GitHub behind it)")
    if "github.com" not in url.lower() and not LOCAL_REMOTE_OK:
        raise Stays("its origin is not GitHub")
    there = sorted({x.split()[0] for x in must(repo, "ls-remote", "--heads", "--tags", "origin").splitlines() if x.strip()})

    def left():
        known = must(repo, "cat-file", "--batch-check=%(objectname) %(objecttype)", input="\n".join(there) + "\n")
        known = [x.split()[0] for x in known.splitlines() if x.split()[1] in ("commit", "tag")]
        return must(repo, "rev-list", "--stdin", input="\n".join(list(tips) + ["--not"] + known) + "\n").split()
    missing = left()
    if missing and must(repo, "fetch", "-q", "--no-tags", "origin") is not None:
        missing = left()
    return missing


def worktrees(repo):
    out = []
    for block in must(repo, "worktree", "list", "--porcelain").split("\n\n"):
        f = dict((x.split(" ", 1) + [""])[:2] for x in block.splitlines() if x)
        if "worktree" in f:
            out.append({**f, "path": os.path.normpath(f["worktree"])})
    return out


def check_git(pc, path, repo, git_dir):
    """Raises when removing this worktree could lose something. True = an empty shell that git only removes by force."""
    for f in ("rebase-merge", "rebase-apply", "MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "BISECT_LOG"):
        if os.path.exists(os.path.join(git_dir, f)):
            raise Stays(f"a git operation is half done in it ({f})")
    rows = must(path, "status", "--porcelain", "--ignored", "--untracked-files=normal").splitlines()
    gone = [x for x in rows if x[:2] in (" D", "D ")]
    shell = bool(gone) and len(gone) == len(rows) and os.listdir(path) == [".git"]
    main = worktrees(repo)[0]["path"]
    for x in [] if shell else rows:
        name = x[3:].strip('"').rstrip("/")
        if x[:2] == "!!" and REGROWS.match(name.split("/")[-1]) or x[:2] == "??" and is_link(os.path.join(path, name)):
            continue
        mine, same = os.path.join(path, name), os.path.join(main, name)
        if x[:2] == "!!" and os.path.isfile(mine) and os.path.isfile(same) and filecmp.cmp(mine, same, shallow=False):
            continue
        what = {"!!": "a file git ignores and would delete in silence", "??": "a new file that is not committed"}.get(x[:2], "a change that is not committed")
        raise Stays(f"{what}: {name}" + (f" (and {len(rows) - 1} more)" if len(rows) > 1 else ""))
    hidden = [x for x in must(path, "ls-files", "-v").splitlines() if x[0].islower() or x[0] == "S" and os.path.exists(os.path.join(path, x[2:]))]
    if hidden:
        raise Stays(f"git was told not to look at changes in {hidden[0][2:]}")
    head = must(path, "rev-parse", "HEAD").strip()
    missing = not_on_github(repo, head)
    if missing:
        raise Stays(f"{len(missing)} commit{'s' if len(missing) > 1 else ''} only on this PC, the newest {missing[0][:9]} ({must(repo, 'log', '-1', '--format=%s', missing[0]).strip()[:60]})")
    log = os.path.join(git_dir, "logs", "HEAD")                       # goes with the worktree: commits nothing else holds
    if os.path.exists(log):
        made = {}
        for x in open(log, encoding="utf-8", errors="replace"):
            a, _, what = x.partition("\t")
            if what.startswith(("commit", "cherry-pick", "merge", "revert")):
                made[a.split()[1]] = what.split(": ", 1)[-1].strip()
        alive = [c for c in made if git(repo, "cat-file", "-e", c).returncode == 0]
        if alive:
            made.update(x.split(" ", 1) for x in must(repo, "log", "--no-walk", "--format=%H %s", "--stdin", input="\n".join(alive) + "\n").splitlines())
            loose = set(must(repo, "rev-list", "--stdin", input="\n".join(alive + ["--not", "--branches", "--tags", "--remotes"]) + "\n").split())
            kept = set(must(repo, "log", "--format=%s", "-500", head).splitlines())
            lost = [c for c in alive if c in loose and re.sub(r"^((fixup|squash|amend)! )+", "", made[c]) not in kept]
            if lost:
                raise Stays(f"a commit made here that no branch holds any more: {lost[0][:9]} ({made[lost[0]][:60]})")
    return shell


# ------------------------------------------------------------------------------------------ one look at one item
def own_folder(pc, path):
    if not os.path.lexists(path):
        raise Stays("it is not there any more")
    p = flat(path).rstrip("/")
    if p.count("/") < 2 or inside(HOME, path) or p in (flat(x).rstrip("/") for x in [TEMP] + work_folders()):
        raise Stays("too near the root of this PC: never removed by a session")
    born = os.stat(long(path), follow_symlinks=False).st_birthtime
    proof = pc.s.made(path, born)
    if not proof:
        raise Stays(f"not shown to be this session's: born {clock(born)}, and no command of this session that ran then names it")
    return born, proof


def check_unused(pc, path, born, going):
    used = pc.users(path, going)
    if used:
        raise Stays("in use: " + "; ".join(used[:3]))
    links = pc.links_into(path)
    if links:
        raise Stays(f"{len(links)} link{'s lead' if len(links) > 1 else ' leads'} into it: {links[0]}")
    named = pc.named_by_windows(path)
    if named:
        raise Stays("named by " + named[0])
    name = os.path.basename(path)
    other = pc.other_sessions(name if len(name) >= 6 and name != "scratchpad" else os.path.basename(os.path.dirname(path)), born, path if name != "scratchpad" else os.path.dirname(path))
    if other:
        raise Stays("another session uses it, or may: " + other)


def copied(path, files, dest):
    """True when every file of path is at dest too, the same byte for byte."""
    for f, *_ in files:
        f = f.replace("\\\\?\\", "")
        other = dest if os.path.isfile(path) else os.path.join(dest, os.path.relpath(f, path))
        if not os.path.isfile(long(other)) or not filecmp.cmp(long(f), long(other), shallow=False):
            return False
    return not inside(dest, path)


def look(pc, it, going):
    """What is known of it when it can go; raises Stays when it cannot. facts["ask"]: nothing is lost, but a rule stops the session.
    going: the pids and paths that go before it."""
    kind, facts = it["kind"], {}
    if kind == "command":
        return {"ask": it.get("blocked") or "a command this tool cannot check", "command": [it["command"]], "size": 0,
                "safe": "the session says so, no tool could check it: " + it["why"]}
    if kind in ("worktree", "folder", "file", "server", "scratch"):
        it["path"] = path = os.path.normpath(os.path.expanduser(re.sub(r"^/([a-zA-Z])/", r"\1:/", it["path"])))

    if kind == "worktree":
        born, facts["proof"] = own_folder(pc, path)
        if not os.path.isfile(os.path.join(path, ".git")):
            raise Stays("it is not a worktree (no .git file in it)")
        repo = os.path.dirname(os.path.normpath(must(path, "rev-parse", "--path-format=absolute", "--git-common-dir").strip()))
        git_dir = os.path.normpath(must(path, "rev-parse", "--absolute-git-dir").strip())
        rows = worktrees(repo)
        mine = [x for x in rows if flat(x["path"]) == flat(path)]
        if not mine or mine[0] is rows[0]:
            raise Stays("git does not list it as a worktree of its own")
        if "locked" in mine[0]:
            raise Stays("it is locked" + (": " + mine[0]["locked"] if mine[0]["locked"] else ""))
        if [x for x in rows if x is not mine[0] and inside(x["path"], path) and flat(x["path"]) not in going]:
            raise Stays("another worktree sits inside it")
        facts["repo"] = repo
        facts["links"], files = walk(path)
        facts["size"] = sum(x[1] for x in files)
        shell = check_git(pc, path, repo, git_dir)
        check_unused(pc, path, born, going)
        facts["command"] = [f'cmd /c rmdir "{x}"' for x in facts["links"]] + [f'git -C "{repo}" worktree remove --force "{path}"']
        facts["safe"] = "nothing changed in it, every commit is on GitHub, no program, link or other session uses it"
        if shell:
            facts["ask"] = "an empty shell: git removes it only by force"
        if os.path.exists(os.path.join(path, ".gitmodules")) and os.path.isdir(os.path.join(git_dir, "modules")):
            facts["ask"] = "it holds submodules: git removes it only by force"

    elif kind in ("folder", "file", "scratch"):
        if kind == "scratch":
            if not pc.s.scratch or flat(path) != flat(pc.s.scratch) or not os.path.isdir(path):
                raise Stays("it is not the scratch folder this session was given")
            born, facts["proof"] = os.stat(path).st_birthtime, f"the scratch folder {'Gemini' if pc.s.gemini else 'Claude Code'} gave this session, and only this one"
        else:
            born, facts["proof"] = own_folder(pc, path)
        if kind == "file" and (is_link(path) or not os.path.isfile(path)) or kind == "folder" and not os.path.isdir(path):
            raise Stays(f"it is not a {kind}")
        if is_link(path):
            check_unused(pc, path, born, going)
            facts.update(links=[path], size=0, safe="only a link: what it points to stays", command=[f'cmd /c rmdir "{path}"'])
            return facts
        if kind != "file":
            facts["links"], files = walk(path)
            for f, *_ in files:
                f = f.replace("\\\\?\\", "")
                if os.path.basename(f) == ".git":
                    raise Stays("a worktree is inside it: put that on the list itself, as a worktree: " + os.path.dirname(f))
                if f.endswith("\\.git\\HEAD"):
                    d = f[:-10]
                    if must(d, "status", "--porcelain", "--ignored").strip() or must(d, "stash", "list").strip():
                        raise Stays("a repository inside it has changes that are not committed: " + d)
                    if not_on_github(d, "--branches", "--tags", "HEAD"):
                        raise Stays("a repository inside it has commits only on this PC: " + d)
                    if len(worktrees(d)) > 1:
                        raise Stays("a repository inside it has worktrees elsewhere: " + d)
                if os.path.basename(f) == "postmaster.pid" and int((open(f).readline().strip() or "0")) in pc.programs() and flat(os.path.dirname(f)) not in going:
                    raise Stays("a database server runs from it: put its data folder on the list, as a server")
        else:
            s = os.stat(long(path))
            facts["links"], files = [], [(long(path), s.st_size, s.st_mtime, s.st_birthtime)]
            top = git(os.path.dirname(path), "ls-files", "--error-unmatch", path)
            if top.returncode == 0:
                raise Stays("git keeps this file: remove it there, in a commit")
        facts["size"] = sum(x[1] for x in files)
        clusters = [os.path.dirname(f) for f, *_ in files if os.path.basename(f) == "postmaster.opts"]
        for c in clusters:                                               # a test server writes by itself; who else spoke to it?
            port = re.search(r'"?-p"?\s*"?(\d+)', open(c + r"\postmaster.opts", encoding="utf-8", errors="replace").read())
            other = pc.other_sessions(port[1] if port else os.path.basename(path), born)
            if other:
                raise Stays("another session used the database server in it: " + other)
        own = tuple(c + "\\" for c in clusters)
        beside = {os.path.dirname(c) for c in clusters}
        wrote = [f for f, _, t, _ in files if t > born + SLACK and not pc.s.at_work(t)
                 and not f.startswith(own) and not (f.endswith(".log") and os.path.dirname(f) in beside)]
        if wrote:
            raise Stays(f"somebody else wrote in it while this session ran nothing: {wrote[0].replace(chr(92) * 2 + '?' + chr(92), '')}")
        older = [f for f, _, _, b in files if b < born - SLACK and os.stat(f).st_nlink < 2]
        moved = [] if kind == "scratch" else [c for c in pc.s.commands if MOVES.search(c["text"]) and word(flat(path)).search(c["text"])]
        if older or moved:
            raise Stays("things were moved into it, so this can be their only place" + (": " + older[0].replace("\\\\?\\", "") if older else ""))
        pointed = [(x, t) for x, t in ((f.replace("\\\\?\\", ""), pc.s.told_about(f)) for f, *_ in files) if t]
        told = pc.s.told_about(path) or (pointed[0][1] if pointed else None)
        if kind == "scratch":                                            # what the person was pointed to stays, the rest goes
            tops = {os.path.join(path, os.path.relpath(x, path).split("\\")[0]) for x, _ in pointed}
            facts["entries"] = [x for x in (os.path.join(path, n) for n in os.listdir(path)) if x not in tops and not (pc.s.gemini and os.path.basename(x) == "tile-title.txt")]   # the deck reads the tile's name there
            tops |= {os.path.join(path, "tile-title.txt")} if pc.s.gemini else set()
            facts["links"] = [x for x in facts["links"] if not any(inside(x, y) for y in tops)]
            facts["size"] = sum(n for f, n, *_ in files if not any(inside(f.replace("\\\\?\\", ""), y) for y in tops))
            if not facts["entries"]:
                raise Stays(f"the person was pointed to all that is in it, {told}" if told else "it is empty")
            if pointed:
                facts["proof"] += f"; what the person was pointed to stays there: {', '.join(sorted({os.path.relpath(x, path).split(chr(92))[0] for x, _ in pointed}))[:300]}"
        elif told and not (it.get("moved_to") and copied(path, files, os.path.expanduser(it["moved_to"]))):
            raise Stays(f"the person was pointed to it {told}" + (", and the copy is not the same" if it.get("moved_to") else ""))
        check_unused(pc, path, born, going)
        facts["command"] = [f'cmd /c rmdir "{x}"' for x in facts["links"]] + [f'cmd /c rmdir /s /q "{x}"' if os.path.isdir(x) else f'cmd /c del "{x}"'
                                                                             for x in facts.get("entries", [path]) if x not in facts["links"]]
        facts["safe"] = ("the same files are at " + it["moved_to"]) if told and kind != "scratch" else "only this session wrote in it, no program, link or other session uses it"

    elif kind == "branch":
        repo, name = os.path.normpath(os.path.expanduser(it["repo"])), it["name"]
        if name in TIERS:
            raise Stays("a main line is never removed")
        tip = must(repo, "rev-parse", "--verify", "refs/heads/" + name).strip()
        common = os.path.normpath(must(repo, "rev-parse", "--path-format=absolute", "--git-common-dir").strip())
        try:
            born = int(open(os.path.join(common, "logs", "refs", "heads", name), encoding="utf-8").readline().split("\t")[0].split()[-2])
        except (OSError, ValueError, IndexError):
            raise Stays("git does not say when it was made")
        facts["proof"] = pc.s.made_name(name, born, r"\b(worktree add|checkout|switch|branch)\b")
        if not facts["proof"]:
            raise Stays(f"not shown to be this session's: made {clock(born)}, and no command of this session that ran then names it")
        at = [x["path"] for x in worktrees(repo) if x.get("branch") == "refs/heads/" + name and flat(x["path"]) not in going]
        if at:
            raise Stays("it is checked out in " + at[0])
        missing = not_on_github(repo, tip)
        if missing:
            raise Stays(f"{len(missing)} commit{'s' if len(missing) > 1 else ''} only on this PC, the newest {missing[0][:9]}")
        other = pc.other_sessions(name, born)
        if other:
            raise Stays("another session uses it, or may: " + other)
        facts.update(size=0, tip=tip, command=[f'git -C "{repo}" branch -D "{name}"'], safe=f"all its commits are on GitHub (its last one is {tip[:9]})")

    elif kind == "server":
        born, facts["proof"] = own_folder(pc, path)
        try:
            lines = open(os.path.join(path, "postmaster.pid")).read().splitlines()
            pid, port = int(lines[0]), int(lines[3])
        except (OSError, ValueError, IndexError):
            raise Stays("no server runs from it")
        p = pc.programs(fresh=True)
        if pid not in p or not p[pid]["name"].lower().startswith("postgres") or any(p[x]["name"].lower() == "services.exe" for x in pc.above(pid)):
            raise Stays("the program in its pid file is not a test server")
        talk = [x for x in run(["netstat", "-ano", "-p", "TCP"]).stdout.splitlines() + run(["netstat", "-ano", "-p", "TCPv6"]).stdout.splitlines()
                if "ESTABLISHED" in x and re.search(rf":{port}\s", x)]
        if talk:
            raise Stays(f"somebody is connected to it (port {port})")
        other = pc.other_sessions(str(port), born) or pc.other_sessions(os.path.basename(os.path.dirname(path)), born)
        if other:
            raise Stays("another session uses it, or may: " + other)
        facts.update(size=0, pids=[pid] + [x for x in p if pid in pc.above(x)], command=[f'pg_ctl -D "{path}" stop -m fast -w'], safe=f"this session's own test server on port {port}, nobody is connected; its files stay until their own line")

    elif kind == "database":
        name, port, user = it["name"], int(it["port"]), it.get("user", "postgres")
        if not re.fullmatch(r"[\w-]+", name) or name in ("postgres", "template0", "template1"):
            raise Stays("not a name a session gives a database")
        if name.startswith("-") or not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.-]*", user):       # (both stand in a command as they are)
            raise Stays("not a name a command can take as it is")

        def ask(sql):
            r = run(["psql", "-h", "127.0.0.1", "-p", str(port), "-U", user, "-d", "postgres", "-w", "-X", "-At", "-c", sql], 30, env=dict(os.environ, PGCONNECT_TIMEOUT="5"))
            if r.returncode:
                raise Stays(f"the server on port {port} of this PC does not answer without a password")
            return r.stdout.strip()
        got = ask(f"select extract(epoch from (pg_stat_file('base/'||oid||'/PG_VERSION')).modification)||' '||pg_database_size(oid)||' '||(select count(*) from pg_stat_activity a where a.datid=d.oid) from pg_database d where datname='{name}'")
        if not got:
            raise Stays("it is not there any more")
        born, size, busy = got.split()
        facts["proof"] = pc.s.made_name(name, float(born), r"createdb|create\s+database")
        if not facts["proof"]:
            raise Stays(f"not shown to be this session's: made {clock(float(born))}")
        if busy != "0":
            raise Stays(f"{busy} connection(s) to it are open")
        other = pc.other_sessions(name, float(born))
        if other:
            raise Stays("another session uses it, or may: " + other)
        facts.update(size=int(size), command=[f"dropdb -h 127.0.0.1 -p {port} -U {user} -w {name}"], safe="this session's own test database, nobody is connected")

    elif kind == "program":
        p, pid = pc.programs(fresh=True), int(it["pid"])
        if pid not in p or abs(p[pid]["start"] - float(it["started"])) > 1:
            raise Stays("it is not running any more")
        x, up = p[pid], pc.above(pid)
        if pid in pc.above(os.getpid()):
            raise Stays("this session itself runs in it")
        if not pc.s.at_work(x["start"]) or not pc.claude_pid or pc.claude_pid not in up:
            raise Stays("not shown to be this session's: it does not run under this session")
        facts.update(size=0, proof=f"started {clock(x['start'])} by this session, and still runs under it", pids=[y for y in p if pid in pc.above(y)],
                     command=[f"Stop-Process -Id {pid}"], safe="this session's own program")
    else:
        raise Stays(f"no such kind: {kind}")

    if it.get("blocked"):
        facts["ask"] = it["blocked"]
    return facts


# --------------------------------------------------------------------------------------------------------- removing
def still_free(path):
    """Windows refuses to rename a folder while any program has a file in it open: the last look, whoever the program is."""
    probe = path + ".ending"
    if os.path.lexists(probe):
        raise Stays("the name for the last look is taken: " + probe)
    for n in range(4):
        try:
            os.rename(long(path), long(probe))
            break
        except OSError:
            if n == 3:
                raise Stays("a program holds a file in it open")
            time.sleep(1)
    for n in range(40):
        try:
            return os.rename(long(probe), long(path))
        except OSError:
            time.sleep(0.25)
    raise Stays("IT IS NOW CALLED " + probe + ": give it its name back")


def take_off(links):
    """Takes links off, never what they point to. Gives back what is needed to put them on again."""
    off = []
    for x in links:
        t, j = target(x), os.path.isjunction(x)
        os.rmdir(long(x)) if os.path.isdir(x) or j else os.unlink(long(x))
        off.append((x, t, j))
    return off


def delete_tree(path):
    def readonly(fn, p, _):
        os.chmod(p, stat.S_IWRITE)
        fn(p)
    shutil.rmtree(long(path), onexc=readonly)


def remove(pc, it, facts):
    """Removes it. Gives back the rule that stopped it, if one did."""
    kind = it["kind"]
    if kind in ("worktree", "folder", "file", "scratch") and facts.get("links") != [it["path"]]:
        still_free(it["path"])
    if kind == "worktree":
        off = take_off(facts["links"])
        r = git(facts["repo"], "worktree", "remove", it["path"], timeout=3600)
        if r.returncode:
            for x, t, j in off:
                if not os.path.lexists(x) and os.path.isdir(os.path.dirname(x)):
                    run(["cmd", "/c", "mklink", "/J" if j else "/D", x, t])
            raise Stays("git refused: " + r.stderr.strip().splitlines()[-1][:140])
        if os.path.exists(it["path"]):
            left = walk(it["path"])
            if left[0] or left[1]:
                raise Stays("git let it go, but files are left in the folder")
            delete_tree(it["path"])
    elif kind in ("folder", "file", "scratch"):
        take_off(facts["links"])
        for x in facts.get("entries", [it["path"]]):
            if os.path.lexists(x):
                delete_tree(x) if os.path.isdir(x) else os.unlink(long(x))
    elif kind == "branch":
        r = git(it["repo"], "branch", "-d", it["name"])
        if r.returncode:
            return "git removes it only by force, though its commits are on GitHub"
    elif kind == "server":
        r = run(["pg_ctl", "-D", it["path"], "stop", "-m", "fast", "-w"])
        if r.returncode:
            raise Stays("the server did not stop: " + (r.stderr or r.stdout).strip()[:120])
    elif kind == "database":
        r = run(["dropdb", "-h", "127.0.0.1", "-p", str(it["port"]), "-U", it.get("user", "postgres"), "-w", it["name"]])
        if r.returncode:
            raise Stays("the database server refused: " + r.stderr.strip()[:140])
    elif kind == "program":
        k = ctypes.WinDLL("kernel32")
        k.OpenProcess.restype = ctypes.c_void_p
        for pid in facts["pids"]:
            h = k.OpenProcess(1, False, pid)
            if h:
                k.TerminateProcess(ctypes.c_void_p(h), 1)
                k.CloseHandle(ctypes.c_void_p(h))


def same_words(it, facts):
    """The page's commands pass through PowerShell and cmd, which read some characters of a name as their own: "a$b" becomes "a", "a,b"
    two folders, "a&b" a second command. A thing with such a name goes by this tool's own hand or not at all, never on a page."""
    for x in [it.get("path"), it.get("repo"), it.get("name"), it.get("user"), facts.get("repo"), *facts.get("links", []), *facts.get("entries", [])]:
        odd = re.search(r"[$`%&^;,=!'\"\u2018-\u201f\x00-\x1f]", str(x or ""))
        if odd and it["kind"] != "command":
            raise Stays(f"its name holds {odd[0]!r}, which a command line reads in its own way: to be removed by hand, in the file explorer")
        if it["kind"] != "command" and any(unicodedata.bidirectional(c) in ("R", "AL", "AN", "RLE", "RLO", "RLI", "LRE", "LRO", "LRI", "PDF", "PDI") or unicodedata.category(c) in ("Cf", "Cc", "Zl", "Zp") for c in str(x or "")):
            raise Stays("its name holds letters that are not drawn where they stand, or cannot be seen: to be removed by hand, in the file explorer")
    return facts


def still_there(it, facts):
    """What is left of it after its commands: rmdir /s and del end with 0 also when they could not remove everything."""
    if it["kind"] == "branch":
        return ["the branch"] if not git(it["repo"], "rev-parse", "--verify", "--quiet", "refs/heads/" + it["name"]).returncode else []
    return [x for x in facts.get("entries", [it["path"]]) if os.path.lexists(long(x))] if it["kind"] in ("worktree", "folder", "file", "scratch") else []


def still_open(pc, mine):
    """Cleaning up for another session: nothing of it goes while it is open, whatever it is doing. Whether a Gemini session is open
    is written nowhere: one that did something in the last 24 hours counts as open."""
    return not mine and (pc.s.id in pc.open_sessions() or any(changed(f) > time.time() - 86400 for f in pc.s.gemini))


def is_mine(s):
    return os.environ.get("CLAUDE_CODE_SESSION_ID") == s.id or not os.environ.get("CLAUDE_CODE_SESSION_ID") and s.asks()


def name_of(it):
    return it.get("what") or it.get("path") or (f"branch {it['name']} in {it['repo']}" if it["kind"] == "branch" else f"database {it['name']} on port {it['port']}" if it["kind"] == "database" else f"{it.get('name', 'program')} ({it['pid']})")


def go_through(data, really):
    """Looks at every item in the order in which they can go; with `really` it removes the free ones at once."""
    pc = PC(Session(data["session"]), data.get("claude_pid", 0))
    folder = os.path.join(STATE, data["session"])
    os.makedirs(folder, exist_ok=True)
    going, freed, count, is_open = set(), 0, {}, still_open(pc, is_mine(pc.s))
    items = sorted(data["items"], key=lambda x: (ORDER.index(x["kind"]) if x["kind"] in ORDER else 99, -len(x.get("path", ""))))
    with open(os.path.join(folder, "log.txt"), "a", encoding="utf-8") as log:
        for it in items:
            facts = {}
            try:
                if it.get("need") not in ("yes", "no") or not it.get("why"):
                    raise Stays("the session has not said whether it is still needed, and why")
                if it["need"] == "yes":
                    raise Stays("still needed: " + it["why"])
                if is_open:
                    raise Stays("the session that made it is open: let it clean up itself, or close it first")
                facts = look(pc, it, going)
                verdict, reason = ("ASK", facts["ask"]) if facts.get("ask") else ("GO", facts["safe"])
                if verdict == "GO" and really:
                    stopped = remove(pc, it, facts)
                    verdict, reason = ("ASK", stopped) if stopped else ("REMOVED", reason)
                    freed += 0 if stopped else facts["size"]
                    if it["kind"] in ("program", "server"):
                        time.sleep(1)
                        pc.programs(fresh=True)
                if verdict != "ASK":
                    going |= set(facts.get("pids", [])) | ({flat(it["path"])} if "path" in it else set())
            except Stays as e:
                verdict, reason = "STAYS", str(e)
            except Exception as e:                                       # not read = not removed
                verdict, reason = "STAYS", f"could not be checked ({type(e).__name__}: {str(e)[:120]})"
            it["verdict"], it["reason"] = verdict, reason
            count[verdict] = count.get(verdict, 0) + 1
            size = f", {size_text(facts['size'])}" if facts.get("size") else ""
            line = f"{verdict:8}{it['kind']:9}{name_of(it)}{size}\n{'':17}{reason}" + (f"\n{'':17}{facts['proof']}" if facts.get("proof") else "")
            print(line, flush=True)
            if really:
                log.write(f"{datetime.datetime.now():%Y-%m-%d %H:%M:%S} {line}\n")
                log.flush()
    print(", ".join(f"{v} {k}" for k, v in count.items()) + (f"; freed {size_text(freed)}" if really else ""))
    return items


# ------------------------------------------------------------------------------------------------- find, page, run
def find(sid):
    s = Session(sid)
    pid = int(os.environ.get("CLAUDE_PID") or 0) if os.environ.get("CLAUDE_CODE_SESSION_ID") == sid else 0
    for f in [] if pid or s.gemini else glob.glob(os.path.join(HOME, ".claude*", "sessions", "*.json")):
        try:
            o = json.load(open(f, encoding="utf-8"))
            pid = o["pid"] if o["sessionId"] == sid else pid
        except (OSError, ValueError, KeyError):
            pass
    pc, seen, unsure = PC(s, pid), {}, []
    look_in = {TEMP, HOME} | set(work_folders() + real_dirs(GITHUB) + real_dirs(SOURCES))
    look_in |= {d + r"\.worktrees" for d in look_in}
    out_of = re.compile(r"/(node_modules|\.git|windows|program files[^/]*|system32)(/|$)|^.:/?$")
    for c in s.commands:                                                # every full path a command names, and the folders right above
        for m in re.findall(r"(?:[a-z]:/|~/)[^\"'<>|*?;,\n:`]{2,240}", c["text"]):
            m = m.strip()
            for p in {m, m.split(" ")[0], os.path.dirname(m)}:
                look_in.add(os.path.normpath(os.path.dirname(p)))
    for d in [x for x in look_in if not out_of.search(flat(x))]:
        try:
            entries = list(os.scandir(d))
        except OSError:
            continue
        for e in entries:
            try:
                born = e.stat(follow_symlinks=False).st_birthtime
            except OSError:
                continue
            if s.at_work(born) and e.name != ".git":
                proof = s.made(e.path, born)
                if proof:
                    real = os.path.join(os.path.realpath(d), e.name)            # one spelling for each
                    seen[real] = (e, proof)
                elif e.is_dir(follow_symlinks=False) and d in (TEMP, GITHUB):
                    unsure.append(e.path)
    items, results = [], {}
    trees = [p for p in seen if os.path.isfile(os.path.join(p, ".git"))]
    keep = [os.path.join(HOME, ".local"), os.path.join(HOME, "Desktop")] + other_drives() + [x for g in (".claude*", ".gemini", ".codex*", ".grok") for x in glob.glob(os.path.join(HOME, g)) if x != SOURCES]
    if s.scratch and os.path.isdir(s.scratch) and os.listdir(s.scratch):
        items.append({"kind": "scratch", "path": s.scratch, "proof": "the scratch folder this session was given"})
    for p in sorted(seen, key=len):
        e, proof = seen[p]
        tree = p in trees
        if not tree and (any(inside(p, x) for x in trees) or s.scratch and inside(p, s.scratch)):
            continue
        place = next((k for k in keep if inside(p, k)), None)
        if place and not tree:                                          # results, notes, settings: made to stay
            results[place] = results.get(place, 0) + 1
            continue
        if not tree and any(x.get("path") and inside(p, x["path"]) for x in items):
            continue
        items.append({"kind": "worktree" if tree else "folder" if os.path.isdir(p) else "file", "path": p, "proof": proof})
        if os.path.isdir(p) and not tree:
            for f in glob.glob(glob.escape(p) + r"\**\postmaster.pid", recursive=True):
                items.append({"kind": "server", "path": os.path.dirname(f), "proof": proof})
    said = "\n".join(c["text"] for c in s.commands)
    homes = set()
    for x in items:
        if x["kind"] == "worktree":
            r = git(x["path"], "rev-parse", "--path-format=absolute", "--git-common-dir")
            homes |= {os.path.dirname(os.path.normpath(r.stdout.strip()))} if r.returncode == 0 else set()
    for repo in sorted(homes | {d for w in work_folders() for d in [w] + real_dirs(w) if os.path.basename(d).lower() in said}):
        heads = os.path.join(repo, ".git", "logs", "refs", "heads")
        if not os.path.isdir(heads):
            continue
        for d, _, fs in os.walk(heads):
            for f in fs:
                name = os.path.relpath(os.path.join(d, f), heads).replace("\\", "/")
                if name.lower() in said and name not in TIERS:
                    try:
                        born = int(open(os.path.join(d, f), encoding="utf-8", errors="replace").readline().split("\t")[0].split()[-2])
                    except (ValueError, IndexError):
                        continue
                    proof = s.made_name(name, born, r"\b(worktree add|checkout|switch|branch)\b")
                    if proof:
                        items.append({"kind": "branch", "repo": repo, "name": name, "proof": proof})
    for c in [x for x in s.commands if x["tool"] in ("Bash", "PowerShell")]:
        for name in re.findall(r"(?:createdb\b[^\n;&|]*?\s|create\s+database\s+\"?)([a-z_][\w-]*)\"?\s*(?:$|[;'\"\n&|])", c["text"]):
            if not any(x.get("name") == name and x["kind"] == "database" for x in items):
                port = re.search(r"(?:-p\s*|port[= ]|:)(\d{4,5})\b", c["text"])
                items.append({"kind": "database", "port": int(port[1]) if port else 0, "name": name, "user": "postgres", "proof": "a command of this session creates it; the server is asked at the check"})
    me = pc.above(os.getpid())
    now = s.commands[-1]["start"] - SLACK if pid and s.commands else 0       # what runs for this very look is no find
    for q, x in pc.programs().items():
        if pid and q not in me and x["start"] < now and q != pid and pid in pc.above(q) and s.at_work(x["start"]) and x["parent"] != pid:
            if not any(y["kind"] == "program" and y["pid"] in pc.above(q) for y in items):
                items.append({"kind": "program", "pid": q, "started": x["start"], "name": x["name"], "proof": f"started {clock(x['start'])} under this session"})
    for x in items:
        x.update(need="", why="")
    folder = os.path.join(STATE, sid)
    os.makedirs(folder, exist_ok=True)
    out = os.path.join(folder, "items.json")
    json.dump({"session": sid, "claude_pid": pid, "items": items}, open(out, "w", encoding="utf-8"), indent=1, ensure_ascii=False)
    for x in items:
        print(f"{x['kind']:9}{name_of(x)}\n{'':9}{x['proof']}")
    if results:
        print("\nMade to stay, so not on the list (results, notes, settings): " + ", ".join(f"{n} in {k}" for k, n in results.items()))
    if unsure:
        print(f"Born while this session worked, but none of its commands names them, so they stay (most are other sessions'): {len(unsure)}, e.g. " + ", ".join(os.path.basename(x) for x in unsure[:8]))
    print(f"\n{len(items)} things. Fill in need (yes/no) and why for each, add what is missing, drop nothing: {out}")


def page(path):
    data = json.load(open(path, encoding="utf-8"))
    pc, rows = PC(Session(data["session"]), data.get("claude_pid", 0)), []
    mine = is_mine(pc.s)
    if still_open(pc, mine):
        print("no page: the session that made these things is open. Let it clean up itself, or close it first")
        return
    for it in [x for x in data["items"] if x.get("verdict") == "ASK"]:
        try:
            facts = same_words(it, look(pc, it, set()))
        except Stays as e:
            print(f"left off the page: {name_of(it)} ({e})")
            continue
        rows.append({"item": it, "what": name_of(it), "size": it.get("size") or (size_text(facts["size"]) if facts["size"] else "no room worth counting"),
                     "commands": facts["command"], "safe": facts["safe"], "rule": it["reason"]})
    if not [x for x in rows if x["item"]["kind"] != "branch"]:
        print("no page: nothing a rule stops, or only branches (they take no room): name them in the reply")
        return
    body = json.dumps({"session": data["session"], "claude_pid": data.get("claude_pid", 0), "own": mine, "rows": rows}, indent=1, ensure_ascii=False)
    sha = hashlib.sha256(body.encode()).hexdigest()[:16]
    folder = os.path.join(STATE, data["session"])
    out = os.path.join(folder, f"page-{sha}.json")
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        f.write(body)
    if in_deck(mine and not pc.s.gemini, rows, out, sha):
        return
    line = f'python "{os.path.abspath(__file__)}" run "{out}" --sha {sha}'
    spec = ["SUMMARY", "- This session is done and its work is saved. A rule stops it from removing the last things it made itself.", "",
            f"Q remove {len(rows)} thing{'s' if len(rows) > 1 else ''} this session made", "| what | size | why it is safe | what stops the session |", "|---|---|---|---|"]
    spec += [f"| `{x['what']}` | {x['size']} | {x['safe']} | {x['rule']} |" for x in rows]
    spec += ["The commands, all of them:", "```", *[c for x in rows for c in x["commands"]], "```",
             "To run exactly these: open a PowerShell tile (New terminal), paste this line. Before each command it looks again and skips what changed since.",
             "```", line, "```", "a*) I ran the line -- the things are gone, and this tile can be closed", "b) Leave them -- they stay, and this tile can be closed",
             "? Do you run this line, or shall they stay?"]
    with open(os.path.join(folder, "page.txt"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(spec) + "\n")
    print(f"{len(rows)} on the page. Its text, for the ask-page skill: {os.path.join(folder, 'page.txt')}\nThe line: {line}")


def in_deck(mine, rows, out, sha):
    """In a tile of the Flight Deck the page goes into its asks tile. The deck reads the rows from the page's own file, by its
    fingerprint, and runs its own copy of this tool on it: nothing in the record can name another program or command."""
    tile = os.environ.get("CLAUDE_DECK_TILE", "").lower()
    if not re.fullmatch(r"[0-9a-z-]{8,64}", tile):
        return False
    folder = os.path.dirname(out)
    i = "lp-" + hashlib.sha1(folder.replace("\\", "/").lower().encode()).hexdigest()[:12]
    rec = {"v": 1, "id": i, "kind": "run", "tool": "clean-up", "run": folder, "file": out, "sha": sha, "by": tile, "session": os.environ.get("CLAUDE_CODE_SESSION_ID", ""), "close": mine, "built": int(time.time() * 1000),
           "title": f"{len(rows)} thing{'s' if len(rows) > 1 else ''} a session made", "note": "The work is saved. A rule stops the session from removing the last things it made itself.",
           "sessions": [{"order": n, "dir": str(n), "tile": x["what"][:200]} for n, x in enumerate(rows, 1)]}
    os.makedirs(PAGES, exist_ok=True)
    tmp = os.path.join(PAGES, f".{i}.tmp")
    with open(tmp, "w", encoding="utf-8", newline="\n") as f:
        json.dump(rec, f, indent=1, ensure_ascii=False)
    os.replace(tmp, os.path.join(PAGES, i + ".json"))
    print(f"{i}: the asks tile of the deck lists it as \"Clean up: {rec['title']} ({len(rows)})\". Tell the person in one line; nothing happens before they press Run."
          + (" The deck then closes this tile first, once you are idle, and runs them: save everything, give your last reply, end your turn." if mine else ""))
    return True


def run_page(path, sha):
    body = open(path, encoding="utf-8").read()
    if hashlib.sha256(body.encode()).hexdigest()[:16] != sha:
        sys.exit("The commands are not the ones the page showed. Nothing was run.")
    data = json.loads(body)
    pc, bad = PC(Session(data["session"]), data["claude_pid"]), 0
    if still_open(pc, data.get("own")):
        sys.exit("The session that made these things is open again. Nothing was run.")
    for n, x in enumerate(data["rows"], 1):
        print(f"\n{n} of {len(data['rows'])}: {x['what']}")
        try:
            facts = same_words(x["item"], look(pc, x["item"], set()))
            if facts["command"] != x["commands"]:
                raise Stays("the commands would be others now")
            if x["item"]["kind"] in ("worktree", "folder", "file", "scratch") and facts.get("links") != [x["item"]["path"]]:
                still_free(x["item"]["path"])
        except Exception as e:
            print(f"  SKIPPED, it changed since the page was made: {e}")
            bad += 1
            continue
        for c in x["commands"]:
            print("  > " + c, flush=True)
            r = subprocess.run([POWERSHELL, "-NoProfile", "-Command", c + "; if ($null -ne $LASTEXITCODE) { exit $LASTEXITCODE } elseif (-not $?) { exit 1 }"])
            if r.returncode:
                print(f"  it ended with {r.returncode}: the rest of this row is not run")
                bad += 1
                break
        else:
            left = still_there(x["item"], facts) if x["item"]["kind"] != "command" else []
            if left:
                print(f"  NOT ALL OF IT IS GONE: {left[0]} is still there")
                bad += 1
            else:
                print("  done")
    print(f"\n{len(data['rows']) - bad} of {len(data['rows'])} done." + ("" if bad else " You can close this tile."))
    return 1 if bad else 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("do", choices=("find", "check", "remove", "page", "run"))
    ap.add_argument("file", nargs="?")
    ap.add_argument("--session", default=os.environ.get("CLAUDE_CODE_SESSION_ID", ""), help="a Gemini session gives its conversation id")
    ap.add_argument("--sha", default="")
    a = ap.parse_args()
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    if os.name != "nt" or sys.version_info < (3, 12):
        sys.exit("only for Windows, and with Python 3.12 or newer: list what you made yourself and leave it")
    if a.do == "find":
        return find(a.session)
    if not a.file:
        ap.error("which file?")
    if a.do == "page":
        return page(a.file)
    if a.do == "run":
        return run_page(a.file, a.sha)
    data = json.load(open(a.file, encoding="utf-8"))
    data["items"] = go_through(data, a.do == "remove")
    json.dump(data, open(a.file, "w", encoding="utf-8"), indent=1, ensure_ascii=False)


if __name__ == "__main__":
    sys.exit(main())
