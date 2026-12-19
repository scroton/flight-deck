"""Build a local ask-page artifact from a fresh round of the host's JSON spec.

In a Flight Deck tile (CLAUDE_DECK_ASKS and CLAUDE_DECK_TILE set by the deck) the page and its state go into the
tile's own ask folder, CLAUDE_DECK_ASKS (<the session's start folder>/.flight-deck/asks), and the deck lists it in its
asks tile, marks the tile and types one line when the user presses Done. Outside a tile: the folder given, as before.
"""
import argparse
import hashlib
import html
import json
import os
import re
import secrets
from datetime import datetime
from pathlib import Path

TEMPLATE = Path(__file__).resolve().parents[1] / "templates" / "page.html"
REPLIES = {
    "explain": ("Explain", "explain more", "later"),
    "later": ("Later", "later", "later"),
    "check": ("Check first", "check first", "answered"),
    "both": ("Both", "both", "answered"),
    "all": ("All", "all of them", "answered"),
    "drop": ("Drop it", "drop it", "dropped"),
    "yourcall": ("Your call", "your call", "answered"),
    "remind": ("Remind me", "remind me later", "later"),
    "workaround": ("Workaround", "work around it for now", "answered"),
    "after": ("After others", "after the others", "later"),
    "none": ("See below", "", "answered"),
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def text(value):
    require(isinstance(value, str) and value.strip(), "Expected non-empty text")
    return value.strip()


def esc(value):
    return html.escape(text(value)).replace("\n", "<br>")


def lines(value):
    return value if isinstance(value, list) else [value]


def section(kind, title, value):
    if not value:
        return ""
    rows = "".join(f"<li>{esc(v)}</li>" for v in lines(value))
    return f'<section class="{kind}"><h2>{title}</h2><ul>{rows}</ul></section>'


def card(src, n, rnd):
    require(set(src) <= {"title", "context", "question", "options", "recommend",
                         "multi", "waits"}, "Only fresh, independent cards are supported")
    q = f"Q{n}"
    title, question = text(src["title"]), text(src["question"])
    require(question.endswith("?"), f"{q} needs a direct question")
    context = "".join(f"<p>{esc(v)}</p>" for v in lines(src["context"]))
    require(context, f"{q} needs its own context")
    multi = src.get("multi", False)
    require(type(multi) is bool, "multi must be a boolean")
    rec = src.get("recommend")
    options, rows, keys = [], [], set()
    for opt in src.get("options", []):
        key, label = text(opt["key"]), text(opt["label"])
        require(re.fullmatch("[a-z]", key) and key not in keys, "Use unique a-z option keys")
        keys.add(key)
        options.append({"key": key, "label": label})
        style = ' rec' if key == rec else ''
        tip = ' title="Recommended"' if style else ''
        role = "checkbox" if multi else "radio"
        rows.append(f'<button type="button" class="opt{style}" data-pick="{key}"{tip} '
                    f'role="{role}" aria-checked="false"><span class="okey">{key}</span>'
                    f'<span class="otext"><span class="olabel">{esc(label)}</span>'
                    f'<span class="cons"> - {esc(opt["consequence"])}</span></span></button>')
    require(rec is None or rec in keys, f"{q} recommendation must match an option")
    require(len(options) != 1, "Give a real choice or use a free-text card")
    chips = []
    for code, (label, fill, _) in REPLIES.items():
        if (code == "all" and len(options) < 3) or (code == "both" and len(options) >= 3):
            continue
        disabled = " disabled" if code == "both" and len(options) < 2 else ""
        css = " none" if code == "none" else ""
        chips.append(f'<button type="button" class="reply{css}" data-pick="r:{code}" '
                     f'role="radio" aria-checked="false" title="{esc(fill or label)}"'
                     f'{disabled}>{esc(label)}</button>')
    obj = dict(qid=q, key=f"r{rnd}-{q}", title=title, question=question, options=options,
               recommend=rec, multi=multi, default=None, waits=True, prodlog_qid=None)
    mode = "group" if multi else "radiogroup"
    pick = '<span class="chip">pick any</span>' if multi else ""
    markup = f"""
<article class="card" id="{q}" data-qid="{q}">
<div class="cardhead"><span class="qid">{q}</span><h3>{esc(title)}</h3><span class="state chip">open</span></div>
<div class="context">{context}</div>
<div class="options" role="{mode}" aria-label="{q} options">{''.join(rows)}</div>
<div class="replies">{''.join(chips)}</div>
<p class="question">{esc(question)} {pick}</p>
<textarea rows="2" spellcheck="true" aria-label="{q} answer" placeholder="Your answer to {q}"></textarea>
<div class="tools"><button type="button" class="copy">Copy</button><span class="note"></span></div>
</article>"""
    return obj, markup


def render(spec, sid, name, rnd):
    require(set(spec) <= {"title", "summary", "items", "fyi"}, "Unsupported page directive")
    require(isinstance(spec["items"], list) and spec["items"], "No questions")
    title = text(spec.get("title") or "Questions and decisions")
    items, cards = zip(*(card(s, i, rnd) for i, s in enumerate(spec["items"], 1)))
    canon = [dict(qid=i["qid"], title=i["title"], question=i["question"],
                  options=[[o["key"], o["label"]] for o in i["options"]]) for i in items]
    digest = hashlib.sha256(json.dumps(canon, sort_keys=True, ensure_ascii=False)
                            .encode("utf-8")).hexdigest()[:16]
    now = datetime.now().astimezone()
    page_id = f"ask_{name}_{sid[:8]}_r{rnd}_{now:%m%d-%H%M}_{secrets.token_hex(2)}"
    replies = {k: dict(label=a, fill=b, status=c) for k, (a, b, c) in REPLIES.items()}
    data = dict(id=page_id, session_id=sid, session_name=name, account="local",
                round=rnd, asked_at=now.isoformat(timespec="seconds"), items_hash=digest,
                superseded_by=None, inherits={}, sunset=None, mirror=None, replies=replies, items=items)
    parts = dict(TITLE=esc(title), H1=esc(title), META=f"{name} &middot; round {rnd}",
                 ASKED=now.strftime("%Y-%m-%d %H:%M %z"), N=str(len(items)), THEMEDEF="dark",
                 SUMMARY=section("summary", "Summary", spec.get("summary")),
                 FYI=section("fyi", "FYI", spec.get("fyi")), REPLACED="", SUNSET="",
                 CARDS="".join(cards), ID=page_id, HASH=digest,
                 DATA=json.dumps(data, ensure_ascii=False).replace("<", "\\u003c"))
    template = TEMPLATE.read_text(encoding="utf-8-sig")
    page = re.sub(r"__([A-Z]+)__", lambda m: parts[m[1]], template)
    return page, page_id, digest


def deck_state(folder, sid, name, rnd, page_path, page_id, digest, title, items, tile, kind):
    """The tile's ask folder's state file (<sid>.json), the shape the deck's ask feed reads: this round added, an
    earlier open round of this session marked as replaced by it. Written whole through a temporary file."""
    path = folder / (sid + ".json")
    try:
        state = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        state = {}
    if not isinstance(state, dict) or state.get("deck_tile") != tile:
        state = {}
    rounds = [r for r in state.get("rounds", []) if isinstance(r, dict)]
    for r in rounds:
        if r.get("status") in ("open", "partial") and not r.get("superseded_by"):
            r["superseded_by"] = page_id
    rounds.append(dict(round=rnd, id=page_id, page=str(page_path), created=datetime.now().astimezone().isoformat(timespec="seconds"),
                       title=title, items_hash=digest, items=items, status="open", source="page"))
    out = dict(session_id=sid, session_name=name, account=kind, deck_tile=tile, rounds=rounds, answers=state.get("answers", {}))
    tmp = folder / (sid + ".json.tmp")
    tmp.write_text(json.dumps(out, ensure_ascii=False, indent=1), encoding="utf-8")
    os.replace(tmp, path)
    return path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("spec", type=Path)
    parser.add_argument("folder", type=Path, nargs="?", help="Existing approved output directory (outside a deck tile)")
    parser.add_argument("--session-id", default=None)
    parser.add_argument("--session-name", default="local")
    parser.add_argument("--round", type=int, default=1)
    args = parser.parse_args()
    deck_dir, tile = os.environ.get("CLAUDE_DECK_ASKS", ""), os.environ.get("CLAUDE_DECK_TILE", "")
    in_deck = bool(deck_dir and tile)
    sid = args.session_id or secrets.token_hex(16)
    name = re.sub(r"[^A-Za-z0-9-]", "-", args.session_name) if in_deck else args.session_name
    try:
        require(re.fullmatch(r"[A-Za-z0-9_-]{8,128}", sid), "Invalid session identifier")
        require(re.fullmatch(r"[A-Za-z0-9_-]{1,64}", name), "Invalid session label")
        if in_deck:   # the deck's page id wants 8 lowercase hex characters first in the session identifier
            require(re.fullmatch(r"[0-9a-f]{8}[A-Za-z0-9_-]*", sid), "In a deck tile the session identifier starts with 8 lowercase hex characters")
        folder = Path(deck_dir) if in_deck else args.folder
        require(folder is not None, "Give an output directory")
        if in_deck:
            folder.mkdir(parents=True, exist_ok=True)
        require(args.round > 0 and folder.is_dir(), "Check round and output directory")
        spec = json.loads(args.spec.read_text(encoding="utf-8-sig"))
        page, page_id, digest = render(spec, sid, name, args.round)
        dest = folder / (page_id + ".html")
        with dest.open("x", encoding="utf-8", newline="") as f:
            f.write(page)
        result = dict(page=str(dest.resolve()), id=page_id, session_id=sid, round=args.round, items_hash=digest)
        if in_deck:
            # the cards' own qids and keys (card(): Q1 / r<round>-Q1, ...), which the answers are keyed by
            items = [dict(key=f"r{args.round}-Q{i}", qid=f"Q{i}", title=text(s.get("title")), question=text(s.get("question")))
                     for i, s in enumerate(spec["items"], 1)]
            state = deck_state(folder, sid, name, args.round, dest.resolve(), page_id, digest,
                               text(spec.get("title") or "Questions and decisions"), items, tile, os.environ.get("CLAUDE_DECK_KIND", "codex"))
            result.update(deck=True, state=str(state))
        print(json.dumps(result))
    except (OSError, ValueError, TypeError, KeyError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
