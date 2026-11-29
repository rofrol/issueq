Consumers do not enforce the title limit until each adopts it

Question: should adoption of the title limit be queued in rr2's and AgentDeck's own queues now?
Options: one item in each consumer's queue | keep it here until a consumer asks

issueq at commit 8d2817b (item cka7bd; rr2 may land it under another id) refuses a title over 100 code points. No consumer has it yet: rr2's `lakefile.lean:25` pins issueq a32650c (read 2026-11-29 in rr2 at eaa56d8).

rr2's part, seen at rr2 eaa56d8:
- Move the pin (publication of the issueq commit with its `pin/<sha12>` tag first).
- `rr2 issue check` (`Rr2/Agent.lean:2194-2201`) checks only question shapes; call `Issueq.checkTitles` over `committedQueue`'s texts.
- Check a run's proposal when the run writes it (round 20261129-041655-ad75): after the pin moves, `Issueq.finishIn` at `Rr2/Integrate.lean:2363` rejects the whole finish for one long proposal title, which is too late; `Rr2.Question.proposalRefusal` (judged earlier) is a candidate place for `Issueq.checkedTitle`.
- `Rr2/Pair.lean:289-293` writes an item through `Issueq.publish`, which does not check: call `checkedTitle` there.
- Generators write a short title and put paths in the body (`Rr2/Bump.lean:116`, `Rr2/Pair.lean:252-253`).
- An `editIn` of an item with a long title is refused once pinned (`Rr2/Bump.lean:274` among the callers): shorten titles in the queues first.

AgentDeck's part: `ad todo convert` writes through issueq (or the same check) and is refused like any writer; no mechanical first-sentence split. Its code was not located in this run: a shell search for `todo convert|issueq` in the agentdeck checkout, `issues/`, `.lake`, `node_modules` and `target` excluded, listed only `dispositions/20261031-162810-e121.md` and `decisions/ri4o6w.md`.
