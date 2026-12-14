module

public import Operations.CallableReceiver
public import EsmSplit.CoreJS.Fuel
public import EsmSplit.CoreJS.InvocationFrame
public import EsmSplit.CoreJS.Split

public section

namespace EsmSplit.Approaches.Operations.LiveClosureSource

open CoreJS ModuleFiles

variable {plan : CallableReceiver.Plan} {tree : Readback}

/-- A partial immutable view. Neither program gets an independent text parameter.
The evidence relates each answered key to both raw slices for this realization. -/
structure View (plan : CallableReceiver.Plan) (tree : Readback) where
  physical : GraphRealization.Realized plan.input plan.initial plan.final plan.ops tree
  rows : List ((Nat × Nat) × String)
  unique : (rows.map Prod.fst).Nodup
  verified : ∀ k text, (k, text) ∈ rows →
    ∃ e : CallableSource.Evidence plan.input plan.initial plan.final tree k.1 k.2, e.text = text

/-- Test adapter: select keys, never texts. An unavailable slice stays absent. -/
def view? (plan : CallableReceiver.Plan) (tree : Readback) (keys : List (Nat × Nat)) :
    Option (View plan tree) := do
  let ⟨checked⟩ ← (GraphRealization.check plan.input plan.initial plan.final tree).toOption
  let rows := keys.filterMap fun k =>
    (CallableSource.check? checked k.1 k.2).map fun e => (k, e.text)
  if distinct : (rows.map Prod.fst).Nodup then
    return ⟨checked.strict plan.initialized plan.moved, rows, distinct, by
      intro k text mem
      obtain ⟨key, _, hit⟩ := List.mem_filterMap.mp mem
      obtain ⟨e, _, eq⟩ := Option.map_eq_some_iff.mp hit
      cases eq
      exact ⟨e, rfl⟩⟩
  else none

private def authentic (o : Obj) : Bool :=
  match o.code with
  | some (.host name) => name == IntrinsicName.functionPrototypeToString
  | _ => false

private def site? (o : Obj) : Option (Nat × Nat) := do
  let some (.closure f _ _) := o.code | none
  if f.kind = .normal then f.sourceSite else none

/-- [Function.prototype.toString](https://tc39.es/ecma262/#sec-function.prototype.tostring)
for a verified ordinary closure only. This read is after evaluation of the
receiver, method and arguments. No conversion to a host handle occurs. -/
private def read (view : View plan tree) (addr : Addr) : M World.probe Val := do
  if authentic (← getNonProxyObj functionToString) then
    let receiver ← getNonProxyObj addr
    let some text := (site? receiver).bind (fun key => view.rows.lookup key) |
      unknown "unverified ordinary callable source"
    return .str text
  else unknown "unverified Function.prototype.toString"

/-- Opt in only at an actual call of the intrinsic object. An override is
ordinary code, even if obtained under the same property key. -/
def dispatch (view : View plan tree) (fuel : Nat) : Call World.probe :=
  fun callee this args =>
    match fuel, callee, this with
    | _ + 1, .obj a, .obj addr =>
      if a = functionToString then read view addr else callFn fuel callee this args
    | _, _, _ => callFn fuel callee this args

variable (view : View plan tree)

/-- Every successful intrinsic answer came from the current method and receiver,
and returns both the exact authenticated text and the unmodified dispatch state. -/
theorem dispatch_exact {n addr args s v t}
    (ok : dispatch view (n + 1) (.obj functionToString) (.obj addr) args s = .ok v t) :
    t = s ∧ ∃ method receiver f closed fields, ∃ (k : Nat × Nat)
      (e : CallableSource.Evidence plan.input plan.initial plan.final tree k.1 k.2),
      s.objAt functionToString = some method ∧ method.proxy = none ∧
      method.code = some (.host IntrinsicName.functionPrototypeToString) ∧
      s.objAt addr = some receiver ∧ receiver.proxy = none ∧
      receiver.code = some (.closure f closed fields) ∧ f.kind = .normal ∧
      f.sourceSite = some k ∧ view.rows.lookup k = some e.text ∧ v = .str e.text := by
  simp only [dispatch, ↓reduceIte, read] at ok
  obtain ⟨method, s₁, hm, afterMethod⟩ := bind_ok ok
  clear ok
  obtain ⟨found, plain, same⟩ := getNonProxyObj_ok hm
  subst s₁
  have auth : method.code = some (.host IntrinsicName.functionPrototypeToString) := by
    cases h : method.code with
    | none => simp [authentic, h, unknown] at afterMethod
    | some code =>
      cases code <;> try simp [authentic, h, unknown] at afterMethod
      case host name =>
        by_cases he : name = IntrinsicName.functionPrototypeToString
        · rw [he]
        · simp [authentic, h, he, unknown] at afterMethod
  simp only [authentic, auth, beq_self_eq_true, Bool.not_true, Bool.false_eq_true, ↓reduceIte] at afterMethod
  obtain ⟨receiver, s₂, hr, result⟩ := bind_ok afterMethod
  clear afterMethod
  obtain ⟨atAddr, ordinary, same⟩ := getNonProxyObj_ok hr
  subst s₂
  cases key : site? receiver with
  | none => simp [key, unknown] at result
  | some k =>
    cases row : view.rows.lookup k with
    | none => simp [key, row, unknown] at result
    | some text =>
      obtain ⟨e, rfl⟩ := view.verified k text (lookup_mem row)
      simp [key, row, pure] at result
      cases h : receiver.code with
      | none => simp [site?, h] at key
      | some code =>
        cases code <;> simp [site?, h] at key
        case closure f closed fields =>
          exact ⟨result.2.symm, method, receiver, f, closed, fields, k, e, found, plain, auth, atAddr,
            ordinary, h, key.1, key.2, row, result.1.symm⟩

theorem dispatch_frame {G r R cells A n} (away : Away r R A)
    (base : CallFramed G r R cells A (callFn n : Call World.probe)) :
    CallFramed G r R cells A (dispatch view n) := by
  intro callee this args hc ht ha
  have original := base callee this args hc ht ha
  cases n <;> cases callee <;> cases this <;> try exact original
  rename_i n a addr
  simp only [dispatch]
  split
  · subst a
    unfold read
    apply (reachFrame_getNonProxyObj away (safeVal_obj.mp hc)).bind
    intro method _
    split
    case isFalse => exact reachFrame_unknown _ _ _ _ _ _
    apply (reachFrame_getNonProxyObj away (safeVal_obj.mp ht)).bind
    intro receiver _
    split
    · exact reachFrame_pure _ _ _ _ _ (fun _ h => by cases h)
    · exact reachFrame_unknown _ _ _ _ _ _
  · exact original

theorem dispatch_le {n m : Nat} (le : n ≤ m) :
    Call.le (dispatch view n) (dispatch view m) := by
  intro callee this args
  have original := (mono (W := World.probe) n m le).call callee this args
  cases n with
  | zero => exact M.le_outOfFuel _
  | succ n =>
    cases m with
    | zero => omega
    | succ m =>
      cases callee <;> cases this <;> try exact original
      simp only [dispatch]
      split <;> first | exact M.le_refl _ | exact original

end EsmSplit.Approaches.Operations.LiveClosureSource

end
