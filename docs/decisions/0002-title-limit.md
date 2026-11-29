# A title has at most 100 code points

## Context
issueq checked only that an item's first line was non-empty, so writers made
whole paragraphs titles. They fill `issues/ORDER`, commit subjects and every
tool that lists the queue; one title that a watcher kept extending made rr2
refuse every queue change until a repair by hand (2026-11-15). The limit is
the owner's ruling (`DECISIONS.md`, "Item titles"); the place and the shape
of the check were agreed in consult round 20261121-220246-982e, and checking
`ORDER` against the files came from round 20261129-041655-ad75.

## Decision
- `checkedTitle` (`Issueq/Format.lean`) is the one rule: the title, the
  first line without surrounding white space, is non-empty and at most 100
  code points. It never truncates.
- The changes that write a new text apply it before writing in `issues/`:
  `add`, `edit`, each proposal of a `finish`, and `decide` with a `FILE`.
- `readChecked` does not apply it, nor does `lintItem`: an item that already
  has a longer title blocks no other change, no `decide` without a `FILE` and
  not the `edit` that repairs it.
- `issueq check` reports such items, so that a hand edit or a direct writer
  cannot keep one unnoticed. It reads the queue as `HEAD` has it.

## Alternatives
- The check in `readChecked`: one bad title would lock the whole queue,
  its repair included. It could move there only once every repository's
  queue is clean.
- The check in `publish`, through which each of those changes writes its
  files: it would refuse a `decide` without a `FILE` on an old long title.
- A limit of 150, or cutting a long title or its first sentence by machine.

## Consequences
- A writer that calls `publish` or writes the files itself is not stopped;
  only `check` finds its titles.
- A consumer adopts the rule when it moves its pin. Agents shorten the
  titles already over the limit through each repository's queue commands
  (`DECISIONS.md`, "Item titles"), checking by machine that the new body
  equals the old first line.
