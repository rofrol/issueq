import Issueq

/-! `lake test`: the format against examples, then the executable's changes,
its lock and its failures, each in a throwaway repository. This program is
also a helper of its tests: `tests hold-queue DIR` holds the queue lock of
DIR until its stdin ends. The changes run the executable `issueq` that Lake
builds next to this program (`lakefile.lean`, `needs`). -/

open Issueq

def sampleOrder : String :=
  "## Next, in order\n\naaaaaa First item\nbbbbbb Second item\n\n## Proposed\n\n## Needs a decision\n\ncccccc Third item\n"

def samplePair : String := "Question: Which?\nOptions: a | b\n"
def sampleDec : String := "Decided by me 2026-11-27 (round x): a. Not chosen: b.\n"

/-- A title of exactly 100 code points, 200 bytes in UTF-8. -/
def longest : String := String.ofList (List.replicate 100 'ż')

def formatChecks : List (String × Bool) :=
  let o := (parse sampleOrder).toOption.getD #[]
  let it (id : String) : Item := { id, title := s!"T {id}" }
  let names (o : Order) := o.toList.map fun s => s.items.toList.map (·.id)
  let files := [("aaaaaa", "First item"), ("bbbbbb", "Second item"), ("cccccc", "Third item")]
  [ ("format: ORDER is read and written back as it was, empty sections too",
      o.size == 3 && render o == sampleOrder
        && render ((parse "## A\n## B\n").toOption.getD #[]) == "## A\n\n## B\n"),
    ("format: a stray line, a bad id or a missing title is refused, naming its line",
      (parse "x\n## A\n") matches .error _
        && (match parse "## A\n\nAAAAAA Title\n" with | .error e => e.startsWith "issues/ORDER line 3" | _ => false)
        && (parse "## A\n\naaaaaa\n") matches .error _),
    ("format: an item goes to the top or the end of a section, or after another",
      names ((insert o (it "dddddd") (.top "Proposed")).toOption.getD #[]) == [["aaaaaa", "bbbbbb"], ["dddddd"], ["cccccc"]]
        && names ((insert o (it "dddddd") (.top "Next, in order")).toOption.getD #[]) == [["dddddd", "aaaaaa", "bbbbbb"], [], ["cccccc"]]
        && names ((insert o (it "dddddd") (.bottom "Next, in order")).toOption.getD #[]) == [["aaaaaa", "bbbbbb", "dddddd"], [], ["cccccc"]]
        && names ((insert o (it "dddddd") (.after "aaaaaa")).toOption.getD #[]) == [["aaaaaa", "dddddd", "bbbbbb"], [], ["cccccc"]]
        && (insert o (it "dddddd") (.after "zzzzzz")) matches .error _
        && (insert o (it "dddddd") (.top "Nowhere")) matches .error _),
    ("format: a valid queue has no problems; each kind of problem is named",
      check o files == []
        && check o (files.take 2) == ["cccccc is in issues/ORDER but has no issues/cccccc.md"]
        && check o (files ++ [("dddddd", "Stray")]) == ["issues/dddddd.md is not in issues/ORDER"]
        && check o (files.set 0 ("aaaaaa", "Other title")) == ["issues/aaaaaa.md's title is not its title in issues/ORDER"]
        && check ((insert o { id := "aaaaaa", title := "First item" } (.top "Proposed")).toOption.getD #[]) files
          == ["aaaaaa is listed more than once in issues/ORDER"]),
    ("format: Rule 5's item forms: the pair in Needs, none in Next, a Decided line anywhere below the title, a pair above a Decided line in Needs",
      lintItem "Needs a decision" s!"T\n\n{samplePair}\nBody\n" == []
        && lintItem "Needs a decision" s!"T\n\n{samplePair}{sampleDec}\nBody\n" == []
        && lintItem "Next, in order" s!"T\n\n{sampleDec}\nBody\n" == []
        && lintItem "Proposed" s!"T\n\n{samplePair}\nBody\n" == [] && lintItem "Proposed" "T\n\nBody\n" == []
        && (lintItem "Needs a decision" s!"T\n\n{sampleDec}\nBody\n").length == 1
        && (lintItem "Next, in order" s!"T\n\n{samplePair}\nBody\n").length == 1
        && (lintItem "Proposed" "T\n\nQuestion: Which?\n\nBody\n") != []
        && (lintItem "Next, in order" "T\n\nDecided by me\n\nBody\n") != []
        && (lintItem "Needs a decision" s!"T\n\n{sampleDec}{samplePair}\nBody\n") != []
        && lintItem "Next, in order" "T\n\nDecided by me 2026-11-27: a. Not chosen: b.\n" == []
        && lintItem "Next, in order" "T\n\nDecided by me 27-11-2026: a. Not chosen: b.\n" != []
        && (splitParts s!"T\n\n{samplePair}{sampleDec}\nBody\n").render == s!"T\n\n{samplePair}{sampleDec}\nBody\n"),
    ("format: a Unix time's date, and a choice by number or text",
      dateOf 0 == "1970-01-01" && dateOf 1795739000 == "2026-11-27" && dateOf 951782400 == "2000-02-29"
        && (resolveChoice ["a", "b", "c"] "2").toOption == some ("b", ["a", "c"])
        && (resolveChoice ["a", "b", "c"] "c").toOption == some ("c", ["a", "b"])
        && (resolveChoice ["a", "b"] "3" matches .error _) && (resolveChoice ["a", "b"] "z" matches .error _)),
    ("format: a title is at most 100 code points, not bytes, and a refused one says how to repair it, nothing truncated",
      (checkedTitle s!"{longest}\n\nBody\n").toOption == some longest
        && (checkedTitle s!"{longest}  \n").toOption == some longest
        && (match checkedTitle s!"{longest}x\n\nBody\n" with
          | .error e => e == s!"the title has 101 code points, over 100: {titleRepair}"
          | .ok _ => false)
        && (match checkedTitle s!"{longest}x\n\n \n" with
          | .error e => e.startsWith "title missing: the text has no separate title"
          | .ok _ => false)
        && (checkedTitle "\nBody\n") matches .error _),
    ("format: checkTitles names each item file whose title is refused",
      checkTitles [("aaaaaa", "Short\n"), ("bbbbbb", s!"{longest}x\n\nBody\n")]
        == [s!"issues/bbbbbb.md: the title has 101 code points, over 100: {titleRepair}"]),
    ("format: a fresh id has the queue's format",
      isIssueId (idFrom (ByteArray.mk #[0, 31, 32, 255, 100, 7]))
        && idFrom (ByteArray.mk #[0, 25, 26, 31, 32, 57]) == "az27az") ]

/-- This repository's own queue is valid and written as `render` writes it. -/
def ownQueue : IO (List (String × Bool)) := do
  let ok ← try
      let o ← readChecked "."
      pure (render o == (← IO.FS.readFile "issues/ORDER"))
    catch e =>
      IO.eprintln s!"own queue: {e}"
      pure false
  return [("this repository's queue is valid and in the queue's format", ok)]

/-! ## Processes -/

/-- A child of this program, its stdout and stderr each on a pipe. -/
structure Child where
  pid : UInt32
  out : UInt32
  err : UInt32

/-- Starts the program `exe` with `args` in `cwd`, `stdin` on its 0. -/
def startExe (exe : String) (cwd : System.FilePath) (args : Array String) (stdin : UInt32 := Posix.devNull) : IO Child := do
  let (oR, oW) ← Posix.pipe
  let (eR, eW) ← Posix.pipe
  let r ← try Posix.trySpawn (#[exe] ++ args) (stdin := stdin) (stdout := oW) (stderr := eW) (cwd := some cwd)
    finally
      Posix.close oW
      Posix.close eW
  match r with
  | .ok pid => return ⟨pid, oR, eR⟩
  | .error f =>
    Posix.close oR
    Posix.close eR
    throw (IO.userError s!"cannot start {exe} {args}: {f.stage}: {← Posix.strerror f.errno}")

/-- Starts this program with `args`. -/
def start (cwd : System.FilePath) (args : Array String) (stdin : UInt32 := Posix.devNull) : IO Child := do
  startExe (← IO.appPath).toString cwd args stdin

/-- Starts the executable `issueq` built next to this program with `args`. -/
def startIssueq (cwd : System.FilePath) (args : Array String) : IO Child := do
  let some bin := (← IO.appPath).parent | throw (IO.userError "this program's path has no directory")
  startExe (bin / "issueq").toString cwd args

/-- Reads `fd` until what was read contains `marker` or its input ends:
what was read. -/
partial def readUntil (fd : UInt32) (marker : String) (acc : String := "") : IO String := do
  if (acc.splitOn marker).length > 1 then return acc
  let b ← Posix.read fd 4096
  if b.size == 0 then return acc
  readUntil fd marker (acc ++ String.fromUTF8Lossy b)

/-- Reads the child's stdout and stderr to their end and reaps it: its exit
status (128 plus a signal), stdout and stderr. -/
def Child.finish (c : Child) : IO (UInt32 × String × String) := do
  let err ← IO.asTask (prio := .dedicated) (try readToEnd c.err finally Posix.close c.err)
  let out ← try readToEnd c.out finally Posix.close c.out
  let code ← Posix.waitpid c.pid
  return (code, out, ← IO.ofExcept (← IO.wait err))

/-- `issueq ARGS` in `repo`, as a process: its exit status, stdout and stderr. -/
def issueq (repo : System.FilePath) (args : List String) : IO (UInt32 × String × String) := do
  (← startIssueq repo args.toArray).finish

def items : List (String × String) :=
  [("aaaaaa", "First item"), ("bbbbbb", "Second item"), ("cccccc", "Third item")]

/-- A new repository in `dir` on `main`, with a queue of three items in
"Next, in order". -/
def queueRepo (dir : System.FilePath) : IO Unit := do
  IO.FS.createDirAll (dir / "issues")
  let g (args : Array String) : IO Unit := discard <| gitOk dir args
  g #["init", "-q", "-b", "main"]
  g #["config", "user.name", "issueq tests"]
  g #["config", "user.email", "issueq-tests@example.invalid"]
  g #["config", "commit.gpgsign", "false"]
  IO.FS.writeFile (dir / "issues" / "ORDER")
    ("## Next, in order\n\n" ++ String.join (items.map fun (i, t) => s!"{i} {t}\n") ++ "\n## Proposed\n\n## Needs a decision\n")
  for (i, t) in items do IO.FS.writeFile (dir / "issues" / s!"{i}.md") s!"{t}\n\nIts body.\n"
  g #["add", "-A"]
  g #["commit", "-q", "-m", "init"]

def headOf (repo : System.FilePath) (rev : String := "HEAD") : IO String :=
  return (← gitOk repo #["rev-parse", rev]).trimAscii.toString

def subjectOf (repo : System.FilePath) : IO String :=
  return (← gitOk repo #["log", "-1", "--format=%s"]).trimAscii.toString

def trailerOf (repo : System.FilePath) : IO String :=
  return (← gitOk repo #["log", "-1", "--format=%(trailers:key=Queue-change,valueonly)"]).trimAscii.toString

def idsOf (repo : System.FilePath) : IO (List (List String)) :=
  return (← readChecked repo).toList.map fun s => (s.items.map (·.id)).toList

/-- Runs `k` with a new empty directory, removed afterwards. -/
def inTemp (k : System.FilePath → IO α) : IO α := do
  let tmp ← IO.FS.createTempDir
  try k tmp finally IO.FS.removeDirAll tmp

/-- Each change, through the executable: it prints what it did, commits
only `issues/` paths with the trailer and a subject naming the change, and
leaves a valid queue. -/
def changes : IO (List (String × Bool)) := inTemp fun tmp => do
  let repo := tmp / "repo"
  queueRepo repo
  -- Another's work beside the queue: a staged new file and an unstaged one.
  IO.FS.writeFile (repo / "staged.txt") "staged\n"
  discard <| gitOk repo #["add", "--", "staged.txt"]
  IO.FS.writeFile (repo / "loose.txt") "loose\n"
  IO.FS.writeFile (repo / "tracked.txt") "first\n"
  discard <| gitOk repo #["add", "--", "tracked.txt"]
  discard <| gitOk repo #["commit", "-q", "-m", "tracked", "--", "tracked.txt"]
  IO.FS.writeFile (repo / "tracked.txt") "changed, not staged\n"
  IO.FS.writeFile (tmp / "new.md") "New item\n\nBody.\n"
  let (c1, out1, _) ← issueq repo ["add", "--section", "next", "--top", (tmp / "new.md").toString]
  let newId := (out1.splitOn " ").headD ""
  let added := c1 == 0 && isIssueId newId && (← idsOf repo).headD [] == [newId, "aaaaaa", "bbbbbb", "cccccc"]
    && (← subjectOf repo) == s!"issues: add {newId} New item" && (← trailerOf repo) == "rr2"
    && (out1.trimAscii.toString.splitOn " ")[1]? == some (← headOf repo)
  IO.FS.writeFile (tmp / "edit.md") "Renamed item\n"
  let (c2, _, _) ← issueq repo ["edit", "bbbbbb", (tmp / "edit.md").toString]
  let edited := c2 == 0 && (← readChecked repo)[0]!.items[2]!.title == "Renamed item"
    && (← IO.FS.readFile (repo / "issues" / "bbbbbb.md")) == "Renamed item\n"
    && (← subjectOf repo) == "issues: edit bbbbbb Renamed item"
  let (c3, _, _) ← issueq repo ["move", "cccccc", "--section", "needs"]
  let moved := c3 == 0 && (← idsOf repo) == [[newId, "aaaaaa", "bbbbbb"], [], ["cccccc"]]
    && (← subjectOf repo) == "issues: move cccccc to the end of Needs a decision"
  IO.FS.createDirAll (tmp / "props")
  IO.FS.writeFile (tmp / "props" / "1.md") "A proposal\n"
  IO.FS.writeFile (tmp / "props" / ".hidden") "Not a proposal\n"
  let (c4, out4, _) ← issueq repo ["finish", "aaaaaa", "--proposals", (tmp / "props").toString]
  let propId := (out4.splitOn " ").headD ""
  let finished := c4 == 0 && (← idsOf repo) == [[newId, "bbbbbb"], [propId], ["cccccc"]]
    && !(← (repo / "issues" / "aaaaaa.md").pathExists)
    && (← subjectOf repo) == s!"issues: finish aaaaaa First item, proposing {propId}"
  let only := (← gitOk repo #["log", "--format=", "--name-only", "HEAD~4..HEAD"]).splitOn "\n"
    |>.filter (!·.isEmpty) |>.all (·.startsWith "issues/")
  let others := (← gitOk repo #["status", "--porcelain"]).trimAscii.toString == "A  staged.txt\n M tracked.txt\n?? loose.txt"
    && (← IO.FS.readFile (repo / "tracked.txt")) == "changed, not staged\n"
    && (← gitOk repo #["show", ":staged.txt"]) == "staged\n"
  return [("change: add puts the item where it is told, prints its id and the commit, with the trailer", added),
    ("change: edit replaces the item's file and its title in ORDER", edited),
    ("change: move to a section puts the item at its end", moved),
    ("change: finish removes the item and its file and adds the proposals, hidden files left out, at the end of Proposed", finished),
    ("change: every change commits only paths under issues/, another's staged, unstaged and untracked files left as they were", only && others)]

/-- A move to where the item already is commits nothing, says so and exits
0; a move that changes ORDER commits it. -/
def moves : IO (List (String × Bool)) := inTemp fun tmp => do
  let repo := tmp / "repo"
  queueRepo repo
  let before ← headOf repo
  let stays (args : List String) (id : String) : IO Bool := do
    let (code, out, err) ← issueq repo (["move", id] ++ args)
    return code == 0 && out == s!"{id} is already there\n" && err.isEmpty && (← headOf repo) == before
  let top ← stays ["--top"] "aaaaaa"
  let bottom ← stays ["--section", "next"] "cccccc"
  let after ← stays ["--after", "aaaaaa"] "bbbbbb"
  let (code, out, _) ← issueq repo ["move", "cccccc", "--top"]
  let committed := (← gitOk repo #["show", "HEAD:issues/ORDER"]) == (← IO.FS.readFile (repo / "issues" / "ORDER"))
    && (← headOf repo "HEAD~1") == before
  return [("move: to where the item already is, nothing is committed", top && bottom && after),
    ("move: a move that changes ORDER commits it and prints the commit",
      code == 0 && committed && out == s!"{← headOf repo}\n" && (← idsOf repo) == [["cccccc", "aaaaaa", "bbbbbb"], [], []])]

/-- A change refuses a queue with uncommitted changes under `issues/`, and a
change that fails before its commit leaves `issues/` as `HEAD` has it. -/
def failures : IO (List (String × Bool)) := inTemp fun tmp => do
  let repo := tmp / "repo"
  queueRepo repo
  let before ← headOf repo
  IO.FS.writeFile (repo / "issues" / "aaaaaa.md") "First item\n\nChanged by hand.\n"
  IO.FS.writeFile (tmp / "new.md") "New item\n"
  let (c1, _, e1) ← issueq repo ["add", (tmp / "new.md").toString]
  let dirty := c1 == 2 && e1.startsWith "issueq: " && (e1.splitOn "uncommitted changes").length > 1
    && (← headOf repo) == before
  discard <| gitOk repo #["checkout", "-q", "--", "issues"]
  -- A commit that fails after the change wrote and staged its files: git
  -- signs it with a program that does not exist.
  discard <| gitOk repo #["config", "commit.gpgsign", "true"]
  discard <| gitOk repo #["config", "gpg.program", (tmp / "no-such-signer").toString]
  IO.FS.writeFile (tmp / "edit.md") "Renamed item\n"
  IO.FS.writeFile (tmp / "new2.md") "Another new item\n"
  let (c2, _, e2) ← issueq repo ["edit", "aaaaaa", (tmp / "edit.md").toString]
  let (c2b, _, _) ← issueq repo ["add", (tmp / "new2.md").toString]
  let status ← gitOk repo #["status", "--porcelain", "--untracked-files=all"]
  let undone := c2 == 2 && c2b == 2 && (e2.splitOn "git commit").length > 1 && status.trimAscii.isEmpty
    && (← headOf repo) == before
  discard <| gitOk repo #["config", "commit.gpgsign", "false"]
  let (c3, _, e3) ← issueq repo ["move", "zzzzzz", "--top"]
  let (c4, _, e4) ← issueq repo ["nonsense"]
  return [("failure: uncommitted changes under issues/ are refused, nothing committed", dirty),
    ("failure: a change whose commit fails after it wrote and staged its files leaves issues/ and the index as HEAD has them", undone),
    ("failure: an unknown item is refused", c3 == 1 && (e3.splitOn "no item zzzzzz").length > 1),
    ("failure: an unknown command is refused with the usage, naming issueq", c4 == 1 && e4.startsWith "issueq: usage: issueq add ")]

/-- Two writers of one queue: while this process holds the lock and has
committed an item, a second writer that asked to `--wait` says it waits for
the lock, which is the positive event awaited before the lock is let go; its
commit then comes after the first's. -/
def twoWriters : IO (List (String × Bool)) := inTemp fun tmp => do
  let repo := tmp / "repo"
  queueRepo repo
  IO.FS.writeFile (tmp / "second.md") "Second writer's item\n"
  let (second, first, said, held) ← withLock "tests" repo fun l => do
    let .ok sha ← addIn l repo "ffffff" "First writer's item\n" (.bottom "Next, in order") none
      | throw (IO.userError "the first writer's add was rejected")
    let c ← startIssueq repo #["add", "--wait", "--section", "next", (tmp / "second.md").toString]
    let said ← readUntil c.err "issueq: waiting for the queue lock"
    -- Still under the lock: the second writer has committed nothing.
    return (c, sha, said, (← headOf repo) == sha)
  let (code, out, _) ← second.finish
  let titles := ((← readChecked repo)[0]!.items.map (·.title)).toList
  return [("lock: a second writer waits for the lock while the first holds it",
      said.startsWith "issueq: waiting for the queue lock" && held),
    ("lock: the second writer's commit comes after the first's, both items kept in order",
      code == 0 && (← headOf repo "HEAD~1") == first && titles.drop 3 == ["First writer's item", "Second writer's item"]
        && ((out.trimAscii.toString.splitOn "\n").getLast!.splitOn " ").length == 2)]

/-- A holder of the queue lock killed with SIGKILL lets go of it: the kernel
releases the `flock` with the process. The holder waits on a pipe this test
keeps open, so only the kill ends it. -/
def killedHolder : IO (List (String × Bool)) := inTemp fun tmp => do
  let repo := tmp / "repo"
  queueRepo repo
  let lock := lockPath (← commonDir repo)
  let (inR, inW) ← Posix.pipe
  let holder ← try start repo #["hold-queue", repo.toString] inR finally Posix.close inR
  let held ← readUntil holder.out "held\n"
  let during ← Posix.lockFile lock false
  if let .ok fd := during then Posix.unlock fd
  discard <| Posix.kill holder.pid.toInt32 9
  let (code, _, _) ← holder.finish
  Posix.close inW
  let after ← Posix.lockFile lock false
  if let .ok fd := after then Posix.unlock fd
  return [("lock: a killed holder of the lock lets go of it",
    held == "held\n" && code == 128 + 9
      && (match during with | .error e => e == Posix.lockHeld | _ => false) && after.isOk)]

/-- How many commits of `repo` carry the trailer of the intent `id`. -/
def commitsOfIntent (repo : System.FilePath) (id : String) : IO Nat :=
  return ((← gitOk repo #["log", "--format=%H", "--fixed-strings", s!"--grep={intentTrailer id}"]).splitOn "\n"
    |>.filter (!·.isEmpty)).length

/-- Intents, each asserted on the command's own exit status. A command
that finds the lock held leaves a pending intent and returns at once; the
intent is applied once, after the anchor, by the next command; an anchor
finished meanwhile is a recorded rejection naming where it finished; an
intent whose commit exists is not applied again; an intent present when a
command starts is applied without any other event. -/
def intents : IO (List (String × Bool)) := inTemp fun tmp => do
  let repo := tmp / "repo"
  queueRepo repo
  let common ← commonDir repo
  IO.FS.writeFile (tmp / "new.md") "Pending item\n"
  let start0 ← headOf repo
  -- A fake holder: another process holds the lock until its stdin ends.
  let (inR, inW) ← Posix.pipe
  let holder ← try start repo #["hold-queue", repo.toString] inR finally Posix.close inR
  discard <| readUntil holder.out "held\n"
  let (c1, out1, err1) ← issueq repo ["add", "--after", "aaaaaa", (tmp / "new.md").toString]
  let id := (out1.splitOn " ").headD ""
  let (c2, out2, _) ← issueq repo ["status", id]
  let atOnce := c1 == 2 && isIssueId id && out1 == s!"{id} pending behind tests\n" && err1.isEmpty
    && (← headOf repo) == start0 && c2 == 2 && out2 == s!"{id} pending behind tests\n"
  Posix.close inW
  discard <| holder.finish
  let idle := (← headOf repo) == start0
  let (c3, _, _) ← issueq repo ["apply"]
  let (c4, out4, _) ← issueq repo ["status", id]
  let applied := c3 == 0 && idle && (← headOf repo "HEAD~1") == start0
    && (← idsOf repo) == [["aaaaaa", id, "bbbbbb", "cccccc"], [], []]
    && (← commitsOfIntent repo id) == 1
    && c4 == 0 && (out4.splitOn s!"result: {id} {← headOf repo}").length > 1
  let head1 ← headOf repo
  let (c5, _, _) ← issueq repo ["apply"]
  let once := c5 == 0 && (← headOf repo) == head1
  -- The anchor is finished while the intent waits behind a holder.
  IO.FS.writeFile (tmp / "late.md") "Late item\n"
  let (late, finishedIn) ← withLock "tests" repo fun l => do
    let c ← startIssueq repo #["add", "--after", "bbbbbb", (tmp / "late.md").toString]
    let r ← c.finish
    let .ok (_, sha) ← finishIn l repo "gggggg" "bbbbbb" [] none | throw (IO.userError "finish was rejected")
    return (r, sha)
  let (c6, lateOut, _) := late
  let lateId := (lateOut.splitOn " ").headD ""
  let (c7, _, _) ← issueq repo ["apply"]
  let (c8, out8, _) ← issueq repo ["status", lateId]
  let rejected := c6 == 2 && c7 == 0 && c8 == 1 && (← headOf repo) == finishedIn
    && (out8.splitOn s!"reason: no item bbbbbb (finished in {finishedIn})").length > 1
    && (← commitsOfIntent repo lateId) == 0
  let (c9, _, e9) ← issueq repo ["status", "zzzzzz"]
  -- A cut-short run: the commit exists, its outcome was never recorded.
  let replayId := "hhhhhh"
  let sha ← withLock "tests" repo fun l => do
    queueIntent common { id := replayId, cmd := "add", after := some "aaaaaa", text := "Replayed item\n" }
    let .ok sha ← addIn l repo replayId "Replayed item\n" (.after "aaaaaa") none
      | throw (IO.userError "the add was rejected")
    return sha
  let (c10, _, _) ← issueq repo ["apply"]
  let (c11, out11, _) ← issueq repo ["status", replayId]
  let replayed := c10 == 0 && c11 == 0 && (← commitsOfIntent repo replayId) == 1 && (← headOf repo) == sha
    && (out11.splitOn s!"result: {replayId} {sha}").length > 1
  -- An intent present when a command starts, no notification sent.
  queueIntent common { id := "iiiiii", cmd := "add", sec := some "Proposed", text := "Startup item\n" }
  let (c12, _, _) ← issueq repo ["move", "aaaaaa", "--top"]
  let startup := c12 == 0 && (← idsOf repo).getD 1 [] == ["iiiiii"] && (← commitsOfIntent repo "iiiiii") == 1
  -- A holder that let go hands off what was queued meanwhile, with no
  -- command of the queue's own: `handoff` applies it exactly once.
  IO.FS.writeFile (tmp / "held.md") "Queued behind a library holder\n"
  let before13 ← headOf repo
  let (c13, out13, _) ← withLock "tests" repo fun _ => do
    (← startIssueq repo #["add", "--section", "needs", (tmp / "held.md").toString]).finish
  let heldId := (out13.splitOn " ").headD ""
  let stranded := c13 == 2 && (← headOf repo) == before13
  handoff "tests" repo fun l => applyPending l repo
  let handed := stranded && (← commitsOfIntent repo heldId) == 1 && (← idsOf repo).getD 2 [] == [heldId]
  -- A dirty `issues/` leaves the command pending, not failed; mended, the
  -- next command applies it.
  IO.FS.writeFile (repo / "issues" / "aaaaaa.md") "First item\n\nChanged by hand.\n"
  IO.FS.writeFile (tmp / "wait.md") "Waits for a clean queue\n"
  let (c14, out14, e14) ← issueq repo ["add", "--section", "proposed", (tmp / "wait.md").toString]
  let waitId := (out14.splitOn " ").headD ""
  discard <| gitOk repo #["checkout", "-q", "--", "issues"]
  let (c15, _, _) ← issueq repo ["apply"]
  let (c16, _, _) ← issueq repo ["status", waitId]
  let mended := c14 == 2 && out14 == s!"{waitId} pending\n" && !e14.isEmpty && c15 == 0 && c16 == 0
    && (← commitsOfIntent repo waitId) == 1
  return [("intent: with the lock held, add returns at once, pending behind its holder, with no commit and a status that says pending", atOnce),
    ("intent: on release the next command makes exactly one commit, after the anchor, and status reports its sha", applied && once),
    ("intent: an anchor finished meanwhile is a rejection naming the commit that finished it, with no commit and a non-zero status", rejected),
    ("intent: status of an unknown intent fails", c9 == 1 && !e9.isEmpty),
    ("intent: an intent whose commit exists is recorded, not applied a second time", replayed),
    ("intent: an intent present at a command's start is applied without any notification", startup),
    ("intent: a holder that lets go applies what was queued meanwhile, once, by its handoff", handed),
    ("intent: a command that cannot be applied for a dirty issues/ is pending, not failed, and is applied once mended", mended)]

/-- `decide` and `where`: one commit that keeps the id and the file's
history, the repeat that changes nothing, and each failure leaving the tree,
the index and `HEAD` as they were. -/
def decides : IO (List (String × Bool)) := inTemp fun tmp => do
  let repo := tmp / "repo"
  queueRepo repo
  let ask (name : String) : IO String := do
    IO.FS.writeFile (tmp / name) "Which way?\n\nQuestion: Which one?\nOptions: alpha | beta | gamma\n\nBody text.\n"
    let (_, out, _) ← issueq repo ["add", "--section", "needs", (tmp / name).toString]
    return (out.splitOn " ").headD ""
  let q1 ← ask "q1.md"
  let q2 ← ask "q2.md"
  let q3 ← ask "q3.md"
  let snapshot : IO String := do
    return (← gitOk repo #["status", "--porcelain", "--untracked-files=all"]) ++ (← headOf repo)
      ++ (← IO.FS.readFile (repo / "issues" / "ORDER")) ++ (← IO.FS.readFile (repo / "issues" / s!"{q1}.md"))
  let dec (id : String) (args : List String) := issueq repo (["decide", id, "--by", "owner", "--round", "r1"] ++ args)
  -- A failure leaves everything as it was.
  let snap0 ← snapshot
  let (f1, _, _) ← dec q1 ["--choice", "delta", "--to", "next"]
  let (f2, _, _) ← dec q1 ["--choice", "9", "--to", "next"]
  let (f3, _, _) ← dec "aaaaaa" ["--choice", "1", "--to", "next"]
  let (f4, _, _) ← dec q1 ["--choice", "1", "--to", "needs"]
  let (f5, _, e5) ← dec q1 ["--choice", "1", "--to", "next", "--question", "Another?"]
  let failed := f1 == 1 && f2 == 1 && f3 == 1 && f4 == 1 && f5 == 1 && (e5.splitOn "stale question").length > 1
    && (← snapshot) == snap0
  -- The answer: one commit, the id kept, the pair replaced.
  let before ← headOf repo
  let (c1, out1, _) ← dec q1 ["--choice", "2", "--to", "next", "--top"]
  let text ← IO.FS.readFile (repo / "issues" / s!"{q1}.md")
  let answered := c1 == 0 && out1 == s!"{← headOf repo}\n" && (← headOf repo "HEAD~1") == before
    && (← idsOf repo).headD [] == [q1, "aaaaaa", "bbbbbb", "cccccc"]
    && ((text.splitOn "\n").getD 2 "").startsWith "Decided by owner "
    && (text.splitOn "(round r1): beta. Not chosen: alpha | gamma.\n").length == 2
    && (text.splitOn "Question:").length == 1 && lintItem "Next, in order" text == []
    && (← gitOk repo #["log", "-1", "--format=%(trailers:key=Rr2-decided,valueonly)"]).trimAscii.toString == s!"{q1} by owner"
    && ((← gitOk repo #["log", "--follow", "--format=%H", "--", s!"issues/{q1}.md"]).splitOn "\n" |>.filter (!·.isEmpty)).length == 2
  -- The same answer again: nothing; another answer: refused naming the line.
  let head1 ← headOf repo
  let (r1, o1, _) ← dec q1 ["--choice", "beta", "--to", "next", "--top"]
  let (r2, _, e2) ← dec q1 ["--choice", "1", "--to", "next"]
  let (r3, _, _) ← dec q1 ["--choice", "2", "--to", "proposed"]
  let repeated0 := r1 == 0 && o1 == s!"{q1} is already decided\n" && (← headOf repo) == head1
    && r2 == 1 && (e2.splitOn "already decided: Decided by owner").length > 1 && (e2.splitOn s!"commit {head1}").length > 1
    && r3 == 1
  -- An edit after the answer does not make the repeat a different answer.
  IO.FS.writeFile (tmp / "edited.md") (text ++ "\nAdded later.\n")
  discard <| issueq repo ["edit", q1, (tmp / "edited.md").toString]
  let head1b ← headOf repo
  let (r4, _, _) ← dec q1 ["--choice", "beta", "--to", "next", "--top"]
  let repeated := repeated0 && r4 == 0 && (← headOf repo) == head1b
  -- A further question: the Decided line goes below the new pair, in Needs.
  IO.FS.writeFile (tmp / "further.md") "Which way, then?\n\nQuestion: How fast?\nOptions: slow | fast\n\nBody.\n"
  let (n1, _, _) ← issueq repo ["decide", q2, "--by", "owner", "--choice", "1", "--to", "needs", (tmp / "further.md").toString]
  let t2 ← IO.FS.readFile (repo / "issues" / s!"{q2}.md")
  let head2a ← headOf repo
  let (n3, _, _) ← issueq repo ["decide", q2, "--by", "owner", "--choice", "1", "--to", "needs", (tmp / "further.md").toString]
  let (n4, _, _) ← issueq repo ["decide", q2, "--by", "owner", "--choice", "alpha", "--to", "needs", (tmp / "further.md").toString]
  let again := n3 == 0 && n4 == 0 && (← headOf repo) == head2a
  let (n2, _, _) ← issueq repo ["decide", q3, "--by", "owner", "--choice", "1", "--to", "needs"]
  let further := n1 == 0 && lintItem "Needs a decision" t2 == [] && (splitParts t2).question == some "How fast?"
    && (splitParts t2).decided.length == 1 && (← readChecked repo)[0]!.items.size == 4 && n2 == 1 && again
  -- A drop is refused while another item names the id, then made.
  IO.FS.writeFile (tmp / "ref.md") s!"Refers\n\nSee {q3}.\n"
  discard <| issueq repo ["add", "--section", "proposed", (tmp / "ref.md").toString]
  let snap1 ← snapshot
  let (d1, _, e1) ← dec q3 ["--choice", "3", "--to", "drop"]
  let refused := d1 == 1 && (e1.splitOn "--refs-ok").length > 1 && (← snapshot) == snap1
  let (d2, _, _) ← dec q3 ["--choice", "3", "--to", "drop", "--refs-ok"]
  let head2 ← headOf repo
  let (d3, _, _) ← dec q3 ["--choice", "3", "--to", "drop", "--refs-ok"]
  let (w1, wout, _) ← issueq repo ["where", q3]
  let (w2, wlive, _) ← issueq repo ["where", q1]
  let (w3, _, _) ← issueq repo ["where", "zzzzzz"]
  let (d4, _, e4) ← dec q3 ["--choice", "1", "--to", "drop", "--refs-ok"]
  let dropped := d4 == 1 && (e4.splitOn "already decided: Decided by owner").length > 1 && d2 == 0 && !(← (repo / "issues" / s!"{q3}.md").pathExists) && d3 == 0 && (← headOf repo) == head2
    && (← gitOk repo #["log", "-1", "--format=%(trailers:key=Rr2-dropped,valueonly)"]).trimAscii.toString == q3
    && w1 == 0 && (wout.splitOn s!"{q3} was dropped in {head2}").length > 1 && (wout.splitOn s!"decided: {q3} by owner").length > 1
    && w2 == 0 && (wlive.splitOn s!"{q1} is in Next, in order").length > 1 && w3 == 1
  return [("decide: a failed decide (bad choice, not in Needs, no further question, stale question) leaves the tree, the index and HEAD as they were", failed),
    ("decide: one commit, the id kept, the pair replaced by the Decided line, the trailer, the file's history spans it", answered),
    ("decide: the same answer again makes no commit; another answer is refused naming the line and the commit", repeated0),
    ("decide: --to needs asks a further question with the Decided line below it", further),
    ("decide: a repeat after an edit, of a further question, or of a drop with another answer, is told apart from the answer it repeats", repeated),
    ("decide: a drop is refused while an item names the id, then removes the file with its trailers, and where resolves the dropped id", refused && dropped)]

/-- A decide whose commit fails after it wrote and staged its files leaves
`issues/` and the index as `HEAD` has them; `where` names a finished and a
replaced item, a mention of the trailer in another message not shadowing the
real one. -/
def decideRollback : IO (List (String × Bool)) := inTemp fun tmp => do
  let repo := tmp / "repo"
  queueRepo repo
  IO.FS.writeFile (tmp / "q.md") "Which way?\n\nQuestion: Which one?\nOptions: alpha | beta\n"
  let (_, out, _) ← issueq repo ["add", "--section", "needs", (tmp / "q.md").toString]
  let q := (out.splitOn " ").headD ""
  let before ← headOf repo
  discard <| gitOk repo #["config", "commit.gpgsign", "true"]
  discard <| gitOk repo #["config", "gpg.program", (tmp / "no-such-signer").toString]
  let (c, _, e) ← issueq repo ["decide", q, "--by", "owner", "--choice", "1", "--to", "next"]
  let status ← gitOk repo #["status", "--porcelain", "--untracked-files=all"]
  let undone := c == 2 && (e.splitOn "git commit").length > 1 && status.trimAscii.isEmpty && (← headOf repo) == before
    && (← IO.FS.readFile (repo / "issues" / s!"{q}.md")).startsWith "Which way?\n\nQuestion:"
  discard <| gitOk repo #["config", "commit.gpgsign", "false"]
  discard <| issueq repo ["finish", "aaaaaa"]
  let (w1, o1, _) ← issueq repo ["where", "aaaaaa"]
  discard <| gitOk repo #["commit", "-q", "--allow-empty", "-m", "replaced\n\nRr2-replaces: aaaaaa -> bbbbbb"]
  discard <| gitOk repo #["commit", "-q", "--allow-empty", "-m", "mentions Rr2-replaces: aaaaaa -> zzzzzz in prose, no trailer"]
  let (w2, o2, _) ← issueq repo ["where", "aaaaaa"]
  return [("decide: a failed commit leaves issues/ and the index as HEAD has them, the decide pending", undone),
    ("where: a finished item, and its replacement named by the trailer, a prose mention not shadowing it",
      w1 == 0 && (o1.splitOn "aaaaaa was finished in").length > 1 && (o1.splitOn "replaced").length == 1
        && w2 == 0 && (o2.splitOn "aaaaaa -> bbbbbb").length > 1 && (o2.splitOn "zzzzzz").length == 1)]

/-- The title limit through the executable: each write path refuses a longer
title with nothing changed; an item that already has one (written by hand)
blocks no other change, is named by `check` and repaired by `edit`. -/
def titles : IO (List (String × Bool)) := inTemp fun tmp => do
  let repo := tmp / "repo"
  queueRepo repo
  let long := longest ++ "x"
  IO.FS.writeFile (tmp / "long.md") s!"{long}\n\nBody.\n"
  IO.FS.writeFile (tmp / "oneline.md") s!"{long}\n"
  IO.FS.writeFile (tmp / "q.md") "Which way?\n\nQuestion: Which one?\nOptions: alpha | beta\n"
  let (_, qout, _) ← issueq repo ["add", "--section", "needs", (tmp / "q.md").toString]
  let q := (qout.splitOn " ").headD ""
  IO.FS.createDirAll (tmp / "props")
  IO.FS.writeFile (tmp / "props" / "1.md") "A short proposal\n"
  IO.FS.writeFile (tmp / "props" / "2.md") s!"{long}\n\nBody.\n"
  let snapshot : IO String := do
    return (← gitOk repo #["status", "--porcelain", "--untracked-files=all"]) ++ (← headOf repo)
  let before ← snapshot
  let refused (args : List String) (what : String) : IO Bool := do
    let (code, _, err) ← issueq repo args
    return code == 1 && (err.splitOn what).length > 1 && (err.splitOn titleRepair).length > 1 && (← snapshot) == before
  let over := "the title has 101 code points, over 100"
  let add ← refused ["add", (tmp / "long.md").toString] over
  let oneLine ← refused ["add", (tmp / "oneline.md").toString] "title missing: the text has no separate title"
  let edit ← refused ["edit", "aaaaaa", (tmp / "long.md").toString] over
  let finish ← refused ["finish", "aaaaaa", "--proposals", (tmp / "props").toString] "proposal 2 of 2"
  let decide ← refused ["decide", q, "--by", "owner", "--choice", "1", "--to", "next", (tmp / "long.md").toString] over
  let (clean, cleanOut, _) ← issueq repo ["check"]
  -- A title of exactly the limit is taken.
  IO.FS.writeFile (tmp / "full.md") s!"{longest}\n\nBody.\n"
  let (full, _, _) ← issueq repo ["add", (tmp / "full.md").toString]
  -- Written by hand, past the executable: two long titles.
  let byHand (id : String) : IO Unit := do
    let order ← IO.FS.readFile (repo / "issues" / "ORDER")
    let old := (titleOf (← IO.FS.readFile (repo / "issues" / s!"{id}.md"))).getD ""
    IO.FS.writeFile (repo / "issues" / "ORDER") (order.replace s!"{id} {old}\n" s!"{id} {long}\n")
    IO.FS.writeFile (repo / "issues" / s!"{id}.md") (if id == q then
      s!"{long}\n\nQuestion: Which one?\nOptions: alpha | beta\n" else s!"{long}\n\nBody.\n")
  byHand "bbbbbb"
  byHand q
  -- Not committed yet: `check` reads `HEAD`, not the files.
  let (uncommitted, uncommittedOut, _) ← issueq repo ["check"]
  let unseen := uncommitted == 0 && uncommittedOut.isEmpty
  discard <| gitOk repo #["commit", "-q", "-m", "by hand", "--", "issues"]
  let head ← headOf repo
  let (found, foundOut, _) ← issueq repo ["check"]
  let named := found == 1 && (foundOut.splitOn over).length == 3
    && (foundOut.splitOn "issues/bbbbbb.md: ").length == 2 && (foundOut.splitOn s!"issues/{q}.md: ").length == 2
    && (← headOf repo) == head
  let (m1, _, _) ← issueq repo ["move", "bbbbbb", "--top"]
  let (m2, _, _) ← issueq repo ["edit", "cccccc", (tmp / "full.md").toString]
  let (m3, _, _) ← issueq repo ["decide", q, "--by", "owner", "--choice", "1", "--to", "next"]
  IO.FS.writeFile (tmp / "repair.md") s!"Short name\n\n{long}\n"
  let (r1, _, _) ← issueq repo ["edit", "bbbbbb", (tmp / "repair.md").toString]
  let (r2, _, _) ← issueq repo ["finish", q]
  let (after, _, _) ← issueq repo ["check"]
  -- An ORDER line that differs from its item file.
  let order ← IO.FS.readFile (repo / "issues" / "ORDER")
  IO.FS.writeFile (repo / "issues" / "ORDER") (order.replace "aaaaaa First item" "aaaaaa Another title")
  discard <| gitOk repo #["commit", "-q", "-m", "by hand", "--", "issues"]
  let (differs, differsOut, _) ← issueq repo ["check"]
  return [("title: add, edit, a finish's proposal and a decide's FILE refuse a title over the limit, nothing changed",
      add && oneLine && edit && finish && decide),
    ("title: a title of exactly the limit is added, and check of a good queue prints nothing and exits 0",
      full == 0 && clean == 0 && cleanOut.isEmpty),
    ("title: check names each item over the limit, exits 1 and changes nothing", named),
    ("title: check reads the queue as HEAD has it, not an uncommitted edit", unseen),
    ("title: a long title already there blocks no move, edit of another item, decide without FILE or finish, and edit repairs it",
      m1 == 0 && m2 == 0 && m3 == 0 && r1 == 0 && r2 == 0 && after == 0),
    ("title: check reports an ORDER line that differs from its item file",
      differs == 1 && differsOut == "issues/aaaaaa.md's title is not its title in issues/ORDER\n")]

def main (args : List String) : IO UInt32 := do
  match args with
  | ["hold-queue", dir] =>
    withLock "tests" dir fun _ => do
      IO.println "held"
      (← IO.getStdout).flush
      discard <| (← IO.getStdin).readToEnd
    return 0
  | [] =>
    -- A hang (a child that never says what a case waits for, while the case
    -- holds the lock it waits on) ends this program by SIGALRM, which fails
    -- `lake test`; its children end with it: the lock holder at its stdin's
    -- end, a waiting issueq once the lock is let go. The suite takes about
    -- 4 s on the owner's M1 (measured 2026-11-15).
    Posix.alarm 300 -- delay: test deadline: the whole suite
    let results := formatChecks ++ (← ownQueue) ++ (← changes) ++ (← moves) ++ (← failures)
      ++ (← twoWriters) ++ (← killedHolder) ++ (← intents) ++ (← decides) ++ (← decideRollback) ++ (← titles)
    let mut failed := 0
    for (name, ok) in results do
      IO.println s!"{if ok then "ok  " else "FAIL"} {name}"
      unless ok do failed := failed + 1
    IO.println s!"{results.length - failed} passed, {failed} failed"
    return if failed == 0 then 0 else 1
  | _ =>
    IO.eprintln "usage: tests [hold-queue DIR]"
    return 2
