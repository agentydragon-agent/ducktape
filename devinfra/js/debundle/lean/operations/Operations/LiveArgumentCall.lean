module

public import Operations.LiveArgumentOrigin
public import Operations.ReturnArgument

public section

namespace EsmSplit.Approaches.Operations.LiveArgumentOrigin

open CoreJS ModuleFiles LiveClosureSource

variable {p : CallableReceiver.Plan} {tree : Readback} {c : SourceReplayWorld.Certified p tree}
    {program : Program}

/-- Supply the same evidence to calls inside coercion and to recursive
returned calls. Empty evidence is a refusal, not the stock switch. -/
def conversion (rows : List (Row c program)) : Nat → Call World.probe :=
  RecursiveSource.callUsing callSite (some (read rows))

def invoke : Option (List (Row c program)) → Nat → Call World.probe
  | none => ReturnArgument.call (p := p) (tree := tree) none
  | some rows => RecursiveSource.callUsing (ReturnArgument.siteUsing (conversion rows)) (some (read rows))

theorem run_stock (display : Display) (n : Nat) (pr : Program) :
    run (invoke (c := c) (program := program) none) display n pr =
      runProgram World.probe display n pr := ReturnArgument.run_stock display n pr

theorem intrinsic (rows : List (Row c program)) (a : Addr) (n : Nat) :
    conversion rows (n + 1) (.obj functionToString) (.obj a) [] = read rows a ∧
    invoke (some rows) (n + 1) (.obj functionToString) (.obj a) [] = read rows a :=
  ⟨RecursiveSource.intrinsic_using _ _ _ _ _, RecursiveSource.intrinsic_using _ _ _ _ _⟩

theorem refused (rows : List (Row c program)) (a : Addr) (n : Nat) (s : State World.probe)
    (miss : rows.any (fun r => r.valid s a) = false) :
    conversion rows (n + 1) (.obj functionToString) (.obj a) [] s =
      .unknown (.model "unverified live allocation") s := by
  rw [(intrinsic rows a n).1]
  simp [read, miss]

end EsmSplit.Approaches.Operations.LiveArgumentOrigin

end
