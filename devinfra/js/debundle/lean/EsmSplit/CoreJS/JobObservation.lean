module

public import EsmSplit.CoreJS.HostObservation
public import EsmSplit.CoreJS.ThrowEquivalent

@[expose] public section

/-!
Extra observations for synchronous exits with queued jobs. The queue
records order, multiplicity and scalar arguments. Its pointers also
retain heap nodes, including binding cells captured by a handler.
This compares saved work without running it.
-/

namespace CoreJS

namespace LinkedBehavior.JobObservation

variable {W : World}
variable {point : Checkpoint} {r : Res W Unit} {obs : Observation W}

theorem snapshot_pendingCell {s : State W} {kind capability handler arg obj frames promise rejected frame cell binding}
    (queued : Job.reaction kind capability (some (.obj handler)) arg ∈ s.jobs)
    (found : s.objAt handler = some obj)
    (saved : obj.code = some (.awaitContinuation frames promise rejected))
    (paused : frame ∈ frames) (capture : HeapNode.cell cell ∈ Frame.nodes frame)
    (live : s.cellAt cell = some binding) (v : Val) :
    (snapshot s v).retained (.cell cell) = some (.inr binding) := by
  have root : Retained s (.obj handler) :=
    .root queued (by simp [Job.nodes, Val.nodes])
  have kept : Retained s (.cell cell) := root.edge (.obj found (by
    have member : HeapNode.cell cell ∈ frames.flatMap Frame.nodes := List.mem_flatMap.mpr ⟨frame, paused, capture⟩
    simp [Obj.nodes, saved, Code.nodes, member]))
  change retainedView s _ = _
  rw [retainedView, ite_eq_left kept]
  simp [content, live]

/-- Legacy model stops do not constrain the FIFO. Only embed a legacy
stop as an empty snapshot if this particular stop has no queued work. -/
theorem stop_empty {out world view}
    (empty : ∀ why s, r = .unknown why s → s.jobs = #[]) :
    ObservesAt point r (.abrupt .stop ⟨out, world, view, #[], fun _ => none⟩) ↔
      r.StopsWith out world view := by
  cases r with
  | throw v s => cases v <;> simp [ObservesAt, Observes, Val.engineError, snapshot_empty, Res.StopsWith, and_assoc]
  | unknown why s => simp [ObservesAt, Observes, snapshot_empty, Res.StopsWith, empty why s rfl, and_assoc]
  | _ => simp [ObservesAt, Observes, Res.StopsWith]

def Reaches (w : World) (d : Display) (p : Program) (exit : Exit) (obs : Snapshot w) : Prop :=
  ∃ n, Observes (runProgram w d n p) exit obs

theorem reaches_iff {w : World} {d : Display} {p : Program} {r : Res w Unit}
    (done : Ends w d p r) {exit obs} :
    Reaches w d p exit obs ↔ Observes r exit obs := by
  constructor
  · rintro ⟨n, seen⟩
    have nf : runProgram w d n p ≠ .fuel := by
      intro fuel
      rw [fuel] at seen
      exact seen
    rw [done.unique ⟨n, rfl, nf⟩]
    exact seen
  · obtain ⟨n, run, _⟩ := done
    exact fun seen => ⟨n, by rw [run]; exact seen⟩

/-- Preserve all existing obligations. In particular an unknown with
pending jobs is still observable as an ordinary stop, whereas an engine
error with pending jobs is absent from the old stop relation. -/
def Equivalent (worlds : World → Prop) (a b : Program) : Prop :=
  Strength.upToStop.Holds worlds a b ∧
  ∀ w, worlds w → ∀ d exit (obs : Snapshot w), obs.jobs ≠ #[] →
    (Reaches w d a exit obs ↔ Reaches w d b exit obs)

/-- With an empty FIFO the user observation is exactly the existing one. -/
theorem user_empty {w : World} {d : Display} {p : Program} {v : Val} {out world view} :
    Reaches w d p (.user v) ⟨out, world, view, #[], fun _ => none⟩ ↔
      ThrowsWith w d p v out world view := by
  rfl

/-- Only the engine-error branch of the original stop observer requires
an empty queue. A model stop can still have pending jobs. -/
theorem engine_empty {s : State W} {kind msg out world view} :
    Observes (.throw (.error kind msg) s) .stop ⟨out, world, view, #[], fun _ => none⟩ ↔
      (Res.throw (.error kind msg) s : Res W Unit).StopsWith out world view := by
  simp [Observes, Val.engineError, snapshot_empty, Res.StopsWith, and_assoc]

/-- Only abrupt and unknown results need a queue premise. Normal results
already compare the full final state. -/
def EmptyAtExit (worlds : World → Prop) (p : Program) : Prop :=
  ∀ w, worlds w → ∀ d n, match runProgram w d n p with
    | .throw _ t | .unknown _ t => t.jobs = #[]
    | _ => True

private theorem absent {worlds : World → Prop} {p : Program} (empty : EmptyAtExit worlds p)
    {w : World} (hw : worlds w) {d exit} {obs : Snapshot w} (pending : obs.jobs ≠ #[]) :
    ¬ Reaches w d p exit obs := by
  rintro ⟨n, seen⟩
  have noJobs := empty w hw d n
  cases run : runProgram w d n p <;> simp only [run, Observes] at seen noJobs
  all_goals first | contradiction | exact pending ((congrArg Snapshot.jobs seen.2).symm.trans noJobs)

theorem equivalent_of_empty {worlds : World → Prop} {a b : Program}
    (left : EmptyAtExit worlds a) (right : EmptyAtExit worlds b) :
    Equivalent worlds a b ↔ Strength.upToStop.Holds worlds a b := by
  refine ⟨And.left, fun h => ⟨h, ?_⟩⟩
  intro w hw d exit obs pending
  exact iff_of_false (absent left hw pending) (absent right hw pending)

theorem of_allOutcomes {worlds : World → Prop} {a b : Program}
    (h : ScheduleEquivalent .allOutcomes worlds a b) : Equivalent worlds a b := by
  refine ⟨⟨preserves_of_runs h, stopEquivalent_of_runs h⟩, ?_⟩
  intro w hw d exit obs _
  simp only [Reaches, h w hw d]

end LinkedBehavior.JobObservation
end CoreJS

end
