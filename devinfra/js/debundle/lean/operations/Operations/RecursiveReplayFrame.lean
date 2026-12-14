module

public import Operations.RecursiveCallerFrame
public import Operations.SourceEvidenceReplay
import EsmSplit.CoreJS.Frame

public section

namespace EsmSplit.Approaches.Operations.SourceEvidenceReplay

open CoreJS LiveClosureSource RecursiveSource

variable {p : CallableReceiver.Plan} {tree : ModuleFiles.Readback} {fuel : Nat}

private theorem units_append {W : World} (fn : Nat → Call W) (n : Nat)
    (xs ys : List LinkedUnit) :
    units fn n (xs ++ ys) = (units fn n xs >>= fun _ => units fn n ys) := by
  induction xs with
  | nil => simp [units]
  | cons u xs ih =>
    obtain ⟨id, st, env⟩ := u
    simp only [List.cons_append, units, ih, bind_assoc]

/-- Locate any contiguous block in either actual execution. Entry access
and the allocation and environment bounds concern just that block. -/
theorem Checked.block_frame (c : Checked p tree fuel) (program : Program)
    (member : program ∈ [p.initial.installed, p.final.layout.installed]) :
    let execute := units (invoke c.joined.view) fuel
    ∃ linked ready,
      link program (initialState World.probe program.regions p.final.startupDisplay) = .ok linked ready ∧
      ∀ pre block post, unitsOf linked = pre ++ block ++ post →
        ∃ before after, execute pre ready = .ok () before ∧
          execute block before = .ok () after ∧ execute post after = .ok () c.state ∧
          ∀ {G r R cells A}, Away r R A →
            (∀ a : Addr, Runs G r a.region → A (.obj a) ∧ A (.cell a)) →
            (∀ i, A (.obj ⟨0, i⟩)) →
            (∀ u ∈ block, Runs G r (u.1 + 1) ∧ Env.Safe A u.2.2) →
            Access cells A before → BlockFrame r R cells A (execute block) before := by
  have ran := c.normal.2.2 program member
  unfold run at ran
  obtain ⟨linked, ready, linkedOk, executed⟩ := bind_ok ran
  refine ⟨linked, ready, linkedOk, ?_⟩
  intro pre block post split
  rw [split, List.append_assoc, units_append, units_append] at executed
  obtain ⟨_, before, first, tail⟩ := bind_ok executed
  obtain ⟨_, after, middle, last⟩ := bind_ok tail
  refine ⟨before, after, first, middle, last, ?_⟩
  intro G r R cells A away fresh roots scope access
  exact units_frame away fresh roots (some c.joined.view) fuel block scope before access

end EsmSplit.Approaches.Operations.SourceEvidenceReplay

end
