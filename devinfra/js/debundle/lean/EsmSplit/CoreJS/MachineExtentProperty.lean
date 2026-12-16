module

public import EsmSplit.CoreJS.MachineExtentHost

public section

/-! The machine supplies the smaller-bound call law for getters and traps.
They may change binding values or descriptors and allocate in existing
regions. Existing cells retain their mutability and any initialization. -/

namespace CoreJS.Machine.Extent

variable {W : World}

theorem toKey (v : Val) : Extent (CoreJS.toKey v : M W PropertyKey) := by
  unfold CoreJS.toKey
  exact lift _

theorem lookupProp (a : Addr) (key : PropertyKey) :
    Extent (CoreJS.lookupProp a key : M W (Option Property)) := by
  intro s
  unfold CoreJS.lookupProp
  repeat' first | exact unchanged rfl rfl | split

theorem inspectProxy (v : Val) : Extent (CoreJS.inspectProxy v : M W (Option ProxySlots)) :=
  fun _ => unchanged rfl rfl

theorem inspectProxyLookup (a : Addr) (key : PropertyKey) :
    Extent (CoreJS.inspectProxyLookup a key : M W (Option ProxySlots)) :=
  fun _ => unchanged rfl rfl

theorem defaultProxyTarget (a : Addr) (method : String) :
    Extent (CoreJS.defaultProxyTarget a method : M W Addr) := by
  unfold CoreJS.defaultProxyTarget
  repeat' first
    | with_reducible exact inspectProxy _
    | with_reducible exact lookupProp _ _
    | extent_step

theorem readOwnProperty (a : Addr) (key : PropertyKey) :
    Extent (CoreJS.readOwnProperty a key : M W (Option Property)) := by
  unfold CoreJS.readOwnProperty
  refine (getNonProxyObj a).bind ?_
  intro o s
  dsimp only
  split <;> exact unchanged rfl rfl

theorem getOwnProperty (a : Addr) (key : PropertyKey) :
    Extent (CoreJS.getOwnProperty a key : M W (Option Property)) := by
  unfold CoreJS.getOwnProperty
  exact (defaultProxyTarget _ _).bind fun target => readOwnProperty target key

theorem descriptorDisplay (p : Property) :
    Extent (p.descriptorDisplay : M W Val) := by
  cases p <;> exact fun _ => unchanged rfl rfl

private theorem proxyCheckGet (target : Addr) (key : PropertyKey) (result : Val) :
    Extent (CoreJS.proxyCheckGet target key result : M W Val) := by
  unfold CoreJS.proxyCheckGet
  repeat' first
    | with_reducible exact readOwnProperty _ _
    | with_reducible exact descriptorDisplay _
    | extent_step

/-- The target descriptor is read in the state left by the trap. Even looking
up a nested Proxy's descriptor method may call back into the machine. -/
private theorem proxyCheckGetWith {read : Addr → Val → PropertyKey → M W Val}
    (reads : ∀ a receiver key, Extent (read a receiver key)) (target : Addr) (key : PropertyKey)
    (result : Val) : Extent (CoreJS.proxyCheckGetWith (fun x => x) read target key result) := by
  unfold CoreJS.proxyCheckGetWith
  repeat' first
    | with_reducible exact inspectProxy _
    | with_reducible exact reads _ _ _
    | with_reducible exact proxyCheckGet _ _ _
    | extent_step

/-- Installing a host reply changes the world's private state. Decoding it
may have its own effects. No reply is required. -/
theorem worldAnswer {α β : Type} (op : HostInteraction α) {decode : α → M W β}
    (decodeExtent : ∀ answer, Extent (decode answer)) : Extent (CoreJS.worldAnswer op decode) := by
  intro s
  unfold CoreJS.worldAnswer
  split
  · rename_i answer state _
    refine Preserved.outcome ?_ (decodeExtent answer { s with world := { s.world with state } })
    exact unchanged rfl rfl
  · exact unchanged rfl rfl

theorem readHostRef (ref : HostRef) : Extent (CoreJS.readHostRef ref : M W Val) := by
  unfold CoreJS.readHostRef
  apply worldAnswer
  rintro (value | value)
  · exact pure _
  · exact fromW value

theorem readObservedRef (ref : HostRef) : Extent (CoreJS.readObservedRef ref : M W Val) := by
  unfold CoreJS.readObservedRef
  repeat' first | with_reducible exact readHostRef _ | extent_step

private theorem symbolMember (key : String) : Extent (CoreJS.symbolMember key : M W Val) := by
  unfold CoreJS.symbolMember
  repeat' first | with_reducible exact readHostRef _ | extent_step

private theorem readIntrinsicPrototype (constructor owner handle : String) (prototype : Addr) :
    Extent (CoreJS.readIntrinsicPrototype constructor owner handle prototype : M W Val) := by
  unfold CoreJS.readIntrinsicPrototype
  repeat' first | with_reducible exact readHostRef _ | extent_step

private theorem readInheritedHostMethod (owner key : String) (expected : Val) :
    Extent (CoreJS.readInheritedHostMethod owner key expected : M W Val) := by
  unfold CoreJS.readInheritedHostMethod inheritedFunctionMethodIntact
  repeat' first | with_reducible exact readObservedRef _ | extent_step

theorem hostMember (owner key : String) : Extent (CoreJS.hostMember owner key : M W Val) := by
  unfold CoreJS.hostMember
  repeat' first
    | with_reducible exact readObservedRef _
    | with_reducible exact symbolMember _
    | with_reducible exact readIntrinsicPrototype _ _ _ _
    | with_reducible exact readInheritedHostMethod _ _ _
    | extent_step

theorem hasProp (key base : Val) : Extent (CoreJS.hasProp key base : M W Val) := by
  have observed (owner name : String) : Extent (observeHostIn owner name : M W Val) :=
    worldAnswer _ (fun _ => pure _)
  have symbol (owner : String) (k : PropertyKey) : Extent (hasHostSymbol owner k : M W Val) := by
    intro s
    unfold hasHostSymbol
    split <;> exact unchanged rfl rfl
  unfold CoreJS.hasProp
  repeat' first
    | with_reducible exact toKey _
    | with_reducible exact lookupProp _ _
    | with_reducible exact observed _ _
    | with_reducible exact symbol _ _
    | extent_step

variable {call : Call W} (calls : ∀ f receiver args, Extent (call f receiver args))

include calls

/-- [OrdinaryGet](https://tc39.es/ecma262/#sec-ordinaryget) can invoke an
inherited getter with a receiver distinct from the lookup object. -/
theorem getOrdinaryFromWith (a : Addr) (receiver : Val) (key : PropertyKey) :
    Extent (CoreJS.getOrdinaryFromWith (fun x => x) call a receiver key) := by
  unfold CoreJS.getOrdinaryFromWith
  repeat' first
    | with_reducible exact lookupProp _ _
    | with_reducible exact calls _ _ _
    | extent_step

/-- [Proxy [[Get]]](https://tc39.es/ecma262/#sec-proxy-object-internal-methods-and-internal-slots-get-p-receiver)
uses the smaller dispatch bound for handler lookup, forwarding and invariant
checks. Exhausting that bound still preserves the region counts. -/
theorem getFromWithFuel (depth : Nat) (a : Addr) (receiver : Val) (key : PropertyKey) :
    Extent (CoreJS.getFromWithFuel (fun x => x) call depth a receiver key) := by
  induction depth generalizing a receiver key with
  | zero =>
    unfold CoreJS.getFromWithFuel
    refine (inspectProxyLookup a key).bind ?_
    rintro (_ | _)
    · exact getOrdinaryFromWith calls _ _ _
    · exact unknown _
  | succ depth ih =>
    unfold CoreJS.getFromWithFuel getFromStep
    repeat' first
      | with_reducible exact inspectProxyLookup _ _
      | with_reducible exact getOrdinaryFromWith calls _ _ _
      | with_reducible exact ih _ _ _
      | with_reducible exact calls _ _ _
      | with_reducible exact proxyCheckGetWith ih _ _ _
      | extent_step

theorem getFrom (a : Addr) (receiver : Val) (key : PropertyKey) :
    Extent (CoreJS.getFrom call a receiver key) :=
  getFromWithFuel calls proxyGetDispatchLimit a receiver key

private theorem protoProp (owner : String) (names : List String) (base : Val) (key : PropertyKey) :
    Extent (CoreJS.protoPropWith (fun x => x) call owner names base key) := by
  unfold CoreJS.protoPropWith
  repeat' first | with_reducible exact getFromWithFuel calls _ _ _ _ | extent_step

theorem getProp (base key : Val) : Extent (CoreJS.getProp call base key) := by
  unfold CoreJS.getProp getPropWith
  repeat' first
    | with_reducible exact toKey _
    | with_reducible exact getFromWithFuel calls _ _ _ _
    | with_reducible exact protoProp calls _ _ _ _
    | with_reducible exact hostMember _ _
    | extent_step

/-- [MakeSuperPropertyReference](https://tc39.es/ecma262/#sec-makesuperpropertyreference)
selects the current prototype of the home object. The getter receives the
original receiver. -/
theorem getSuperProp (home : Option Addr) (receiver key : Val) :
    Extent (CoreJS.getSuperProp call home receiver key) := by
  unfold CoreJS.getSuperProp
  repeat' first
    | with_reducible exact toKey _
    | with_reducible exact getFrom calls _ _ _
    | extent_step

/-- [GetValue](https://tc39.es/ecma262/#sec-getvalue) uses the base saved
in a super reference. A lexical reference can throw on a TDZ read. -/
theorem getRef (env : Env) (ref : Ref) : Extent (CoreJS.getRef call env ref) := by
  unfold CoreJS.getRef
  repeat' first
    | with_reducible exact readVar _ _
    | with_reducible exact toKey _
    | with_reducible exact getProp calls _ _
    | with_reducible exact getFrom calls _ _ _
    | extent_step

end CoreJS.Machine.Extent
