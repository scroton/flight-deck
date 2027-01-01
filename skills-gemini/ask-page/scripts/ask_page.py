"""ask_page.py - questions and decisions for the user as ONE answerable page, answers read back as this session's own.

    build  <spec> [--no-open] [--no-carry]        spec in -> page + id out; carries last round's open items
    wait   [<id>] [--timeout 8h] [--no-read]      background watcher: exits when the answers file lands (then reads it)
           [--until HH:MM|+MIN|none]              ... or at the sunset (default: the page's): unanswered cards take
                                                  their default, exit 0
    read   [<id>|<file>] [--paste [--text T]]     validate, print the answers, update this session's round state
    carry  [--into spec.json]                     the last round's unanswered / "later" items, as spec items
    status                                        this session's rounds and what is still open
    threshold                                     the threshold in force (the deck's own, inside the Flight Deck)
    drafts [<id>]                                 READ-ONLY: what the user typed on a page and never sent
    supersede <old id> [--by <new id>]            mark a page replaced
    stale                                         pages still waiting whose session has ended
    index  [--open]                               regenerate claude-asks.html (every build/read/carry does it too)
    open   [<id>|<page.html>]                     show a page (the deck draws its own; else the default browser)
    settings [--set key=value ...]                show or change the settings (threshold, folders, opener)
    replies [--reorder]                           the reply-button picks so far; re-rank the buttons by them

Spec (JSON): {"title"?: str, "summary": [lines], "items": [{"title", "context" (str or [lines], markdown-lite),
"options": [{"key", "label", "consequence"}], "recommend": key, "question", "default"?: free-text card's default,
"waits"?: bool}], "fyi": [lines], "drop"?: [carried ids], "sunset"?: "HH:MM" | "+MIN"}
The plain-text spec (SKILL.md, parse_text_spec below) is the same, cheaper to write.

Sunset and defaults: a card's default is its starred option (a free-text card: "default: <answer>"); a page sunset
(SUNSET +30 / SUNSET 12:40, or build --sunset) is when `wait` takes the defaults of the cards nobody answered, recorded
as "sunset - default taken: ...". A "waits" card cannot be undone: it has no default and waits for an answer.

Ids: ask_<session name>_<session id first 8>_r<round>_<MMDD-HHMM>_<4 hex>. The page is <id>.html; its answers are
<id>.answers.json (+ .answers.txt). The JSON carries the id, session id, round, question ids and the items hash, so a
renamed or "(1)" copy is still matched by content. State: <state_dir>/<session id>.json, one per session: the Flight
Deck reads that folder to show every session's asks.

Who is asking: --session-id / --session-name / --account, else ASK_PAGE_SESSION_ID / _SESSION_NAME / _ACCOUNT, else
Claude Code's own CLAUDE_CODE_SESSION_ID. Other env overrides (tests, scratch decks): ASK_PAGE_STATE_DIR,
ASK_PAGE_PAGES_DIR, ASK_PAGE_DOWNLOADS (os.pathsep list), ASK_PAGE_SETTINGS.

Python 3.9 or newer, the standard library only. It starts no process of its own.
"""
from __future__ import annotations

import argparse
import datetime as dt
import glob
import hashlib
import html
import json
import os
import re
import secrets
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
SKILL = HERE.parent
TEMPLATES = SKILL / "templates"
# The user's own settings: not part of the skill as shipped (DEFAULT_SETTINGS holds without it); `settings --set` makes it.
# The Flight Deck reads "state_dir" and "downloads" from the first account folder that has one.
SETTINGS_FILE = Path(os.environ.get("ASK_PAGE_SETTINGS", SKILL / "settings.json"))
DEFAULT_SETTINGS = {
    "threshold": 3,
    "pages_dir": "~/.local/state/ask-pages/pages",
    "state_dir": "~/.local/state/ask-pages",
    "downloads": ["~/Downloads"],
    "open_with": "default-browser",   # or "none"; a running Flight Deck shows the page itself either way
    "owner_name": "",                 # who the "tell ..." lines name; "" = "the user"
    "theme_default": "dark",
    "deck_threshold": None,
    "picker": "alongside",
    "reply_order": [],
    "index_refresh_seconds": 30,
    "wait_poll_seconds": 2,
    # a page this young that nobody has touched is replaced card for card when its session builds again (0 = off)
    "rebuild_window_minutes": 15,
}

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding="utf-8")
    except Exception:
        pass


# ---------------------------------------------------------------- settings, session, state

def load_settings() -> dict:
    s = dict(DEFAULT_SETTINGS)
    try:
        s.update(json.loads(SETTINGS_FILE.read_text(encoding="utf-8")))
    except FileNotFoundError:
        pass
    if os.environ.get("ASK_PAGE_STATE_DIR"):
        s["state_dir"] = os.environ["ASK_PAGE_STATE_DIR"]
    if os.environ.get("ASK_PAGE_PAGES_DIR"):
        s["pages_dir"] = os.environ["ASK_PAGE_PAGES_DIR"]
    if os.environ.get("ASK_PAGE_DOWNLOADS"):
        s["downloads"] = os.environ["ASK_PAGE_DOWNLOADS"].split(os.pathsep)
    for k in ("pages_dir", "state_dir"):
        s[k] = str(Path(os.path.expanduser(s[k])))
    s["downloads"] = [str(Path(os.path.expanduser(d))) for d in s["downloads"]]
    if not os.environ.get("ASK_PAGE_DOWNLOADS"):
        home_dl = str(Path.home() / "Downloads")
        s["downloads"] = [d for d in s["downloads"] if Path(d).is_dir() or d == home_dl] or [home_dl]
    # The Flight Deck's own settings (Settings -> Asks), for sessions running inside it: the deck writes them to
    # <state_dir>/deck.json and refreshes the file while it runs; this script reads them, the deck never edits
    # settings.json. Outside the deck (a separate terminal) they do not apply.
    s["_deck"] = deck_info(s)
    s["deck_use_pages"], s["deck_background"] = True, True
    if s["_deck"] and in_deck():
        for k in ("deck_threshold", "picker"):
            if k in s["_deck"] and s["_deck"][k] is not None:
                s[k] = s["_deck"][k]
        # "Use ask pages" off: sessions in the deck ask in their terminal and build no pages at all.
        # "List terminal questions in the asks tile" off: no --background pages.
        s["deck_use_pages"] = s["_deck"].get("use_pages", True) is not False
        s["deck_background"] = s["_deck"].get("background", True) is not False
    return s


def owner(st: dict) -> str:
    return str(st.get("owner_name") or "").strip() or "the user"


def in_deck() -> bool:
    return os.environ.get("TERM_PROGRAM") == "claude-deck"


def deck_info(st: dict) -> dict | None:
    """The running Flight Deck's asks file, or None when the deck is not running (no file, or its heartbeat is
    older than three beats: a deck that died does not leave pages unopened for long)."""
    p = Path(st["state_dir"]) / "deck.json"
    try:
        d = json.loads(p.read_text(encoding="utf-8"))
        at = dt.datetime.fromisoformat(str(d.get("at")).replace("Z", "+00:00")).timestamp()
    except Exception:
        return None
    beat = max(10.0, float(d.get("beat_seconds") or 30))
    if d.get("kind") != "claude-deck-asks" or time.time() - at > 3 * beat:
        return None
    return d


NEVER = 10 ** 6


def effective_threshold(st: dict) -> tuple[int, str]:
    """How many items a session may ask in plain terminal text; more than this = a page."""
    if in_deck() and not st.get("deck_use_pages", True):
        return NEVER, "the deck's setting: no ask pages, ask everything in the terminal"
    if in_deck() and st.get("deck_threshold") is not None:
        n = int(st["deck_threshold"])
        why = "the deck's setting" + (" (0 = always the page)" if n == 0 else "")
        return n, why
    return int(st["threshold"]), "this skill's setting"


def _config_dirs() -> list[Path]:
    home = Path.home()
    out = []
    if os.environ.get("CLAUDE_CONFIG_DIR"):
        out.append(Path(os.environ["CLAUDE_CONFIG_DIR"]))
    out.append(home / ".claude")
    # every other account on this computer: ~/.claude-<name> folders that hold sessions
    out += sorted(p for p in home.glob(".claude-*") if (p / "sessions").is_dir())
    seen, uniq = set(), []
    for p in out:
        k = str(p).lower()
        if k not in seen:
            seen.add(k)
            uniq.append(p)
    return uniq


def session_context(args=None) -> dict:
    """Who is asking: session id (env), name (the one Claude Code gives it), account."""
    sid = (getattr(args, "session_id", None) or os.environ.get("ASK_PAGE_SESSION_ID")
           or os.environ.get("CLAUDE_CODE_SESSION_ID") or "")
    if not sid:
        sys.exit("ask_page: no session id - run it from a Claude Code session (CLAUDE_CODE_SESSION_ID) or pass "
                 "--session-id")
    name = getattr(args, "session_name", None) or os.environ.get("ASK_PAGE_SESSION_NAME") or ""
    account = getattr(args, "account", None) or os.environ.get("ASK_PAGE_ACCOUNT", "")
    if not name or not account:
        for cfg in _config_dirs():
            for f in glob.glob(str(cfg / "sessions" / "*.json")):
                try:
                    d = json.loads(Path(f).read_text(encoding="utf-8"))
                except Exception:
                    continue
                if d.get("sessionId") == sid:
                    name = name or d.get("name") or ""
                    account = account or cfg.name.replace(".claude-", "").replace(".claude", "claude")
                    break
            if name and account:
                break
    if not account and os.environ.get("CLAUDE_CONFIG_DIR"):
        account = Path(os.environ["CLAUDE_CONFIG_DIR"]).name.replace(".claude-", "").replace(".claude", "claude")
    name = re.sub(r"[^A-Za-z0-9-]+", "-", name).strip("-") or "session"
    return {"session_id": sid, "session_name": name, "account": account or "?"}


def _atomic_write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f".{path.name}.{os.getpid()}.{secrets.token_hex(3)}.tmp")
    tmp.write_text(text, encoding="utf-8")
    for i in range(20):                       # a reader on Windows can hold the target for a moment
        try:
            os.replace(tmp, path)
            return
        except PermissionError:
            time.sleep(0.1 * (i + 1))
    os.replace(tmp, path)


def state_path(st: dict, sid: str) -> Path:
    return Path(st["state_dir"]) / f"{sid}.json"


def load_state(st: dict, ctx: dict) -> dict:
    p = state_path(st, ctx["session_id"])
    if p.exists():
        s = json.loads(p.read_text(encoding="utf-8"))
        s["session_name"] = ctx["session_name"] if ctx["session_name"] != "session" else s.get("session_name", "session")
        s["account"] = ctx["account"] if ctx["account"] != "?" else s.get("account", "?")
        return s
    return {"session_id": ctx["session_id"], "session_name": ctx["session_name"], "account": ctx["account"],
            "rounds": [], "answers": {}}


def save_state(st: dict, s: dict) -> None:
    _atomic_write(state_path(st, s["session_id"]), json.dumps(s, indent=1, ensure_ascii=False))


def all_states(st: dict) -> list[dict]:
    out = []
    for f in glob.glob(os.path.join(st["state_dir"], "*.json")):
        try:
            out.append(json.loads(Path(f).read_text(encoding="utf-8")))
        except Exception:
            continue
    return out


def now_iso() -> str:
    return dt.datetime.now().astimezone().isoformat(timespec="milliseconds")


def nice_time(iso: str) -> str:
    try:
        t = dt.datetime.fromisoformat(iso)
    except Exception:
        return iso
    return t.strftime("%a %b %d, %I:%M %p").replace(" 0", " ")


# ---------------------------------------------------------------- markdown-lite

_PATH = re.compile(r"^(?:[A-Za-z]:[\\/]|\\\\|~[\\/]|/[a-z]/|/(?:Users|Volumes|home|private|tmp|var|opt|mnt|srv)/)")
_INLINE_LINK = re.compile(r"\[([^\]]+)\]\(([^)\s]+(?: [^)]*)?)\)")
_BARE_URL = re.compile(r"(?<![\"'=>])\bhttps?://[^\s<>\"']+[^\s<>\"'.,;:)]")
_BARE_PATH = re.compile(r"(?<![\w/\"'=>])([A-Za-z]:[\\/][^\s<>\"'|*?]*[^\s<>\"'|*?.,;:)])")
_NUM = re.compile(r"^[\s$€£]*[-+]?[\d,]*\.?\d+\s*(%|lb|lbs|kg|g|oz|gal|ml|mL|x|h|min|s|ms|units?)?\s*$")


def path_href(p: str) -> str:
    p = p.strip()
    if p.startswith("~"):
        p = str(Path(os.path.expanduser(p)))
    m = re.match(r"^/([a-z])/(.*)$", p) if sys.platform == "win32" else None       # Git Bash's /c/...
    if m:
        p = f"{m.group(1).upper()}:/{m.group(2)}"
    p = p.replace("\\", "/")
    from urllib.parse import quote
    if p.startswith("/") and not p.startswith("//"):            # /Users/...: the third slash is the path's own
        return "file://" + quote(p, safe="/:")
    return "file:///" + quote(p, safe="/:")


def link_for(target: str) -> str:
    return target if re.match(r"^(https?|file|mailto):", target) else path_href(target)


def inline(text: str) -> str:
    """Escape, then: `code` (a path or URL in backticks becomes a link), [text](target), **bold**, bare URLs and
    bare Windows paths (no spaces; put a path with spaces in backticks)."""
    out, pos = [], 0
    for m in re.finditer(r"`([^`]+)`", text):
        out.append(_inline_plain(text[pos:m.start()]))
        code = m.group(1)
        if _PATH.match(code) or re.match(r"^https?://", code):
            out.append(f'<a href="{html.escape(link_for(code))}" target="_blank" rel="noopener"><code>{html.escape(code)}</code></a>')
        else:
            out.append(f"<code>{html.escape(code)}</code>")
        pos = m.end()
    out.append(_inline_plain(text[pos:]))
    return "".join(out)


def _inline_plain(t: str) -> str:
    keep: list[str] = []

    def stash(s: str) -> str:
        keep.append(s)
        return f"\x00{len(keep) - 1}\x00"

    def md_link(m):
        label, target = m.group(1), m.group(2).strip()
        return stash(f'<a href="{html.escape(link_for(target))}" target="_blank" rel="noopener">{html.escape(label)}</a>')

    t = _INLINE_LINK.sub(md_link, t)
    t = _BARE_URL.sub(lambda m: stash(f'<a href="{html.escape(m.group(0))}" target="_blank" rel="noopener">{html.escape(m.group(0))}</a>'), t)
    t = _BARE_PATH.sub(lambda m: stash(f'<a href="{html.escape(path_href(m.group(1)))}" target="_blank" rel="noopener">{html.escape(m.group(1))}</a>'), t)
    t = html.escape(t, quote=False)
    t = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", t)
    return re.sub(r"\x00(\d+)\x00", lambda m: keep[int(m.group(1))], t)


def _cells(line: str) -> list[str]:
    s = line.strip()
    if s.startswith("|"):
        s = s[1:]
    if s.endswith("|"):
        s = s[:-1]
    return [c.strip() for c in s.split("|")]


def render_md(src) -> str:
    """markdown-lite: lines, paragraphs (blank line), '- ' bullets, '> ' quotes, ``` code, '|' tables, links."""
    if src is None:
        return ""
    lines = src if isinstance(src, list) else str(src).split("\n")
    lines = [str(x) for x in lines]
    blocks, i = [], 0
    para: list[str] = []

    def flush():
        if para:
            blocks.append("<p>" + "<br>".join(inline(x) for x in para) + "</p>")
            para.clear()

    while i < len(lines):
        ln = lines[i].rstrip()
        if ln.strip().startswith("```"):
            flush()
            j, code = i + 1, []
            while j < len(lines) and not lines[j].strip().startswith("```"):
                code.append(lines[j])
                j += 1
            blocks.append("<pre>" + html.escape("\n".join(code)) + "</pre>")
            i = j + 1
            continue
        if ln.strip().startswith("|"):
            flush()
            rows = []
            while i < len(lines) and lines[i].strip().startswith("|"):
                rows.append(lines[i])
                i += 1
            rows = [r for r in rows if not (re.fullmatch(r"\s*\|?[\s:|-]+\|?\s*", r) and "---" in r)]
            if rows:
                head, body = _cells(rows[0]), [_cells(r) for r in rows[1:]]
                th = "".join(f"<th>{inline(c)}</th>" for c in head)
                trs = "".join("<tr>" + "".join(
                    f'<td{" class=num" if _NUM.match(c) and c.strip() else ""}>{inline(c)}</td>' for c in r) + "</tr>"
                    for r in body)
                blocks.append(f'<div class="tablewrap"><table><thead><tr>{th}</tr></thead><tbody>{trs}</tbody></table></div>')
            continue
        if re.match(r"^\s*[-*]\s+", ln):
            flush()
            items = []
            while i < len(lines) and re.match(r"^\s*[-*]\s+", lines[i]):
                items.append(re.sub(r"^\s*[-*]\s+", "", lines[i].rstrip()))
                i += 1
            blocks.append("<ul>" + "".join(f"<li>{inline(x)}</li>" for x in items) + "</ul>")
            continue
        if ln.startswith(">"):
            flush()
            q = []
            while i < len(lines) and lines[i].startswith(">"):
                q.append(re.sub(r"^>\s?", "", lines[i].rstrip()))
                i += 1
            blocks.append("<blockquote>" + "<br>".join(inline(x) for x in q) + "</blockquote>")
            continue
        if not ln.strip():
            flush()
        else:
            para.append(ln)
        i += 1
    flush()
    return "\n".join(blocks)


# ---------------------------------------------------------------- build

QID = re.compile(r"^(?:r\d+-)?Q\d+[a-z]?$")
CARRIED = re.compile(r"^r(\d+)-Q\d+[a-z]?$")


def items_hash(items: list[dict]) -> str:
    canon = [{"qid": i["qid"], "title": i["title"], "question": i["question"],
              "options": [[o.get("key"), o.get("label")] for o in i.get("options") or []]} for i in items]
    return hashlib.sha256(json.dumps(canon, sort_keys=True, ensure_ascii=False).encode("utf-8")).hexdigest()[:16]


# What sends the reader to "Explain" instead of an answer: codes and lists standing in for facts.
ONE_PASS_FLAGS = [
    (r"\b(item|row|step|point|no\.?)\s*#?\d+\s+(of|on|in)\s+(the|my|your|this|that)\b", "points at a list instead of giving the facts"),
    (r"\b(see|as)\s+(above|below|before|earlier)\b|\bas (discussed|mentioned|planned)\b", "points elsewhere instead of giving the facts"),
    (r"^\s*\[[A-Z]{1,3}\d+\]", "a code standing in for a title"),
    (r"(?<![\w/.`])[A-Z][A-Z0-9]*_[A-Z0-9_]{2,}(?![\w`])", "an internal name: say in half a line what it is and does"),
    (r"\b(two|three|four|five|six|seven|eight|nine|ten|\d+)\s+(\S+\s+){0,6}?questions\b", "several questions in one card: one card each"),
    (r"\b\d+\s*,\s*\d+(\s*,\s*\d+)*\s+(yes|no)\b", "answers by number to a list the card doesn't show: one card each"),
    (r"\bthe\s+(run|session|plan|agent)'?s\s+recommendation\b", "points at a recommendation instead of stating it"),
    (r"\.(md|txt|html?|xlsx|csv|pdf|json)\b[^\n]{0,25}\bsection\b|\bsection\s+\d+\s+of\b", "points at a document instead of giving the facts"),
    (r"\bQ\d+\s*[-\u2013]\s*Q?\d+\b", "a range of questions the card doesn't list: list them, or a group (Q38a, Q38b)"),
]
# A question whose honest answer is 'yes, no' asks two things.
TWO_DECISIONS = [
    r"\b(yes|no)\b\s*[,;/]\s*\b(yes|no)\b",                                   # "Q7 yes, Q8 no" / "yes, no"
    r"\bQ\d+[a-z]?\s+(yes|no)\b.{0,40}\bQ\d+[a-z]?\s+(yes|no)\b",            # verdicts for several Q ids at once
    r",?\s+and\s+(should|shall|can|do|may|will)\s+(i|we)\b[^?]*\?",          # "...tonight, and should I also ...?"
    r"\band\s+also\b[^?]*\?",                                                  # "X and also Y?"
]
# an option's consequence must say what happens (not "as proposed", "it does not happen")
GENERIC_CONS = re.compile(r"^\s*(as (proposed|recommended|planned|above|discussed)|it does not happen|it doesn'?t happen|"
                          r"no change|n/?a|see (above|below)|same as (above|before))\b", re.I)
GENERIC_Q = re.compile(r"^\s*(ok|okay)?\s*(to\s+)?(go ahead|proceed|approve|confirm)\s*\??\s*$"
                       r"|:\s*(ok|okay)\s+as\s+(built|is)\s*\??\s*$|^\s*(ok|okay)\s*\??\s*$", re.I)
_SIM_STOP = set("""a an the and or but if then of to in on at by for with from as is are was were be been it its this that
these those do does did have has had i you we they me him us them my your our their what which who when where why how all
any each more most other some no not only same so than too can will just should now would could may also into over again
about yes ok user claude go get one two""".split())


def _sim_words(text: str) -> set[str]:
    return {w for w in re.findall(r"[a-z0-9][a-z0-9'#.-]*", str(text or "").lower()) if len(w) > 2 and w not in _SIM_STOP}


def _norm_title(t) -> str:
    return " ".join(str(t or "").split()).lower()


def same_ask(a: dict, b: dict) -> bool:
    """Two cards ask the same thing: the same title (3+ words), or 70% of the words of title + question in common (4+
    words each)."""
    ta, tb = _norm_title(a.get("title")), _norm_title(b.get("title"))
    if ta and ta == tb and len(ta.split()) >= 3:
        return True
    wa = _sim_words(f"{a.get('title', '')} {a.get('question', '')}")
    wb = _sim_words(f"{b.get('title', '')} {b.get('question', '')}")
    return len(wa) >= 4 and len(wb) >= 4 and len(wa & wb) / len(wa | wb) >= 0.7


def sibling_asks(st: dict, ctx: dict, items: list[dict], hours: float = 18) -> list[str]:
    """Warnings for new cards another session already asks (open page) or the user already answered, in the last `hours`:
    two sessions asking the same thing can get two different answers, and each would act on its own."""
    since = dt.datetime.now().astimezone() - dt.timedelta(hours=hours)
    who_answers = owner(st)
    latest: dict = {}                         # (session, key) -> (state, round, item): the newest page a card is on
    for f in Path(st["state_dir"]).glob("*.json"):
        if f.stem == ctx.get("session_id"):
            continue
        try:
            s = json.loads(f.read_text(encoding="utf-8"))
        except Exception:
            continue
        if not isinstance(s, dict) or "rounds" not in s:
            continue
        for r in s.get("rounds") or []:
            try:
                if dt.datetime.fromisoformat(r["created"]) < since:
                    continue
            except Exception:
                continue
            for it in r.get("items") or []:
                latest[(f.stem, it["key"])] = (s, r, it)
    out, used = [], set()
    for n, it in enumerate(items, 1):
        if CARRIED.match(str(it.get("id") or "")) or it.get("_from"):
            continue
        tag = it.get("id") or f"item {n}"
        for (sid, key), (s, r, old) in latest.items():
            if (sid, key) in used or not same_ask(it, old):
                continue
            ans = (s.get("answers") or {}).get(key) or {}
            who = s.get("session_name") or sid[:8]
            if ans.get("status") == "answered":
                when = ans.get("at") or ""
                try:
                    when = clock(dt.datetime.fromisoformat(when))
                except Exception:
                    pass
                out.append(f"{tag}: {who} asked this already ({r['id']} {old['qid']}, '{old.get('title', '')}') and "
                           f"{who_answers} answered at {when}: '{str(ans.get('answer', ''))[:100]}'. Act on that answer; if the "
                           "facts changed, say so on this card and build with --ok-warnings (the later answer is the one that counts)")
            elif ans.get("status") in (None, "later") and not r.get("superseded_by"):
                out.append(f"{tag}: {who}'s open page {r['id']} asks this too ({old['qid']}, '{old.get('title', '')}'): "
                           f"take it over (`replaces: {r['id']}:{old['qid']}` on this card and `SUPERSEDES {r['id']}`) "
                           "instead of asking twice")
            else:
                continue
            used.add((sid, key))
            break
    return out


# The plain-text spec: a session writes formatted text and this script makes the page. Cheaper to write than JSON and
# nothing to escape:
#   TITLE <page title>                (optional)
#   SUMMARY / FYI                     then "- " lines
#   Q <title>                         starts a card; then, in any order:
#     group: <name> | multi           a series (Q38a, Q38b) | a pick-any card
#     a) <label> -- <consequence>     an option; "b*)" marks the recommendation (= the default at the sunset)
#     ? <the question>                the question
#     default: <answer>               a free-text card's default at the sunset
#     waits                           cannot be undone: no default, it waits for an answer
#     anything else                   the card's context (markdown-lite)
#   DROP <id> <id> ...                carried ids not to ask again
#   SUNSET HH:MM | +MIN               when the cards nobody answered take their default
_OPT = re.compile(r"^\s*([a-z])(\*)?\)\s+(.+?)(?:\s+(?:--|\u2014)\s+(.*))?\s*$")


def _keyword_is_context(head: str, in_card: bool) -> bool:
    """Inside a card, a line starting TITLE / DROP / SUNSET / SUPERSEDES is the card's context unless what follows is
    what that command takes (card keys / a time / page ids); TITLE belongs at the top (a line like
    "DROP TABLE is what it runs" must not end the card)."""
    if not in_card:
        return False
    words = [x for x in re.split(r"[\s,]+", head.split(None, 1)[1] if " " in head else "") if x]
    if re.match(r"^TITLE\s+", head):
        return True
    if re.match(r"^DROP\b", head):
        return not words or not all(CARRIED.match(w) or re.match(r"^ask_\S+:Q\d+[a-z]?$", w) for w in words)
    if re.match(r"^SUPERSEDES\b", head):
        return not words or not all(w.startswith("ask_") for w in words)
    if re.match(r"^SUNSET\s+\S", head):
        try:
            parse_clock(head[7:].strip())
            return False
        except ValueError:
            return True
    return False


def is_summary(x: dict | None) -> bool:
    """A summary page (its spec or its round): what a session did, decided and took the user's words to mean. Its
    comment areas ("note" cards) wait for nobody; its Q cards are ordinary questions."""
    return (x or {}).get("kind") == "summary"


def parse_text_spec(text: str) -> dict:
    spec: dict = {"summary": [], "items": [], "fyi": []}
    where, card = None, None
    for raw in text.splitlines():
        line = raw.rstrip()
        head = line.strip()
        if _keyword_is_context(head, where == "card" and card is not None):
            card["context"].append(line)
            continue
        if re.match(r"^KIND\s+summary$", head, re.I) and not spec["items"]:
            spec["kind"] = "summary"                     # a summary page (the summarize-ask skill): NOTE = a comment area
            continue
        if re.match(r"^TITLE\s+", head):
            spec["title"] = head[6:].strip()
            continue
        if head in ("SUMMARY", "FYI"):
            where, card = head.lower(), None
            continue
        if re.match(r"^SUPERSEDES\b", head):
            spec.setdefault("supersedes", []).extend(x for x in re.split(r"[\s,]+", head[10:].strip()) if x)
            where, card = None, None
            continue
        if re.match(r"^DROP\b", head):
            spec.setdefault("drop", []).extend(re.split(r"[\s,]+", head[4:].strip()))
            where, card = None, None
            continue
        if re.match(r"^SUNSET\s+\S", head):
            spec["sunset"] = head[7:].strip()
            where, card = None, None
            continue
        m = re.match(r"^NOTE\s+(.+)$", head) if is_summary(spec) else None
        if m:
            card = {"note": True, "title": m.group(1).strip(), "context": [], "options": [], "recommend": None, "question": ""}
            spec["items"].append(card)
            where = "card"
            continue
        m = re.match(r"^Q\s+(.+)$", head)
        if m:
            card = {"title": m.group(1).strip(), "context": [], "options": [], "recommend": None, "question": ""}
            spec["items"].append(card)
            where = "card"
            continue
        if where in ("summary", "fyi"):
            if head:
                spec[where].append(re.sub(r"^[-*]\s+", "", head))
            continue
        if where != "card" or card is None:
            continue
        if card.get("note"):                             # a comment area is text: no options, no question
            if head.lower() == "plain":
                card["plain"] = True                     # the box alone, no buttons
            else:
                card["context"].append(line)
            continue
        rp = re.match(r"^replaces:\s*(.+)$", head, re.I)
        if rp:
            card.setdefault("replaces", []).extend(x for x in re.split(r"[\s,]+", rp.group(1).strip()) if x)
            continue
        g = re.match(r"^group:\s*(.+)$", head, re.I)
        df = re.match(r"^default:\s*(.+)$", head, re.I)
        o = _OPT.match(line)
        if g:
            card["group"] = g.group(1).strip()
        elif df:
            card["default"] = df.group(1).strip()
            card["_default_line"] = (len(card["context"]), line)
        elif head.lower() == "multi":
            card["multi"] = True
        elif head.lower() == "waits":
            card["waits"] = True
        elif head.startswith("? "):
            card["question"] = head[2:].strip()
        elif o:
            card["options"].append({"key": o.group(1), "label": o.group(3).strip(), "consequence": (o.group(4) or "").strip()})
            if o.group(2):
                card["recommend"] = o.group(1)
        else:
            card["context"].append(line)
    for c in spec["items"]:
        pos, dline = c.pop("_default_line", (None, None))
        if dline is not None and c["options"] and str(c.get("default")) not in [o["key"] for o in c["options"]]:
            # a context line that happens to start "Default:" on a card with options: it stays context (the star is
            # that card's default)
            c.pop("default", None)
            c["context"].insert(pos, dline)
        while c["context"] and not c["context"][-1].strip():
            c["context"].pop()
        while c["context"] and not c["context"][0].strip():
            c["context"].pop(0)
    return spec


def validate_spec(spec: dict, sunset: bool = False) -> tuple[list[str], list[str]]:
    errs, warns = [], []
    items = spec.get("items") or []
    if not items:
        errs.append("no items: a page needs at least one question or decision")
    groups_seen: set[str] = set()
    for n, it in enumerate(items, 1):
        tag = it.get("id") or f"item {n}"
        if it.get("note"):
            if not is_summary(spec):
                errs.append(f"{tag}: a comment area (note) belongs on a summary page: put KIND summary on the first line")
            if not str(it.get("title") or "").strip():
                errs.append(f"{tag}: no title")
            ctx = it.get("context")
            if not ("\n".join(ctx) if isinstance(ctx, list) else str(ctx or "")).strip():
                errs.append(f"{tag}: the comment area says nothing: write what was done or decided")
            continue
        # a card nobody answers by the sunset takes its default - the starred option, or a free-text
        # card's "default:" - unless it cannot be undone ("waits")
        dflt = str(it.get("default") or "").strip()
        has_opts = bool(it.get("options"))
        if has_opts and dflt and dflt != str(it.get("recommend") or ""):
            errs.append(f"{tag}: a card with options takes its default from the starred option (b*)); "
                        f"'default: {dflt[:30]}' is for a free-text card")
        if sunset and not it.get("waits") and not CARRIED.match(str(it.get("id") or "")):
            if has_opts and it.get("recommend") in (None, ""):
                errs.append(f"{tag}: the page has a sunset and this card has no default: star the option taken when "
                            "nobody answers (b*)), or mark it 'waits' if it cannot be undone")
            elif not has_opts and not dflt:
                errs.append(f"{tag}: the page has a sunset and this free-text card has no default: add "
                            "'default: <the answer taken when nobody answers>', or mark it 'waits' if it cannot be undone")
        title = (it.get("title") or "").strip()
        if not title:
            errs.append(f"{tag}: no title")
        elif title.endswith(("…", "...")):
            errs.append(f"{tag}: the title is cut off ('{title[-20:]}'): give the whole title - titles wrap on the page, "
                        "never cut one short")
        q = (it.get("question") or "").strip()
        if not q:
            errs.append(f"{tag}: no question - the card ends with the question asked plainly")
        elif not q.endswith("?"):
            warns.append(f"{tag}: the question does not end with '?': {q[:60]}")
        opts = it.get("options") or []
        keys = [str(o.get("key", "")) for o in opts]
        if len(set(keys)) != len(keys) or any(not k for k in keys):
            errs.append(f"{tag}: option keys must be present and unique")
        for o in opts:
            if not (o.get("label") or "").strip():
                errs.append(f"{tag}: option {o.get('key')} has no label")
            if not (o.get("consequence") or "").strip():
                warns.append(f"{tag}: option {o.get('key')} has no consequence line")
            elif GENERIC_CONS.search(o.get("consequence") or ""):
                warns.append(f"{tag}: one pass - option {o.get('key')}'s consequence doesn't say what happens: "
                             f"'{o.get('consequence')[:40]}'")
        rec = it.get("recommend")
        if rec not in (None, "") and str(rec) not in keys:
            errs.append(f"{tag}: recommend '{rec}' is not one of the option keys {keys}")
        if opts and rec in (None, ""):
            warns.append(f"{tag}: no recommendation marked")
        ctx = it.get("context")
        ctx_text = "\n".join(ctx) if isinstance(ctx, list) else str(ctx or "")
        if not ctx_text.strip():
            warns.append(f"{tag}: no context - the card must carry the facts needed to decide it")
        # the page is answered in one pass: flag what makes the reader press Explain
        blob = "\n".join([title, ctx_text, q] + [f"{o.get('label', '')} - {o.get('consequence', '')}" for o in opts])
        for rx, why in ONE_PASS_FLAGS:
            m = re.search(rx, blob, re.I | re.M)
            if m:
                warns.append(f"{tag}: one pass - {why}: '{m.group(0).strip()[:40]}'")
        if q.count("?") >= 2:
            warns.append(f"{tag}: one pass - two questions in one: one decision per question (or a group Q38a, Q38b)")
        for rx in TWO_DECISIONS:
            m = re.search(rx, blob, re.I)
            if m:
                warns.append(f"{tag}: one pass - the answer would be 'yes, no': one decision per question, split them "
                             f"or group them: '{m.group(0).strip()[:40]}'")
                break
        if q and GENERIC_Q.search(q):
            warns.append(f"{tag}: one pass - the question doesn't say what is being decided: '{q[:50]}'")
        g = str(it.get("group") or "").strip()
        follower = bool(g) and g in groups_seen
        if g:
            groups_seen.add(g)
        if len(ctx_text.strip()) < 80 and (it.get("options") or []) and it.get("source") != "picker" and not follower:
            warns.append(f"{tag}: one pass - {len(ctx_text.strip())} chars of context: what is it, why now, what does each option do?")
    for line in spec.get("summary") or []:
        if str(line).rstrip().endswith("?"):
            warns.append(f"summary line ends with '?': questions belong in their own card: {str(line)[:60]}")
    return errs, warns


def open_items(state: dict, rnd: dict) -> list[dict]:
    """Items of a round whose answer is missing or 'later' (carried forward)."""
    out = []
    for it in rnd["items"]:
        if it.get("note"):                    # a comment area is never asked again
            continue
        a = state["answers"].get(it["key"])
        if not a or a.get("status") not in ("answered", "dropped"):
            out.append(it)
    return out


def make_id(ctx: dict, rnd: int) -> str:
    stamp = dt.datetime.now().strftime("%m%d-%H%M")
    return f"ask_{ctx['session_name']}_{ctx['session_id'][:8]}_r{rnd}_{stamp}_{secrets.token_hex(2)}"


# how the printed command lines start: python3 exists under that name on a Mac and Linux, often not on Windows
PY = "python" if sys.platform == "win32" else "python3"


def who_args(a) -> str:
    """The --session-id / --account / --session-name this run was given, for the `wait` line it prints (a session whose id
    is in the environment needs none)."""
    out = ""
    for flag, v in (("--session-id", getattr(a, "session_id", None)), ("--account", getattr(a, "account", None)),
                    ("--session-name", getattr(a, "session_name", None))):
        if v:
            out += f' {flag} "{v}"'
    return out


def state_writable(st: dict) -> bool:
    """False inside a command sandbox that hides the state folder: a page built there would never reach the deck."""
    d = Path(st["state_dir"])
    probe = d / f".probe-{os.getpid()}"
    try:
        d.mkdir(parents=True, exist_ok=True)
        probe.write_bytes(b"")
        probe.unlink()
        return True
    except OSError:
        return False


def cmd_build(a) -> int:
    st = load_settings()
    ctx = session_context(a)
    if in_deck() and not st.get("deck_use_pages", True) and not a.force:
        print("not built: the deck's setting is no ask pages - ask in the terminal (context first, the question last). "
              "--force builds it anyway (only when the user asked for a page).")
        return 5
    if in_deck() and a.background and not st.get("deck_background", True) and not a.force:
        print("not built: the deck's setting keeps terminal questions off its asks tile - the terminal ask is all")
        return 0
    if a.background and "KIND summary" in Path(a.spec).read_text(encoding="utf-8-sig")[:200]:
        print("error: a summary page is not a terminal question's copy: build it without --background")
        return 1
    raw = Path(a.spec).read_text(encoding="utf-8-sig")
    spec = json.loads(raw) if raw.lstrip().startswith("{") else parse_text_spec(raw)
    sunset_given = (getattr(a, "sunset", None) or str(spec.get("sunset") or "")).strip()
    sunset_at = None
    if sunset_given:
        try:
            sunset_at = parse_clock(sunset_given)
        except ValueError as e:
            print(f"error: sunset {sunset_given}: {e}")
            return 1
        if sunset_at <= dt.datetime.now().astimezone():
            print(f"error: the sunset {sunset_given} ({clock(sunset_at)}) has passed - give a time ahead (SUNSET +30, "
                  "SUNSET 17:30)")
            return 1
    summary = is_summary(spec)
    if summary and sunset_at:
        print("error: a summary page has no sunset: nothing on it waits (ask what must be decided by a time on a page of its own)")
        return 1
    errs, warns = validate_spec(spec, sunset=bool(sunset_at))
    for w in warns:
        print("warning:", w)
    flagged = [w for w in warns if "one pass" in w] + errs
    if flagged and not getattr(a, "check", False):
        log_feedback("build-flags", session=ctx.get("session_name"), session_id=ctx.get("session_id", "")[:8],
                     items=len(spec.get("items") or []), refused=bool(errs), flags=flagged[:60])
    if errs:
        for e in errs:
            print("error:", e)
        return 1
    state = load_state(st, ctx)
    rnd_no = len(state["rounds"]) + 1

    # A newer page pushes the older ones out without losing what was typed on them. A new card may REPLACE an older one -
    # this session's (`r1-Q5`) or any session's (`<page id>:Q5`) - and `supersedes` pushes whole pages of other sessions
    # out. What was typed on the old card is carried to the new one (the page imports it), and answers sent to an old page
    # reach the new one (read).
    supersede_ids = [str(x).strip() for x in (spec.get("supersedes") or []) if str(x).strip()]
    for it in spec["items"]:
        refs = it.get("replaces") or []
        refs = [refs] if isinstance(refs, str) else list(refs)
        it["_from"] = []
        for ref in refs:
            ref = str(ref).strip()
            if ":" in ref:
                pid, oq = ref.split(":", 1)
                own = next((r for r in state["rounds"] if r["id"] == pid), None)
                if own:
                    old = next((i for i in own["items"] if i["qid"] == oq), None)
                    if old:
                        it["_from"].append((pid, oq, old["key"]))
                    else:   # a ref to no card: every later ref may be shifted too
                        print(f"error: replaces {ref}: {pid} has no card {oq}; its cards: "
                              + ", ".join(f"{i['qid']} ({i.get('title', '')})" for i in own["items"]))
                        return 1
                elif find_round_any(st, pid):
                    it["_from"].append((pid, oq, None))
                    if pid not in supersede_ids:
                        supersede_ids.append(pid)
            else:
                own = next((r for r in reversed(state["rounds"]) if any(i["key"] == ref for i in r["items"])), None)
                if own:
                    old = next(i for i in own["items"] if i["key"] == ref)
                    it["_from"].append((own["id"], old["qid"], ref))
                else:
                    have = ", ".join(f"{i['key']} ({i.get('title', '')})" for r in state["rounds"] for i in r["items"])
                    print(f"error: replaces {ref}: no card of this session has that key (a grouped card carries its "
                          f"letter: r1-Q3a; never count cards); this session's cards: {have}")
                    return 1
    # a SHIFTED map: the old card a ref names has another title, and another old
    # card has this card's title - almost surely a miscount; refused unless --force-replaces
    norm = lambda t: " ".join(str(t or "").split()).lower()
    for it in spec["items"]:
        for (pid, oq, _k) in it.get("_from", []):
            own = next((r for r in state["rounds"] if r["id"] == pid), None)
            old = own and next((i for i in own["items"] if i["qid"] == oq), None)
            if not old or norm(it.get("title")) == norm(old.get("title")) or getattr(a, "force_replaces", False):
                continue
            twin = next((i for i in own["items"] if i is not old and norm(i.get("title")) == norm(it.get("title"))), None)
            if twin:
                print(f"error: '{it.get('title')}' replaces {pid}:{oq} ('{old.get('title')}'), but {twin['key']} has that "
                      f"title: did you mean replaces: {twin['key']}? (--force-replaces keeps it as written)")
                return 1
    for pid in supersede_ids:
        if not find_round_any(st, pid):
            print(f"error: supersedes {pid}: no such page")
            return 1

    # A fresh page nobody has touched, rebuilt by its own session, is REPLACED card for card, not carried next to its
    # rewritten copies. Untouched = still open, never read, nothing answered, no drafts in the deck, younger than
    # rebuild_window_minutes.
    drafts = deck_drafts()
    drop_keys = {str(k) for k in (spec.get("drop") or [])}
    window = float(st.get("rebuild_window_minutes", 15) or 0)
    now_t = dt.datetime.now().astimezone()

    def _untouched(r: dict) -> bool:
        try:
            age = (now_t - dt.datetime.fromisoformat(r["created"])).total_seconds()
        except Exception:
            return False
        return (r.get("status") == "open" and not r.get("read_at") and not r.get("superseded_by")
                and age <= window * 60 and not (drafts.get(r["id"]) or {}).get("drafted")
                and not any(state["answers"].get(i["key"]) for i in r["items"]))
    fresh = [r for r in state["rounds"] if window and _untouched(r) and is_summary(r) == summary]
    taken = {k for it in spec["items"] for (_p, _q, k) in it.get("_from", []) if k}
    rebuilt: list[tuple[dict, dict]] = []
    for it in spec["items"]:
        if CARRIED.match(str(it.get("id") or "")) or it.get("_from"):
            continue
        for r in fresh:
            old = next((o for o in r["items"] if o["key"] not in taken and o["key"] not in drop_keys
                        and (norm(o.get("title")) == norm(it.get("title"))
                             or (norm(it.get("question")) and norm(o.get("question")) == norm(it.get("question"))))), None)
            if old:
                it["_from"].append((r["id"], old["qid"], old["key"]))
                taken.add(old["key"])
                rebuilt.append((r, old))
                break

    # Another session already asks this (an open page) or the user already answered it there.
    sib = [] if a.source == "picker" else sibling_asks(st, ctx, [i for i in spec["items"] if not i.get("note")])
    for w in sib:
        print("warning:", w)
    # Build once: no page while anything warns. The session fixes the spec and builds again; nothing was made, nothing
    # pushed out. A page built by a hook (--source picker) cannot rewrite its spec, so it is not held.
    blocking = (warns + sib) if a.source != "picker" else []
    if getattr(a, "check", False):
        print(f"check: {len(blocking)} warning(s) - fix the spec, then build" if blocking else "check: clean - build it")
        return 3 if blocking else 0
    # ASK_PAGE_OK_WARNINGS=1: test harnesses whose fixtures warn on purpose (the deck's gen-askcards.js)
    if blocking and not getattr(a, "ok_warnings", False) and os.environ.get("ASK_PAGE_OK_WARNINGS") != "1":
        print(f"not built: {len(blocking)} warning(s) above. Fix the spec and build again (no page was made, nothing "
              "was pushed out); for a warning that is wrong for this card, build with --ok-warnings")
        return 3

    # drop: carried ids the session says no longer matter
    for key in spec.get("drop") or []:
        state["answers"][key] = {"status": "dropped", "answer": "(dropped by the session)", "choice": None,
                                 "via": "session", "id": None, "at": now_iso()}

    new_items, spec_carried = [], []
    for it in spec["items"]:
        (spec_carried if CARRIED.match(str(it.get("id") or "")) else new_items).append(it)
    # a related SERIES of asks is collated and shares one number - Q38a, Q38b, ... - and the first (a)
    # carries the longer explanation that applies to the ones below it. Same "group" in the spec = one series.
    gkey = lambda x: str(x.get("group") or "").strip()
    collated, seen = [], set()
    for it in new_items:
        g = gkey(it)
        if g and g in seen:
            continue
        if g:
            seen.add(g)
            collated += [x for x in new_items if gkey(x) == g]
        else:
            collated.append(it)
    items, i, n, c = [], 0, 0, 0
    while i < len(collated):
        if collated[i].get("note"):
            c += 1
            items.append({**collated[i], "qid": f"C{c}", "key": f"r{rnd_no}-C{c}", "first_round": rnd_no})
            i += 1
            continue
        g = gkey(collated[i])
        members = [x for x in collated[i:] if gkey(x) == g] if g else [collated[i]]
        n += 1
        if len(members) == 1:
            items.append({**members[0], "qid": f"Q{n}", "key": f"r{rnd_no}-Q{n}", "first_round": rnd_no})
        else:
            for j, it in enumerate(members):
                L = "abcdefghijklmnopqrstuvwxyz"[j]
                items.append({**it, "qid": f"Q{n}{L}", "key": f"r{rnd_no}-Q{n}{L}", "first_round": rnd_no, "group": g,
                              "group_lead": f"Q{n}a", "group_pos": j, "group_size": len(members)})
        i += len(members)
    if summary and not (st.get("_deck") or {}).get("summaries"):
        # a host with no Dismiss button (a browser, a Flight Deck before 0.9.20): one click that says "read"
        items.append({"note": True, "seen": True, "title": SEEN_TITLE, "context": [SEEN_TEXT], "recommend": None, "question": "",
                      "options": [{"key": "a", "label": "Read, nothing to add", "consequence": "it closes; the session does nothing"}],
                      "qid": f"C{c + 1}", "key": f"r{rnd_no}-C{c + 1}", "first_round": rnd_no})
    have = {str(i.get("id")) for i in spec_carried}
    carried = [{**it, "qid": it["id"], "key": it["id"], "first_round": int(CARRIED.match(it["id"]).group(1))}
               for it in spec_carried]
    prev = state["rounds"][-1] if state["rounds"] else None
    replaced_keys = {k for it in spec["items"] for (_p, _q, k) in it.get("_from", []) if k}
    inherits: dict = {}
    pushed = []                               # this session's earlier pages this one pushes out
    if not a.no_carry:
        # every earlier page still waiting is pushed out, its open items carried in (not only the last one)
        seen_keys = set(have) | replaced_keys
        for r in state["rounds"]:
            if r.get("status") not in ("open", "partial") and r is not prev:
                continue
            # a summary and a page of questions stand side by side: a summary replaces only an earlier summary, and
            # an unread summary is not pushed out by questions
            if is_summary(r) != summary and (summary or r.get("status") == "open"):
                continue
            if r.get("status") == "superseded":
                continue
            took = False
            for it in open_items(state, r):
                if it["key"] in seen_keys or state["answers"].get(it["key"], {}).get("status") == "dropped":
                    continue
                seen_keys.add(it["key"])
                inherits.setdefault(r["id"], {})[it["qid"]] = it["key"]
                carried.append({k: v for k, v in it.items()})
                took = True
            if took or r.get("status") in ("open", "partial"):
                pushed.append(r)
    for it in carried:
        it["qid"] = it["key"]                 # carried items keep their first-round id: r1-Q3
    items += carried
    for it in items:                          # a replaced card's drafts and answers go to its replacement
        for (pid, oq, okey) in it.pop("_from", []) or []:
            inherits.setdefault(pid, {})[oq] = it["qid"]
            if okey:
                state["answers"][okey] = {"status": "dropped", "answer": f"(replaced by {it['key']})", "choice": None,
                                          "via": "session", "id": None, "at": now_iso()}
                own = next((r for r in state["rounds"] if r["id"] == pid), None)
                if own and own not in pushed and own.get("status") in ("open", "partial"):
                    pushed.append(own)
    # Never push out a page the user is in the middle of: the deck keeps unsent answers per page and drops them once a
    # page stops waiting. Read its drafts file (read-only) and refuse; they press Done first. A deck that MOVES them onto
    # the replacing page's cards (deck.json migrates_drafts) needs no refusal: a note.
    drafts = deck_drafts()
    busy = [(r["id"], drafts[r["id"]].get("drafted")) for r in pushed if (drafts.get(r["id"]) or {}).get("drafted")]
    busy += [(pid, drafts[pid].get("drafted")) for pid in supersede_ids if (drafts.get(pid) or {}).get("drafted")]
    if busy and (st.get("_deck") or {}).get("migrates_drafts") and not a.force:
        # it moves them only onto cards that take the old ones over (inherits): any answered card left behind is lost
        orphans = []
        for pid, n in busy:
            ds = (drafts.get(pid) or {}).get("state") or {}
            had = [q for q, v in ds.items() if isinstance(v, dict) and (v.get("pick") or str(v.get("text") or "").strip() or v.get("later"))]
            left = [q for q in had if q not in inherits.get(pid, {})] if ds else ["(cards not known)"]
            if left:
                orphans.append((pid, left))
            else:
                print(f"note: {n} unsent answer(s) on {pid} in the deck; the deck moves them onto this "
                      "page's cards (the ones that replace them) and saves the old page as it was, a DRAFT copy: "
                      f"`ask_page.py drafts {pid}` shows what was in progress.")
        if orphans:
            for pid, left in orphans:
                print(f"refused: there are unsent answers on {', '.join(left)} of {pid} in the deck that no card on this page "
                      f"takes over, so they would be lost. Re-ask each one (`replaces: {pid}:<Qn>` on a card), or wait for "
                      "Done on that page.")
            print("--force only when the user says so.")
            return 6
        busy = []
    if busy and not a.force:
        for pid, n in busy:
            print(f"refused: {n} unsent answer(s) on {pid} in the deck; this build would push that page out and the deck "
                  "would drop them.")
        print("Wait for Done (the answers arrive as the next message), or ask in ONE line for Done on that page first. "
              "--force only when the user says so.")
        return 6
    limit, why = effective_threshold(st)
    if len(items) <= limit and not a.background and not summary:
        print(f"note: {len(items)} item(s) - at or under the threshold ({limit}, {why}); terminal text is fine too")

    page_id = make_id(ctx, rnd_no)
    day = dt.datetime.now().strftime("%Y-%m-%d")
    out_dir = Path(st["pages_dir"]) / day
    page_path = out_dir / f"{page_id}.html"
    clean = [{"qid": i["qid"], "key": i["key"], "first_round": i["first_round"], "title": i["title"].strip(),
              "context": i.get("context"), "options": i.get("options") or [], "recommend": i.get("recommend"),
              "question": ("" if i.get("note") else i["question"]).strip(), "multi": bool(i.get("multi")),
              **({k: True for k in ("note", "plain", "seen") if i.get(k)}),
              **({k: i[k] for k in ("group", "group_lead", "group_pos", "group_size")} if i.get("group_size") else {}),
              # the sunset's default: the star on a card with options, "default:" on a free-text one; none on "waits"
              "default": card_default(i), "waits": bool(i.get("waits"))}
             for i in items]
    if sunset_at:
        for i in clean:
            if i["first_round"] != rnd_no and not i["waits"] and i["default"] is None:
                print(f"warning: {i['qid']} (carried) has no default: it stays open at the sunset - rewrite it with a star "
                      f"(replaces: {i['key']}), or mark it 'waits'")
    rnd = {"round": rnd_no, "id": page_id, "page": str(page_path), "created": now_iso(),
           "title": spec.get("title") or "", "items_hash": items_hash(clean), "items": clean,
           "summary": spec.get("summary") or [], "fyi": spec.get("fyi") or [],
           "status": "open", "answers_files": [], "read_at": None, "carried_into": None,
           **({"kind": "summary"} if summary else {}),
           "source": a.source, "background": bool(a.background), "inherits": inherits,
           "sunset": sunset_at.isoformat(timespec="seconds") if sunset_at else None}
    html_text = render_page(st, state, rnd)
    _atomic_write(page_path, html_text)
    state["rounds"].append(rnd)
    for r in pushed:
        r["carried_into"] = rnd_no
        r["superseded_by"] = page_id
    refresh_status(state)
    save_state(st, state)
    for r in pushed:                          # the old pages say so, and link here
        if r.get("page") and Path(r["page"]).parent.exists():
            _atomic_write(Path(r["page"]), render_page(st, state, r))
    for pid in supersede_ids:
        supersede_page(st, pid, page_id, note=f"replaced by {ctx['session_name']}'s round {rnd_no}")
    idx = write_index(st)
    # The printout stays in the session's context for the rest of the session, so it says only what the session acts on
    # (the id, the page, the watch command, the one line for the user). `id:` and `page:` are read by the deck's tests.
    if rebuilt:
        print(f"rebuilt: {', '.join(sorted({r['id'] for r, _o in rebuilt}))} (untouched) - "
              f"{', '.join(o['key'] for _r, o in rebuilt)} replaced by this page's cards of the same title or question")
    if pushed or supersede_ids:
        print(f"pushed out: {', '.join([r['id'] for r in pushed] + supersede_ids)}")
    print(f"id: {page_id}")
    print(f"page: {page_path}")
    print(f"items: {len(clean)} ({len(clean) - len(carried)} new, {len(carried)} carried: "
          f"{', '.join(i['qid'] for i in carried) or '-'})")
    opener = "none" if (a.no_open or a.background) else st.get("open_with", "default-browser")
    shown_by_deck = False
    # open_with "none" only keeps a browser shut: a running deck still draws the page (open_page returns "deck"
    # without opening anything), so the line to the user names the deck, not the file.
    setting_none = opener == "none" and not (a.no_open or a.background)
    deck_draws = bool(st.get("_deck") and st["_deck"].get("shows_pages", True))
    if opener != "none" or (setting_none and deck_draws):
        r = open_page(st, page_path, idx, ask=True)
        shown_by_deck = r["how"] == "deck"
        print("opened: in the Flight Deck" if shown_by_deck else f"opened: {r['how']}")
    elif a.background:
        print("not opened (--background): listed in the asks tile")
    elif a.no_open:
        print("not opened (--no-open): send the page file if the user is away from this computer")
    else:
        print("not opened (open_with is \"none\"): listed on claude-asks.html")
    cmd = os.environ.get("ASK_PAGE_COMMAND") or f'{PY} "{Path(__file__).resolve()}"{who_args(a)}'      # a wrapper names itself
    if not (summary and in_deck()):
        print(f"watch (in the background, every page its own): {cmd} wait {page_id}"
          + (f" - unanswered cards take their defaults at {clock(sunset_at)}" if sunset_at else ""))
    if summary:
        asks = len([i for i in clean if not i.get("note")])
        what = "A summary for you" + (f", with {asks} question{'' if asks == 1 else 's'}" if asks else ", nothing on it needs an answer")
        how = ("F7 on this tile, or the deck's asks tile" if shown_by_deck and in_deck()
               else f"in the Flight Deck's asks tile ({page_path})" if shown_by_deck else str(page_path))
        if in_deck():
            print("no watch needed: Done types one line here, Dismiss types nothing. End your turn")
        print(f"tell the user (one line): {what}: {how}. Comment where you like, or dismiss it.")
        return 0
    n = len(clean)
    sun = f" Sunset {clock(sunset_at)}: what is unanswered then takes its default." if sunset_at else ""
    if shown_by_deck and in_deck():
        print(f"tell {owner(st)} (one line): {n} questions for you: F7 on this tile, or the deck's asks tile - answer there and press Done, or paste the lines here.{sun}")
    elif shown_by_deck:
        print(f"tell {owner(st)} (one line): {n} questions for you in the Flight Deck's asks tile ({page_path}) - Done there, or paste the lines here.{sun}")
    else:
        print(f"tell {owner(st)} (one line): {n} questions for you: {page_path} - answer there, or paste the lines here.{sun}")
    return 0


# ---------------------------------------------------------------- sunset and defaults
# A question must not hold work up for ever: at the page's sunset the cards nobody answered take their default. Only an act
# that cannot be undone waits ("waits" on a card).

_PLUS = re.compile(r"^\+\s*(\d+(?:\.\d+)?)\s*(m|min|mins|minutes?|h|hrs?|hours?)?$", re.I)
_CLOCK = re.compile(r"^(\d{1,2}):(\d{2})\s*([ap]\.?\s*m\.?)?$", re.I)


def parse_clock(s: str, now: dt.datetime | None = None) -> dt.datetime:
    """'+15' / '+1h' (from now) or 'HH:MM' (24 h, or '12:40 PM') -> an aware local datetime. A clock time more than 12 h
    behind now is tomorrow's ('00:30' at 23:50); a nearer one is today's, so it may have passed."""
    now = now or dt.datetime.now().astimezone()
    t = (s or "").strip()
    m = _PLUS.match(t)
    if m:
        n, unit = float(m.group(1)), (m.group(2) or "m").lower()
        return now + (dt.timedelta(hours=n) if unit.startswith("h") else dt.timedelta(minutes=n))
    m = _CLOCK.match(t)
    if not m:
        raise ValueError("give HH:MM (24 h, or with AM/PM) or +MIN")
    h, mi, ap = int(m.group(1)), int(m.group(2)), re.sub(r"[.\s]", "", (m.group(3) or "").lower())
    if ap:
        if not 1 <= h <= 12:
            raise ValueError("an AM/PM hour is 1-12")
        h = h % 12 + (12 if ap == "pm" else 0)
    if h > 23 or mi > 59:
        raise ValueError("not a time of day")
    at = now.replace(hour=h, minute=mi, second=0, microsecond=0)
    if at < now - dt.timedelta(hours=12):
        at += dt.timedelta(days=1)
    return at


def _from_iso(s: str) -> dt.datetime:
    t = dt.datetime.fromisoformat(str(s))
    return t if t.tzinfo else t.astimezone()


def clock(t: dt.datetime) -> str:
    return t.strftime("%I:%M %p").lstrip("0")


def card_default(it: dict):
    """What a card takes at the sunset: its starred option's key, a free-text card's "default:" words, or None (no
    default, or a "waits" card that cannot be undone)."""
    if it.get("waits"):
        return None
    if it.get("options"):
        r = it.get("recommend")
        return None if r in (None, "") else str(r)
    d = str(it.get("default") or "").strip()
    return d or None


def sunset_banner(rnd: dict) -> str:
    s = rnd.get("sunset")
    if not s:
        return ""
    at = clock(_from_iso(s))
    taken = rnd.get("sunset_taken")
    if taken:
        qs = taken.get("qids") or []
        at = clock(_from_iso(taken.get("at") or s))
        return (f'<div class="sunset"><b>The sunset passed at {at}.</b> '
                + (f"{html.escape(', '.join(qs))} took {'its' if len(qs) == 1 else 'their'} default. " if qs else "No card took a default. ")
                + "An answer you give now replaces a default; the session undoes what the default did if it differs.</div>")
    return (f'<div class="sunset"><b>Sunset {at}</b>: a card nobody has answered by then takes its default (the starred '
            'option; on a free-text card, the default shown). A card marked "waits" cannot be undone, so it waits for an '
            "answer.</div>")


def default_chips(it: dict, sunset: str | None, taken: bool | None = None) -> str:
    """taken: None = the sunset has not come; True = this card took its default; False = it passed, the card did not."""
    out = ""
    if it.get("waits"):
        out += ('<span class="chip waits" title="It cannot be undone: no default is taken at the sunset">'
                "waits for an answer</span>")
    elif sunset and it.get("default") is not None and taken is not False:
        at = clock(_from_iso(sunset))
        if taken:
            out += '<span class="chip dflt">default taken</span>'
        elif it.get("options"):
            out += (f'<span class="chip dflt" title="Taken at the sunset if nobody has answered">default '
                    f'{html.escape(str(it["default"]))} at {at}</span>')
        else:
            out += f'<span class="chip dflt" title="Taken at the sunset if nobody has answered">default at {at}</span>'
    return out


def default_line(it: dict, sunset: str | None) -> str:
    """A free-text card's default, in full, right above its question (an option card's default is its starred row)."""
    if not sunset or it.get("waits") or it.get("options") or it.get("default") is None:
        return ""
    return f'<p class="dfltline">Default at the sunset: {inline(str(it["default"]))}</p>'


def _plain(s) -> str:
    s = _INLINE_LINK.sub(lambda m: m.group(1), str(s or ""))
    return " ".join(s.replace("**", "").replace("`", "").split())


def _defaultable(state: dict, rnd: dict, it: dict) -> bool:
    """Still open for the sunset: no answer (or skipped), or a "later" from an earlier round. A "later" or "Explain"
    given on THIS page asks for it again: it carries, no default."""
    a = state["answers"].get(it["key"]) or {}
    s = a.get("status")
    return s not in ("answered", "dropped") and not (s == "later" and a.get("id") == rnd["id"])


def take_defaults(st: dict, ctx: dict, page_id: str, when: dt.datetime | None = None) -> int:
    """The sunset (or wait --until's time, `when`) has come: every card nobody answered takes its default."""
    state = load_state(st, ctx)
    rnd = next(r for r in state["rounds"] if r["id"] == page_id)
    taken, left = [], []
    for it in rnd["items"]:
        a_ = state["answers"].get(it["key"]) or {}
        if not _defaultable(state, rnd, it):
            if a_.get("status") == "later":
                left.append(f"{it['qid']}: the answer on this page was '{a_.get('answer') or 'later'}' - no default; it carries")
            continue
        if it.get("waits"):
            left.append(f"{it['qid']} waits (it cannot be undone): still open - it needs a real answer")
        elif it.get("default") is None:
            left.append(f"{it['qid']}: no default - still open")
        else:
            d = str(it["default"])
            if it.get("options"):
                o = next((o for o in it["options"] if str(o.get("key")) == d), None)
                ans, choice = f"sunset - default taken: {_plain(o.get('label')) if o else d}", d
            else:
                ans, choice = f"sunset - default taken: {d}", None
            record(state, rnd, it["qid"], ans, "answered", choice, "sunset", None, reply="")
            taken.append(it)
    rnd["sunset_taken"] = {"at": now_iso(), "qids": [i["qid"] for i in taken]}
    if taken:
        rnd["read_at"] = rnd.get("read_at") or now_iso()
    refresh_status(state)
    save_state(st, state)
    write_index(st)
    if rnd.get("page") and Path(rnd["page"]).parent.is_dir():
        _atomic_write(Path(rnd["page"]), render_page(st, state, rnd))
    at = clock(when) if when else clock(_from_iso(rnd["sunset"])) if rnd.get("sunset") else "now"
    print(f"sunset ({at}) passed: {len(taken)} card(s) took their default")
    print_answers(state, rnd)
    for x in left:
        print("--", x)
    print("-- the defaults are answers: act on them now, and say in one line in the session which cards took their default")
    return 0


# ---------------------------------------------------------------- page rendering

def _tpl(name: str) -> str:
    return (TEMPLATES / name).read_text(encoding="utf-8")


def render_page(st: dict, state: dict, rnd: dict) -> str:
    who = state["session_name"]
    title = rnd["title"] or f"{who} asks - round {rnd['round']}"
    summary = "".join(f"<li>{inline(str(x))}</li>" for x in rnd["summary"])
    fyi = "".join(f"<li>{inline(str(x))}</li>" for x in rnd["fyi"])
    new = [i for i in rnd["items"] if i["first_round"] == rnd["round"]]
    old = [i for i in rnd["items"] if i["first_round"] != rnd["round"]]
    order = reply_order(st)
    sunset = rnd.get("sunset")
    passed = rnd.get("sunset_taken")
    taken = set((passed or {}).get("qids") or [])
    tk = lambda i: (i["qid"] in taken) if passed else None
    cards = "".join(render_card(i, order=order, sunset=sunset, taken=tk(i)) for i in new)
    if old:
        cards += ('<h3 class="subhead">Still open from earlier rounds</h3>' +
                  "".join(render_card(i, carried=True, order=order, sunset=sunset, taken=tk(i)) for i in old))
    data = {"id": rnd["id"], "session_id": state["session_id"], "session_name": who, "account": state["account"],
            "round": rnd["round"], "asked_at": rnd["created"], "items_hash": rnd["items_hash"],
            "superseded_by": rnd.get("superseded_by"), "inherits": rnd.get("inherits") or {},
            "sunset": sunset,
            "replies": {k: {"label": v["label"], "fill": v["fill"], "status": v["status"]}
                        for k, v in (ALL_REPLIES if is_summary(rnd) else REPLIES).items()},
            **({"kind": "summary"} if is_summary(rnd) else {}),
            "items": [{"qid": i["qid"], "key": i["key"], "title": i["title"], "question": i["question"],
                       "options": [{"key": str(o["key"]), "label": o["label"]} for o in i["options"]],
                       "recommend": None if i.get("recommend") in (None, "") else str(i["recommend"]),
                       "multi": bool(i.get("multi")), "default": i.get("default"), "waits": bool(i.get("waits")),
                       **({k: True for k in ("note", "seen") if i.get(k)})}
                      for i in rnd["items"]]}
    index_href = Path(os.path.relpath(Path(st["pages_dir"]) / "claude-asks.html", Path(rnd["page"]).parent)).as_posix()
    rep = {
        "__TITLE__": html.escape(title),
        "__H1__": html.escape(rnd["title"] or f"{who} asks"),
        "__META__": html.escape((f"{who} · " if rnd["title"] else "") +
                                f"round {rnd['round']} · {state['account']} account · session {state['session_id'][:8]}"),
        "__ASKED__": html.escape(nice_time(rnd["created"])),
        "__N__": str(len(rnd["items"])),
        "__SUMMARY__": (f'<section class="summary"><h2>Summary</h2><ul>{summary}</ul></section>' if summary else ""),
        "__CARDS__": cards,
        "__FYI__": (f'<section class="fyi"><h2>FYI, nothing needed</h2><ul>{fyi}</ul></section>' if fyi else ""),
        "__REPLACED__": replaced_banner(st, rnd),
        "__SUNSET__": sunset_banner(rnd),
        "__ID__": html.escape(rnd["id"]),
        "__THEMEDEF__": "light" if st.get("theme_default") == "light" else "auto" if st.get("theme_default") == "auto" else "dark",
        "__HASH__": rnd["items_hash"],
        "__INDEX__": html.escape(index_href),
        "__DATA__": json.dumps(data, ensure_ascii=False).replace("</", "<\\/"),
    }
    page = _tpl("page.html")
    if is_summary(rnd):
        page = page.replace("<h2>Questions and decisions</h2>", "<h2>What was done and decided (comments are optional)</h2>")
    for k, v in rep.items():
        page = page.replace(k, v)
    return page


# The reply buttons under the options. Short labels, one equal-width row, ALWAYS in the same order: `reply_order` in
# settings.json, else by "prior"; "See below" always last. `ask_page.py replies --reorder` re-ranks them from the picks
# made on pages.
#   label: the button; fill: what it puts in the box; status: answered / later / dropped; tip: the hover text;
#   do: what the session does with it (read prints it)
REPLIES = {
    "explain": {"label": "Explain", "fill": "explain more", "status": "later", "prior": 100,
                "tip": "Explain more: ask it again with more context",
                "do": "ask it again next round with more context"},
    "later": {"label": "Later", "fill": "later", "status": "later", "prior": 90,
              "tip": "Ask me in a later round", "do": "carry it to the next round"},
    "check": {"label": "Check first", "fill": "check first", "status": "answered", "prior": 80,
              "tip": "Check the facts first; go with the recommendation if they hold",
              "do": "verify the card's facts; act on the recommendation if they hold, else ask again"},
    "both": {"label": "Both", "fill": "both", "status": "answered", "prior": 70,
             "tip": "Do both options", "do": "do both options"},
    # the same slot as Both on a card with 3+ options
    "all": {"label": "All", "fill": "all of them", "status": "answered", "prior": -2,
            "tip": "Do all the options", "do": "do all the options"},
    "drop": {"label": "Drop it", "fill": "drop it", "status": "dropped", "prior": 60,
             "tip": "Don't do it, don't ask again", "do": "don't do it and don't ask again"},
    "yourcall": {"label": "Your call", "fill": "your call", "status": "answered", "prior": 50,
                 "tip": "You decide; the recommendation stands unless you find better",
                 "do": "decide; the recommendation stands unless you find better"},
    "remind": {"label": "Remind me", "fill": "remind me later", "status": "later", "prior": 40,
               "tip": "Remind me about this later", "do": "carry it, and remind the user at a sensible time"},
    "workaround": {"label": "Workaround", "fill": "work around it for now", "status": "answered", "prior": 30,
                   "tip": "Work around it for now", "do": "go on with a workaround; say what it is"},
    "after": {"label": "After others", "fill": "after the others", "status": "later", "prior": 0,
              "tip": "Ask me again once the other questions here have answers",
              "do": "settle the other items first, then ask it again"},
    "none": {"label": "See below", "fill": "", "status": "answered", "prior": -1,
             "tip": "None of the options: my note below is the answer", "do": "none of the options: the note is the answer"},
}


# A comment area's own buttons (a summary page): few, and leaving all of it empty is fine.
NOTE_REPLIES = {
    "wrong": {"label": "Not what I meant", "fill": "not what I meant", "status": "answered", "prior": -3,
              "tip": "You read me wrong here: put it right", "do": "you read them wrong: put it right as the note says, or ask what they meant if there is no note"},
}
ALL_REPLIES = {**REPLIES, **NOTE_REPLIES}
NOTE_DO = {"explain": "explain it in your next message, in plain words"}
SEEN_TITLE = "Nothing to add?"
SEEN_TEXT = "Pick this and press Done, and the summary closes."


def render_note(it: dict) -> str:
    """A comment area: what was done or decided, two buttons (none on a plain one) and a box."""
    q = html.escape(it["qid"])
    opts = "".join(f'<button type="button" class="opt" data-pick="{html.escape(str(o["key"]))}" role="radio" aria-checked="false">'
                   f'<span class="okey">{html.escape(str(o["key"]))}</span><span class="otext"><span class="olabel">{inline(o["label"])}</span>'
                   f'<span class="cons"> - {inline(o.get("consequence") or "")}</span></span></button>' for o in it["options"])
    if opts:
        opts = f'<div class="options" role="radiogroup" aria-label="{q} options">{opts}</div>'
    chips = "" if it.get("plain") or it.get("seen") else "".join(
        f'<button type="button" class="reply" data-pick="r:{c}" role="radio" aria-checked="false" '
        f'title="{html.escape(ALL_REPLIES[c]["tip"])}">{html.escape(ALL_REPLIES[c]["label"])}</button>' for c in ("wrong", "explain"))
    chips = f'<div class="replies">{chips}</div>' if chips else ""
    return f"""
<article class="card note" id="{q}" data-qid="{q}">
  <div class="cardhead"><span class="qid">{q}</span><h3>{html.escape(it["title"])}</h3><span class="state chip">optional</span></div>
  <div class="context">{render_md(it.get("context"))}</div>
  {opts}
  {chips}
  <textarea rows="1" spellcheck="true" aria-label="{q} comment" placeholder="A comment, if you have one"></textarea>
  <div class="tools"><button type="button" class="copy">Copy</button><span class="note"></span></div>
</article>"""


def reply_order(st: dict | None = None) -> list[str]:
    order = [c for c in (st or {}).get("reply_order") or [] if c in REPLIES and c not in ("none", "all")]
    order += [c for c in sorted(REPLIES, key=lambda c: -REPLIES[c]["prior"]) if c not in order and c not in ("none", "all")]
    return order + ["none"]


def render_card(it: dict, carried: bool = False, order: list[str] | None = None, sunset: str | None = None,
                taken: bool | None = None) -> str:
    if it.get("note"):
        return render_note(it)
    q = html.escape(it["qid"])
    rec = None if it.get("recommend") in (None, "") else str(it["recommend"])
    opts = ""
    if it["options"]:
        rows = []
        for o in it["options"]:
            k = str(o["key"])
            is_rec = k == rec
            tip = ' title="Recommended"' if is_rec else ""
            rows.append(f'<button type="button" class="opt{" rec" if is_rec else ""}" data-pick="{html.escape(k)}"{tip} '
                        f'role="{"checkbox" if it.get("multi") else "radio"}" aria-checked="false">'
                        f'<span class="okey">{html.escape(k)}</span><span class="otext"><span class="olabel">{inline(o["label"])}</span>'
                        + (f'<span class="cons"> - {inline(o.get("consequence") or "")}</span>' if o.get("consequence") else "")
                        + "</span></button>")
        opts = f'<div class="options" role="radiogroup" aria-label="{q} options">{"".join(rows)}</div>'
    chips = []
    for code in order or reply_order():
        if code == "both" and len(it["options"]) >= 3:
            code = "all"                                         # the same slot: Both on 2 options, All on 3+
        r = REPLIES[code]
        off = code == "both" and len(it["options"]) < 2         # kept in its slot so the order never shifts
        chips.append(f'<button type="button" class="reply{" none" if code == "none" else ""}" data-pick="r:{code}" role="radio" '
                     f'aria-checked="false" title="{html.escape(r["tip"] if not off else "Only on a card with two or more options")}"'
                     f'{" disabled" if off else ""}>{html.escape(r["label"])}</button>')
    origin = f'<span class="chip">from round {it["first_round"]}</span>' if carried else ""
    cls, size, pos = "card", it.get("group_size"), it.get("group_pos")
    if size:
        cls += " grouped" + (" group-first" if pos == 0 else " group-next") + (" group-last" if pos == size - 1 else "")
        origin += (f'<span class="chip">explains {it["qid"][:-1]}a-{it["qid"][:-1]}{"abcdefghijklmnopqrstuvwxyz"[size - 1]}</span>'
                   if pos == 0 else f'<span class="chip">see {html.escape(it["group_lead"])} above</span>')
    origin += default_chips(it, sunset, taken)
    return f"""
<article class="{cls}" id="{q}" data-qid="{q}">
  <div class="cardhead"><span class="qid">{q}</span><h3>{html.escape(it["title"])}</h3>{origin}<span class="state chip">open</span></div>
  <div class="context">{render_md(it.get("context"))}</div>
  {opts}
  <div class="replies">{"".join(chips)}</div>
  {default_line(it, sunset)}<p class="question">{inline(it["question"])}{' <span class="chip">pick any</span>' if it.get("multi") else ""}</p>
  <textarea rows="2" spellcheck="true" aria-label="{q} answer" placeholder="Your answer to {q}"></textarea>
  <div class="tools"><button type="button" class="copy">Copy</button><span class="note"></span></div>
</article>"""


# ---------------------------------------------------------------- index (claude-asks.html)

def round_counts(state: dict, rnd: dict) -> tuple[int, int, int]:
    ans = later = 0
    for it in rnd["items"]:
        if it.get("note"):                    # a comment area waits for nobody
            continue
        a = state["answers"].get(it["key"]) or {}
        if a.get("status") in ("answered", "dropped"):
            ans += 1
        elif a.get("status") == "later":
            later += 1
    return ans, later, sum(1 for it in rnd["items"] if not it.get("note"))


def write_index(st: dict) -> Path:
    rows = []
    for s in all_states(st):
        for r in s.get("rounds", []):
            ans, later, total = round_counts(s, r)
            status = r.get("status", "open")
            rows.append({"id": r["id"], "who": s.get("session_name", "?"), "account": s.get("account", "?"),
                         "sid8": s.get("session_id", "")[:8], "round": r["round"], "created": r["created"],
                         "asked": nice_time(r["created"]), "answered": ans, "later": later, "total": total,
                         "status": status, "carried_into": r.get("carried_into"),
                         "page": Path(r["page"]).as_uri() if r.get("page") else "",
                         "answers": [Path(f).as_uri() for f in r.get("answers_files", []) if f],
                         "waiting": status in ("open", "partial"), "background": bool(r.get("background")),
                         "source": r.get("source", "skill")})
    rows.sort(key=lambda x: x["created"], reverse=True)
    out = Path(st["pages_dir"]) / "claude-asks.html"
    page = _tpl("index.html")
    page = (page.replace("__REFRESH__", str(int(st.get("index_refresh_seconds", 30))))
                .replace("__THEMEDEF__", st.get("theme_default") if st.get("theme_default") in ("light", "auto") else "dark")
                .replace("__UPDATED__", html.escape(nice_time(now_iso())))
                .replace("__DATA__", json.dumps(rows, ensure_ascii=False).replace("</", "<\\/")))
    _atomic_write(out, page)
    return out


# ---------------------------------------------------------------- opening

def open_page(st: dict, page: Path, index: Path | None = None, ask: bool = False) -> dict:
    # A running Flight Deck draws every session's ask pages itself (inside the deck or not), so the browser is only the
    # fallback for when it is not running.
    if ask and st.get("_deck") and st["_deck"].get("shows_pages", True):
        return {"how": "deck"}
    if st.get("open_with") == "none":
        return {"how": 'nothing (open_with is "none")'}
    import webbrowser
    webbrowser.open(Path(page).resolve().as_uri())
    return {"how": "default-browser"}


def cmd_open(a) -> int:
    st = load_settings()
    target = a.target
    is_ask = True
    if not target:
        state = load_state(st, session_context(a))
        if not state["rounds"]:
            print("no ask pages in this session")
            return 2
        target = state["rounds"][-1]["page"]
    elif not target.lower().endswith(".html"):
        hit = find_round_any(st, target)
        if not hit:
            print(f"no page with id {target}")
            return 2
        target = hit[1]["page"]
    else:
        is_ask = bool(re.match(r"^ask_", Path(target).name))
    idx = write_index(st)
    r = open_page(st, Path(target), idx, ask=is_ask)
    print(f"opened ({'in the Flight Deck: the asks tile, F7 on the session' if r['how'] == 'deck' else r['how']}): {target}")
    return 0


def deck_state_dir() -> Path:
    """The Flight Deck's own state folder. Inside a tile the deck names it (CLAUDE_DECK_USERDATA, or the folder of the
    CLAUDE_DECK_STATE file). Outside one, the marker the decks keep says which deck was active last
    (<config folder>/<deck>-shared/active.json; CLAUDE_DECK_SHARED_DIR points it at another folder); without a marker,
    the deck's usual folder."""
    shared = os.environ.get("CLAUDE_DECK_SHARED_DIR")
    if not shared:
        if os.environ.get("CLAUDE_DECK_USERDATA"):
            return Path(os.environ["CLAUDE_DECK_USERDATA"])
        if os.environ.get("CLAUDE_DECK_STATE"):
            return Path(os.environ["CLAUDE_DECK_STATE"]).parent
    if sys.platform == "darwin":
        base = Path.home() / "Library" / "Application Support"
    elif sys.platform == "win32":
        base = Path(os.environ.get("APPDATA") or Path.home() / "AppData" / "Roaming")
    else:
        base = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    marks = []
    for d in ([Path(shared)] if shared else [base / "claude-deck-shared", base / "scrodeck-shared"]):
        try:
            f = d / "active.json"
            m = json.loads(f.read_text(encoding="utf-8-sig"))
            sd = str(m.get("stateDir") or "").strip()
            if m.get("v") == 1 and m.get("v") is not True and m.get("deck") in ("electron", "native") and sd:
                marks.append((f.stat().st_mtime, sd))
        except Exception:
            continue
    if marks:
        return Path(max(marks)[1])
    usual = [base / "claude-deck", base / "claude-deck-native" / "local", base / "scrodeck" / "local"]
    if not shared:
        for d in usual:
            if (d / "ask-drafts.json").exists():
                return d
    return usual[0]


def deck_drafts_file() -> Path:
    """The active deck's ask-drafts.json (the unsent answers per page)."""
    return deck_state_dir() / "ask-drafts.json"


def deck_drafts() -> dict:
    """The deck's unsent answers per page id (read-only; the deck owns the file)."""
    try:
        j = json.loads(deck_drafts_file().read_text(encoding="utf-8"))
        return j.get("drafts") or {}
    except Exception:
        return {}


def answer_from_state(it: dict, s: dict | None):
    """One card's draft as the page keeps it ({text, pick, later}) -> (status, answer, choice, reply) or None.
    The same rules as the page's own answers()."""
    if not s:
        return None
    text = (s.get("text") or "").strip()
    pick = s.get("pick")
    if isinstance(pick, list) and not pick:
        pick = None
    if s.get("later") and not pick:
        return ("later", text or "later", None, "later")
    if isinstance(pick, str) and pick.startswith("r:"):
        code = pick[2:]
        r = ALL_REPLIES.get(code)
        if not r or (code == "none" and not text):
            return ("answered", text, None, None) if text else None
        return (r["status"], text or r["fill"] or code, None, code)
    if pick:
        labels = {str(o["key"]): o["label"] for o in it.get("options") or []}
        keys = pick if isinstance(pick, list) else [pick]
        return ("answered", text or ", ".join(labels.get(str(k), str(k)) for k in keys), pick, None)
    if text:
        return ("answered", text, None, None)
    return None


def saved_drafts(st: dict, page_id: str) -> list[Path]:
    """Saved draft copies of a page's answers (save-drafts), newest first."""
    out = list(Path(st["pages_dir"]).glob(f"*/{page_id}.drafts*.json"))
    return sorted(out, key=lambda p: p.stat().st_mtime, reverse=True)


def cmd_save_drafts(a) -> int:
    """Copies what has been entered on a page in the Flight Deck (its drafts file) into <pages_dir>/<date>/<page id>.drafts.json + .txt, marked DRAFT (kind ask-page-drafts: `read`
    and `wait` never take it for sent answers). `read <id> --from-deck` falls back to it if the deck drops them."""
    st = load_settings()
    drafts = deck_drafts()
    ids = [a.id] if a.id else [pid for pid, d in drafts.items() if d.get("drafted")]
    if not ids:
        print("no drafts in the deck (name a page to save what its session has recorded)")
        return 2
    rc = 0
    for pid in ids:
        entry = drafts.get(pid)
        hit = find_round_any(st, pid)
        source = str(deck_drafts_file())
        if (not entry or not entry.get("state")) and hit:
            # the deck dropped them once the session read them: save what the session recorded instead
            recorded = {}
            for it in hit[1]["items"]:
                x = hit[0].get("answers", {}).get(it["key"])
                if x and x.get("status") in ("answered", "later", "dropped"):
                    recorded[it["qid"]] = {"text": x.get("answer") or "", "later": x.get("status") == "later",
                                           "pick": (f"r:{x['reply']}" if x.get("reply") else x.get("choice"))}
            if recorded:
                entry, source = {"state": recorded}, f"the session's recorded answers ({hit[0].get('session_name')})"
        if not entry or not entry.get("state"):
            print(f"{pid}: nothing to save (no drafts in the deck, nothing recorded)")
            rc = 2
            continue
        lines, n_ans, n_later = [], 0, 0
        for it in (hit[1]["items"] if hit else []):
            got = answer_from_state(it, entry["state"].get(it["qid"]))
            if got:
                status, answer, _choice, _reply = got
                n_ans += status in ("answered", "dropped")
                n_later += status == "later"
                lines.append(f"{it['qid']} ({it['title']}): {re.sub(chr(10) + '+', ' / ', answer)}")
        stamp = dt.datetime.now().strftime("%H%M%S")
        folder = Path(hit[1]["page"]).parent if hit else Path(st["pages_dir"])
        base = folder / f"{pid}.drafts-{stamp}"
        doc = {"kind": "ask-page-drafts", "draft": True, "id": pid, "saved_at": now_iso(), "source": source,
               "session_id": hit[0].get("session_id") if hit else None,
               "session_name": hit[0].get("session_name") if hit else None,
               "answered": n_ans, "later": n_later, "total": len(hit[1]["items"]) if hit else entry.get("total"),
               "state": entry["state"], "lines": lines}
        _atomic_write(Path(str(base) + ".json"), json.dumps(doc, indent=1, ensure_ascii=False))
        _atomic_write(Path(str(base) + ".txt"), "\n".join(
            [f"DRAFT - not sent. {pid}", f"saved {doc['saved_at']}: {n_ans} of {doc['total']} answered, {n_later} later", ""]
            + lines) + "\n")
        if hit:
            hit[1].setdefault("drafts_saved", []).append(str(base) + ".json")
            save_state(st, hit[0])
        print(f"{pid}: saved as DRAFT ({n_ans} answered, {n_later} later of {doc['total']}): {base}.json (+ .txt)")
    write_index(st)
    return rc


def cmd_drafts(a) -> int:
    """READ-ONLY: what the user had entered on a page and never sent - the DRAFT copies next to it (the deck saves one when
    a newer page replaces it, or when it drops unsent answers for any other reason; `save-drafts` makes them by hand).
    Nothing is recorded: to act on one, ask, or record what the user confirms with `read --text`."""
    st = load_settings()
    if a.id:
        ids = [a.id]
    else:
        # this session's pages, and the pages its rounds replaced (another session's, taken over)
        state = load_state(st, session_context(a))
        ids = [r["id"] for r in state["rounds"]]
        for r in state["rounds"]:
            ids += [pid for pid in (r.get("inherits") or {}) if pid not in ids]
    shown = 0
    for pid in ids:
        copies = saved_drafts(st, pid)
        if not copies:
            if a.id:
                print(f"{pid}: no DRAFT copy (nothing unsent was dropped from it)")
            continue
        shown += 1
        try:
            doc = json.loads(copies[0].read_text(encoding="utf-8"))
        except Exception:
            print(f"{pid}: {copies[0]} (unreadable)")
            continue
        twin = copies[0].with_suffix(".txt")
        print(twin.read_text(encoding="utf-8").rstrip() if twin.exists() else "\n".join(
            [f"DRAFT - not sent. {pid}", f"saved {doc.get('saved_at')} ({doc.get('source')})", ""] + doc.get("lines", [])))
        print(f"-- file: {copies[0]}" + (f" ({len(copies) - 1} older)" if len(copies) > 1 else ""))
        print("-- a DRAFT: never sent, nothing recorded. Act on it only with the user's word (ask, or record what they confirm "
              "with read --text).\n")
    if not shown and not a.id:
        print("no DRAFT copies for this session's pages")
    return 0 if shown else 2


def translate_qid(state: dict, page_id: str, qid: str):
    """Where a card of an older (replaced) page lives now: (round, qid) in this session, newest first."""
    for r in reversed(state["rounds"]):
        new = (r.get("inherits") or {}).get(page_id, {}).get(qid)
        if new:
            return r, new
    return None, None


def replaced_banner(st: dict, rnd: dict) -> str:
    by = rnd.get("superseded_by")
    if not by:
        return ""
    hit = find_round_any(st, by)
    href, who = "", ""
    if hit:
        href = Path(os.path.relpath(hit[1]["page"], Path(rnd["page"]).parent)).as_posix()
        who = f"{hit[0].get('session_name')}, round {hit[1]['round']}"
    link = f'<a href="{html.escape(href)}">the newer page</a>' if href else "a newer page"
    return (f'<div class="replaced"><b>Replaced</b> by {link}{f" ({html.escape(who)})" if who else ""}. '
            "What you typed here carries over to it; answer there. Done is off on this page.</div>")


def supersede_page(st: dict, page_id: str, by: str | None, note: str = "", mapping: dict | None = None) -> bool:
    """Mark another (or this) session's page replaced: it leaves the waiting list (index, the deck's asks tile), shows a
    banner linking the new page, and its Done is off. Nothing typed on it is deleted."""
    hit = find_round_any(st, page_id)
    if not hit:
        return False
    s_old, r_old = hit
    # the newer page's inherits FIRST: the deck moves the drafts along that map the moment it sees the old
    # page replaced, and drops what has nowhere to go
    if by and mapping:
        hit_new = find_round_any(st, by)
        if hit_new:
            s_new, r_new = hit_new
            r_new.setdefault("inherits", {}).setdefault(page_id, {}).update(mapping)
            save_state(st, s_new)
            _atomic_write(Path(r_new["page"]), render_page(st, s_new, r_new))
            if s_new.get("session_id") == s_old.get("session_id"):
                s_old = s_new                      # the same state file: keep the inherits just written
                r_old = next(r for r in s_old["rounds"] if r["id"] == page_id)
    r_old["status"] = "superseded"
    r_old["superseded_by"] = by
    r_old["superseded_at"] = now_iso()
    r_old["superseded_note"] = note
    save_state(st, s_old)
    if r_old.get("page") and Path(r_old["page"]).parent.exists():
        _atomic_write(Path(r_old["page"]), render_page(st, s_old, r_old))
    return True


def _norm_t(s: str) -> str:
    return re.sub(r"[^a-z0-9]+", " ", str(s or "").lower()).strip()


def cmd_supersede(a) -> int:
    """By hand: `supersede <old page id> [--by <new page id>]`. With --by, cards are matched by title or question so
    what was typed on the old page carries to the new one; unmatched cards are listed."""
    st = load_settings()
    hit = find_round_any(st, a.old)
    if not hit:
        print(f"no page {a.old}")
        return 2
    mapping, unmatched = {}, []
    if a.by:
        hit_new = find_round_any(st, a.by)
        if not hit_new:
            print(f"no page {a.by}")
            return 2
        new_items = hit_new[1]["items"]
        for it in hit[1]["items"]:
            m = next((n for n in new_items if _norm_t(n["title"]) == _norm_t(it["title"])
                      or _norm_t(n["question"]) == _norm_t(it["question"])), None)
            if m:
                mapping[it["qid"]] = m["qid"]
            else:
                unmatched.append(f"{it['qid']} ({it['title']})")
    # what is entered on it in the deck: a deck that moves drafts takes the matched cards along; any
    # answered card left over (or every one, with no --by or an older deck) would be lost
    entry = deck_drafts().get(a.old) or {}
    if entry.get("drafted") and not a.force:
        ds = entry.get("state") or {}
        had = [q for q, v in ds.items() if isinstance(v, dict) and (v.get("pick") or str(v.get("text") or "").strip() or v.get("later"))]
        moves = bool((st.get("_deck") or {}).get("migrates_drafts"))
        left = [q for q in had if not (moves and q in mapping)] if ds else ["(cards not known)"]
        if left:
            print(f"refused: there are unsent answers on {', '.join(left)} of {a.old} in the deck that would be lost"
                  + ("" if moves else " (this deck drops a replaced page's drafts)") + ". Wait for Done on that page, "
                  "or re-ask those cards on the new page first. --force only when the user says so.")
            return 6
    supersede_page(st, a.old, a.by, a.note or "", mapping)
    write_index(st)
    print(f"{a.old}: replaced" + (f" by {a.by}; {len(mapping)} card(s) carry over" if a.by else "") +
          (f"; not matched (re-ask them or check they are settled): {', '.join(unmatched)}" if unmatched else ""))
    return 0


def _pid_alive(pid) -> bool:
    try:
        import ctypes
        k = ctypes.windll.kernel32
        h = k.OpenProcess(0x1000, False, int(pid))
        if not h:
            return False
        code = ctypes.c_ulong()
        ok = k.GetExitCodeProcess(h, ctypes.byref(code))
        k.CloseHandle(h)
        return bool(ok) and code.value == 259
    except Exception:
        if sys.platform == "win32":            # os.kill(pid, 0) is a Ctrl+C there, not a question
            return False
        try:
            os.kill(int(pid), 0)
            return True
        except Exception:
            return False


def live_session_ids() -> set:
    out = set()
    for cfg in _config_dirs():
        for f in glob.glob(str(cfg / "sessions" / "*.json")):
            try:
                d = json.loads(Path(f).read_text(encoding="utf-8"))
            except Exception:
                continue
            if d.get("sessionId") and d.get("pid") and _pid_alive(d["pid"]):
                out.add(d["sessionId"])
    return out


def cmd_stale(a) -> int:
    """Pages still waiting whose Claude session has ended: nobody would read the answers. Only Claude Code sessions say
    that they run, so a page of another program's session is listed as "not known to run"."""
    st = load_settings()
    live = live_session_ids()
    n = 0
    for s_ in all_states(st):
        if s_.get("session_id") in live:
            continue
        for r in s_.get("rounds", []):
            if r.get("status") in ("open", "partial") and not r.get("read_at"):
                n += 1
                ans, later, total = round_counts(s_, r)
                run = "not known to run" if s_.get("account") in ("gemini", "codex") else "ended"
                print(f"{r['id']}  ({s_.get('session_name')}, {run}; {ans}/{total} answered)")
    if n:
        print("A live session can take one over: re-ask its cards with `replaces: <page id>:Qn` (or SUPERSEDES <page id>) "
              "in its next build; or retire it: `ask_page.py supersede <page id> --note retired`.")
    else:
        print("no waiting page belongs to an ended session")
    return 0


def cmd_rerender(a) -> int:
    """Rebuild page files from their round state with the CURRENT template (a template change otherwise reaches only
    new pages). Same ids, items and hash, so answers files still match and drafts survive a reload."""
    st = load_settings()
    n = 0
    for s_ in all_states(st):
        for r in s_.get("rounds", []):
            if not a.all and r.get("status") not in ("open", "partial"):
                continue
            if not r.get("page") or not Path(r["page"]).parent.exists():
                continue
            _atomic_write(Path(r["page"]), render_page(st, s_, r))
            n += 1
    write_index(st)
    print(f"re-rendered {n} page(s){'' if a.all else ' (open or partly answered)'}")
    return 0


def cmd_index(a) -> int:
    st = load_settings()
    p = write_index(st)
    print(p)
    if a.open:
        r = open_page(st, p, p)
        print(f"opened ({r['how']})")
    return 0


# ---------------------------------------------------------------- reading answers

ANS_FILE = re.compile(r"\.answers(?: \(\d+\))?\.(json|txt)$", re.I)


def find_round_any(st: dict, page_id: str):
    for s in all_states(st):
        for r in s.get("rounds", []):
            if r["id"] == page_id:
                return s, r
    return None


def parse_answers_file(path: Path) -> dict | None:
    """Load a downloaded answers file (.json, or the .txt twin). Returns the JSON shape or None."""
    try:
        raw = path.read_text(encoding="utf-8-sig")
    except Exception:
        return None
    if path.suffix.lower() == ".json":
        try:
            d = json.loads(raw)
        except Exception:
            return None
        return d if isinstance(d, dict) and d.get("kind") == "ask-page-answers" else None
    first = raw.strip().split("\n", 1)[0].strip()
    if not first.startswith("ask_"):
        return None
    return {"kind": "ask-page-answers-text", "id": first, "text": raw}


def candidate_files(st: dict, since: float = 0) -> list[Path]:
    out = []
    for d in st["downloads"]:
        if not os.path.isdir(d):
            continue
        for f in os.scandir(d):
            if not f.is_file():
                continue
            n = f.name.lower()
            if not (n.endswith(".json") or n.endswith(".txt")) or n.endswith(".crdownload"):
                continue
            try:
                if f.stat().st_mtime < since:
                    continue
            except OSError:
                continue
            if ANS_FILE.search(f.name) or n.startswith("ask_") or f.stat().st_size < 400_000:
                out.append(Path(f.path))
    return out


def page_folder(st: dict, page_id: str) -> Path | None:
    """The folder the page itself is in (its round's `page` path): where the deck's Done saves the answers
    file, <page folder>/<page id>.answers.json. None when the round or the folder is gone."""
    x = find_round_any(st, page_id)
    if not x or not x[1].get("page"):
        return None
    d = Path(os.path.expanduser(x[1]["page"])).parent
    return d if d.is_dir() else None


def page_folder_files(st: dict, page_id: str, since: float = 0) -> list[Path]:
    """Answers files for page_id in its page's folder: only names for that id (<id>.answers.json, '(1)' copies, the
    .txt twin), never the page or its drafts copies."""
    d = page_folder(st, page_id)
    if not d:
        return []
    out = []
    for f in os.scandir(d):
        if f.is_file() and f.name.startswith(page_id) and ANS_FILE.search(f.name):
            try:
                if f.stat().st_mtime >= since:
                    out.append(Path(f.path))
            except OSError:
                continue
    return out


def find_answers(st: dict, page_id: str, since: float = 0) -> list[tuple[Path, dict]]:
    """Every answers file for page_id, matched by CONTENT (so '(1)' copies and renamed files count), newest first.
    Looks next to the page (the deck's Done) and in Downloads (a browser's Done). Files named for the id are
    checked first; other small .json/.txt files in Downloads only if they parse as answers."""
    hits, seen = [], set()
    for f in page_folder_files(st, page_id, since) + candidate_files(st, since):
        key = os.path.normcase(os.path.abspath(f))
        if key in seen:
            continue
        seen.add(key)
        if page_id not in f.name and not f.name.lower().startswith("ask_") and f.suffix.lower() != ".json":
            continue
        d = parse_answers_file(f)
        if d and d.get("id") == page_id:
            hits.append((f, d))
    hits.sort(key=lambda x: (x[1].get("saved_at") or "", x[0].stat().st_mtime), reverse=True)
    json_hits = [h for h in hits if h[1]["kind"] == "ask-page-answers"]
    return json_hits + [h for h in hits if h[1]["kind"] != "ask-page-answers"]


PAGE_ID_LINE = re.compile(r"^\s*(ask_[A-Za-z0-9-]+_[0-9a-f]{8}_r\d+_\d{4}-\d{4}_[0-9a-f]{4})\s*:?\s*$")
START = re.compile(r"^\s*(?:[-*]\s*)?((?:r\d+-)?Q\d+[a-z]?|C\d+(?=\s*\())\b\s*(?:\((.*?)\))?\s*[:.)\-\u2013\u2014]\s*", re.I)
MID = re.compile(r"(?<=[\s;,])((?:r\d+-)?Q\d+[a-z]?)\b\s*(?:\((.*?)\))?\s*:\s*", re.I)
BARE = re.compile(r"^(\s*)(\d+[a-z]?)\s*[:.)]\s+", re.M)
LATER_WORDS = {"later", "defer", "deferred", "skip", "not now", "ask me later"}


def _norm_qid(q: str) -> str:
    q = re.sub(r"(?i)^r(\d+)-q", r"r\1-Q", q)
    q = re.sub(r"(?i)^([qc])(?=\d)", lambda m: m.group(1).upper(), q)
    return re.sub(r"(\d)([A-Za-z])$", lambda m: m.group(1) + m.group(2).lower(), q)      # Q38A -> Q38a


def parse_lines(text: str) -> list[tuple[str, str]]:
    """'Q3 (fix timing): after the review' lines -> [(qid, answer)]. A line starting with a Q id opens an
    answer; 'Q4: ...' later on the same line (after a space, ';' or ',') opens another; other lines continue the
    answer above them. A bare '3: ...' or '3) ...' at a line start counts as Q3."""
    text = BARE.sub(lambda m: f"{m.group(1)}Q{m.group(2)}: ", text)
    out: list[list] = []
    for line in text.splitlines():
        m = START.match(line)
        if m:
            out.append([_norm_qid(m.group(1)), line[m.end():]])
        elif out:
            out[-1][1] += "\n" + line
    res = []
    for qid, body in out:
        pieces = list(MID.finditer(body))
        if not pieces:
            res.append((qid, body))
            continue
        res.append((qid, body[:pieces[0].start()]))
        for n, p in enumerate(pieces):
            end = pieces[n + 1].start() if n + 1 < len(pieces) else len(body)
            res.append((_norm_qid(p.group(1)), body[p.end():end]))
    return [(q, re.sub(r"\s*\n\s*", " / ", a.strip().strip(";,").strip())) for q, a in res]


def reply_of(answer: str) -> str | None:
    a = (answer or "").strip().lower()
    for code, r in ALL_REPLIES.items():
        for w in {r["fill"], r["label"].lower()} - {""}:
            if a == w or a.startswith((w + " ", w + ",", w + ";", w + ".")):
                return code
    return None


def status_of(answer: str) -> str:
    a = (answer or "").strip().lower().rstrip(".!")
    if not a:
        return "skipped"
    if a in LATER_WORDS:
        return "later"
    r = reply_of(answer)
    return ALL_REPLIES[r]["status"] if r else "answered"


def choice_of(it: dict, answer: str) -> str | None:
    a = (answer or "").strip().lower()
    for o in it.get("options") or []:
        lab = (o.get("label") or "").strip().lower()
        k = str(o.get("key")).lower()
        if lab and (a == lab or a.startswith(lab)):
            return str(o["key"])
        if a == k or a.startswith(k + ":") or a.startswith(k + " -") or a.startswith(k + ")"):
            return str(o["key"])
    return None


def record(state: dict, rnd: dict, qid: str, answer: str, status: str, choice, via: str, src: str | None,
           reply: str | None = None) -> dict | None:
    it = next((i for i in rnd["items"] if i["qid"] == qid), None)
    if not it:
        return None
    if status == "skipped":
        return it
    reply = (reply or None) if reply is not None else reply_of(answer)    # "" = the file says: no reply button
    if reply == "explain" and (state["answers"].get(it["key"]) or {}).get("reply") != "explain":
        ctx = it.get("context")
        log_feedback("explain", session=state.get("session_name"), session_id=state.get("session_id", "")[:8],
                     page=rnd["id"], qid=qid, title=it.get("title"), question=it.get("question"),
                     context=("\n".join(ctx) if isinstance(ctx, list) else str(ctx or ""))[:400],
                     options=[f"{o.get('label')} - {o.get('consequence', '')}" for o in it.get("options") or []],
                     note=(answer or "")[:300])
    prev = state["answers"].get(it["key"]) or {}
    state["answers"][it["key"]] = {"status": status, "answer": answer,
                                   "choice": None if reply else (choice or choice_of(it, answer)), "reply": reply,
                                   "via": via, "id": rnd["id"], "file": src, "at": now_iso(), "qid": qid}
    if prev.get("via") == "sunset" and via != "sunset" and prev.get("answer") != answer:
        # an answer after the sunset replaces the default
        state["answers"][it["key"]]["replaces_default"] = prev.get("answer")
    return it


def refresh_status(state: dict) -> None:
    for r in state["rounds"]:
        if r.get("status") == "superseded":
            continue
        ans, later, total = round_counts(state, r)
        if r.get("read_at") is None and ans == 0 and later == 0:
            st_ = "open"
        elif ans == total:
            st_ = "answered"
        else:
            st_ = "partial"
        if r.get("carried_into") and st_ != "answered":
            st_ = "carried"
        r["status"] = st_


def print_answers(state: dict, rnd: dict) -> None:
    print(f"{rnd['id']}  (round {rnd['round']}, {state['session_name']})")
    open_ = []
    for it in rnd["items"]:
        a = state["answers"].get(it["key"])
        if a and a["status"] in ("answered", "later", "dropped"):
            rp = a.get("reply")
            extra = (f"  [{rp}: {(NOTE_DO.get(rp) if it.get('note') else None) or ALL_REPLIES[rp]['do']}]" if rp in ALL_REPLIES else
                     f"  [option {a['choice']}]" if a.get("choice") else "")
            shown = a["answer"] or ("later" if a["status"] == "later" else "")
            print(f"{it['qid']} ({it['title']}): {shown}{extra}")
            if a.get("replaces_default"):
                print(f"   ^ replaces the default taken at the sunset ({a['replaces_default']}): undo what the default did "
                      "if this differs")
            if a["status"] == "later" and not it.get("note"):
                open_.append(it["qid"])
        elif not it.get("note"):
            open_.append(it["qid"])
    ans, later, total = round_counts(state, rnd)
    if is_summary(rnd):
        said = [it for it in rnd["items"] if it.get("note") and not it.get("seen") and (state["answers"].get(it["key"]) or {}).get("status")]
        if rnd.get("dismissed"):
            print("dismissed without a comment: nothing to do and nothing to say about it")
        elif not said and not ans and not later:
            print("read, nothing to add: nothing to do and nothing to say about it")
        else:
            print(f"-- {len(said)} comment(s): act on each one, then say in a line or two what you changed")
    if total or not is_summary(rnd):
        print(f"-- {ans} of {total} answered" + (f", {later} later" if later else ""))
    explains = [it["qid"] for it in rnd["items"] if not it.get("note") and (state["answers"].get(it["key"]) or {}).get("reply") == "explain"]
    if len(explains) >= 2:
        print(f"-- {len(explains)} 'Explain' replies ({', '.join(explains)}): those cards were too thin (a page is meant to be answered in one "
              "pass). Rewrite them with the missing facts (what it is, why now, what each option does) for the "
              "next round, and write the rest of this session's cards that way.")
    if open_:
        print(f"-- still open: {', '.join(open_)} -> the next build carries them (or list them in the spec's 'drop')")


def cmd_read(a) -> int:
    st = load_settings()
    ctx = session_context(a)
    state = load_state(st, ctx)
    if a.paste or a.text is not None:
        text = a.text if a.text is not None else sys.stdin.read()
        if not state["rounds"]:
            print("this session has no ask pages")
            return 2
        target = state["rounds"][-1]
        if a.target:
            target = next((r for r in state["rounds"] if r["id"] == a.target), None)
            if not target:
                print(f"{a.target} is not one of this session's pages")
                return 3
        # A page id on a line of its own ("ask_name_02f4eb07_r2_1110-1530_ab12") starts that page's lines: one
        # block per page when a session has more than one waiting.
        chunks, cur, cur_id = [], [], None
        for line in text.splitlines():
            m = PAGE_ID_LINE.match(line)
            if m:
                chunks.append((cur_id, "\n".join(cur)))
                cur, cur_id = [], m.group(1)
            else:
                cur.append(line)
        chunks.append((cur_id, "\n".join(cur)))
        unknown, touched, any_pairs = [], [], False
        for cid, body in chunks:
            pairs = parse_lines(body)
            if not pairs:
                continue
            any_pairs = True
            rnd_t = target
            if cid:
                rnd_t = next((r for r in state["rounds"] if r["id"] == cid), None)
                if (not rnd_t or rnd_t.get("superseded_by")) and any(cid in (r.get("inherits") or {}) for r in state["rounds"]):
                    for qid, ans in pairs:                # lines sent to a page this session replaced
                        r_new, q_new = translate_qid(state, cid, qid)
                        if r_new and record(state, r_new, q_new, ans, status_of(ans), None, "paste-replaced", None):
                            r_new["read_at"] = r_new.get("read_at") or now_iso()
                            if r_new not in touched:
                                touched.append(r_new)
                        else:
                            unknown.append(qid)
                    continue
                if not rnd_t:
                    other = find_round_any(st, cid)
                    print(f"NOT YOURS: {cid} is " + (f"{other[0].get('session_name')}'s page" if other else "no session's page")
                          + f"; its {len(pairs)} line(s) were not recorded")
                    continue
            for qid, ans in pairs:
                rnd = rnd_t if any(i["qid"] == qid for i in rnd_t["items"]) else (None if cid else next(
                    (r for r in reversed(state["rounds"]) if any(i["qid"] == qid for i in r["items"])), None))
                if not rnd or not record(state, rnd, qid, ans, status_of(ans), None, "paste", None):
                    unknown.append(qid)
            rnd_t["read_at"] = rnd_t.get("read_at") or now_iso()
            if rnd_t not in touched:
                touched.append(rnd_t)
        if not any_pairs:
            print("no 'Qn: answer' lines found - for plain words, map them to items and pass the lines with --text")
            return 2
        refresh_status(state)
        save_state(st, state)
        write_index(st)
        if unknown:
            print(f"not on this page: {', '.join(unknown)}")
        for rnd_t in touched or [target]:
            print_answers(state, rnd_t)
        return 0

    # answers entered in the deck and never sent: read from its drafts file, nothing is typed into the terminal
    if getattr(a, "from_deck", False):
        page_id = a.target or (state["rounds"][-1]["id"] if state["rounds"] else None)
        rnd = next((r for r in state["rounds"] if r["id"] == page_id), None)
        if not rnd:
            print(f"{page_id} is not one of this session's pages")
            return 3
        entry = deck_drafts().get(page_id)
        if not entry or not entry.get("state"):
            saved = saved_drafts(st, page_id)            # the deck dropped them: the copy save-drafts made
            if not saved:
                print(f"no answers for {page_id} in the deck's drafts ({deck_drafts_file()}) and no saved draft")
                return 2
            print(f"the deck no longer holds them; using the saved draft {saved[0]}")
            entry = json.loads(saved[0].read_text(encoding="utf-8"))
        n = 0
        for it in rnd["items"]:
            got = answer_from_state(it, (entry["state"] or {}).get(it["qid"]))
            if got:
                status, answer, choice, reply = got
                record(state, rnd, it["qid"], answer, status, choice, "deck-drafts", str(deck_drafts_file()), reply=reply or "")
                n += 1
        rnd["read_at"] = now_iso()
        refresh_status(state)
        save_state(st, state)
        write_index(st)
        print(f"read {n} answer(s) for {page_id} from the deck's drafts ({deck_drafts_file()})")
        print_answers(state, rnd)
        return 0

    # a file, an id, or this session's latest round
    path, data = None, None
    if a.target and os.path.isfile(a.target):
        path = Path(a.target)
        data = parse_answers_file(path)
        if not data:
            print(f"{path} is not an ask-page answers file")
            return 3
        page_id = data["id"]
    else:
        page_id = a.target or (state["rounds"][-1]["id"] if state["rounds"] else None)
        if not page_id:
            print("this session has no ask pages")
            return 2
    rnd = next((r for r in state["rounds"] if r["id"] == page_id), None)
    if not rnd and any(page_id in (r.get("inherits") or {}) for r in state["rounds"]):
        # a page of ANOTHER session that this one replaced: take its answers file, translated to the new cards
        other = find_round_any(st, page_id)
        if data is None and other:
            hits = find_answers(st, page_id, since=dt.datetime.fromisoformat(other[1]["created"]).timestamp() - 5)
            if hits:
                path, data = hits[0]
        if not data or data.get("kind") != "ask-page-answers":
            print(f"no answers file yet for {page_id} (a page this session replaced)")
            return 2
        done = []
        for x in data.get("answers", []):
            r_new, q_new = translate_qid(state, page_id, x.get("qid"))
            if r_new and x.get("status") not in (None, "skipped"):
                rp = x.get("reply")
                record(state, r_new, q_new, x.get("answer") or "", x.get("status"), None, "file-replaced", str(path),
                       reply=rp if rp is not None else "")
                r_new["read_at"] = r_new.get("read_at") or now_iso()
                done.append((r_new, f"{x.get('qid')} -> {q_new}"))
        refresh_status(state)
        save_state(st, state)
        write_index(st)
        print(f"file: {path} (a replaced page's answers, moved to this session's cards: {', '.join(d[1] for d in done) or 'none'})")
        for r_new in {id(d[0]): d[0] for d in done}.values():
            print_answers(state, r_new)
        return 0
    if not rnd:
        other = find_round_any(st, page_id)
        if other:
            s2 = other[0]
            print(f"NOT YOURS: {page_id} is {s2.get('session_name')}'s page (session {s2.get('session_id', '')[:8]}, "
                  f"{s2.get('account')}), not this session's ({ctx['session_name']}, {ctx['session_id'][:8]}). Nothing recorded.")
        else:
            print(f"unknown page id {page_id}: no session on this computer asked it. Nothing recorded.")
        return 3
    if data is None:
        hits = find_answers(st, page_id, since=dt.datetime.fromisoformat(rnd["created"]).timestamp() - 5)
        if not hits:
            where = ([str(page_folder(st, page_id))] if page_folder(st, page_id) else []) + list(st["downloads"])
            print(f"no answers file yet for {page_id} in {' or '.join(where)}")
            return 2
        path, data = hits[0]
        if len(hits) > 1:
            print(f"note: {len(hits)} answers files for this page; using the newest: {path.name} "
                  f"(older: {', '.join(h[0].name for h in hits[1:])})")
    if data["kind"] == "ask-page-answers":
        if data.get("session_id") != state["session_id"]:
            print(f"NOT YOURS: the file names session {str(data.get('session_id'))[:8]}, this is {state['session_id'][:8]}")
            return 3
        if data.get("round") != rnd["round"]:
            print(f"round mismatch: file says {data.get('round')}, page {page_id} is round {rnd['round']}")
            return 3
        if data.get("items_hash") != rnd["items_hash"]:
            print(f"WARNING: items hash differs (file {data.get('items_hash')}, page {rnd['items_hash']}) - "
                  "the page was changed after it was built; reading by question id")
        qids = [i["qid"] for i in rnd["items"]]
        if data.get("question_ids") and data["question_ids"] != qids:
            print(f"WARNING: question ids differ: file {data['question_ids']} vs page {qids}")
        if data.get("dismissed"):
            rnd["dismissed"] = True
        for x in data.get("answers", []):
            rp = x.get("reply")
            r_new, q_new = translate_qid(state, rnd["id"], x.get("qid")) if rnd.get("superseded_by") else (None, None)
            r_rec, q_rec = (r_new, q_new) if r_new else (rnd, x.get("qid"))   # a replaced card: its replacement
            record(state, r_rec, q_rec, x.get("answer") or "", x.get("status") or status_of(x.get("answer")),
                   None if r_new else x.get("choice"), "file", str(path), reply=rp if rp is not None else "")
    else:
        for qid, ans in parse_lines(data["text"].split("\n", 1)[1] if "\n" in data["text"] else ""):
            record(state, rnd, qid, ans, status_of(ans), None, "file-text", str(path))
    if str(path) not in rnd["answers_files"]:
        rnd["answers_files"].append(str(path))
    rnd["read_at"] = now_iso()
    refresh_status(state)
    save_state(st, state)
    write_index(st)
    print(f"file: {path}")
    print_answers(state, rnd)
    return 0


def cmd_wait(a) -> int:
    st = load_settings()
    ctx = session_context(a)
    state = load_state(st, ctx)
    page_id = a.id or (state["rounds"][-1]["id"] if state["rounds"] else None)
    rnd = next((r for r in state["rounds"] if r["id"] == page_id), None)
    if not rnd:
        print(f"{page_id} is not one of this session's pages")
        return 3
    # the sunset: --until, else the page's own; "none" = the old watch that only stops at --timeout
    until_s = (getattr(a, "until", None) or "").strip()
    until_at = None
    if until_s and until_s.lower() != "none" and not rnd.get("sunset"):
        # a page with no sunset has recommendations, not defaults: `--until 18:00`, meant as "watch until 6 PM", would
        # record every starred option as the user's answer
        print(f"error: {page_id} has no sunset: it waits for a real answer, and --until would record every starred "
              f"option as one. Watch it with --until none --timeout 24h (or rebuild it with SUNSET if its cards "
              f"may take their defaults)")
        return 1
    if until_s and until_s.lower() != "none":
        try:
            until_at = parse_clock(until_s)
        except ValueError as e:
            print(f"--until {until_s}: {e}")
            return 1
    elif not until_s and rnd.get("sunset"):
        until_at = _from_iso(rnd["sunset"])
    seen = {f: os.path.getmtime(f) for f in rnd.get("answers_files", []) if os.path.exists(f)}
    created = dt.datetime.fromisoformat(rnd["created"]).timestamp() - 5
    deadline = until_at.timestamp() if until_at else time.time() + parse_duration(a.timeout)
    poll = float(st.get("wait_poll_seconds", 2))
    where = ([str(page_folder(st, page_id))] if page_folder(st, page_id) else []) + list(st["downloads"])
    print(f"waiting for {page_id}.answers.json in {' or '.join(where)} (until {time.strftime('%I:%M %p', time.localtime(deadline))})"
          + (" - then the cards nobody answered take their default" if until_at else ""), flush=True)

    def sunset_hint() -> None:
        if not until_at:
            return
        s = load_state(st, ctx)
        r = next((x for x in s["rounds"] if x["id"] == page_id), None)
        left = [i["qid"] for i in (r or {}).get("items", []) if _defaultable(s, r, i)]
        if left:
            soon = until_at > dt.datetime.now().astimezone()
            print(f"-- {', '.join(left)}: no answer yet; at the sunset ({clock(until_at)}) they take their default - start "
                  f"the watch again (wait {page_id})" + ("" if soon else ": the sunset has passed, so it takes them at once"))

    while True:                                   # at least one look for the answers, even past the sunset
        for f, d in find_answers(st, page_id, since=created):
            if seen.get(str(f)) == f.stat().st_mtime:
                continue
            time.sleep(0.5)                       # let the browser finish the rename
            print(f"answers arrived: {f}", flush=True)
            if a.no_read:
                return 0
            ns = argparse.Namespace(target=str(f), paste=False, text=None, session_id=ctx["session_id"],
                                    session_name=ctx["session_name"], account=ctx["account"])
            rc = cmd_read(ns)
            sunset_hint()
            return rc
        s = load_state(st, ctx)                   # answered by pasted lines meanwhile?
        r2 = next((r for r in s["rounds"] if r["id"] == page_id), None)
        if r2 and r2.get("read_at") and r2["read_at"] != rnd.get("read_at"):
            print("answered in the terminal (pasted lines) - stopping the watch")
            sunset_hint()
            return 0
        if time.time() >= deadline:
            break
        time.sleep(max(0.05, min(poll, deadline - time.time())))
    if until_at:
        return take_defaults(st, ctx, page_id, when=until_at)
    print(f"still no answers for {page_id} - start the watch again or ask in one line")
    return 4


def parse_duration(s: str) -> float:
    m = re.fullmatch(r"(\d+(?:\.\d+)?)([smhd]?)", s.strip())
    if not m:
        raise SystemExit(f"bad duration {s}")
    return float(m.group(1)) * {"": 1, "s": 1, "m": 60, "h": 3600, "d": 86400}[m.group(2)]


def cmd_carry(a) -> int:
    st = load_settings()
    state = load_state(st, session_context(a))
    if not state["rounds"]:
        print("this session has no ask pages")
        return 2
    rnd = state["rounds"][-1]
    items = [{"id": it["key"], "title": it["title"], "context": it.get("context"), "options": it.get("options"),
              "recommend": it.get("recommend"), "question": it["question"],
              **({"default": it["default"]} if it.get("default") is not None and not it.get("options") else {}),
              **({"waits": True} if it.get("waits") else {})} for it in open_items(state, rnd)]
    for it in items:
        a_ = state["answers"].get(it["id"])
        print(f"{it['id']} ({it['title']}): {'later' if a_ and a_['status'] == 'later' else 'not answered'}")
    if not items:
        print("nothing to carry: every item of the last round is answered")
    if a.into:
        p = Path(a.into)
        spec = json.loads(p.read_text(encoding="utf-8")) if p.exists() else {"summary": [], "items": [], "fyi": []}
        have = {str(i.get("id")) for i in spec.get("items", [])}
        spec.setdefault("items", []).extend(i for i in items if i["id"] not in have)
        _atomic_write(p, json.dumps(spec, indent=1, ensure_ascii=False))
        print(f"carried {len(items)} item(s) into {p}")
    write_index(st)
    return 0


def cmd_status(a) -> int:
    st = load_settings()
    state = load_state(st, session_context(a))
    print(f"{state['session_name']} ({state['account']}, {state['session_id'][:8]}): {len(state['rounds'])} round(s)")
    for r in state["rounds"]:
        ans, later, total = round_counts(state, r)
        sun = ""
        if r.get("sunset"):
            sun = f"  sunset {clock(_from_iso(r['sunset']))}" + (" (passed, defaults taken)" if r.get("sunset_taken") else "")
        print(f"  r{r['round']} {r['status']:9} {ans}/{total} answered{f', {later} later' if later else ''}  {r['id']}{sun}")
    return 0


# ---------------------------------------------------------------- the feedback log
# One JSON line per signal in <state_dir>/feedback.jsonl: every Explain reply (the card, as it was), every build that
# tripped a one-pass check or was refused, and the user's own comments on how they were asked (`feedback add`).
# `feedback` reads it back, grouped, for whoever writes the next cards.

def feedback_path() -> Path:
    return Path(load_settings()["state_dir"]) / "feedback.jsonl"


def log_feedback(kind: str, **fields) -> None:
    try:
        p = feedback_path()
        p.parent.mkdir(parents=True, exist_ok=True)
        with open(p, "a", encoding="utf-8", newline="\n") as f:
            f.write(json.dumps({"at": now_iso(), "kind": kind, **fields}, ensure_ascii=False) + "\n")
    except Exception:
        pass                                                    # never in the way of asking or reading


def cmd_feedback(a) -> int:
    if a.action == "add":
        ctx = session_context(a)
        log_feedback("user", session=ctx["session_name"], session_id=ctx["session_id"][:8], page=a.id,
                     text=" ".join(a.text))
        print("noted in", feedback_path())
        return 0
    p = feedback_path()
    rows = []
    if p.exists():
        for line in p.read_text(encoding="utf-8").splitlines():
            try:
                rows.append(json.loads(line))
            except Exception:
                continue
    if a.since:
        rows = [r for r in rows if r.get("at", "") >= a.since]
    print(f"{p}: {len(rows)} entries")
    said = [r for r in rows if r["kind"] == "user"]
    if said:
        print(f"\nthe user on how they were asked ({len(said)}):")
        for r in said[-30:]:
            print(f"  {r['at'][:16]} {r.get('session')}: {r.get('text')}")
    ex = [r for r in rows if r["kind"] == "explain"]
    if ex:
        print(f"\n'Explain' replies ({len(ex)}) - cards that were too thin, by session:")
        by = {}
        for r in ex:
            by.setdefault(r.get("session"), []).append(r)
        for s_, lst in sorted(by.items(), key=lambda x: -len(x[1])):
            print(f"  {s_}: {len(lst)}")
            for r in lst[-5:]:
                print(f"    {r.get('qid')} {r.get('title')!r}: {str(r.get('question'))[:90]}")
    bf = [r for r in rows if r["kind"] == "build-flags"]
    if bf:
        kinds = {}
        for r in bf:
            for f in r.get("flags", []):
                k = re.sub(r"^item \d+: |^r\d+-Q\d+[a-z]?: ", "", f)
                k = re.sub(r":? '.*$", "", k).replace("one pass - ", "")
                kinds[k] = kinds.get(k, 0) + 1
        print(f"\nbuild checks that fired ({len(bf)} builds, {sum(1 for r in bf if r.get('refused'))} refused):")
        for k, c in sorted(kinds.items(), key=lambda x: -x[1])[:15]:
            print(f"  {c:4}  {k}")
    return 0


def cmd_replies(a) -> int:
    """How often each reply button was picked on pages (every session's state), and the order in use."""
    st = load_settings()
    picks = {c: 0 for c in REPLIES}
    for s_ in all_states(st):
        for ans in s_.get("answers", {}).values():
            if ans.get("reply") in picks:
                picks[ans["reply"]] += 1
    order = reply_order(st)
    print("order now: " + ", ".join(REPLIES[c]["label"] for c in order))
    for c in order:
        n = picks[c] + (picks.get("all", 0) if c == "both" else 0)
        print(f"  {REPLIES[c]['label'] + (' / All' if c == 'both' else ''):13} picked {n:3}")
    if a.reorder:
        picks["both"] += picks.pop("all", 0)
        new = sorted((c for c in REPLIES if c not in ("none", "all")), key=lambda c: (-picks[c], -REPLIES[c]["prior"]))
        cur = json.loads(SETTINGS_FILE.read_text(encoding="utf-8")) if SETTINGS_FILE.exists() else {}
        cur["reply_order"] = new
        _atomic_write(SETTINGS_FILE, json.dumps(cur, indent=1))
        print("new order: " + ", ".join(REPLIES[c]["label"] for c in new + ["none"]))
    return 0


def cmd_threshold(a) -> int:
    """What this session should do with N items: the effective threshold, and why."""
    st = load_settings()
    n, why = effective_threshold(st)
    if n >= NEVER:
        print(f"threshold: none ({why})")
        print("  every ask: terminal text, context first and the question last; build no page")
    else:
        print(f"threshold: {n} ({why})")
        print(f"  more than {n} item(s): a page (build)" + ("" if n else "; 0 = every ask is a page, never terminal text"))
    if 0 < n < NEVER:
        print(f"  {n} or fewer: terminal text, context first and the question last"
              + (" - and build --background, so the deck's asks tile lists it too"
                 if in_deck() and st.get("deck_background", True) else ""))
    if st.get("picker") == "pane":
        print("  the built-in question picker (AskUserQuestion): do not use it, ask on a page (the deck's setting)")
    print(f"in the Flight Deck: {'yes' if in_deck() else 'no'}; the deck is running: {'yes' if st['_deck'] else 'no'}")
    return 0


def cmd_settings(a) -> int:
    cur = {}
    if SETTINGS_FILE.exists():
        cur = json.loads(SETTINGS_FILE.read_text(encoding="utf-8"))
    for kv in a.set or []:
        k, _, v = kv.partition("=")
        if k not in DEFAULT_SETTINGS:
            print(f"unknown setting {k}; known: {', '.join(DEFAULT_SETTINGS)}")
            return 1
        try:
            cur[k] = json.loads(v)
        except json.JSONDecodeError:
            cur[k] = v
    if a.set:
        _atomic_write(SETTINGS_FILE, json.dumps(cur, indent=1))
    print(json.dumps(load_settings(), indent=1, default=str))
    return 0


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(prog="ask_page.py", description=__doc__.split("\n\n")[0])
    ap.add_argument("--session-id")
    ap.add_argument("--session-name")
    ap.add_argument("--account", help="the account (or program) the deck shows beside the session")
    sub = ap.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("build")
    b.add_argument("spec")
    b.add_argument("--no-open", action="store_true", help="do not open the page (the user is away: send them the file)")
    b.add_argument("--no-carry", action="store_true", help="do not carry last round's open items")
    b.add_argument("--background", action="store_true",
                   help="at or under the threshold, in the deck: build and list the page, don't open it; the terminal ask stays the default")
    b.add_argument("--source", default="skill", help="who asked: skill (default) or picker (a hook on the question picker)")
    b.add_argument("--force-replaces", action="store_true", help="keep a replaces: whose old card has another card's title")
    b.add_argument("--force", action="store_true", help="build even though the deck's settings say not to (the user "
                   "asked for a page), or push out a page that still has unsent answers (only when the user says so)")
    b.add_argument("--sunset", help="HH:MM or +MIN: when the cards nobody answered take their default (the spec's SUNSET line)")
    b.add_argument("--check", action="store_true",
                   help="run every check on the spec and make no page (exit 0 clean, 3 warnings, 1 errors)")
    b.add_argument("--ok-warnings", action="store_true",
                   help="build although a warning fired (only for a warning that is wrong for this card): without it, "
                        "a warning means no page (exit 3)")
    w = sub.add_parser("wait")
    w.add_argument("id", nargs="?")
    w.add_argument("--timeout", default="8h")
    w.add_argument("--no-read", action="store_true")
    w.add_argument("--until", help="HH:MM or +MIN (default: the page's sunset; 'none' = no sunset): then the cards nobody "
                   "answered take their default, recorded as 'sunset - default taken', exit 0. Only on a page built "
                   "with a sunset; on any other page it refuses (exit 1)")
    r = sub.add_parser("read")
    r.add_argument("target", nargs="?", help="page id or answers file (default: this session's latest page)")
    r.add_argument("--paste", action="store_true", help="answers as 'Qn (title): answer' lines on stdin")
    r.add_argument("--text", help="the same lines as an argument")
    r.add_argument("--from-deck", action="store_true",
                   help="take the answers from the deck's saved drafts (the user says they are there but never pressed Done)")
    c = sub.add_parser("carry")
    c.add_argument("--into", help="append the carried items to this spec file")
    sub.add_parser("status")
    sub.add_parser("threshold", help="the threshold in force here (the deck's setting inside the deck) and what it means")
    sp = sub.add_parser("supersede", help="mark a page replaced (by hand); --by matches cards so drafts carry over")
    sp.add_argument("old")
    sp.add_argument("--by")
    sp.add_argument("--note")
    sp.add_argument("--force", action="store_true", help="even if there are unsent answers on it in the deck (only when the user says so)")
    sub.add_parser("stale", help="pages still waiting whose session has ended")
    sd = sub.add_parser("save-drafts", help="save what was entered in the deck as a DRAFT file (not sent)")
    sd.add_argument("id", nargs="?", help="the page (default: every page with drafts in the deck)")
    dr = sub.add_parser("drafts", help="READ-ONLY: what the user had entered on a page and never sent (its DRAFT copies)")
    dr.add_argument("id", nargs="?", help="the page (default: this session's pages and the pages they replaced)")
    rr = sub.add_parser("rerender", help="rebuild open pages with the current template")
    rr.add_argument("--all", action="store_true", help="every page, not only open / partly answered ones")
    i = sub.add_parser("index")
    i.add_argument("--open", action="store_true")
    o = sub.add_parser("open")
    o.add_argument("target", nargs="?")
    fb = sub.add_parser("feedback", help="the feedback log: Explain replies, build checks, the user's comments")
    fb.add_argument("action", nargs="?", choices=["show", "add"], default="show")
    fb.add_argument("text", nargs="*", help="add: the user's words about how they were asked")
    fb.add_argument("--id", help="add: the page it was about")
    fb.add_argument("--since", help="show: only entries from this ISO date on")
    rp = sub.add_parser("replies", help="the reply-button picks and the button order")
    rp.add_argument("--reorder", action="store_true", help="re-rank the buttons by the picks (See below stays last)")
    s = sub.add_parser("settings")
    s.add_argument("--set", nargs="*")
    a = ap.parse_args(argv)
    if a.cmd in ("build", "read", "wait", "carry", "supersede") and not state_writable(load_settings()):
        print(f"cannot write the ask-page state in {load_settings()['state_dir']}: nothing was built or read. In a command "
              "sandbox, run the SAME command again outside it.")
        return 8
    return {"build": cmd_build, "wait": cmd_wait, "read": cmd_read, "carry": cmd_carry, "status": cmd_status,
            "index": cmd_index, "rerender": cmd_rerender, "supersede": cmd_supersede, "stale": cmd_stale,
            "save-drafts": cmd_save_drafts, "drafts": cmd_drafts, "open": cmd_open, "threshold": cmd_threshold, "settings": cmd_settings, "replies": cmd_replies,
            "feedback": cmd_feedback}[a.cmd](a)


if __name__ == "__main__":
    sys.exit(main())
