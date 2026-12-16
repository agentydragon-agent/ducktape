module

public import EsmSplit.CoreJS.MachineExtent

public section

namespace CoreJS.Machine.Extent

variable {W : World} {call : Call W} {run : Config → M W Ret}

/-- [PerformPromiseThen](https://tc39.es/ecma262/#sec-performpromisethen)
with checked handlers. A pending promise stores the reaction; a settled
promise enqueues a job. Neither branch executes a handler. -/
theorem performThen (promise : Addr) (reaction : PromiseReaction) :
    Extent (performPromiseThen promise reaction : M W Unit) := by
  unfold performPromiseThen
  repeat' extent_step

private theorem pending (promise : Addr) (reactions : List PromiseReaction)
    (reject : Bool) (value : Val) :
    Extent (settlePending promise reactions reject value : M W Unit) := by
  unfold settlePending
  repeat' extent_step

private theorem settle (promise : Addr) (reject : Bool) (value : Val) :
    Extent (AsyncPrefix.settle promise reject value : M W Val) := by
  unfold AsyncPrefix.settle
  repeat' first | with_reducible exact pending _ _ _ _ | extent_step

private theorem handler (value : Val) : Extent (promiseHandler value : M W (Option Val)) := by
  unfold promiseHandler
  repeat' extent_step

/-- The object branch of [Promise Resolve Functions](https://tc39.es/ecma262/#sec-promise-resolve-functions)
uses the already observed then property. Calling a thenable is a later job. -/
private theorem observed (call : Call W) (promise source : Addr) (then_ : Val) :
    Extent (prim call (.settlePromise false) [.obj promise, .obj source, then_]) := by
  simp only [prim, List.getD, List.getElem?_cons_zero, List.getElem?_cons_succ,
    Option.getD_some, Bool.false_eq_true, List.length_cons, List.length_nil, ↓reduceIte]
  repeat' first | with_reducible exact pending _ _ _ _ | with_reducible exact handler _ | extent_step

/-- A Get may reenter through an accessor or Proxy. This is a premise on
the property operation, with the same callback, for every key and receiver. -/
abbrev Reads (call : Call W) :=
  ∀ a receiver key, Extent (getFrom call a receiver key)

private theorem resolve (get : Reads call) (promise source : Addr) :
    Extent (AsyncPrefix.resolveObject call promise source) := by
  unfold AsyncPrefix.resolveObject
  repeat' first
    | with_reducible exact get _ _ _
    | with_reducible exact settle _ _ _
    | with_reducible exact observed _ _ _ _
    | extent_step

/-- AsyncFunctionStart (#sec-async-functions-abstract-operations-async-function-start)
resolves a returned value or rejects with the original thrown value. -/
theorem complete (get : Reads call) (promise : Addr) (result : Except Val Val) :
    Extent (AsyncPrefix.complete call promise result) := by
  unfold AsyncPrefix.complete
  repeat' first
    | with_reducible exact resolve get _ _
    | with_reducible exact settle _ _ _
    | extent_step

/-- [PromiseResolve](https://tc39.es/ecma262/#sec-promise-resolve) in
[Await](https://tc39.es/ecma262/#sec-await): the constructor read of a
branded promise and the then read of an ordinary object can both throw. -/
theorem awaited (get : Reads call) (v : Val) : Extent (awaitedPromise call v) := by
  unfold awaitedPromise AsyncPrefix.allocate
  repeat' first
    | with_reducible exact get _ _ _
    | with_reducible exact resolve get _ _
    | extent_step

private theorem result (f : Flow) : Extent (f.functionResult : M W Val) := by
  cases f <;> exact pure _

/-- At [Await](https://tc39.es/ecma262/#sec-await), a throwing constructor
getter resumes through the call callback immediately. A successful await
saves both continuations instead. Both paths preserve the region counts
of the state produced by the running activation. -/
theorem activation (hc : ∀ f t args, Extent (call f t args)) (hr : ∀ c, Extent (run c))
    (get : Reads call) (promise : Addr) (c : Config) : Extent (asyncActivation call run promise c) := by
  unfold asyncActivation
  repeat' first
    | with_reducible exact hr _
    | with_reducible exact hc _ _ _
    | with_reducible exact result _
    | with_reducible exact complete get _ _
    | with_reducible exact awaited get _
    | with_reducible exact performThen _ _
    | extent_step

/-- The same function-entry premise handles ordinary and async calls.
An abrupt entry rejects the allocated promise only on the async path. -/
theorem suspendingLocalCall (hc : ∀ f t args, Extent (call f t args)) (hr : ∀ c, Extent (run c))
    (get : Reads call) (f : Func) (closed : Env) (this : Val) (args : List Val)
    (entry : Extent (enterFunction f closed this args : M W Env)) :
    Extent (Machine.suspendingLocalCall call run f closed this args) := by
  have flow (r : Ret) : Extent (r.flow? : M W Flow) := by
    cases r <;> exact fun _ => ⟨rfl, rfl⟩
  unfold Machine.suspendingLocalCall ordinaryCallBody AsyncPrefix.allocate
  repeat' first
    | with_reducible exact flow _
    | with_reducible exact entry
    | with_reducible exact activation hc hr get _ _
    | with_reducible exact complete get _ _
    | with_reducible exact result _
    | with_reducible exact hr _
    | extent_step

end CoreJS.Machine.Extent

end
