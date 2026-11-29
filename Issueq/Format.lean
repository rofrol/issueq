/-! The queue's format, purely: `issues/ORDER` (`parse`, `render`), the
check of it against the item files `issues/ID.md` (`check`), an item's
title (`titleOf`, and what a written one must be, `checkedTitle`) and the
ids (`isIssueId`, `idFrom`). It imports no other
module, so a reader of the queue can take the format alone; reading and
changing the files under the lock is `Issueq.lean`'s.

The format is rr's, which rr2, `rr2-view` and AgentDeck's `ad todo` read:
sections `## NAME`, each followed by an empty line and its `ID TITLE`
lines, an empty line between sections; an item's file starts with its
title. -/

namespace Issueq

/-- An issue id of the queue's format: six characters of a-z and 2-7. -/
def isIssueId (s : String) : Bool :=
  s.length == 6 && s.all fun c => ('a' ≤ c && c ≤ 'z') || ('2' ≤ c && c ≤ '7')

structure Item where
  id : String
  title : String
  deriving BEq, Repr, Inhabited

structure Section where
  name : String
  items : Array Item
  deriving BEq, Repr, Inhabited

abbrev Order := Array Section

/-- The section a command names: `next`, `proposed` or `needs`. -/
def sectionName : String → Option String
  | "next" => some "Next, in order"
  | "proposed" => some "Proposed"
  | "needs" => some "Needs a decision"
  | _ => none

/-- An `issues/ORDER` text read strictly: `## NAME` lines and `ID TITLE`
lines after the first of them, empty lines anywhere; anything else is an
error naming its line. -/
def parse (text : String) : Except String Order := do
  let mut out : Order := #[]
  let mut n := 0
  for line in text.splitOn "\n" do
    n := n + 1
    if line.isEmpty then continue
    if let some name := line.dropPrefix? "## " then
      out := out.push { name := name.toString, items := #[] }
      continue
    if out.isEmpty then throw s!"issues/ORDER line {n}: an item before the first section"
    match line.splitOn " " with
    | id :: rest@(_ :: _) =>
      let title := " ".intercalate rest
      unless isIssueId id && !title.trimAscii.isEmpty do
        throw s!"issues/ORDER line {n}: not `ID TITLE`"
      out := out.modify (out.size - 1) fun s => { s with items := s.items.push { id, title } }
    | _ => throw s!"issues/ORDER line {n}: not `ID TITLE`"
  return out

/-- The text of `o`, in the format `parse` reads and rr writes. -/
def render (o : Order) : String :=
  "\n".intercalate <| o.toList.map fun s =>
    s!"## {s.name}\n" ++ if s.items.isEmpty then "" else
      "\n" ++ String.join (s.items.toList.map fun i => s!"{i.id} {i.title}\n")

def ids (o : Order) : List String :=
  o.toList.flatMap fun s => s.items.toList.map (·.id)

/-- Where the item `id` is: its section's index and its own in it. -/
def locate (o : Order) (id : String) : Option (Nat × Nat) := Id.run do
  for h : k in [0:o.size] do
    if let some j := o[k].items.findIdx? (·.id == id) then return some (k, j)
  return none

def remove (o : Order) (id : String) : Order :=
  o.map fun s => { s with items := s.items.filter (·.id != id) }

/-- Where an item goes. -/
inductive Place where
  | top (sec : String)
  | bottom (sec : String)
  | after (id : String)
  deriving BEq, Repr

def insert (o : Order) (item : Item) : Place → Except String Order
  | .top sec => match o.findIdx? (·.name == sec) with
    | some k => .ok (o.modify k fun s => { s with items := #[item] ++ s.items })
    | none => .error s!"no section `{sec}` in issues/ORDER"
  | .bottom sec => match o.findIdx? (·.name == sec) with
    | some k => .ok (o.modify k fun s => { s with items := s.items.push item })
    | none => .error s!"no section `{sec}` in issues/ORDER"
  | .after other => match locate o other with
    | some (k, j) => .ok (o.modify k fun s =>
        { s with items := (s.items.extract 0 (j + 1)).push item ++ s.items.extract (j + 1) s.items.size })
    | none => .error s!"no item {other} in issues/ORDER"

/-- What is wrong with a queue whose ORDER is `o` and whose item files are
`files` (each id with its file's first line): a section named twice, an id
listed twice, an item without its file or whose file has another title, a
file without its item. Files whose names are no ids (README.md) are not
items. -/
def check (o : Order) (files : List (String × String)) : List String := Id.run do
  let mut bad : List String := []
  let names := o.toList.map (·.name)
  if names.eraseDups.length != names.length then bad := bad ++ ["a section is named twice in issues/ORDER"]
  let listed := ids o
  for id in listed.eraseDups do
    if listed.count id > 1 then bad := bad ++ [s!"{id} is listed more than once in issues/ORDER"]
  for s in o do
    for i in s.items do
      match files.lookup i.id with
      | none => bad := bad ++ [s!"{i.id} is in issues/ORDER but has no issues/{i.id}.md"]
      | some t => if t != i.title then bad := bad ++ [s!"issues/{i.id}.md's title is not its title in issues/ORDER"]
  for (id, _) in files do
    unless listed.contains id do bad := bad ++ [s!"issues/{id}.md is not in issues/ORDER"]
  return bad

/-- The title of an item's text, its first line; none when that is empty. -/
def titleOf (text : String) : Option String :=
  let t := ((text.splitOn "\n").headD "").trimAscii.toString
  if t.isEmpty then none else some t

/-- The most code points an item's title may have. -/
def titleLimit : Nat := 100

/-- How to repair a title over the limit. -/
def titleRepair : String :=
  "write a short name on the first line and move the whole old first line, unchanged, into the body (after an empty line)"

/-- The title of an item's text that is to be written: `titleOf`'s, refused
when it is empty or over `titleLimit` code points, with how to repair it;
never truncated. A long first line with nothing but white space after it has
no title of its own. -/
def checkedTitle (text : String) : Except String String :=
  match titleOf text with
  | none => .error "the item's first line, its title, is empty"
  | some t =>
    if t.length ≤ titleLimit then .ok t
    else if (text.splitOn "\n").drop 1 |>.all (·.trimAscii.isEmpty) then
      .error s!"title missing: the text has no separate title (its only line has {t.length} code points, over {titleLimit}): {titleRepair}"
    else .error s!"the title has {t.length} code points, over {titleLimit}: {titleRepair}"

/-- What `checkedTitle` refuses in the item files `files` (each id with its
file's whole text), each named by its file. `check` does not report it: a
queue holding such a title is still changed, and repaired. -/
def checkTitles (files : List (String × String)) : List String :=
  files.filterMap fun (id, text) =>
    match checkedTitle text with
    | .ok _ => none
    | .error why => some s!"issues/{id}.md: {why}"

/-- `id` taken from six random bytes, one character of the queue's alphabet
from each. -/
def idFrom (bytes : ByteArray) : String :=
  let alphabet := "abcdefghijklmnopqrstuvwxyz234567".toList
  String.ofList (bytes.toList.map fun b => alphabet[b.toNat % 32]!)

/-! ## An item's text: the question pair and the Decided lines (Rule 5)

An item's file is its title, an empty line, then optionally the pair
`Question: ...?` / `Options: a | b ...` (a question item), then the
`Decided by ...` lines of earlier answers, newest first, then (after an
empty line) the body. -/

/-- An item's text taken apart: the title, the pair's two lines (none when
the item has no `Question:` line first), the Decided lines, the body. -/
structure Parts where
  title : String
  pair : Option (String × String) := none
  decided : List String := []
  body : String := ""
  deriving BEq, Repr

def Parts.question (p : Parts) : Option String :=
  p.pair.bind fun (q, _) => (q.dropPrefix? "Question: ").map (·.toString)

/-- The entries of the pair's `Options:` line. -/
def Parts.options (p : Parts) : List String :=
  match p.pair.bind fun (_, o) => (o.dropPrefix? "Options: ").map (·.toString) with
  | some o => (o.splitOn " | ").map (·.trimAscii.toString)
  | none => []

def decidedPrefix := "Decided by "

def splitParts (text : String) : Parts := Id.run do
  let lines := text.splitOn "\n"
  let title := lines.headD ""
  let mut rest := (lines.drop 1).dropWhile (·.isEmpty)
  let mut pair := none
  if let (q :: o :: more) := rest then
    if q.startsWith "Question: " && o.startsWith "Options: " then
      pair := some (q, o)
      rest := more
  let decided := rest.takeWhile (·.startsWith decidedPrefix)
  rest := (rest.drop decided.length).dropWhile (·.isEmpty)
  return { title, pair, decided, body := "\n".intercalate rest |>.trimAsciiEnd.toString }

/-- The text of `p`, as `splitParts` reads it. -/
def Parts.render (p : Parts) : String :=
  let head := (p.pair.map fun (q, o) => [q, o]).getD [] ++ p.decided
  let body := if p.body.isEmpty then "" else p.body ++ "\n"
  p.title ++ "\n" ++ (if head.isEmpty && body.isEmpty then "" else "\n")
    ++ String.join (head.map (· ++ "\n")) ++ (if head.isEmpty || body.isEmpty then "" else "\n") ++ body

/-- Rule 5's line for an answer. -/
def decidedLine (who date : String) (round : Option String) (choice notChosen : String) : String :=
  let r := (round.map fun r => s!" (round {r})").getD ""
  s!"{decidedPrefix}{who} {date}{r}: {choice}. Not chosen: {notChosen}."

/-- The line with its date taken out, to tell the same answer given on
another day: `Decided by WHO` and what follows the date. -/
def decidedWithoutDate (line : String) : String :=
  match (line.drop decidedPrefix.length).toString.splitOn " " with
  | who :: _date :: more => s!"{who} {" ".intercalate more}"
  | _ => line

/-- A line in `decidedLine`'s form: `Decided by WORD YYYY-MM-DD[ (round WORD)]:
CHOICE. Not chosen: OTHERS.`. -/
def isDecidedLine (l : String) : Bool :=
  match l.dropPrefix? decidedPrefix with
  | none => false
  | some rest =>
    let ws := (rest.toString.splitOn " ")
    let date := ((ws.getD 1 "").dropSuffix? ":").map (·.toString) |>.getD (ws.getD 1 "")
    let dateOk := date.length == 10 && (date.toList.zipIdx.all fun (c, i) =>
      if i == 4 || i == 7 then c == '-' else c.isDigit)
    let afterDate := (rest.toString.splitOn ": ").drop 1
    let who := ws.getD 0 ""
    !who.isEmpty && dateOk && l.endsWith "." && !afterDate.isEmpty
      && (l.splitOn " Not chosen: ").length == 2

/-- What is wrong with the item text `text` in the section `sec`, by Rule 5:
an item in "Needs a decision" carries the pair (a question ending in `?`,
at least two options); one in "Next, in order" carries none; one in
"Proposed" may carry it; a Decided line is `Decided by WHO DATE ...: CHOICE.
Not chosen: ....`, which stands right below the pair or the title, and no
`Question:`/`Options:` line stands alone. This is the one rule set of the
item texts; `decide` and a linter use it alike. -/
def lintItem (sec : String) (text : String) : List String := Id.run do
  let p := splitParts text
  let mut bad : List String := []
  if titleOf text |>.isNone then bad := bad ++ ["the title is empty"]
  match p.pair with
  | some _ =>
    if sec == "Next, in order" then bad := bad ++ ["an item in Next, in order carries no Question:/Options: pair"]
    unless (p.question.getD "").endsWith "?" do bad := bad ++ ["the Question: line does not end with ?"]
    if p.options.length < 2 || p.options.any (·.isEmpty) then
      bad := bad ++ ["the Options: line has fewer than two options"]
  | none =>
    if sec == "Needs a decision" then bad := bad ++ ["an item in Needs a decision must carry the Question:/Options: pair"]
  for l in p.decided do
    unless isDecidedLine l do bad := bad ++ [s!"not a Decided line (Decided by WHO DATE ...: CHOICE. Not chosen: ....): {l}"]
  -- Outside the head, a stray pair is a malformed item.
  for l in (p.body.splitOn "\n") do
    if l.startsWith "Question:" || l.startsWith "Options:" then
      bad := bad ++ [s!"`{l.take 30}` is not where Rule 5 puts it (right below the title, above the Decided lines)"]
  return bad

/-- The UTC date `YYYY-MM-DD` of a Unix time (days from civil, Hinnant). -/
def dateOf (epoch : Nat) : String :=
  let z := epoch / 86400 + 719468
  let era := z / 146097
  let doe := z - era * 146097
  let yoe := (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
  let doy := doe - (365 * yoe + yoe / 4 - yoe / 100)
  let mp := (5 * doy + 2) / 153
  let d := doy - (153 * mp + 2) / 5 + 1
  let m := if mp < 10 then mp + 3 else mp - 9
  let y := yoe + era * 400 + (if m ≤ 2 then 1 else 0)
  let two (n : Nat) := if n < 10 then s!"0{n}" else s!"{n}"
  s!"{y}-{two m}-{two d}"

/-- The answer `choice` (the number of an option, from 1, or its text) among
`options`: the option's text and the others. -/
def resolveChoice (options : List String) (choice : String) : Except String (String × List String) :=
  let pick (i : Nat) := (options[i]!, options.eraseIdx i)
  -- An option's own text wins over a number: `Options: 2 | 1` has a `2`.
  match options.findIdx? (· == choice.trimAscii.toString), choice.toNat? with
  | some i, _ => .ok (pick i)
  | none, some n => if 1 ≤ n && n ≤ options.length then .ok (pick (n - 1))
      else .error s!"--choice {n} is not one of the {options.length} options"
  | none, none => .error s!"--choice {choice} is none of the options: {" | ".intercalate options}"

end Issueq
