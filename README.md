# issueq

The owner's work queue for a git repository, as a Lean 4 library and an
executable: `issues/ORDER` with one `issues/ID.md` per item, changed only
under one lock and committed at once. It was taken out of rr2
(https://github.com/rofrol/rr2), whose `rr2 issue` has the same contract.

```
issueq add [--section next|proposed|needs | --after ID] [--top] [--wait] [-F MSG] FILE|-
issueq move ID (--section next|proposed|needs [--top] | --top | --after ID) [--wait] [-F MSG]
issueq edit ID [--wait] [-F MSG] FILE|-
issueq finish ID [--proposals DIR] [--wait] [-F MSG]
issueq decide ID --by WHO [--round R] [--question Q] --choice N|TEXT --to next|proposed|needs|drop [--top] [--not-chosen TEXT] [--refs-ok] [--wait] [-F MSG] [FILE]
issueq where ID
issueq check
issueq status ID
issueq apply
```

`issueq` acts on the main checkout (the repository's main worktree) of the
current directory's repository. It prints what it did: `add` the new id and
the commit, `move` the commit or `ID is already there`, `edit` the commit,
`finish` the ids of the proposals it added and the commit. `-F MSG` names a
file whose text becomes the commit message's body. On failure it says why on
stderr after `issueq: ` and exits 1.

A command that changes the queue exits 0 only when its change was made and
printed (a `move` to where the item already is changes nothing and says so),
1 when it failed or was rejected, 2 when it is still pending (below).
`check` changes nothing ("Titles" says its exit status).

## Titles

An item's title, its file's first line, has at most 100 code points. `add`,
`edit`, each proposal of a `finish` (one refused proposal refuses the whole
finish) and a `decide` with a `FILE` reject a longer one before anything is
written in `issues/`, saying to write a short name on the first line and to
move the whole old first line, unchanged, into the body; a long first line
with nothing after it is refused as `title missing: the text has no separate
title`. Nothing is truncated.

An item that already has a longer title blocks nothing: it is moved,
finished, answered by a `decide` without a `FILE` and repaired by an `edit`,
and every other item changes as before. `issueq check` finds it: it reads the
queue as `HEAD` has it, without the lock, prints one line per problem (an
ORDER that does not parse, an ORDER line that differs from its item file, a
missing or unlisted file, a refused title) and exits 1 when there is one, 0
and nothing printed otherwise.

## Answering a question: `decide`

A question item (in "Needs a decision", its first body lines the pair
`Question: ...?` and `Options: a | b | ...`) is answered by one command, one
commit or none, keeping the item's id and the file's history:

- `--choice` is an option's number (from 1) or its text; the `Not chosen:`
  list is the other options, joined by ` | ` (`--not-chosen` overrides it).
- The pair is replaced by `Decided by WHO DATE (round R): CHOICE. Not chosen:
  OTHERS.` (DATE is the UTC day by git's clock, fixed in the intent); earlier
  Decided lines stay below it, newest first.
- `FILE`, when given, is the revised item text (title first) without a pair
  or Decided line; for `--to needs` (a further question) it starts, below the
  title, with the new pair, and the Decided line goes below that pair.
- `--to next` (`--top` puts it first), `proposed`, `needs`, or `drop`, which
  removes the file in the same commit and fails naming the items that name
  the id unless `--refs-ok`.
- The old and the new text are checked with `lintItem` (`Issueq/Format.lean`),
  the one rule set of item texts (`decide` applies it; `issueq`'s other
  changes do not, and a linter such as `rr2 issue lint` is to call it): a pair in Needs, none in Next, Proposed
  either way, Decided lines right below the pair or title in their form.
  `--choice` takes an option's own text before a number. `--question Q` fails when the item no longer asks `Q`.
- The commit carries `Rr2-decided: ID by WHO` (and `Rr2-dropped: ID` for a
  drop) beside the queue's trailers; its body is the Decided line.
- A repeat of the same answer into the same section commits nothing and
  exits 0 (`ID is already decided`); any other item outside Needs fails with
  `already decided: LINE, commit SHA`. A repeat of a `--to needs` answer is
  not recognised: the item is in Needs again with its further question.
- It is an intent like the other commands (below).

`issueq where ID` resolves an id, live or gone, from `HEAD`: its section and
last commit; else the commit that deleted it, whether it was finished or
dropped, and its `Rr2-decided` trailer; and a commit with `Rr2-replaces: ID
-> NEW`. It exits 1 when the history knows no such item.

## Intents

Every `add`, `move`, `edit`, `finish` and `decide` first publishes a durable
*intent* (the command, its anchor, the text and the message, a new id: the
new item's id for an `add`) in `issueq/intents/` of the git common dir, then
takes the lock without waiting and applies it. When another holds the lock
the command prints `ID pending behind HOLDER` (the name its holder gave when
it took the lock) and exits 2 at once; the holder applies pending intents at
its next queue change, and any issueq command applies them at its start
(`issueq apply` does only that); a holder that is not this library calls
`handoff` after it lets go of the lock, so an intent queued meanwhile does
not wait for an unrelated command. The holder's name is advisory (a file
beside the lock). Only the queue's content rejects; a failure of the
checkout or of git (a dirty `issues/`) leaves the intent pending, with the
message on stderr and exit 2. `--wait` instead waits for the lock's
release, then applies; a caller that needs a bound kills the command, and
the intent stays. The queue's commit carries the trailer `Queue-intent: ID`,
so an intent whose commit exists is never applied twice, whatever crashed.

A change the queue's content forbids is a recorded rejection, never an
implicit other change: an item that is not there (a vanished `--after`
anchor included) gives `no item ID (finished in SHA)`, naming the commit that
finished it when the log has one. The outcome (the command, its anchor, who
blocked it, the events `received` and `applied` or `rejected`, the
sha or the reason) is kept in `issueq/outcomes/`; `issueq status ID` prints
it and exits 0 applied, 1 rejected, 2 pending.

## The contract

These are shared with rr2, `rr2-view`, AgentDeck's `ad todo` and the owner's
hooks; changing any of them is a coordinated change of every one of those.

- **Format.** `issues/ORDER` holds sections `## NAME`, each followed by an
  empty line and its `ID TITLE` lines, an empty line between sections; the
  sections are `Next, in order`, `Proposed` and `Needs a decision`. An id is
  six characters of a-z and 2-7. An item's file `issues/ID.md` starts with
  its title, at most 100 code points (above, "Titles"), which ORDER repeats.
  `Issueq/Format.lean` (pure) parses, renders and checks it.
- **Lock.** Every change holds an exclusive `flock` of `rr2-queue.lock` in
  the repository's git common dir, shared by its main checkout and all its
  worktrees. The name is rr2's, kept so that rr2 and issueq exclude each
  other. A second changer waits for it and says so on stderr (`issueq:
  waiting for the queue lock ...`). The kernel lets go of it when its holder
  ends, however it ends.
- **Inheritance by git children.** Every git a change starts under the lock
  gets the lock's descriptor and holds the lock too until it exits, so a git
  that outlives a killed holder still excludes the next change. No other
  descriptor of the caller reaches git.
- **Commits.** Each change checks that `issues/` has no uncommitted change,
  reads and checks the queue, writes the new files (each by a rename),
  checks them again and commits exactly the paths it changed, by path, with
  the trailers `Queue-change: rr2`, which marks queue commits for rr2's
  integration, and `Queue-intent: ID`. A failure before the commit puts `issues/` back as `HEAD` has
  it.
- **Not atomic across files.** A holder killed while it writes the files may
  leave `issues/` changed but not committed; the next change refuses it
  until the owner restores or commits it.
- **Ambiguous outcome.** A change may commit and then fail to print; run
  `issueq status ID` with the id the command printed (or the log's
  `Queue-intent` trailer) before running an `add` or `finish` again.

## rr2's integrations

rr2 settles, under the lock and before each queue change, the integrations a
killed rr2 left (`refs/rr2/integrating/ID`). The library takes that step as
`cli`'s `before`; the executable `issueq` runs nothing there. A queue commit
made while such an integration is pending is kept: rr2's settling either
finds the prepared commit in `main` and cleans up, or rolls back only the
run's worktree and its refs, never `main` (rr2's `Rr2/Integrate.lean`,
`settle` and `rollBack`).

## Library

| Module | What it holds |
| --- | --- |
| `Issueq/Format.lean` | the format, purely: `parse`, `render`, `check`, `insert`, `remove`, `locate`, `titleOf`, `checkedTitle`, `checkTitles`, ids; an item's text (`splitParts`, `lintItem`, `decidedLine`, `resolveChoice`) |
| `Issueq/Git.lean` | git as the queue runs it (`gitAs`, `gitOk`, `mainCheckout`) and the lock (`withLock`, `tryWithLock`, `Locked`) |
| `Issueq/Intent.lean` | the durable intents and outcomes, and the claim of a new id |
| `Issueq.lean` | the changes (`addIn`, `moveIn`, `editIn`, `finishIn`, `decideIn`: each under a `Locked`, giving a rejection as `Except.error`), their application (`applyPending`, `handoff`), the check of the committed queue (`checkQueue`) and the command line (`cli`) |

Consumers pin it by commit; each pinned commit carries a tag `pin/<sha12>`.

## Building

Lean 4 (`lean-toolchain`), macOS (lean-posix). `lake build`, `lake test`.

## Licence

Apache License 2.0.
