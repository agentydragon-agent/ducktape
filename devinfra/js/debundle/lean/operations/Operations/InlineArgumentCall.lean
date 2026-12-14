module

public import Operations.InlineArgument
public import Operations.ReturnArgument
import EsmSplit.CoreJS.Schedule

public section

namespace EsmSplit.Approaches.Operations.InlineArgument

open CoreJS ModuleFiles LiveClosureSource SourceAllocation

variable {p : CallableReceiver.Plan} {tree : Readback} {c : SourceReplayWorld.Certified p tree}
    {program : Program} {fuel index : Nat}

/-- Compare the receiver to the freshly allocated object at the actual
intrinsic, without calling the closure or evaluating its body. -/
def read (r : Row c program fuel index) (a : Addr) : M World.probe Val := fun s =>
  if a = r.addr then
    match SyntaxMatch.optionEq StateMatch.objMatch (s.objAt a) (r.created.objAt r.addr) with
    | some _ => LiveClosureSource.read c.view a s
    | none => .unknown (.model "changed inline closure") s
  else .unknown (.model "different inline receiver") s

theorem exact_read (r : Row c program fuel index) {a s t v}
    (ok : read r a s = .ok v t) :
    a = r.addr ∧ r.before.objAt a = none ∧ s.objAt a = r.created.objAt r.addr ∧
      Live s a r.env r.fn ∧ r.fn.sourceSite = some (r.id, r.part) ∧
      v = .str r.text ∧ t = s := by
  unfold read at ok
  split at ok
  · rename_i addr
    subst a
    split at ok
    · rename_i same _
      have live := r.fresh.2
      have current : Live s r.addr r.env r.fn := by
        unfold Live at live ⊢
        rw [same.down]
        exact live
      have hit : dispatch c.view 1 (.obj functionToString) (.obj r.addr) [] s = .ok v t := by
        simpa only [dispatch, ↓reduceIte] using ok
      obtain ⟨state, _, receiver, f, scope, fields, key, e, _, _, _, found, _, code, _, site, row, value⟩ :=
        dispatch_exact c.view hit
      rw [(current.unique found code).1, r.site] at site
      have eq := Option.some.inj site
      subst key
      rw [r.source] at row
      exact ⟨rfl, r.fresh.1, same.down, current, r.site, by rw [value, Option.some.inj row], state⟩
    · contradiction
  · contradiction

def invoke : Option (Row c program fuel index) → Nat → Call World.probe
  | none => ReturnArgument.call (p := p) (tree := tree) none
  | some r =>
    let convert := RecursiveSource.callUsing callSite (some (read r))
    RecursiveSource.callUsing (ReturnArgument.siteUsing convert) (some (read r))

theorem intrinsic (r : Row c program fuel index) (n : Nat) (a : Addr) (args : List Val) :
    invoke (some r) (n + 1) (.obj functionToString) (.obj a) args = read r a ∧
    RecursiveSource.callUsing callSite (some (read r)) (n + 1)
      (.obj functionToString) (.obj a) args = read r a :=
  ⟨RecursiveSource.intrinsic_using _ _ _ _ _, RecursiveSource.intrinsic_using _ _ _ _ _⟩

/-- Only the selected unit can consume this evidence. Use the same
stock prefix as derivation, then resume stock execution after it. -/
private def focus (call : Nat → Call World.probe) (n : Nat) : List LinkedUnit → M World.probe Unit
  | [] => pure ()
  | (id, stmt, env) :: rest => do
    let _ ← inRegion id (step call n env stmt)
    runUnits n rest

def run (c : SourceReplayWorld.Certified p tree) (program : Program) (fuel index : Nat)
    (evidence : Option (Row c program fuel index)) : Res World.probe Unit :=
  (do
    let us := unitsOf (← link program)
    runUnits fuel (us.take index)
    focus (invoke evidence) fuel (us.drop index))
    (initialState World.probe program.regions p.final.startupDisplay)

theorem run_stock (c : SourceReplayWorld.Certified p tree) (program : Program) (fuel index : Nat) :
    run c program fuel index none = runProgram World.probe p.final.startupDisplay fuel program := by
  have hr : rhs (W := World.probe) callFn = evalExpr := by
    funext n env e
    cases n <;> cases e <;> rfl
  have hs : step (W := World.probe) callFn = execStmt := by
    funext n env stmt
    cases n <;> cases stmt <;> try rfl
    case decl k x e => cases k <;> simp only [step, hr, execStmt]
  have hf : focus callFn fuel = runUnits fuel := by
    funext us
    match us with
    | [] => rfl
    | (id, stmt, env) :: rest => simp only [focus, hs, runUnits, runUnit]
  have off : invoke (c := c) (program := program) (fuel := fuel) (index := index) none = callFn :=
    funext ReturnArgument.call_stock
  simp only [run, off, hf, ← runUnits_append, List.take_append_drop, runProgram]

end EsmSplit.Approaches.Operations.InlineArgument

end
