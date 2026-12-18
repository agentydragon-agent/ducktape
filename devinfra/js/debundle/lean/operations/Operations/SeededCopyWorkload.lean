module

public import EsmSplit.CoreJS.ProgramLink

public section

namespace EsmSplit.Approaches.Operations.SeededCopyWorkload
open CoreJS

def key (i : Nat) := 10 + 3*i

/-- Keep the two literal rows together; group all even destinations before all
odd destinations in the target. Only the last copy reads through the second
import, so redirecting it preserves alignment but changes its producer cell. -/
def programs (n : Nat) (wrong : Bool) : Program × Program :=
  let init : Module := ⟨"init", [], [(7, .decl .const "other" (.bool false)),
    (4, .decl .const "seed" (.bool true))], [("seed","seed"), ("other","other")]⟩
  let owner (name : String) (is : List Nat) : Module := ⟨name, [⟨"init", [
    ("seed","s"), (if wrong then "other" else "seed", "last")]⟩],
    is.map (fun i => (key i, .decl .var ("x" ++ toString i) (.var (if i+1 == n then "last" else "s")))), []⟩
  let is := List.range n
  (⟨"entry", [owner "entry" is, init]⟩,
   ⟨"entry", [⟨"entry", [⟨"even",[]⟩,⟨"odd",[]⟩], [], []⟩, init,
      owner "even" (is.filter (fun i => i%2 == 0)), owner "odd" (is.filter (fun i => i%2 == 1))]⟩)

end EsmSplit.Approaches.Operations.SeededCopyWorkload

end
