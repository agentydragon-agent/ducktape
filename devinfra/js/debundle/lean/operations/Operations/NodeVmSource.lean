module

public import Operations.Reference
public import EsmSplit.CoreJS.NativeSourceCall

public section

namespace EsmSplit.Approaches.Operations

open CoreJS

/-- Evaluating the original source method in the VM returns the measured
string and leaves the next request to the same isolated reference state.
This includes Function compilation, calls to previously allocated functions,
other source requests and pending replies, even after specializing reads. -/
theorem nodeVm_source_then_request {ps : List HostPromise} {facts : HostPremises}
    {s : State (facts.specialize (nodeVmWorld ps))} {method : Obj}
    (found : s.objAt functionToString = some method) (ordinary : method.proxy = none)
    (code : method.code = some (.host IntrinsicName.functionPrototypeToString))
    (n : Nat) (msg : Told)
    (other : msg ≠ .host IntrinsicName.functionPrototypeToString
      (.host NativeSource.Receiver.hasOwnProperty.identity) [] false) :
    (do
      let result ← callFn (n + 2) (.obj functionToString) (.host NativeSource.Receiver.hasOwnProperty.identity) []
      let reply ← talk msg
      pure (result, reply) : M _ (Val × Request)) s =
    let (reply, state) := (referenceWorld ps none true).talk msg s.world.state
    .ok (.str NativeSource.Receiver.hasOwnProperty.source, reply) { s with world := { s.world with state } } := by
  have keep : (facts.specialize (nodeVmWorld ps)).talk msg s.world.state =
      (referenceWorld ps none true).talk msg s.world.state := by
    apply Classical.byContradiction
    intro changed
    exact other (NativeSource.dispatch (observed := .hasOwnProperty) (base := referenceWorld ps none true)
      (facts := facts) (s := s.world.state) changed)
  have read : callFn (n + 2) (.obj functionToString) (.host NativeSource.Receiver.hasOwnProperty.identity) [] s =
      .ok (.str NativeSource.Receiver.hasOwnProperty.source) s :=
    NativeSource.callFn_measured (observed := .hasOwnProperty)
      (base := referenceWorld ps none true) (facts := facts) found ordinary code n
  simp only [M.bind_apply, read, talk, keep]
  rfl

end EsmSplit.Approaches.Operations

end
