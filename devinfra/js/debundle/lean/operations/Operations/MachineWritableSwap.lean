module

public import Operations.MachineExchange
import Operations.MachineWritable
import Operations.MachineCalleeFrame
import Operations.MachineConstantCall
import Operations.MachineConstantPeer
import Operations.MachineResetShort
import Operations.MachineResetFrame
import EsmSplit.CoreJS.MachineResetRoots
import EsmSplit.CoreJS.MachineAllFrames
import Operations.MachineReachedInitializer
import Operations.MachineReachedRegExp

public section

namespace EsmSplit.Approaches.Operations.MachineWritableSwap

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior MachineExchange

open MachineUniform (Reached)

private def lookup (ready : State World.probe) (pre : List LinkedUnit) : Lookup (Reached ready pre) :=
  fun c => do
    match live : ready.cellAt c with
    | some ⟨old, mutable⟩ =>
      let ⟨next, keep⟩ ← MachineWritable.check c pre (.bound old.isSome mutable)
      return ⟨next, by
        rintro w s ⟨start, n, cells, ran⟩
        refine keep ran ⟨old, ?_, id⟩
        simp only [State.cellAt, cells]
        exact live⟩
    | none => none

/-- Alias sources must be readable and var destinations writable when
the adjacent declarations are reached. -/
def checkAt? (ready : State World.probe) (pre : List LinkedUnit) (a b : LinkedUnit)
    (tail : List LinkedUnit) :
    Option (PLift (∀ (w : World) (s : State w) n, s.cells = ready.cells →
      Machine.runUnits (n+2) (pre ++ a :: b :: tail) s =
      Machine.runUnits (n+2) (pre ++ b :: a :: tail) s)) := do
  let ⟨same⟩ ← atomSwap? (lookup ready pre) pre a b tail
  return ⟨fun w s n cells => same w n s fun _ ran => ⟨s, n+2, cells, ran⟩⟩

private def admittedLookup (ps : List HostPromise) {P : (w : World) → State w → Prop}
    (live : Lookup P) : Lookup (fun w s => HostPromise.Worlds ps w ∧ P w s) := fun c => do
  let ⟨mutable, ok⟩ ← live c
  return ⟨mutable, fun h => ok h.2⟩

/-- The actual value read from the prefix need not be predictable.
Only the peer's region can change before the second declaration runs. -/
private def local? (ready : State World.probe) (ps : List HostPromise) {P : (w : World) → State w → Prop}
    (live : Lookup P) (u : LinkedUnit) (peer : Nat) :
    Option (PLift (∀ w, HostPromise.Worlds ps w → MachineUniform.Confined w peer u ∧
      ∀ s, P w s → MachineUniform.Available u peer s)) := do
  if let some ⟨write, frame⟩ := memberWrite? ps (fun h => h.1) (admittedLookup ps live) u then
    if own : write.cell.region = u.id+1 then
      let ⟨ok⟩ ← write.available? peer
      return ⟨fun w hw => ⟨frame own w hw peer, fun _ reached => ok ⟨hw, reached⟩⟩⟩
    else none
  if let some proof := MachineReachedRegExp.check? ps live u peer then return proof
  if let some ⟨safe, frame⟩ := MachineUniform.closed? ready live peer u then
    return ⟨fun w _ => ⟨frame w, fun _ reached => safe reached⟩⟩
  if let some ⟨safe, frame⟩ := MachineReachedInitializer.check? ready live peer u then
    return ⟨fun w _ => ⟨frame w, fun _ reached => safe reached⟩⟩
  let ⟨locality⟩ ← MachineRegion.confined? peer u
  if let some write := MachineExchange.write? live u then
    let ⟨ok⟩ ← write.available? peer
    return ⟨fun w _ => ⟨locality w, fun _ reached => ok reached⟩⟩
  match hit : u with
  | (id, .decl kind x e, env) =>
    let some dest := (env.vars.lookup x).attach | none
    let ⟨dst⟩ ← MachineUniform.destination? live kind dest.val peer
    let some ⟨(_, _), arr⟩ := (OrderedMachine.array? e).attach | none
    return ⟨fun w _ => ⟨locality w, by
      subst u
      intro t reached m v agree size
      exact MachineUniform.safeDeclaration (dst reached v agree) dest.property arr m size.1⟩⟩
  | _ => none

/-- The callee must not escape with a diagnostic before a reset can finish.
A binding read needs prefix evidence; a primitive has not run yet. -/
private def shortCall? (ready : State World.probe) (pre : List LinkedUnit)
    (j : Nat) (k : DeclKind) (y : Name) (e : Env) (args : List Expr) :
    (callee : Expr) → Option (PLift (∀ {w : World} {s : State w}, Reached ready pre w s →
      Machine.runUnits 3 [(j, .decl k y (.call callee args), e)] s = .fuel))
  | .prim .. => some ⟨fun _ => MachineResetShort.primitiveCallee⟩
  | .var f => do
    let some ⟨a, src⟩ := (e.vars.lookup f).attach | none
    let ⟨_, live⟩ ← lookup ready pre a
    return ⟨by
      intro w s reached
      obtain ⟨_, hit⟩ := live reached
      exact MachineResetShort.liveCallee src hit⟩
  | _ => none

/-- [VariableStatement](https://tc39.es/ecma262/#sec-variable-statement).
The reset is inert before and after a normal call, including after a
prefix that could mutate other bindings. On abrupt exit, the call's
effects and pending jobs survive; a later reset never runs. -/
private def reset? (ready : State World.probe) (pre tail : List LinkedUnit) :
    (a b : LinkedUnit) → Option (PLift (∀ w d n,
      Machine.runUnits (n+2) (pre ++ a :: b :: tail) (linkState w d ready) =
      Machine.runUnits (n+2) (pre ++ b :: a :: tail) (linkState w d ready)))
  | (i, .decl .var x .undef, env), (j, .decl k y (.call callee args), e) => do
    let some ⟨c, dst⟩ := (env.vars.lookup x).attach | none
    let calls : List LinkedUnit := [(j, .decl k y (.call callee args), e)]
    if initial : ready.region = 0 ∧ ready.cellAt c = some ⟨some .undef, true⟩ then
      let ⟨short⟩ ← shortCall? ready pre j k y e args callee
      if scope : (pre ++ calls).all fun u => MachineScope.supported u.stmt then
        let ⟨roots⟩ ← CoreJS.Machine.checkResetRoots? ready c (pre ++ calls)
        return ⟨by
          intro w d n
          let reset : LinkedUnit := (i, .decl .var x .undef, env)
          refine underPrefix (us := [reset] ++ calls) (vs := calls ++ [reset]) (tail := tail) ?_
          intro t reached
          have h := roots.forWorld w d
          have frames := fun m => (CoreJS.Machine.allFrames (W := w) h.away h.objects h.cells h.intrinsic m).2
          obtain ⟨before, keep⟩ := MachineResetFrame.afterPrefix (pre := pre) (units := calls)
            frames scope (fun u hu => ⟨h.runs u hu, h.safe u hu⟩) h.access initial reached
          exact swapReset (calls := calls) dst before (short ⟨_, _, rfl, reached⟩) keep i (n+2)⟩
      else none
    else none
  | _, _ => none

/-- [EvaluateCall](https://tc39.es/ecma262/#sec-evaluatecall) can reuse
the linked closure only if the prefix preserves both its binding and its
code. A peer that assigns a binding never replaces a heap object. -/
private def constant? (ready : State World.probe) (pre tail : List LinkedUnit) :
    (a b : LinkedUnit) → Option (PLift (∀ w d n,
      Machine.runUnits (n+2) (pre ++ a :: b :: tail) (linkState w d ready) =
      Machine.runUnits (n+2) (pre ++ b :: a :: tail) (linkState w d ready)))
  | (i, .decl .const x (.call (.var f) []), env), b => do
    let some ⟨dest, dst⟩ := (env.vars.lookup x).attach | none
    let peer ← write? (lookup ready pre) b
    let call ← SharedPrefix.constant? ready env f
    if safe : peer.cell ≠ call.src ∧ dest ≠ peer.cell ∧ dest ∉ peer.reads then
      let ⟨keep⟩ ← MachineCalleeFrame.check? ready pre call.src call.fn
      return ⟨by
        intro w d n
        let a : LinkedUnit := (i, .decl .const x (.call (.var f) []), env)
        refine underPrefix (us := [a,b]) (vs := [b,a]) (tail := tail) ?_
        intro t reached
        obtain ⟨cell, obj⟩ := keep w d (n+2) t reached
        have live : Reached ready pre w t := ⟨_, _, rfl, reached⟩
        exact MachineConstantPeer.commute (src := call.src) (fn := call.fn)
          (v := call.value) (f := f) i peer live dst (fun fuel u hc ho =>
            call.run u (hc.trans cell) (ho.trans obj) .const x fuel) safe n⟩
    else none
  | _, _ => none

/-- A successful prefix can establish the values of earlier bindings, not
just their liveness. Check it once, then compare both declaration orders
from that exact state. The read budgets include GetValue and any numeric
conversion; equal thresholds preserve exhaustion at every shorter bound.
[ApplyStringOrNumericBinaryOperator](https://tc39.es/ecma262/#sec-applystringornumericbinaryoperator). -/
private def calculation? (ready : State World.probe) (pre : List LinkedUnit)
    (a b : LinkedUnit) (tail : List LinkedUnit) :
    Option (PLift (∀ w d n, Machine.runUnits (n+2) (pre ++ a :: b :: tail) (linkState w d ready) =
      Machine.runUnits (n+2) (pre ++ b :: a :: tail) (linkState w d ready))) := do
  guard (!pre.isEmpty && (a.stmt matches .decl ..) && (b.stmt matches .decl ..))
  let prior ← MachinePrefix.prefixBudget? ready pre
  let ⟨same⟩ ← MachinePrefix.compare? MachineReadBudget.check? prior.next [a,b] [b,a]
  return ⟨by
    intro w d n
    refine underPrefix (us := [a,b]) (vs := [b,a]) (tail := tail) ?_
    intro t reached
    rw [prior.run _ w trivial d] at reached
    split at reached
    · contradiction
    · cases reached
      exact same w trivial d n⟩

/-- The same successful-prefix evidence, restricted to the admitted worlds.
Each declaration can independently use either a binding or a stable read. -/
def checkIn? (ps : List HostPromise) (ready : State World.probe) (pre : List LinkedUnit)
    (a b : LinkedUnit) (tail : List LinkedUnit) :
    Option (PLift (∀ w, HostPromise.Worlds ps w → ∀ d n,
      Machine.runUnits (n+2) (pre ++ a :: b :: tail) (linkState w d ready) =
      Machine.runUnits (n+2) (pre ++ b :: a :: tail) (linkState w d ready))) := do
  if let some ⟨same⟩ := checkAt? ready pre a b tail then
    return ⟨fun w _ d n => same w (linkState w d ready) n rfl⟩
  if let some proof := MachineUniform.step? (HostPromise.Worlds ps) ready pre a b tail
      (local? ready ps (lookup ready pre)) then return proof
  if let some ⟨same⟩ := reset? ready pre tail a b then
    return ⟨fun w _ => same w⟩
  if let some ⟨same⟩ := reset? ready pre tail b a then
    return ⟨fun w _ d n => (same w d n).symm⟩
  if let some ⟨same⟩ := constant? ready pre tail a b then
    return ⟨fun w _ => same w⟩
  if let some ⟨same⟩ := constant? ready pre tail b a then
    return ⟨fun w _ d n => (same w d n).symm⟩
  if let some ⟨same⟩ := calculation? ready pre a b tail then
    return ⟨fun w _ => same w⟩
  guard (!ps.isEmpty)
  let P := fun w s => HostPromise.Worlds ps w ∧ Reached ready pre w s
  let live : Lookup P := admittedLookup ps (lookup ready pre)
  let operand (u : LinkedUnit) : Option ((cost : Nat) × Write P u cost) :=
    (write? live u).map (fun x => ⟨1, x⟩) <|>
    (memberWrite? ps (fun h => h.1) live u).map (fun x => ⟨7, x.1⟩)
  let ⟨_, x⟩ ← operand a
  let ⟨_, y⟩ ← operand b
  let ⟨same⟩ ← writeSwap? pre x y tail
  return ⟨fun w hw d n => same w n (linkState w d ready) fun _ ran =>
    ⟨hw, linkState w d ready, n+2, rfl, ran⟩⟩

def check? (ready : State World.probe) (pre : List LinkedUnit) (a b : LinkedUnit)
    (tail : List LinkedUnit) :
    Option (PLift (∀ w d n, Machine.runUnits (n+2) (pre ++ a :: b :: tail) (linkState w d ready) =
      Machine.runUnits (n+2) (pre ++ b :: a :: tail) (linkState w d ready))) := do
  let ⟨same⟩ ← checkIn? [] ready pre a b tail
  return ⟨fun w => same w (by simp [HostPromise.Worlds])⟩

/-- Recheck binding evidence after each change to the current prefix. -/
def scheduleIn (ps : List HostPromise) (ready : State World.probe) (us vs : List LinkedUnit)
    (plan : Option (List Nat) := ExchangeScript.scriptFor us vs) :
    Except ExchangeScript.ExchangeRefusal (PLift (∀ w, HostPromise.Worlds ps w → ∀ d n, Machine.runUnits (n+2) us (linkState w d ready) =
      Machine.runUnits (n+2) vs (linkState w d ready))) := do
  let some script := plan | throw { reason := "move does not enumerate the original executable units" }
  let run := fun (units : List LinkedUnit) (w : World) (_ : HostPromise.Worlds ps w) (d : Display) (n : Nat) =>
    Machine.runUnits (n+2) units (linkState w d ready)
  let ⟨same⟩ ← MachineExchange.replay run
    (fun h => funext fun w => funext fun _ => funext fun d => funext fun n => congrFun (h w n) (linkState w d ready))
    us vs (fun pre a b tail => do
      let ⟨step⟩ ← checkIn? ps ready pre a b tail
      return ⟨funext fun w => funext fun hw => funext fun d => funext (step w hw d)⟩) script
  return ⟨fun w hw d n => congrFun (congrFun (congrFun (congrFun same w) hw) d) n⟩

def scheduleIn? (ps : List HostPromise) (ready : State World.probe) (us vs : List LinkedUnit)
    (plan : Option (List Nat) := ExchangeScript.scriptFor us vs) :
    Option (PLift (∀ w, HostPromise.Worlds ps w → ∀ d n, Machine.runUnits (n+2) us (linkState w d ready) =
      Machine.runUnits (n+2) vs (linkState w d ready))) :=
  (scheduleIn ps ready us vs plan).toOption

def schedule? (ready : State World.probe) (us vs : List LinkedUnit)
    (plan : Option (List Nat) := ExchangeScript.scriptFor us vs) :
    Option (PLift (∀ w d n, Machine.runUnits (n+2) us (linkState w d ready) =
      Machine.runUnits (n+2) vs (linkState w d ready))) := do
  let ⟨same⟩ ← scheduleIn? [] ready us vs plan
  return ⟨fun w => same w (by simp [HostPromise.Worlds])⟩

end EsmSplit.Approaches.Operations.MachineWritableSwap

end
