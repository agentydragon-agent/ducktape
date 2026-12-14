module

public import Operations.RecursiveSource
public import Operations.SourceEvidence
public import EsmSplit.CoreJS.HoistedFunctionLink

public section

namespace EsmSplit.Approaches.Operations.SourceReplayWorld

open CoreJS CoreJS.LinkedBehavior ModuleFiles LiveClosureSource

variable {W : World} (call : Nat → Call W)

/-- Open only the final dispatch. The receiver, key, arguments and binary
operands use the same free cells, including when their evaluation stops. -/
private theorem rhs_same (n : Nat) (e : Expr) {a b : Env} (h : Agree e.free a b) :
    rhs call n a e = rhs call n b e := by
  cases n with
  | zero => rfl
  | succ n =>
    have stock := (same (W := W) (n+1)).expr a b e h
    cases e <;> simp only [rhs, callSite] <;> try exact stock
    case call f args =>
      simp only [Expr.free] at h
      rw [(same n).expr a b f (h.mono fun _ mem => by simp [mem]),
          (same n).args a b args (h.mono fun _ mem => by simp [mem])]
    case callMethod o k args =>
      simp only [Expr.free] at h
      rw [(same n).expr a b o (h.mono fun _ mem => by simp [mem]),
          (same n).expr a b k (h.mono fun _ mem => by simp [mem]),
          (same n).args a b args (h.mono fun _ mem => by simp [mem])]
    case binary op x y =>
      simp only [Expr.free] at h
      rw [(same n).expr a b x (h.mono fun _ mem => by simp [mem]),
          (same n).expr a b y (h.mono fun _ mem => by simp [mem])]

private theorem step_same (n : Nat) (s : CoreJS.Stmt) {a b : Env} (h : Agree s.free a b) :
    step call n a s = step call n b s := by
  unfold step
  split
  next n x e =>
    simp only [CoreJS.Stmt.free] at h
    rw [rhs_same call n e (h.mono fun _ mem => by simp [mem])]
    exact M.bind_congr rfl fun v => by rw [initVar_agree (h.vars x (by simp)) v]
  next n x e =>
    simp only [CoreJS.Stmt.free] at h
    have agree : Agree e.free a b := h.mono fun _ mem => by simp [mem]
    have sameRhs : varRhs call n a e = varRhs call n b e := by
      cases n with
      | zero => rfl
      | succ n =>
        cases e <;> first | exact rhs_same call (n+1) _ agree | exact (same (n+1)).expr _ _ _ agree
    rw [sameRhs]
    exact M.bind_congr rfl fun v => by rw [writeVar_agree (h.vars x (by simp)) v]
  next => exact (same _).stmt _ _ _ h

theorem units_same (n : Nat) {xs ys : List LinkedUnit} (h : SameUnits xs ys) :
    units call n xs = units call n ys := by
  induction h with
  | nil => rfl
  | @cons u v _ _ matchUnit _ ih =>
    obtain ⟨id, stmt, env⟩ := u
    obtain ⟨id', stmt', env'⟩ := v
    obtain ⟨ids, stmts, agree⟩ := matchUnit
    dsimp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env] at ids stmts agree
    subst id'
    subst stmt'
    rw [units, units, step_same call n stmt agree, ih]

private theorem active (n : Nat) (xs : List LinkedUnit) (s : State W) (root : s.region = 0) :
    units call (n+1) xs s = units call (n+1) (xs.filter fun u => !u.stmt.inert) s := by
  induction xs generalizing s with
  | nil => rfl
  | cons u us ih =>
    obtain ⟨id, stmt, env⟩ := u
    cases inert : stmt.inert with
    | true =>
      have idle : step call (n+1) env stmt = execStmt (n+1) env stmt := by
        unfold step
        split
        · cases inert
        · cases inert
        · rfl
      have skip : inRegion id (step call (n+1) env stmt) s = .ok .normal s := by
        rw [idle]
        simp only [CoreJS.inRegion, M.bind_apply, modifyState, execStmt_inert inert, pure]
        cases s
        simp_all
        rfl
      simpa only [units, M.bind_apply, skip, List.filter_cons, LinkedUnit.stmt, inert,
        Bool.not_true, Bool.false_eq_true, ↓reduceIte] using ih s root
    | false =>
      simp only [List.filter_cons, LinkedUnit.stmt, inert, Bool.not_false, ↓reduceIte, units, M.bind_apply]
      cases h : inRegion id (step call (n+1) env stmt) s with
      | ok flow next =>
        obtain ⟨_, _, rfl⟩ := inRegion_ok_state h
        exact ih _ rfl
      | _ => rfl

/-- Reduce the two runs to the active units. At zero fuel even an inert
first row exhausts the evaluator, so compare emptiness before filtering. -/
theorem linked {source candidate : Program} (pair : CheckedProbePair source candidate)
    (ready : pair.before.ready = pair.after.ready) (root : pair.before.ready.region = 0)
    (empty : (unitsOf pair.before.linked).isEmpty = (unitsOf pair.after.linked).isEmpty)
    (d : Display) (fuel : Nat)
    (schedule : ∀ n,
      units call (n+1) ((unitsOf pair.before.linked).filter fun u => !u.stmt.inert)
          (linkState W d pair.before.ready) =
        units call (n+1) ((unitsOf pair.after.linked).filter fun u => !u.stmt.inert)
          (linkState W d pair.before.ready)) :
    run call d fuel source = run call d fuel candidate := by
  simp only [run, M.bind_apply, link_from_probe pair.before W d, link_from_probe pair.after W d]
  rw [← ready]
  cases fuel with
  | zero =>
    have zero (xs : List LinkedUnit) (s : State W) : units call 0 xs s =
        if xs.isEmpty then .ok () s else .fuel := by
      cases xs <;> rfl
    rw [zero, zero, empty]
  | succ n =>
    rw [active call n (unitsOf pair.before.linked) _ root,
        active call n (unitsOf pair.after.linked) _ root]
    exact schedule n

/-- Dispatch can consult or change any part of the machine. Both sides
supply the same calls in the same state, including after abrupt effects. -/
theorem ordered {source candidate : Program}
    (links : HoistedFunctionLink.OrderedLinks source candidate) (d : Display) (fuel : Nat) :
    run call d fuel source = run call d fuel candidate := by
  obtain ⟨pair, ready, root, empty, schedule, _⟩ := links
  exact linked call pair ready root empty d fuel fun _ => congrFun (units_same call _ schedule) _

/-- Physical readback fixes both the installed graph and the complete view.
No reference run, termination assumption or post-run state comparison. -/
theorem physical {p : CallableReceiver.Plan} {tree : Readback}
    (j : SourceEvidence.Joined p tree)
    (tag : (p.final.layout.proof matches .ordered _) = true)
    {candidate : Program}
    (decoded : (GraphRealization.decode p.input p.final tree >>=
      (LinkedInput.installTemplates · p.final.templates)) = .ok candidate) :
    SourceEvidence.projection p p.final.startupDisplay = some j.view.rows ∧
    SameExports p.initial.installed candidate ∧
    ∀ (world : World) (fuel : Nat),
      let start := run (RecursiveSource.call (W := world) (some j.view)) p.final.startupDisplay fuel
      start p.initial.installed = start candidate := by
  have sameCandidate := Except.ok.inj (decoded.symm.trans j.gate.toChecked.installed)
  subst candidate
  have links := GraphState.applyAll_orderedLinks p.moved (by
    cases h : p.final.layout.proof <;> simp [h] at tag ⊢)
  exact ⟨j.rows.1, links.sameExports, fun _ _ => ordered _ links _ _⟩

/-- Evidence for the physical candidate, independent of any diagnostic
execution. In particular it also covers programs that stop on both sides. -/
structure Certified (p : CallableReceiver.Plan) (tree : Readback) where
  joined : SourceEvidence.Joined p tree
  candidate : Program
  decoded : (GraphRealization.decode p.input p.final tree >>=
    (LinkedInput.installTemplates · p.final.templates)) = .ok candidate
  whole : SourceEvidence.projection p p.final.startupDisplay = some joined.view.rows
  exports : SameExports p.initial.installed candidate
  runs : ∀ (world : World) (fuel : Nat),
    let start := run (RecursiveSource.call (W := world) (some joined.view)) p.final.startupDisplay fuel
    start p.initial.installed = start candidate

def check (p : CallableReceiver.Plan) (tree : Readback) : Except String (Certified p tree) := do
  let joined ← SourceEvidence.check p tree
  if tag : (p.final.layout.proof matches .ordered _) = true then
    match decoded : GraphRealization.decode p.input p.final tree >>=
        (LinkedInput.installTemplates · p.final.templates) with
    | .error why => throw why
    | .ok candidate =>
      have facts := physical joined (by cases h : p.final.layout.proof <;> simp [h] at tag ⊢) decoded
      return ⟨joined, candidate, decoded, facts.1, facts.2.1, facts.2.2⟩
  else throw "source replay requires ordered links"

end EsmSplit.Approaches.Operations.SourceReplayWorld

end
