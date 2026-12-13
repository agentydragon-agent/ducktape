module

public import EsmSplit.CoreJS.Eval
public import EsmSplit.CoreJS.Runtime.ECMAScript.Startup

public section

/-! Refusal boundary for a VM without evidence that it permits compilation.

The Node fixture in `denied_compilation_test.mjs` observes a *fresh* EvalError
when the original Function is its own new target with one empty primitive
string and the VM explicitly denies compilation. Other arguments can run
user code before the policy check. Replacing the constructor can avoid it.

The bare world's disabled flag does not assert that denial. A catch cannot
turn missing permission into a negative answer. Nor can a terminal throw
reply by itself allocate a fresh JS heap object. The current native error
prototypes cover TypeError and RangeError; the ordinary Error registry only
stores a message. Neither supplies the realm's EvalError prototype. -/

namespace EsmSplit.Approaches.Operations

open CoreJS

/-- Even during reentry, at the actual evaluator conversation boundary, no
compilation permission means a stop with unchanged state. -/
theorem function_no_permission_stop (config : ECMAScriptStartup.Config)
    (s : State (ECMAScriptStartup.world config false)) (fuel code : Nat)
    (cells : List (Option Addr)) (receiver : WVal) (args : List WVal) :
    attempt (converse (fuel + 1) code cells (.host IntrinsicName.function receiver args true)) s =
      .unknown (.world "unimplemented host constructor %Function%") s := by
  have declined : talk (.host IntrinsicName.function receiver args true) s =
      .ok (.unknown "unimplemented host constructor %Function%") s := by
    simp only [talk, ECMAScriptStartup.world, HostDispatch.talk, ECMAScriptStartup.function_disabled]
    rfl
  rw [converse]
  simp only [attempt, conversationStep, M.bind_apply, declined]
  rfl

/-- A throw reply that decodes to a heap object must reuse a handed object.
A fresh exception needs allocation or a separate faithful host identity.
This does not rule out a multi-step conversation. -/
theorem direct_throw_reuses_object {W : World} {s t : State W} {v : WVal} {a : Addr}
    (caught : attempt (do throwVal (← fromW v) : M W Val) s = .ok (.error (.obj a)) t) :
    t = s ∧ ∃ k : Nat, s.world.handed[k]? = some a := by
  simp only [attempt, M.bind_apply, throwVal] at caught
  cases v with
  | prim p => cases p <;> cases caught
  | handle k =>
    cases h : s.world.handed[k]? with
    | none => simp [fromW, h] at caught
    | some b =>
      simp [fromW, h] at caught
      obtain ⟨rfl, rfl⟩ := caught
      exact ⟨rfl, k, h⟩
  | _ => cases caught

end EsmSplit.Approaches.Operations

end
