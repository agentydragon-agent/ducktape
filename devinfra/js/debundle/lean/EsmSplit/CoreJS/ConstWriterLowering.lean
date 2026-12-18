module

public import EsmSplit.CoreJS.ConstWriterEntry
public import EsmSplit.CoreJS.SyntaxMatch
public import EsmSplit.CoreJS.Runtime.EvalOps

@[expose] public section

namespace CoreJS.ConstWriterLowering

open ConstWriterEntry LinkedBehavior

/-- Inspect the entire input, including modules outside the execution order.
An entry that just reexports a co-moved pair contributes no body. -/
def bodies (p : Program) :=
  p.modules.filterMap fun m => if m.body.isEmpty then none else some m.body

/-- Both forms keep the original identities, function name and source site. -/
def rows {p : Program} (h : Source p) (target : Target) : List (Nat × Stmt) :=
  [(h.initId, .decl .const h.x (.num h.n)),
   (h.writerId, .funDecl (.mk h.label .normal h.self []
      [.expr (.assign target (.num h.m))] h.site))]

/-- The actual linked source supplies both the initialized address and the
captured address. Check the *unlinked* bodies too: a hidden third unit or a
writer in a different module must not acquire this local representation. -/
structure Local (p : Program) where
  source : Source p
  exactBody : bodies p = [rows source (.var source.x)]

def check? (p : Program) : Option (Local p) := do
  -- Avoid linking unrelated programs or an already frozen import.
  let [[(_, .decl .const _ (.num _)),
        (_, .funDecl (.mk _ .normal _ [] [.expr (.assign (.var _) (.num _))] _))]] := bodies p
    | none
  let h ← ConstWriterEntry.check? p
  let ⟨same⟩ ← SyntaxMatch.listEq (SyntaxMatch.listEq SyntaxMatch.unitEq)
    (bodies p) [rows h (.var h.x)]
  return ⟨h, same⟩

def Local.program {p : Program} (h : Local p) : Program :=
  {p with modules := p.modules.map fun m =>
    if m.body.isEmpty then m else {m with body := rows h.source (.frozen h.source.x)}}

/-- Run separately on each raw decode. Failure keeps the original targets
(in particular any early local assignment still goes through writeVar). -/
def lower (p : Program) : Program :=
  match check? p with
  | none => p
  | some h => h.program

/-- A changed result always carries entry evidence for this very input. -/
theorem lower_changed {p : Program} (changed : lower p ≠ p) :
    ∃ h : Local p, check? p = some h ∧ lower p = h.program := by
  cases eq : check? p with
  | none => exact False.elim (changed (by simp [lower, eq]))
  | some h => exact ⟨h, rfl, by simp [lower, eq]⟩

/-- Strict PutValue, including error creation in the caller's realm.
The live value matters: a fresh immutable cell would throw ReferenceError. -/
theorem put_initialized {w : World} {s : State w} {env : Env} {x : Name}
    {addr : Addr} {old : Val} (bound : env.vars.lookup x = some addr)
    (live : s.cellAt addr = some ⟨some old, false⟩) (call : Call w) (v : Val) :
    putRef call env (.name x) v s = putRef call env (.frozen x) v s := by
  simp only [putRef, writeVar, bound, M.bind_apply, getState, live]
  rfl

/-- At the writer's captured address after normal startup, either reference
produces the same strict assignment error, including the resulting state. -/
theorem Local.put {p : Program} (h : Local p) (w : World) (d : Display)
    (call : Call w) :
    let src := h.source
    putRef call src.closed (.name src.x) (.num src.m) (src.after w d) =
      putRef call src.closed (.frozen src.x) (.num src.m) (src.after w d) :=
  put_initialized h.source.captures (h.source.initialized w d) call _

end CoreJS.ConstWriterLowering

end
