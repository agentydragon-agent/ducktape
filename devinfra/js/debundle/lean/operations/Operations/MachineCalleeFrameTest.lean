module

import Operations.MachineCalleeFrame
import EsmSplit.CoreJS.Reachability

open CoreJS EsmSplit.Approaches.Operations

/-- Both prefixes suspend with a pending reaction. Only one can reach
the callee indirectly through the async function's captured bindings. -/
private def exercise (replace : Bool) : IO Unit := do
  let make := Func.mk (.fixed "make") .normal false [] [.ret (.num 8)]
  let target := if replace then "make" else "live"
  let start := Func.mk (.fixed "start") .asyncFn false [] [
    .expr (.assign (.var target) (.num 9)), .expr (.prim .awaitValue [.num 2]), .ret (.var "answer")]
  let p := Program.single [.decl .let_ "live" (.num 0), .funDecl start,
    .decl .const "result" (.call (.var "start") []), .funDecl make,
    .decl .const "answer" (.call (.var "make") [])]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw (IO.userError "link failed")
  let [seed, _, call, _, answer] := unitsOf linked | throw (IO.userError "unexpected schedule")
  let some src := answer.env.vars.lookup "make" | throw (IO.userError "missing callee")
  let some ⟨some (.obj fn), _⟩ := ready.cellAt src | throw (IO.userError "missing closure")
  let .isTrue same := (inferInstance : Decidable (src.region = fn.region))
    | throw (IO.userError "callee and closure are not colocated")
  let .isTrue root := (inferInstance : Decidable (ready.region = 0))
    | throw (IO.userError "not at root")
  let pre := [seed, call]
  let outside := fun node : HeapNode => node.addr.region != fn.region
  let .isTrue scope := (inferInstance : Decidable (pre.all fun u => MachineScope.supported u.stmt))
    | throw (IO.userError "unsupported prefix")
  let .isTrue roots := (inferInstance : Decidable (pre.all fun u =>
    u.id + 1 != fn.region && (u.env.capture u.stmt.free).nodes.all outside))
    | throw (IO.userError "prefix directly names the callee")
  match ran : Machine.runUnits 128 pre ready with
  | .ok () paused =>
    unless paused.jobs.size == 1 do throw (IO.userError "expected one pending reaction")
    if closed : accessOk ready [] outside then
      if replace then throw (IO.userError "missed indirect callee write")
      have _retain := fun (frames : ∀ n, Machine.RunFrame World.probe (fun _ => True)
          fn.region (fun _ => False) (fun node => outside node) n) =>
        MachineCalleeFrame.retain frames scope (by
          intro u hu
          have ok := List.all_eq_true.mp roots u hu
          simp only [Bool.and_eq_true, bne_iff_ne, List.all_eq_true] at ok
          exact ⟨⟨ok.1, trivial⟩, ok.2⟩)
          (accessOk_sound closed) root (.inl same) ran
      let .ok () done := Machine.runUnits 13 [answer] paused | throw (IO.userError "call failed")
      let .ok (.num v) _ := readVar answer.env "answer" done | throw (IO.userError "missing answer")
      unless v == 8 do throw (IO.userError "wrong callee")
    else
      unless replace && (paused.cellAt src).bind Binding.value == some (.num 9) do
        throw (IO.userError "unexpected isolation refusal")
  | _ => throw (IO.userError "prefix failed")

public def main : IO Unit := do
  exercise false
  exercise true
