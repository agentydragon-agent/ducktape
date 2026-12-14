module

public import Operations.CallablePromotion
public import Operations.InputSlices
public import Operations.LiveClosureSource

public section

namespace EsmSplit.Approaches.Operations.SourceEvidence

open CoreJS ModuleFiles

/-- The only projection accepted by this join. In particular the physical
checker cannot choose which keys to keep by seeing which ones pass. -/
def projection : CallablePromotion.Derive := fun p display =>
  if display = p.final.startupDisplay then (InputSlices.derive? p).map (·.entries) else none

structure Joined (p : CallableReceiver.Plan) (tree : Readback) where
  input : InputSlices p p.final.startupDisplay
  derived : InputSlices.derive? p = some input
  gate : CallablePromotion.ForView projection p tree input.entries

def check (p : CallableReceiver.Plan) (tree : Readback) : Except String (Joined p tree) := do
  match derived : InputSlices.derive? p with
  | none => throw "no authenticated input slices"
  | some input =>
    let ⟨gate⟩ ← CallablePromotion.checkView projection p tree input.entries
    return ⟨input, derived, gate⟩

variable {p : CallableReceiver.Plan} {tree : Readback}

def Joined.view (j : Joined p tree) : LiveClosureSource.View p tree :=
  ⟨j.gate.physical, j.input.entries, j.input.distinct, by
    intro k text mem
    obtain ⟨src, dst, found, before, after⟩ := j.gate.toChecked.exact (unit := k.1) (part := k.2) mem
    exact ⟨⟨j.gate.physical.toChecked, src, dst, found, text, before, after⟩, rfl⟩⟩

theorem Joined.rows (j : Joined p tree) :
    projection p p.final.startupDisplay = some j.view.rows ∧
    j.view.rows = InputSliceCheck.projection p ∧
    ∀ d (s : InputSlices p d), d = p.final.startupDisplay ∧ s.entries = j.view.rows :=
  ⟨j.gate.whole, j.input.derived, fun _ s => ⟨s.shown, s.derived.trans j.input.derived.symm⟩⟩

/-- Pin the live call to the final display. The key comes from the ordinary
closure at the current receiver, never from an external source request. -/
theorem Joined.dispatch_exact (j : Joined p tree) {n addr args fuel v t} {program : Program}
    (r : CallableReceiver.Run program p.final.startupDisplay fuel)
    (side : program = p.initial.installed ∨ program = p.final.layout.installed)
    (shown : r.state.display = p.final.startupDisplay)
    (ok : LiveClosureSource.dispatch j.view (n + 1) (.obj functionToString) (.obj addr) args r.state = .ok v t) :
    runProgram World.probe p.final.startupDisplay fuel program = .ok () t ∧
    (program = p.initial.installed ∨
      (GraphRealization.decode p.input p.final tree >>= (LinkedInput.installTemplates · p.final.templates)) =
        .ok program) ∧
    t = r.state ∧ t.display = p.final.startupDisplay ∧
    ∃ method receiver f closed fields k text,
      r.state.objAt functionToString = some method ∧ method.proxy = none ∧
      method.code = some (.host IntrinsicName.functionPrototypeToString) ∧
      r.state.objAt addr = some receiver ∧ receiver.proxy = none ∧
      receiver.code = some (.closure f closed fields) ∧ f.kind = .normal ∧
      f.sourceSite = some k ∧ (k, text) ∈ j.input.entries ∧ v = .str text ∧
      (∃ unit raw, p.initial.locateUnitSource (.ofNat k.1) = .ok unit ∧
        p.final.locateUnit (.ofNat k.1) = some (unit.module, unit.ordinal) ∧
        (unit.module, raw) ∈ p.sources ∧ CallableSource.raw? ⟨raw, unit.node⟩ k.1 k.2 = some text) ∧
      (∃ src dst, CallableSource.locations? p.input p.initial p.final tree k.1 = some (src, dst) ∧
        CallableSource.raw? src k.1 k.2 = some text ∧ CallableSource.raw? dst k.1 k.2 = some text) := by
  obtain ⟨same, method, receiver, f, closed, fields, k, e, hm, mp, mc, hr, rp, rc, kind, site, row, result⟩ :=
    LiveClosureSource.dispatch_exact j.view ok
  have member : (k, e.text) ∈ j.input.entries := lookup_mem row
  refine ⟨by rw [same]; exact r.normal, ?_, same, by rw [same, shown], method, receiver, f, closed, fields, k, e.text, hm, mp, mc, hr, rp, rc,
    kind, site, member, result, j.input.exact member, j.gate.toChecked.exact member⟩
  rcases side with initial | final
  · exact Or.inl initial
  · exact Or.inr (final.symm ▸ j.gate.toChecked.installed)

end EsmSplit.Approaches.Operations.SourceEvidence

end
