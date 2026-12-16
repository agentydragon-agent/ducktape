module

public import EsmSplit.CoreJS.ExpressionOpsFrame
public import EsmSplit.CoreJS.MachineResumeStep

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop} {A : HeapNode → Prop} {n : Nat}

private theorem giveVal {v : Val} (safe : SafeVal A v) :
    ReachFrame G r R [] A (Config.Safe A) (give (.val v) : M W Next) :=
  give_reachFrame safe

private theorem nextExpr {env : Env} (safe : Env.Safe A env) (e : Expr) :
    ReachFrame G r R [] A (Config.Safe A) (pure (.expr env e, []) : M W Next) :=
  reachFrame_pure r R [] A _ ⟨safe, by simp⟩

/-- [EvaluateCall](https://tc39.es/ecma262/#sec-evaluatecall) evaluates
arguments after choosing the callee and receiver. A method keeps the base
object as receiver; a super property lookup keeps the current this value. -/
private theorem callArgs {env : Env} (safe : Env.Safe A env) (args : List Expr)
    {callee receiver : Val} (hc : SafeVal A callee) (hr : SafeVal A receiver) :
    ReachFrame G r R [] A (Config.Safe A)
      (pure (.args env args, [.callArgs callee receiver]) : M W Next) := by
  apply reachFrame_pure
  refine ⟨safe, ?_⟩
  simp only [List.flatMap_cons, List.flatMap_nil, List.append_nil, CoreJS.Frame.nodes, List.mem_append]
  exact fun node mem => mem.elim (hc node) (hr node)

theorem resumeExpressions_reachFrame (away : Away r R A)
    (outside : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) (prev : InvocationFrames W G r R A n) :
    ResumeFramed W G r R A n .expressions := by
  intro result f family safe roots
  have val := safe.valFramed (W := W) (G := G) (r := r) (R := R)
  have vals := safe.valsFramed (W := W) (G := G) (r := r) (R := R)
  cases f <;> simp only [resumeFamily, reduceCtorEq] at family <;> try contradiction
  case callCallee env args =>
    exact val.bind fun _ hv => callArgs (env := env) roots args hv (receiver := .undef) (by simp [SafeVal, Val.nodes])
  case callArgs callee this =>
    apply vals.bind
    intro args ha
    apply (prev.calls callee this args (fun _ h => roots _ (List.mem_append_left _ h))
      (fun _ h => roots _ (List.mem_append_right _ h)) ha).bind
    exact fun _ h => giveVal h
  case methodBase env key args =>
    apply val.bind
    intro v hv
    apply reachFrame_pure
    refine ⟨roots, ?_⟩
    simp only [List.flatMap_cons, List.flatMap_nil, List.append_nil, CoreJS.Frame.nodes, List.mem_append]
    exact fun node mem => mem.elim (roots node) (hv node)
  case methodKey env base args =>
    have he : Env.Safe A env := fun _ h => roots _ (List.mem_append_left _ h)
    have hb : SafeVal A base := fun _ h => roots _ (List.mem_append_right _ h)
    apply val.bind
    intro key _
    apply (reachFrame_getProp away _ prev.calls (intrinsic _) (intrinsic _) intrinsic base key hb).bind
    exact fun _ h => callArgs he args h hb
  case superCallKey env args =>
    have he : Env.Safe A env := roots
    apply val.bind
    intro key _
    apply (reachFrame_getSuperProp away _ prev.calls env he key).bind
    exact fun _ h => callArgs he args h he.this
  case newCallee =>
    apply val.bind
    intro v hv
    apply reachFrame_pure
    exact ⟨roots, by simpa only [List.flatMap_cons, List.flatMap_nil, List.append_nil, CoreJS.Frame.nodes, SafeVal] using hv⟩
  case newArgs callee =>
    apply vals.bind
    intro args ha
    exact (prev.creates callee callee args roots roots ha).bind fun _ h => giveVal h
  case primArgs p =>
    apply vals.bind
    intro args ha
    apply (reachFrame_prim away _ prev.calls outside (intrinsic _) (intrinsic _) (intrinsic _) intrinsic p args ha).bind
    exact fun _ h => giveVal h
  case unaryOperand op =>
    apply val.bind
    intro v hv
    exact (reachFrame_unop away op v hv).bind fun _ h => giveVal h
  case binaryLeft =>
    apply val.bind
    intro v hv
    apply reachFrame_pure
    exact ⟨roots, by simpa only [List.flatMap_cons, List.flatMap_nil, List.append_nil, CoreJS.Frame.nodes, SafeVal] using hv⟩
  case binaryRight op x =>
    apply val.bind
    intro y hy
    exact (reachFrame_applyBinary away prev.calls op x y roots hy).bind fun _ h => giveVal h
  case logicalLeft env op b =>
    apply val.bind
    intro x hx
    apply (reachFrame_shortCircuits op x).bind
    intro test _
    cases test
    · exact nextExpr roots b
    · exact giveVal hx
  case condTest env t e =>
    apply val.bind
    intro v _
    apply (reachFrame_lift (P := fun _ => True) (toBoolean v W.hostObject) (fun _ _ => trivial)).bind
    intro test _
    cases test
    · exact nextExpr roots e
    · exact nextExpr roots t
  case seqLeft env b => exact val.bind fun _ _ => nextExpr (env := env) roots b
  case argHead env spread es =>
    apply val.bind
    intro v hv
    have tail (vs : List Val) (hvs : ∀ x ∈ vs, SafeVal A x) :
        ReachFrame G r R [] A (Config.Safe A) (pure (.args env es, [.argTail vs]) : M W Next) := by
      apply reachFrame_pure
      refine ⟨roots, ?_⟩
      simp only [List.flatMap_cons, List.flatMap_nil, List.append_nil, CoreJS.Frame.nodes, List.mem_flatMap]
      exact fun node ⟨x, hx, hn⟩ => hvs x hx node hn
    cases spread
    · exact tail [v] (fun _ h => List.mem_singleton.mp h ▸ hv)
    · exact (iteratorValues_reachFrame away _ prev.calls (intrinsic _) (intrinsic _) intrinsic
        (intrinsic _) n v hv).bind tail
  case argTail vs =>
    apply vals.bind
    intro rest hr
    apply give_reachFrame
    intro v hv
    rcases List.mem_append.mp hv with h | h
    · exact fun node hn => roots node (List.mem_flatMap.mpr ⟨v, h, hn⟩)
    · exact hr v h

end CoreJS.Machine

end
