module

public import EsmSplit.CoreJS.OpaqueFrame
public import EsmSplit.CoreJS.ReachFrame

@[expose] public section

/-!
# What an opaque request can reach

Objects and bindings occupy separate stores, even when their numeric addresses coincide. The graph follows every
stored pointer, including accessors and closure captures. Its roots are the supplied bindings and previously handed
objects. These roots suffice for binding requests and own keys; operations that introduce built-in objects need
additional roots. No assertion about callback execution or prototype-search fuel is made here.
-/

namespace CoreJS

variable {W : World}

/-- Either side of a stored entry may be the only path to another object. -/
theorem Reachable.mapEntry {s : State W} {cells : List (Option Addr)} {a : Addr} {o : Obj}
    {entries : List (SetKey × Val)} {entry : SetKey × Val} (root : Reachable s cells (.obj a))
    (atMap : s.objAt a = some o) (found : o.mapData = some entries) (mem : entry ∈ entries)
    {node : HeapNode} (edge : node ∈ entry.1.val.nodes ∨ node ∈ entry.2.nodes) :
    Reachable s cells node :=
  root.edge (.obj atMap (Obj.mapEntry_nodes found mem edge))

/-- Enumerate the allocated records by their real addresses. -/
def rowsCheck (rows : Array (Array α)) (check : Addr → α → Bool) : Bool :=
  rows.zipIdx.all fun (row, region) => row.zipIdx.all fun (item, index) => check ⟨region, index⟩ item

private theorem rowsCheck_entry {rows : Array (Array α)} {check}
    (ok : rowsCheck rows check = true) {a : Addr} {item : α}
    (found : (rows[a.region]?).bind (·[a.index]?) = some item) : check a item = true := by
  obtain ⟨row, hr, hi⟩ := Option.bind_eq_some_iff.mp found
  have allRows := Array.all_eq_true_iff_forall_mem.mp ok
  have allItems := allRows (row, a.region) (Array.mem_zipIdx_iff_getElem?.2 hr)
  exact Array.all_eq_true_iff_forall_mem.mp allItems (item, a.index)
    (Array.mem_zipIdx_iff_getElem?.2 hi)

def rowsClosed (rows : Array (Array α)) (node : Addr → HeapNode) (edges : α → List HeapNode)
    (allowed : HeapNode → Bool) : Bool :=
  rowsCheck rows fun a item => !allowed (node a) || (edges item).all allowed

private theorem rowsClosed_edges {rows : Array (Array α)} {node edges allowed}
    (ok : rowsClosed rows node edges allowed = true) {a : Addr} {item : α}
    (found : (rows[a.region]?).bind (·[a.index]?) = some item) (src : allowed (node a) = true) :
    ∀ n ∈ edges item, allowed n = true := by
  simpa [src, List.all_eq_true] using rowsCheck_entry ok found

private theorem rowsClosed_of_edges {rows : Array (Array α)} {node edges allowed}
    (closed :
      ∀ (a : Addr) item,
        (rows[a.region]?).bind (·[a.index]?) = some item →
          allowed (node a) = true → ∀ n ∈ edges item, allowed n = true) :
    rowsClosed rows node edges allowed = true := by
  unfold rowsClosed rowsCheck
  apply Array.all_eq_true_iff_forall_mem.mpr
  intro (row, region) hrow
  apply Array.all_eq_true_iff_forall_mem.mpr
  intro (item, index) hitem
  have hr : rows[region]? = some row := Array.mem_zipIdx_iff_getElem?.1 hrow
  have hi : row[index]? = some item := Array.mem_zipIdx_iff_getElem?.1 hitem
  cases h : allowed (node ⟨region, index⟩) with
  | false => simp [h]
  | true =>
    simp only [h, Bool.not_true, Bool.false_or]
    exact List.all_eq_true.mpr (closed ⟨region, index⟩ item (by simp [hr, hi]) h)

/-- Check the actual handed and supplied capabilities and all outgoing edges in a concrete heap.
The world's private state is never inspected, so the same check works on a linked state for arbitrary worlds. -/
def accessOk (s : State W) (cells : List (Option Addr)) (allowed : HeapNode → Bool) : Bool :=
  s.world.handed.all (fun a => allowed (.obj a)) &&
    cells.all (fun cell => cell.all (fun a => allowed (.cell a))) &&
    rowsClosed s.heap .obj Obj.nodes allowed &&
    rowsClosed s.cells .cell Binding.nodes allowed

def accessOkFused (s : State W) (cells : List (Option Addr)) (allowed : HeapNode → Bool) :
    Bool :=
  s.world.handed.all (fun a => allowed (.obj a)) &&
    cells.all (fun cell => cell.all (fun a => allowed (.cell a))) &&
    rowsCheck s.heap (fun a obj => !allowed (.obj a) || obj.allNodes allowed) &&
    rowsClosed s.cells .cell Binding.nodes allowed

@[csimp]
theorem accessOk_eq_fused : @accessOk = @accessOkFused := by
  funext w s cells allowed
  simp [accessOk, accessOkFused, rowsClosed, Obj.allNodes_eq]

theorem accessOk_sound {s : State W} {cells allowed} (ok : accessOk s cells allowed = true) :
    Access cells (fun n => allowed n = true) s := by
  simp only [accessOk, Bool.and_eq_true] at ok
  obtain ⟨⟨⟨handed, supplied⟩, objects⟩, bindings⟩ := ok
  refine ⟨Array.all_eq_true_iff_forall_mem.mp handed, ?_, ?_⟩
  · intro a ha; exact List.all_eq_true.mp supplied (some a) ha
  · intro src dst hsrc edge
    cases edge with
    | obj ho hm => exact rowsClosed_edges objects ho hsrc _ hm
    | cell hc hm => exact rowsClosed_edges bindings hc hsrc _ hm

/-- Incoming regions of the linked heap. Collapsing records to regions may add paths.
It cannot lose an actual heap edge. -/
structure IncomingRegions (s : State W) where
  incoming : Std.HashMap Nat (Std.HashSet Nat)
  complete : ∀ {src dst}, Edge s src dst →
    src.addr.region ∈ incoming.getD dst.addr.region {}

def objectTargets (targets : Std.HashSet Nat) (o : Obj) : Std.HashSet Nat := Id.run do
  let mut targets := targets
  if let some proto := o.proto then
    targets := targets.insert proto.region
  for (_, p) in o.props do
    for node in p.nodes do
      targets := targets.insert node.addr.region
  if let some code := o.code then
    match code with
    | .opaque _ _ cells _ =>
      for cell in cells do
        if let some addr := cell then
          targets := targets.insert addr.region
    | code =>
      for node in code.nodes do
        targets := targets.insert node.addr.region
  for node in o.internalNodes do
    targets := targets.insert node.addr.region
  return targets

/-- The capture list of an opaque function. -/
def Obj.opaqueCells? (o : Obj) : Option (List (Option Addr)) :=
  match o.code with
  | some (.opaque _ _ cells _) => some cells
  | _ => none

/-- Whether `cells` is the list `last` (a pointer comparison when it is). -/
def sameCells (cells : List (Option Addr)) : Option (List (Option Addr)) → Bool
  | some last => withPtrEq cells last (fun _ => cells == last) (fun h => by simp [h])
  | none => false

def addRegions (rows : Array (Array α)) (collect : Std.HashSet Nat → α → Std.HashSet Nat)
    (incoming : Std.HashMap Nat (Std.HashSet Nat)) : Std.HashMap Nat (Std.HashSet Nat) := Id.run do
  let mut incoming := incoming
  for (row, src) in rows.zipIdx do
    let mut targets : Std.HashSet Nat := {}
    for item in row do
      targets := collect targets item
    for dst in targets do
      incoming := incoming.insert dst ((incoming.getD dst {}).insert src)
  return incoming

/-- `objectTargets` over a row. An opaque statement hands its functions one
capture list, often every binding of its module, so a list equal to the
previous function's adds no target and is skipped. -/
def rowTargets (row : Array Obj) : Std.HashSet Nat := Id.run do
  let mut targets : Std.HashSet Nat := {}
  let mut last : Option (List (Option Addr)) := none
  for o in row do
    match o.opaqueCells? with
    | some cells =>
      targets := objectTargets targets (if sameCells cells last then { o with code := none } else o)
      last := some cells
    | none => targets := objectTargets targets o
  return targets

/-- Each object's `allNodes p`, testing a capture list only when it is not the
previous opaque function's (`rowTargets`). -/
def rowAllNodes (p : HeapNode → Bool) :
    List Obj → Option (List (Option Addr)) → Bool
  | [], _ => true
  | o :: os, last =>
    match o.opaqueCells? with
    | some cells =>
      ({ o with code := none }.allNodes p && (sameCells cells last || o.allNodes p)) &&
        rowAllNodes p os (some cells)
    | none => o.allNodes p && rowAllNodes p os last

private theorem Obj.allNodes_split (o : Obj) (p : HeapNode → Bool) :
    o.allNodes p = ({ o with code := none }.allNodes p && o.code.toList.all (·.allNodes p)) := by
  simp [Obj.allNodes, Bool.and_assoc, Bool.and_comm, Bool.and_left_comm]

private theorem Obj.code_allNodes {o : Obj} {p : HeapNode → Bool} {cells : List (Option Addr)}
    (hc : o.opaqueCells? = some cells) :
    o.code.toList.all (·.allNodes p) = cells.all fun cell => cell.all fun a => p (.cell a) := by
  unfold Obj.opaqueCells? at hc
  split at hc
  · rename_i hcode
    cases hc
    simp [hcode, Code.allNodes]
  · cases hc

private theorem Obj.allNodes_of_cells {o : Obj} {p : HeapNode → Bool} {cells : List (Option Addr)}
    (hc : o.opaqueCells? = some cells) (rest : { o with code := none }.allNodes p = true)
    (tested : (cells.all fun cell => cell.all fun a => p (.cell a)) = true) :
    o.allNodes p = true := by
  rw [Obj.allNodes_split, Obj.code_allNodes hc, rest, tested]
  rfl

private theorem Obj.cells_of_allNodes {o : Obj} {p : HeapNode → Bool} {cells : List (Option Addr)}
    (hc : o.opaqueCells? = some cells) (ok : o.allNodes p = true) :
    (cells.all fun cell => cell.all fun a => p (.cell a)) = true := by
  rw [Obj.allNodes_split, Obj.code_allNodes hc, Bool.and_eq_true] at ok
  exact ok.2

private theorem rowAllNodes_sound {p : HeapNode → Bool} :
    ∀ {os : List Obj} {last : Option (List (Option Addr))},
      (∀ l, last = some l → (l.all fun cell => cell.all fun a => p (.cell a)) = true) →
      rowAllNodes p os last = true → ∀ o ∈ os, o.allNodes p = true
  | [], _, _, _, o, h => by cases h
  | o :: os, last, known, ok, x, hx => by
    unfold rowAllNodes at ok
    split at ok
    · rename_i cells hc
      simp only [Bool.and_eq_true, Bool.or_eq_true] at ok
      obtain ⟨⟨rest, tested⟩, tail⟩ := ok
      have cellsOk : (cells.all fun cell => cell.all fun a => p (.cell a)) = true := by
        rcases tested with same | whole
        · cases last with
          | none => simp [sameCells] at same
          | some l =>
            simp only [sameCells, withPtrEq, beq_iff_eq] at same
            subst same
            exact known _ rfl
        · exact Obj.cells_of_allNodes hc whole
      rcases List.mem_cons.mp hx with rfl | hx
      · exact Obj.allNodes_of_cells hc rest cellsOk
      · exact rowAllNodes_sound (fun l hl => by cases hl; exact cellsOk) tail x hx
    · simp only [Bool.and_eq_true] at ok
      rcases List.mem_cons.mp hx with rfl | hx
      · exact ok.1
      · exact rowAllNodes_sound known ok.2 x hx

def IncomingRegions.prepare? (s : State W) : Option (IncomingRegions s) := do
  let collectBinding := fun targets (b : Binding) =>
    b.nodes.foldl (fun targets node => targets.insert node.addr.region) targets
  let incoming := addRegions s.cells collectBinding
    (s.heap.zipIdx.foldl (init := {}) fun incoming (row, src) =>
      (rowTargets row).fold (init := incoming) fun incoming dst =>
        incoming.insert dst ((incoming.getD dst {}).insert src))
  let valid (src : Addr) (dst : HeapNode) :=
    (incoming.getD dst.addr.region {}).contains src.region
  if objects :
      s.heap.zipIdx.all (fun (row, q) => rowAllNodes (valid ⟨q, 0⟩) row.toList none) = true then
    if bindings : rowsCheck s.cells (fun a b => b.nodes.all (valid a)) = true then
      return ⟨incoming, by
        intro src dst edge
        cases edge with
        | @obj a o dst found mem =>
          have ok : o.allNodes (valid ⟨a.region, 0⟩) = true := by
            obtain ⟨row, hr, hi⟩ := Option.bind_eq_some_iff.mp found
            have rowOk := Array.all_eq_true_iff_forall_mem.mp objects (row, a.region)
              (Array.mem_zipIdx_iff_getElem?.2 hr)
            exact rowAllNodes_sound (fun _ h => by cases h) rowOk o
              (Array.mem_toList_iff.mpr (Array.mem_of_getElem? hi))
          rw [Obj.allNodes_eq] at ok
          exact List.all_eq_true.mp ok dst mem
        | cell found mem =>
          exact List.all_eq_true.mp (rowsCheck_entry bindings found) _ mem⟩
  none

theorem accessOk_iff {s : State W} {cells allowed} :
    accessOk s cells allowed = true ↔ Access cells (fun n => allowed n = true) s := by
  refine ⟨accessOk_sound, fun hs => ?_⟩
  simp only [accessOk, Bool.and_eq_true]
  refine ⟨⟨⟨Array.all_eq_true_iff_forall_mem.mpr hs.handed, List.all_eq_true.mpr ?_⟩, ?_⟩, ?_⟩
  · intro cell hc;
    cases cell with
    | none => rfl
    | some a => exact hs.supplied a hc
  · exact rowsClosed_of_edges fun _ _ ho ha _ hm => hs.closed _ _ ha (.obj ho hm)
  · exact rowsClosed_of_edges fun _ _ hc ha _ hm => hs.closed _ _ ha (.cell hc hm)

end CoreJS

end
