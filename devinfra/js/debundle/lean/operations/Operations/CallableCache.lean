module

public import Operations.CallablePromotion
public import Operations.CallableSource
public import Operations.InputSlices
public import Operations.LiveClosureSource

public section

namespace EsmSplit.Approaches.Operations.CallableCache

open CallableSource CallablePromotion ModuleFiles

/-- A lookup can fail but cannot substitute an entry for another key.
The parser and its exact input graph/tree are indices of the table. -/
private abbrev Table {K : Type} {V : K → Type} (read : (k : K) → Option (V k)) :=
  List (Σ key, {v // read key = some v})

private def build {K : Type} {V : K → Type} (read : (k : K) → Option (V k)) (keys : List K) :
    Option (Table read) :=
  keys.mapM fun key =>
    match found : read key with
    | none => none
    | some value => some ⟨key, value, found⟩

private def lookup {K : Type} {V : K → Type} [DecidableEq K] {read : (k : K) → Option (V k)} (rows : Table read)
    (key : K) : Option {v // read key = some v} :=
  rows.findSome? fun ⟨k, v⟩ => if h : k = key then some (h ▸ v) else none

variable {p : CallableReceiver.Plan} {tree : Readback}

private structure Files (p : CallableReceiver.Plan) (tree : Readback) where
  inputs : Table (input? p.input p.initial)
  outputs : Table (output? p.final tree)

/-- Each original and physical file is reparsed once. No parser is called
from the subsequent lookup, including for nested sites. -/
private def files? (p : CallableReceiver.Plan) (tree : Readback) : Option (Files p tree) := do
  let inputs ← build (input? p.input p.initial) (p.input.files.toList.map (·.1.name))
  let outputs ← build (output? p.final tree) (p.final.checked.program.modules.map (·.name))
  return ⟨inputs, outputs⟩

private def resolve (files : Files p tree) (unit : Nat) :
    Option {pair // locations? p.input p.initial p.final tree unit = some pair} := do
  match pos : position? p.final unit with
  | none => none
  | some (owner, rank) =>
    let ⟨out, output⟩ ← lookup files.outputs owner
    match located : site? p.initial p.final owner out unit rank with
    | none => none
    | some site =>
      let ⟨source, origin⟩ ← lookup files.inputs site.source
      match found : pair? p.initial unit out site source with
      | none => none
      | some pair => return ⟨pair, (locations_of_files pos output located origin).trans found⟩

private def scan (physical : GraphRealization.Realized p.input p.initial p.final p.ops tree)
    (files : Files p tree) (units : Table (resolve files)) :
    (xs : Entries) → Option (PLift (∀ e ∈ xs, CallablePromotion.Valid p tree physical e))
  | [] => some ⟨by simp⟩
  | e :: rest => do
    let ⟨⟨(src, dst), found⟩, _⟩ ← lookup units e.1.1
    if before : raw? src e.1.1 e.1.2 = some e.2 then
      if after : raw? dst e.1.1 e.1.2 = some e.2 then
        let ev : Evidence p.input p.initial p.final tree e.1.1 e.1.2 :=
          ⟨physical.toChecked, src, dst, found, e.2, before, after⟩
        let ⟨tail⟩ ← scan physical files units rest
        return ⟨by
          intro item mem
          rcases List.mem_cons.mp mem with rfl | later
          · exact valid_of_evidence ev rfl
          · exact tail item later⟩
      else none
    else none

/-- Recheck the same physical graph once, and resolve each distinct unit once. -/
private def verify (p : CallableReceiver.Plan) (tree : Readback) (entries : Entries) :
    Except String (PLift (∃ physical, ∀ e ∈ entries, CallablePromotion.Valid p tree physical e)) := do
  let ⟨checked⟩ ← GraphRealization.check p.input p.initial p.final tree
  let physical := checked.strict p.initialized p.moved
  let some files := files? p tree | throw "file reparse failed"
  let some units := build (resolve files) (entries.map (·.1.1)).eraseDups | throw "missing physical unit"
  let some ⟨all⟩ := scan physical files units entries | throw "physical callable mismatch"
  return ⟨physical, all⟩

/-- Work after the strict plan, neutral input projection and emitted tree
already exist. Charge all owners, including ones with no requested sites.
The last limit charges both raw? calls their entire file per row, even
when nested or when most of the files are unrelated. -/
structure Work where
  parses : Nat
  bytes : Nat
  units : Nat
  deriving Repr

def work (p : CallableReceiver.Plan) (tree : Readback) : Work :=
  let owners := p.final.checked.program.modules
  let inputs := p.input.files.toList
  let emitted := owners.map fun m =>
    (((tree.files.get? m.name).bind (·.sourceText)).map String.utf8ByteSize).getD 0
  ⟨inputs.length + owners.length,
   (inputs.map (·.1.source.utf8ByteSize)).sum + emitted.sum,
   p.input.nextUnit.toNat + (owners.map (·.body.length)).sum⟩

def rowLimit := 512

def budget (w : Work) (xs : Entries) : Prop :=
  xs.length ≤ rowLimit ∧ bytes xs ≤ maxBytes ∧
  w.parses ≤ 256 ∧ w.bytes ≤ 4194304 ∧ w.units ≤ 16384 ∧
  w.bytes * xs.length ≤ 536870912 ∧ (xs.map Prod.fst).Nodup

def preflight (w : Work) (xs : Entries) : Except String (PLift (budget w xs)) := do
  if n : xs.length ≤ rowLimit then
    if b : bytes xs ≤ maxBytes then
      if r : w.parses ≤ 256 ∧ w.bytes ≤ 4194304 ∧ w.units ≤ 16384 ∧ w.bytes * xs.length ≤ 536870912 then
        if d : (xs.map Prod.fst).Nodup then
          return ⟨n, b, r.1, r.2.1, r.2.2.1, r.2.2.2, d⟩
        else throw "duplicate source key"
      else throw "callable replay work limit"
    else throw "callable byte limit"
  else throw "callable count limit"

/-- On the old budget the cached path returns the old contract itself. -/
def check (p : CallableReceiver.Plan) (tree : Readback) (entries : Entries) :
    Except String (PLift (CallablePromotion.Checked p tree entries)) := do
  let ⟨bounded⟩ ← bounds entries
  let _ ← preflight (work p tree) entries
  let ⟨complete⟩ ← verify p tree entries
  return ⟨by obtain ⟨physical, all⟩ := complete; exact ⟨bounded, physical, all⟩⟩

structure Joined (p : CallableReceiver.Plan) (tree : Readback) (xs : Entries) : Prop where
  bounded : budget (work p tree) xs
  projected : ∃ s : InputSlices p p.final.startupDisplay, s.entries = xs
  physical : GraphRealization.Realized p.input p.initial p.final p.ops tree
  complete : ∀ e ∈ xs, CallablePromotion.Valid p tree physical e

def join (p : CallableReceiver.Plan) (tree : Readback)
    (input : InputSlices p p.final.startupDisplay) (xs : Entries) :
    Except String (PLift (Joined p tree xs)) := do
  let ⟨bounded⟩ ← preflight (work p tree) xs
  if same : input.entries = xs then
    let ⟨complete⟩ ← verify p tree xs
    return ⟨by
      obtain ⟨physical, all⟩ := complete
      exact ⟨bounded, ⟨input, same⟩, physical, all⟩⟩
  else throw "wrong startup projection"

variable {xs : Entries}

theorem Joined.whole (j : Joined p tree xs) :
    xs = InputSliceCheck.projection p ∧
    (GraphRealization.decode p.input p.final tree >>=
      (CoreJS.LinkedInput.installTemplates · p.final.templates)) = .ok p.final.layout.installed := by
  obtain ⟨s, eq⟩ := j.projected
  exact ⟨eq.symm.trans s.derived, j.physical.installed⟩

theorem Joined.exact (j : Joined p tree xs) {u k : Nat} {text : String}
    (member : ((u, k), text) ∈ xs) :
    ∃ src dst, locations? p.input p.initial p.final tree u = some (src, dst) ∧
      raw? src u k = some text ∧ raw? dst u k = some text := by
  obtain ⟨e, _, same⟩ := j.complete _ member
  change e.text = text at same
  rw [← same]
  exact e.exact

/-- Use the supplied rows unchanged in the existing receiver contract. -/
def view (p : CallableReceiver.Plan) (tree : Readback) (xs : Entries)
    (j : Joined p tree xs) : LiveClosureSource.View p tree :=
  ⟨j.physical, xs, by
    obtain ⟨s, rfl⟩ := j.projected
    exact s.distinct, by
    intro k text mem
    obtain ⟨src, dst, found, before, after⟩ := j.exact (u := k.1) (k := k.2) mem
    exact ⟨⟨j.physical.toChecked, src, dst, found, text, before, after⟩, rfl⟩⟩

end EsmSplit.Approaches.Operations.CallableCache

end
