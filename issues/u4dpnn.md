Shorten the three titles in issueq's own queue that are over 100 code points

Item cka7bd's order: existing titles are repaired by agents through `rr2 issue edit` in each repository's queue, the new body holding the old first line unchanged (check by machine that it equals it).

At commit 8d2817b, `./.lake/build/bin/issueq check` exits 1 and names:

    issues/4sgsxb.md: the title has 120 code points, over 100
    issues/ao2kri.md: the title has 112 code points, over 100
    issues/wh3bgu.md: the title has 106 code points, over 100

Check: `issueq check` exits 0 and prints nothing.
