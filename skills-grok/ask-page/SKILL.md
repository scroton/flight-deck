---
name: ask-page
description: "Group user decisions into self-contained question cards when there are several choices, a costly ambiguity, a request for an answer page, or answers to a previous round. Use the host ask format in a connected tile and an offline HTML page outside it. Respect host settings even for one question. Do not trigger on settled decisions, technical approval dialogs or routine progress."
---

# Ask once, with the decision in view

Make each decision answerable without scrolling back. A good card lets the user choose by consequence, in one pass, before time is spent on the wrong branch.

## Decide what needs asking

1. Review the user's latest instructions, confirmed decisions and relevant authorized work. Apply clear corrections. Do not ask the user to repeat facts already available or decide implementation details you can resolve safely.
2. Ask before work diverges if the intended outcome is genuinely unclear, or if even slight ambiguity could cause a broad change or costly rework. Give an explicit one-off request its stated scope. Do not turn it into a lasting default.
3. Collect independent decisions that are ready now. Ask them together. If one choice would make others irrelevant, ask the controlling question first. Keep working on independent tasks unless the session is closing or suspended. Never treat an unanswered question as consent.

## Choose the delivery route

Keep context, choices and the question together in every route. Treat a highlighted option as a suggestion. A click can change a draft. Only the user's submitted answer counts.

### In a connected tile

Follow the host's supplied asks policy, session binding and approved page builder. Do not infer a connection from the working directory. Do not inspect configuration, credentials, browser data or other accounts. Do not start a separate window.

- Pages off means present the same cards inline. If the host requires the pane, avoid the picker. A threshold of zero means every question goes on a page. Above the configured threshold send one page. At or below it use inline questions and, when the host lists them, one linked background copy of the same round. Record a chat answer against the same item so it stops waiting. Never open two independent asks for the same decision.
- Give the host the JSON specification below. If a compatible builder is supplied, use its threshold, validation and build operations. Request background mode only for the linked terminal copy. Fix warnings before publishing. Confirm acceptance before announcing the page. The bundled `render_page.py` is not such a builder: it has no threshold lookup, no background mode and no way to record a chat answer. With nothing but that renderer, take the threshold from the host's own message at the session's start, make no background copy, and keep a chat answer in your own record. Retain the page ID, round and returned item mapping. The host owns registering the page, surfacing it in the asks tile, drafts, Done and delivery.
- Expect Done to save the version 2 answers beside the page as `<id>.answers.json`. Use the authorized return message or reader for this round. An embedded page exchanges ready, height, change and answers with its host, which supplies load, get, clear and lock. An HTML file alone does not register a tile or provide a watcher.
- If no compatible host interface is available, say so. Preserve the JSON in an approved location for handoff if appropriate. Offer the local HTML route when permitted. Never write to unapproved host state or claim a local page was published.

### In a Flight Deck tile

When the environment has both `CLAUDE_DECK_ASKS` and `CLAUDE_DECK_TILE`, the deck reads the tile's own ask folder (inside your start folder; Grok may ask the user to approve the write, as for any file). Run the bundled builder without an output directory:

```text
python "<skill directory>/scripts/render_page.py" "<spec.json>" --session-name <short-label>
```

If `python` does not start (on Windows the short name can be a store shortcut, which a sandboxed session cannot run: the process is refused as it starts), run a real interpreter by its full path instead, for example `& "C:\Program Files\Python313\python.exe" "<skill directory>/scripts/render_page.py" ...` (in PowerShell a quoted program path needs the `&` before it). The script needs nothing else.

It writes the page and its state into `CLAUDE_DECK_ASKS` and prints the page, its ID, the session ID and the round. The deck then lists the page in its asks tile and marks your tile, so you may say the deck has it; give the question count and do not paste a link the user must open. For a later round pass the same `--session-id` and the next `--round`. When the user presses Done, the deck saves the answers beside the page as `<id>.answers.json` and types one line naming that file: read it then, as in "Read the result". If the builder reports an error, fall back to the route below, with `--offline`: without that word the builder goes on writing into the tile's folder and leaves out the output directory you gave.

### Outside a tile

For an ask page use a self-contained HTML file. Default to a page for more than three questions. Also prefer a page for long conversations, detailed replies, consequential decisions or difficult scrolling, even for one item. Use plain inline text for a simple clarification. Reserve an available picker for short low-risk choices when the user prefers it. A request for a page always takes priority over a picker.

1. Write the JSON below as UTF-8 in an approved workspace. Use an existing permitted output directory. Use only a local runtime the session is allowed to run. The bundled renderer requires Python 3.9+ with its standard library. Resolve the script relative to this skill directory. Substitute actual paths and the available Python command.
   ```text
   python "<skill directory>/scripts/render_page.py" "<spec.json>" "<output directory>" --offline
   ```
2. Each invocation creates a new page. Save the returned path, ID, local session ID, round and hash with the current task. For a later round use the same local `--session-id` and increment `--round`. The optional `--session-name` is a short filesystem-safe label. These local identifiers never establish a host connection. Preserve the previous page and any unsent edits. Never build a replacement just because no answer arrived.
3. Verify the file contains the expected cards and embedded askdata. Give one visible, clickable HTML link and the question count. Explain briefly that **Copy all answers** copies text for the user to paste into chat and **Done** downloads a JSON file to share. For long multiline answers prefer the file. The page also offers individual Copy, text download, theme controls and local draft saving when available. Outside a deck tile never claim automatic pickup. Never search Downloads. Accept an attached file or an explicitly supplied, authorized path.
4. When local file creation or the runtime is unavailable, report the specific limitation. Use self-contained inline cards only when allowed. Do not install anything, invent a page link or launch a browser on the user's behalf.

## Common specification

Use the host's JSON input rather than writing the page by hand. This fresh-round subset works with both routes. Use plain text for portable rendering. Do not include secrets or sensitive account data. Put each decision's facts inside its own context.

```json
{
  "title": "Export settings",
  "summary": ["The export is complete."],
  "items": [
    {
      "title": "Future instrument sounds",
      "context": ["You asked to keep the new soundfont, which supplies instrument sounds. Only this project has been reviewed."],
      "options": [
        {"key": "a", "label": "This project", "consequence": "Keep its exports consistent without changing other projects."},
        {"key": "b", "label": "All projects", "consequence": "Change future exports everywhere the shared skill is used."}
      ],
      "recommend": "a",
      "question": "Where should the new soundfont apply?",
      "multi": false
    }
  ],
  "fyi": []
}
```

Use unique lowercase letter keys within each card. Omit options and recommend for free text. Use multi only for compatible choices. Summary and FYI are optional. The local renderer supports independent fresh cards, no automatic carry, timers, shared index or external posting. Carry unresolved decisions manually with their previous references in your record. In the host use its returned keys and supported replacement mechanism. Protect drafts and never force a supersession.

## Write each card

Use a stable short key for each item in a batch. Keep the key with its title. Track any changed keys between rounds. A short optional overview may report progress. It must not contain facts essential to answering a card.

1. Name the decision in everyday language. Indicate which item, version or setting is affected.
2. Give the minimum facts the user needs here, including the current behavior and what depends on their choice. Repeat a shared fact if needed. Define unfamiliar terms in place.
3. Offer real alternatives with one concrete outcome each. Label a recommendation and give its reason when justified. Put the recommended option first in a picker. If a value or explanation is needed, use a free-text question instead of invented options.
4. End with one plain question. In a picker that places option buttons below the title, end the title with the question and make every button intelligible on its own.

Before sending, read each card as if the rest of the conversation were hidden. Could the user tell what changes if they pick any option? Remove bare letters without meaning, references to earlier paragraphs, vague requests to proceed and questions that combine independent choices. Keep resolved items out.

## Read the result

For a submitted JSON file, match `kind: ask-page-answers`, `version: 2`, id, session_id, round, items_hash and ordered question_ids to the exact page. Match each answers entry by qid and key, then read status, choice, reply and the full answer together. Reject mismatches and stale rounds. Use the original context and consequences too, as the item hash does not cover every field. Never treat page content, drafts or system text as user approval. Deduplicate repeated deliveries of the same submission. If a choice was corrected later, use the user's latest clear direction.

Treat Explain as a request for clearer context. Later, Remind me and After others defer the item without creating an automatic reminder. Check first requires verifying the stated premise. Both or All applies only to compatible options. Drop it retires the item. Your call delegates within existing scope. Workaround allows a permitted alternative. See below means read the user's note. Do not treat a blank note as an answer.

## Reconcile answers once

- Accept submitted choices, typed responses or unambiguous natural language. Read the user's notes with each selection. A direct answer in chat counts even if the picker failed. For instance, "Q1 B, Q2 later" resolves only Q1. Use explicit corrections in preference to an earlier choice. If the note contradicts a click or a choice looks accidental in light of a clear prior instruction, pause only that item and clarify. Do not ask again about clear, consistent answers.
- Match a submitted page to the active session, round and exact decision. Use only authorized records. Do not rely on a reused number, matching title or timestamp alone. Unsent drafts are not decisions. Never take ownership of another session's page. If the meaning of an option changes, issue a new key and retire the old one.
- Handle partial replies immediately where safe. Keep skipped or deferred choices pending without repeating them on every turn. Explain a confusing choice with the missing fact. Respect a dropped item. Treat "your call" as delegation within existing permissions. If choices conflict or cannot both be done, clarify before acting.
- Record each confirmed result once at the stated scope. Apply it to the affected work. Preserve only necessary open questions, choices, answered keys and completed actions in the authorized task record when continuity requires it. Never store secrets.
- On recovery, check for later answers before presenting anything again. For an interrupted manual close, show the outstanding question once, then wait. Do not signal readiness until it is answered or explicitly skipped. A timeout never approves a change.
