module

public import Operations.ProjectedThrow

public section

namespace EsmSplit.Approaches.Operations.PrivateThrow
open CoreJS CoreJS.LinkedBehavior CoreJS.LinkedBehavior.JobObservation

/-- Lift the framed exits through both checked links. Abrupt completion skips the
checkpoint, so its pending jobs are observed in the state that actually threw. -/
theorem Checked.exits {pair : CheckedProbePair p q} (h : Checked pair) (w : World) (d : Display) :
    ∃ v s t, Machine.Suspending.Ends w d p (.throw v s) ∧
      Machine.Suspending.Ends w d q (.throw v t) ∧ snapshot s v = snapshot t v := by
  obtain ⟨v,s,t,left,right,same⟩ := h.rows.machine w d 0
  refine ⟨v,s,t, ⟨4, ?_, by simp⟩, ⟨4, ?_, by simp⟩, same⟩
  · simp only [Machine.runProgram, M.bind_apply, link_from_probe pair.before w d, left]
  · simp only [Machine.runProgram, M.bind_apply, link_from_probe pair.after w d, ← h.initial, right]

theorem Checked.equivalent {pair : CheckedProbePair p q} (h : Checked pair) (ps : List HostPromise) :
    Machine.Suspending.Equivalent .upToStop (HostPromise.Worlds ps) p q := by
  apply (h.endings ps).2.withStop
  intro w _ d obs
  obtain ⟨_,_,_,left,right,same⟩ := h.exits w d
  rw [Machine.Suspending.reaches_iff left, Machine.Suspending.reaches_iff right]
  simp only [Observes, same]

end EsmSplit.Approaches.Operations.PrivateThrow
end
