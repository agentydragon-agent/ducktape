module

public import EsmSplit.CoreJS.LinkedIsolation

public section

/-! Static premises for keeping a linked binding across a prefix and calls.

The caller identifies the target by address and checks its initial contents.
We exclude its entire region, including edges into it from other heap rows,
even if a particular run would never follow them. A name present in a module
scope contributes a root only when captured by the statement. -/

namespace CoreJS.Machine

open LinkedBehavior

variable {W : World} {s : State W} {c : Addr} {units : List LinkedUnit}

structure ResetRoots (s : State W) (c : Addr) (units : List LinkedUnit) : Prop where
  nonzero : c.region ≠ 0
  access : Access [] (Outside c.region) s
  isolated : ∀ u ∈ units, IsolatedUnit c.region u

namespace ResetRoots

theorem runs (h : ResetRoots s c units) (u) (hu : u ∈ units) :
    Runs (fun _ => True) c.region (u.id + 1) :=
  ⟨(h.isolated u hu).1, trivial⟩

theorem safe (h : ResetRoots s c units) (u) (hu : u ∈ units) :
    (u.env.capture u.stmt.free).Safe (Outside c.region) :=
  (h.isolated u hu).2

theorem away (_ : ResetRoots s c units) :
    Away c.region (fun _ => False) (Outside c.region) :=
  unprotected_away _ _

theorem objects (_ : ResetRoots s c units) (a : Addr)
    (run : Runs (fun _ => True) c.region a.region) : Outside c.region (.obj a) :=
  run.1

theorem cells (_ : ResetRoots s c units) (a : Addr)
    (run : Runs (fun _ => True) c.region a.region) : Outside c.region (.cell a) :=
  ⟨run.1, id⟩

theorem intrinsic (h : ResetRoots s c units) (i : Nat) :
    Outside c.region (.obj ⟨0, i⟩) :=
  Ne.symm h.nonzero

/-- Linking retains the graph and handed objects across worlds and displays. -/
theorem forWorld {ready : State World.probe} (h : ResetRoots ready c units)
    (w : World) (display : Display) : ResetRoots (linkState w display ready) c units :=
  ⟨h.nonzero, Access.linkState h.access, h.isolated⟩

/-- One check of the complete window suffices for either side of the split. -/
theorem restrict (h : ResetRoots s c units) {us : List LinkedUnit} (sub : us ⊆ units) :
    ResetRoots s c us :=
  ⟨h.nonzero, h.access, fun u hu => h.isolated u (sub hu)⟩

end ResetRoots

/-- Supply the whole window (prefix ++ crossed units) at the linked state. -/
def checkResetRoots? (s : State W) (c : Addr) (units : List LinkedUnit) :
    Option (PLift (ResetRoots s c units)) := do
  let ⟨nonzero, access, isolated⟩ ← checkIsolated? s c.region (PreparedUnit.ofUnits units)
  return ⟨nonzero, access, by simpa only [PreparedUnit.ofUnits_units] using isolated⟩

end CoreJS.Machine
