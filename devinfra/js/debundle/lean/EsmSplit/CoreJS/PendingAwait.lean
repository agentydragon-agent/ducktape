module

public import EsmSplit.CoreJS.AwaitQueue

@[expose] public section

namespace CoreJS.AwaitQueue

variable {w : World} {s t u : State w} {frames : List Machine.Frame} {outer awaited : Addr}

def Handlers.reaction (h : Handlers u frames outer) : PromiseReaction :=
  ⟨none, some (.obj h.yes), some (.obj h.no)⟩

def Handlers.store (h : Handlers u frames outer) (a : Addr) : State w :=
  {h.last with heap := h.last.heap.modify a.region (·.modify a.index
    (Obj.mapPromise (PromiseSlot.react h.reaction)))}

/-- Pending Await installs both handlers in the pending slot, after existing
reactions. No job has been enqueued yet. -/
theorem pending {run : Machine.Config → M w Machine.Ret} {call : Call w} {cfg : Machine.Config}
    {v : Val} {o : Obj} {prior : List PromiseReaction}
    (pause : run cfg s = .ok (.paused v frames) t)
    (resolved : awaitedPromise call v t = .ok awaited u)
    (found : u.objAt awaited = some o) (plain : o.proxy = none)
    (waits : o.promise = some (.pending prior)) (h : Handlers u frames outer) :
    Machine.asyncActivation call run outer cfg s = .ok (.obj outer) (h.store awaited) ∧
      (h.store awaited).jobs = u.jobs ∧
      getNonProxyObj awaited (h.store awaited) =
        .ok (o.mapPromise (PromiseSlot.react h.reaction)) (h.store awaited) ∧
      (o.mapPromise (PromiseSlot.react h.reaction)).promise = some (.pending (prior ++ [h.reaction])) := by
  have obj := (alloc_ok h.second).2.objs _ _ ((alloc_ok h.first).2.objs _ _ found)
  have first := h.first
  have second := h.second
  unfold handler at first second
  have stored : modifyObj awaited (Obj.mapPromise (PromiseSlot.react h.reaction)) h.last =
      .ok () (h.store awaited) := rfl
  refine ⟨?_, ?_, ?_, ?_⟩
  · simp only [Machine.asyncActivation, M.bind_apply, attempt, pause, resolved, first, second,
      performPromiseThen, getNonProxyObj, obj, plain, waits, Option.isSome_none, Bool.false_eq_true, ↓reduceIte]
    rfl
  · have preserve {obj : Obj} {s t : State w} {a : Addr} (made : alloc obj s = .ok a t) :
        t.jobs = s.jobs := by
      unfold alloc at made
      split at made <;> cases made
      rfl
    exact (preserve h.second).trans (preserve h.first)
  · simp only [getNonProxyObj, modifyObj_self obj stored, Obj.mapPromise_proxy, plain]
    rfl
  · cases o with
    | mk => unfold Obj.mapPromise; split <;> simp_all [Obj.promise, PromiseSlot.react]

/-- Settlement chooses exactly one handler from each registered pair.
This includes the await continuation even if other jobs arrived while the
promise was pending. The old FIFO and prior reaction order are preserved. -/
theorem settleRegistered {atSettle : State w} {a : Addr} {o : Obj} {prior : List PromiseReaction}
    (h : Handlers u frames outer) (read : getNonProxyObj a atSettle = .ok o atSettle)
    (waits : o.promise = some (.pending (prior ++ [h.reaction]))) (reject : Bool) (arg : Val) :
    ∃ final, AsyncPrefix.settle a reject arg atSettle = .ok (.obj a) final ∧
      final.jobs.toList = atSettle.jobs.toList ++
        prior.map (·.job (if reject then .reject else .fulfill) arg) ++
        [.reaction (if reject then .reject else .fulfill) none
          (some (.obj (if reject then h.no else h.yes))) arg] := by
  cases reject <;>
    simp only [AsyncPrefix.settle, M.bind_apply, read, waits, settlePending, modifyObj, enqueueJobs] <;>
    exact ⟨_, rfl, by simp [Handlers.reaction, PromiseReaction.job, List.append_assoc]⟩

/-- A pending await followed by rejection, with an arbitrary queue at
rejection time. Replacing just the FIFO leaves the registered pair intact. -/
theorem rejectAfterAwait {run : Machine.Config → M w Machine.Ret} {call : Call w} {cfg : Machine.Config}
    {v : Val} {o : Obj} {prior : List PromiseReaction}
    (pause : run cfg s = .ok (.paused v frames) t)
    (resolved : awaitedPromise call v t = .ok awaited u)
    (found : u.objAt awaited = some o) (plain : o.proxy = none)
    (waits : o.promise = some (.pending prior)) (h : Handlers u frames outer)
    (later : Array Job) (reason : Val) :
    ∃ parked final, Machine.asyncActivation call run outer cfg s = .ok (.obj outer) parked ∧
      parked.jobs = u.jobs ∧
      AsyncPrefix.complete call awaited (.error reason) {parked with jobs := later} =
        .ok (.obj awaited) final ∧
      final.jobs.toList = later.toList ++ prior.map (·.job .reject reason) ++
        [.reaction .reject none (some (.obj h.no)) reason] := by
  obtain ⟨run', fifo, obj, slot⟩ := pending pause resolved found plain waits h
  let state := h.store awaited
  have read : getNonProxyObj awaited {state with jobs := later} =
      .ok (o.mapPromise (PromiseSlot.react h.reaction)) {state with jobs := later} := by
    have old := getNonProxyObj_ok obj
    have entry : ({state with jobs := later} : State w).objAt awaited =
        some (o.mapPromise (PromiseSlot.react h.reaction)) := old.1
    simp only [getNonProxyObj, entry, old.2.1]
    rfl
  obtain ⟨final, rejected, jobs⟩ := settleRegistered h read slot true reason
  exact ⟨state, final, run', fifo, rejected, jobs⟩

end CoreJS.AwaitQueue

end
