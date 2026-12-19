module

public import Operations.MachinePrefix

public section
namespace EsmSplit.Approaches.Operations.LeadingAllocMachine

open CoreJS CoreJS.LinkedBehavior

abbrev PairLaw (ready : State World.probe) (a b : LinkedUnit) :=
  ∀ (w : World) (d : Display) (fuel : Nat),
    Machine.runUnits fuel [a,b] (linkState w d ready) = Machine.runUnits fuel [b,a] (linkState w d ready)

-- Return the linked destination and whether this declaration allocates.
private def slot? (ready : State World.probe) (u : LinkedUnit) : Option (Addr × Bool) := do
  let .decl .const name rhs := u.stmt | none
  let dest ← u.env.vars.lookup name
  guard ((ready.cellAt dest).isSome && dest.region == u.id+1)
  match rhs with
  | .num _ => return (dest,false)
  | .arr [.num _] => return (dest,true)
  | .obj [.init (.str key) (.num _)] =>
    let text ← key.toString?
    guard (text != "__proto__")
    return (dest,true)
  | _ => none

/-- A leading adjacent exchange in the transported linked ready state.
Use the original per-row fuel and compare the whole store after publication.
linkState starts a fresh queue; never use it to erase already pending jobs. -/
def check? (ready : State World.probe) (a b : LinkedUnit) : Option (PLift (PairLaw ready a b)) := do
  guard (ready.jobs.isEmpty && ready.microtaskErrors.isEmpty)
  let (x,ax) ← slot? ready a
  let (y,ay) ← slot? ready b
  guard (x != y && a.id != b.id && ax != ay)
  MachinePrefix.compare? ready [a,b] [b,a] false

end EsmSplit.Approaches.Operations.LeadingAllocMachine
end
