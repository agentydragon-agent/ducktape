module

public import EsmSplit.CoreJS.Machine
public import EsmSplit.CoreJS.GlobalResolution

public section

namespace CoreJS.GlobalResolution

variable {W : World}

open Machine

private theorem stop {m : M W Val} {s t : State W} {why : UnknownReason}
    (hit : m s = .unknown why t) (k : List Frame) (n : Nat) :
    ((Next.over k <$> guarded (do give (.val (← m)))) >>= Machine.run n) s = .unknown why t := by
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, hit]

/-- A host that declines both requests supplies no evidence of absence.
The direct read retains its reference. The [typeof operator](https://tc39.es/ecma262/#sec-typeof-operator)
retains the world's reason and any state change it reported. After the
three dispatch steps neither decline resumes the caller. -/
theorem declined (env : Env) (name : Name) (s : State W) (why : String) (next : W.σ)
    (unanswered : W.hostRef (.binding name) s.world.state = none)
    (decline : W.globalTypeof name s.world.state = some (.unknown why, next))
    (k : List Frame) (n : Nat) :
    Machine.run (n + 3) (.expr env (.prim (.globalRef name) []), k) s =
      .unknown (.unansweredHostRef (.binding name)) s ∧
    Machine.run (n + 3) (.expr env (.prim (.globalTypeof name) []), k) s =
      .unknown (.world why) { s with world := { s.world with state := next } } := by
  constructor
  · exact stop (readBinding_unanswered (Machine.call n) env name s unanswered) k n
  · apply stop (m := observeGlobalTypeof name) (k := k) (n := n)
    simp [observeGlobalTypeof, worldAnswer, World.respond, World.observeBindingType, unanswered, decline, fromWorld]

end CoreJS.GlobalResolution

end
