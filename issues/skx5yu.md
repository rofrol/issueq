An unchanged `edit` stays pending for ever and blocks every later change

Seen 2026-12-10 in `../agentdeck2-queue` (issueq built at its checkout's
HEAD, b42ec3b): `issueq edit nnomaf -F MSG FILE` with FILE identical to
`issues/nnomaf.md` printed git's `nothing to commit, working tree clean` and
`3pjl2x pending`, exit 2. The next change (`issueq edit nnomaf` with new
text) applied the pending intent first, failed the same way, and stayed
pending itself: `issueq: other pending intents are not applied: git commit
... nothing to commit` and `nkkf6q pending`. README.md, "Intents", says a
failure of git leaves the intent pending; an edit that changes nothing is a
failure of git only by accident, and nothing ever makes it apply, so the
queue is stuck until someone removes the intent file by hand (done there, on
the owner's go: `.git/issueq/intents/3pjl2x.json` moved aside, then
`issueq apply` committed nkkf6q as dde8060).

Wanted: an edit (or any change) whose result equals the committed queue is
a recorded rejection (or applied as nothing, with its outcome saying so),
never pending; a test that runs such an edit, then a real one, and sees the
real one committed. Shown failing on today's code.
