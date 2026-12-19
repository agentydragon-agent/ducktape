module

public import Operations.LiteralView
public import Operations.CommonPrefix
public import Operations.ReachedCallInterval

public section

namespace EsmSplit.Approaches.Operations.CommonValidator

open CoreJS CoreJS.LinkedBehavior

/-- Pick the source summary from the actual linked syntax after alignment.
Both producers must finish the same checked plan; neither may retry a refusal. -/
def check (pair : CheckedProbePair p q) : Except String (Result p q) :=
  checkView pair fun a keys => LiteralView.choose pair a keys fun _ =>
    let cut := ProjectedSuffix.split (AlignedScalarRows.source pair) (AlignedScalarRows.target pair)
    let n := cut.left.length
    match (List.range n).find? (fun i => match (ScalarSchedule.unitAt pair i).stmt with
      | .decl .const _ (.call (.var _) []) => true
      | _ => false) with
    | some c => ReachedCallInterval.prepareAt pair c
    | none => arithmeticPrefix pair n

end EsmSplit.Approaches.Operations.CommonValidator

end
