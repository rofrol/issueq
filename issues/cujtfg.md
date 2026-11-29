issueq: the README's exit-status rule is wrong for `apply`

README.md says a command that changes the queue exits 0 only when its change was made and printed. `issueq apply` returns 0 after draining (`Issueq.lean`, the `"apply", []` branch of `cli`: `return 0`), also with nothing to apply and without looking at the outcomes, so also when an intent it applied was rejected. Read at commit 8d2817b; the gap is older than item cka7bd (diff review 20261129-061802-ae38). Give `apply` its own sentence in the README.
