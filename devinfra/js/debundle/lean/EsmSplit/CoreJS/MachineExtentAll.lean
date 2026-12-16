module

public import EsmSplit.CoreJS.MachineExtentAsync
public import EsmSplit.CoreJS.MachineExtentBindings
public import EsmSplit.CoreJS.MachineExtentClass
public import EsmSplit.CoreJS.MachineExtentConstruct
public import EsmSplit.CoreJS.MachineExtentDispatch
public import EsmSplit.CoreJS.MachineExtentHostCall
public import EsmSplit.CoreJS.MachineExtentPrim
public import EsmSplit.CoreJS.MachineExtentStep

public section

namespace CoreJS.Machine.Extent

variable {W : World}

theorem effects (n : Nat) (ih : Runners W n) : StepEffects (hooks W n) where
  iterator := getIterator ih.call (getProp ih.call)
  next := iteratorStep ih.call (getProp ih.call)
  close := iteratorClose ih.call (getProp ih.call)
  collect := collectIterator ih.call (getProp ih.call) n
  hand := toW
  parents := classParents ih.call
  get := getProp ih.call
  superGet := getSuperProp ih.call
  has := hasProp
  delete := deleteProp
  read := getRef ih.call
  put := putRef ih.call
  binary := applyBinary ih.call
  primitive := prim ih.call
  spread := copySpread ih.call
  define := defineOwn

/-- Close the callback premises together at each smaller fuel. No constraint
on the program, initial state or host's answers is needed for extent. -/
theorem all (n : Nat) : Runners W n :=
  runners
    (fun m ih => call_succ m ih
      (activation ih.call ih.run (getFrom ih.call))
      (fun f env this args => suspendingLocalCall ih.call ih.run (getFrom ih.call) f env this args
        (enterFunction f env this args))
      (hostInvoke ih.converse getOwnPropertyDescriptors objectHasOwn
        (collectionCall writeObj) (hostCallWith fromWorld))
      (getFrom ih.call) (proxyOwnKeys ih.call) constructArray
      (reflectedSetWith ih.call) (reflectedGetWith ih.call) (prim ih.call))
    (fun _ ih => ih.construct_succ (getProp ih.call)
      (fun f env this args target => enterFunction f env this args target) toW)
    (fun m ih => converse_succ m ih (getProp ih.call) (setProp ih.call)
      deleteProp hasProp ownKeys (prim ih.call))
    (advance effects) n

theorem regions {n : Nat} {us : List LinkedUnit} {s t : State W}
    (ok : Machine.runUnits n us s = .ok () t) :
    t.heap.size = s.heap.size ∧ t.cells.size = s.cells.size :=
  ((runUnits (all n).run us).of_ok ok).regions

/-- A successful prefix may initialize a lexical binding or overwrite a live
variable through an alias. The original address remains usable with its
original mutability, and any previously initialized binding stays live. -/
theorem bindings {n : Nat} {us : List LinkedUnit} {s t : State W}
    (ok : Machine.runUnits n us s = .ok () t) {a : Addr} {b : Binding} (has : s.cellAt a = some b) :
    ∃ v, t.cellAt a = some ⟨v, b.mutable⟩ ∧ (b.value.isSome → v.isSome) :=
  ((runUnits (all n).run us).of_ok ok).bindings has

end CoreJS.Machine.Extent

end
