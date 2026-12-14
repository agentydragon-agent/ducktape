module

public import Operations.NodeVm
public import EsmSplit.CoreJS.Eval

public section

namespace EsmSplit.Approaches.Operations

open CoreJS CoreJS.TypedArrays

/-- An unmeasured realm delegates even an exact intrinsic request. -/
theorem buffer_unmeasured (ps : List HostPromise) (o : NodeObservations)
    (off : o.globals.contains .arrayBuffer = false) (msg : Told) (s : ECMAScriptStartup.RealmState) :
    (nodeVmBase ps o).talk msg s = (referenceWorld ps none true).talk msg s := by
  have skip : o.storageIdentity s msg = none := by
    have dead (name : String) : o.liveStorage s name = false := by
      simp only [NodeObservations.liveStorage, off, Bool.false_and]
    unfold NodeObservations.storageIdentity
    split <;> simp [dead, guard, failure]
  have noView : o.viewToString s msg = none := by
    have dead (name : String) : o.viewTag s name = none := by
      simp only [NodeObservations.viewTag, off, Bool.false_and]
      rfl
    unfold NodeObservations.viewToString
    split <;> simp [dead, guard, failure]
  simp only [nodeVmBase, skip, noView, off, Bool.false_and, Bool.false_eq_true, ↓reduceIte]

/-- A different new target cannot acquire the intrinsic prototype or storage. -/
theorem buffer_other_target (m : Memory) (target : WVal) (args : List WVal)
    (other : target ≠ .host ArrayBuffer.identity) :
    ArrayBuffer.talk (.host ArrayBuffer.identity target args true) m =
      some (.unknown "unsupported ArrayBuffer new target", m) := by
  cases target <;> simp_all [ArrayBuffer.talk]

/-- Construction needs both the constructor step and the host conversation. -/
theorem buffer_fuel {W : World} (s : State W) (n : Float) :
    constructTarget 1 (.host ArrayBuffer.identity) (.host ArrayBuffer.identity) [.num n] s = .fuel := by
  cases snap : W.errorRealm <;>
    simp only [constructTarget, constructHost, hostNew, hostNewTarget, snap] <;> rfl

/-- A successful ToIndex within budget consumes one fresh slot and does
not modify the heap, pending frames, other views or handed handles. -/
theorem buffer_construct {ps : List HostPromise} {o : NodeObservations} {facts : HostPremises}
    (s : State (facts.specialize (nodeVmWorld ps o))) (n : Float) (size fuel : Nat)
    (enabled : o.globals.contains .arrayBuffer = true)
    (length : toIndex (.num n) = .ok size)
    (fits : size ≤ (show ECMAScriptStartup.RealmState from s.world.state).memory.maxBufferBytes) :
    let realm : ECMAScriptStartup.RealmState := s.world.state
    let m := realm.memory
    constructTarget (fuel + 2) (.host ArrayBuffer.identity) (.host ArrayBuffer.identity) [.num n] s =
      .ok (.host (bufferName m.buffers.size))
        { s with world := { s.world with state := { realm with memory :=
          { m with buffers := m.buffers.push (.zeroed size {}) } } } } := by
  let msg := Told.host ArrayBuffer.identity (.host ArrayBuffer.identity) [.prim (.num n)] true
  let realm : ECMAScriptStartup.RealmState := s.world.state
  let m := realm.memory
  have alloc : ArrayBuffer.talk msg m =
      some (.done (.host (bufferName m.buffers.size)), {m with buffers := m.buffers.push (.zeroed size {})}) := by
    simp [msg, ArrayBuffer.talk, ArrayBuffer.construct, length, ArrayBuffer.allocate,
      show ¬m.maxBufferBytes < size from Nat.not_lt.mpr fits]
  have result : talk msg s = .ok (.done (.host (bufferName m.buffers.size)))
      {s with world := { s.world with state := { realm with memory :=
        {m with buffers := m.buffers.push (.zeroed size {})} } } } := by
    have keep : (facts.specialize (nodeVmWorld ps o)).talk msg s.world.state =
        (nodeVmBase ps o).talk msg realm := by
      apply Classical.byContradiction
      intro changed
      obtain ⟨next, _, eq⟩ := NativeSource.dispatch (observed := o.sources)
        (base := o.install (nodeVmBase ps o)) (facts := facts) (s := s.world.state) changed
      simp [msg] at eq
    have skipped : DataView.talk msg realm.dataViews m = none := by rfl
    have noWrap : o.storageIdentity realm msg = none := by rfl
    have noView : o.viewToString realm msg = none := by rfl
    simp only [CoreJS.talk, keep, nodeVmBase, noWrap, noView, enabled, ↓reduceIte, show realm.memory = m from rfl,
      skipped, ite_self, alloc]
  change (converse (fuel + 1) hostCode [] msg >>= hostConstructed ArrayBuffer.identity) s = _
  rw [converse]
  simp only [conversationStep, M.bind_apply, result]
  rfl

end EsmSplit.Approaches.Operations

end
