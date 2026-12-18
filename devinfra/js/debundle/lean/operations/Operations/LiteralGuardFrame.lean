module

public import Operations.ScalarFrames
public import EsmSplit.CoreJS.CellsAgree

@[expose] public section

namespace EsmSplit.Approaches.Operations.LiteralGuardFrame

open CoreJS ScalarFrames

/-- A reached guard whose truth depends only on full bindings at these addresses. -/
def DependsOn {w : World} (cells : Addr → Prop) (P : State w → Prop) : Prop :=
  ∀ s t, CellsAgree cells t s → P s → P t

/-- Evidence required at every occurrence; an unknown row gives no frame. -/
def DisjointWrites (cells : Addr → Prop) (us : List LinkedUnit) : Prop :=
  ∀ u ∈ us, ∃ x : Write u, ¬cells x.cell

private theorem preserve {cells : Addr → Prop} {P : State w → Prop}
    (depends : DependsOn cells P) (run : List LinkedUnit → M w Unit)
    (empty : run [] = pure ())
    (append : ∀ xs ys, run (xs ++ ys) = (run xs >>= fun _ => run ys))
    (frame : ∀ {u} (x : Write u) {s t : State w}, run [u] s = .ok () t →
      ∀ a, a ≠ x.cell → t.cellAt a = s.cellAt a)
    {us : List LinkedUnit} (safe : DisjointWrites cells us) {s t : State w}
    (start : P s) (hit : run us s = .ok () t) : P t := by
  induction us generalizing s with
  | nil =>
    rw [empty] at hit
    cases hit
    exact start
  | cons u us ih =>
    change run ([u] ++ us) s = _ at hit
    rw [append] at hit
    obtain ⟨_, mid, first, rest⟩ := bind_ok hit
    obtain ⟨x, far⟩ := safe u List.mem_cons_self
    apply ih (fun v hv => safe v (List.mem_cons_of_mem _ hv)) _ rest
    exact depends s mid (fun a ha => frame x first a (fun eq => far (eq ▸ ha))) start

theorem evaluator {cells : Addr → Prop} {P : State w → Prop} (depends : DependsOn cells P)
    {us : List LinkedUnit} (safe : DisjointWrites cells us) {n : Nat} {s t : State w}
    (start : P s) (hit : runUnits n us s = .ok () t) : P t :=
  preserve depends (runUnits n) rfl
    (OrderedRows.append _ (execStmt n) (fun _ _ => rfl) rfl)
    (fun {_} x {_ _} h => x.evaluatorFrame h) safe start hit

theorem machine {cells : Addr → Prop} {P : State w → Prop} (depends : DependsOn cells P)
    {us : List LinkedUnit} (safe : DisjointWrites cells us) {n : Nat} {s t : State w}
    (start : P s) (hit : Machine.runUnits n us s = .ok () t) : P t :=
  preserve depends (Machine.runUnits n) rfl
    (OrderedRows.append _ (Machine.execStmt n) (fun _ _ => rfl) rfl)
    (fun {_} x {_ _} h => x.machineFrame h) safe start hit

/-- For a copy from an immutable seed, both the value read and the permission
to write its destination must survive. This law instantiates either runner above. -/
theorem copyGuard (src dst : Addr) (v : Val) :
    DependsOn (fun a => a = src ∨ a = dst) (fun s : State w =>
      s.cellAt src = some ⟨some v, false⟩ ∧ ∃ old, s.cellAt dst = some ⟨some old, true⟩) := by
  intro s t agree before
  rw [agree src (.inl rfl), agree dst (.inr rfl)]
  exact before

end EsmSplit.Approaches.Operations.LiteralGuardFrame

end
