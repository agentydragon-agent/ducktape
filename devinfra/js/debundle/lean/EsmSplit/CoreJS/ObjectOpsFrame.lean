module

public import EsmSplit.CoreJS.Request.Property

public section

namespace CoreJS

variable {W : World}

theorem descriptorField_safe {A : HeapNode → Prop} {v : Val} (safe : SafeVal A v) :
    ∀ a, a ∈ some v → SafeVal A a := fun _ h => by
  cases h; exact safe

theorem descriptorNone_safe {A : HeapNode → Prop} :
    ∀ a, a ∈ (none : Option Val) → SafeVal A a := fun _ h => by cases h

theorem reachFrame_createData {r R cells A} (away : Away r R A) {a : Addr} (ha : A (.obj a))
    (k : PropertyKey) (v : Val) (safe : SafeVal A v) :
    ReachFrame G r R cells A (fun _ => True) (createData a k v : M W Unit) :=
  reachFrame_defineOwn away ha k _
    ⟨descriptorField_safe safe, descriptorNone_safe, descriptorNone_safe⟩

private theorem reachFrame_copySpreadKeys {r R cells A} (away : Away r R A) (call : Call W)
    (getter :
      ∀ f base args, SafeVal A f → SafeVal A base → (∀ v ∈ args, SafeVal A v) →
        ReachFrame G r R cells A (SafeVal A) (call f base args))
    {target source : Addr} (ht : A (.obj target)) (hs : A (.obj source)) (keys : List PropertyKey) :
    ReachFrame G r R cells A (fun _ => True) (copySpreadKeys call target source keys) := by
  induction keys with
  | nil => exact reachFrame_pure r R cells A () trivial
  | cons key rest ih =>
    unfold copySpreadKeys
    apply (reachFrame_readOwnProperty away hs key).bind
    intro current _
    split
    · apply (reachFrame_getFrom away call getter hs (.obj source) (safeVal_obj.2 hs) key).bind
      intro value safe
      exact (reachFrame_createData away ht key value safe).bind fun _ _ => ih
    · exact ih

/-- [CopyDataProperties](https://tc39.es/ecma262/#sec-copydataproperties)
snapshots keys, then rechecks each own descriptor after earlier getters.
The modeled spread excludes named keys and stops on opaque host sources. -/
theorem reachFrame_copySpread {r R cells A} (away : Away r R A) (call : Call W)
    (getter :
      ∀ f base args, SafeVal A f → SafeVal A base → (∀ v ∈ args, SafeVal A v) →
        ReachFrame G r R cells A (SafeVal A) (call f base args))
    {target : Addr} (ht : A (.obj target)) (excluded : List Name) (source : Val)
    (hs : SafeVal A source) :
    ReachFrame G r R cells A (fun _ => True) (copySpread call target excluded source) := by
  cases source <;> simp only [copySpread]
  case obj a =>
    exact
      (reachFrame_ownKeys away (.obj a) hs).bind fun keys _ =>
        reachFrame_copySpreadKeys away call getter ht (safeVal_obj.1 hs) _
  case str s =>
    apply
      ReachFrame.bind (P := fun _ => True) (Q := fun _ => True) _
        (fun _ _ => reachFrame_pure r R cells A () trivial)
    generalize s.units.zipIdx.filter (fun item => !excluded.contains (toString item.2)) = units
    induction units with
    | nil => exact reachFrame_pure r R cells A () trivial
    | cons c rest ih =>
      simp only [List.forIn_cons]
      apply ReachFrame.bind (P := fun step => step = .yield ())
      · exact
          (reachFrame_createData away ht (toString c.2) (.str (JSString.ofUnits [c.1]))
                (by simp [SafeVal, Val.nodes])).bind
            fun _ _ => reachFrame_pure r R cells A _ rfl
      · intro step h
        subst step
        exact ih
  case host => exact reachFrame_unknown r R cells A _ _
  case error => exact reachFrame_unknown r R cells A _ _
  all_goals exact reachFrame_pure r R cells A () trivial

theorem reachFrame_directProto {r R cells A} (away : Away r R A) {a : Addr}
    (ha : A (.obj a)) (p : Option Addr) (hp : ∀ b ∈ p, A (.obj b)) :
    ReachFrame G r R cells A (fun _ => True)
      (initializeObj a fun o => { o with proto := p } : M W Unit) := by
  refine reachFrame_initializeObj away a ha (fun o => { o with proto := p }) ?_
  intro o node h
  simp only [Obj.nodes, List.mem_append] at h
  rcases h with ((proto | props) | code) | slots
  · obtain ⟨b, hb, rfl⟩ := List.mem_map.mp proto
    exact Or.inr (hp b (Option.mem_toList.mp hb))
  · exact Or.inl (List.mem_append_left _ (List.mem_append_left _ (List.mem_append_right _ props)))
  · exact Or.inl (List.mem_append_left _ (List.mem_append_right _ code))
  · exact Or.inl (List.mem_append_right _ slots)

/-- [MakeMethod](https://tc39.es/ecma262/#sec-makemethod) retains the
home object. For [SetFunctionName](https://tc39.es/ecma262/#sec-setfunctionname)
the model supports strings and well-known symbols. Other symbols stop. -/
theorem reachFrame_makeClassMethod {r R cells A} {env : Env}
    (make : ∀ e, Env.Safe A e → ∀ f name,
      ReachFrame G r R cells A (SafeVal A) (makeFunc e f name : M W Val))
    (safe : Env.Safe A env) (home : Addr) (h : A (.obj home)) (key : PropertyKey)
    (affix : String) (f : Func) :
    ReachFrame G r R cells A (SafeVal A) (makeClassMethod env home key affix f : M W Val) := by
  have available := safe.setHome (some home) (by simpa using h)
  cases key with
  | str name => exact make _ available f (.fixed (affix ++ name))
  | symbol id =>
    cases id with
    | wellKnown sym => exact make _ available f (.fixed (affix ++ s!"[{sym.description}]"))
    | registered | fresh => exact reachFrame_unknown r R cells A _ _

end CoreJS

end
