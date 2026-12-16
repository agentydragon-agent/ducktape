module

public import EsmSplit.CoreJS.LinkWorld
public import EsmSplit.CoreJS.Reachability
public import EsmSplit.CoreJS.Request.Allocation

public section

/-! Check heap closure and linked scopes against one protected region.
Both evaluators use the same check, independently of execution and fuel. -/

namespace CoreJS.LinkedBehavior

theorem Access.linkState {w cells A} {s : State World.probe} (access : Access cells A s) :
    Access cells A (linkState w display s) := by
  apply access.transport (t := CoreJS.LinkedBehavior.linkState w display s) access.handed
  intro src dst hsrc edge
  cases edge with
  | obj ho hn => exact .obj (by simpa [CoreJS.LinkedBehavior.linkState, State.objAt] using ho) hn
  | cell hc hn => exact .cell (by simpa [CoreJS.LinkedBehavior.linkState, State.cellAt] using hc) hn

abbrev Outside (q : Nat) :=
  Unprotected q (fun _ => False)

@[expose] def IsolatedUnit (q : Nat) (u : LinkedUnit) : Prop :=
  u.id + 1 ≠ q ∧ ∀ node ∈ (u.env.capture u.stmt.free).nodes, Outside q node

@[expose] def outsideRegion (r : Nat) (node : HeapNode) : Bool :=
  node.addr.region != r

theorem outsideRegion_iff (r : Nat) (node : HeapNode) :
    outsideRegion r node = true ↔ Unprotected r (fun _ => False) node := by
  cases node <;> simp [outsideRegion, HeapNode.addr, Unprotected]

/-- The schedule reuses this exact capture for every pivot crossing the unit.
A unit never crossed by an allocating pivot need not resolve its free names.
The original unit (including its full scope) still runs in the certificate. -/
structure PreparedUnit where
  unit : LinkedUnit
  nodes : Thunk (List HeapNode)
  exactNodes : ∀ n, n ∈ nodes.get ↔ n ∈ (unit.env.capture unit.stmt.free).nodes

@[expose] def PreparedUnit.ofUnit (u : LinkedUnit) : PreparedUnit :=
  ⟨u, Thunk.mk (fun _ => (u.env.capture u.stmt.free).nodes), fun _ => Iff.rfl⟩

@[expose] def unitEnvOk (r : Nat) (u : PreparedUnit) : Bool :=
  u.unit.id + 1 != r && u.nodes.get.all (outsideRegion r)

theorem isolatedUnits_of_check {r} {units : List PreparedUnit}
    (ok : units.all (unitEnvOk r) = true) :
    ∀ u ∈ units.map PreparedUnit.unit, IsolatedUnit r u := by
  intro u hu
  obtain ⟨v, hv, rfl⟩ := List.mem_map.mp hu
  have ok := List.all_eq_true.mp ok v hv
  simp only [unitEnvOk, Bool.and_eq_true, bne_iff_ne, List.all_eq_true] at ok
  exact ⟨ok.1, fun node hn => (outsideRegion_iff _ _).mp (ok.2 node ((v.exactNodes node).mpr hn))⟩

theorem accessOk_outsideRegion {r : Nat} {W : World} {s : State W}
    {cells : List (Option Addr)} (ok : accessOk s cells (outsideRegion r) = true) :
    Access cells (Unprotected r (fun _ => False)) s := by
  have allowed : (fun node => outsideRegion r node = true) = Unprotected r (fun _ => False) :=
    funext fun n => propext (outsideRegion_iff r n)
  exact allowed ▸ accessOk_iff.mp ok

private theorem capture_mem {env : Env} {i : ScopeIndex} (hi : i.vars = env.vars)
    (free : List Name) (n : HeapNode) :
    n ∈ (free.filterMap fun x => i.map[x]?.map HeapNode.cell) ++
        (env.home.toList.map HeapNode.obj ++ env.this.nodes) ↔
      n ∈ (env.capture free).nodes := by
  simp only [Env.capture, Env.nodes, List.mem_append, List.mem_filterMap, List.mem_map,
    List.mem_eraseDups, i.exact, hi, Option.map_eq_some_iff]
  constructor
  · rintro (⟨x, hx, a, ha, rfl⟩ | rest)
    · exact .inl ⟨(x, a), ⟨x, hx, a, ha, rfl⟩, rfl⟩
    · exact .inr rest
  · rintro (⟨p, ⟨x, hx, a, ha, rfl⟩, rfl⟩ | rest)
    · exact .inl ⟨x, hx, a, ha, rfl⟩
    · exact .inr rest

/-- Prepare units in schedule order. Consecutive units of one module share
their scope, so they share one index of it instead of searching its list of
bindings for every free name. -/
def PreparedUnit.ofUnits (us : List LinkedUnit) : List PreparedUnit :=
  go none us
where
  go (prev : Option ScopeIndex) : List LinkedUnit → List PreparedUnit
    | [] => []
    | u :: us =>
      let ⟨i, hi⟩ := ScopeIndex.of u.env.vars prev
      ⟨u, Thunk.mk fun _ => (u.stmt.free.filterMap fun x => i.map[x]?.map HeapNode.cell) ++
          (u.env.home.toList.map HeapNode.obj ++ u.env.this.nodes),
        capture_mem hi u.stmt.free⟩ :: go (some i) us

theorem PreparedUnit.ofUnits_units (us : List LinkedUnit) :
    (PreparedUnit.ofUnits us).map PreparedUnit.unit = us := by
  suffices ∀ prev, (PreparedUnit.ofUnits.go prev us).map PreparedUnit.unit = us from this none
  induction us with
  | nil => intro; rfl
  | cons u us ih => intro prev; simp [PreparedUnit.ofUnits.go, ih]

/-- The next requested unit in the unplaced rows. Only a displaced unit
or a change of successor can require gathering captured initializers. -/
structure PreparedUnit.Pivot (remaining : List PreparedUnit) (id : Nat) where
  crossed : List PreparedUnit
  pivot : PreparedUnit
  suffix : List PreparedUnit
  regions : List Nat
  split : remaining = crossed ++ pivot :: suffix
  requested : pivot.unit.id = id

/-- Search for the first occurrence once. Keep captures lazy when the pivot
and its successor already agree with the requested order. -/
def PreparedUnit.selectPivot? (remaining : List PreparedUnit) (id : Nat) (next : Option Nat) :
    Option (PreparedUnit.Pivot remaining id) :=
  go [] remaining rfl
where
  go (rev : List PreparedUnit) : (us : List PreparedUnit) → remaining = rev.reverse ++ us →
      Option (PreparedUnit.Pivot remaining id)
    | [], _ => none
    | u :: us, split =>
      if h : u.unit.id = id then
        let regions := if rev.isEmpty && us.head?.map (·.unit.id) == next then []
          else (u.nodes.get.map (·.addr.region)).filter (· != u.unit.id + 1)
        some ⟨rev.reverse, u, us, regions, split, h⟩
      else
        go (u :: rev) us (by simpa using split)

def checkIsolated? {w} (s : State w) (q : Nat) (units : List PreparedUnit) :
    Option
      (PLift
        (q ≠ 0 ∧
          Access [] (Unprotected q (fun _ => False)) s ∧
          ∀ u ∈ units.map PreparedUnit.unit, IsolatedUnit q u)) :=
  do
  if hq : q ≠ 0 then
    if access : accessOk s [] (outsideRegion q) = true then
      if scopes : units.all (unitEnvOk q) = true then
        return ⟨hq, accessOk_outsideRegion access, isolatedUnits_of_check scopes⟩
  none

end CoreJS.LinkedBehavior
