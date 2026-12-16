module

public import EsmSplit.CoreJS.Machine

public section

namespace EsmSplit.Approaches.Operations.MachineAwaitFrame

open CoreJS CoreJS.Machine

variable {w : World} {s t u : State w}

/-- The protected binding can be a redundant assignment target, or
the binding of a callee whose existing object is also protected.
Fresh allocations, new jobs and other writes are unrestricted. -/
structure Keeps {source : World} (cell : Addr) (objects : Addr → Prop) (s : State source) (t : State w) : Prop where
  binding : t.cellAt cell = s.cellAt cell
  old : ∀ a, objects a → ∀ o, s.objAt a = some o → t.objAt a = some o

variable {cell : Addr} {objects : Addr → Prop}

theorem Keeps.trans {source : World} {start : State source}
    (h : Keeps cell objects start t) (k : Keeps cell objects t u) :
    Keeps cell objects start u :=
  ⟨k.binding.trans h.binding, fun a ha o ho => k.old a ha o (h.old a ha o ho)⟩

/-- A completed declaration stores its value and resets the active region. -/
theorem Keeps.assigned {dst : Addr} (away : cell ≠ dst) (value : Val) :
    Keeps cell objects s {s.assign dst value with region := 0} :=
  ⟨s.cellAt_assign_other dst value cell away, fun _ _ _ live => live⟩

private theorem allocated {a : Addr} {o : Obj} (ok : alloc o s = .ok a t) :
    Keeps cell objects s t := by
  unfold alloc at ok
  split at ok
  · rename_i objs found
    cases ok
    refine ⟨rfl, fun b _ obj live => ?_⟩
    rw [objAt_push found]
    split
    · rename_i eq
      subst b
      simp [State.objAt, found] at live
    · exact live
  · cases ok

private theorem reaction {a : Addr} {r : PromiseReaction} (away : ¬objects a)
    (ok : performPromiseThen a r s = .ok () t) : Keeps cell objects s t := by
  unfold performPromiseThen at ok
  obtain ⟨obj, mid, read, rest⟩ := bind_ok ok
  have same := (getNonProxyObj_ok read).2.2
  subst mid
  cases slot : obj.promise with
  | none => simp [slot, unknown] at rest
  | some slotValue =>
    cases slotValue with
    | pending =>
      simp only [slot, modifyObj, Res.ok.injEq] at rest
      obtain ⟨_, rfl⟩ := rest
      exact ⟨rfl, fun b hb _ live =>
        (objAt_modify s a _ b (fun eq => away (eq ▸ hb))).trans live⟩
    | fulfilled | rejected =>
      simp only [slot, enqueueJobs, Res.ok.injEq] at rest
      obtain ⟨_, rfl⟩ := rest
      exact ⟨rfl, fun _ _ _ live => live⟩

/-- [Await](https://tc39.es/ecma262/#sec-await) after the operand has
paused and PromiseResolve has returned successfully. The latter premise
excludes a throwing constructor getter, which can resume immediately.
[PerformPromiseThen](https://tc39.es/ecma262/#sec-performpromisethen)
may mutate the awaited promise but never runs the saved continuation. -/
theorem suspended {call : Call w} {run : Config → M w Ret} {promise awaited : Addr}
    {c : Config} {value result : Val} {frames : List Frame} {v : State w}
    (paused : run c s = .ok (.paused value frames) t)
    (resolved : awaitedPromise call value t = .ok awaited u)
    (away : ¬objects awaited)
    (ok : asyncActivation call run promise c s = .ok result v) :
    Keeps cell objects u v := by
  unfold asyncActivation at ok
  rw [M.bind_apply, show attempt (run c) s = .ok (.ok (.paused value frames)) t by
    simp only [attempt, paused]] at ok
  obtain ⟨_, _, observed, rest⟩ := bind_ok ok
  simp only [attempt, resolved, Res.ok.injEq] at observed
  obtain ⟨rfl, rfl⟩ := observed
  obtain ⟨_, _, first, rest⟩ := bind_ok rest
  obtain ⟨_, _, second, rest⟩ := bind_ok rest
  obtain ⟨_, _, then_, done⟩ := bind_ok rest
  cases done
  exact (allocated first).trans ((allocated second).trans (reaction away then_))

end EsmSplit.Approaches.Operations.MachineAwaitFrame

end
