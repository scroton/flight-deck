#!/usr/bin/env python3
"""since.py - where a summary starts: the last thing the PERSON wrote to this session, read from its own transcript.

    python since.py [--session-id <id>] [--file <transcript.jsonl>] [--last 4]

Prints the message the summary starts from (its time and words), what the person added while that turn ran, and the
messages before it. Not the person, and skipped: a line from the deck's board, a message of a connected session, a send
page's text, the deck's own notes and carry-on lines, timers, finished background tasks, another session's message, and
/compact with the other commands that only steer the session. It reads a Claude session's transcript and a Gemini session's
(a Gemini session names itself: --session-id <its conversation id>). The request for this summary is skipped too. Answers to an
ask page are the person's word, but not a message a summary starts from: they are listed, and belong in it. Reads only. Exit 0 = found, 2 = no transcript, 3 = no such message.
"""
import argparse
import glob
import json
import os
import re
import sys
from datetime import datetime
from pathlib import Path

# how a line the deck typed begins (it arrives as if the person had typed it)
DECK = re.compile(r"^(\[board[\s\]]|\[send page|\u27e6\u21c4|A note from the deck|Carry on: open|PAUSE: the Flight Deck|"
                  r"RESUME: the Flight Deck|This session is being continued from)")
AUTO = re.compile(r"^<(task-notification|cross-session|agent-message|local-command|bash-|system-reminder|artifact-cont)")
STEER = {"compact", "prep-compact", "clear", "model", "effort", "rename", "context", "cost", "usage", "status", "config",
         "fast", "help", "login", "resume", "exit", "summarize-ask"}
# answers to an ask page: the line its Done types, its lines pasted (headed by the page's id, or bare), "I answered it"
ANSWERS = re.compile(r"^(My answers are saved in (a|\d+) files?\b|ask_[\w-]+_[0-9a-f]{8}_r\d+_\d{4}-\d{4}_[0-9a-f]{4}\b|"
                     r"((r\d+-)?[QC]\d+[a-z]? \([^\n]*\): [^\n]*(\n|$))+$|"
                     r"(i('ve| have)? )?answered( (it|them|(the|your) (page|ask|asks|questions?)))?[.!]?$)", re.I)
PASTED = re.compile(r"</?pasted_content[^>]*>")
# a Gemini session's record: what was typed stands in this tag, before what the program adds to it
TYPED = re.compile(r"\A\s*<USER_REQUEST>\n?(.*?)\n?</USER_REQUEST>", re.S)


def words(content) -> str:
    if isinstance(content, str):
        return content
    if not isinstance(content, list) or any(isinstance(b, dict) and b.get("type") == "tool_result" for b in content):
        return ""
    return " ".join(b.get("text", "") for b in content if isinstance(b, dict))


def theirs(text: str, origin) -> str:
    """The person's words in this record, or '' when it is not theirs."""
    text = PASTED.sub("", text or "").strip()
    cmd = re.search(r"<command-name>/?([\w:-]+)</command-name>", text)
    if cmd:
        if cmd.group(1).split(":")[-1] in STEER:
            return ""
        args = re.search(r"<command-args>(.*?)</command-args>", text, re.S)
        return f"/{cmd.group(1)} {args.group(1).strip() if args else ''}".strip()
    if origin != "human" or not text or DECK.match(text) or AUTO.match(text):
        return ""
    return "" if re.match(r"^/summarize-ask\b", text) else text


def steered(text: str) -> str:
    """A command typed as it stands (Gemini's record has no tags for one): '' when it only steers the session."""
    cmd = re.match(r"^/([\w:-]+)(?=\s|$)", text)
    return "" if cmd and cmd.group(1).split(":")[-1] in STEER else text


def messages(path: Path) -> list:
    """[(time, words, sent while a turn ran, answers to an ask page)] in the order they were sent."""
    out = []
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            if '"user"' not in line and '"queued_command"' not in line and '"USER_INPUT"' not in line:
                continue
            try:
                d = json.loads(line)
            except ValueError:
                continue
            if not isinstance(d, dict) or d.get("isSidechain") or d.get("isMeta"):
                continue
            if d.get("type") == "USER_INPUT":
                typed = TYPED.match(str(d.get("content") or "")) if d.get("source") == "USER_EXPLICIT" else None
                text = steered(theirs(typed.group(1), "human")) if typed else ""
                if text:
                    out.append((d.get("created_at") or "", text, False, bool(ANSWERS.match(text))))
                continue
            att = d.get("attachment") if isinstance(d.get("attachment"), dict) else {}
            if d.get("type") == "user" and isinstance(d.get("message"), dict):
                src, content, mid = d, d["message"].get("content"), False
            elif att.get("type") == "queued_command" and not att.get("isMeta"):
                src, content, mid = att, att.get("prompt"), True
            else:
                continue
            origin = src.get("origin")
            text = theirs(words(content), origin.get("kind") if isinstance(origin, dict) else origin)
            if text:
                out.append((d.get("timestamp") or "", text, mid, bool(ANSWERS.match(text))))
    return out


def transcript(sid: str):
    dirs = [Path(os.environ["CLAUDE_CONFIG_DIR"])] if os.environ.get("CLAUDE_CONFIG_DIR") else []
    dirs += [Path.home() / ".claude", *sorted(Path.home().glob(".claude-*"))]
    hits = {f for d in dirs for f in glob.glob(str(d / "projects" / "*" / f"{glob.escape(sid)}.jsonl"))}
    if not hits:
        name = glob.escape(sid)
        hits = {f for d in Path.home().glob(".gemini*") for f in glob.glob(str(d / "*" / "brain" / name / ".system_generated" / "logs" / "transcript_full.jsonl"))}
    return Path(max(hits, key=os.path.getmtime)) if hits else None      # a moved session has older copies


def clock(stamp: str) -> str:
    try:
        t = datetime.fromisoformat(stamp.replace("Z", "+00:00")).astimezone()
    except ValueError:
        return stamp or "?"
    return f"{t:%a %b} {t.day}, {t.hour % 12 or 12}:{t:%M %p}"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--session-id", default=os.environ.get("CLAUDE_CODE_SESSION_ID", ""))
    ap.add_argument("--file")
    ap.add_argument("--last", type=int, default=4, help="how many messages to show in all")
    a = ap.parse_args()
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    path = Path(a.file) if a.file else transcript(a.session_id) if a.session_id else None
    if not path or not path.is_file():
        print("no transcript of this session found: start from the last message of theirs you can see")
        return 2
    msgs = messages(path)
    starts = [i for i, m in enumerate(msgs) if not m[2] and not m[3]] or [i for i, m in enumerate(msgs) if not m[3]]
    if not starts:
        print("the person has sent nothing in this session yet")
        return 3
    at = starts[-1]
    show = lambda m: f"{clock(m[0])}: {' '.join(m[1].split())[:600]}"
    print("SUMMARY STARTS AFTER: " + show(msgs[at]))
    for m in msgs[at + 1:]:
        print(("  answered on an ask page since: " if m[3] else "  added while you worked: ") + show(m))
    before = [m for m in msgs[:at] if not m[3]]
    for m in reversed(before[len(before) - max(0, a.last - 1):] if a.last > 1 else []):
        print("  before that: " + show(m))
    return 0


if __name__ == "__main__":
    sys.exit(main())
