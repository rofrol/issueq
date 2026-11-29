import Issueq.Format
import Issueq.Git
import Issueq.Intent

/-! The queue, `issues/ORDER` with one `issues/ID.md` per item, changed only
under one lock and committed at once: the format is `Issueq/Format.lean`'s,
git and the lock `Issueq/Git.lean`'s, the durable intents and outcomes
`Issueq/Intent.lean`'s; this module reads and changes the files.

Each change (`add`, `move`, `edit`, `finish`) checks that `issues/` of the
checkout it acts on has no uncommitted change, reads the queue and checks
it (`check`), writes the new files, checks them again and commits exactly
the paths it changed, by path, with the trailers `Queue-change: rr2`, which
marks the commits made this way, and `Queue-intent: ID`, which names the
intent the commit applied. A failure before the commit puts `issues/` back
as it was in `HEAD`, which it was before the change. A change that the
queue's content forbids (an item that is not there, a title that
`checkedTitle` refuses) is a
rejection, an `Except.error` with the reason, and touches nothing; any other
failure throws.

`cli` (the executable `issueq`, and `rr2 issue`) acts on the main checkout,
the repository's main worktree, after running its caller's `before` under
the lock. Each command is first published as an intent, then applied
(`applyPending`): see `Issueq/Intent.lean`. -/

namespace Issueq

def freshId (taken : List String) : IO String := do
  for _ in [0:100] do
    let id := idFrom (← IO.getRandomBytes 6)
    unless taken.contains id do return id
  throw (IO.userError "no free issue id after 100 tries")

def issuesDir (dir : System.FilePath) : System.FilePath := dir / "issues"

/-- The item files of `dir`'s queue: each id with its file's first line. -/
def itemFiles (dir : System.FilePath) : IO (List (String × String)) := do
  let entries ← (issuesDir dir).readDir
  let mut out := []
  for e in entries.qsort (·.fileName < ·.fileName) do
    if let some id := e.fileName.dropSuffix? ".md" then
      if isIssueId id.toString then
        let text ← IO.FS.readFile e.path
        out := out ++ [(id.toString, ((text.splitOn "\n").headD "").trimAscii.toString)]
  return out

/-- The queue of `dir`, read and checked. -/
def readChecked (dir : System.FilePath) : IO Order := do
  let o ← IO.ofExcept (parse (← IO.FS.readFile (issuesDir dir / "ORDER")))
  let bad := check o (← itemFiles dir)
  unless bad.isEmpty do throw (IO.userError s!"the queue in {dir} is not valid: {"; ".intercalate bad}")
  return o

/-- Throws when `issues/` in `dir` has a change not committed, staged or
not, or a file git does not track. -/
def ensureClean (l : Locked) (dir : System.FilePath) : IO Unit := do
  let out ← l.gitOk dir #["status", "--porcelain", "--untracked-files=all", "--", "issues"]
  unless out.trimAscii.isEmpty do
    throw (IO.userError s!"issues/ in {dir} has uncommitted changes:\n{out.trimAscii}")

def trailer := "Queue-change: rr2"

/-- The trailer that names the intent a commit applied. -/
def intentTrailer (intent : String) : String := s!"Queue-intent: {intent}"

/-- The trailer that names the ids of the proposals a finish added, which
a replay of the finish prints again. -/
def proposedTrailer := "Queue-proposed"

/-- Commits exactly `paths` (relative to `dir`) as they are in `dir`, with
`subject`, `body` and the trailers (the intent's among them), leaving
whatever else is staged alone; checks that the commit changed no other
path. The commit's id. -/
def commitPaths (l : Locked) (dir : System.FilePath) (paths : List String) (subject : String) (body : Option String)
    (intent : String) (proposed : List String := []) (extra : List String := []) : IO String := do
  discard <| l.gitOk dir (#["add", "-A", "--"] ++ paths.toArray)
  let proposedLine := if proposed.isEmpty then "" else s!"{proposedTrailer}: {" ".intercalate proposed}\n"
  let msg := subject ++ "\n\n" ++ (body.map (·.trimAscii.toString ++ "\n\n")).getD ""
    ++ trailer ++ "\n" ++ intentTrailer intent ++ "\n" ++ proposedLine
    ++ String.join (extra.map (· ++ "\n"))
  let (h, msgPath) ← IO.FS.createTempFile
  try
    h.putStr msg
    h.flush
    discard <| l.gitOk dir (#["commit", "-q", "-F", msgPath.toString, "--"] ++ paths.toArray)
  finally
    IO.FS.removeFile msgPath
  let changed := (← l.gitOk dir #["show", "--name-only", "--format=", "HEAD"]).splitOn "\n" |>.filter (!·.isEmpty)
  let extra := changed.filter (!paths.contains ·)
  unless extra.isEmpty do
    throw (IO.userError s!"the queue commit in {dir} changed other paths too: {", ".intercalate extra}")
  return (← l.gitOk dir #["rev-parse", "HEAD"]).trimAscii.toString

/-- A change's result: the reason the queue's content forbids it, or its
value. -/
abbrev Change := ExceptT String IO

/-- `no item ID`, naming the commit that finished it when the log of `HEAD`
has one. -/
def noItem (l : Locked) (dir : System.FilePath) (id : String) : IO String := do
  -- The commit that deleted the item's file.
  let sha := (← l.gitOk dir #["log", "-1", "--diff-filter=D", "--format=%H", "HEAD", "--", s!"issues/{id}.md"]).trimAscii.toString
  return if sha.isEmpty then s!"no item {id} in issues/ORDER" else s!"no item {id} (finished in {sha})"

/-- Runs one change of `dir`'s queue: `issues/` checked clean first, and on
a failure before the commit put back as `HEAD` has it. A rejection comes
before any write, so it needs no putting back. -/
def change (l : Locked) (dir : System.FilePath) (k : Change α) : IO (Except String α) := do
  ensureClean l dir
  try k.run catch e =>
    try
      discard <| l.gitOk dir #["reset", "-q", "--", "issues"]
      discard <| l.gitOk dir #["checkout", "-q", "HEAD", "--", "issues"]
      discard <| l.gitOk dir #["clean", "-fq", "--", "issues"]
    catch e2 => throw (IO.userError s!"{e}; and issues/ could not be put back: {e2}")
    throw e

/-- Writes `o` and the files `texts` (id, text), checks the result, and
commits them with the files `gone` removed. -/
def publish (l : Locked) (dir : System.FilePath) (o : Order) (texts : List (String × String)) (gone : List String)
    (subject : String) (why : Option String) (intent : String) (proposed : List String := []) (extra : List String := []) : IO String := do
  for (id, text) in texts do
    writeWhole (issuesDir dir / s!"{id}.md") (if text.endsWith "\n" then text else text ++ "\n")
  for id in gone do IO.FS.removeFile (issuesDir dir / s!"{id}.md")
  writeWhole (issuesDir dir / "ORDER") (render o)
  discard <| readChecked dir
  commitPaths l dir ("issues/ORDER" :: (texts.map (·.1) ++ gone).map (s!"issues/{·}.md")) subject why intent proposed extra

/-! ## The changes, each under the lock -/

/-- The item `id`'s place in `o`, or the rejection that it is not there. -/
def locateIn (l : Locked) (dir : System.FilePath) (o : Order) (id : String) : Change (Nat × Nat) := do
  match locate o id with
  | some p => pure p
  | none => throw (← noItem l dir id)

/-- Adds the item `id`, which is also the intent's, whose file is `text`, at
`place`: the commit. -/
def addIn (l : Locked) (dir : System.FilePath) (id : String) (text : String) (place : Place) (why : Option String) :
    IO (Except String String) := change l dir do
  let o ← readChecked dir
  let title ← liftExcept (checkedTitle text)
  if (ids o ++ (← itemFiles dir).map (·.1)).contains id then throw s!"the id {id} is taken"
  if let .after a := place then discard <| locateIn l dir o a
  let o ← liftExcept (insert o { id, title } place)
  publish l dir o [(id, text)] [] s!"issues: add {id} {title}" why id

/-- What a move did: the commit it made, or none, since the item was
already where it was to go and ORDER stays as it is. -/
inductive Moved where
  | committed (sha : String)
  | alreadyThere
  deriving BEq, Repr

/-- Moves the item `id` to `place`; makes no commit when that leaves ORDER
as it is (already at the top of the section, at its end, or right after
the item named). `intent` is the command's. -/
def moveIn (l : Locked) (dir : System.FilePath) (intent : String) (id : String) (place : Place) (why : Option String) :
    IO (Except String Moved) := change l dir do
  let o ← readChecked dir
  let (k, j) ← locateIn l dir o id
  if place == .after id then throw s!"{id} cannot go after itself"
  if let .after a := place then discard <| locateIn l dir o a
  let item := o[k]!.items[j]!
  let moved ← liftExcept (insert (remove o id) item place)
  if moved == o then return .alreadyThere
  let where_ := match place with
    | .top s => s!"to the top of {s}" | .bottom s => s!"to the end of {s}" | .after a => s!"after {a}"
  return .committed (← publish l dir moved [] [] s!"issues: move {id} {where_}" why intent)

/-- Replaces the item's file with `text`; its title in ORDER follows. -/
def editIn (l : Locked) (dir : System.FilePath) (intent : String) (id : String) (text : String) (why : Option String) :
    IO (Except String String) := change l dir do
  let o ← readChecked dir
  discard <| locateIn l dir o id
  let title ← liftExcept (checkedTitle text)
  let o := o.map fun s => { s with items := s.items.map fun i => if i.id == id then { i with title } else i }
  publish l dir o [(id, text)] [] s!"issues: edit {id} {title}" why intent

/-- Removes the item `id` and its file, and adds each of `proposals` (item
texts) at the end of "Proposed": the new ids and the commit. -/
def finishIn (l : Locked) (dir : System.FilePath) (intent : String) (id : String) (proposals : List String) (why : Option String) :
    IO (Except String (List String × String)) := change l dir do
  let o ← readChecked dir
  let (k, j) ← locateIn l dir o id
  let title := o[k]!.items[j]!.title
  let mut o := remove o id
  let mut taken := ids o ++ (← itemFiles dir).map (·.1)
  let mut added : List (String × String) := []
  for (text, n) in proposals.zipIdx 1 do
    let t ← match checkedTitle text with
      | .ok t => pure t
      | .error why => throw s!"proposal {n} of {proposals.length}, `{(titleOf text).getD "" |>.take 40}`: {why}"
    let pid ← freshId taken
    taken := pid :: taken
    o ← liftExcept (insert o { id := pid, title := t } (.bottom "Proposed"))
    added := added ++ [(pid, text)]
  let also := if added.isEmpty then "" else s!", proposing {", ".intercalate (added.map (·.1))}"
  let sha ← publish l dir o added [id] s!"issues: finish {id} {title}{also}" why intent (added.map (·.1))
  return (added.map (·.1), sha)

/-- The newest commit touching `issues/ID.md` that decided `id` (its
trailer `Rr2-decided: ID by WHO`): not merely the last commit of the file,
which a later `edit` may be. -/
def decisionCommit (l : Locked) (dir : System.FilePath) (id : String) : IO (Option String) := do
  let out ← l.gitOk dir #["log", "--format=%H", "--", s!"issues/{id}.md"]
  for sha in out.splitOn "\n" |>.filter (!·.isEmpty) do
    let t ← l.gitOk dir #["log", "-1", "--format=%(trailers:key=Rr2-decided,valueonly)", sha]
    if (t.trimAscii.toString.splitOn "\n").any (·.trimAscii.toString.startsWith s!"{id} by ") then return some sha
  return none

/-- Whether `line` is the answer `a` gives to the question that the file
`issues/ID.md` had before the decision commit `sha` (which holds the options
a numeric choice names), apart from the day. -/
def sameAnswer (l : Locked) (dir : System.FilePath) (id sha : String) (a : DecideArgs) (line : String) : IO Bool := do
  let (c, old, _) ← l.git dir #["show", s!"{sha}^:issues/{id}.md"]
  if c != 0 then return false
  match resolveChoice (splitParts old).options a.choice with
  | .ok (ch, others) =>
    return decidedWithoutDate line == decidedWithoutDate (decidedLine a.by_ a.date a.round ch (a.notChosen.getD (" | ".intercalate others)))
  | .error _ => return false

/-- The sections `decide --to` names, and `drop` (the item is removed). -/
def decideTarget : String → Option (Option String)
  | "next" => some (some "Next, in order")
  | "proposed" => some (some "Proposed")
  | "needs" => some (some "Needs a decision")
  | "drop" => some none
  | _ => none

/-- Answers the question of the item `id`, which is in "Needs a decision",
in one commit: the pair is replaced by the Decided line (`decidedLine`, the
earlier ones kept below it, newest first), the item's text is revised by
`body` (a whole item text without a pair or Decided line; with a further
question's pair for `--to needs`), and the item goes to the section `a.to`
names, or, for `drop`, is removed with its file. The item keeps its id and
its file's history. The new text is checked with `lintItem`, as is the old.
Already answered the same way and in the target section: no commit. A
failure leaves `issues/` as `HEAD` has it. -/
def decideIn (l : Locked) (dir : System.FilePath) (intent : String) (id : String) (a : DecideArgs)
    (body : Option String) (why : Option String) : IO (Except String Moved) := change l dir do
  let some target := decideTarget a.dest | throw s!"--to {a.dest}: next, proposed, needs or drop"
  let o ← readChecked dir
  let some (k, j) := locate o id | do
    -- A drop already made, with this answer, is the answer to its repeat.
    if target.isNone then
      if let some sha ← decisionCommit l dir id then
        let dropped := (← l.gitOk dir #["log", "-1", "--format=%(trailers:key=Rr2-dropped,valueonly)", sha]).trimAscii.toString == id
        let body ← l.gitOk dir #["log", "-1", "--format=%b", sha]
        if dropped then
          if let some line := body.splitOn "\n" |>.find? (·.startsWith decidedPrefix) then
            if ← sameAnswer l dir id sha a line then return .alreadyThere
            throw s!"already decided: {line}, commit {sha}"
    throw (← noItem l dir id)
  let sec := o[k]!.name
  let text ← IO.FS.readFile (issuesDir dir / s!"{id}.md")
  let p := splitParts text
  if let some line := p.decided.head? then
    if let some sha ← decisionCommit l dir id then
      let before ← l.gitOk dir #["show", s!"{sha}^:issues/{id}.md"]
      let moved := sec != "Needs a decision" || (splitParts before).pair != p.pair
      if moved && (← sameAnswer l dir id sha a line) then
        if target == some sec then return .alreadyThere
        throw s!"already decided: {line}, commit {sha}"
      if sec != "Needs a decision" && p.pair.isNone then throw s!"already decided: {line}, commit {sha}"
  if sec != "Needs a decision" then throw s!"{id} is in {sec}, not in Needs a decision"
  let bad := lintItem sec text
  unless bad.isEmpty do throw s!"{id} is not a valid question item: {"; ".intercalate bad}"
  let q := p.question.getD ""
  if let some expect := a.question then
    unless expect == q do throw s!"stale question: {id} now asks `{q}`, not `{expect}`"
  let (choice, others) ← liftExcept (resolveChoice p.options a.choice)
  let notChosen := a.notChosen.getD (" | ".intercalate others)
  for v in [a.by_, a.date] ++ a.round.toList do
    if v.isEmpty || v.any (fun c => c ≤ ' ' || c == '\x7f') then throw s!"`{v}` is not one word"
  if notChosen.trimAscii.isEmpty || notChosen.any (fun c => c < ' ' || c == '\x7f') then
    throw "--not-chosen is one non-empty line"
  let line := decidedLine a.by_ a.date a.round choice notChosen
  let np ← match body with
    | none =>
      if target == some "Needs a decision" then throw "--to needs asks a further question: give FILE with its pair"
      pure { p with pair := none, decided := line :: p.decided }
    | some t =>
      if target.isNone then throw "a drop takes no FILE: the item is removed"
      discard <| liftExcept (checkedTitle t)
      let n := splitParts t
      if target == some "Needs a decision" then
        unless n.pair.isSome do throw "FILE must carry the further question's Question:/Options: pair right below its title"
      else if n.pair.isSome then throw "FILE carries a pair; only --to needs takes one"
      unless n.decided.isEmpty do throw "FILE carries a Decided line; decide writes them"
      pure { n with decided := line :: p.decided }
  let newText := np.render
  if let some t := target then
    let bad := lintItem t newText
    unless bad.isEmpty do throw s!"the decided item would not be valid: {"; ".intercalate bad}"
  let title := np.title
  let item : Item := { id, title }
  let trailers := [s!"Rr2-decided: {id} by {a.by_}"] ++ (if target.isNone then [s!"Rr2-dropped: {id}"] else [])
  let msgBody := (why.map (·.trimAscii.toString ++ "\n\n")).getD "" ++ line
  let subject := s!"issues: decide {id} {title}{if target.isNone then " (dropped)" else ""}"
  match target with
  | none =>
    let mut refs : List String := []
    for (other, _) in ← itemFiles dir do
      if other != id && ((← IO.FS.readFile (issuesDir dir / s!"{other}.md")).splitOn id).length > 1 then refs := refs ++ [other]
    if !refs.isEmpty && !a.refsOk then
      throw s!"{id} is named by {", ".intercalate refs}; --refs-ok drops it anyway"
    return .committed (← publish l dir (remove o id) [] [id] subject (some msgBody) intent [] trailers)
  | some t =>
    let moved ← liftExcept <|
      if t == sec then pure (o.modify k fun s => { s with items := s.items.set! j item })
      else insert (remove o id) item (if a.top then .top t else .bottom t)
    return .committed (← publish l dir moved [(id, newText)] [] subject (some msgBody) intent [] trailers)

/-- Where the item `id` is, or went, from `HEAD`'s files and trailers, none
when the history has no such item: its section and last commit when it is
there; else the commit that deleted it, `finished` or `dropped` (the
`Rr2-dropped` trailer), the answer it was dropped with (`Rr2-decided`), and
the item that replaced it (a commit with `Rr2-replaces: ID -> NEW`). -/
def whereIs (dir : System.FilePath) (id : String) : IO (Option String) := do
  -- One commit for every look, so the answer is of one state.
  let head := (← gitOk dir #["rev-parse", "HEAD"]).trimAscii.toString
  let o ← IO.ofExcept (parse (← gitOk dir #["show", s!"{head}:issues/ORDER"]))
  let trailerOf (sha key : String) : IO String :=
    return (← gitOk dir #["log", "-1", s!"--format=%(trailers:key={key},valueonly)", sha]).trimAscii.toString
  let last (extra : Array String) : IO String :=
    return (← gitOk dir (#["log", "-1", "--format=%H", head] ++ extra)).trimAscii.toString
  if let some (k, j) := locate o id then
    let sha ← last #["--", s!"issues/{id}.md"]
    return some s!"{id} is in {o[k]!.name}: {o[k]!.items[j]!.title} (last commit {sha})"
  let gone ← last #["--diff-filter=D", "--", s!"issues/{id}.md"]
  let mut out : List String := []
  if !gone.isEmpty then
    let dropped := (← trailerOf gone "Rr2-dropped") == id
    out := out ++ [s!"{id} was {if dropped then "dropped" else "finished"} in {gone}: {(← gitOk dir #["log", "-1", "--format=%s", gone]).trimAscii}"]
    let decided := ← trailerOf gone "Rr2-decided"
    if !decided.isEmpty then out := out ++ [s!"decided: {decided}"]
  -- A message that merely mentions the trailer is not it: the parsed trailer decides.
  let hits ← gitOk dir #["log", "--format=%H", "--fixed-strings", s!"--grep=Rr2-replaces: {id} ->", head]
  for rep in hits.splitOn "\n" |>.filter (!·.isEmpty) do
    let named := (← trailerOf rep "Rr2-replaces").splitOn "\n" |>.map (·.trimAscii.toString)
    if let some r := named.find? (·.startsWith s!"{id} ->") then
      out := out ++ [s!"{id} was replaced: {r} (commit {rep})"]
      break
  return if out.isEmpty then none else some ("\n".intercalate out)

/-- Everything wrong with the queue as `HEAD` of `dir` has it: ORDER's
format, `check` (ORDER against the item files, a line differing from its
file included) and `checkTitles`. It reads one commit, so it needs no lock;
an uncommitted edit is not seen (the next change refuses it). -/
def checkQueue (dir : System.FilePath) : IO (List String) := do
  let head := (← gitOk dir #["rev-parse", "HEAD"]).trimAscii.toString
  let order ← gitOk dir #["show", s!"{head}:issues/ORDER"]
  let names := (← gitOk dir #["ls-tree", "--name-only", s!"{head}:issues"]).splitOn "\n"
  let ids := names.filterMap fun n => (n.dropSuffix? ".md").map (·.toString) |>.filter isIssueId
  let files ← ids.mapM fun id => do return (id, ← gitOk dir #["show", s!"{head}:issues/{id}.md"])
  let queue := match parse order with
    | .ok o => check o (files.map fun (id, text) => (id, (titleOf text).getD ""))
    | .error e => [e]
  return queue ++ checkTitles files

/-- The item texts in the directory `dir`, one per file, by file name;
none when it does not exist. Hidden files are not proposals. -/
def readProposals (dir : System.FilePath) : IO (List String) := do
  unless ← dir.pathExists do return []
  let entries := (← dir.readDir).qsort (·.fileName < ·.fileName)
  let mut out := []
  for e in entries do
    if e.fileName.startsWith "." then continue
    out := out ++ [← IO.FS.readFile e.path]
  return out

/-! ## The command line -/

/-- The usage of the command `cmd` (`issueq`, `rr2 issue`). -/
def usage (cmd : String) : String :=
  s!"usage: {cmd} add [--section next|proposed|needs | --after ID] [--top] [--wait] [-F MSG] FILE|-
       {cmd} move ID (--section next|proposed|needs [--top] | --top | --after ID) [--wait] [-F MSG]
       {cmd} edit ID [--wait] [-F MSG] FILE|-
       {cmd} finish ID [--proposals DIR] [--wait] [-F MSG]
       {cmd} decide ID --by WHO [--round R] [--question Q] --choice N|TEXT --to next|proposed|needs|drop [--top] [--not-chosen TEXT] [--refs-ok] [--wait] [-F MSG] [FILE]
       {cmd} where ID
       {cmd} check
       {cmd} status ID
       {cmd} apply"

structure Opts where
  sec : Option String := none
  top : Bool := false
  after : Option String := none
  msg : Option String := none
  proposals : Option String := none
  wait : Bool := false
  by_ : Option String := none
  round : Option String := none
  question : Option String := none
  choice : Option String := none
  to : Option String := none
  notChosen : Option String := none
  refsOk : Bool := false
  rest : List String := []

def parseOpts : List String → Except String Opts
  | [] => .ok {}
  | "--section" :: s :: more => do
    let some name := sectionName s | .error s!"no section {s}: next, proposed or needs"
    pure { ← parseOpts more with sec := some name }
  | "--top" :: more => do pure { ← parseOpts more with top := true }
  | "--wait" :: more => do pure { ← parseOpts more with wait := true }
  | "--after" :: id :: more => do
    unless isIssueId id do .error s!"not an issue id: {id}"
    pure { ← parseOpts more with after := some id }
  | "-F" :: f :: more => do pure { ← parseOpts more with msg := some f }
  | "--proposals" :: d :: more => do pure { ← parseOpts more with proposals := some d }
  | "--by" :: v :: more => do pure { ← parseOpts more with by_ := some v }
  | "--round" :: v :: more => do pure { ← parseOpts more with round := some v }
  | "--question" :: v :: more => do pure { ← parseOpts more with question := some v }
  | "--choice" :: v :: more => do pure { ← parseOpts more with choice := some v }
  | "--to" :: v :: more => do pure { ← parseOpts more with to := some v }
  | "--not-chosen" :: v :: more => do pure { ← parseOpts more with notChosen := some v }
  | "--refs-ok" :: more => do pure { ← parseOpts more with refsOk := true }
  | a :: more => do
    if a.startsWith "-" && a != "-" then .error s!"unknown option {a}"
    let o ← parseOpts more
    pure { o with rest := a :: o.rest }

/-- Where `--section`, `--top` and `--after` put an item; `current` is the
section it is in, for a move with `--top` alone. -/
def placeOf (o : Opts) (current : Option String) : Except String Place :=
  match o.after, o.sec, o.top with
  | some a, none, false => .ok (.after a)
  | none, some s, true => .ok (.top s)
  | none, some s, false => .ok (.bottom s)
  | none, none, true => match current with
    | some s => .ok (.top s)
    | none => .ok (.top "Proposed")
  | none, none, false => match current with
    | some _ => .error "say where: --section, --top or --after"
    | none => .ok (.bottom "Proposed")
  | _, _, _ => .error "--after goes with neither --section nor --top"

def readText (arg : String) : IO String :=
  if arg == "-" then do (← IO.getStdin).readToEnd else IO.FS.readFile arg

def checkId (id : String) : IO Unit :=
  unless isIssueId id do throw (IO.userError s!"not an issue id: {id}")

/-! ## Applying intents, under the lock -/

/-- The commit already made for the intent `id` in `HEAD`'s history, named
by its trailer: there when a run was cut short between the commit and the
outcome's record. -/
def committedFor (l : Locked) (dir : System.FilePath) (id : String) : IO (Option String) := do
  let out ← l.gitOk dir #["log", "--format=%H", "--fixed-strings", s!"--grep={intentTrailer id}", "HEAD"]
  for sha in out.splitOn "\n" |>.filter (!·.isEmpty) do
    let named ← l.gitOk dir #["log", "-1", "--format=%(trailers:key=Queue-intent,valueonly)", sha]
    if named.trimAscii.toString == id then return some sha
  return none

/-- What the command printed, rebuilt from its commit (`committedFor`): the
commit's trailer names a finish's proposals. -/
def replayOut (l : Locked) (dir : System.FilePath) (i : Intent) (sha : String) : IO String := do
  match i.cmd with
  | "add" => return s!"{i.id} {sha}"
  | "finish" =>
    let added := (← l.gitOk dir #["log", "-1", s!"--format=%(trailers:key={proposedTrailer},valueonly)", sha]).trimAscii.toString
    return " ".intercalate ((added.splitOn " ").filter (!·.isEmpty) ++ [sha])
  | _ => return sha

/-- Makes the change `i` says, under the lock: what the command prints, or
the reason the queue's content forbids it. -/
def runIntent (l : Locked) (dir : System.FilePath) (i : Intent) : IO (Except String String) := do
  let opts : Opts := { sec := i.sec, top := i.top, after := i.after }
  match i.cmd with
  | "add" =>
    match placeOf opts none with
    | .error e => return .error e
    | .ok place => return (← addIn l dir i.id i.text place i.why).map fun sha => s!"{i.id} {sha}"
  | "move" =>
    let q ← readChecked dir
    match placeOf opts ((locate q i.item).map fun (k, _) => q[k]!.name) with
    | .error e => return .error e
    | .ok place =>
      return (← moveIn l dir i.id i.item place i.why).map fun
        | .committed sha => sha
        | .alreadyThere => s!"{i.item} is already there"
  | "edit" => return (← editIn l dir i.id i.item i.text i.why)
  | "finish" =>
    return (← finishIn l dir i.id i.item i.proposals i.why).map fun (added, sha) => " ".intercalate (added ++ [sha])
  | "decide" =>
    let some a := i.decide | return .error "a decide intent without its arguments"
    return (← decideIn l dir i.id i.item a (if i.text.isEmpty then none else some i.text) i.why).map fun
      | .committed sha => sha
      | .alreadyThere => s!"{i.item} is already decided"
  | c => return .error s!"unknown command {c}"

/-- Settles the intent `i` and records its outcome: already recorded, there
is only its file to drop; its commit exists, the outcome is that commit (so
a replay makes no second one); otherwise it is applied, or rejected. -/
def settle (l : Locked) (dir : System.FilePath) (i : Intent) : IO Unit := do
  let received := if i.behind.isEmpty then "received" else s!"received behind {i.behind}"
  let base : Outcome := { intent := i.id, cmd := i.cmd, anchor := i.anchor, holder := i.behind, events := [received] }
  if (← outcomeOf l.common i.id).isSome then return ← dropIntent l.common i.id
  if let some sha ← committedFor l dir i.id then
    return ← recordOutcome l.common
      { base with events := [received, "applied (found by its trailer)"], out := ← replayOut l dir i sha }
  -- Only the queue's content rejects. A failure of the checkout or of git
  -- (a dirty `issues/`, a stale index lock) throws and leaves the intent
  -- pending, to be applied once it is mended; so does a commit that was made
  -- and then not confirmed, which the next application finds by its trailer.
  match ← runIntent l dir i with
  | .ok out => recordOutcome l.common { base with events := [received, "applied"], out }
  | .error why => recordOutcome l.common { base with events := [received, "rejected"], rejected := some why }

/-- Applies every pending intent, oldest first, under the lock: what the
holder of the lock does at each queue change and at its start, and what
the next command does if the holder did not. A failure stops it, the rest
staying pending. -/
def applyPending (l : Locked) (dir : System.FilePath) : IO Unit := do
  for i in ← pendingIntents l.common do settle l dir i

/-- What a holder does when it is done, after it let go of the lock: an
intent queued while it held the lock, or after it listed them, must not wait
for an unrelated command. While intents are pending it takes the lock
without waiting and applies them; when it cannot, the holder it met took the
lock after those intents were published, so it applies them (the loop is
bounded, a drain that keeps finding new intents is left to the next
command). A holder that is not this library calls this too. -/
def handoff (prog : String) (dir : System.FilePath) (drain : Locked → IO Unit) : IO Unit := do
  let common ← commonDir dir
  for _ in [0:100] do
    if (← pendingIntents common).isEmpty then return
    if (← tryWithLock prog dir drain).isNone then return

/-! ## The command line -/

/-- `ID pending`, behind `holder` when it is known. -/
def pendingLine (id holder : String) : String :=
  if holder.isEmpty then s!"{id} pending" else s!"{id} pending behind {holder}"

/-- What `status` says of an outcome, and its exit code: 0 applied, 1
rejected. -/
def describe (o : Outcome) : String × UInt32 :=
  let head := s!"{o.intent} {if o.rejected.isSome then "rejected" else "applied"}\ncommand: {o.cmd}\n"
  let anchor := if o.anchor.isEmpty then "" else s!"anchor: {o.anchor}\n"
  let holder := if o.holder.isEmpty then "" else s!"blocked by: {o.holder}\n"
  let events := String.join (o.events.map (s!"event: {·}\n"))
  match o.rejected with
  | some why => (head ++ anchor ++ holder ++ events ++ s!"reason: {why}", 1)
  | none => (head ++ anchor ++ holder ++ events ++ s!"result: {o.out}", 0)

/-- Publishes `draft` as an intent with a new id, and applies it: with the
lock free, at once, under it; else it stays pending behind the lock's
holder, which applies it at its next queue change, and this command says so
(`ID pending behind HOLDER`, exit 2) unless `wait`, which waits for the
lock's release and then applies it. What it reports is what the durable
record says once it has tried: exit 0 only when the change was made and
printed, 1 when it was rejected, 2 while it is pending, which includes an
intent that could not be applied for a failure of the checkout or of git
(its message on stderr). -/
def submit (prog : String) (dir : System.FilePath) (before : Locked → System.FilePath → IO Unit)
    (wait : Bool) (draft : Intent) : IO UInt32 := do
  let common ← commonDir dir
  let id ← claimId common ((← itemFiles dir).map (·.1)) (do pure (idFrom (← IO.getRandomBytes 6)))
  let i := { draft with id }
  let drain := fun l => do before l dir; applyPending l dir
  queueIntent common i
  let told ← IO.mkRef false
  let tell := fun holder => do
    IO.println (pendingLine id holder)
    (← IO.getStdout).flush
    told.set true
  let ran ← (do
    match ← tryWithLock prog dir drain with
    | some _ => pure ()
    | none =>
      let holder ← holderOf common
      -- The holder's name goes into the record, unless it was applied meanwhile.
      if (← pendingIntent common id).isSome then queueIntent common { i with behind := holder }
      -- The holder may have let go before the intent was there to see.
      if (← tryWithLock prog dir drain).isNone then
        tell holder
        if wait then withLock prog dir drain).toBaseIO
  if let .error e := ran then IO.eprintln s!"{prog}: {e}"
  try handoff prog dir drain
  catch e => IO.eprintln s!"{prog}: other pending intents are not applied: {e}"
  match ← outcomeOf common id with
  | some o => match o.rejected with
    | some why => IO.eprintln s!"{prog}: {why}"; return 1
    | none => IO.println o.out; return 0
  | none =>
    unless ← told.get do
      IO.println (pendingLine id (((← pendingIntent common id).map (·.behind)).getD ""))
    return 2

/-- The command `cmd` (`issueq`, `rr2 issue`), on the main checkout of the
current directory's repository: prints what it did; the exit code (0 only
when the change was made and printed, 1 for a failure or a rejection, 2 for
an intent still pending). Its messages start with `prog: `. `before` runs
under the lock before the changes, on the main checkout: rr2 settles there
the integrations a killed rr2 left, which this library does not know; the
executable `issueq` runs nothing there (README, "rr2's integrations"). -/
def cli (prog cmd : String) (before : Locked → System.FilePath → IO Unit) (args : List String) : IO UInt32 := do
  try
    let (sub, o) ← match args with
      | sub :: more => pure (sub, ← IO.ofExcept (parseOpts more))
      | [] => throw (IO.userError (usage cmd))
    let why ← o.msg.mapM IO.FS.readFile
    let (dir, _) ← mainCheckout (← IO.currentDir)
    let draft : Intent := { id := "", cmd := sub, sec := o.sec, top := o.top, after := o.after, why }
    match sub, o.rest with
    | "add", [file] =>
      let text ← readText file
      discard <| IO.ofExcept (placeOf o none)
      submit prog dir before o.wait { draft with text }
    | "move", [id] =>
      checkId id
      submit prog dir before o.wait { draft with item := id }
    | "edit", [id, file] =>
      checkId id
      submit prog dir before o.wait { draft with item := id, text := ← readText file }
    | "finish", [id] =>
      checkId id
      let proposals ← match o.proposals with
        | some d => readProposals d
        | none => pure []
      submit prog dir before o.wait { draft with item := id, proposals }
    | "decide", id :: file =>
      checkId id
      let (some by_, some choice, some dest) := (o.by_, o.choice, o.to)
        | throw (IO.userError s!"decide needs --by, --choice and --to\n{usage cmd}")
      let text ← match file with
        | [f] =>
          let t ← readText f
          if t.trimAscii.isEmpty then throw (IO.userError "FILE is empty: give the item's text or no FILE")
          pure t
        | [] => pure ""
        | _ => throw (IO.userError (usage cmd))
      -- The day by git's own clock and identity: `NAME <EMAIL> EPOCH ZONE`.
      let ident := ((← gitOk dir #["var", "GIT_COMMITTER_IDENT"]).trimAscii.toString.splitOn " ").reverse
      let some secs := (ident.getD 1 "").toNat?
        | throw (IO.userError s!"git gives no date: {ident}")
      let a : DecideArgs :=
        { by_ := by_, round := o.round, choice := choice, dest := dest, top := o.top, refsOk := o.refsOk,
          question := o.question, notChosen := o.notChosen, date := dateOf secs }
      submit prog dir before o.wait { draft with item := id, text, decide := some a }
    | "where", [id] =>
      checkId id
      match ← whereIs dir id with
      | some t => IO.println t; return 0
      | none => throw (IO.userError s!"no item {id} in the history")
    | "check", [] =>
      let bad ← checkQueue dir
      for b in bad do IO.println b
      return if bad.isEmpty then 0 else 1
    | "apply", [] =>
      let drain := fun l => do before l dir; applyPending l dir
      withLock prog dir drain
      handoff prog dir drain
      return 0
    | "status", [id] =>
      checkId id
      let common ← commonDir dir
      if let some o ← outcomeOf common id then
        let (text, code) := describe o
        IO.println text
        return code
      if let some i ← pendingIntent common id then
        IO.println (pendingLine id i.behind)
        return 2
      -- Settled between the two looks: the holder records the outcome, then
      -- drops the intent.
      if let some o ← outcomeOf common id then
        let (text, code) := describe o
        IO.println text
        return code
      throw (IO.userError s!"no intent {id}")
    | _, _ => throw (IO.userError (usage cmd))
  catch e =>
    IO.eprintln s!"{prog}: {e}"
    return 1

end Issueq
