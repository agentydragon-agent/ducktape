module

public import Operations.MachineSchedule
public import Operations.MachineSegments
public import EsmSplit.CoreJS.CheckpointRoots

public section

namespace EsmSplit.Approaches.Operations.PrivateThrow
open CoreJS CoreJS.LinkedBehavior

/-- The frame is indexed by the two exit states and the value they throw.
In particular its queued roots are those of these states. -/
inductive ExitFrame (v : Val) (s t : State w) (cells : List Addr := []) : Prop where
  | intro (A : HeapNode → Prop) (frame : VisibleFrame A s t) (value : SafeVal A v)
      (publicCells : ∀ a ∈ cells, A (.cell a) ∧ (s.cellAt a).isSome)

inductive FramedRows (s : State w) (cells : List Addr) : List LinkedUnit → List LinkedUnit → Prop where
  | swap {i j : Nat} {arg rhs : Expr} {name : Name} {v x : Val} {reader writer : Env}
      {c : Addr} {pre suffix tail : List LinkedUnit}
      (thrown : arg.literalValue? = some v) (written : rhs.literalValue? = some x)
      (bound : writer.vars.lookup name = some c) (fresh : s.cellAt c = some ⟨none,false⟩)
      (frame : ExitFrame v {s with region := i+1} {s.assign c x with region := i+1} cells)
      (target : MachineExchange.Ordered [(j,.decl .const name rhs,writer),(i,.throw arg,reader)] pre) :
      FramedRows s cells ((i,.throw arg,reader) :: (j,.decl .const name rhs,writer) :: suffix) (pre ++ tail)

abbrev Rows (s : State w) (us vs : List LinkedUnit) (cells : List Addr := []) :=
  FramedRows s cells us vs

def publicCells {p : Program} (l : CheckedLink p w d) : List Addr :=
  ((EntryExports.resolve p.entry l.linked).toOption.getD []).map Prod.snd

structure Checked (pair : CheckedProbePair p q) : Prop where
  initial : pair.before.ready = pair.after.ready
  exports : SameExports p q
  rows : Rows pair.before.ready (unitsOf pair.before.linked) (unitsOf pair.after.linked) (publicCells pair.before)

/-- The two exits differ only by a write to the linked destination. General
reached states must supply their actual queued roots and callback errors. -/
def rows? (s : State w) (us vs : List LinkedUnit)
    (roots? : (allowed : HeapNode → Bool) → Option (PLift (CheckpointRoots (fun n => allowed n) s)) :=
      fun allowed => (CheckpointRoots.check allowed s).toOption)
    (cells : List Addr := []) : Option (PLift (Rows s us vs cells)) :=
  match us, vs with
  | (i,.throw arg,reader) :: (j,.decl .const name rhs,writer) :: suffix, a :: b :: tail => do
    -- Keep the script's row identities without inspecting dead code or its captures.
    guard (suffix.map LinkedUnit.id == tail.map LinkedUnit.id)
    let ⟨v,thrown⟩ ← arg.literalValue?.attach
    let ⟨x,written⟩ ← rhs.literalValue?.attach
    let ⟨c,bound⟩ ← (writer.vars.lookup name).attach
    let .isTrue present := (inferInstance : Decidable ((cells.all fun a => (s.cellAt a).isSome) = true)) | none
    if fresh : s.cellAt c = some ⟨none,false⟩ then
      let left := {s with region := i+1}
      let frame? (allowed : HeapNode → Bool) : Option (PLift (ExitFrame v left (left.assign c x) cells)) := do
        guard (allowed (.obj globalObject) && (s.objAt globalObject).isSome)
        let .isFalse away := (inferInstance : Decidable (allowed (.cell c) = true)) | none
        let .isTrue safe := (inferInstance : Decidable (v.nodes.all allowed = true)) | none
        let ⟨roots⟩ ← roots? allowed
        let .isTrue closed := (inferInstance : Decidable (accessOk s (cells.map some) allowed = true)) | none
        have pending : CheckpointRoots (fun n => allowed n) left := ⟨roots.queued, roots.errors⟩
        return ⟨_, pending.visible ((accessOk_sound closed).withRegion (i+1)) away x,
          List.all_eq_true.mp safe, fun a ha => ⟨(accessOk_sound closed).supplied a (List.mem_map_of_mem ha),
            List.all_eq_true.mp present a ha⟩⟩
      let ⟨frame⟩ ← frame? (fun n => n.addr.region == globalObject.region) <|> frame? (fun n => n != .cell c)
      let ⟨target⟩ ← (MachineExchange.checkOrdered
        [(j,.decl .const name rhs,writer),(i,.throw arg,reader)] [a,b]).toOption
      return ⟨.swap (pre := [a,b]) thrown written bound fresh frame target⟩
    else none
  | _, _ => none

/-- Recognize only the checked single transposition on the full installed rows. -/
def check? (work : MachineFamily.Prepared p q) (steps : Option (List Nat)) :
    Option (PLift (Checked work.pair)) := do
  guard (steps == some [0])
  let ⟨initial⟩ ← work.initial
  -- Link transport starts with an empty checkpoint. Use the actual link
  -- equation to establish this for the probe state too.
  have entry := (Res.ok.inj (work.pair.before.equation.symm.trans
    (link_from_probe work.pair.before World.probe []))).2
  let ⟨rows⟩ ← rows? work.pair.before.ready work.rows.before.full work.rows.after.full
    (fun _ => some ⟨by rw [entry]; constructor <;> simp [linkState]⟩) (publicCells work.pair.before)
  if exports : exportsMatchFrom work.pair.before work.pair.after then
    return ⟨initial, work.pair.sameExports exports,
      work.rows.before.all_eq.symm ▸ work.rows.after.all_eq.symm ▸ rows⟩
  else none

end EsmSplit.Approaches.Operations.PrivateThrow
end
