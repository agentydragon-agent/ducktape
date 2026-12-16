module

public import EsmSplit.CoreJS.MachineExtentProperty

public section

/-! A property operation can write through aliases, allocate a native error
or run a setter. The extent law constrains only the number of regions, even
when a later descriptor check rejects a change or a callback throws. -/

namespace CoreJS.Machine.Extent

variable {W : World}

theorem writeObj (a : Addr) (update : Obj → Obj) : Extent (CoreJS.writeObj a update : M W Unit) := by
  intro s
  unfold CoreJS.writeObj
  split
  · exact trivial
  · exact modifyObj a (Obj.withWrite update) s

theorem writeVar (env : Env) (name : Name) (value : Val) :
    Extent (CoreJS.writeVar env name value : M W Unit) := by
  unfold CoreJS.writeVar
  repeat' extent_step

/-- [OrdinaryDefineOwnProperty](https://tc39.es/ecma262/#sec-ordinarydefineownproperty)
with CoreJS's array and typed-array guards. The caller chooses the effect
of rejection independently of the effect of installing a descriptor. -/
theorem defineOwnWith {α : Type} (a : Addr) (key : PropertyKey) (desc : Desc)
    {reject : String → M W α} {commit : (Obj → Obj) → M W α}
    (rejects : ∀ why, Extent (reject why)) (commits : ∀ update, Extent (commit update)) :
    Extent (CoreJS.defineOwnWith a key desc reject commit) := by
  unfold CoreJS.defineOwnWith
  repeat' first
    | with_reducible exact rejects _
    | with_reducible exact commits _
    | extent_step

theorem defineOwn (a : Addr) (key : PropertyKey) (desc : Desc) :
    Extent (CoreJS.defineOwn a key desc : M W Unit) := by
  unfold CoreJS.defineOwn
  exact defineOwnWith a key desc (throwErr .type) (writeObj a)

theorem createData (a : Addr) (key : PropertyKey) (value : Val) :
    Extent (CoreJS.createData a key value : M W Unit) := by
  unfold CoreJS.createData
  exact defineOwn _ _ _

theorem deleteProp (base key : Val) : Extent (CoreJS.deleteProp base key : M W Val) := by
  unfold CoreJS.deleteProp
  repeat' first
    | with_reducible exact toKey _
    | with_reducible exact writeObj _ _
    | extent_step

theorem writeHostProperty (owner key : String) (value : HostWrite) :
    Extent (CoreJS.writeHostProperty owner key value : M W Val) := by
  unfold CoreJS.writeHostProperty
  apply worldAnswer
  intro reply
  cases reply <;> exact fun _ => ⟨rfl, rfl⟩

theorem setHostProperty (owner key : String) (value : Val) :
    Extent (CoreJS.setHostProperty owner key value : M W Unit) := by
  have hand (v : Val) : Extent (toW v : M W WVal) := ofFrames fun r => frames_toW r _ _
  unfold CoreJS.setHostProperty
  repeat' first
    | with_reducible exact hand _
    | with_reducible exact writeHostProperty _ _ _
    | extent_step

private theorem defineOwnForSet (a : Addr) (key : PropertyKey) (desc : Desc) :
    Extent (CoreJS.defineOwnForSet a key desc : M W SetOutcome) := by
  unfold CoreJS.defineOwnForSet
  exact defineOwnWith a key desc (fun _ => pure _) fun update =>
    (writeObj a update).bind fun _ => pure _

private theorem defineOnReceiver (existing : Option Property) (key : PropertyKey) (value : Val)
    {define : Desc → M W SetOutcome} (defines : ∀ d, Extent (define d)) :
    Extent (ordinarySetWithOwnDescriptorReceiver existing key value define) := by
  unfold ordinarySetWithOwnDescriptorReceiver
  repeat' first | with_reducible exact defines _ | extent_step

private theorem setOnReceiverOutcome (receiver : Val) (key : PropertyKey) (value : Val) :
    Extent (CoreJS.setOnReceiverOutcome receiver key value : M W SetOutcome) := by
  unfold CoreJS.setOnReceiverOutcome
  repeat' first
    | with_reducible exact defineOnReceiver _ _ _ (defineOwnForSet _ _)
    | extent_step

private theorem proxyCheckSet (target : Addr) (key : PropertyKey) (value : Val) :
    Extent (CoreJS.proxyCheckSet target key value : M W Unit) := by
  unfold CoreJS.proxyCheckSet
  repeat' first
    | with_reducible exact readOwnProperty _ _
    | with_reducible exact descriptorDisplay _
    | extent_step

theorem getForKeyOrder (a : Addr) (forInLoop : Bool) :
    Extent (CoreJS.getForKeyOrder a forInLoop : M W Obj) := by
  unfold CoreJS.getForKeyOrder
  repeat' extent_step

theorem ownKeys (source : Val) : Extent (CoreJS.ownKeys source : M W (List PropertyKey)) := by
  unfold CoreJS.ownKeys
  repeat' first | with_reducible exact getForKeyOrder _ _ | extent_step

theorem forInList {α β : Type} (xs : List α) (initial : β) {body : α → β → M W (ForInStep β)}
    (each : ∀ x acc, Extent (body x acc)) : Extent (forIn xs initial body) := by
  induction xs generalizing initial with
  | nil => exact pure _
  | cons x xs ih =>
    rw [List.forIn_cons]
    refine (each x initial).bind ?_
    intro step
    cases step <;> first | exact pure _ | exact ih _

variable {call : Call W} (calls : ∀ f receiver args, Extent (call f receiver args))

include calls

/-- [OrdinarySetWithOwnDescriptor](https://tc39.es/ecma262/#sec-ordinarysetwithowndescriptor)
can reach a Proxy receiver. The two trap lookups can both mutate the
target. CoreJS forwards absent methods and stops on custom descriptor traps. -/
private theorem setOnReceiverWithOutcome (receiver : Val) (key : PropertyKey) (value : Val) :
    Extent (CoreJS.setOnReceiverWithOutcome call receiver key value) := by
  unfold CoreJS.setOnReceiverWithOutcome
  repeat' first
    | with_reducible exact inspectProxy _
    | with_reducible exact setOnReceiverOutcome _ _ _
    | with_reducible exact getFrom calls _ _ _
    | with_reducible exact readOwnProperty _ _
    | with_reducible refine defineOnReceiver _ _ _ (fun _ => ?_)
    | with_reducible exact defineOwnForSet _ _ _
    | extent_step

private theorem ordinarySetOutcomes (a : Addr) (receiver : Val) (key : PropertyKey) (value : Val) :
    Extent (ordinarySetOutcome call a receiver key value) ∧
    Extent (ordinarySetWithOutcome call a receiver key value) := by
  have missing (addr : Addr) (k : PropertyKey) :
      Extent (inspectMissingIntegerIndex addr k : M W (Option Addr)) := fun _ => ⟨rfl, rfl⟩
  unfold ordinarySetOutcome ordinarySetWithOutcome
  constructor <;> repeat' first
    | with_reducible exact lookupProp _ _
    | with_reducible exact calls _ _ _
    | with_reducible exact missing _ _
    | with_reducible exact setOnReceiverOutcome _ _ _
    | with_reducible exact setOnReceiverWithOutcome calls _ _ _
    | extent_step

/-- [Proxy [[Set]]](https://tc39.es/ecma262/#sec-proxy-object-internal-methods-and-internal-slots-set-p-v-receiver)
can forward to another target with the same receiver. A truthy trap result
triggers an invariant check on the state left by the trap. -/
theorem setFromWithOutcomeFuel (fuel : Nat) (a : Addr) (receiver : Val) (key : PropertyKey)
    (value : Val) : Extent (CoreJS.setFromWithOutcomeFuel fuel call a receiver key value) := by
  induction fuel generalizing a <;> unfold CoreJS.setFromWithOutcomeFuel
  all_goals
    refine (inspectProxyLookup a key).bind ?_
    rintro (_ | proxy)
    · refine (inspectProxy receiver).bind ?_
      rintro (_ | _)
      · exact (ordinarySetOutcomes calls _ _ _ _).1
      · exact (ordinarySetOutcomes calls _ _ _ _).2
  · exact unknown _
  · rename_i depth ih
    repeat' first
      | with_reducible exact getFrom calls _ _ _
      | with_reducible exact calls _ _ _
      | with_reducible exact ih _
      | with_reducible exact proxyCheckSet _ _ _
      | extent_step

theorem setFromWithOutcome (a : Addr) (receiver : Val) (key : PropertyKey) (value : Val) :
    Extent (CoreJS.setFromWithOutcome call a receiver key value) :=
  setFromWithOutcomeFuel calls proxySetDispatchLimit a receiver key value

theorem setFromWithResult (a : Addr) (receiver : Val) (key : PropertyKey) (value : Val) :
    Extent (CoreJS.setFromWithResult call a receiver key value) := by
  unfold CoreJS.setFromWithResult
  exact (setFromWithOutcome calls a receiver key value).bind fun _ => pure _

theorem setFromWith (a : Addr) (receiver : Val) (key : PropertyKey) (value : Val) :
    Extent (CoreJS.setFromWith call a receiver key value) := by
  unfold CoreJS.setFromWith setFromWithFuel
  refine (setFromWithOutcome calls a receiver key value).bind ?_
  intro result
  cases result <;> first | exact pure _ | exact throwErr _ _

theorem setProp (base key value : Val) : Extent (CoreJS.setProp call base key value) := by
  unfold CoreJS.setProp
  repeat' first
    | with_reducible exact toKey _
    | with_reducible exact inspectProxy _
    | with_reducible exact writeHostProperty _ _ _
    | with_reducible exact setHostProperty _ _ _
    | with_reducible exact setFromWith calls _ _ _ _
    | extent_step

/-- [PutValue](https://tc39.es/ecma262/#sec-putvalue) in strict code.
A changed super base can stop the run before the setter is reached. -/
theorem putRef (env : Env) (ref : Ref) (value : Val) :
    Extent (CoreJS.putRef call env ref value) := by
  unfold CoreJS.putRef
  repeat' first
    | with_reducible exact writeVar _ _ _
    | with_reducible exact toKey _
    | with_reducible exact setProp calls _ _ _
    | with_reducible exact setFromWith calls _ _ _ _
    | extent_step

/-- [Reflect.set](https://tc39.es/ecma262/#sec-reflect.set) returns a
Boolean for normal rejection. The machine still propagates a trap throw. -/
theorem reflectedSetWith (args : List Val) :
    Extent (CoreJS.reflectedSetWith (fun run => run) call args) := by
  dsimp only [CoreJS.reflectedSetWith]
  repeat' first
    | with_reducible exact toKey _
    | with_reducible exact setFromWithResult calls _ _ _ _
    | extent_step

theorem reflectedGetWith (args : List Val) :
    Extent (CoreJS.reflectedGetWith (fun run => run) call args) := by
  dsimp only [CoreJS.reflectedGetWith]
  repeat' first
    | with_reducible exact toKey _
    | with_reducible exact getFromWithFuel calls _ _ _ _
    | extent_step

private theorem readProxyKeys (source : Addr) (count index : Nat) :
    Extent (CoreJS.readProxyKeys call source count index) := by
  induction count generalizing index with
  | zero => exact pure _
  | succ count ih =>
    unfold CoreJS.readProxyKeys
    repeat' first
      | with_reducible exact getFrom calls _ _ _
      | with_reducible exact toKey _
      | with_reducible exact ih _
      | extent_step

private theorem activeProxyKeys (target : Addr) (result : Val) :
    Extent (CoreJS.activeProxyKeys call target result) := by
  have require (what : String) (v : Val) : Extent (requireObj what v : M W Addr) := by
    unfold requireObj
    repeat' extent_step
  unfold CoreJS.activeProxyKeys
  repeat' first
    | with_reducible exact require _ _
    | with_reducible exact getFrom calls _ _ _
    | with_reducible exact readProxyKeys calls _ _ _
    | extent_step

/-- [Proxy [[OwnPropertyKeys]]](https://tc39.es/ecma262/#sec-proxy-object-internal-methods-and-internal-slots-ownpropertykeys)
can reenter during trap lookup, invocation and array-like result reads.
The modeled key count limit and target checks can stop the operation. -/
theorem proxyOwnKeys (proxy : ProxySlots) : Extent (CoreJS.proxyOwnKeys call proxy) := by
  unfold CoreJS.proxyOwnKeys
  repeat' first
    | with_reducible exact getFrom calls _ _ _
    | with_reducible exact ownKeys _
    | with_reducible exact calls _ _ _
    | with_reducible exact activeProxyKeys calls _ _
    | extent_step

theorem copySpreadKeys (target source : Addr) (keys : List PropertyKey) :
    Extent (CoreJS.copySpreadKeys call target source keys) := by
  induction keys with
  | nil => exact pure _
  | cons key rest ih =>
    unfold CoreJS.copySpreadKeys
    repeat' first
      | with_reducible exact readOwnProperty _ _
      | with_reducible exact getFrom calls _ _ _
      | with_reducible exact createData _ _ _
      | with_reducible exact ih
      | extent_step

/-- [CopyDataProperties](https://tc39.es/ecma262/#sec-copydataproperties)
takes a key snapshot. Each getter can alter the descriptors still to be
read, even when source and target alias. -/
theorem copySpread (target : Addr) (excluded : List Name) (source : Val) :
    Extent (CoreJS.copySpread call target excluded source) := by
  cases source <;> simp only [CoreJS.copySpread]
  case obj a =>
    exact (ownKeys (.obj a)).bind fun _ => copySpreadKeys calls _ _ _
  case str s =>
    refine bind (forInList _ _ ?_) (fun _ => pure ())
    rintro ⟨unit, i⟩ _
    exact (createData _ _ _).bind fun _ => pure _
  all_goals extent_step

end CoreJS.Machine.Extent
