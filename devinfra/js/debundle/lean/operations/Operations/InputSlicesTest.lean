module

import Operations.InputSlices

open EsmSplit EsmSplit.Approaches.Operations

private def entry := "entry.mjs"
private def library := "library.mjs"
private def target := "sub/factory.mjs"
private def left := "function () { /* 🌱 L */ return seed; }"
private def right := "function () { /* 🌱 R */ return 7; }"

private def outer (inner : String) :=
  "function make() {\n return [" ++ inner ++ ", " ++ right ++ "];\n}"

private def split (inner : String) (ops : List Operation := []) : Except String CallableReceiver.Plan :=
  CallableReceiver.prepare
    [(entry, "import { result } from './library.mjs'; export const answer = result;"),
     (library, "/* 🌱 */ const seed = 7; " ++ outer inner ++ " export const result = make();")]
    entry (.move ⟨library, target, [0, 1], .exact []⟩ :: ops)

private def check (p : CallableReceiver.Plan) (wanted : List (Nat × String)) : IO Unit := do
  let some s := InputSlices.derive? p | throw (IO.userError "no input witness")
  -- Two entry units precede the library. Its local ordinal 1 is graph unit 3.
  unless s.entries.length == wanted.length && wanted.all (fun (k, t) => s.entries.contains ((3, k), t)) do
    throw (IO.userError s!"unexpected eligible slices: {repr s.entries}")

private def badGraphs : IO Unit := do
  let file := (entry, "export function keep() { return 0; }")
  for sources in [[], [file, file], [file, (library, "export {};")],
      [(entry, "import './missing.mjs';")]] do
    if (CallableReceiver.prepare sources entry []).isOk then
      throw (IO.userError "accepted ambiguous, unreachable or missing input")
  if (split left [.rename ⟨target, "absent", "fresh"⟩]).isOk then
    throw (IO.userError "silently dropped refused operation")
  let alias ← IO.ofExcept (CallableReceiver.prepare
    [(entry, "import './ENTRY.mjs';"), ("ENTRY.mjs", file.2)] entry [])
  if (InputSlices.derive? alias).isSome then throw (IO.userError "accepted case-folded file alias")

private def wrongSites (p : CallableReceiver.Plan) : IO Unit := do
  let some m := p.initial.installed.find library | throw (IO.userError "missing library")
  let some (_, stmt) := m.body.find? (·.1 == 3) | throw (IO.userError "missing factory")
  let .funDecl (.mk n kind self ps body _) := stmt | throw (IO.userError "expected ordinary factory")
  for site in [none, some (1, 1), some (3, 0), some (3, 2), some (3, 97)] do
    let altered := CoreJS.Stmt.funDecl (.mk n kind self ps body site)
    if (InputSliceCheck.commonSites? 3 stmt altered).isSome then
      throw (IO.userError "accepted lost, local, folded or invented site")
  let some s := InputSlices.derive? p | throw (IO.userError "no factory witness")
  for key in [(1, 1), (3, 0), (3, 97), (99, 1)] do
    if (s.entries.lookup key).isSome then throw (IO.userError "fabricated coordinate found")

private def aliases : IO Unit := do
  let source := "export {}; function create() { return " ++ right ++ "; } " ++
    "export const x = create(); export const alias = x; export const fresh = create(); " ++
    "export const arrow = () => 7; export const obj = { method() { return 7; } }; " ++
    "export async function deferred() { await 0; }"
  let p ← IO.ofExcept (CallableReceiver.prepare [(entry, source)] entry [])
  let some s := InputSlices.derive? p | throw (IO.userError "no alias witness")
  unless s.entries.length == 2 do throw (IO.userError "licensed nonordinary site")
  -- A probe checks the supplied IDs, never builds the pre-startup view.
  let some run := CallableReceiver.run? p.initial.installed p.final.startupDisplay 100
    | throw (IO.userError "alias fixture failed to run")
  let some x := run.address? "x" | throw (IO.userError "missing closure")
  let some y := run.address? "fresh" | throw (IO.userError "missing second allocation")
  unless run.address? "alias" == some x && x != y do throw (IO.userError "alias identity lost")
  for addr in [x, y] do
    let some key := CallableReceiver.keyAt? run.state addr | throw (IO.userError "missing site")
    unless key == (1, 2) && s.entries.lookup key == some right do
      throw (IO.userError "lost lexical identity")

public def main : IO Unit := do
  badGraphs
  aliases
  let plan ← IO.ofExcept (split left)
  check plan [(1, outer left), (2, left), (3, right)]
  wrongSites plan
  let changed := left.replace "🌱 L" "🌵 L"
  check (← IO.ofExcept (split changed)) [(1, outer changed), (2, changed), (3, right)]
  let renamed ← IO.ofExcept (split left [.rename ⟨target, "seed", "start"⟩])
  if renamed.final.startupDisplay.isEmpty then throw (IO.userError "rename missing at startup")
  check renamed [(3, right)]
  check (← IO.ofExcept (split left [.rename ⟨target, "make", "build"⟩])) [(2, left), (3, right)]
  check (← IO.ofExcept (split "function () { return import('./dep.mjs'); }")) [(3, right)]
