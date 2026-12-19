module

import Operations.ArithmeticFrame
import Operations.AlignedScalarFixture

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations ArithmeticPlacement ArithmeticFrame AlignedScalarRows

/-- From a real checked trace, consume the transported budget and both kinds
of postcondition. Both runner equations use the new start at the original n. -/
private theorem consume {s t u} (h : Comparison s [u] [u]) (agree : Agree t s (reads u ++ writes u)) :
    ∃ (ref : Budget s [u]) (peer : Budget t [u]),
      peer.depth = ref.depth ∧ peer.threshold = ref.threshold ∧
      (∀ c ∈ writes u, peer.next.cellAt c = ref.next.cellAt c) ∧
      (∀ c ∉ writes u, peer.next.cellAt c = t.cellAt c) := by
  obtain ⟨_,_,left,_⟩ := h.trace
  obtain ⟨ref,_⟩ := ofTrace left
  obtain ⟨f,hd,hm⟩ := recipe ref
  obtain ⟨peer,eq,dep,lim⟩ := f.atState t agree
  let r : Replay s t u ref.next := ⟨peer,f.value,f.reference,eq,agree⟩
  exact ⟨ref,peer,dep.trans hd,lim.trans hm,r.written,r.unchanged⟩

private def replace (s : State World.probe) (addr : Addr) (b : Binding) :=
  {s with cells := s.cells.modify addr.region (·.modify addr.index fun _ => b)}

public def main : IO Unit := do
  let text := "export let fee=4; export let balance=10; export let spare=0; export const posted=(balance=fee+5);"
  let p ← IO.ofExcept (AlignedScalarFixture.decode [("main.mjs",[0,1,2,3],text)])
  let pair ← IO.ofExcept (checkProbePair p p)
  let u := row pair 3
  let addr := fun (name : String) => IO.ofExcept (match u.env.vars.lookup name with
    | some cell => .ok cell | none => .error name)
  let fee ← addr "fee"
  let balance ← addr "balance"
  let spare ← addr "spare"
  let dest ← addr "posted"
  unless reads u == [fee] && writes u == [balance,dest] do throw (IO.userError "wrong cell footprints")
  let .ok () s := runUnits 16 ([0,1,2].map (row pair)) pair.before.ready | throw (IO.userError "prefix")
  let some ⟨ref⟩ := ArithmeticPlacement.check? s [u] [u] | throw (IO.userError "source budget")
  let t := s.assign spare (.num 77)
  let keys := reads u ++ writes u
  let some ⟨agree⟩ := agree? t s keys | throw (IO.userError "unrelated cell blocked transport")
  have _ := consume ref agree
  let .ok () a := runUnits 4 [u] t | throw (IO.userError "evaluator")
  let .ok () b := Machine.runUnits 12 [u] t | throw (IO.userError "machine")
  for last in [a,b] do
    unless last.cellAt balance == some ⟨some (.num 9),true⟩ &&
        last.cellAt dest == some ⟨some (.num 9),false⟩ &&
        last.cellAt spare == some ⟨some (.num 77),true⟩ do throw (IO.userError "incorrect poststate")
  let locked := replace t balance ⟨some (.num 10),false⟩
  let tdz := replace t fee ⟨none,true⟩
  for other in [locked,tdz,t.assign fee (.num 7),t.assign dest (.num 8)] do
    if (agree? other s keys).isSome then throw (IO.userError "accepted changed guard")
  for bad in [locked,tdz] do
    if (ArithmeticPlacement.check? bad [u] [u]).isSome then throw (IO.userError "unexpected reference trace")
    let .throw _ _ := runUnits 16 [u] bad | throw (IO.userError "expected evaluator throw")
    let .throw _ _ := Machine.runUnits 16 [u] bad | throw (IO.userError "expected machine throw")
  let unknown : LinkedUnit := (4,.expr .undef,u.env)
  if (ArithmeticPlacement.check? s [u,unknown] [u,unknown]).isSome then throw (IO.userError "unchecked tail")
