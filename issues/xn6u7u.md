issueq: a `decide` FILE title with surrounding spaces leaves an intent that blocks the queue

`decideIn` takes the ORDER title from `np.title`, the raw first line (`Issueq.lean`, `let title := np.title`; unchanged by item cka7bd), while `check` compares the file's trimmed first line. `publish`'s `readChecked` then throws, so the intent stays pending, and `applyPending` stops at it: every later change stays pending too.

Reproduced at the tree of commit 8d2817b in a throwaway repository: item `aaaaaa` titled `Q` in Needs a decision; `printf 'Q trailing  \n' > f.md; issueq decide aaaaaa --by me --choice 1 --to next f.md` exits 2 with `issues/aaaaaa.md's title is not its title in issues/ORDER`; then `issueq apply` exits 1 with the same message and `printf 'Later\n' | issueq add -` exits 2, pending.

Fix: use the title `checkedTitle` returns; check with a test that fails before it, for trailing and leading spaces and a CRLF line end. A queue already wedged is freed by removing the intent's file in `issueq/intents/` of the git common dir; say so in the README or give a command.
