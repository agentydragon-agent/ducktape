module

public import EsmSplit.CoreJS.HeapGraph
public import EsmSplit.CoreJS.RegionFrame

@[expose] public section

/-!
# Framing computations with a closed heap graph

A fixed set of objects and bindings bounds access across effects. Successful
results must satisfy the continuation's precondition, and thrown values must
stay within the same set. The laws apply to any CoreJS computation.
-/

namespace CoreJS

variable {W : World} {α β : Type}

/-- Least reachability closure, rooted only in the capabilities this request family actually uses. -/
inductive Reachable (s : State W) (cells : List (Option Addr)) : HeapNode → Prop where
  | handed {a} : a ∈ s.world.handed → Reachable s cells (.obj a)
  | supplied {a} : some a ∈ cells → Reachable s cells (.cell a)
  | edge {a b} : Reachable s cells a → Edge s a b → Reachable s cells b

/-- A closed envelope of reachable nodes. Keeping this witness fixed makes mutation proofs compositional. -/
structure Access (cells : List (Option Addr)) (A : HeapNode → Prop) (s : State W) : Prop where
  handed : ∀ a ∈ s.world.handed, A (.obj a)
  supplied : ∀ a, some a ∈ cells → A (.cell a)
  closed : ∀ a b, A a → Edge s a b → A b

/-- Transport a closed envelope when every target edge from an envelope node
also exists in the source graph. Unrelated rows may change; destination handed
objects must be roots of the envelope. -/
theorem Access.transport {cells : List (Option Addr)} {A : HeapNode → Prop} {s : State W}
    {V : World} {t : State V} (access : Access cells A s)
    (handed : ∀ a ∈ t.world.handed, A (.obj a))
    (edges : ∀ src dst, A src → Edge t src dst → Edge s src dst) :
    Access cells A t := by
  refine ⟨handed, access.supplied, ?_⟩
  intro src dst hsrc edge
  exact access.closed _ _ hsrc (edges src dst hsrc edge)

/-- Replacing the supplied binding roots keeps the same graph envelope. -/
theorem Access.withCells {cells other : List (Option Addr)} {A : HeapNode → Prop} {s : State W}
    (access : Access cells A s) (roots : ∀ a, some a ∈ other → A (.cell a)) : Access other A s :=
  ⟨access.handed, roots, access.closed⟩

/-- Selecting an allocation region leaves the stored graph and its roots intact. -/
theorem Access.withRegion {cells : List (Option Addr)} {A : HeapNode → Prop} {s : State W}
    (access : Access cells A s) (region : Nat) : Access cells A { s with region := region } := by
  apply access.transport (by simpa using access.handed)
  intro src dst hsrc edge
  cases edge with
  | obj ho hn => exact .obj (by simpa [State.objAt] using ho) hn
  | cell hc hn => exact .cell (by simpa [State.cellAt] using hc) hn

/-- The envelope excludes the changed region and every binding an allocation initializer reads. -/
structure Away (r : Nat) (R : Addr → Prop) (A : HeapNode → Prop) : Prop where
  region : ∀ node, A node → node.addr.region ≠ r
  reads : ∀ a, A (.cell a) → ¬R a

def SafeVal (A : HeapNode → Prop) (v : Val) : Prop :=
  ∀ node ∈ v.nodes, A node

theorem safeVal_obj {A : HeapNode → Prop} {a : Addr} : SafeVal A (.obj a) ↔ A (.obj a) := by
  simp [SafeVal, Val.nodes]

theorem Access.reachable {cells : List (Option Addr)} {A : HeapNode → Prop} {s : State W}
    (h : Access cells A s) {node : HeapNode} (hr : Reachable s cells node) : A node := by
  induction hr with
  | handed ha => exact h.handed _ ha
  | supplied ha => exact h.supplied _ ha
  | edge _ he ih => exact h.closed _ _ ih he

theorem access_reachable (s : State W) (cells : List (Option Addr)) :
    Access cells (Reachable s cells) s :=
  ⟨fun _ h => .handed h, fun _ h => .supplied h, fun _ _ h e => .edge h e⟩

theorem Access.value {cells : List (Option Addr)} {A : HeapNode → Prop} {s : State W}
    (h : Access cells A s) {a : Addr} {b : Binding} {v : Val} (ha : A (.cell a))
    (hb : s.cellAt a = some b) (hv : b.value = some v) : SafeVal A v := by
  intro node hn
  apply h.closed (.cell a) node ha
  apply Edge.cell hb
  simpa only [Binding.nodes, hv, Option.toList_some, List.flatMap_cons, List.flatMap_nil,
    List.append_nil] using hn

/-- Replacing an unreachable region does not introduce new reachable nodes. -/
theorem Access.put {cells : List (Option Addr)} {A : HeapNode → Prop} {s : State W} {r : Nat}
    {R : Addr → Prop} (h : Access cells A s) (away : Away r R A) (H : Array Obj)
    (C : Array Binding) : Access cells A (s.put r H C) := by
  refine ⟨h.handed, h.supplied, fun a b ha he => h.closed a b ha ?_⟩
  cases he with
  | obj ho hn =>
    have hr := away.region _ ha
    simp only [HeapNode.addr] at hr
    rw [State.objAt_put, ite_eq_right hr] at ho
    exact .obj ho hn
  | cell hc hn =>
    have hr := away.region _ ha
    simp only [HeapNode.addr] at hr
    rw [State.cellAt_put, ite_eq_right hr] at hc
    exact .cell hc hn

/-- Updating only the world's private state or its handle table does not change graph edges. -/
theorem Access.world {cells : List (Option Addr)} {A : HeapNode → Prop} {s : State W}
    (h : Access cells A s) (host : Host W) (hh : ∀ a ∈ host.handed, A (.obj a)) :
    Access cells A { s with world := host } := by
  apply h.transport hh
  intro src dst hsrc edge
  cases edge with
  | obj ho hn => exact .obj (by simpa [State.objAt] using ho) hn
  | cell hc hn => exact .cell (by simpa [State.cellAt] using hc) hn

theorem State.assign_writable (s : State W) (a : Addr) (v : Val) (c : Addr)
    (h : Writable s c) : Writable (s.assign a v) c := by
  obtain ⟨old, found⟩ := h
  by_cases same : c = a
  · subst c
    exact ⟨v, by simp [State.cellAt_assign_self, found]⟩
  · exact ⟨old, (State.cellAt_assign_other _ _ _ _ same).trans found⟩

/-- Writing a reachable value into a reachable binding keeps the same closed envelope. -/
theorem Access.assign {cells : List (Option Addr)} {A : HeapNode → Prop} {s : State W}
    (h : Access cells A s) (a : Addr) (v : Val) (hv : SafeVal A v) :
    Access cells A (s.assign a v) := by
  refine ⟨h.handed, h.supplied, fun node target hn he => ?_⟩
  cases he with
  | obj ho hm => exact h.closed _ _ hn (.obj ho hm)
  | @cell c binding target hb hm =>
    by_cases hc : c = a
    · subst c
      rw [State.cellAt_assign_self] at hb
      cases hcell : s.cellAt a with
      | none => simp [hcell] at hb
      | some b =>
        simp only [hcell, Option.map_some, Option.some.injEq] at hb
        subst hb
        exact hv target (by simpa [Binding.nodes] using hm)
    · rw [State.cellAt_assign_other _ _ _ _ hc] at hb
      exact h.closed _ _ hn (.cell hb hm)

/-- The store update frames every other region and each separately protected read binding. -/
theorem State.assign_preserves {r : Nat} {R : Addr → Prop} {A : HeapNode → Prop} (away : Away r R A)
    {a : Addr} (ha : A (.cell a)) (s : State W) (v : Val) : Preserves r R s (s.assign a v) := by
  have har : a.region ≠ r := away.region _ ha
  refine ⟨rfl, ?_, fun c hc => ?_, rfl, ?_, fun _ _ _ => rfl, fun _ _ _ _ h => h,
    State.assign_writable s a v, ⟨rfl, by simp [State.assign]⟩⟩
  · simp [State.assign, Array.getElem?_modify, har]
  · apply State.cellAt_assign_other
    intro hca
    exact away.reads a ha (hca ▸ hc)
  · intro c hc
    by_cases eq : c = a
    · subst c; simpa [State.cellAt_assign_self] using hc
    · simpa [State.cellAt_assign_other _ _ _ _ eq] using hc

def Res.Accessible (result : Res W α) (cells : List (Option Addr)) (A : HeapNode → Prop)
    (P : α → Prop) : Prop :=
  match result with
  | .ok a s => P a ∧ Access cells A s
  | .throw v s => SafeVal A v ∧ Access cells A s
  | .unknown _ s => Access cells A s
  | .fuel => True
  | .violated _ => True

/-- A bind preserves the request envelope when its successful result satisfies the continuation
precondition. Abrupt outcomes keep their existing envelope information. -/
theorem Res.Accessible.bind {cells : List (Option Addr)} {A : HeapNode → Prop} {P : α → Prop}
    {Q : β → Prop} {m : M W α} {f : α → M W β} {s : State W}
    (hm : (m s).Accessible cells A P)
    (hf : ∀ a t, m s = .ok a t → P a → (f a t).Accessible cells A Q) :
    ((m >>= f) s).Accessible cells A Q := by
  rw [M.bind_apply]
  cases h : m s with
  | ok a t =>
    simp only [h, Res.Accessible] at hm
    exact hf a t h hm.1
  | throw v t => simpa only [h, Res.Accessible] using hm
  | unknown why t => simpa only [h, Res.Accessible] using hm
  | fuel => trivial
  | violated promise => trivial

/-- Catching a throw keeps the result safe and retains the request envelope; an unknown result
continues to bypass the caller exactly as it does in `attempt`. -/
theorem Res.Accessible.attempt {cells : List (Option Addr)} {A : HeapNode → Prop} {P : α → Prop}
    {m : M W α} {s : State W} (hm : (m s).Accessible cells A P) :
    (CoreJS.attempt m s).Accessible cells A
      (fun result => match result with | .ok a => P a | .error v => SafeVal A v) := by
  unfold CoreJS.attempt
  cases h : m s with
  | ok a t => simpa only [h, Res.Accessible] using hm
  | throw v t => simpa only [h, Res.Accessible] using hm
  | unknown why t => simpa only [h, Res.Accessible] using hm
  | fuel => trivial
  | violated promise => trivial

/-- The computation runs, and allocates, in region `g`: never the protected
region `r`, and one of the regions `G` whose fresh records the envelope admits. -/
def Runs (G : Nat → Prop) (r g : Nat) : Prop :=
  g ≠ r ∧ G g

/-- A frame on states with a closed capability envelope, with a successful-result postcondition for composition.
`G` bounds the running region: a non-maximal envelope admits fresh records only there. -/
structure ReachFrame (G : Nat → Prop) (r : Nat) (R : Addr → Prop) (cells : List (Option Addr))
    (A : HeapNode → Prop) (P : α → Prop) (m : M W α) : Prop where
  replace : ∀ s H C, Access cells A s → Runs G r s.region → m (s.put r H C) = (m s).put r H C
  preserves : ∀ s, Access cells A s → Runs G r s.region → (m s).Preserves r R s
  accessible : ∀ s, Access cells A s → Runs G r s.region → (m s).Accessible cells A P

/-- Project the common replacement and preservation obligations at one framed state. -/
theorem ReachFrame.framesAt {G : Nat → Prop} {r : Nat} {R : Addr → Prop}
    {cells : List (Option Addr)} {A : HeapNode → Prop} {P : α → Prop} {m : M W α}
    (frame : ReachFrame G r R cells A P m) (s : State W) (access : Access cells A s)
    (runs : Runs G r s.region) : FramesAt r R m s :=
  ⟨fun H C => frame.replace s H C access runs, frame.preserves s access runs⟩

theorem ReachFrame.of_frames {r R cells A P} {m : M W α} (h : Frames r R m)
    (hs : ∀ s, Access cells A s → Runs G r s.region → (m s).Accessible cells A P) :
    ReachFrame G r R cells A P m :=
  ⟨fun s H C _ hr => h.replace s H C hr.1, fun s _ hr => h.preserves s hr.1, hs⟩

/-- Every framed state supplies `cells` inside the envelope. -/
theorem ReachFrame.ofSupplied {r R cells A P} {m : M W α}
    (h : (∀ a, some a ∈ cells → A (.cell a)) → ReachFrame G r R cells A P m) :
    ReachFrame G r R cells A P m :=
  ⟨fun s H C hs hr => (h hs.supplied).replace s H C hs hr,
    fun s hs hr => (h hs.supplied).preserves s hs hr,
    fun s hs hr => (h hs.supplied).accessible s hs hr⟩

theorem ReachFrame.bind {r R cells A P Q} {m : M W α} {f : α → M W β}
    (hm : ReachFrame G r R cells A P m) (hf : ∀ a, P a → ReachFrame G r R cells A Q (f a)) :
    ReachFrame G r R cells A Q (m >>= f) := by
  constructor
  · intro s H C hs hr
    rw [M.bind_apply, M.bind_apply, hm.replace s H C hs hr]
    have hp := hm.preserves s hs hr
    have hv := hm.accessible s hs hr
    cases h : m s with
    | ok a t =>
      simp only [h, Res.Preserves, Res.Accessible] at hp hv
      exact (hf a hv.1).replace t H C hv.2 (hp.region ▸ hr)
    | throw v t => rfl
    | unknown why t => rfl
    | fuel => rfl
    | violated _ => rfl
  · intro s hs hr
    exact Res.Preserves.bind (hm.preserves s hs hr) (fun a t h hp => by
      have hv := hm.accessible s hs hr
      simp only [h, Res.Accessible] at hv
      exact (hf a hv.1).preserves t hv.2 (hp.region ▸ hr))
  · intro s hs hr
    exact Res.Accessible.bind (hm.accessible s hs hr) (fun a t h hp => by
      have hv := hm.accessible s hs hr
      simp only [h, Res.Accessible] at hv
      have preserved := hm.preserves s hs hr
      simp only [h, Res.Preserves] at preserved
      exact (hf a hv.1).accessible t hv.2 (preserved.region ▸ hr))

/-- Catching an exception retains both the state invariant and the safety of the caught value. -/
theorem ReachFrame.attempt {r R cells A P} {m : M W α} (hm : ReachFrame G r R cells A P m) :
    ReachFrame G r R cells A
      (fun result =>
        match result with
        | .ok a => P a
        | .error v => SafeVal A v)
      (CoreJS.attempt m) := by
  constructor
  · intro s H C hs hr
    unfold CoreJS.attempt
    rw [hm.replace s H C hs hr]
    cases m s <;> rfl
  · intro s hs hr
    exact Res.Preserves.attempt (hm.preserves s hs hr)
  · intro s hs hr
    exact Res.Accessible.attempt (hm.accessible s hs hr)

/-- Frame one request/response round trip. A resumed conversation may inspect a successful result
or the safe value of a caught throw; unknown, fuel, and violated outcomes still stop unchanged. -/
theorem ReachFrame.request {r R cells A P Q} {m : M W α} {resume : Except Val α → M W β}
    (hm : ReachFrame G r R cells A P m)
    (hf : ∀ result,
      (match result with | .ok a => P a | .error v => SafeVal A v) →
        ReachFrame G r R cells A Q (resume result)) :
    ReachFrame G r R cells A Q (CoreJS.attempt m >>= resume) :=
  hm.attempt.bind hf

theorem reachFrame_pure (r R cells A) {P : α → Prop} (a : α) (hp : P a) :
    ReachFrame G r R cells A P (pure a : M W α) :=
  .of_frames (frames_pure r R a) (fun _ hs _ => ⟨hp, hs⟩)

/-- Reading a display name allocates nothing and yields a string. -/
theorem reachFrame_displayName {r R cells A} (key : DisplayKey) :
    ReachFrame G r R cells A (SafeVal A)
      (do
        return Val.str ((← getState).display.render key) : M W Val) := by
  refine ⟨fun _ _ _ _ _ => rfl, fun s _ _ => Preserves.refl r R s, fun _ hs _ => ⟨fun _ hn => (by cases hn), hs⟩⟩

theorem ReachFrame.mapM {r R cells A} {P : β → Prop} {f : α → M W β} (xs : List α)
    (frame : ∀ x ∈ xs, ReachFrame G r R cells A P (f x)) :
    ReachFrame G r R cells A (fun ys => ∀ y ∈ ys, P y) (xs.mapM f) := by
  suffices loop :
    ∀ acc : List β,
      (∀ y ∈ acc, P y) → ReachFrame G r R cells A (fun ys => ∀ y ∈ ys, P y) (List.mapM.loop f xs acc)
    from loop [] (by simp)
  induction xs with
  | nil =>
    intro acc hacc
    simp only [List.mapM.loop]
    exact reachFrame_pure r R cells A acc.reverse (fun b hb => hacc b (List.mem_reverse.mp hb))
  | cons x xs ih =>
    intro acc hacc
    simp only [List.mapM.loop]
    exact
      (frame x List.mem_cons_self).bind fun y hy =>
        ih (fun a ha => frame a (List.mem_cons_of_mem _ ha)) (y :: acc) fun b hb => by
          rcases List.mem_cons.mp hb with rfl | hb
          · exact hy
          · exact hacc b hb

theorem reachFrame_unknown (r R cells A) (P : α → Prop) (why : String) :
    ReachFrame G r R cells A P (unknown why : M W α) :=
  .of_frames (frames_unknown r R why) (fun _ hs _ => hs)

theorem reachFrame_lift {r R cells A} {P : α → Prop} (result : Except Abort α)
    (safe : ∀ a, result = .ok a → P a) : ReachFrame G r R cells A P (lift result : M W α) := by
  cases result with
  | ok value => exact reachFrame_pure r R cells A value (safe value rfl)
  | error why =>
    cases why with
    | unknown reason => exact reachFrame_unknown r R cells A P reason
    | error kind message =>
      exact
        ReachFrame.of_frames (frames_throwVal r R (.error kind message))
          (fun _ hs _ => ⟨(fun _ h => by cases h), hs⟩)

theorem reachFrame_readCell {r R cells A} (away : Away r R A) (a : Addr) (ha : A (.cell a)) :
    ReachFrame G r R cells A (SafeVal A) (readCell a : M W Val) := by
  apply ReachFrame.of_frames (frames_readCell r R a (away.region _ ha))
  intro s hs hr
  simp only [readCell, M.bind_apply, getState]
  cases hb : s.cellAt a with
  | none => exact ⟨by simp [SafeVal, Val.nodes], hs⟩
  | some binding =>
    rcases binding with ⟨value, mutable⟩
    cases value with
    | none => exact ⟨by simp [SafeVal, Val.nodes], hs⟩
    | some v => exact ⟨hs.value ha hb rfl, hs⟩

theorem reachFrame_setCell {r R cells A} (away : Away r R A) (a : Addr) (ha : A (.cell a)) (v : Val)
    (hv : SafeVal A v) : ReachFrame G r R cells A (fun _ => True) (setCell a v : M W Unit) := by
  constructor
  · intro s H C hs hr
    exact congrArg (Res.ok ()) (State.assign_put s a v (away.region _ ha) H C)
  · intro s hs hr
    exact State.assign_preserves away ha s v
  · intro s hs hr
    exact ⟨trivial, hs.assign a v hv⟩

theorem reachFrame_writeCell {r R cells A} (away : Away r R A) (a : Addr) (ha : A (.cell a))
    (v : Val) (hv : SafeVal A v) :
    ReachFrame G r R cells A (fun _ => True) (writeCell a v : M W Unit) := by
  have hset := reachFrame_setCell (W := W) (G := G) (cells := cells) away a ha v hv
  constructor
  · intro s H C hs hr
    have hc : (s.put r H C).cellAt a = s.cellAt a := by
      have har : a.region ≠ r := away.region _ ha
      rw [State.cellAt_put, ite_eq_right har]
    simp only [writeCell, M.bind_apply, getState]
    rw [hc]
    cases s.cellAt a with
    | none => rfl
    | some b =>
      rcases b with ⟨value, mutable⟩
      cases value with
      | none => rfl
      | some old =>
        cases mutable
        · rfl
        · exact hset.replace s H C hs hr
  · intro s hs hr
    simp only [writeCell, M.bind_apply, getState]
    cases s.cellAt a with
    | none => exact Preserves.refl r R s
    | some b =>
      rcases b with ⟨value, mutable⟩
      cases value with
      | none => exact Preserves.refl r R s
      | some old =>
        cases mutable
        · exact Preserves.refl r R s
        · exact hset.preserves s hs hr
  · intro s hs hr
    simp only [writeCell, M.bind_apply, getState]
    cases s.cellAt a with
    | none => exact ⟨by simp [SafeVal, Val.nodes], hs⟩
    | some b =>
      rcases b with ⟨value, mutable⟩
      cases value with
      | none => exact ⟨by simp [SafeVal, Val.nodes], hs⟩
      | some old =>
        cases mutable
        · exact ⟨by simp [SafeVal, Val.nodes], hs⟩
        · exact hset.accessible s hs hr

end CoreJS

end
