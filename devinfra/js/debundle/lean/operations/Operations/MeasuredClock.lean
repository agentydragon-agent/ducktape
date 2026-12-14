module

public import Operations.Deployment
public import Operations.NodeVm

public section

namespace EsmSplit.Approaches.Operations.MeasuredClock

open CoreJS

/-- A bounded side input, separate from the validated VM deployment JSON. -/
structure Tape where
  private mk ::
  replay : StartupReplay

def parse (rows : Lean.Json) : Except String Tape := do
  if (← rows.getArr?).size > 4096 then throw "clock trace too long"
  return ⟨{now := ← parseStartupTimes rows}⟩

@[expose] def keep (cursor : StartupReplay.State) (result : α × β) :=
  (result.1, result.2, cursor)

/-- Keep the VM's live realm, continuations, native observations and mutation
guards. Only the same synchronous clock request handled by bareStart gets
a different service. In particular no Date binding or method is installed. -/
@[expose] def base (ps : List HostPromise) (o : NodeObservations) (t : Tape) : World :=
  let vm := nodeVmWorld ps o
  let services := t.replay.services
  { σ := ECMAScriptStartup.RealmState × StartupReplay.State
    init := (vm.init, services.initial)
    step := fun f self args s => keep s.2 (vm.step f self args s.1)
    globalTypeof := fun n s => (vm.globalTypeof n s.1).map (keep s.2)
    hostRef := fun ref s => (vm.hostRef ref s.1).map (keep s.2)
    hostObject := vm.hostObject
    dataViewTag := fun n s => vm.dataViewTag n s.1
    errorInstance := fun n s => vm.errorInstance n s.1
    integerElement := fun b i s => vm.integerElement b i s.1
    hostSet := fun n k v s => (vm.hostSet n k v s.1).map (keep s.2)
    talk := fun msg s =>
      match msg with
      | .host IntrinsicName.dateNow _ [] false =>
        match ECMAScriptStartup.start services (fun _ => false) msg s.1.toState s.2 with
        | some ⟨answer, (js, cursor), none⟩ => (answer, {s.1 with toState := js}, cursor)
        | _ => (.unknown "unexpected clock protocol", s)
      | _ => keep s.2 (vm.talk msg s.1)
    sealed := vm.sealed
    absentRootKeys := vm.absentRootKeys
    hostTypeof := vm.hostTypeof
    hostInObject := vm.hostInObject
    hostIn := fun n k s => (vm.hostIn n k s.1).map (keep s.2)
    hostSetHandle := fun n k i f s => (vm.hostSetHandle n k i f s.1).map (keep s.2)
    hostGetValue := fun n k s => (vm.hostGetValue n k s.1).map (keep s.2)
    errorRealm := vm.errorRealm }

@[expose] def world (ps : List HostPromise) (o : NodeObservations) (t : Tape) : World :=
  (HostPromise.premisesFor ps).specialize (base ps o t)

/-- Check admission in the actual specialized world, before either run.
Callers still validate the VM profile and its promises as usual. -/
def admit (ps : List HostPromise) (o : NodeObservations) (t : Tape) :
    Except String (PLift (HostPromise.Worlds ps (world ps o t))) :=
  HostPromise.admitObservations ((HostPromise.premisesFor ps).satisfied_specialize (base ps o t)) ps

end EsmSplit.Approaches.Operations.MeasuredClock

end
