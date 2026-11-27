import Lean.Data.Json
import Issueq.Git

/-! The durable record of a queue-changing command: its intent, and later
its outcome. Both live in the repository's git common dir, beside the lock
(`issueq/intents/ID.json`, `issueq/outcomes/ID.json`), outside `issues/` so
that they never make `issues/` unclean and are never committed.

A command first publishes its intent (the command, its anchor, the text and
the commit message, the id), then applies it under the lock; if another
holds the lock, whoever holds it applies the pending intents at its next
queue change, and any later command applies them at its start. The queue's
commit carries the intent's id as a trailer, so an intent whose commit
exists is never applied twice, and the outcome, written after the commit,
is only a record of what happened. This module holds the records;
applying them is `Issueq.lean`'s. -/

namespace Issueq

open Lean

/-- What a `decide` says (`Issueq.decideIn`); `date` is the day the command
was given, fixed in the intent so that a replay writes the same line. -/
structure DecideArgs where
  by_ : String
  round : Option String := none
  choice : String
  dest : String
  top : Bool := false
  question : Option String := none
  notChosen : Option String := none
  refsOk : Bool := false
  date : String
  deriving ToJson, FromJson

/-- A queue-changing command waiting to be applied. `id` is the intent's
and, for `add`, the new item's. `behind` is who held the queue lock when
the intent was queued, empty when it was not held. -/
structure Intent where
  id : String
  cmd : String
  item : String := ""
  sec : Option String := none
  top : Bool := false
  after : Option String := none
  text : String := ""
  proposals : List String := []
  why : Option String := none
  decide : Option DecideArgs := none
  behind : String := ""
  deriving ToJson, FromJson

/-- The item the command is anchored on: where it goes, else what it acts
on; empty for an `add` at a section. -/
def Intent.anchor (i : Intent) : String := i.after.getD i.item

/-- What became of an intent: the events it saw in order, then either the
reason it was rejected or what it printed (`out`, ending in the commit's
sha unless the move changed nothing). -/
structure Outcome where
  intent : String
  cmd : String
  anchor : String
  holder : String
  events : List String
  rejected : Option String := none
  out : String := ""
  deriving ToJson, FromJson

def intentsDir (common : System.FilePath) : System.FilePath := common / "issueq" / "intents"
def outcomesDir (common : System.FilePath) : System.FilePath := common / "issueq" / "outcomes"

/-- Writes `text` to `path` by a rename, so a reader sees the old file or
the new one whole. -/
def writeWhole (path : System.FilePath) (text : String) : IO Unit := do
  let tmp := System.FilePath.mk (path.toString ++ ".issueq-tmp")
  IO.FS.writeFile tmp text
  IO.FS.rename tmp path

/-- The ids in `dir`'s `ID.json` files. -/
def jsonIds (dir : System.FilePath) : IO (List String) := do
  unless ← dir.pathExists do return []
  return (← dir.readDir).toList.filterMap fun e => (e.fileName.dropSuffix? ".json").map (·.toString)

def readJson [FromJson α] (path : System.FilePath) : IO α := do
  let j ← IO.ofExcept (Json.parse (← IO.FS.readFile path))
  IO.ofExcept (fromJson? j)

/-- Publishes `i`, whole or not at all. -/
def queueIntent (common : System.FilePath) (i : Intent) : IO Unit := do
  IO.FS.createDirAll (intentsDir common)
  writeWhole (intentsDir common / s!"{i.id}.json") (toJson i).compress

/-- The intent at `path`, with its modification time; none when it is gone
(another holder applied it and dropped it while we looked). A file that
does not parse (a write cut short, another version's) is set aside as
`ID.json.unreadable` for the owner, so it blocks no other intent. -/
def readIntent (path : System.FilePath) : IO (Option (IO.FS.SystemTime × Intent)) := do
  let r ← (do pure ((← path.metadata).modified, ← readJson path)).toBaseIO
  match r with
  | .ok v => return some v
  | .error e =>
    if !(← path.pathExists) then return none
    IO.eprintln s!"issueq: {path} is not readable ({e}); set aside as {path}.unreadable"
    IO.FS.rename path (path.toString ++ ".unreadable")
    return none

/-- The intents not yet applied, in the order they were queued (the files'
modification times, then their ids). -/
def pendingIntents (common : System.FilePath) : IO (List Intent) := do
  let mut found : List (IO.FS.SystemTime × String × Intent) := []
  for id in (← jsonIds (intentsDir common)) do
    if let some (t, i) ← readIntent (intentsDir common / s!"{id}.json") then
      found := (t, id, i) :: found
  let sorted := found.toArray.qsort fun (t, a, _) (u, b, _) =>
    t.sec < u.sec || (t.sec == u.sec && (t.nsec < u.nsec || (t.nsec == u.nsec && a < b)))
  return sorted.toList.map (·.2.2)

def pendingIntent (common : System.FilePath) (id : String) : IO (Option Intent) :=
  return (← readIntent (intentsDir common / s!"{id}.json")).map (·.2)

def outcomeOf (common : System.FilePath) (id : String) : IO (Option Outcome) := do
  let path := outcomesDir common / s!"{id}.json"
  if ← path.pathExists then some <$> readJson path else pure none

def dropIntent (common : System.FilePath) (id : String) : IO Unit := do
  let path := intentsDir common / s!"{id}.json"
  if ← path.pathExists then IO.FS.removeFile path

/-- Records `o`, then drops its intent: a crash between the two leaves
both, and the next application sees the outcome and drops the intent. -/
def recordOutcome (common : System.FilePath) (o : Outcome) : IO Unit := do
  IO.FS.createDirAll (outcomesDir common)
  writeWhole (outcomesDir common / s!"{o.intent}.json") (toJson o).compress
  dropIntent common o.intent

/-- A new id, claimed for good by creating its directory in `issueq/ids/`,
which fails when another command has it: two commands never share an id,
which also names an intent's files. `taken` are the ids the queue has. -/
def claimId (common : System.FilePath) (taken : List String) (fresh : IO String) : IO String := do
  IO.FS.createDirAll (common / "issueq" / "ids")
  for _ in [0:100] do
    let id ← fresh
    if taken.contains id then continue
    try
      IO.FS.createDir (common / "issueq" / "ids" / id)
      return id
    catch _ => continue
  throw (IO.userError "no free issue id after 100 tries")

end Issueq
