# end-session: cleaning up after the session

Contents: The items · Why each guard is there · A page for what a rule stops

## The items

`items.json` in `~/.local/state/end-session/<session id>/`. Every item: `kind`, `need` (yes/no), `why`, and:

| kind | fields | what goes |
|---|---|---|
| `worktree` | `path` | the worktree by git itself, never by force; its links first. The branch stays |
| `branch` | `repo`, `name` | the branch on this PC (`git branch -d`), never the one on GitHub |
| `folder`, `file` | `path`, `moved_to` if copied elsewhere | the folder or file |
| `scratch` | `path` | what is in the session's own scratch folder, but not what the person was pointed to |
| `server` | `path` = the Postgres data folder | the test server is stopped; its folder is an item of its own |
| `database` | `port`, `name`, `user` | a database on this PC |
| `program` | `pid`, `started` | a program that still runs under this session |
| `command` | `command`, `what`, `size` | only for the page: nothing can check it, and the page says so |

## Why each guard is there

- **Made by this session** is shown, not believed: the thing was born while one of the session's own commands ran, and that
  command names its very path. A bare name is not enough: "skills" can stand in your text at the moment another session
  makes a folder of that name.
- **Nobody else uses it.** A program that names it, stands in it or only holds a file of it open; a link, also one that
  leads on through it (removing one worktree can break the packages of others that borrow from it); a scheduled task, a
  hook, a tool; a session that is open or worked in the last 24 hours and names it. To clean up for a session that is
  closed: `find --session <id>`.
- **Nothing is lost.** GitHub is asked now: a branch this PC remembers can be gone there. Git deletes ignored files
  (`.env.local`) without a word, so they hold a worktree unless the repository's own folder has the same file. A commit no
  branch holds goes with the worktree's log. Files that were moved in can be the only copy. What the person was pointed to
  stays until it is elsewhere.
- **Links first, as links.** Deleting through one empties the folder it leads to.
- **Not read = not removed.** An error at any look leaves the thing where it is.
- This is for a session's own leavings. Things other people use (sheets, shared drives, bookmarks) are never items here.

## A page for what a rule stops

`page` takes only items that pass every look, and a `command` item. In a tile of the Flight Deck it gives the deck the
page's file and its fingerprint. The deck shows every command in full, and when the person presses Run it runs its own copy
of this tool on that file: a text that changed after the page was made does not run, each thing is looked at once more, and
what changed since is skipped. A thing whose name a command line reads in its own way (`$`, `&`, `,`, `%` and
a few more in it) is left off: the person removes it in the file explorer. A page with a `command` item gets the red look that says nothing has checked it, and the
person ticks every row as read. Items that are only branches make no page: they take no room.

Commands for anything else a rule keeps you from: the `deck` skill, `scripts/deck-page.js`, kind `run`.
