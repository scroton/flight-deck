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
# a comment area of a summary page (the summarize-ask skill): two quiet buttons, and leaving all of it empty is fine
NOTE_REPLIES = {"wrong": ("Not what I meant", "not what I meant", "answered"), "explain": REPLIES["explain"]}
SEEN = {"note": True, "seen": True, "title": "Nothing to add?", "context": ["Pick this and press Done, and the summary closes."]}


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


def area(src, n, rnd):
    """A comment area: what was done or decided, its buttons (none on a plain one) and a box. It waits for nobody."""
    require(set(src) <= {"note", "seen", "plain", "title", "context"}, "A comment area has a title, a context and plain")
    q, title = f"C{n}", text(src["title"])
    context = "".join(f"<p>{esc(v)}</p>" for v in lines(src["context"]))
    require(context, f"{q} says nothing")
    seen = bool(src.get("seen"))
    options = [{"key": "a", "label": "Read, nothing to add"}] if seen else []
    rows = ('<div class="options" role="radiogroup"><button type="button" class="opt" data-pick="a" role="radio" aria-checked="false">'
            '<span class="okey">a</span><span class="otext"><span class="olabel">Read, nothing to add</span>'
            '<span class="cons"> - it closes; the session does nothing</span></span></button></div>') if seen else ""
    chips = "" if seen or src.get("plain") else '<div class="replies">' + "".join(
        f'<button type="button" class="reply" data-pick="r:{code}" role="radio" aria-checked="false" title="{esc(fill)}">{esc(label)}</button>'
        for code, (label, fill, _) in NOTE_REPLIES.items()) + "</div>"
    obj = dict(qid=q, key=f"r{rnd}-{q}", title=title, question="", options=options, recommend=None, multi=False,
               default=None, waits=False, note=True, **({"seen": True} if seen else {}))
    markup = f"""
<article class="card note" id="{q}" data-qid="{q}">
<div class="cardhead"><span class="qid">{q}</span><h3>{esc(title)}</h3><span class="state chip">optional</span></div>
<div class="context">{context}</div>
{rows}
{chips}
<textarea rows="1" spellcheck="true" aria-label="{q} comment" placeholder="A comment, if you have one"></textarea>
<div class="tools"><button type="button" class="copy">Copy</button><span class="note"></span></div>
</article>"""
    return obj, markup


def cards_of(spec, rnd):
    """Every card with its number: Q1, Q2 ... for the questions, C1, C2 ... for a summary page's comment areas."""
    out, q, c = [], 0, 0
    for src in spec["items"]:
        if src.get("note"):
            require(spec.get("kind") == "summary", "A comment area (note) belongs on a page of kind summary")
            c += 1
            out.append(area(src, c, rnd))
        else:
            q += 1
            out.append(card(src, q, rnd))
    return out


def render(spec, sid, name, rnd):
    require(set(spec) <= {"title", "summary", "items", "fyi", "kind"}, "Unsupported page directive")
    summary = spec.get("kind") == "summary"
    require(summary or not spec.get("kind"), "The only kind is summary")
    require(isinstance(spec["items"], list) and spec["items"], "No questions")
    title = text(spec.get("title") or ("Summary" if summary else "Questions and decisions"))
    items, cards = zip(*cards_of(spec, rnd))
    canon = [dict(qid=i["qid"], title=i["title"], question=i["question"],
                  options=[[o["key"], o["label"]] for o in i["options"]]) for i in items]
    digest = hashlib.sha256(json.dumps(canon, sort_keys=True, ensure_ascii=False)
                            .encode("utf-8")).hexdigest()[:16]
    now = datetime.now().astimezone()
    page_id = f"ask_{name}_{sid[:8]}_r{rnd}_{now:%m%d-%H%M}_{secrets.token_hex(2)}"
    replies = {k: dict(label=a, fill=b, status=c) for k, (a, b, c) in {**REPLIES, **(NOTE_REPLIES if summary else {})}.items()}
    data = dict(id=page_id, session_id=sid, session_name=name, account="local",
                round=rnd, asked_at=now.isoformat(timespec="seconds"), items_hash=digest,
                superseded_by=None, inherits={}, sunset=None, mirror=None, replies=replies, items=items)
    if summary:
        data["kind"] = "summary"
    parts = dict(TITLE=esc(title), H1=esc(title), META=f"{name} &middot; round {rnd}",
                 ASKED=now.strftime("%Y-%m-%d %H:%M %z"), N=str(len(items)), THEMEDEF="dark",
                 SUMMARY=section("summary", "Summary", spec.get("summary")),
                 FYI=section("fyi", "FYI", spec.get("fyi")), REPLACED="", SUNSET="",
                 CARDS="".join(cards), ID=page_id, HASH=digest,
                 DATA=json.dumps(data, ensure_ascii=False).replace("<", "\\u003c"))
    template = TEMPLATE.read_text(encoding="utf-8-sig")
    if summary:
        template = template.replace("<h2>Questions and decisions</h2>", "<h2>What was done and decided (comments are optional)</h2>")
    page = re.sub(r"__([A-Z]+)__", lambda m: parts[m[1]], template)
    return page, page_id, digest


def deck_state(folder, sid, name, rnd, page_path, page_id, digest, title, items, tile, kind, summary=False):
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
    for r in rounds:   # a summary replaces an earlier summary, a page of questions an earlier page of questions
        if r.get("status") in ("open", "partial") and not r.get("superseded_by") and (r.get("kind") == "summary") == summary:
            r["superseded_by"] = page_id
    rounds.append(dict(round=rnd, id=page_id, page=str(page_path), created=datetime.now().astimezone().isoformat(timespec="seconds"),
                       title=title, items_hash=digest, items=items, status="open", source="page",
                       **({"kind": "summary"} if summary else {})))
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
    parser.add_argument("--offline", action="store_true", help="in a deck tile too: write into the given directory, not into the tile's folder")
    args = parser.parse_args()
    deck_dir, tile = os.environ.get("CLAUDE_DECK_ASKS", ""), os.environ.get("CLAUDE_DECK_TILE", "")
    in_deck = bool(deck_dir and tile) and not args.offline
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
        summary = spec.get("kind") == "summary"
        # the deck has a Dismiss button for a summary since 0.9.20 and says so; elsewhere: one click that says "read"
        if summary and not (in_deck and os.environ.get("CLAUDE_DECK_SUMMARIES") == "1"):
            spec["items"] = [*spec["items"], SEEN]
        page, page_id, digest = render(spec, sid, name, args.round)
        dest = folder / (page_id + ".html")
        with dest.open("x", encoding="utf-8", newline="") as f:
            f.write(page)
        result = dict(page=str(dest.resolve()), id=page_id, session_id=sid, round=args.round, items_hash=digest)
        if in_deck:
            # the cards' own qids and keys (card(): Q1 / r<round>-Q1, ...), which the answers are keyed by
            items = [dict(key=o["key"], qid=o["qid"], title=o["title"], question=o["question"], **({"note": True} if o.get("note") else {}))
                     for o, _ in cards_of(spec, args.round)]
            state = deck_state(folder, sid, name, args.round, dest.resolve(), page_id, digest,
                               text(spec.get("title") or "Questions and decisions"), items, tile, os.environ.get("CLAUDE_DECK_KIND", "codex"), summary)
            result.update(deck=True, state=str(state))
        print(json.dumps(result))
    except (OSError, ValueError, TypeError, KeyError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
