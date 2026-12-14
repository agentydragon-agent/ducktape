module

import Operations.SourceEvidence
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles

open EsmSplit EsmSplit.Approaches.Operations ModuleFiles CoreJS

private def entry := "entry.mjs"
private def target := "sub/factory.mjs"
private def left := "function () { /* 🌱 L */ return seed; }"
private def right := "function () { /* 🌱 R */ return 7; }"

private def factory (a : String) := "function make() { return [" ++ a ++ ", " ++ right ++ "]; }"

private def split (a : String) (renames : List Operation := []) : Except String CallableReceiver.Plan :=
  let source := "const seed = 7; " ++ factory a ++ "\nexport const maker = make; " ++
    "const pair = make(); export const x = pair[0]; export const y = pair[1]; export const alias = x;"
  let ops : List Operation := [.move ⟨entry, target, [0, 1], .exact []⟩]
  CallableReceiver.prepare [(entry, source)] entry (ops ++ renames)

private def answers {p tree} (j : SourceEvidence.Joined p tree) (program : Program)
    (edited : List String) : IO Unit := do
  let some run := CallableReceiver.run? program p.final.startupDisplay 200
    | throw (IO.userError "graph did not finish")
  unless run.state.display == p.final.startupDisplay do throw (IO.userError "wrong startup display")
  for name in ["x", "alias", "y", "maker"] do
    let some addr := run.address? name | throw (IO.userError s!"missing export {name}")
    let receiver := Val.obj addr
    let .ok method state := getProp (callFn 20) receiver (.str "toString") run.state
      | throw (IO.userError "lookup failed")
    unless method == .obj functionToString do throw (IO.userError "wrong intrinsic")
    let result := LiveClosureSource.dispatch j.view 20 method receiver [] state
    if edited.contains name then
      let .unknown (.model "unverified ordinary callable source") _ := result
        | throw (IO.userError "answered an edited site")
    else
      let .ok (.str actual) _ := result | throw (IO.userError s!"no text for {name}")
      unless actual.toString? == some (if name == "maker" then factory left else if name == "y" then right else left) do
        throw (IO.userError "wrong raw text")

private inductive Case where
  | unchanged | tampered | omitted | empty | renamed | capture | stale
  deriving BEq

private def stage (root : System.FilePath) (label : String) (author p : CallableReceiver.Plan)
    (kind : Case) : IO Unit := do
  let parts ← author.final.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      author.final.nodes part.file.source (some part.file.name) part.renames.display)
    pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes,
            renames := part.renames } : OutputPart)
  let out := root / label
  let verdict ← certifyOutput parts out (root / "work") fun tree => do
    if kind == .stale then
      discard <| IO.ofExcept (GraphRealization.check author.input author.initial author.final tree)
      let stale := SourceEvidence.check p tree
      let .error why := stale | throw (IO.userError "accepted a stale physical display")
      unless why.contains "requested display" do throw (IO.userError why)
      return stale.map fun _ => ()
    let _ ← IO.ofExcept <| (GraphRealization.check p.input p.initial p.final tree).mapError
      fun reason => s!"{label}: {reason}"
    let joined := SourceEvidence.check p tree
    if kind == .tampered then return joined.map fun _ => ()
    let j ← IO.ofExcept joined
    let rows := j.view.rows
    if kind == .omitted || kind == .empty then
      unless rows.length > 1 do throw (IO.userError "no sibling to omit")
      let fewer := if kind == .empty then [] else rows.drop 1
      let _ ← IO.ofExcept (CallablePromotion.check p tree fewer)
      return (CallablePromotion.checkView SourceEvidence.projection p tree fewer).map fun _ => ()
    let edited := match kind with
      | .capture => ["maker", "x", "alias"]
      | .renamed => ["maker"]
      | _ => []
    if !edited.isEmpty then
      let expected := if kind == .capture then 1 else 2
      unless rows.length == expected && (SourceEvidence.projection p []).isNone do
        throw (IO.userError "stale view after rename")
    else
      unless rows.length == 3 do throw (IO.userError "incomplete view")
    let decoded ← IO.ofExcept (GraphRealization.decode p.input p.final tree)
    let installed ← IO.ofExcept (LinkedInput.installTemplates decoded p.final.templates)
    let some owner := installed.find target | throw (IO.userError "missing moved module")
    unless !owner.body.isEmpty do throw (IO.userError "empty split")
    answers j p.initial.installed edited
    answers j installed edited
    return .ok ()
  let accept := kind == .unchanged || kind == .renamed || kind == .capture
  unless verdict.isOk == accept && (← out.pathExists) == accept do
    throw (IO.userError s!"{label}: unexpected promotion {repr verdict}")

public def main : IO Unit := IO.FS.withTempDir fun root => do
  let original ← IO.ofExcept (split left)
  stage root "moved" original original .unchanged
  stage root "omitted" original original .omitted
  stage root "empty" original original .empty
  let edited ← IO.ofExcept (split (left.replace "🌱 L" "🌱 X"))
  stage root "tampered" edited original .tampered
  let renamed ← IO.ofExcept (split left [.rename ⟨target, "make", "build"⟩])
  stage root "renamed" renamed renamed .renamed
  let captured ← IO.ofExcept (split left [.rename ⟨target, "seed", "initial"⟩])
  stage root "capture" captured captured .capture
  stage root "stale" original captured .stale
