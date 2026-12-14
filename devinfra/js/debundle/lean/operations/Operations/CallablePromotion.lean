module

public import Operations.CallableReceiver
public import Operations.CallableSource
public import Operations.GraphRealization
public import Operations.GraphTrace
public import EsmSplit.ModuleFiles

public section

namespace EsmSplit.Approaches.Operations.CallablePromotion

open ModuleFiles

abbrev Entry := (Nat × Nat) × String
abbrev Entries := List Entry

/-- Bound the test-only gate before any per-site reparsing. Nested functions
cost their full UTF-8 length again, even inside another charged slice. -/
def maxEntries := 128
def maxBytes := 1048576

def bytes (entries : Entries) : Nat := (entries.map fun e => e.2.utf8ByteSize).sum

structure Bounded (entries : Entries) : Prop where
  count : entries.length ≤ maxEntries
  total : bytes entries ≤ maxBytes
  distinct : (entries.map Prod.fst).Nodup

def bounds (entries : Entries) : Except String (PLift (Bounded entries)) := do
  if h : entries.length ≤ maxEntries then
    if b : bytes entries ≤ maxBytes then
      if d : (entries.map Prod.fst).Nodup then return ⟨h, b, d⟩
      else throw "duplicate callable source key"
    else throw "callable source byte limit exceeded"
  else throw "callable source count limit exceeded"

variable {plan : CallableReceiver.Plan} {tree : Readback} {entries : Entries}

/-- A supplied entry is discharged only by the exact result of physical
checking for its own lexical coordinate on this strict replay. -/
@[expose] def Valid (plan : CallableReceiver.Plan) (tree : Readback)
    (physical : GraphRealization.Realized plan.input plan.initial plan.final plan.ops tree)
    (e : Entry) : Prop :=
  ∃ evidence, CallableSource.check? physical.toChecked e.1.1 e.1.2 = some evidence ∧
    evidence.text = e.2

theorem valid_of_evidence {physical : GraphRealization.Realized plan.input plan.initial plan.final plan.ops tree}
    {e : Entry} (ev : CallableSource.Evidence plan.input plan.initial plan.final tree e.1.1 e.1.2)
    (same : ev.text = e.2) : Valid plan tree physical e := by
  obtain ⟨result, found, text⟩ := ev.checked
  exact ⟨result, found, text.trans same⟩

structure Checked (plan : CallableReceiver.Plan) (tree : Readback) (entries : Entries) : Prop where
  bounded : Bounded entries
  physical : GraphRealization.Realized plan.input plan.initial plan.final plan.ops tree
  complete : ∀ e ∈ entries, Valid plan tree physical e

private def scan (plan : CallableReceiver.Plan) (tree : Readback)
    (physical : GraphRealization.Realized plan.input plan.initial plan.final plan.ops tree) :
    (xs : Entries) → Except String (PLift (∀ e ∈ xs, Valid plan tree physical e))
  | [] => pure ⟨by simp⟩
  | e :: rest => do
    match found : CallableSource.check? physical.toChecked e.1.1 e.1.2 with
    | none => throw "missing or changed physical callable source"
    | some evidence =>
      if same : evidence.text = e.2 then
        let ⟨tail⟩ ← scan plan tree physical rest
        return ⟨by
          intro item mem
          rcases List.mem_cons.mp mem with rfl | later
          · exact ⟨evidence, found, same⟩
          · exact tail item later⟩
      else throw "callable source differs from the supplied text"

/-- This checks every supplied entry. It cannot establish which entries
belong to the startup view; that requires a separate derivation. -/
def check (plan : CallableReceiver.Plan) (tree : Readback) (entries : Entries) :
    Except String (PLift (Checked plan tree entries)) := do
  let ⟨bounded⟩ ← bounds entries
  let ⟨physical⟩ ← GraphRealization.check plan.input plan.initial plan.final tree
  let realized := physical.strict plan.initialized plan.moved
  let ⟨complete⟩ ← scan plan tree realized entries
  return ⟨bounded, realized, complete⟩

theorem Checked.exact (h : Checked plan tree entries) {unit part : Nat} {text : String}
    (member : ((unit, part), text) ∈ entries) :
    ∃ src dst, CallableSource.locations? plan.input plan.initial plan.final tree unit = some (src, dst) ∧
      CallableSource.raw? src unit part = some text ∧ CallableSource.raw? dst unit part = some text := by
  obtain ⟨e, _, same⟩ := h.complete _ member
  change e.text = text at same
  rw [← same]
  exact e.exact

theorem Checked.installed (h : Checked plan tree entries) :
    (GraphRealization.decode plan.input plan.final tree >>=
      (CoreJS.LinkedInput.installTemplates · plan.final.templates)) = .ok plan.final.layout.installed :=
  h.physical.installed

/-- The integration must fix the actual derivation. A successful check of a
subset, or a derivation for another display, does not discharge this obligation. -/
abbrev Derive := CallableReceiver.Plan → CoreJS.Display → Option Entries

structure ForView (derive : Derive) (plan : CallableReceiver.Plan) (tree : Readback) (entries : Entries) : Prop
    extends Checked plan tree entries where
  whole : derive plan plan.final.startupDisplay = some entries

def checkView (derive : Derive) (plan : CallableReceiver.Plan) (tree : Readback) (entries : Entries) :
    Except String (PLift (ForView derive plan tree entries)) := do
  let ⟨checked⟩ ← check plan tree entries
  if whole : derive plan plan.final.startupDisplay = some entries then
    return ⟨checked, whole⟩
  else throw "callable source view is missing or different"

theorem ForView.unique {derive : Derive} {other : Entries}
    (a : ForView derive plan tree entries) (b : ForView derive plan tree other) : entries = other :=
  Option.some.inj (a.whole.symm.trans b.whole)

end EsmSplit.Approaches.Operations.CallablePromotion

end
