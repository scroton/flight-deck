"""ask.py - a Gemini (agy) session asks on an ask page: ask_page.py beside this file, run as THIS conversation.

    python ask.py --session-id <your conversation id> [--name "<tile title>"] build <spec.txt> [--background | --no-open]
    python ask.py --session-id <id> wait <page id>        (in the background; ends at Done)
    python ask.py --session-id <id> read <page id> [--text "Q1: ..." | --paste | --from-deck]
    python ask.py --session-id <id> threshold | drafts [<page id>] | supersede <old id> --by <new id> | status

A Gemini session has no session id in its environment, so it gives its own conversation id (the uuid in the path of its
artifact folder, brain/<conversation id>/): the page then shows under this session in the Flight Deck's asks tile, and the
answers come back to it. Everything after the options is ask_page.py's own; see its help. Exit 2 = wrong arguments here,
8 = run inside the command sandbox, which hides the state folder: run the same command again outside it.

ask_page.py and templates/ are the same files as in the Claude skill of this name.
"""
import os
import re
import sys
from pathlib import Path

UUID = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", re.I)


def main(argv: list) -> int:
    sid, name, rest = "", "", list(argv)
    while len(rest) >= 2 and rest[0] in ("--session-id", "--name"):       # only before the subcommand
        if rest[0] == "--session-id":
            sid = rest[1].strip()
        else:
            name = rest[1].strip()
        rest = rest[2:]
    if not rest or rest[0] in ("-h", "--help"):
        print(__doc__)
        return 0 if rest else 2
    if not UUID.match(sid):
        print("ask.py: give --session-id <your conversation id> first (the uuid in your artifact folder's path)",
              file=sys.stderr)
        return 2
    os.environ["ASK_PAGE_SESSION_ID"] = sid.lower()
    os.environ["ASK_PAGE_SESSION_NAME"] = name or "gemini-" + sid[:8].lower()
    os.environ["ASK_PAGE_ACCOUNT"] = "gemini"
    # the `wait` line that build prints must come back through this file - run by the interpreter that runs this one:
    # on Windows a bare `python` is often the Store's stub, which starts nothing (2026-12-27, a Gemini session's own
    # check). `& "<path>"` is how PowerShell, agy's shell on Windows, runs a quoted program path.
    py = (f'& "{sys.executable}"' if sys.executable else "python") if sys.platform == "win32" else "python3"
    os.environ["ASK_PAGE_COMMAND"] = py + f' "{Path(__file__).resolve()}" --session-id {sid.lower()}'
    sys.dont_write_bytecode = True                     # no __pycache__ in the skill's folder
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import ask_page
    return ask_page.main(rest)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
