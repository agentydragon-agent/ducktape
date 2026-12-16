module

public import Operations.MachineCheckpoint
public import Operations.MachinePrefix
public import Operations.OrderedExecution
public import EsmSplit.CoreJS.SuspendingFuel
public import EsmSplit.CoreJS.StateMatch
public import EsmSplit.CoreJS.UnitMatch

@[expose] public section

namespace EsmSplit.Approaches.Operations.MachineExchange

open CoreJS CoreJS.LinkedBehavior CoreJS.Machine

variable {w : World}

theorem append (fuel : Nat) (pre tail : List LinkedUnit) :
    (Machine.runUnits fuel (pre ++ tail) : M w Unit) =
      (Machine.runUnits fuel pre >>= fun _ => Machine.runUnits fuel tail) := by
  induction pre with
  | nil => rfl
  | cons u us ih =>
    obtain ⟨id, stmt, env⟩ := u
    simp only [List.cons_append, Machine.runUnits, ih, bind_assoc]

/-- A local schedule change is observable only after a normal prefix.
Keep the actual reached state and reuse the remaining units unchanged. -/
theorem underPrefix {pre us vs tail : List LinkedUnit} {n : Nat} {s : State w}
    (same : ∀ t, Machine.runUnits n pre s = .ok () t →
      Machine.runUnits n us t = Machine.runUnits n vs t) :
    Machine.runUnits n (pre ++ (us ++ tail)) s = Machine.runUnits n (pre ++ (vs ++ tail)) s := by
  rw [append, append n pre (vs ++ tail), M.bind_apply, M.bind_apply]
  cases ran : Machine.runUnits n pre s with
  | ok v t =>
    cases v
    simp only [append, M.bind_apply, same t ran]
  | _ => rfl

abbrev EqualRuns (us vs : List LinkedUnit) :=
  ∀ (w : World) n, (Machine.runUnits (n+2) us : M w Unit) = Machine.runUnits (n+2) vs

/-- Rejoin the unchanged suffix even when the exchanged prefix stops,
throws or leaves queued work. There is no normality premise. -/
theorem join {us vs : List LinkedUnit} {count n : Nat} {s : State w}
    (prefixes : Machine.runUnits (n+2) (us.take count) s =
      Machine.runUnits (n+2) (vs.take count) s)
    (tail : EqualRuns (us.drop count) (vs.drop count)) :
    Machine.runUnits (n+2) us s = Machine.runUnits (n+2) vs s := by
  rw [← List.take_append_drop count us, ← List.take_append_drop count vs,
    append, append, tail w n, M.bind_apply, M.bind_apply, prefixes]

/-- The unchanged suffix and the result of replaying a script must both
agree with the target's captures and support its scope changes. -/
def checkOrdered (us vs : List LinkedUnit) : Except String (PLift (EqualRuns us vs)) := do
  let some ⟨same⟩ := sameUnits? us vs | throw "changed suffix"
  if ok : OrderedMachine.compatible us vs then
    return ⟨fun _ n => OrderedMachine.runTwo same ok n⟩
  else throw "unsupported suffix scope"

end EsmSplit.Approaches.Operations.MachineExchange

namespace EsmSplit.Approaches.Operations.MachineFamily

open CoreJS CoreJS.LinkedBehavior OrderedMachine

variable {p q : Program}

abbrev EqualPrefix (ready : State World.probe) (n : Nat) (us vs : List LinkedUnit) :=
  ∀ w d, Machine.runUnits (n+8) us (linkState w d ready) =
    Machine.runUnits (n+8) vs (linkState w d ready)

/-- A single exchange proof for every instantiation of the link snapshot
and every bound at least the checked one. The offset accounts for the
initializer frames; zero covers bounds of eight ticks and above. -/
abbrev UniformPrefix (ready : State World.probe) (n : Nat) (us vs : List LinkedUnit) :=
  ∀ m, n ≤ m → EqualPrefix ready m us vs

/-- Check each prefix once. Both end in fixed snapshots at every larger
bound. The exchange rule only needs to relate them at the minimum bound
in the probe world. Its script and capture obligations remain with the caller. -/
def uniformFromProbe (ready : State World.probe) (n : Nat) (us vs : List LinkedUnit)
    (probe : Unit → Option (PLift (Machine.runUnits (n+8) us (linkState World.probe [] ready) =
      Machine.runUnits (n+8) vs (linkState World.probe [] ready)))) :
    Except String (PLift (UniformPrefix ready n us vs)) := do
  let some ⟨_, left⟩ := MachinePrefix.checkPrefix? ready n us | throw "unsupported source prefix"
  let some ⟨_, right⟩ := MachinePrefix.checkPrefix? ready n vs | throw "unsupported target prefix"
  let some ⟨same⟩ := probe () | throw "unsupported machine exchange"
  return ⟨by
    intro m ge w d
    have le := Nat.add_le_add_right ge 8
    rcases Machine.Suspending.runUnits_le le us (linkState w d ready) with fuel | a
    · rw [left] at fuel; contradiction
    rcases Machine.Suspending.runUnits_le le vs (linkState w d ready) with fuel | b
    · rw [right] at fuel; contradiction
    rw [← a, ← b, left, right]
    rw [left, right] at same
    have transported := congrArg (linkState w d) (Res.ok.inj same).2
    exact congrArg (Res.ok ()) transported⟩

/-- Cut after the last displaced executable unit. Unmatched units are
still checked by the suffix proof. -/
def exchangeCount (us vs : List LinkedUnit) : Nat :=
  go us vs 0 0
where
  go : List LinkedUnit → List LinkedUnit → Nat → Nat → Nat
    | a :: as, b :: bs, i, cut => go as bs (i+1) (if a.id == b.id then cut else i+1)
    | _, _, _, cut => cut

/-- The reusable part of an exchange. The caller proves the prefix
either statically for every bound or just at the requested bound. -/
structure Schedule (pair : CheckedProbePair p q) (count : Nat) : Prop where
  ready : pair.before.ready = pair.after.ready
  root : pair.before.ready.region = 0
  changed : ((active pair.before).take count).map LinkedUnit.id ≠
    ((active pair.after).take count).map LinkedUnit.id
  tail : MachineExchange.EqualRuns ((active pair.before).drop count) ((active pair.after).drop count)

def schedule (pair : CheckedProbePair p q) (count : Nat) :
    Except String (PLift (Schedule pair count)) := do
  let some ⟨ready⟩ := StateMatch.probe pair.before.ready pair.after.ready
    | throw "changed link state"
  let .isTrue root := (inferInstance : Decidable (pair.before.ready.region = 0))
    | throw "non-root region"
  let us := active pair.before
  let vs := active pair.after
  let .isFalse changed := (inferInstance : Decidable
      ((us.take count).map LinkedUnit.id = (vs.take count).map LinkedUnit.id))
    | throw "expected an exchange"
  let ⟨tail⟩ ← MachineExchange.checkOrdered (us.drop count) (vs.drop count)
  return ⟨ready, root, changed, tail⟩

theorem Schedule.before {pair : CheckedProbePair p q} {count n : Nat}
    (c : Schedule pair count)
    (exchanged : EqualPrefix pair.before.ready n
      ((active pair.before).take count) ((active pair.after).take count)) (w : World) (d : Display) :
    beforeJobs w d (n+8) p = beforeJobs w d (n+8) q := by
  have initial : (linkState w d pair.before.ready).region = 0 := c.root
  simp only [beforeJobs, M.bind_apply, link_from_probe pair.before w d, link_from_probe pair.after w d,
    ← c.ready]
  rw [filter_inert (n+6) (unitsOf pair.before.linked) _ initial,
    filter_inert (n+6) (unitsOf pair.after.linked) _ initial]
  exact MachineExchange.join (n := n+6) (exchanged w d) c.tail

/-- Only the exchanged prefixes must have stable results. The suffix can
suspend or terminate abruptly, since its complete machine action agrees. -/
theorem Schedule.uniform {pair : CheckedProbePair p q} {count n : Nat}
    (c : Schedule pair count)
    (exchanged : UniformPrefix pair.before.ready n
      ((active pair.before).take count) ((active pair.after).take count)) :
    ∀ m, n ≤ m → ∀ w d, beforeJobs w d (m+8) p = beforeJobs w d (m+8) q :=
  fun m ge => c.before (exchanged m ge)

end EsmSplit.Approaches.Operations.MachineFamily

end
