module

public import Operations.MachineRegExp

public section

namespace EsmSplit.Approaches.Operations.MachineRegExp

open CoreJS CoreJS.LinkedBehavior

/-- Each tag carries the actual check for this pair of schedules. -/
inductive Dispatch (ps : List HostPromise) (s : State World.probe)
    (us vs : List LinkedUnit) : Type where
  | direct (swap : DirectSwap ps s us vs)
  | factory (swap : FactorySwap ps s us vs)
  | directReader (swap : DirectReader ps s us vs)
  | factoryReader (swap : FactoryReader ps s us vs)

/-- Pick one recognizer before allocating a reader or consulting promises.
A literal may precede a direct constructor, but never a factory call.
Leave every script, capture and reached-state check to the recognizer. -/
def dispatch? (ps : List HostPromise) (s : State World.probe)
    (us vs : List LinkedUnit) (plan : Thunk (Option (List Nat))) :
    Option (Dispatch ps s us vs) :=
  match us with
  | [a,b] =>
    match a.stmt, b.stmt with
    | .decl .var _ (.new ..), .decl .var _ (.regexp _)
    | .decl .var _ (.regexp _), .decl .var _ (.new ..) =>
      (directSwap? ps s [a,b] vs plan).map fun swap => .direct swap.down
    | .decl .var _ (.call ..), .decl .var _ (.regexp _) =>
      (factorySwap? ps s [a,b] vs plan).map fun swap => .factory swap.down
    | _, _ => none
  | [a,b,c] =>
    match b.stmt, c.stmt with
    | .decl .var _ (.new ..), .decl .var _ (.regexp _) =>
      (directReader? ps s [a,b,c] vs plan).map fun swap => .directReader swap.down
    | .decl .var _ (.call ..), .decl .var _ (.regexp _) =>
      (factoryReader? ps s [a,b,c] vs plan).map fun swap => .factoryReader swap.down
    | _, _ => none
  | _ => none

/-- Dispatch cannot recover a written constructor by choosing another
recognizer. Check both direct orders, the forward factory, and both
reader rotations for arbitrary captures, candidate rows and scripts. -/
theorem dispatch_after_write (ps : List HostPromise) {written : List HostRef}
    (hit : HostRef.binding "RegExp" ∈ written) (s : State World.probe)
    (id j : Nat) (x f y : Name) (text : JSString) (env scope : Env) (data : RegExpData)
    (reader a b c : LinkedUnit) (plan : Thunk (Option (List Nat))) :
    let ctor : LinkedUnit := (id, .decl .var x (.new (.prim (.globalRef "RegExp") []) [.str text]), env)
    let call : LinkedUnit := (id, .decl .var x (.call (.var f) [.str text]), env)
    let lit : LinkedUnit := (j, .decl .var y (.regexp data), scope)
    let check := dispatch? (HostPromise.withoutReads written ps).1 s
    check [ctor,lit] [a,b] plan = none ∧ check [lit,ctor] [a,b] plan = none ∧
    check [call,lit] [a,b] plan = none ∧ check [reader,ctor,lit] [a,b,c] plan = none ∧
    check [reader,call,lit] [a,b,c] plan = none := by
  have direct := directSwap_after_write ps hit s id x text env
    (j, .decl .var y (.regexp data), scope) a b plan
  simp [dispatch?, LinkedUnit.stmt, direct.1, direct.2, factorySwap_after_write ps hit,
    directReader_after_write ps hit, factoryReader_after_write ps hit]

end EsmSplit.Approaches.Operations.MachineRegExp

end
