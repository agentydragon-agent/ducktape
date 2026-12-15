module

public import EsmSplit.CoreJS.Eval

public section

namespace CoreJS.StringReplace

variable {W : World}

theorem unhooked_iff (s : State W) :
    unhooked s = true ↔ s.RootOwnAbsent (.symbol (.wellKnown .replace)) := by
  cases found : s.objAt objectProto <;> simp [unhooked, State.RootOwnAbsent, found, and_assoc]

/-- Primitive receiver and two primitive strings are sufficient for the
ordinary dispatcher to consult the current heap without a world call. -/
theorem direct (s : State W) (n : Nat) (text search replacement : JSString) :
    callFn (n + 1) (.host "String.prototype.replace") (.str text) [.str search, .str replacement] s =
      run text search replacement s := by
  rfl

theorem exact_result (s : State W) (n : Nat) (text search replacement result : JSString) (t : State W) :
    callFn (n + 1) (.host "String.prototype.replace") (.str text) [.str search, .str replacement] s =
      .ok (.str result) t ↔
    s.RootOwnAbsent (.symbol (.wellKnown .replace)) ∧
      replace text search replacement = some result ∧ s = t := by
  rw [direct, ← unhooked_iff]
  cases guard : unhooked s <;> cases answer : replace text search replacement <;>
    simp [run, guard, answer]

end CoreJS.StringReplace

end
