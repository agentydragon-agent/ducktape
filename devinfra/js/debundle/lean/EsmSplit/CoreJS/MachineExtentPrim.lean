module

public import EsmSplit.CoreJS.MachineExtentProperty

public section

namespace CoreJS.Machine.Extent

variable {W : World} {call : Call W}

private theorem requireObject (what : String) (v : Val) :
    Extent (requireObj what v : M W Addr) := by
  cases v <;> exact fun _ => ⟨rfl, rfl⟩

private theorem traverse {α β : Type} {f : α → M W β}
    (xs : List α) (each : ∀ x, Extent (f x)) : Extent (xs.mapM f) := by
  induction xs with
  | nil => exact pure []
  | cons x xs ih =>
    rw [List.mapM_cons]
    repeat' first | exact each x | exact ih | extent_step

/-- [SortIndexedProperties](https://tc39.es/ecma262/#sec-sortindexedproperties).
The supported sort plans read dense own data from the snapshot. Each
write runs on the state left by its predecessors and can fail. -/
private theorem writeOrder
    (sets : ∀ v k x, Extent (setOnReceiver v k x : M W Unit))
    (v : Val) (o : Obj) (order : List Nat) :
    Extent (writeArraySortOrder v o order : M W Unit) := by
  unfold writeArraySortOrder
  refine bind (traverse _ ?_) (fun _ => pure _)
  rintro ⟨_, _⟩
  unfold writeArraySortItem
  repeat' first | with_reducible exact sets _ _ _ | extent_step

private theorem stringKeys (o : Obj) (key : String) (indices : List Nat) :
    Extent (indices.mapM (arraySortKey o key) : M W (List JSString)) := by
  apply traverse
  intro i
  unfold arraySortKey
  repeat' extent_step

private theorem numericKeys (o : Obj) (key : String) (indices : List Nat) :
    Extent (indices.mapM (arrayNumericSortKey o key) : M W (List Float)) := by
  apply traverse
  intro i
  unfold arrayNumericSortKey
  repeat' extent_step

/-- The lower-level operations needed by primitive dispatch. These are
preservation laws for the given world, not assumptions about host replies. -/
structure PrimOps (W : World) : Prop where
  write : ∀ a f, Extent (CoreJS.writeObj a f : M W Unit)
  keys : ∀ v, Extent (CoreJS.ownKeys v : M W (List PropertyKey))
  define : ∀ {α : Type} (a : Addr) (key : PropertyKey) (desc : Desc)
    {reject : String → M W α} {commit : (Obj → Obj) → M W α},
    (∀ why, Extent (reject why)) → (∀ f, Extent (commit f)) →
    Extent (CoreJS.defineOwnWith a key desc reject commit)
  setOutcome : ∀ v k x, Extent (CoreJS.setOnReceiverOutcome v k x : M W SetOutcome)
  mapValues : ∀ v, Extent (CoreJS.mapValues v : M W Val)
  arrayValues : ∀ v, Extent (CoreJS.arrayValues v : M W Val)
  next : ∀ b v, Extent (CoreJS.valueIteratorNext b v : M W Val)

private theorem PrimOps.set (ops : PrimOps W) (v : Val) (k : PropertyKey) (x : Val) :
    Extent (setOnReceiver v k x : M W Unit) := by
  unfold setOnReceiver
  refine (ops.setOutcome v k x).bind ?_
  intro result
  cases result <;> exact fun _ => ⟨rfl, rfl⟩

private theorem collectOwn (v : Val) (k : PropertyKey) :
    Extent (definePropertiesOwnProperty v k : M W (Option Property)) := by
  unfold definePropertiesOwnProperty
  repeat' first | with_reducible exact readOwnProperty _ _ | extent_step

private theorem writeAll (ops : PrimOps W) (target : Addr) (ds : List (PropertyKey × Desc)) :
    Extent (defineCollectedProperties target ds : M W Unit) := by
  induction ds with
  | nil => exact pure ()
  | cons pair ds ih =>
    obtain ⟨key, desc⟩ := pair
    rw [defineCollectedProperties]
    exact bind (ops.define _ _ _ (fun _ => raiseNative _ _) (ops.write _)) (fun _ => ih)

variable (calls : ∀ f receiver args, Extent (call f receiver args))

include calls

/-- [ToPropertyDescriptor](https://tc39.es/ecma262/#sec-topropertydescriptor)
may invoke inherited getters before validating the combination of fields. -/
theorem toDesc (v : Val) : Extent (CoreJS.toDesc call v) := by
  unfold CoreJS.toDesc descriptorInput
  repeat' first
    | with_reducible exact requireObject _ _
    | with_reducible exact lookupProp _ _
    | with_reducible exact getProp calls _ _
    | extent_step

private theorem collect (source : Val) (keys : List PropertyKey) :
    Extent (collectDefineProperties call source keys) := by
  induction keys with
  | nil => exact pure _
  | cons k ks ih =>
    rw [collectDefineProperties]
    repeat' first
      | with_reducible exact collectOwn _ _
      | with_reducible exact getProp calls _ _
      | with_reducible exact toDesc calls _
      | with_reducible exact ih
      | extent_step

/-- [ObjectDefineProperties](https://tc39.es/ecma262/#sec-objectdefineproperties)
collects descriptors before the first write. A later write may still throw. -/
theorem objectDefineProperties (ops : PrimOps W) (args : List Val) :
    Extent (CoreJS.objectDefineProperties call args) := by
  unfold CoreJS.objectDefineProperties definitionTarget definePropertiesKeys
  repeat' first
    | with_reducible exact requireObject _ _
    | with_reducible exact ops.keys _
    | with_reducible exact collect calls _ _
    | with_reducible exact writeAll ops _ _
    | extent_step

theorem defineProperty (ops : PrimOps W) (reflect : Bool) (args : List Val) :
    Extent (CoreJS.defineProperty call reflect args) := by
  unfold CoreJS.defineProperty definitionTarget
  repeat' first
    | with_reducible exact requireObject _ _
    | with_reducible exact toKey _
    | with_reducible exact toDesc calls _
    | with_reducible refine ops.define _ _ _ (fun _ => ?_) (fun _ => ?_)
    | with_reducible exact ops.write _ _
    | extent_step

omit calls in
private theorem walk (a : Addr) (parent : Option Addr) :
    Extent (walkPrototype a parent : M W Bool) := by
  intro s
  unfold walkPrototype
  split <;> exact ⟨rfl, rfl⟩

private theorem instanceOfOp (value ctor : Val) : Extent (instanceOf call value ctor) := by
  unfold instanceOf ordinaryInstance chainContains
  repeat' first
    | with_reducible exact requireObject _ _
    | with_reducible exact getProp calls _ _
    | with_reducible exact walk _ _
    | with_reducible exact calls _ _ _
    | extent_step

private theorem privateAccess (ops : PrimOps W) (op : PrivateOp) (table receiver v setter : Val) :
    Extent (privateSlot call op table receiver v setter) := by
  unfold privateSlot CoreJS.defineOwn
  repeat' first
    | with_reducible exact requireObject _ _
    | with_reducible exact lookupProp _ _
    | with_reducible exact calls _ _ _
    | with_reducible refine ops.define _ _ _ (fun _ => ?_) (ops.write _)
    | extent_step

private theorem flags (v : Val) (keys : List (String × String)) :
    Extent (regexpFlags call v keys) := by
  induction keys with
  | nil => exact pure _
  | cons pair keys ih =>
    obtain ⟨_, _⟩ := pair
    rw [regexpFlags]
    repeat' first
      | with_reducible exact getProp calls _ _
      | with_reducible exact ih
      | extent_step

private theorem regexp (g : RegExpGetter) (v : Val) : Extent (readRegExp call g v) := by
  unfold readRegExp regexpSlot
  repeat' first
    | with_reducible exact requireObject _ _
    | with_reducible exact flags calls _ _
    | extent_step

private theorem splitString (v sep limit : Val) : Extent (stringSplit call v sep limit) := by
  have fields (xs : List JSString) : Extent (splitFields xs limit : M W Val) := by
    unfold splitFields
    cases limit <;> unfold stringSplitLimit <;> repeat' extent_step
  unfold stringSplit splitRegExp
  repeat' first
    | with_reducible exact fields _
    | with_reducible exact getProp calls _ _
    | with_reducible exact calls _ _ _
    | extent_step

private theorem spreadable (v : Val) : Extent (concatSpreadable call v) := by
  have brand (n : Nat) (a : Addr) : Extent (arrayBrand n a : M W Val) := by
    induction n generalizing a with
    | zero => rw [arrayBrand]; repeat' extent_step
    | succ n ih =>
      rw [arrayBrand]
      repeat' first
        | with_reducible exact inspectProxy _
        | with_reducible exact ih _
        | extent_step
  cases v <;> simp only [concatSpreadable, arrayIsArray]
  all_goals repeat' first
    | with_reducible exact getProp calls _ _
    | with_reducible exact brand _ _
    | extent_step

omit calls

private theorem levels (watch : Bool) (v : Val) :
    Extent (forInBaseLevels watch v : M W (List ForInLevel)) := by
  have loop (n : Nat) (a : Addr) : Extent (forInLevels watch n a : M W (List ForInLevel)) := by
    induction n generalizing a with
    | zero => exact unknown _
    | succ n ih =>
      rw [forInLevels]
      unfold getForKeyOrder startForInWatch
      repeat' first | with_reducible exact ih _ | extent_step
  cases v <;> unfold forInBaseLevels <;> first | exact loop _ _ | extent_step

private theorem descriptor (v key : Val) : Extent (getOwnPropertyDescriptor v key : M W Val) := by
  have convert (p : Option Property) : Extent (fromPropertyDescriptor p : M W Val) := by
    cases p with
    | none => exact pure _
    | some p =>
      rw [fromPropertyDescriptor]
      refine bind ?_ (fun _ => (alloc _).bind fun _ => pure _)
      cases p <;> exact fun _ => ⟨rfl, rfl⟩
  unfold getOwnPropertyDescriptor readStringOwnProperty
  repeat' first
    | with_reducible exact toKey _
    | with_reducible exact getOwnProperty _ _
    | with_reducible exact convert _
    | extent_step

open ECMAScriptStartup.ArraySort

private theorem numericSort (ops : PrimOps W) (v cmp : Val) :
    Extent (numericTuples v cmp : M W Val) := by
  unfold numericTuples sortNumericTuples
  repeat' first
    | with_reducible exact numericKeys _ _ _
    | with_reducible exact writeOrder ops.set _ _ _
    | extent_step

private theorem stringSort (ops : PrimOps W) (v cmp : Val) :
    Extent (distinctStringRecords v cmp : M W Val) := by
  unfold distinctStringRecords sortDistinctStringRecords
  repeat' first
    | with_reducible exact stringKeys _ _ _
    | with_reducible exact writeOrder ops.set _ _ _
    | extent_step

private theorem replaySort (ops : PrimOps W) (key : String) (keys : List (List Nat))
    (order : List Nat) (v cmp : Val) : Extent (replay key keys order v cmp : M W Val) := by
  unfold replay replayArraySort
  repeat' first
    | with_reducible exact stringKeys _ _ _
    | with_reducible exact writeOrder ops.set _ _ _
    | extent_step

private theorem typeOfGlobal (name : String) : Extent (observeGlobalTypeof name : M W Val) := by
  unfold observeGlobalTypeof
  apply worldAnswer
  intro answer
  cases answer <;> exact fun _ => ⟨rfl, rfl⟩

private theorem loadModule (target : String) : Extent (requestImport target : M W Val) := by
  unfold requestImport
  apply worldAnswer
  intro answer
  cases answer <;> exact fun _ => ⟨rfl, rfl⟩

include calls

/-- Primitive evaluation preserves both region counts on every stateful
outcome. The callback law covers arbitrary receivers and arguments, including
getters and user hooks reached while evaluating a primitive. -/
theorem prim (ops : PrimOps W) (p : Prim) (args : List Val) :
    Extent (CoreJS.prim call p args) := by
  cases p <;> simp only [CoreJS.prim]
  case regExpGet => exact regexp calls _ _
  case isConcatSpreadable => exact spreadable calls _
  case globalTypeof => exact typeOfGlobal _
  case instanceOf => exact instanceOfOp calls _ _
  case privateSlot => exact privateAccess calls ops _ _ _ _ _
  case callWithReceiver => exact calls _ _ _
  case stringSplit => exact splitString calls _ _ _
  case sortNumericTuples => exact numericSort ops _ _
  case sortDistinctStringRecords => exact stringSort ops _ _
  case replayArraySort => exact replaySort ops _ _ _ _ _
  case mapValues => exact ops.mapValues _
  case mapIteratorNext => exact ops.next _ _
  case arrayValues => exact ops.arrayValues _
  case arrayIteratorNext => exact ops.next _ _
  case log =>
    repeat' extent_step
    all_goals exact fun _ => ⟨rfl, rfl⟩
  case defineProperties => exact objectDefineProperties calls ops _
  case defineProperty => exact defineProperty calls ops _ _
  case reflectDefineProperty => exact defineProperty calls ops _ _
  case getOwnPropertyDescriptor => exact descriptor _ _
  case hasOwnProperty =>
    unfold CoreJS.hasOwnProperty
    repeat' first
      | with_reducible exact toKey _
      | with_reducible exact getOwnProperty _ _
      | extent_step
  case setPrototypeOf =>
    unfold setModeledPrototype
    repeat' first
      | with_reducible exact requireObject _ _
      | with_reducible exact walk _ _
      | with_reducible exact ops.write _ _
      | extent_step
  case' create => unfold objectCreate
  case' forInKeys => unfold CoreJS.forInKeys
  case' checkForInKeys => unfold CoreJS.checkForInKeys
  case' freshSymbol => unfold allocSymbol
  case' settlePromise => unfold settlePending promiseHandler
  case' performPromiseThen => unfold CoreJS.performPromiseThen promiseHandler
  all_goals repeat' first
    | with_reducible exact readObservedRef _
    | with_reducible exact readHostRef _
    | with_reducible exact lookupProp _ _
    | with_reducible exact requireObject _ _
    | with_reducible exact levels _ _
    | with_reducible exact loadModule _
    | extent_step

end CoreJS.Machine.Extent

end
