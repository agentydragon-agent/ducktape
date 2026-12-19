module

public import Operations.ScalarTree
public import Operations.StartupTransfer
import EsmSplit.CoreJS.Machine

namespace EsmSplit.Approaches.Operations.LiveThrowFixture

open CoreJS CoreJS.LinkedBehavior EsmSplit ModuleFiles

public def entry := "entry.mjs"
public def counter := "counter.mjs"

/-- Both writers move with the binding they update. Declare every output request in this batch. -/
public def ops : List Operation :=
  [.batch [⟨entry, counter, [0, 1, 2], .declared []⟩] [(entry, [counter])] .checked]

/-- Everything the post-startup client consumes is about the actual readback. -/
public structure Disk where
  input : GraphInput
  final : GraphState
  tree : Readback
  q : Program
  files : final.CertifiedOutput (GraphRealization.decode input final tree) q
  startup : StartupAt final.promises final.installed q final.startupDisplay World.probe referenceFuel
  before : CheckedLink final.installed World.probe final.startupDisplay
  after : CheckedLink q World.probe final.startupDisplay

/-- Give the client the original installed program and the program actually
reinstalled from the reread files. The callback runs before promotion. -/
public def stage (source out work : System.FilePath) (client : Disk → Except String α) :
    IO (Except String α) := do
  let parsed ← loadModule source
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program parsed.writtenImports)
  let input ← IO.ofExcept (({} : GraphInput).push file)
  match start : GraphState.init [] entry input with
  | .error why => return .error why
  | .ok initial =>
    match applied : applyAll (·.apply · []) initial ops with
    | .error why => return .error (toString why)
    | .ok final =>
      let shape := final.checked.program.modules.map fun m =>
        (m.name, m.body.map Prod.fst, (m.imports.map (·.source)).eraseDups)
      let expected := [(entry, [3,4], [counter]), (counter, [0,1,2], [])]
      unless decide (shape.Perm expected) && final.startupDisplay.isEmpty do
        return .error s!"unexpected layout: {repr shape}"
      certifyOutput (← IO.ofExcept (ScalarTree.outputParts final)) out work fun tree => pure do
        let ⟨physical⟩ ← GraphRealization.check input initial final tree
        let ⟨q, installed, target⟩ ← (physical.strict start applied).output
        let original ← final.originalLink
        let pair : CheckedProbePair final.installed final.layout.installed := ⟨original.link, ← final.layout.link⟩
        have ps := (GraphState.applyAll_context applied).2.2.trans (GraphState.init_promises start)
        have hw : HostPromise.Worlds final.promises World.probe := by simp [ps, HostPromise.Worlds]
        let d := final.startupDisplay
        let ⟨sourceRun⟩ ← checkLinkedStartup hw (pair.before.forWorld World.probe d)
        let .isTrue level := decEq final.layout.strength .allOutcomes | throw "layout is not exact"
        let ⟨startup⟩ ← checkStartupAt sourceRun ⟨pair, final.layout.proof⟩ level
        let files := final.readback (placementOnly := false) physical.decoded
          (installed.trans (congrArg Except.ok target)) (fun _ => ⟨_, _, startup⟩)
        client ⟨input, final, tree, q, ⟨files, installed⟩, target.symm ▸ startup,
          pair.before.forWorld World.probe d, target.symm ▸ pair.after.forWorld World.probe d⟩

/-- Read the same live exports after a normal return and after each caught throw. -/
public def observe (p : Program) : Except String Unit := do
  let link ← checkLink p
  let ns ← EntryExports.resolve entry link.linked
  let addr := fun (name : Name) => match ns.lookup name with
    | some a => Except.ok a
    | none => Except.error s!"missing export {name}"
  let count ← addr "count"
  let alias ← addr "alias"
  let snapshot ← addr "snapshot"
  unless count == alias && count != snapshot do throw "wrong alias or snapshot address"
  let .ok () initial := Machine.runProgram World.probe [] 128 p | throw "startup did not complete"
  let value := fun (s : State World.probe) a => (s.cellAt a).bind Binding.value
  unless value initial count == some (.num 0) && value initial snapshot == some (.num 0) do
    throw "wrong initial values"
  let some normal := value initial (← addr "write") | throw "missing normal writer"
  let some writer := value initial (← addr "writeThenThrow") | throw "missing writer"
  let some reader := value initial (← addr "read") | throw "missing reader"
  let readState (s : State World.probe) (n : Float) : Except String (State World.probe) := do
    let .ok v after := Machine.call 128 reader .undef [] s | throw "reader failed"
    unless v == .num n && value after count == some (.num n) && value after alias == some (.num n) &&
        value after snapshot == some (.num 0) do throw "wrong exported state"
    return after
  let .ok (.num 2) wrote := Machine.call 128 normal .undef [.num 2] initial | throw "wrong normal return"
  let mut s ← readState wrote 2
  for n in [5,9] do
    let .ok (.error (.num 7)) caught := attempt (Machine.call 128 writer .undef [.num n]) s | throw "wrong call outcome"
    s ← readState caught n

end EsmSplit.Approaches.Operations.LiveThrowFixture
