module

public import EsmSplit.CoreJS.ExpressionOpsFrame
public import EsmSplit.CoreJS.MachineResumeStep

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop} {A : HeapNode → Prop} {n : Nat}

/-- The modeled [Reference Record](https://tc39.es/ecma262/#sec-reference-record-specification-type)
retains its base and key, and for super also the home object, parent and
receiver. Name resolution instead uses the saved lexical environment. -/
theorem refSafe_iff_nodes (ref : Ref) :
    RefSafe A ref ↔ ∀ node ∈ ref.nodes, A node := by
  cases ref <;> simp [RefSafe, Ref.nodes, SafeVal, or_imp, forall_and]

private theorem assignRhs {env : Env} (he : Env.Safe A env) (rhs : Expr)
    {ref : Ref} (hr : ∀ node ∈ ref.nodes, A node) :
    ReachFrame G r R [] A (Config.Safe A)
      (pure (.expr env rhs, [.assignPut env ref]) : M W Next) := by
  apply reachFrame_pure
  refine ⟨he, ?_⟩
  simp only [List.flatMap_cons, List.flatMap_nil, List.append_nil, CoreJS.Frame.nodes, List.mem_append]
  exact fun node mem => mem.elim (he node) (hr node)

/-- [PutValue](https://tc39.es/ecma262/#sec-putvalue) uses the original
reference after evaluating the right-hand side. Only a successful store
continues with the expression result, which may differ for postfix updates. -/
private theorem putAndGive (away : Away r R A) {call : Call W}
    (calls : CallFramed G r R [] A call) {env : Env} (he : Env.Safe A env)
    {ref : Ref} (hr : RefSafe A ref) {value result : Val} (hv : SafeVal A value) (hs : SafeVal A result) :
    ReachFrame G r R [] A (Config.Safe A)
      (do putRef call env ref value; give (.val result) : M W Next) :=
  (reachFrame_putRef away call calls env he ref hr value hv).bind fun _ _ => give_reachFrame hs

/-- [Assignment Operators](https://tc39.es/ecma262/#sec-assignment-operators)
and [Update Expressions](https://tc39.es/ecma262/#sec-update-expressions).
The saved reference survives evaluation of the right-hand side, including
calls through accessors. A short circuit skips both evaluation and store. -/
theorem resumeAssignment_reachFrame (away : Away r R A)
    (outside : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) (prev : InvocationFrames W G r R A n) :
    ResumeFramed W G r R A n .assignment := by
  intro result f family safe roots
  have val := safe.valFramed (W := W) (G := G) (r := r) (R := R)
  have location := safe.refFramed (W := W) (G := G) (r := r) (R := R)
  have read := reachFrame_getRef away (nativeErrorsFramed outside intrinsic) _ prev.calls
    (intrinsic _) (intrinsic _) intrinsic
  cases f <;> simp only [resumeFamily, reduceCtorEq] at family <;> try contradiction
  case assignTarget env rhs =>
    exact location.bind fun _ hr => assignRhs (env := env) roots rhs hr
  case assignPut env ref =>
    have he : Env.Safe A env := fun _ h => roots _ (List.mem_append_left _ h)
    have hr := (refSafe_iff_nodes (A := A) ref).2 fun _ h => roots _ (List.mem_append_right _ h)
    exact val.bind fun _ hv => putAndGive away prev.calls he hr hv hv
  case assignOpTarget env op rhs =>
    apply location.bind
    intro ref hr
    apply (read env roots ref ((refSafe_iff_nodes ref).2 hr)).bind
    intro old ho
    apply reachFrame_pure
    refine ⟨roots, ?_⟩
    simp only [List.flatMap_cons, List.flatMap_nil, List.append_nil, CoreJS.Frame.nodes, List.mem_append]
    exact fun node mem => mem.elim (fun h => h.elim (roots node) (hr node)) (ho node)
  case assignOpRhs env ref op old =>
    have he : Env.Safe A env := fun _ h => roots _ (List.mem_append_left _ (List.mem_append_left _ h))
    have hr := (refSafe_iff_nodes (A := A) ref).2 fun _ h =>
      roots _ (List.mem_append_left _ (List.mem_append_right _ h))
    have ho : SafeVal A old := fun _ h => roots _ (List.mem_append_right _ h)
    apply val.bind
    intro v hv
    apply (reachFrame_applyBinary away prev.calls op old v ho hv).bind
    exact fun _ hs => putAndGive away prev.calls he hr hs hs
  case assignLogicalTarget env op rhs =>
    apply location.bind
    intro ref hr
    apply (read env roots ref ((refSafe_iff_nodes ref).2 hr)).bind
    intro old ho
    apply (reachFrame_shortCircuits op old).bind
    intro skip _
    cases skip
    · exact assignRhs (env := env) roots rhs hr
    · exact give_reachFrame (result := .val old) ho
  case updateTarget env inc pre =>
    apply location.bind
    intro ref hr
    have href := (refSafe_iff_nodes ref).2 hr
    apply (read env roots ref href).bind
    intro v _
    split
    · rename_i old _
      let new := if inc then old + 1 else old - 1
      exact putAndGive away prev.calls (env := env) roots href
        (value := .bigint new) (result := .bigint (if pre then new else old))
        (fun _ h => by cases h) (fun _ h => by cases h)
    · apply (reachFrame_toNumber v).bind
      intro old _
      let new := if inc then old + 1.0 else old - 1.0
      exact putAndGive away prev.calls (env := env) roots href
        (value := .num new) (result := .num (if pre then new else old))
        (fun _ h => by cases h) (fun _ h => by cases h)
  case targetBase env key =>
    apply val.bind
    intro base hb
    apply reachFrame_pure
    exact ⟨roots, by simpa only [List.flatMap_cons, List.flatMap_nil, List.append_nil,
      CoreJS.Frame.nodes, SafeVal] using hb⟩
  case targetKey base =>
    apply val.bind
    intro key hk
    apply give_reachFrame
    exact (refSafe_iff_nodes (.prop base key)).1 ⟨roots, hk⟩
  case targetSuperKey env =>
    have he : Env.Safe A env := roots
    apply val.bind
    intro key hk
    split
    · rename_i home found
      apply (reachFrame_getNonProxyObj away (he.home found)).bind
      intro obj hobj
      apply give_reachFrame
      exact (refSafe_iff_nodes (.superProp home obj.proto env.this key)).1
        ⟨he.home found, fun p hp => hobj _ (by simp [Obj.nodes, Option.mem_def.1 hp]), he.this, hk⟩
    · exact reachFrame_unknown r R [] A _ _

end CoreJS.Machine

end
