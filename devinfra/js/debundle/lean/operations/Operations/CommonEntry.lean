module

public import Operations.LiteralView
public import Operations.CommonPrefix
public import Operations.ProjectedSuffix
public import Operations.ReachedCallInterval

public section

namespace EsmSplit.Approaches.Operations.CommonValidator

open CoreJS CoreJS.LinkedBehavior

/-- Pick the source summary from the actual linked syntax after alignment.
Both producers must finish the same checked plan; neither may retry a refusal. -/
def chooseView {p q} {pair : CheckedProbePair p q} (prep : ScalarSchedule.PreparedSlots pair) :
    Except String (View pair) :=
  LiteralView.choose prep fun _ => do
    let cut := ProjectedSuffix.split prep.index.sourceKeys.toList prep.index.targetKeys.toList
    let n := cut.left.length
    let row := slotRow prep
    -- A named call in the common tail is a barrier, not the moved call.
    for i in [:n] do
      if let .decl .const _ (.call (.var _) []) := (row i).stmt then
        return ReachedCallInterval.prepareAt prep i
    return arithmeticPrefix prep n

def checkDetailed (pair : CheckedProbePair p q) : Except ScheduleFrontier.ScheduleIndex.Failure (Result p q) :=
  checkViewDetailed pair chooseView

theorem checkDetailed_sound {pair : CheckedProbePair p q} {msg b}
    (failed : checkDetailed pair = .error (.conflict msg b)) :
    ∃ prep v, ScalarSchedule.prepare pair = .ok prep ∧ chooseView prep = .ok v ∧ v.Valid b :=
  checkViewDetailed_sound failed

@[expose] def check (pair : CheckedProbePair p q) : Except String (Result p q) :=
  (checkDetailed pair).mapError ScheduleFrontier.ScheduleIndex.Failure.erase

theorem checkDetailed_erase (pair : CheckedProbePair p q) :
    (checkDetailed pair).mapError ScheduleFrontier.ScheduleIndex.Failure.erase = check pair := rfl

end EsmSplit.Approaches.Operations.CommonValidator

end
