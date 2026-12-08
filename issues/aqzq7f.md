Defects confirmed by the 2026-12-07 model audit: a lost answer, an accepted empty decision, ignored options

Requires: none

Verified by reading the source at c394aa607368, nothing run (report: the model audit of 2026-12-07, prevention round 20261207-235151-0268). Each fix wants a test or seeded defect that fails first. Worst first:

- Issueq.lean:259-265: after decide --to needs, answering the follow-up with the same --by/--round/--choice matches the old question, drops the answer and FILE and exits 0
- Issueq.lean:92,585-591: a hook adds a path to the queue commit, the post-check throws, handoff records "applied" and exits 0
- Issueq/Format.lean:227-230: a Decided line with no choice is accepted
- Issueq.lean:404-426,611: inapplicable options ignored, repeats keep the first, --after on edit/finish/decide corrupts the anchor; 312: decide --top ignored with --to needs
- Tests/Main.lean:262 never exercises the edit rollback; :39 misses the duplicate-section case; README.md:76 stale

Approved by the owner 2026-12-08 (translated: "I approve all", about the items from the 2026-12-07/08 model audit).
