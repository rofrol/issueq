# Queue changes are durable intents, not waits for the lock

## Context
`withLock` blocked for the whole of an rr2 integration, so a caller's
harness could kill an `add` before it took the lock, leaving no trace and an
exit status that said nothing (rr2 item su7khs). The owner ruled on
2026-11-27 (consult rounds 20261127-090932-74ec and 20261127-091006-ca93,
agreeing) that a command exits 0 only with its effect and that a vanished
anchor is an error naming where the item finished, never silence.

## Decision
Every queue-changing command publishes a durable intent (in the git common
dir, outside `issues/`), then try-locks. With the lock it applies pending
intents itself; otherwise it prints `ID pending behind HOLDER`, exits 2, and
whoever holds the lock applies pending intents at its next change and at its
start. The commit carries `Queue-intent: ID`, which makes a replay after a
crash idempotent; an anchor that is gone is a recorded rejection; the
outcome is a durable record read by `status ID`. Only the queue's content
rejects; a failure of the checkout or git leaves the intent pending (exit
2). A holder calls `handoff` after it lets go, which closes the window in
which an intent is queued after the holder listed them. `--wait` waits for the
lock's release; the bound on a wait is the caller's own deadline.

## Alternatives
- Keep blocking and only fix the messages: a killed caller still leaves no
  record.
- A timeout on the lock wait: a delay in place of the event (Rule 10).

## Consequences
The library's `addIn`, `moveIn`, `editIn` and `finishIn` now take the
intent's id and return `Except String _` for a rejection; rr2 adapts when it
bumps its pin. A library holder other than `issueq` (rr2) must call
`applyPending` under its lock and `handoff` after it, or its pending
intents wait for the next command. The lock holds the holder's name only
as an advisory file beside it (`issueq-holder`), so a holder that is not this
library is named wrongly or `unknown`. Reverting this commit restores the blocking commands.
