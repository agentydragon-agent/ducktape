module

public import Operations.GraphRealization
public import EsmSplit.CoreJS.JSString
public import EsmSplit.CoreJS.LinkedInput
public import EsmSplit.ESTreeSource
public import NativeJs.Input

public section

namespace EsmSplit.Approaches.Operations.CallableSource

open CoreJS ModuleFiles

/-- The whole unit must admit the linker's lexical numbering. Do not
use the compact-fixture fallback or treat method bodies as functions. -/
private partial def collect (unit : Nat) (node : ESTree.Node)
    (acc : Array (Nat × ESTree.Span)) : Option (Array (Nat × ESTree.Span)) := do
  let acc ← match node with
    | .stmt (.declaration (.function_ f)) | .expr (.function_ f) | .expr (.arrow f) => do
      let site ← f.site
      let span ← f.span
      guard (f.opaqueCaptures.isSome && site.unit == unit && !site.scripted && !f.async && !f.generator)
      pure (acc.push (site.part, span))
    | .property p => do
      guard (!p.method && p.kind == .init)
      pure acc
    | .stmt (.declaration (.class_ _)) | .expr (.class_ _) | .classMember _ => none
    | _ => pure acc
  node.children.foldlM (init := acc) fun a child => collect unit child a

/-- Independently require a unique start and the actual one-based part
at every lexical rank. A bad sibling cannot shift another site's number. -/
def ranges? (unit : Nat) (item : ESTree.ModuleItem) : Option (Array ESTree.Span) := do
  let entries ← collect unit (LinkedInput.numberedSyntax unit item) #[]
  let ordered := entries.qsort fun a b => a.2.start < b.2.start
  let mut spans := #[]
  for ((part, span), i) in ordered.zipIdx do
    guard (part == i + 1 && span.start < span.stop)
    if let some prev := spans.back? then guard (prev.start < span.start)
    spans := spans.push span
  return spans

def slice? (text : String) (span : ESTree.Span) : Option String := do
  (ESTreeSource.ranges text |>.validate (some span)).toOption
  guard (span.start < span.stop)
  (JSString.ofUnits (((JSString.text text).units.drop span.start).take (span.stop - span.start))).toString?

structure Location where
  text : String
  node : ESTree.TopLevel

/-- Raw UTF-16 slices, never a rendering under the display table. -/
def raw? (loc : Location) (unit part : Nat) : Option String := do
  guard (part > 0)
  let spans ← ranges? unit loc.node.item
  slice? loc.text (← spans[part - 1]?)

private def reparsed? (text : String) (nodes : Array ESTree.TopLevel) : Option Unit := do
  let parsed ← (NativeJs.resolveSource text).toOption
  let actual ← (ESTreeUnits.checkedNodes parsed.program text).toOption
  guard (actual == nodes)

def position? (final : GraphState) (unit : Nat) : Option (String × Nat) := do
  let occurrences := final.checked.program.modules.flatMap fun m =>
    m.body.zipIdx.filterMap fun ((id, _), rank) => if id == unit then some (m.name, rank) else none
  let [(owner, rank)] := occurrences | none
  return (owner, rank)

structure Output where
  text : String
  physical : Array ESTree.TopLevel
  restored : Array ESTree.TopLevel
  slots : Array Nat

def output? (final : GraphState) (tree : Readback) (owner : String) : Option Output := do
  let file ← tree.files.get? owner
  let text ← file.sourceText
  let physical ← (ESTreeUnits.nodes file).toOption
  reparsed? text physical
  let restored ← (ESTreeUnits.nodes (GraphRealization.restore final owner file)).toOption
  return ⟨text, physical, restored, LinkedInput.executableSlots physical⟩

def input? (input : GraphInput) (initial : GraphState) (name : String) : Option GraphModule := do
  let [(source, _, _)] := input.files.toList.filter (fun f => f.1.name == name) | none
  let [origin] := initial.parts.toList.filter (fun p => p.file.name == name) | none
  guard (source.source == origin.file.source)
  reparsed? source.source source.nodes
  return source

def site? (initial final : GraphState) (owner : String) (out : Output) (unit rank : Nat) :
    Option GraphRealization.Site :=
  ((GraphRealization.locate initial final owner out.physical out.restored out.slots unit rank).toOption).map Subtype.val

def pair? (initial : GraphState) (unit : Nat) (out : Output) (site : GraphRealization.Site)
    (source : GraphModule) : Option (Location × Location) := do
  let original ← source.nodes[site.ordinal.toNat]?
  let located ← (initial.locateUnitSource (.ofNat unit)).toOption
  guard (original == located.node)
  let shown ← out.physical[site.slot]?
  return (⟨source.source, original⟩, ⟨out.text, shown⟩)

/-- A unique actual executable unit, not an output file-local ordinal.
Read the physical item before restoration; use restoration only to check
correspondence. Require the parser to reproduce both sets of ranges. -/
def locations? (input : GraphInput) (initial final : GraphState) (tree : Readback)
    (unit : Nat) : Option (Location × Location) := do
  let (owner, rank) ← position? final unit
  let out ← output? final tree owner
  let site ← site? initial final owner out unit rank
  let source ← input? input initial site.source
  pair? initial unit out site source

variable {input : GraphInput} {initial final : GraphState} {tree : Readback} {unit part : Nat}

theorem locations_of_files {owner rank out site source}
    (pos : position? final unit = some (owner, rank))
    (output : output? final tree owner = some out)
    (located : site? initial final owner out unit rank = some site)
    (origin : input? input initial site.source = some source) :
    locations? input initial final tree unit = pair? initial unit out site source := by
  simp [locations?, pos, output, located, origin]

structure Evidence (input : GraphInput) (initial final : GraphState) (tree : Readback)
    (unit part : Nat) where
  realization : GraphRealization.Checked input initial final tree
  original : Location
  emitted : Location
  found : locations? input initial final tree unit = some (original, emitted)
  text : String
  before : raw? original unit part = some text
  after : raw? emitted unit part = some text

theorem Evidence.exact (e : Evidence input initial final tree unit part) :
    ∃ src dst, locations? input initial final tree unit = some (src, dst) ∧
      raw? src unit part = some e.text ∧ raw? dst unit part = some e.text :=
  ⟨_, _, e.found, e.before, e.after⟩

theorem Evidence.unique (a b : Evidence input initial final tree unit part) :
    a.text = b.text := by
  have same : a.original = b.original :=
    congrArg Prod.fst (Option.some.inj (a.found.symm.trans b.found))
  have left := a.before
  rw [same, b.before] at left
  exact (Option.some.inj left).symm

/-- Use only inside physical readback. A successful syntax or planned
presentation check alone never supplies text evidence. -/
def check? (checked : GraphRealization.Checked input initial final tree) (unit part : Nat) :
    Option (Evidence input initial final tree unit part) :=
  match found : locations? input initial final tree unit with
  | none => none
  | some (src, dst) =>
    match before : raw? src unit part with
    | none => none
    | some text =>
      if after : raw? dst unit part = some text then
        some ⟨checked, src, dst, found, text, before, after⟩
      else none

theorem Evidence.checked (e : Evidence input initial final tree unit part) :
    ∃ result, check? e.realization unit part = some result ∧ result.text = e.text := by
  unfold check?
  split
  · rename_i h
    rw [e.found] at h
    contradiction
  · rename_i src dst h
    obtain ⟨rfl, rfl⟩ := Prod.mk.inj (Option.some.inj (h.symm.trans e.found))
    split
    · rename_i h
      rw [e.before] at h
      contradiction
    · rename_i text found
      have eq := Option.some.inj (found.symm.trans e.before)
      subst text
      rw [dite_eq_left e.after]
      exact ⟨_, rfl, rfl⟩

end EsmSplit.Approaches.Operations.CallableSource

end
