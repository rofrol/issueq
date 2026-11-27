issueq: a `move` to where the item already is exits 0 with no commit, against the rule that exit 0 means a commit exists

Question: should a `move` that changes nothing keep exit 0 (printing `ID is already there`) or exit non-zero?
Options: keep exit 0 | exit non-zero

The owner's contract for tn5bzq says a command exits 0 only if its stdout carries the commit sha and the commit exists. `issueq move` to the place the item already holds makes no commit and has always exited 0 with `ID is already there` (Issueq.lean, `runIntent`, the `.alreadyThere` arm; Tests/Main.lean `moves`). Both consult models flagged it. Keeping 0 treats "the wanted state holds" as success (idempotent move); a non-zero code makes the rule exact but breaks callers that re-run a move.
