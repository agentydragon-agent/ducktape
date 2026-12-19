module

public import EsmSplit.CoreJS.PreparedUnit

public section

namespace EsmSplit.Approaches.Operations.LeadingAllocRows

open CoreJS CoreJS.LinkedBehavior

inductive Kind where
  | scalar | allocation
  deriving DecidableEq

/-- Resolve the const in its own linked environment. This is the common
numeric subset: a number, a dense singleton, or the ordinary field "id". -/
def decode (u : LinkedUnit) : Option (Addr × Kind) := do
  let .decl .const x rhs := u.stmt | none
  let addr ← u.env.vars.lookup x
  match rhs with
  | .num _ => return (addr, .scalar)
  | .arr [.num _] => return (addr, .allocation)
  | .obj [.init (.str key) (.num _)] =>
    guard (key.toString? == some "id")
    return (addr, .allocation)
  | _ => none

structure Slot (ready : State World.probe) (u : LinkedUnit) where
  addr : Addr
  kind : Kind
  decoded : decode u = some (addr, kind)
  owned : addr.region = u.id + 1
  initial : ready.cellAt addr = some ⟨none,false⟩

private def slot? (ready : State World.probe) (u : LinkedUnit) : Option (Slot ready u) := do
  match h : decode u with
  | none => none
  | some (a,k) =>
    if ho : a.region = u.id + 1 then
      if hi : ready.cellAt a = some ⟨none,false⟩ then return ⟨a,k,h,ho,hi⟩
    none

/-- The indices prevent reusing these addresses or guards for a different
ready state or pair. Operational fuel checks belong to the two runners. -/
structure Pair (ready : State World.probe) (a b : LinkedUnit) where
  left : Slot ready a
  right : Slot ready b
  opposite : left.kind ≠ right.kind
  distinct : left.addr ≠ right.addr
  occurrences : a.id ≠ b.id
  quiet : ready.jobs.isEmpty && ready.microtaskErrors.isEmpty

def check? (ready : State World.probe) (a b : LinkedUnit) : Option (Pair ready a b) := do
  if hq : ready.jobs.isEmpty && ready.microtaskErrors.isEmpty then
    let l ← slot? ready a
    let r ← slot? ready b
    if hk : l.kind ≠ r.kind then
      if hi : a.id ≠ b.id then
        have hd : l.addr ≠ r.addr := by
          intro eq
          apply hi
          have := congrArg Addr.region eq
          rw [l.owned, r.owned] at this
          omega
        return ⟨l,r,hk,hd,hi,hq⟩
  none

end EsmSplit.Approaches.Operations.LeadingAllocRows

end
