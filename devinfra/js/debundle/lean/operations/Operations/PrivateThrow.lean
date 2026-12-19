module

public import Operations.ProjectedThrow

public section

namespace EsmSplit.Approaches.Operations.PrivateThrow
open CoreJS CoreJS.LinkedBehavior

/-- Recognize only the checked single transposition on the full installed rows. -/
def check? (work : MachineFamily.Prepared p q) (steps : Option (List Nat)) :
    Option (PLift (Checked work.pair)) := do
  guard (steps == some [0])
  let ⟨initial⟩ ← work.initial
  if exports : exportsMatchFrom work.pair.before work.pair.after then
    atLinks? work initial (work.pair.sameExports exports)
  else none

end EsmSplit.Approaches.Operations.PrivateThrow
end
