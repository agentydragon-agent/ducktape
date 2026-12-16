module

public import EsmSplit.CoreJS.MachineExtentProperty

public section

/-! The modeled intrinsics can allocate objects and errors, change descriptors
and update the host's private state. None adds a heap or binding region. -/

namespace CoreJS.Machine.Extent

variable {W : World}

/-- [Object.hasOwn](https://tc39.es/ecma262/#sec-object.hasown) checks for a
nullish receiver before the modeled key conversion and own descriptor lookup. -/
theorem objectHasOwn (receiver key : Val) :
    Extent (CoreJS.objectHasOwn receiver key : M W Val) := by
  unfold CoreJS.objectHasOwn CoreJS.hasOwnProperty
  repeat' first
    | with_reducible exact toKey _
    | with_reducible exact getOwnProperty _ _
    | extent_step

private theorem getForKeyOrder (a : Addr) (loop : Bool) :
    Extent (CoreJS.getForKeyOrder a loop : M W Obj) := by
  unfold CoreJS.getForKeyOrder
  repeat' extent_step

private theorem ownKeys (v : Val) : Extent (CoreJS.ownKeys v : M W (List PropertyKey)) := by
  unfold CoreJS.ownKeys
  repeat' first | with_reducible exact getForKeyOrder _ _ | extent_step

private theorem fromPropertyDescriptor (p : Property) :
    Extent (CoreJS.fromPropertyDescriptor (some p) : M W Val) := by
  have shown : Extent (p.descriptorDisplay : M W Val) := by
    cases p <;> exact fun _ => ⟨rfl, rfl⟩
  rw [CoreJS.fromPropertyDescriptor]
  exact shown.bind fun _ => (alloc _).bind fun _ => pure _

private theorem ownDescriptorEntries {read : PropertyKey → M W (Option Property)}
    (reads : ∀ key, Extent (read key)) (keys : List PropertyKey) :
    Extent (CoreJS.ownDescriptorEntries read keys) := by
  induction keys with
  | nil => exact pure _
  | cons key rest ih =>
    rw [CoreJS.ownDescriptorEntries]
    repeat' first
      | with_reducible exact reads _
      | with_reducible exact fromPropertyDescriptor _
      | with_reducible exact ih
      | extent_step

/-- [Object.getOwnPropertyDescriptors](https://tc39.es/ecma262/#sec-object.getownpropertydescriptors)
takes a key snapshot and allocates descriptors without invoking accessors. -/
theorem getOwnPropertyDescriptors (target : Val) :
    Extent (CoreJS.getOwnPropertyDescriptors target : M W Val) := by
  have strings (s : JSString) (key : PropertyKey) :
      Extent (CoreJS.readStringOwnProperty s key : M W (Option Property)) := by
    unfold CoreJS.readStringOwnProperty
    repeat' extent_step
  unfold CoreJS.getOwnPropertyDescriptors CoreJS.ownDescriptors
  repeat' first
    | with_reducible exact ownKeys _
    | with_reducible exact ownDescriptorEntries (readOwnProperty _) _
    | with_reducible exact ownDescriptorEntries (strings _) _
    | extent_step

theorem constructArray (args : List Val) : Extent (CoreJS.constructArray args : M W Val) := by
  unfold CoreJS.constructArray
  split <;> (try dsimp only) <;> split
  repeat' extent_step

private theorem arrayBrand (depth : Nat) (a : Addr) :
    Extent (CoreJS.arrayBrand depth a : M W Val) := by
  induction depth generalizing a with
  | zero => rw [CoreJS.arrayBrand]; repeat' extent_step
  | succ n ih =>
    rw [CoreJS.arrayBrand]
    repeat' first
      | with_reducible exact inspectProxy _
      | with_reducible exact ih _
      | extent_step

private theorem reflectedOwnKeys (kind : OwnKeyKind) (target : Val) :
    Extent (CoreJS.reflectedOwnKeys kind target : M W Val) := by
  unfold CoreJS.reflectedOwnKeys
  repeat' first
    | with_reducible exact defaultProxyTarget _ _
    | with_reducible exact getForKeyOrder _ _
    | with_reducible exact constructArray _
    | extent_step

private theorem write (a : Addr) (f : Obj → Obj) : Extent (CoreJS.writeObj a f : M W Unit) := by
  intro s
  unfold CoreJS.writeObj
  split
  · trivial
  · exact modifyObj _ _ s

private theorem integrityCall (call : IntegrityCall) (arg : Val) :
    Extent (CoreJS.integrityCall call arg : M W Val) := by
  unfold CoreJS.integrityCall
  repeat' first | with_reducible exact write _ _ | extent_step

private theorem integerViewGetter (key : String) (receiver : Val) :
    Extent (CoreJS.integerViewGetter key receiver : M W Val) := by
  unfold CoreJS.integerViewGetter CoreJS.integerViewBrand
  repeat' first
    | with_reducible refine worldAnswer _ (fun _ => ?_)
    | extent_step

private theorem stringReplace (text search replacement : JSString) :
    Extent (StringReplace.run text search replacement : M W Val) := by
  intro s
  unfold StringReplace.run
  repeat' first | exact ⟨rfl, rfl⟩ | split

private theorem hostCallRemaining (decode : ∀ r, Extent (CoreJS.fromWorld r : M W Val))
    (name : String) (this : Val) (args : List Val) (prepared : Option (Bool × JSString)) :
    Extent (CoreJS.hostCallRemaining name this args prepared : M W Val) := by
  unfold CoreJS.hostCallRemaining CoreJS.regexpWordReplace
  repeat' first
    | with_reducible exact stringReplace _ _ _
    | with_reducible exact integerViewGetter _ _
    | with_reducible exact write _ _
    | with_reducible exact worldAnswer _ decode
    | extent_step

private theorem objectIdentity (arg : Val) : Extent (CoreJS.objectIdentity arg : M W Val) := by
  intro s
  unfold CoreJS.objectIdentity
  split <;> exact ⟨rfl, rfl⟩

private theorem callableToString (this : Val) (args : List Val) :
    Extent (CoreJS.callableToString this args : M W Val) := by
  intro s
  unfold CoreJS.callableToString
  split <;> exact ⟨rfl, rfl⟩

private theorem branch {p : Prop} [Decidable p] {a b : M W Val}
    (yes : Extent a) (no : Extent b) : Extent (if p then a else b) := by
  split <;> assumption

/-- The host boundary needs only the reply decoder's extent law. It does
not require a successful reply or a fixed implementation of any intrinsic. -/
theorem hostCallWith (decode : ∀ r, Extent (CoreJS.fromWorld r : M W Val))
    (name : String) (this : Val) (args : List Val) (prepared : Option (Bool × JSString)) :
    Extent (CoreJS.hostCallWith name this args prepared : M W Val) := by
  unfold CoreJS.hostCallWith
  repeat' with_reducible refine branch ?_ ?_
  repeat' first
    | unfold CoreJS.symbolCreate CoreJS.allocSymbol
    | unfold CoreJS.symbolFor
    | unfold CoreJS.symbolKeyFor
    | unfold CoreJS.arrayIsArray
    | unfold CoreJS.constructRegExp
    | unfold CoreJS.objectCreate CoreJS.requireObj
    | unfold CoreJS.objectFreeze
    | with_reducible exact constructArray _
    | with_reducible exact arrayBrand _ _
    | with_reducible exact objectIdentity _
    | with_reducible exact callableToString _ _
    | with_reducible exact write _ _
    | with_reducible exact integrityCall _ _
    | with_reducible exact reflectedOwnKeys _ _
    | with_reducible exact hostCallRemaining decode _ _ _ _
    | extent_step

end CoreJS.Machine.Extent

end
