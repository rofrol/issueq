issues/ORDER lists ids only; an item's title lives only in its file

The user asked 2026-11-21 whether ORDER's title should be optional; round 20261121-220246-982e's follow-up, round 20261121-224005-6177 (sol, hydrogen, fable), chose unanimously: ORDER holds `ID` lines only, and `issues/ID.md`'s first line is the one place of the title. An optional title (B) was rejected: every reader would still need the file read, and every line that keeps a title keeps the 43sprq lockout.

Why: ORDER's `ID TITLE` is a second copy of the file's first line. `check` (Issueq/Format.lean:97-113) reports any difference and `readChecked` then refuses every queue change; that is how a hand edit of 43sprq's first line (2026-11-15) froze agent-kit's queue until a hand repair. With one copy that failure cannot occur, and the title rule (cka7bd) concerns one place.

Changes (readers first, then the format):
1. issueq: `parse` accepts `ID` and, during migration, `ID TITLE` with the tail ignored; `Order` items carry the id only; `render` writes `ID`; `check` drops the title comparison (keeps duplicate section/id, missing and unlisted files; cka7bd's title check is reported without blocking). Commit subjects take the title from the file (`add|edit|finish|move ID TITLE`; move too, as the ORDER diff then shows only ids). A listing that joins ids with titles from the files, for readers and humans.
2. Readers take titles from the files: rr2 (rr2 5ilrjl), AgentDeck's sidebar (agentdeck 6t3pwl or its own item; refresh on `issues/*.md` changes), rr2-view, agent-kit's `hooks/todo_reminder.py` (one more `git show HEAD:issues/<first id>.md`; the id alone when missing).
3. Once every reader is deployed, each repository's ORDER is rewritten to ids in one commit of its own (`issues: ORDER lists ids only`).
4. `parse` refuses `ID TITLE` once a scan of all repositories finds none (a condition, not a date).
Cost: issueq format change with tests, reader changes in four places, one migration commit per repository; a rebuild of each Lean/Odin consumer.

Ordering constraint (added 2026-11-21 from agentdeck's report, its item jtcoem, commit 7bbef81 there): AgentDeck's parser refuses an ORDER line with an id and no title (agentdeck proto/issues.odin:107-109), and a malformed ORDER fails every AgentDeck reader (the sidebar, `ad issue show`, the Supervisor's held turn, the per-prompt queue hint). So agentdeck's jtcoem (read `ID` and `ID TITLE`, title from the item file) must be deployed before any queue that an AgentDeck space shows, agentdeck's own included, gets id-only lines; likewise rr2's 5ilrjl (rr2 folded its side there, commit 315bc9c) and agent-kit's bhmyai. Step 3 (the rewrite) starts only when all of them are installed.
