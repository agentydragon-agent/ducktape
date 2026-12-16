module

public import EsmSplit.CoreJS.Machine
public import EsmSplit.CoreJS.Request.Dispatch

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop}
  {cells : List (Option Addr)} {A : HeapNode → Prop}

/-- Only returns and pauses can pass values or saved frames from the
runner to the activation. Other result kinds stop at a machine mismatch. -/
@[expose] def ActivationSafe (A : HeapNode → Prop) : Ret → Prop
  | .flow f => ∀ v, f = .ret v → SafeVal A v
  | .paused v k => SafeVal A v ∧ ∀ node ∈ k.flatMap CoreJS.Frame.nodes, A node
  | _ => True

/-- [Await](https://tc39.es/ecma262/#sec-await) stores the pending
promise and the entire continuation in each reaction handler. A
throwing constructor getter can invoke the rejection handler immediately,
before [PerformPromiseThen](https://tc39.es/ecma262/#sec-performpromisethen).
Both paths use the same reachability evidence for the saved activation. -/
theorem asyncActivation_reachFrame (away : Away r R A)
    (outside : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (promiseRoot : A (.obj promiseProto)) (functionRoot : A (.obj functionProto))
    {call : Call W} (calls : CallFramed G r R cells A call)
    (framed : AsyncPrefix.ObjectFramed G r R cells A call)
    {promise : Addr} (hp : A (.obj promise))
    {run : Config → M W Ret} {c : Config}
    (lower : ReachFrame G r R cells A (ActivationSafe A) (run c)) :
    ReachFrame G r R cells A (SafeVal A) (asyncActivation call run promise c) := by
  unfold asyncActivation
  apply lower.attempt.bind
  intro outcome safe
  cases outcome with
  | error reason => exact AsyncPrefix.complete_reachFrame away framed promise hp (.error reason) safe
  | ok result =>
    change ActivationSafe A result at safe
    cases result
    case flow f =>
      cases f
      case ret v => exact AsyncPrefix.complete_reachFrame away framed promise hp (.ok v) (safe v rfl)
      all_goals exact AsyncPrefix.complete_reachFrame away framed promise hp (.ok .undef) (by simp [SafeVal, Val.nodes])
    case paused v k =>
      obtain ⟨hv, hk⟩ := safe
      let handler (b : Bool) : Obj :=
        { proto := some functionProto, props := [], code := some (.awaitContinuation k promise b) }
      have saved (b : Bool) : ∀ node ∈ (handler b).nodes, A node := by
        intro node member
        simp only [handler, Obj.nodes, Obj.internalNodes, Obj.setData, Obj.mapData, Obj.mapValueCursor,
          Obj.proxy, Obj.generator, ObjKind.setData?, ObjKind.mapData?, ObjKind.mapValueCursor?,
          ObjKind.proxy?, ObjKind.generator?, ObjKind.promise?, Code.nodes, Option.toList_some,
          Option.toList_none, List.map_cons, List.map_nil, List.flatMap_cons, List.flatMap_nil,
          List.append_nil, List.mem_append, List.mem_cons, List.not_mem_nil, or_false] at member
        rcases member with proto | frame | target
        · subst proto; exact functionRoot
        · exact hk _ frame
        · subst target; exact hp
      apply (reachFrame_awaitedPromise away outside promiseRoot calls framed v hv).attempt.bind
      intro resolved allowed
      cases resolved with
      | error reason =>
        apply (reachFrame_alloc _ (saved true) outside).bind
        intro reject hr
        exact calls (.obj reject) .undef [reason] (safeVal_obj.2 hr) (by simp [SafeVal, Val.nodes])
          (by intro a mem; obtain rfl := List.mem_singleton.mp mem; exact allowed)
      | ok awaited =>
        apply (reachFrame_alloc _ (saved false) outside).bind
        intro fulfill hf
        apply (reachFrame_alloc _ (saved true) outside).bind
        intro reject hr
        apply (reachFrame_awaitReaction away allowed hf hr).bind
        exact fun _ _ => reachFrame_pure r R cells A (Val.obj promise) (safeVal_obj.2 hp)
    all_goals exact reachFrame_unknown r R cells A _ _

end CoreJS.Machine

end
