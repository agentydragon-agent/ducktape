module

public import EsmSplit.CoreJS.ReachFrame
public import EsmSplit.CoreJS.Runtime.HostInteraction

@[expose] public section

/-!
# Reachability frames for binding requests and own keys

The proofs apply to actual `perform` requests. Their premises describe the stored pointer graph, not the effect of
running a request. All stateful outcomes preserve the graph invariant; exceptions retain safe thrown values.
-/

namespace CoreJS

variable {W : World} {α β : Type}

theorem frames_talk (r : Nat) (R : Addr → Prop) (told : Told) :
    Frames r R (talk told : M W Request) :=
  ⟨fun _ _ _ _ => rfl, fun _ _ => ⟨rfl, rfl, fun _ _ => rfl, rfl, fun _ h => h, fun _ _ _ => rfl, fun _ _ _ _ h => h,
      fun _ h => h, ⟨rfl, rfl⟩⟩⟩

theorem frames_toW (r : Nat) (R : Addr → Prop) (v : Val) : Frames r R (toW v : M W WVal) := by
  cases v <;>
    try
      first
      | exact frames_pure r R _
      | exact frames_unknown r R _
  case symbol id => cases id <;> exact frames_unknown r R _
  case obj a =>
    constructor
    · intro s H C hr
      simp only [toW, State.put]
      split <;> rfl
    · intro s hr
      simp only [toW]
      split <;> exact ⟨rfl, rfl, fun _ _ => rfl, rfl, fun _ h => h, fun _ _ _ => rfl, fun _ _ _ _ h => h,
      fun _ h => h, ⟨rfl, rfl⟩⟩

theorem frames_fromW (r : Nat) (R : Addr → Prop) (v : WVal) : Frames r R (fromW v : M W Val) := by
  cases v with
  | prim => exact frames_pure r R _
  | handle k =>
    constructor
    · intro s H C hr
      simp only [fromW, State.put]
      split <;> rfl
    · intro s hr
      simp only [fromW]
      split <;> exact Preserves.refl r R s
  | error => exact frames_pure r R _
  | host | wellKnownSymbol => exact frames_pure r R _

theorem frames_toldOf (r : Nat) (R : Addr → Prop) (result : Except Val Told) :
    Frames r R (toldOf result : M W Told) := by
  cases result with
  | ok told => exact frames_pure r R told
  | error v => exact (frames_toW r R v).bind' fun _ => frames_pure r R _

theorem reachFrame_fromW (r R cells A) (v : WVal) :
    ReachFrame G r R cells A (SafeVal A) (fromW v : M W Val) := by
  apply ReachFrame.of_frames (frames_fromW r R v)
  intro s hs hr
  cases v with
  | prim p => exact ⟨by cases p <;> simp [SafeVal, Primitive.val, Val.nodes], hs⟩
  | handle k =>
    simp only [fromW]
    split
    · rename_i a ha
      exact ⟨safeVal_obj.2 (hs.handed a (Array.mem_of_getElem? ha)), hs⟩
    · exact hs
  | error => exact ⟨by simp [SafeVal, Val.nodes], hs⟩
  | host | wellKnownSymbol => exact ⟨by simp [SafeVal, Val.nodes], hs⟩

theorem reachFrame_toW (r R cells A) (v : Val) (hv : SafeVal A v) :
    ReachFrame G r R cells A (fun _ => True) (toW v : M W WVal) := by
  apply ReachFrame.of_frames (frames_toW r R v)
  intro s hs hr
  cases v <;>
    try
      first
      | exact ⟨trivial, hs⟩
      | exact hs
  case symbol id => cases id <;> exact hs
  case obj a =>
    simp only [toW]
    split
    · exact ⟨trivial, hs⟩
    · refine ⟨trivial, hs.world _ ?_⟩
      intro b hb
      simp only [Array.mem_push] at hb
      rcases hb with hb | hb
      · exact hs.handed b hb
      · subst b; exact safeVal_obj.1 hv

theorem reachFrame_fromWList (r R cells A) (values : List WVal) :
    ReachFrame G r R cells A (fun vs => ∀ v ∈ vs, SafeVal A v) (values.mapM fromW : M W (List Val)) :=
  ReachFrame.mapM values fun value _ => reachFrame_fromW r R cells A value

theorem reachFrame_toWList {r R cells A} (values : List Val)
    (safe : ∀ v ∈ values, SafeVal A v) :
    ReachFrame G r R cells A (fun _ => True) (values.mapM toW : M W (List WVal)) := by
  simpa using
    (ReachFrame.mapM values fun value member => reachFrame_toW r R cells A value (safe value member))

theorem reachFrame_opaqueCell (r R cells A) (i : Nat) :
    ReachFrame G r R cells A (fun a => A (.cell a)) (opaqueCell cells i : M W Addr) := by
  cases hc : cells[i]? with
  | none =>
    simpa only [opaqueCell, hc] using
      (reachFrame_unknown (W := W) (G := G) r R cells A (fun a => A (.cell a))
        "the world names a binding the code was not handed")
  | some entry =>
    cases entry with
    | none =>
      simpa only [opaqueCell, hc] using
        (reachFrame_unknown (W := W) (G := G) r R cells A (fun a => A (.cell a))
          "the world asks for the binding of a name the program does not declare")
    | some a =>
      constructor
      · intro s H C hs hr; simp only [opaqueCell, hc]; rfl
      · intro s hs hr; simp only [opaqueCell, hc]; exact Preserves.refl r R s
      · intro s hs hr
        simp only [opaqueCell, hc]
        exact ⟨hs.supplied a (List.mem_of_getElem? hc), hs⟩

theorem ProxySlots.safe {s : State W} {a : Addr} {o : Obj} {p : ProxySlots}
    (hs : Access cells A s) (ha : A (.obj a)) (found : s.objAt a = some o) (slot : o.proxy = some p) :
    A (.obj p.target) ∧ A (.obj p.handler) := by
  constructor <;>
    exact hs.closed _ _ ha (.obj found (by simp [Obj.nodes, slot, ProxySlots.nodes]))

theorem reachFrame_proxyOf {r R cells A} (away : Away r R A) (v : Val) (safe : SafeVal A v) :
    ReachFrame G r R cells A
      (fun result => ∀ p : ProxySlots, result = some p → A (.obj p.target) ∧ A (.obj p.handler))
      (inspectProxy v : M W (Option ProxySlots)) := by
  unfold inspectProxy
  cases v
  case obj a =>
    have ha := safeVal_obj.1 safe
    constructor
    · intro s H C _ _
      change Res.ok ((s.put r H C).proxyOf (.obj a)) (s.put r H C) =
        Res.ok (s.proxyOf (.obj a)) (s.put r H C)
      have excluded : a.region ≠ r := away.region _ ha
      simp [State.proxyOf, State.objAt_put, excluded]
    · intro s _ _
      exact Preserves.refl r R s
    · intro s hs _
      refine ⟨fun p hp => ?_, hs⟩
      unfold State.proxyOf at hp
      cases found : s.objAt a with
      | none => simp [found] at hp
      | some o => exact ProxySlots.safe hs ha found (by simpa [found] using hp)
  all_goals exact reachFrame_pure r R cells A none (by simp)

theorem reachFrame_getNonProxyObj {r R cells A} (away : Away r R A) {a : Addr} (ha : A (.obj a)) :
    ReachFrame G r R cells A (fun o => ∀ n ∈ o.nodes, A n) (getNonProxyObj a : M W Obj) := by
  constructor
  · intro s H C _ _
    have har : a.region ≠ r := away.region _ ha
    have same : (s.put r H C).objAt a = s.objAt a := by rw [State.objAt_put, ite_eq_right har]
    simp only [getNonProxyObj, same]
    cases s.objAt a with
    | none => rfl
    | some o => cases h : o.proxy <;> simp [h, unknown, Res.put]
  · intro s _ _
    simp only [getNonProxyObj]
    cases s.objAt a with
    | none => exact Preserves.refl r R s
    | some o => cases h : o.proxy <;> simpa [h, unknown, Res.Preserves] using Preserves.refl r R s
  · intro s hs _
    simp only [getNonProxyObj]
    cases ho : s.objAt a with
    | none => exact hs
    | some o =>
      cases h : o.proxy
      · simpa [h, Res.Accessible] using And.intro (fun n hn => hs.closed _ _ ha (.obj ho hn)) hs
      · simpa [h, unknown, Res.Accessible] using hs

private theorem modifyObj_replace {r} (a : Addr) (ha : a.region ≠ r) (f : Obj → Obj)
    (s : State W) (H : Array Obj) (C : Array Binding) :
    modifyObj a f (s.put r H C) = (modifyObj a f s).put r H C := by
  have hh : (s.heap.set! r H)[a.region]? = s.heap[a.region]? := by simp [Ne.symm ha]
  simp only [modifyObj, Res.put, State.put]
  rw [modify_eq_set! _ _ _ #[], modify_eq_set! _ _ _ #[], hh, set!_comm _ (Ne.symm ha)]

private theorem objAt_modified (s : State W) (a : Addr) (f : Obj → Obj) :
    ({ s with heap := s.heap.modify a.region (·.modify a.index f) } : State W).objAt a =
      (s.objAt a).map f := by
  simp only [State.objAt, Array.getElem?_modify, ↓reduceIte]
  cases s.heap[a.region]? <;> simp [Array.getElem?_modify]

private theorem modifyObj_preserves {r R} (a : Addr) (ha : a.region ≠ r) (f : Obj → Obj)
    (s : State W) (props : a.region ≠ s.region → W.sealedBy a ≠ none → ∀ o, (f o).propertySnapshot = o.propertySnapshot)
    (root : a = objectProto → s.region ≠ 0 → ∀ key promise o, (key, promise) ∈ W.absentRootKeys →
      s.objAt a = some o → o.proto = none → o.integerView = none → o.proxy = none → o.props.lookup key = none →
      (f o).proto = none ∧ (f o).integerView = none ∧ (f o).proxy = none ∧ (f o).props.lookup key = none) :
    (modifyObj a f s).Preserves r R s := by
  refine ⟨by simp [Array.getElem?_modify, ha], rfl, (fun _ _ => rfl), rfl, (fun _ h => h), ?_, ?_,
    fun _ h => h, ⟨by simp, rfl⟩⟩
  · intro b outside isSealed
    by_cases same : b = a
    · subst b
      change (({ s with heap := _ } : State W).objAt a).map Obj.propertySnapshot = _
      rw [objAt_modified]
      cases h : s.objAt a with
      | none => rfl
      | some o => simp [props outside isSealed o]
    · change (({ s with heap := _ } : State W).objAt b).map Obj.propertySnapshot = _
      rw [objAt_modify _ _ _ _ same]
  · intro active key promise offered ⟨o, found, proto, noView, noProxy, absent⟩
    by_cases same : a = objectProto
    · subst a
      refine ⟨f o, ?_, root rfl active key promise o offered found proto noView noProxy absent⟩
      change ({ s with heap := _ } : State W).objAt objectProto = _
      rw [objAt_modified, found]
      rfl
    · refine ⟨o, ?_, proto, noView, noProxy, absent⟩
      change ({ s with heap := _ } : State W).objAt objectProto = _
      rw [objAt_modify _ _ _ _ (Ne.symm same), found]

theorem frames_modifyObj {r R} (a : Addr) (ha : a.region ≠ r) (f : Obj → Obj)
    (props : W.sealedBy a ≠ none → ∀ o, (f o).propertySnapshot = o.propertySnapshot)
    (root : a = objectProto → ∀ o, (f o).proto = o.proto ∧ (f o).integerView = o.integerView ∧ (f o).proxy = o.proxy ∧ (f o).props = o.props) :
    Frames r R (modifyObj a f : M W Unit) :=
  ⟨fun s H C _ => modifyObj_replace a ha f s H C,
    fun s _ => modifyObj_preserves a ha f s (fun _ => props) fun eq _ _ _ o _ _ hp hi hx hk =>
      ⟨(root eq o).1.trans hp, (root eq o).2.1.trans hi, (root eq o).2.2.1.trans hx, by rw [(root eq o).2.2.2, hk]⟩⟩

private theorem frames_initializeObj {r R} (a : Addr) (ha : a.region ≠ r) (f : Obj → Obj) :
    Frames r R (initializeObj a f : M W Unit) := by
  constructor
  · intro s H C _
    by_cases same : a.region = s.region
    · simpa only [initializeObj, State.put, same, ↓reduceIte] using modifyObj_replace a ha f s H C
    · simp only [initializeObj, State.put, same, ↓reduceIte, Res.put]
  · intro s _
    by_cases same : a.region = s.region
    · simpa only [initializeObj, same, ↓reduceIte] using
        (modifyObj_preserves (r := r) (R := R) a ha f s (fun h => (h same).elim)
          (fun eq active => (active (same.symm.trans (congrArg Addr.region eq))).elim))
    · simpa only [initializeObj, same, ↓reduceIte, Res.Preserves] using Preserves.refl r R s

private theorem modifyObj_accessible {cells A} {s : State W} (hs : Access cells A s)
    (a : Addr) (f : Obj → Obj)
    (edges : ∀ o n, n ∈ (f o).nodes → n ∈ o.nodes ∨ A n) :
    (modifyObj a f s).Accessible cells A (fun _ => True) := by
  refine ⟨trivial, hs.handed, hs.supplied, ?_⟩
  intro node target hn he
  cases he with
  | cell hc hm => exact hs.closed _ _ hn (.cell hc hm)
  | @obj b obj target ho hm =>
    by_cases hba : b = a
    · subst b
      have own :
        ({ s with heap := s.heap.modify a.region (·.modify a.index f) } : State W).objAt a =
          (s.objAt a).map f := by
        simp only [State.objAt, Array.getElem?_modify, ↓reduceIte]
        cases s.heap[a.region]? <;> simp [Array.getElem?_modify]
      rw [own] at ho
      cases old : s.objAt a with
      | none => simp [old] at ho
      | some o =>
        simp only [old, Option.map_some, Option.some.injEq] at ho
        subst obj
        exact (edges o target hm).elim (fun h => hs.closed _ _ hn (.obj old h)) id
    · rw [objAt_modify _ _ _ _ hba] at ho
      exact hs.closed _ _ hn (.obj ho hm)

/-- Raw bookkeeping updates preserve every sealed descriptor. -/
theorem reachFrame_modifyObj {r R cells A} (away : Away r R A) (a : Addr) (ha : A (.obj a))
    (f : Obj → Obj) (edges : ∀ o n, n ∈ (f o).nodes → n ∈ o.nodes ∨ A n)
    (props : W.sealedBy a ≠ none → ∀ o, (f o).propertySnapshot = o.propertySnapshot)
    (root : a = objectProto → ∀ o, (f o).proto = o.proto ∧ (f o).integerView = o.integerView ∧ (f o).proxy = o.proxy ∧ (f o).props = o.props) :
    ReachFrame G r R cells A (fun _ => True) (modifyObj a f : M W Unit) :=
  ReachFrame.of_frames (frames_modifyObj a (away.region _ ha) f props root) fun _ hs _ =>
    modifyObj_accessible hs a f edges

/-- Enqueueing jobs changes only the job queue, which no frame obligation reads. -/
theorem reachFrame_enqueueJobs {r R cells A} (jobs : List Job) :
    ReachFrame G r R cells A (fun _ => True) (enqueueJobs jobs : M W Unit) := by
  refine ⟨fun _ _ _ _ _ => rfl, fun s _ _ => ?_, fun s hs _ => ⟨trivial, ?_⟩⟩
  · exact ⟨rfl, rfl, fun _ _ => rfl, rfl, fun _ h => h, fun _ _ _ => rfl, fun _ _ _ _ h => h, fun _ h => h,
      ⟨rfl, rfl⟩⟩
  · refine ⟨hs.handed, hs.supplied, fun a b ha edge => hs.closed a b ha ?_⟩
    cases edge with
    | obj found member => exact .obj found member
    | cell found member => exact .cell found member

theorem reachFrame_initializeObj {r R cells A} (away : Away r R A) (a : Addr) (ha : A (.obj a))
    (f : Obj → Obj) (edges : ∀ o n, n ∈ (f o).nodes → n ∈ o.nodes ∨ A n) :
    ReachFrame G r R cells A (fun _ => True) (initializeObj a f : M W Unit) := by
  apply ReachFrame.of_frames (frames_initializeObj a (away.region _ ha) f)
  intro s hs _
  by_cases same : a.region = s.region
  · simpa only [initializeObj, same, ↓reduceIte] using modifyObj_accessible hs a f edges
  · exact show Res.Accessible (initializeObj a f s) cells A (fun _ => True) from by
      simp only [initializeObj, same, ↓reduceIte, Res.Accessible]
      exact ⟨trivial, hs⟩

theorem frames_writeObj {r R} (a : Addr) (ha : a.region ≠ r) (f : Obj → Obj) :
    Frames r R (writeObj a f : M W Unit) := by
  constructor
  · intro s H C _
    have guard : (s.put r H C).rootWriteViolation a f = s.rootWriteViolation a f := by
      simp [State.rootWriteViolation, State.objAt_put, ha]
    simp only [writeObj, guard]
    split
    · rfl
    · exact modifyObj_replace a ha (Obj.withWrite f) s H C
  · intro s _
    cases hs : W.sealedBy a with
    | some p => simp [writeObj, hs, violate, Res.Preserves]
    | none =>
      cases allows : s.rootWriteViolation a f with
      | some p => simp [writeObj, hs, allows, violate, Res.Preserves]
      | none =>
        simp only [writeObj, hs, Option.orElse, allows]
        refine modifyObj_preserves a ha (Obj.withWrite f) s (fun _ h => (h hs).elim) ?_
        rintro rfl _ key promise o offered found _ _ _ _
        simpa using State.rootWriteViolation_sound found offered allows

theorem reachFrame_writeObj {r R cells A} (away : Away r R A) (a : Addr) (ha : A (.obj a))
    (f : Obj → Obj) (edges : ∀ o n, n ∈ (f o).nodes → n ∈ o.nodes ∨ A n) :
    ReachFrame G r R cells A (fun _ => True) (writeObj a f : M W Unit) := by
  refine ReachFrame.of_frames (frames_writeObj a (away.region _ ha) f) ?_
  intro s hs _
  unfold writeObj
  split
  · trivial
  · apply modifyObj_accessible hs a _
    intro o n h
    apply edges o n
    unfold Obj.withWrite at h
    split at h
    · exact h
    · simpa only [Obj.nodes, Obj.internalNodes] using h

theorem reachFrame_getForKeyOrder {r R cells A} (away : Away r R A) {a : Addr} (ha : A (.obj a))
    (forInLoop : Bool := false) :
    ReachFrame G r R cells A (fun o => ∀ n ∈ o.nodes, A n) (getForKeyOrder a forInLoop : M W Obj) := by
  unfold getForKeyOrder
  apply (reachFrame_getNonProxyObj away ha).bind
  intro o safe
  split
  · exact reachFrame_unknown r R cells A _ _
  split
  · exact reachFrame_unknown r R cells A _ _
  · exact reachFrame_pure r R cells A o safe

theorem reachFrame_ownKeys {r R cells A} (away : Away r R A) (v : Val) (hv : SafeVal A v) :
    ReachFrame G r R cells A (fun _ => True) (ownKeys v : M W (List PropertyKey)) := by
  cases v <;> try exact reachFrame_unknown r R cells A _ _
  case obj a =>
    exact (reachFrame_getForKeyOrder away (safeVal_obj.1 hv)).bind fun o _ =>
      reachFrame_pure r R cells A o.orderedOwnKeys trivial

/-- The currently proved request family: binding reads and writes, initialization, and own-key enumeration. -/
def Request.bindingOrKeys : Request → Bool
  | .readVar _ | .writeVar _ _ | .initVar _ _ | .keys _ | .stringKeys _ => true
  | _ => false

/-- Actual non-callback requests frame the protected region and retain the capability invariant on every outcome. -/
theorem perform_bindingOrKeys {r R cells A} (away : Away r R A) (call : Call W)
    (construct : Val → List Val → M W Val) (code : Nat) (req : Request)
    (hreq : req.bindingOrKeys = true) :
    ReachFrame G r R cells A (fun _ => True) (perform call construct code cells req) := by
  cases req <;> simp only [Request.bindingOrKeys, Bool.false_eq_true] at hreq
  case readVar i =>
    exact
      (reachFrame_opaqueCell r R cells A i).bind fun a ha =>
        (reachFrame_readCell away a ha).bind fun v hv =>
          (reachFrame_toW r R cells A v hv).bind fun w _ =>
            reachFrame_pure r R cells A (Told.value w) trivial
  case writeVar i w =>
    exact
      (reachFrame_opaqueCell r R cells A i).bind fun a ha =>
        (reachFrame_fromW r R cells A w).bind fun v hv =>
          (reachFrame_writeCell away a ha v hv).bind fun _ _ =>
            reachFrame_pure r R cells A (Told.value (.prim .undef)) trivial
  case initVar i w =>
    exact
      (reachFrame_opaqueCell r R cells A i).bind fun a ha =>
        (reachFrame_fromW r R cells A w).bind fun v hv =>
          (reachFrame_setCell away a ha v hv).bind fun _ _ =>
            reachFrame_pure r R cells A (Told.value (.prim .undef)) trivial
  case stringKeys w =>
    exact (reachFrame_fromW r R cells A w).bind fun v hv =>
      (reachFrame_ownKeys away v hv).bind fun ks _ =>
        reachFrame_pure r R cells A (Told.keys (ks.filterMap PropertyKey.string?)) trivial
  case keys w =>
    apply (reachFrame_fromW r R cells A w).bind
    intro v hv
    apply (reachFrame_ownKeys away v hv).bind
    intro ks _
    split
    · exact reachFrame_pure r R cells A (Told.keys _) trivial
    · exact reachFrame_unknown r R cells A _ _

/-- A read can publish an object handle, initialization can copy that handle into another binding, and a later read
can publish the alias again. The same capability envelope covers the whole sequence, including failed requests. -/
theorem publish_alias_frame {r R cells A} (away : Away r R A) (call : Call W)
    (construct : Val → List Val → M W Val) (code src dst handle : Nat) :
    ReachFrame G r R cells A (fun _ => True)
      (do
        let _ ← perform call construct code cells (.readVar src)
        let _ ← perform call construct code cells (.initVar dst (.handle handle))
        perform call construct code cells (.readVar dst)) :=
  (perform_bindingOrKeys away call construct code (.readVar src) rfl).bind fun _ _ =>
    (perform_bindingOrKeys away call construct code (.initVar dst (.handle handle)) rfl).bind
      fun _ _ => perform_bindingOrKeys away call construct code (.readVar dst) rfl

private theorem reachFrame_talk (r R cells A) (told : Told) :
    ReachFrame G r R cells A (fun req => ∃ state, (W.talk told state).1 = req)
      (talk told : M W Request) := by
  apply ReachFrame.of_frames (frames_talk r R told)
  intro s hs hr
  exact ⟨⟨s.world.state, rfl⟩, hs.world _ hs.handed⟩

private theorem reachFrame_toldOf (r R cells A) (result : Except Val Told)
    (safe :
      match result with
      | .ok _ => True
      | .error v => SafeVal A v) :
    ReachFrame G r R cells A (fun _ => True) (toldOf result : M W Told) := by
  cases result with
  | ok t => exact reachFrame_pure r R cells A t trivial
  | error v =>
    exact
      (reachFrame_toW r R cells A v safe).bind fun w _ =>
        reachFrame_pure r R cells A (Told.threw w) trivial

/-- One host interaction, independent of the runner. A throwing request
can publish the exception to the host before the next interaction. -/
theorem conversationStep_reachFrame {r R cells A} {request : Request → M W Told}
    {next : Told → M W Val} (told : Told)
    (requests : ∀ req, (∃ msg state, (W.talk msg state).1 = req) →
      ReachFrame G r R cells A (fun _ => True) (request req))
    (resume : ∀ reply, ReachFrame G r R cells A (SafeVal A) (next reply)) :
    ReachFrame G r R cells A (SafeVal A)
      (conversationStep (fun run => run) attempt request next told) := by
  apply (reachFrame_talk r R cells A told).bind
  intro req ⟨state, issued⟩
  cases req with
  | done v => exact reachFrame_fromW r R cells A v
  | throw v =>
    exact
      (reachFrame_fromW r R cells A v).bind fun value safe =>
        ReachFrame.of_frames (frames_throwVal r R value) fun _ hs _ => ⟨safe, hs⟩
  | unknown why => exact ReachFrame.of_frames (frames_worldUnknown r R why) fun _ hs _ => hs
  | _ =>
    apply ReachFrame.request (requests _ ⟨told, state, issued⟩)
    intro result safe
    exact
      (reachFrame_toldOf r R cells A result (by cases result <;> exact safe)).bind fun next _ =>
        resume next

def CallFramed (G : Nat → Prop) (r : Nat) (R : Addr → Prop) (cells : List (Option Addr)) (A : HeapNode → Prop)
    (call : Call W) : Prop :=
  ∀ f this args,
    SafeVal A f →
      SafeVal A this →
      (∀ arg ∈ args, SafeVal A arg) → ReachFrame G r R cells A (SafeVal A) (call f this args)

/-- Invoke a reachable callable with a reachable receiver and arguments. -/
theorem perform_call {r R cells A} (call : Call W) (construct : Val → List Val → M W Val) (code)
    (hf : CallFramed G r R cells A call) (f this : WVal) (args : List WVal) :
    ReachFrame G r R cells A (fun _ => True)
      (perform call construct code cells (.call f this args)) :=
  (reachFrame_fromW r R cells A f).bind fun callee hc =>
    (reachFrame_fromW r R cells A this).bind fun receiver hr =>
      (reachFrame_fromWList r R cells A args).bind fun vs hv =>
        (hf callee receiver vs hc hr hv).bind fun v safe =>
          (reachFrame_toW r R cells A v safe).bind fun w _ =>
            reachFrame_pure r R cells A (Told.value w) trivial

/-- Invoke a reachable constructor with reachable arguments. -/
theorem perform_construct {r R cells A} (call : Call W) (construct : Val → List Val → M W Val)
    (code)
    (hf :
      ∀ f args,
        SafeVal A f →
          (∀ arg ∈ args, SafeVal A arg) → ReachFrame G r R cells A (SafeVal A) (construct f args))
    (f : WVal) (args : List WVal) :
    ReachFrame G r R cells A (fun _ => True)
      (perform call construct code cells (.construct f args)) :=
  (reachFrame_fromW r R cells A f).bind fun callee hc =>
    (reachFrame_fromWList r R cells A args).bind fun vs hv =>
      (hf callee vs hc hv).bind fun v safe =>
        (reachFrame_toW r R cells A v safe).bind fun w _ =>
          reachFrame_pure r R cells A (Told.value w) trivial

private theorem unop_nodes (s : State W) (op : UnOp) (a v : Val) (h : unop s op a = .ok v) :
    v.nodes = [] := by
  cases op <;> simp only [unop, Functor.map, Except.map, pure, Except.pure] at h
  all_goals
    repeat' (split at h)
    all_goals cases h <;> rfl

theorem reachFrame_unop {r R cells A} (away : Away r R A) (op : UnOp) (v : Val)
    (safe : SafeVal A v) :
    ReachFrame G r R cells A (SafeVal A)
      (do
        lift (unop (← getState) op v) : M W Val) := by
  constructor
  · intro s H C _ _
    have same : unop (s.put r H C) op v = unop s op v := by
      cases op <;> try rfl
      cases v <;> try rfl
      case obj a =>
        have outside : a.region ≠ r := away.region _ (safeVal_obj.1 safe)
        simp [unop, typeOf, isCallable, State.objAt_put, outside]
        rfl
    simp only [M.bind_apply, getState]
    rw [same]
    cases unop s op v with
    | ok value => rfl
    | error why => cases why <;> rfl
  · intro s _ _
    simp only [M.bind_apply, getState]
    cases unop s op v with
    | ok value => exact Preserves.refl r R s
    | error why => cases why <;> exact Preserves.refl r R s
  · intro s hs _
    simp only [M.bind_apply, getState]
    cases h : unop s op v with
    | ok value =>
      exact
        ⟨(fun node edge => by
            rw [unop_nodes s op v value h] at edge; cases edge),
          hs⟩
    | error why =>
      cases why with
      | error kind message => exact ⟨(fun _ hn => by cases hn), hs⟩
      | unknown why => exact hs

end CoreJS

end
