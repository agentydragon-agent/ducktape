module

import EsmSplit.CoreJS.Machine

open CoreJS

private abbrev raising : World where
  σ := Nat
  init := 0
  step := fun _ _ _ s => (.unknown "unexpected primitive", s)
  talk := fun _ s => (.throw (.prim (.str "peer")), s + 1)

/-- The low-fuel premise of the read-window exchange matters even when a peer
never returns. Three ticks expose the throw only in peer-first order. Four
ticks let the discarded read finish; both orders then expose the same throw
with the peer's allocation region and its one host interaction. -/
public def main : IO Unit := do
  let env : Env := { vars := [("live", ⟨1, 0⟩)], this := .undef }
  let s : State raising := { initialState raising 2 [] with cells := #[#[], #[⟨some (.bool true), true⟩], #[]] }
  let read : LinkedUnit := (0, .expr (.var "live"), env)
  let peer : LinkedUnit := (1, .opaque 0 [] [] [] .world, env)
  let .fuel := Machine.runUnits 3 [read, peer] s | throw (IO.userError "expected the read to exhaust")
  let check (fuel : Nat) (units : List LinkedUnit) : IO Unit := do
    let .throw (.str "peer") t := Machine.runUnits fuel units s | throw (IO.userError "expected the peer to throw")
    let calls : Nat := t.world.state
    unless calls == 1 && t.region == peer.id + 1 && t.cells == s.cells && t.heap == s.heap do
      throw (IO.userError "wrong throw state after exchanging the read")
  check 3 [peer, read]
  check 4 [read, peer]
  check 4 [peer, read]
