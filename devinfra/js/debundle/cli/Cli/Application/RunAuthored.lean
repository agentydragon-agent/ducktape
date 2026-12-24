module

import Cli.Application.Profile
public import Cli.Application.PublishGraph
public import Checker.Discover
import Checker.Graph.SourceIndex
public import Checker.Resolved
public import Checker.Selector.Candidates
import Checker.Selector.Comments
public import Checker.Selector.Coverage
public import Checker.Selector.Output
public import Checker.Selector.Readback
public import Checker.Selector.Realization
public import Checker.Selector.Resolution
public import Checker.Selector.SpecTree
public import Checker.Receipt
public import Checker.Registration.Selected
import Hash.Sha256.Fast
import Hash.Sha256.Hex
public import EsmSplit.ModuleFiles

public section

open Debundle.Checker

open Lean (Json)
open EsmSplit.ModuleFiles
open CoreJS.LinkedBehavior (Strength)

namespace Debundle.Cli

/-- Inline policies and empty priorities alone are no-ops on untouched
dependencies. Every loaded module and import row requires resolution. -/
private def declaredChunks (tree : AuthoredSpec.Tree) : List String :=
  (tree.modules.toList.map (·.chunk) ++ tree.config.chunkImports.toList.map (·.1) ++
    tree.config.routingChunks.toList ++ [tree.config.mainChunkId]).eraseDups

private def moduleSpec (m : AuthoredSpec.TreeModule) : SelectorCandidates.ModuleSpec :=
  { path := m.path, canonicalPath := some m.canonicalPath, spec := m.contents }

private def groupModules (modules : List AuthoredSpec.TreeModule) :
    Std.HashMap String (List SelectorCandidates.ModuleSpec) :=
  modules.foldr (fun m groups =>
    groups.insert m.chunk (moduleSpec m :: (groups[m.chunk]?).getD [])) {}

private theorem groupModules_lookup (ms : List AuthoredSpec.TreeModule) (chunk : String) :
    ((groupModules ms)[chunk]?).getD [] =
      ms.filterMap (fun m => if m.chunk == chunk then some (moduleSpec m) else none) := by
  induction ms with
  | nil => simp [groupModules]
  | cons m ms ih =>
    unfold groupModules at *
    by_cases h : m.chunk = chunk <;>
      simp [List.foldr_cons, Std.HashMap.getElem?_insert, h, ih]

/-- Couple the original declaration to the result certified from that exact
input, including the helper expansion and the final residual ownership. -/
private structure CertifiedChunk (loaded : AuthoredSpec.Tree) (files : GraphInput) where
  file : String
  spec : SelectorCandidates.ChunkProgram
  modules : spec.modules = (((groupModules loaded.modules.toList)[spec.chunk]?).getD []).toArray
  imports : spec.chunkImports = (loaded.config.chunkImports.find? (·.1 == spec.chunk)).map (·.2)
  priority : spec.importOrder = ((loaded.config.importOrder.find? (·.1 == spec.chunk)).map (·.2)).getD #[]
  routing : spec.mode = (Std.HashMap.ofList loaded.config.unassignedMode.toList).getD spec.chunk .inlineInEntry
  origin : SelectorResolution.WithOrigins files file spec

private def CertifiedChunk.declaration {loaded files} (c : CertifiedChunk loaded files) : SelectorRealization.Declaration :=
  ⟨c.file, c.spec, !c.origin.checked.remaining.isEmpty⟩

/-- Each original module (including all its selectors, annotations and
imports) occurs intact in the input to the certified resolver. -/
private theorem modulesConsumed {files loaded} {sources : List (CertifiedChunk loaded files)}
    (consumed : sources.map (·.spec.chunk) = declaredChunks loaded)
    (m : AuthoredSpec.TreeModule) (present : m ∈ loaded.modules.toList) :
    ∃ c ∈ sources, c.spec.chunk = m.chunk ∧ moduleSpec m ∈ c.spec.modules.toList := by
  have mem : m.chunk ∈ sources.map (·.spec.chunk) := by
    rw [consumed, declaredChunks, List.mem_eraseDups]
    exact List.mem_append_left _ (List.mem_append_left _ (List.mem_append_left _ (List.mem_map.mpr ⟨m, present, rfl⟩)))
  obtain ⟨c, found, chunk⟩ := List.mem_map.mp mem
  refine ⟨c, found, chunk, ?_⟩
  rw [c.modules, chunk, List.toList_toArray, groupModules_lookup]
  exact List.mem_filterMap.mpr ⟨m, present, by simp⟩

/-- Explain the effective policy and the units assigned without a direct
selector. Use the certified pre-expansion claims, not a second helper scan. -/
private def CertifiedChunk.decisions {loaded files} (c : CertifiedChunk loaded files) : Json :=
  let checked := c.origin.checked
  let chunk := c.spec.chunk
  let owners := checked.chunk.placement.ownership.owners
  let mode := match c.spec.mode with
    | .inlineInEntry => "inline_in_entry"
    | .catchallFile _ => "catchall_file"
    | .perAtomicGroup => "per_atomic_group"
    | .coarseAtomicGroups _ => "coarse_atomic_groups"
  let helpers := (SelectorResolution.pins checked.modules).filterMap fun pin => do
    let [unit] := checked.index.getD pin.binding [] | none
    guard (!c.origin.taken.contains unit)
    return Json.mkObj [("owner", .str pin.owner), ("binding", .str pin.binding), ("unit", Lean.toJson unit)]
  let modules := c.spec.modules.map fun m =>
    let owner := m.canonicalPath.getD m.path
    Json.mkObj [("owner", .str owner), ("emitted", .bool (owners.contains owner)),
      ("privateHelpers", .bool m.spec.privateHelpers)]
  Json.mkObj [("chunk", .str chunk), ("file", .str c.file), ("mode", .str mode),
    ("defaultMode", .bool (!loaded.config.unassignedMode.any (·.1 == chunk))),
    ("catchall", Lean.toJson c.spec.mode.catchall), ("residualUnits", Lean.toJson checked.remaining),
    ("privateHelpers", Lean.toJson helpers), ("modules", Lean.toJson modules),
    ("priority", Lean.toJson c.spec.importOrder), ("owners", Lean.toJson owners)]

private def layoutDecisions {loaded files} (sources : List (CertifiedChunk loaded files)) : Json :=
  let active := Std.HashSet.ofList (sources.map (·.spec.chunk))
  let inactive := (loaded.config.unassignedMode.toList.map (·.1) ++
    loaded.config.importOrder.toList.map (·.1)).eraseDups.filter (!active.contains ·)
  Json.mkObj [("chunks", Lean.toJson (sources.map CertifiedChunk.decisions)),
    ("unchangedChunks", Lean.toJson inactive)]

/-- One publication contract for the staged files, their decoder and any callback. -/
private structure AuthoredPublication
    {files : GraphInput} {init : GraphState} {existing : List String}
    {facts : SelectorReadback.Facts} {enabled : Bool}
    (context : CheckContext) (loaded : AuthoredSpec.Tree)
    (sources : List (CertifiedChunk loaded files)) (bindings : List Resolved.ChunkModule)
    {run : SelectorReadback.Selection init existing}
    (plan : SelectorRealization.Plan run facts enabled)
    (tree : Readback) (actual : Except String CoreJS.Program) : Prop where
  consumed : sources.map (·.spec.chunk) = declaredChunks loaded
  modules : ∀ m ∈ loaded.modules.toList,
    ∃ c ∈ sources, c.spec.chunk = m.chunk ∧ moduleSpec m ∈ c.spec.modules.toList
  inventory : SelectorRealization.ExactFiles (sources.map (·.origin.checked)) tree
  requests : ∃ rows, SelectorRealization.declaredRequests (sources.map CertifiedChunk.declaration) bindings = .ok rows ∧
    ∀ pair ∈ rows, SelectorRealization.fileRequests tree pair.1 = .ok pair.2
  staged : SelectorRealization.Staged (sources.map (·.origin.checked)) run plan tree actual
  registered : ∀ config, context.callback = some config →
    RegistrationConfig.Selected context.expected plan config actual

/-- Check intent before emission and close the certificate on the staged bytes. -/
private def verifyAuthored {ps entry}
    {files : GraphInput} {init : GraphState} {existing : List String}
    {facts : SelectorReadback.Facts} {enabled : Bool}
    (guarantees : ReportSink) (loaded : AuthoredSpec.Tree)
    (sources : List (CertifiedChunk loaded files)) (bindings : List Resolved.ChunkModule)
    (layout : Resolved.CompleteLayout) {run : SelectorReadback.Selection init existing}
    (plan : SelectorRealization.Plan run facts enabled)
    (initialized : GraphState.init ps entry files = .ok init) :
    IO (∀ tree actual, actual = .ok plan.names.state.checked.program →
      (files.standIns = [] → GraphRealization.FullDecode files plan.names.state tree actual) →
      GraphReport guarantees.toCheckContext plan.names.state →
      Except String (PLift (AuthoredPublication guarantees.toCheckContext loaded sources bindings plan tree actual ∧
        plan.names.state.Readback guarantees.goal.skipStartup actual))) := do
  let authored := sources.map (·.origin.checked)
  let .isTrue consumed := (inferInstance : Decidable (sources.map (·.spec.chunk) = declaredChunks loaded)) |
    throw (IO.userError "certified chunks differ from the authored roster")
  let inputs := sources.map CertifiedChunk.declaration
  let names := plan.names
  let ⟨resolved⟩ ← IO.ofExcept (SelectorRealization.checkDeclarations inputs bindings layout)
  let ⟨covered⟩ ← IO.ofExcept (SelectorCoverage.check authored run)
  let ⟨agree⟩ ← IO.ofExcept (SelectorReadback.checkExecution covered.rows
    (SelectorReadback.operations run.steps.toList) names.state)
  let .isTrue kept := (inferInstance : Decidable (SelectorResolution.retained authored run.moves = true)) |
    throw (IO.userError "accepted move differs from the authored binding or alias")
  let ⟨permitted⟩ ← show IO (PLift (∀ config, guarantees.callback = some config →
      guarantees.authored = true ∧ guarantees.goal.skipStartup = false ∧ files.standIns = [] ∧
      guarantees.expected = none)) from do
    match selected : guarantees.callback with
    | none => return ⟨by simp [selected]⟩
    | some _ =>
      let .isTrue full := (inferInstance : Decidable (guarantees.authored = true ∧
          guarantees.goal.skipStartup = false ∧ files.standIns = [])) |
        throw (IO.userError "selector registration requires certified, fully lowered modules")
      let .isTrue pinned := (inferInstance : Decidable (guarantees.expected =
          none)) |
        throw (IO.userError "accepted callback IDs differ from the retained selector operations")
      return ⟨fun _ _ => ⟨full.1, full.2.1, full.2.2, pinned⟩⟩
  return fun tree actual read fullDecode report => do
    let ⟨inventory⟩ ← SelectorRealization.checkFiles authored tree
    let ⟨requests⟩ ← SelectorRealization.checkRequests layout tree
    let ⟨staged⟩ ← SelectorRealization.stage initialized plan covered agree kept tree actual read
      (fun full => GraphRealization.checkSites files init names.state tree full (fullDecode full))
    -- Only the full path proved the installation during physical readback.
    let ⟨verified⟩ ← if full : files.standIns = [] then
        pure (PLift.up ((staged.files full).readback report.matched))
      else names.state.checkReadback read report.matched
    return ⟨⟨consumed, modulesConsumed consumed, inventory, resolved.emitted requests, staged, by
      intro config selected
      obtain ⟨route, certified, full, pinned⟩ := permitted config selected
      obtain ⟨v, shared⟩ := report.registered config selected
      exact RegistrationConfig.selected staged full pinned (report.matched certified) v (shared route)⟩, verified⟩

/-- Immutable source data shared across candidate layouts. Unselected dependencies
need neither hashing nor rename analysis. -/
structure IndexedSource where
  file : GraphModule
  digest : Thunk String
  facts : Thunk RenameFacts

private def indexSources (files : GraphInput) : Std.HashMap String IndexedSource :=
  files.sourceIndex.map fun _ item =>
    let file := item.file
    { file
      digest := Thunk.mk fun _ => Hash.Sha256.Hex.encode (Hash.Sha256.Fast.sha256 file.source.toUTF8)
      facts := Thunk.mk fun _ => RenameFacts.ofNodes file.nodes }

private def dependencyIndex (facts : RenameFacts) : Std.HashMap Nat (List Nat) := Id.run do
  let bindings := facts.occurrences.toList.mergeSort fun left right => left.1 ≤ right.1
  let mut result : Std.HashMap Nat (List Nat) := {}
  for (name, readers) in bindings do
    let declarations := (facts.declaring.getD name []).eraseDups.mergeSort (· ≤ ·)
    for reader in readers do
      for declaration in declarations do
        unless reader == declaration do
          let previous := result.getD reader []
          unless previous.contains declaration do
            result := result.insert reader (declaration :: previous)
  let mut ordered : Std.HashMap Nat (List Nat) := {}
  for (reader, declarations) in result.toList do
    ordered := ordered.insert reader (declarations.mergeSort (· ≤ ·))
  return ordered

private structure IndexedPaths where
  parents : Std.HashMap Nat (Option Nat)
  units : Array Nat

/-- Breadth-first indexed paths keep one deterministic shortest path to every
reachable source unit. The indexed source facts already resolve lexical scope. -/
private def indexedPaths (edges : Std.HashMap Nat (List Nat)) (start : Nat) : IndexedPaths := Id.run do
  let mut parents : Std.HashMap Nat (Option Nat) := {}
  parents := parents.insert start none
  let mut queue := #[start]
  let mut cursor := 0
  while cursor < queue.size do
    let current := queue[cursor]!
    for target in edges.getD current [] do
      unless parents.contains target do
        parents := parents.insert target (some current)
        queue := queue.push target
    cursor := cursor + 1
  return { parents, units := queue }

/-- DFS parents share cycle prefixes; each reachable node and edge is visited once. -/
private structure IndexedCycles where
  parents : Std.HashMap Nat (Option Nat)
  roots : Std.HashMap Nat Nat
  units : Array Nat
  backEdges : Array (Nat × Nat × Nat)

private def indexedCycles (edges : Std.HashMap Nat (List Nat)) (roots : List Nat) : IndexedCycles := Id.run do
  let mut reachable : Std.HashSet Nat := Std.HashSet.ofList roots
  let mut queue := roots.eraseDups.toArray
  let mut cursor := 0
  while cursor < queue.size do
    let unit := queue[cursor]!
    for target in edges.getD unit [] do
      unless reachable.contains target do
        reachable := reachable.insert target
        queue := queue.push target
    cursor := cursor + 1
  let nodes := reachable.toList.mergeSort (· ≤ ·)
  let mut colors : Std.HashMap Nat Nat := {}
  let mut parents : Std.HashMap Nat (Option Nat) := {}
  let mut treeRoots : Std.HashMap Nat Nat := {}
  let mut units := #[]
  let mut backEdges := #[]
  for root in nodes do
    if (colors.getD root 0) != 0 then continue
    colors := colors.insert root 1
    parents := parents.insert root none
    treeRoots := treeRoots.insert root root
    units := units.push root
    let mut frames : Array (Nat × Nat) := #[(root, 0)]
    while !frames.isEmpty do
      let (current, offset) := frames.back!
      let neighbors := (edges.getD current []).filter reachable.contains
      if offset >= neighbors.length then
        frames := frames.pop
        colors := colors.insert current 2
      else
        frames := frames.set! (frames.size - 1) (current, offset + 1)
        let next := neighbors[offset]!
        match colors.getD next 0 with
        | 0 =>
          colors := colors.insert next 1
          parents := parents.insert next (some current)
          treeRoots := treeRoots.insert next (treeRoots.getD current current)
          units := units.push next
          frames := frames.push (next, 0)
        | 1 =>
          backEdges := backEdges.push (treeRoots.getD current current, current, next)
        | _ => pure ()
  return { parents, roots := treeRoots, units, backEdges }

/-- Preserve the ownership boundary of the authored move that the resolver
reported. A row without an exact owner cannot be attributed to a destination. -/
private def refusalClosure (moves : List Resolved.Move) (sources : Std.HashMap String IndexedSource)
    (refusal : Refusal) : Option DependencyClosure := do
  let rows ← refusal.missingDependencies
  let mut grouped : Array (ChunkOwner × Array DependencyRow) := #[]
  let mut groupIndex : Std.HashMap ChunkOwner Nat := {}
  for row in rows do
    let some owner := row.readerOwner | continue
    if let some index := groupIndex[owner]? then
      grouped := grouped.modify index fun (key, ownerRows) => (key, ownerRows.push row)
    else
      groupIndex := groupIndex.insert owner grouped.size
      grouped := grouped.push (owner, #[row])
  let mut moveIndex : Std.HashMap ChunkOwner Resolved.Move := {}
  for move in moves do
    let owner : ChunkOwner := { chunk := move.chunk, owner := move.owner }
    unless moveIndex.contains owner do moveIndex := moveIndex.insert owner move
  let mut edgeIndex : Std.HashMap (String × String) (Std.HashMap Nat (List Nat)) := {}
  for row in rows do
    let scope := (row.chunk, row.module)
    unless edgeIndex.contains scope do
      if let some source := sources[row.module]? then
        edgeIndex := edgeIndex.insert scope (dependencyIndex source.facts.get)
  let destinations := grouped.toList.filterMap fun (owner, ownerRows) => do
    let move ← moveIndex[owner]?
    let mut memberIndex : Std.HashMap Nat (List (String × String)) := {}
    for (unit, bindings) in move.members do memberIndex := memberIndex.insert unit bindings
    let mut readerSet : Std.HashSet FileUnitOrdinal := {}
    let mut readerUnits := #[]
    for row in ownerRows do
      for unit in row.readerUnits do
        unless readerSet.contains unit do
          readerSet := readerSet.insert unit
          readerUnits := readerUnits.push unit
    let selectors := readerUnits.toList.map fun unit =>
      { unit, bindings := memberIndex.getD unit.toNat [] }
    let mut blockers := #[]
    let mut cycles := #[]
    let mut cyclePaths := #[]
    let mut pathsByStart : Std.HashMap ((String × String) × Nat) IndexedPaths := {}
    let mut rootsByScope : Array ((String × String) × Array Nat) := #[]
    let mut scopeIndex : Std.HashMap (String × String) Nat := {}
    for row in ownerRows do
      let scope := (row.chunk, row.module)
      let start := row.declaringUnit.toNat
      let pathKey := (scope, start)
      unless pathsByStart.contains pathKey do
        pathsByStart := pathsByStart.insert pathKey (indexedPaths (edgeIndex.getD scope {}) start)
      if let some index := scopeIndex[scope]? then
        let (key, roots) := rootsByScope[index]!
        rootsByScope := rootsByScope.set! index (key, if roots.contains start then roots else roots.push start)
      else
        scopeIndex := scopeIndex.insert scope rootsByScope.size
        rootsByScope := rootsByScope.push (scope, #[start])
    let mut paths := #[]
    for (scope, roots) in rootsByScope do
      for root in roots do
        let indexed := pathsByStart.getD (scope, root) { parents := {}, units := #[] }
        for unit in indexed.units do
          paths := paths.push {
            chunk := scope.1, module := scope.2,
            root := FileUnitOrdinal.ofNat root, unit := FileUnitOrdinal.ofNat unit,
            parent := (indexed.parents[unit]?).bind (fun parent => parent.map FileUnitOrdinal.ofNat) }
    for (scope, roots) in rootsByScope do
      let indexed := indexedCycles (edgeIndex.getD scope {}) roots.toList
      if !indexed.backEdges.isEmpty then
        for unit in indexed.units do
          cyclePaths := cyclePaths.push {
            chunk := scope.1, module := scope.2,
            root := FileUnitOrdinal.ofNat (indexed.roots.getD unit unit),
            unit := FileUnitOrdinal.ofNat unit,
            parent := (indexed.parents[unit]?).bind (fun parent => parent.map FileUnitOrdinal.ofNat) }
      for (root, edgeFrom, edgeTo) in indexed.backEdges do
        cycles := cycles.push {
          chunk := scope.1, module := scope.2,
          root := FileUnitOrdinal.ofNat root, edgeFrom := FileUnitOrdinal.ofNat edgeFrom,
          edgeTo := FileUnitOrdinal.ofNat edgeTo }
    for row in ownerRows do
      blockers := blockers.push {
        chunk := row.chunk, readerModule := move.operation.source,
        module := row.module, binding := row.binding,
        readable := row.readable, declaringUnit := row.declaringUnit,
        standing := row.standing, readerUnits := row.readerUnits }
    some {
      chunk := owner.chunk
      owner := owner.owner
      readerModule := move.operation.target
      readerUnits := readerUnits.toList
      selectors := selectors
      blockers := blockers.toList
      paths := paths.toList
      cyclePaths := cyclePaths.toList
      cycles := cycles.toList
    }
  return { destinations }

/-- One invocation fixes the entry and parsing options. Equivalence trials
fully lower dependencies, so discovery and the original link are independent
of selector ownership. Selector-only rows never force the link. -/
structure TrialInput where
  parsed : ParsedModule
  files : GraphInput
  byFile : Std.HashMap String IndexedSource
  promises : List CoreJS.HostPromise
  name : String
  initial : Thunk (Except String { s // GraphState.init promises name files = .ok s })

/-- Apply each placement to the same original graph, retaining the initialization
equation for publication. Candidate links and proofs belong to this row. -/
private def applyResolved (input : TrialInput) (root out work : System.FilePath)
    (loaded : AuthoredSpec.Tree)
    (sources : List (CertifiedChunk loaded input.files))
    (chunkModules : List Resolved.ChunkModule)
    (maxImportDepth : Option Nat) (renameMembers : Bool)
    (report : IO.Ref Receipt.History) (refusal : IO.Ref (Option LogRefusal))
    (guarantees : ReportSink) (trial : Bool) : IO (Option (Completion guarantees.toCheckContext true)) := do
  let files := input.files
  let decisions := layoutDecisions sources
  let record (history : Receipt.History) := report.set { history with layoutDecisions := some decisions }
  record {}
  let authored := sources.map (·.origin.checked)
  let chunks := authored.map (·.chunk)
  let layout ← IO.ofExcept (Resolved.complete chunks chunkModules)
  let steps ← timedStage "plan" fun _ => IO.ofExcept (Resolved.planSteps files layout)
  let batch := Receipt.batch steps
  let resolved := batch.moves.map Prod.snd
  -- Targets do not depend on which earlier moves were applied.
  let existing ← (resolved.map (·.operation.target)).filterM fun (target : String) => (root / target).pathExists
  let initResult ← timedStage "link" fun _ => IO.ofExcept input.initial.get
  let init := initResult.val
  -- Selection can change between rows. Only selected chunks use original facts.
  let chunkFacts := Std.HashMap.ofList <| chunks.filterMap fun chunk =>
    (input.byFile[chunk.file]?).map fun item => (chunk.file, item.facts)
  let facts (file : GraphModule) : RenameFacts :=
    match chunkFacts[file.name]? with
    | some facts => facts.get
    | none => RenameFacts.ofNodes file.nodes
  let publish
      (run : SelectorReadback.Selection init existing)
      (plan : SelectorRealization.Plan run facts renameMembers) (levels : List (Nat × Level)) := do
    let names := plan.names
    let verify ← verifyAuthored guarantees loaded sources chunkModules layout plan initResult.property
    let ⟨evidence, source⟩ ← timedStage "startup" fun _ => names.state.report guarantees levels
    let comments ← IO.ofExcept (SpecComments.ofAuthored authored)
    publishGraph (comments := comments) guarantees ⟨names.state, evidence, source⟩ files out work maxImportDepth
      input.parsed.resolvedWithSpans
      init (SelectorReadback.operations run.steps.toList)
      (AuthoredPublication guarantees.toCheckContext loaded sources chunkModules plan) verify
      (fun _ _ publication full => by
        obtain ⟨_, evidence, _⟩ := publication.staged.decoded full
        exact ⟨evidence.physical, evidence.exports⟩)
  -- Diagnostics only: explain a refusal's back edges with the resolver's ownership.
  let explainLog {σ : Type} (result : Except LogRefusal σ) : Except String (Except LogRefusal σ) :=
    match result with
    | .ok state => pure (.ok state)
    | .error r => do
      let why ← Resolved.explainRefusal chunks resolved r.refusal
      let why := { why with dependencyClosure := refusalClosure resolved input.byFile why }
      return .error { r with refusal := why }
  let result ← timedStage "execute" fun _ => IO.ofExcept (explainLog (SelectorReadback.execute init existing steps))
  if let .error _ := result then
    record { moves := batch.moves, rejected := batch.check }
  let (run, found) ← ofLog refusal result
  record batch.history
  -- Renames are numbered after all owners and import-only requests.
  let plan ← ofLog refusal ((SelectorRealization.planEdits run facts renameMembers).mapError
    fun (i, why) => { operation := batch.count + i, refusal := Refusal.ofReason why.reason })
  record (batch.history plan.names.kept.toList)
  if trial then
    unless plan.names.state.layout.strength == .allOutcomes do
      throw (IO.userError "trial requires an all-outcomes proof")
    return none
  return some (← publish run plan (numberLevels (batch.check.toList.map (·.ids.head!)) found))

/-- Resolve authored selectors against the very same ASTs used by Operations.
The resulting placements stay in memory throughout the matching and move path. -/
def runAuthored (promises : List CoreJS.HostPromise) (emptyMap : Bool) (path out work : System.FilePath)
    (tree : AuthoredSpec.Tree) (chunkModules : List Resolved.ChunkModule)
    (standIns : Bool) (maxImportDepth : Option Nat) (renameMembers : Bool)
    (report : IO.Ref Receipt.History) (refusal : IO.Ref (Option LogRefusal))
    (selectorFailure : IO.Ref (Option Json)) (guarantees : ReportSink)
    (trial : Option (IO.Ref (Option TrialInput))) (selectorsOnly : Bool := false) :
    IO (Option (Completion guarantees.toCheckContext true)) := do
  let some name := path.fileName | throw (IO.userError "expected an input filename")
  let root := path.parent.getD "."
  let cached ← match trial with
    | some cache => cache.get
    | none => pure none
  let prepare ← show IO (List String → IO TrialInput) from do
    if let some input := cached then return fun _ => pure input
    let parsed ← timedStage "parse" fun _ => loadModule path (collectConstructorOffsets := guarantees.frameMap.isSome)
      (identifierSpans := renameMembers)
    let entry ← IO.ofExcept
      (GraphModule.fromAST name parsed.program parsed.writtenImports parsed.constructorOffsets)
    let deps ← IO.ofExcept (entry.dependencies.mapError fun why => s!"{name}: {why}")
    IO.ofExcept (EsmSplit.validateModulePaths [name])
    return fun boundSources => do
      let files ← timedStage "discover" fun _ => discover entry deps root standIns boundSources
        (CoreJS.HostPromise.importMetaAbsentKeys promises) emptyMap guarantees.frameMap.isSome guarantees.deployment.profile
      -- SelectorReadback.execute checks one atomic batch. Display renames preserve its layout.
      let files := { files with repeatSelections := true, exactAt := if guarantees.exactFinal then 1 else 0 }
      let input : TrialInput := {
        parsed, files, byFile := indexSources files, promises, name
        initial := Thunk.mk fun _ =>
          match GraphState.init promises name files with
          | .error why => .error why
          | .ok init => .ok ⟨init, rfl⟩
      }
      if let some cache := trial then cache.set (some input)
      pure input
  -- Resolution filters import priority to owners with claims. Check the
  -- roster first, including chunks missing from the loaded tree entirely.
  let loaded := Std.HashSet.ofList (tree.modules.toList.map fun m => (m.chunk, m.canonicalPath))
  let modes := Std.HashMap.ofList tree.config.unassignedMode.toList
  for (chunk, mode) in tree.config.unassignedMode do
    if let .coarseAtomicGroups owners := mode then
      for owner in owners do
        unless loaded.contains (chunk, owner) do
          throw (IO.userError s!"{chunk}::{owner}: complete_partial_atomic_groups_for names a missing selector module (.yaml)")
  for (chunk, owners) in tree.config.importOrder do
    for owner in owners do
      unless loaded.contains (chunk, owner) || (modes[chunk]?.bind (·.catchall)) == some owner do
        throw (IO.userError s!"{chunk}::{owner}: import_order names a missing selector module (.yaml)")
  let sources := declaredChunks tree
  -- First binding wins, as in ChunkModule.lookup.
  let bindings := chunkModules.foldr (fun c index => index.insert c.chunk c.module)
    ({} : Std.HashMap String String)
  unless bindings[tree.config.mainChunkId]? == some name do
    throw (IO.userError s!"main chunk {tree.config.mainChunkId} must bind the entry {name}")
  let boundSources ← sources.mapM fun chunk => do
    let some file := bindings[chunk]? | throw (IO.userError s!"chunk {chunk} has no --chunk binding")
    pure file
  unless boundSources.Nodup do throw (IO.userError "multiple authored chunks are bound to the same module")
  let input ← prepare boundSources
  let files := input.files
  let fromSelector {α : Type} (r : Except SelectorOutput.SelectorRefusal α) : IO α := do
    match r with
    | .ok x => return x
    | .error failure =>
      selectorFailure.set failure.selectorFailure
      throw (IO.userError failure.reason)
  let byFile := input.byFile
  let byChunk := groupModules tree.modules.toList
  let mut certified : List (CertifiedChunk tree files) := []
  for chunk in sources do
    let some file := bindings[chunk]? | throw (IO.userError s!"chunk {chunk} has no --chunk binding")
    let some item := byFile.get? file
      | throw (IO.userError s!"chunk {chunk}: module {file} is not reached from the entry")
    let source := item.file
    if files.standIns.contains file then throw (IO.userError s!"chunk {chunk}: module {file} is an opaque stand-in")
    let modules := ((byChunk[chunk]?).getD []).toArray
    let digest := item.digest.get
    let priority := (tree.config.importOrder.find? fun (id, _) => id == chunk).map (·.2) |>.getD #[]
    let chunkImports := (tree.config.chunkImports.find? (·.1 == chunk)).map (·.2)
    let input : SelectorCandidates.ChunkProgram := {
      chunk
      program := source.ast
      modules
      sourceSha256 := some digest
      importOrder := priority
      chunkImports
      mode := modes.getD chunk .inlineInEntry
    }
    if modules.isEmpty && chunkImports.isNone && input.mode.isInline then
      throw (IO.userError s!"missing chunk_imports.{chunk}; write [] for no requests")
    let origin ← timedStage "select" fun _ => fromSelector (SelectorResolution.certifyWithOriginsDetailed files file input)
    certified := ⟨file, input, rfl, rfl, rfl, rfl, origin⟩ :: certified
  if selectorsOnly && trial.isSome then return none
  applyResolved input root out work tree certified.reverse chunkModules
    maxImportDepth renameMembers report refusal guarantees trial.isSome

end Debundle.Cli

end
