module

public import Operations.CallablePromotion
public import Operations.CallableSource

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
def verify (p : CallableReceiver.Plan) (tree : Readback) (entries : Entries) :
    Except String (PLift (∃ physical, ∀ e ∈ entries, CallablePromotion.Valid p tree physical e)) := do
  let ⟨checked⟩ ← GraphRealization.check p.input p.initial p.final tree
  let physical := checked.strict p.initialized p.moved
  let some files := files? p tree | throw "file reparse failed"
  let some units := build (resolve files) (entries.map (·.1.1)).eraseDups | throw "missing physical unit"
  let some ⟨all⟩ := scan physical files units entries | throw "physical callable mismatch"
  return ⟨physical, all⟩

/-- On the old budget the cached path returns the old contract itself. -/
def check (p : CallableReceiver.Plan) (tree : Readback) (entries : Entries) :
    Except String (PLift (CallablePromotion.Checked p tree entries)) := do
  let ⟨bounded⟩ ← bounds entries
  let ⟨complete⟩ ← verify p tree entries
  return ⟨by obtain ⟨physical, all⟩ := complete; exact ⟨bounded, physical, all⟩⟩

end EsmSplit.Approaches.Operations.CallableCache

end
