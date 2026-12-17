module

public import Operations.MachineReadArgument
public import EsmSplit.CoreJS.Request.Call
public import EsmSplit.CoreJS.Request.Allocation

@[expose] public section

namespace EsmSplit.Approaches.Operations.MachineReadArgument

open CoreJS CoreJS.Machine

variable {w : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop} {A : HeapNode → Prop}

private abbrev Framed (G : Nat → Prop) (r : Nat) (R : Addr → Prop) (A : HeapNode → Prop)
    (m : M w Ret) := ReachFrame G r R [] A (fun _ => True) m

private theorem exhausted : Framed G r R A (outOfFuel : M w Ret) :=
  .of_frames (frames_outOfFuel _ _) (fun _ _ _ => trivial)

private theorem raised {v : Val} (safe : SafeVal A v) : Framed G r R A (throwVal v : M w Ret) :=
  .of_frames (frames_throwVal _ _ _) (fun _ hs _ => ⟨safe, hs⟩)

/-- A returning hook and a throwing hook resume the same saved frames.
Model stops do not enter either continuation. -/
private theorem resumeValue {m : M w Val} (frame : ReachFrame G r R [] A (SafeVal A) m)
    (k : List Frame) (n : Nat)
    (value : ∀ v, SafeVal A v → Framed G r R A (Machine.run n (.ret (.val v), k) : M w Ret))
    (error : ∀ v, SafeVal A v → Framed G r R A (Machine.run n (.raise v, k) : M w Ret)) :
    Framed G r R A ((Next.over k <$> guarded (do give (.val (← m)))) >>= Machine.run n) := by
  let next : Except Val Val → M w Ret
    | .ok v => Machine.run n (.ret (.val v), k)
    | .error v => Machine.run n (.raise v, k)
  have eq : ((Next.over k <$> guarded (do give (.val (← m)))) >>= Machine.run n) =
      (attempt m >>= next) := by
    funext s
    simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply]
    cases m s <;> rfl
  rw [eq]
  apply frame.attempt.bind
  intro reply safe
  cases reply with
  | ok v => exact value v safe
  | error v => exact error v safe

private theorem discard {m : M w Val} (frame : ReachFrame G r R [] A (SafeVal A) m) (n : Nat) :
    Framed G r R A ((Next.over [.exprStmt] <$> guarded (do give (.val (← m)))) >>= Machine.run n) := by
  apply resumeValue frame
  · intro v _
    match n with
    | 0 | 1 => exact exhausted
    | _+2 => exact reachFrame_pure r R [] A (Ret.flow .normal) (P := fun _ => True) trivial
  · intro v safe
    match n with
    | 0 | 1 => exact exhausted
    | _+2 => exact raised safe

variable {source : Addr} {env : Env} {fn x : Name} {s : State w}

private theorem weakMap (nz : r ≠ 0) (n : Nat) :
    ReachFrame (· ≠ source.region) r (· = source) [] (ArgumentEnvelope r source)
      (SafeVal (ArgumentEnvelope r source))
      (Machine.construct (W := w) n (.host "%WeakMap%") (.host "%WeakMap%") []) := by
  cases n with
  | zero => exact .of_frames (frames_outOfFuel _ _) (fun _ _ _ => trivial)
  | succ n =>
    have safe : ∀ node ∈ (collectionObject .weakMap).nodes, ArgumentEnvelope r source node := by
      intro node h
      simp [collectionObject, Obj.nodes, Obj.internalNodes, Obj.setData, Obj.mapData, Obj.mapValueCursor,
        Obj.proxy] at h
      subst node
      exact ArgumentEnvelope.intrinsic source nz _
    change ReachFrame _ _ _ _ _ _ (alloc (collectionObject .weakMap) >>= fun a => pure (Val.obj a) : M w Val)
    exact (reachFrame_alloc _ safe (fun a h => (ArgumentEnvelope.fresh r source a h).1)).bind
      fun a ha => reachFrame_pure r _ [] _ (Val.obj a) (safeVal_obj.2 ha)

private theorem afterNew {callee receiver : Val} (key : JSString)
    (hc : SafeVal A callee) (hr : SafeVal A receiver)
    (calls : ∀ n, CallFramed G r R [] A (Machine.call (W := w) n)) (n : Nat)
    (v : Val) (safe : SafeVal A v) :
    Framed G r R A (Machine.run n (.ret (.val v),
      [.argHead env false [], .argTail [.str key], .argTail [receiver], .callArgs callee .undef, .exprStmt]) :
      M w Ret) := by
  match n with
  | 0 | 1 | 2 | 3 | 4 | 5 => exact exhausted
  | n+6 =>
    have args : ∀ a ∈ [receiver, Val.str key, v], SafeVal A a := by
      simp only [List.forall_mem_cons, List.not_mem_nil, false_implies, implies_true, and_true]
      exact ⟨hr, by simp [SafeVal, Val.nodes], safe⟩
    exact discard (calls n callee .undef _ hc (by simp [SafeVal, Val.nodes]) args) n

/-- The supported value operand allocates the empty intrinsic collection. -/
def fieldTail (key : JSString) : List Expr := [.str key, .new (.host "%WeakMap%") []]

theorem field_rest {key : JSString} (hit : Checked s r source env fn x (fieldTail key))
    (calls : ∀ n, CallFramed (· ≠ source.region) r (· = source) [] (ArgumentEnvelope r source)
      (Machine.call (W := w) n)) (n : Nat) :
    FramesAt r (· = source) (hit.rest (env.capture (freeExprs (fieldTail key))) [.exprStmt] n) s := by
  refine ReachFrame.framesAt (G := fun g => g ≠ source.region) (P := fun _ => True) ?_ s hit.site.access hit.site.region.2
  let closed := env.capture (freeExprs (fieldTail key))
  let k := [Frame.argHead closed false [], .argTail [.str key], .argTail [hit.site.first],
    .callArgs hit.site.callee .undef, .exprStmt]
  match n with
  | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 => exact exhausted
  | n+9 =>
    refine resumeValue (weakMap hit.site.region.1 n) k n
      (afterNew key hit.site.fnSafe hit.site.firstSafe calls n) ?_
    intro e he
    match n with
    | 0 | 1 | 2 | 3 | 4 | 5 => exact exhausted
    | _+6 => exact raised he

/-- The remaining premise is on the field writer itself, not its argument
stack. The allocation, saved values and discard continuation are framed
even when the machine cannot afford the dispatch. -/
theorem field_frame {key : JSString} (hit : Checked s r source env fn x (fieldTail key))
    (calls : ∀ n, CallFramed (· ≠ source.region) r (· = source) [] (ArgumentEnvelope r source)
      (Machine.call (W := w) n)) (fuel : Nat) :
    FramesAt r (· = source)
      (Machine.execStmt fuel env (.expr (.call (.var fn) (.var x :: fieldTail key)))) s :=
  hit.statement_frame fuel (field_rest hit calls _)

/-- Every successful order of a checked field call and its alias has a
matching execution in reverse order, at the same machine budget. -/
theorem field_alias {i j : Nat} {other : Env} {name y : Name} {key : JSString} (kind : DeclKind)
    (a : ArgumentAlias (i + 1) other name y)
    (site : Checked { s with region := j + 1 } (i + 1) a.source env fn x (fieldTail key))
    (calls : ∀ n, CallFramed (· ≠ a.source.region) (i+1) (· = a.source) [] (ArgumentEnvelope (i+1) a.source)
      (Machine.call (W := w) n)) (fuel : Nat) :
    let call := inRegion j (Machine.execStmt fuel env (.expr (.call (.var fn) (.var x :: fieldTail key))) : M w Flow)
    let row := inRegion i (Machine.execStmt fuel other (.decl kind name (.var y)) : M w Flow)
    CommuteOn (· = s) call row ∧ CommuteOn (· = s) row call :=
  commute site (alias_local_fuel (kind := kind) a fuel) fuel (field_rest site calls _)

/-- A successful pair can be exchanged before an arbitrary suffix.
The suffix may read the new binding or finish abruptly. -/
def Crosses (s : State w) (fuel : Nat) (a b : LinkedUnit) : Prop :=
  ∀ t, Machine.runUnits fuel [a, b] s = .ok () t → ∀ suffix,
    Machine.runUnits fuel (b :: a :: suffix) s = Machine.runUnits fuel suffix t

theorem crosses {a b : LinkedUnit} {fuel : Nat}
    (swap : CommuteOn (· = s) (inRegion a.id (Machine.execStmt fuel a.env a.stmt))
      (inRegion b.id (Machine.execStmt fuel b.env b.stmt))) :
    Crosses s fuel a b := by
  obtain ⟨i, x, e⟩ := a
  obtain ⟨j, y, f⟩ := b
  intro t pair suffix
  simp only [Machine.runUnits] at pair
  obtain ⟨u, z, first, rest⟩ := bind_ok pair
  obtain ⟨v, r, second, done⟩ := bind_ok rest
  change Res.ok () r = Res.ok () t at done
  obtain rfl : r = t := by cases done; rfl
  obtain ⟨z', left, right⟩ := swap s rfl z _ u v first second
  simp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env] at left right
  simp only [Machine.runUnits, M.bind_apply, left, right] <;> rfl

structure FieldAlias (s : State w) (field alias : LinkedUnit) where
  source : Addr
  resume : (∀ n, CallFramed (· ≠ source.region) (alias.id+1) (· = source) []
      (ArgumentEnvelope (alias.id+1) source) (Machine.call (W := w) n)) → ∀ fuel,
    Crosses s fuel field alias ∧ Crosses s fuel alias field

/-- Read both scopes at the crossing. The certificate is quantified over
the call hook frame and the full statement budget; it runs neither unit. -/
def checkFieldAlias (s : State w) : (field alias : LinkedUnit) → Option (FieldAlias s field alias)
  | (j, .expr (.call (.var fn) [.var x, .str key, .new (.host "%WeakMap%") []]), env),
      (i, .decl kind name (.var y), other) => do
    let a ← argumentAlias? (i+1) other name y
    let hit ← check { s with region := j+1 } (i+1) a.source env fn x (fieldTail key)
    return ⟨a.source, fun calls fuel => by
      obtain ⟨forward, backward⟩ := field_alias (s := s) (j := j) kind a hit calls fuel
      exact ⟨crosses forward, crosses backward⟩⟩
  | _, _ => none

end EsmSplit.Approaches.Operations.MachineReadArgument

end
