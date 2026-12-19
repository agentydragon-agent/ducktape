module

public import Operations.InstalledExact
public import EsmSplit.CoreJS.OrderedRunComparison
public import EsmSplit.CoreJS.ThrowEquivalent

@[expose] public section

namespace EsmSplit.Approaches.Operations.MachineFuelBoundary

open CoreJS CoreJS.LinkedBehavior

-- Each expression visits four literals and three comma operators. Their
-- evaluation depths differ: the left spine is one level deeper.
def two : Expr := .seq .null .null
def deep : Stmt := .expr (.seq (.seq two .null) .null)
def shallow : Stmt := .throw (.seq two two)
def live : Nat × Stmt := (2, .varDecl "live")

def source : Program :=
  ⟨"entry.mjs", [⟨"entry.mjs", [], [(0, deep), (1, shallow), live], [("live", "live")]⟩]⟩

-- Move just statement 1 into a module imported before the entry body.
def moved : Program :=
  ⟨"entry.mjs", [⟨"entry.mjs", [⟨"throw.mjs", []⟩], [(0, deep), live], [("live", "live")]⟩,
    ⟨"throw.mjs", [], [(1, shallow)], []⟩]⟩

theorem sortThree {α : Type} (a b c : α) (swap : Bool) :
    (if swap then [(1, b), (0, a), (2, c)] else [(0, a), (1, b), (2, c)]).mergeSort
      (fun (x y : Nat × α) => decide (x.1 ≤ y.1)) = [(0, a), (1, b), (2, c)] := by
  let input := if swap then [(1, b), (0, a), (2, c)] else [(0, a), (1, b), (2, c)]
  have perm : input.Perm [(0, a), (1, b), (2, c)] := by
    cases swap
    · exact .refl _
    · exact .swap _ _ _
  have hp := (List.mergeSort_perm input (fun x y => decide (x.1 ≤ y.1))).trans perm
  refine hp.eq_of_pairwise (le := fun x y => x.1 ≤ y.1) (fun x y hx hy h k => ?_) ?_ (by simp)
  · have hx' := hp.mem_iff.mp hx
    simp only [List.mem_cons, List.not_mem_nil, or_false] at hx' hy
    rcases hx' with rfl | rfl | rfl <;> rcases hy with rfl | rfl | rfl <;> first | rfl | contradiction
  · exact (List.pairwise_mergeSort (fun _ _ _ h k => by simp at h k ⊢; omega)
      (fun _ _ => by simp; omega) _).imp fun h => by simpa using h

def ready (w : World) (d : Display) : State w :=
  { initialState w 3 d with cells := #[#[], #[], #[], #[⟨some .undef, true⟩]] }

def entryEnv : Env := ⟨[("live", ⟨3, 0⟩)], .undef, none⟩

def left (w : World) (d : Display) : CheckedLink source w d := by
  refine ⟨[(source.modules[0], entryEnv)], ready w d, ?_⟩
  have tops : source.tops = [(0, deep), (1, shallow), live] :=
    sortThree deep shallow live.2 false
  have ids : (checkIdentities [(0, deep), (1, shallow), live] : M w Unit) = pure () := by
    simp [checkIdentities, live]
  simp only [link, linkUsingScopes, tops, ids, pure_bind, M.bind_apply]
  change (do initFunctions _; pure _) _ = _
  let linked : List (CoreJS.Module × Env) := [(source.modules[0], entryEnv)]
  have sorted : (unitsOf linked).mergeSort (fun x y => decide (x.id ≤ y.id)) =
      [(0, deep, entryEnv), (1, shallow, entryEnv), (2, live.2, entryEnv)] :=
    sortThree (deep, entryEnv) (shallow, entryEnv) (live.2, entryEnv) false
  change (do initFunctions ((unitsOf linked).mergeSort _); pure linked) _ = _
  rw [sorted]
  rfl

def right (w : World) (d : Display) : CheckedLink moved w d := by
  refine ⟨[(moved.modules[1], ⟨[], .undef, none⟩), (moved.modules[0], entryEnv)], ready w d, ?_⟩
  have tops : moved.tops = [(0, deep), (1, shallow), live] :=
    sortThree deep shallow live.2 true
  have ids : (checkIdentities [(0, deep), (1, shallow), live] : M w Unit) = pure () := by
    simp [checkIdentities, live]
  simp only [link, linkUsingScopes, tops, ids, pure_bind, M.bind_apply]
  change (do initFunctions _; pure _) _ = _
  let linked : List (CoreJS.Module × Env) := [(moved.modules[1], ⟨[], .undef, none⟩), (moved.modules[0], entryEnv)]
  have sorted : (unitsOf linked).mergeSort (fun x y => decide (x.id ≤ y.id)) =
      [(0, deep, entryEnv), (1, shallow, ⟨[], .undef, none⟩), (2, live.2, entryEnv)] :=
    sortThree (deep, entryEnv) (shallow, ⟨[], .undef, none⟩) (live.2, entryEnv) true
  change (do initFunctions ((unitsOf linked).mergeSort _); pure linked) _ = _
  rw [sorted]
  rfl

/-- Each statement takes thirteen ticks: entry, four literals, three comma
entries and their resumes, the statement result, and the final stop check. Before the
throw can finish, either order gives fuel. Afterwards both throw in region 2. -/
private theorem machineRows (w : World) (s : State w) (env other : Env) (tail : List LinkedUnit) (n : Nat) :
    Machine.runUnits n ((0, deep, env) :: (1, shallow, env) :: tail) s =
      Machine.runUnits n ((1, shallow, other) :: (0, deep, env) :: tail) s := by
  rcases n with _ | _ | _ | _ | _ | _ | _ | _ | _ | _ | _ | _ | _ | n <;> rfl

private theorem machine (ps : List HostPromise) : MachineFamily.CheckedFor (HostPromise.Worlds ps) source moved := by
  refine ⟨(CheckedProbePair.mk (left _ _) (right _ _)).sameExports rfl, ?_⟩
  intro w _ d n
  simp only [beforeJobs, M.bind_apply, (left w d).equation, (right w d).equation]
  exact machineRows w _ _ _ _ n

private theorem publicCells : PreservesPublicExports source.modules source moved := by
  intro w d l r owner member cells found
  have hl := (Res.ok.inj (l.equation.symm.trans (left w d).equation)).1
  have hr := (Res.ok.inj (r.equation.symm.trans (right w d).equation)).1
  rcases List.mem_singleton.mp member with rfl
  refine ⟨cells, ?_, List.Perm.refl _⟩
  rw [hl] at found
  rw [hr]
  exact found

/-- At recursive fuel four the entry exhausts its depth on the pure statement.
The moved program reaches the throw of null at the same bound. -/
private theorem mismatch {ps : List HostPromise} {w : World} (hw : HostPromise.Worlds ps w) :
    ¬ Strength.Holds .allOutcomes (HostPromise.Worlds ps) source moved := by
  intro same
  have eq := same w hw [] 4
  rw [run_after_link 4 (left _ _), run_after_link 4 (right _ _)] at eq
  change Res.fuel = Res.throw Val.null _ at eq
  cases eq

/-- Even with checked links, equal ready states and the original module's
public live cell, the machine contract does not entail recursive all-outcomes. -/
theorem counterexample {ps : List HostPromise} {w : World} (hw : HostPromise.Worlds ps w) :
    Nonempty (CheckedProbePair source moved) ∧
    (left World.probe []).ready = (right World.probe []).ready ∧
    InstalledExact ps source.modules source moved ∧
    ¬ Strength.Holds .allOutcomes (HostPromise.Worlds ps) source moved :=
  ⟨⟨⟨left _ _, right _ _⟩⟩, rfl, ⟨machine ps, publicCells⟩, mismatch hw⟩

/-- A producer retaining ordered links already has the recursive proof. The
example rules out that structural witness as well as the semantic conclusion. -/
theorem notOrdered : ¬ HoistedFunctionLink.OrderedLinks source moved :=
  fun links => (counterexample (ps := []) (w := World.probe) (by simp [HostPromise.Worlds])).2.2.2
    (fun w _ => links.equalRuns w)

end EsmSplit.Approaches.Operations.MachineFuelBoundary

end
