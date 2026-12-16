module

public import EsmSplit.CoreJS.Frame
import EsmSplit.CoreJS.RegionLocal

@[expose] public section

/-!
# Normal completion of function creation

For the modeled [OrdinaryFunctionCreate](https://tc39.es/ecma262/#sec-ordinaryfunctioncreate)
path, `makeFunc` allocates a closure, optionally adds a prototype and initializes
the optional self binding. The body does not run during creation.
-/

namespace CoreJS

variable {W : World}

/-- The rows of the running region exist, so allocation succeeds. The region is not 0,
which holds the intrinsics a world may seal (`World.sealed`), so writes to objects
allocated here complete. -/
def Sized (s : State W) : Prop :=
  (s.heap[s.region]?).isSome ∧ (s.cells[s.region]?).isSome ∧ s.region ≠ 0

/-- From states satisfying `P`, `m` completes normally with a result satisfying
`Q` and keeps `P`. -/
def TotalR {α : Type} (P : State W → Prop) (Q : α → Prop) (m : M W α) : Prop :=
  ∀ s, P s → ∃ a t, m s = .ok a t ∧ P t ∧ Q a

abbrev Total {α : Type} (P : State W → Prop) (m : M W α) : Prop :=
  TotalR P (fun _ => True) m

theorem TotalR.bind {α β : Type} {P : State W → Prop} {Q : α → Prop} {R : β → Prop}
    {m : M W α} {f : α → M W β} (hm : TotalR P Q m) (hf : ∀ a, Q a → TotalR P R (f a)) :
    TotalR P R (m >>= f) := by
  intro s hs
  obtain ⟨a, t, run, ht, ha⟩ := hm s hs
  obtain ⟨b, u, run', hu, hb⟩ := hf a ha t ht
  exact ⟨b, u, by rw [M.bind_apply, run]; exact run', hu, hb⟩

theorem TotalR.weaken {α : Type} {P : State W → Prop} {Q R : α → Prop} {m : M W α}
    (h : TotalR P Q m) (imp : ∀ a, Q a → R a) : TotalR P R m := by
  intro s hs
  obtain ⟨a, t, run, ht, ha⟩ := h s hs
  exact ⟨a, t, run, ht, imp a ha⟩

theorem totalR_pure {α : Type} (P : State W → Prop) {Q : α → Prop} (a : α) (ha : Q a) :
    TotalR P Q (pure a : M W α) :=
  fun s hs => ⟨a, s, rfl, hs, ha⟩

theorem total_pure {α : Type} (P : State W → Prop) (a : α) : Total P (pure a : M W α) :=
  totalR_pure P a trivial

private theorem isSome_set! {α : Type} (xs : Array (Array α)) (i j : Nat) (v : Array α)
    (h : (xs[j]?).isSome) : ((xs.set! i v)[j]?).isSome := by
  have hj : j < xs.size := by
    obtain ⟨x, hx⟩ := Option.isSome_iff_exists.mp h
    exact (Array.getElem?_eq_some_iff.mp hx).1
  rw [Array.getElem?_eq_getElem (by simpa [Array.set!, Array.size_setIfInBounds] using hj)]
  rfl

private theorem isSome_modify {α : Type} (xs : Array (Array α)) (i j : Nat) (f : Array α → Array α)
    (h : (xs[j]?).isSome) : ((xs.modify i f)[j]?).isSome := by
  have hj : j < xs.size := by
    obtain ⟨x, hx⟩ := Option.isSome_iff_exists.mp h
    exact (Array.getElem?_eq_some_iff.mp hx).1
  rw [Array.getElem?_eq_getElem (by simpa [Array.size_modify] using hj)]
  rfl

theorem total_alloc (o : Obj) : Total (Sized (W := W)) (alloc o) := by
  intro s ⟨heap, cells, region⟩
  obtain ⟨objs, hobjs⟩ := Option.isSome_iff_exists.mp heap
  refine ⟨⟨s.region, objs.size⟩, { s with heap := s.heap.set! s.region (objs.push o) },
    by simp [alloc, hobjs], ⟨?_, cells, region⟩, trivial⟩
  exact isSome_set! s.heap s.region s.region _ heap

theorem total_newCell (b : Binding) : Total (Sized (W := W)) (newCell b) := by
  intro s ⟨heap, cells, region⟩
  obtain ⟨bs, hbs⟩ := Option.isSome_iff_exists.mp cells
  refine ⟨⟨s.region, bs.size⟩, { s with cells := s.cells.set! s.region (bs.push b) },
    by simp [newCell, hbs], ⟨heap, ?_, region⟩, trivial⟩
  exact isSome_set! s.cells s.region s.region _ cells

theorem total_newCells : ∀ bs : List (Name × Binding), Total (Sized (W := W)) (newCells bs)
  | [] => total_pure _ _
  | (_, b) :: rest => by
    unfold newCells
    exact (total_newCell b).bind fun _ _ => (total_newCells rest).bind fun _ _ => total_pure _ _

theorem total_modifyObj (a : Addr) (f : Obj → Obj) : Total (Sized (W := W)) (modifyObj a f) := by
  intro s ⟨heap, cells, region⟩
  exact ⟨(), _, rfl, ⟨isSome_modify s.heap a.region s.region _ heap, cells, region⟩, trivial⟩

theorem total_initializeObj (a : Addr) (f : Obj → Obj) :
    Total (Sized (W := W)) (initializeObj a f) := by
  intro s hs
  unfold initializeObj
  split
  · exact total_modifyObj a f s hs
  · exact ⟨(), s, rfl, hs, trivial⟩

theorem total_setCell (a : Addr) (v : Val) : Total (Sized (W := W)) (setCell a v) := by
  intro s ⟨heap, cells, region⟩
  exact ⟨(), _, rfl, ⟨heap, isSome_modify s.cells a.region s.region _ cells, region⟩, trivial⟩

theorem total_selfScope (env : Env) (self : Bool) (name : Name) :
    TotalR (Sized (W := W)) (fun env' => self = true → (env'.vars.lookup name).isSome)
      (selfScope env self name) := by
  intro s hs
  obtain ⟨env', t, run, ht, _⟩ :
      ∃ env' t, selfScope env self name s = .ok env' t ∧ Sized t ∧ True := by
    unfold selfScope
    cases self
    · exact ⟨env, s, rfl, hs, trivial⟩
    · exact ((total_newCells _).bind fun _ _ => total_pure _ _) s hs
  refine ⟨env', t, run, ht, fun hself => ?_⟩
  subst hself
  obtain ⟨c, hc, _⟩ := selfScope_lookup run
  simp [hc]

theorem total_addPrototype (a : Addr) (kind : FuncKind) :
    Total (Sized (W := W)) (addPrototype a kind) := by
  unfold addPrototype
  exact (total_alloc _).bind fun _ _ => total_initializeObj _ _

/-- The binding a statement initializes must exist in its scope. -/
theorem total_initVar {env : Env} {x : Name} (found : (env.vars.lookup x).isSome) (v : Val) :
    Total (Sized (W := W)) (initVar env x v) := by
  obtain ⟨c, hc⟩ := Option.isSome_iff_exists.mp found
  unfold initVar
  rw [hc]
  exact total_setCell c v

theorem total_initSelf {env : Env} {self : Bool} {name : Name}
    (found : self = true → (env.vars.lookup name).isSome) (v : Val) :
    Total (Sized (W := W)) (initSelf env self name v) := by
  unfold initSelf
  cases self
  · exact total_pure _ _
  · exact total_initVar (found rfl) v

/-- A function expression completes with a fresh function object. -/
theorem total_makeFunc (env : Env) (f : Func) (displayName : DisplayName) :
    TotalR (Sized (W := W)) (fun v => ∃ a, v = .obj a) (makeFunc env f displayName) := by
  unfold makeFunc
  refine (total_selfScope env f.self f.name).bind fun env1 found => ?_
  refine (total_alloc _).bind fun a _ => ?_
  refine TotalR.bind (Q := fun _ => True) ?_ fun _ _ =>
    (total_initSelf found _).bind fun _ _ => totalR_pure _ _ ⟨a, rfl⟩
  split
  · exact total_addPrototype _ _
  · exact total_pure _ _

end CoreJS

end
