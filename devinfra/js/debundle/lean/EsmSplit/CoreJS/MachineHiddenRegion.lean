module

public import EsmSplit.CoreJS.LinkedPivotStructure
public import EsmSplit.CoreJS.Machine
public import EsmSplit.CoreJS.Request.Frame

public section

namespace CoreJS

variable {w : World}

/-- Running in a unit's allocation region commutes with replacing the hidden
rows. Only success resets the active region. Throws and unknowns retain their
own exit state; fuel and promise failures carry no state to restore. -/
theorem ReachFrame.inRegion_restore {α : Type} {G q R cells A} {P : α → Prop} {m : M w α}
    (frame : ReachFrame G q R cells A P m) {id : Nat} (runs : Runs G q (id + 1))
    {s : State w} (access : Access cells A s) (H C) :
    inRegion id m (s.put q H C) = (inRegion id m s).put q H C ∧
      (inRegion id m s).Accessible cells A P := by
  let entry := { s with region := id + 1 }
  have ready : Access cells A entry := access.withRegion _
  have same := frame.replace entry H C ready runs
  have keep := frame.accessible entry ready runs
  rw [inRegion_result, inRegion_result]
  dsimp only [entry] at same keep
  change m { s.put q H C with region := id + 1 } = _ at same
  rw [same]
  cases result : m { s with region := id + 1 } with
  | ok v t =>
    rw [result] at keep
    exact ⟨rfl, keep.1, keep.2.withRegion 0⟩
  | throw | unknown | fuel | violated =>
    rw [result] at keep
    exact ⟨rfl, keep⟩

namespace Machine

open LinkedBehavior

variable {q n : Nat} {u : LinkedUnit} {P : Flow → Prop} {s : State w}

/-- Restore both rows around the full machine result, including abrupt exits. -/
theorem unit_restore_of_frame (outside : u.id + 1 ≠ q)
    (frame : ReachFrame (fun _ => True) q (fun _ => False) [] (Outside q) P
      (execStmt n u.env u.stmt : M w Flow))
    (access : Access [] (Outside q) s) (H C) :
    inRegion u.id (execStmt n u.env u.stmt) (s.put q H C) =
      (inRegion u.id (execStmt n u.env u.stmt) s).put q H C ∧
      (inRegion u.id (execStmt n u.env u.stmt) s).Accessible [] (Outside q) P :=
  frame.inRegion_restore ⟨outside, trivial⟩ access H C

/-- The isolated statement only needs a frame for the free names it
captures. Scope agreement transports that frame to the linked environment. -/
theorem unit_restore (isolated : IsolatedUnit q u)
    (frame : ReachFrame (fun _ => True) q (fun _ => False) [] (Outside q) P
      (execStmt n (u.env.capture u.stmt.free) u.stmt : M w Flow))
    (scope : ∀ t : State w, execStmt n (u.env.capture u.stmt.free) u.stmt t = execStmt n u.env u.stmt t)
    (access : Access [] (Outside q) s) (H C) :
    inRegion u.id (execStmt n u.env u.stmt) (s.put q H C) =
      (inRegion u.id (execStmt n u.env u.stmt) s).put q H C ∧
      (inRegion u.id (execStmt n u.env u.stmt) s).Accessible [] (Outside q) P := by
  rw [funext scope] at frame
  exact unit_restore_of_frame (u := u) isolated.1 frame access H C

end Machine

end CoreJS

end
