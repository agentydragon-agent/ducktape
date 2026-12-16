module

import Operations.OrderedMachine
import EsmSplit.CoreJS.LinkedPivotCheck
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def guardedCall (guardName fn : Name) (args : List Expr) : Stmt :=
  .ite (.unary .not (.var guardName)) (.expr (.call (.var fn) args)) (.block [])

-- Changed scopes allow both direct call forms, but an argument can suspend
-- with the caller's environment still on the machine stack.
example (x f : Name) : MachineScope.supported (guardedCall x f []) = true := rfl
example (x f y : Name) : MachineScope.supported (guardedCall x f [.var y]) = true := rfl
example (x f y : Name) :
    MachineScope.supported (guardedCall x f [.prim .awaitValue [.var y]]) = false := rfl

private def add (input : GraphInput) (name source : String) : Except String GraphInput := do
  let parsed ← NativeJs.resolveSource source
  input.push (← GraphModule.fromAST name parsed.program (some parsed.writtenImports.toList))

private inductive ReadCase where
  | literal
  | membership
  | instanceCheck
  | computed
  | record
  | methods
  | regexp
  | spread
  | array
  | method
  | branch

private def exercise (kind : DeclKind) (test : ReadCase) : IO Unit := do
  let keyword := if kind == .var then "var" else "const"
  let provider := "export const table = {value: 7}; export const key = 'value'; export const offset = 5;"
  let (imports, initializer, provider, expected) := match test with
    | .literal => ("alias", "alias['value']", "export const alias = {value: 7};", (7 : Float))
    | .membership => ("key, alias", "key in alias ? 7 : 0",
        "const proto = {get value() {throw 3;}}; export const alias = {__proto__: proto}, key = 'value';", 7)
    | .instanceCheck => ("item, Ctor", "item instanceof Ctor ? 7 : 0",
        "export function Ctor() {} export const item = new Ctor();", 7)
    | .computed => ("table, key, offset", "table[key] + offset", provider, 12)
    | .branch => ("table, key, offset", "!offset && table.missing() ? 0 : table[key] + offset", provider, 12)
    | .method => ("table, key, offset", "table[key](offset)",
        "export const table = {value: 7, read(x) {return this.value + x;}}; " ++
        "export const key = 'read'; export const offset = 5;", 12)
    | .methods => ("read, key, alias, bias, add, factor, sample",
        "sample({[read]() { return super.value === void 0 ? this.n + bias : 0; }, " ++
        "get [key]() { return this.n + add; }, set [alias](x) { this.n = x * factor; }})",
        "export const read = 'read', key = 'value', alias = key, bias = 1, add = 3, factor = 2; " ++
        "export function sample(o) { o.value = 4; " ++
        "const other = {__proto__: {value: 99}, n: 5, read: o.read}; return o.value + other.read(); }", 17)
    | .array => ("table, key, offset", "[offset, table[key] + offset][1]", provider, 12)
    | .regexp => ("offset", "({pattern: /a/g}).pattern === /a/g ? 0 : offset", provider, 5)
    | .spread => ("table, offset", "({value: 0, ...table, extra: offset}).value", provider, 7)
    | .record => ("table, key, offset", "({value: 0, [key]: table[key] + offset}).value", provider, 12)
  let entry := "import {" ++ imports ++ "} from './provider.mjs'; " ++ keyword ++
    " cached = " ++ initializer ++ "; export const marker = 1; export {cached};"
  let input ← IO.ofExcept (add {} "entry.mjs" entry)
  let input ← IO.ofExcept (add input "provider.mjs" provider)
  let graph ← IO.ofExcept (GraphState.init [] "entry.mjs" input)
  let op := Operation.move ⟨"entry.mjs", "cache.mjs", [1], .exact ["provider.mjs"]⟩
  let next ← IO.ofExcept ((graph.apply op []).mapError (·.reason))
  let .isTrue inOrder := (inferInstance : Decidable ((next.layout.proof matches .ordered _) = true))
    | throw (IO.userError "missing ordered links")
  let left ← IO.ofExcept (checkLink next.installed)
  let right ← IO.ofExcept (checkLink next.layout.installed)
  let us := OrderedMachine.active left
  let vs := OrderedMachine.active right
  let cached := fun (u : LinkedUnit) => u.stmt matches .decl _ "cached" _
  let [u] := us.filter cached | throw (IO.userError "missing original read")
  let [v] := vs.filter cached | throw (IO.userError "missing moved read")
  let .decl k x rhs := v.stmt | throw (IO.userError "wrong declaration")
  unless k == kind && u.env != v.env do throw (IO.userError "expected a changed scope")
  let inputs ← match test, rhs with
    | .literal, .get (.var receiver) (.str (.text "value")) => pure [receiver]
    | .membership, .cond (.hasProp (.var key) (.var base)) _ _ => pure [key, base]
    | .instanceCheck, .cond (.prim .instanceOf [.var item, .var ctor]) _ _ => pure [item, ctor]
    | .computed, .binary .add (.get (.var table) (.var key)) (.var offset) => pure [table, key, offset]
    | .branch, .cond (.logical _ (.unary _ (.var offset)) _) _ (.binary .add (.get (.var table) (.var key)) _) =>
      pure [table, key, offset]
    | .method, .callMethod (.var table) (.var key) [.var offset] => pure [table, key, offset]
    | .methods, .call (.var sample) [.obj [.method (.var read) _, .getter (.var key) _, .setter (.var alias) _]] =>
      pure [sample, read, key, alias, "bias", "add", "factor"]
    | .array, .get (.arr [.var offset, .binary .add (.get (.var table) (.var key)) _]) _ =>
      pure [table, key, offset]
    | .regexp, .cond (.binary _ (.get (.obj [.init _ (.regexp _)]) _) (.regexp _)) _ (.var offset) =>
      pure [offset]
    | .spread, .get (.obj [_, .spread (.var table) [], .init _ (.var offset)]) _ =>
      pure [table, offset]
    | .record, .get (.obj [_, .init (.var key) (.binary .add (.get (.var table) _) (.var offset))]) _ =>
      pure [table, key, offset]
    | _, _ => throw (IO.userError "unexpected initializer")
  let .isTrue ok := (inferInstance : Decidable (OrderedMachine.compatible us vs = true))
    | throw (IO.userError "unsupported linked declaration")
  have _transfer := OrderedMachine.ordered (next.orderedLinks inOrder) left right ok 56
  let some dest := v.env.vars.lookup x | throw (IO.userError "missing destination")
  unless (sameUnits? [u] [v]).isSome do throw (IO.userError "scope mismatch")
  -- Redirect each free input in turn, then the destination itself.
  for name in x :: inputs do
    let some wrong := v.env.vars.lookup (if name == x then inputs.head! else x)
      | throw (IO.userError "missing binding")
    let env := { v.env with vars := (name, wrong) :: v.env.vars.filter (·.1 != name) }
    if (sameUnits? [u] [(v.id, v.stmt, env)]).isSome then
      throw (IO.userError s!"accepted a different cell for {name}")
  -- An await under an otherwise supported operator can save its declaration frame.
  let paused : Stmt := .decl kind x (.binary .add (.prim .awaitValue [.var inputs.head!]) (.num 1))
  let before := [(u.id, paused, u.env)]
  let after := [(v.id, paused, v.env)]
  unless (sameUnits? before after).isSome && !OrderedMachine.compatible before after do
    throw (IO.userError "expected refusal of a pausing initializer with matching bindings")
  -- The object test runs the setter, getter and borrowed method inside sample.
  let fuel := if test matches .methods then 256 else 64
  let .ok () s := Machine.runProgram World.probe [] fuel next.layout.installed |
    throw (IO.userError "machine stopped")
  let .ok (.num result) _ := readCell dest s | throw (IO.userError "missing cached value")
  unless result == expected do throw (IO.userError "wrong cached value")
  let suspended : Stmt := .decl kind x (.obj [.spread (.prim .awaitValue [.var inputs.head!])])
  if OrderedMachine.compatible [(u.id, suspended, u.env)] [(v.id, suspended, v.env)] then
    throw (IO.userError "accepted a pausing spread operand")
  let proto : Stmt := .decl kind x (.obj [.proto .null])
  unless OrderedMachine.compatible [(u.id, proto, u.env)] [(v.id, proto, v.env)] do
    throw (IO.userError "rejected a scope-independent null prototype")
  let pausedProto : Stmt := .decl kind x (.obj [.proto (.prim .awaitValue [.var inputs.head!])])
  if OrderedMachine.compatible [(u.id, pausedProto, u.env)] [(v.id, pausedProto, v.env)] then
    throw (IO.userError "accepted a pausing prototype operand")

private def effects : IO Unit := do
  let provider := "export const table = {}; export const key = 'value'; " ++
    "export function add(x, y) { return x + y; }"
  let entry := "import {table, key, add} from './provider.mjs'; " ++
    "table[key] = add(...[7, 5]); export const cached = table.value;"
  let input ← IO.ofExcept (add {} "entry.mjs" entry)
  let input ← IO.ofExcept (add input "provider.mjs" provider)
  let graph ← IO.ofExcept (GraphState.init [] "entry.mjs" input)
  let op := Operation.move ⟨"entry.mjs", "write.mjs", [1], .exact ["provider.mjs"]⟩
  let next ← IO.ofExcept ((graph.apply op []).mapError (·.reason))
  let .isTrue ordered := (inferInstance : Decidable ((next.layout.proof matches .ordered _) = true))
    | throw (IO.userError "expected an ordered move")
  let left ← IO.ofExcept (checkLink next.installed)
  let right ← IO.ofExcept (checkLink next.layout.installed)
  let some ⟨evidence⟩ := OrderedMachine.certify (next.orderedLinks ordered) left right
    | throw (IO.userError "no direct transfer for assignment of a call")
  have _runs := evidence.run left right 120
  let effect := fun (u : LinkedUnit) => u.stmt matches .expr (.assign (.member ..) (.call ..))
  let [u] := (OrderedMachine.active left).filter effect | throw (IO.userError "missing write")
  let [v] := (OrderedMachine.active right).filter effect | throw (IO.userError "missing moved write")
  unless u.env != v.env && (sameUnits? [u] [v]).isSome do
    throw (IO.userError "expected matching captures across changed environments")
  let .expr (.assign (.member (.var table) (.var key)) (.call (.var f) _)) := u.stmt
    | throw (IO.userError "unexpected assignment shape")
  for (name, other) in [(table, key), (key, table), (f, key)] do
    let some addr := v.env.vars.lookup other | throw (IO.userError "missing input")
    let env := { v.env with vars := (name, addr) :: v.env.vars }
    if (sameUnits? [u] [(v.id, v.stmt, env)]).isSome then
      throw (IO.userError s!"accepted a shadowed {name}")
  let pause := Expr.prim .awaitValue [.var key]
  for arg in [pause, .spreadArg pause] do
    let stmt := Stmt.expr (.assign (.member (.var table) (.var key)) (.call (.var f) [arg]))
    if OrderedMachine.compatible [(u.id, stmt, u.env)] [(v.id, stmt, v.env)] then
      throw (IO.userError "accepted a pausing operand under a call")
  let cells ← IO.ofExcept (EntryExports.resolve next.layout.installed.entry right.linked)
  let some addr := cells.lookup "cached" | throw (IO.userError "missing cached export")
  let .ok () s := Machine.runProgram World.probe [] 128 next.layout.installed
    | throw (IO.userError "moved write stopped")
  let .ok (.num 12) _ := readCell addr s | throw (IO.userError "lost the moved write")

/-- Both class forms cross the module boundary. Redirecting any free
cell (including a deferred field or method capture) must fail linking. -/
private def classes (abrupt : Bool) : IO Unit := do
  let provider := "export const field = 7, extra = 5, key = 'read'; export let calls = 0; " ++
    "export function sample(C) { const obj = new C(); return obj.x + obj.read(); } " ++
    "export function parent(base) { calls = calls + 1; " ++
    (if abrupt then "throw 17;" else "return base;") ++ " }"
  let entry := "import {field, extra, key, calls, parent, sample} from './provider.mjs'; " ++
    "class Base { [key]() { return extra; } } " ++
    "class Child extends parent(Base) { x = field; constructor() { super(); } } " ++
    "export const cached = sample(Child); export {calls};"
  let input ← IO.ofExcept (add {} "entry.mjs" entry)
  let input ← IO.ofExcept (add input "provider.mjs" provider)
  let graph ← IO.ofExcept (GraphState.init [] "entry.mjs" input)
  let op := Operation.move ⟨"entry.mjs", "classes.mjs", [1, 2], .exact ["provider.mjs"]⟩
  let next ← IO.ofExcept ((graph.apply op []).mapError (·.reason))
  let .isTrue ordered := (inferInstance : Decidable ((next.layout.proof matches .ordered _) = true))
    | throw (IO.userError "expected an ordered move")
  let left ← IO.ofExcept (checkLink next.installed)
  let right ← IO.ofExcept (checkLink next.layout.installed)
  let some ⟨proof⟩ := OrderedMachine.certify (next.orderedLinks ordered) left right
    | throw (IO.userError "no direct transfer for classes")
  have _runs := proof.run left right 248
  for (name, captures) in [("Base", ["key", "extra"]), ("Child", ["parent", "Base", "field"])] do
    let named := fun (u : LinkedUnit) => match u.stmt with
      | .decl _ x _ => name == x
      | _ => false
    let [u] := (OrderedMachine.active left).filter named | throw (IO.userError s!"missing {name}")
    let [v] := (OrderedMachine.active right).filter named | throw (IO.userError s!"missing moved {name}")
    unless u.env != v.env && (sameUnits? [u] [v]).isSome do
      throw (IO.userError s!"expected matching captures across scopes for {name}")
    let some dest := v.env.vars.lookup name | throw (IO.userError "missing class cell")
    for x in captures do
      let env := {v.env with vars := (x, dest) :: v.env.vars}
      if (sameUnits? [u] [(v.id, v.stmt, env)]).isSome then
        throw (IO.userError s!"accepted redirected capture {x}")
  let cells ← IO.ofExcept (EntryExports.resolve next.layout.installed.entry right.linked)
  let some calls := cells.lookup "calls" | throw (IO.userError "missing counter")
  let some cached := cells.lookup "cached" | throw (IO.userError "missing result")
  let s ← match abrupt, Machine.runProgram World.probe [] 256 next.layout.installed with
    | true, .throw (.num 17) s => pure s
    | false, .ok () s =>
      let .ok (.num 12) _ := readCell cached s | throw (IO.userError "wrong field or method")
      pure s
    | _, _ => throw (IO.userError "unexpected class completion")
  let .ok (.num 1) _ := readCell calls s | throw (IO.userError "wrong heritage effect")

private def pinnedUrl : IO Unit := do
  let input ← IO.ofExcept (add {} "entry.mjs" "const seed = 40; export default import.meta.url;")
  let graph ← IO.ofExcept (GraphState.init [] "entry.mjs" input)
  let op := Operation.move ⟨"entry.mjs", "seed.mjs", [0], .exact []⟩
  let next ← IO.ofExcept ((graph.apply op []).mapError (·.reason))
  let .ordered saved := next.layout.proof | throw (IO.userError "missing ordered URL move")
  let some _ := saved.allFuel? | throw (IO.userError "lost all-fuel URL transfer")
  let left ← IO.ofExcept (checkLink next.installed)
  let right ← IO.ofExcept (checkLink next.layout.installed)
  let [_, u] := OrderedMachine.active left | throw (IO.userError "missing original URL")
  let [_, v] := OrderedMachine.active right | throw (IO.userError "missing split URL")
  let .decl .const "default" (.host _) := v.stmt
    | throw (IO.userError "expected the entry's URL handle")
  unless u.env != v.env && (sameUnits? [u] [v]).isSome do
    throw (IO.userError "expected the same URL in different scopes")
  let cells ← IO.ofExcept (EntryExports.resolve next.layout.installed.entry right.linked)
  let some addr := cells.lookup "default" | throw (IO.userError "missing default export")
  let .ok () final := Machine.runProgram World.probe [] 64 next.layout.installed
    | throw (IO.userError "split URL startup stopped")
  let .ok (.host "import.meta.url entry.mjs") _ := readCell addr final
    | throw (IO.userError "wrong exported URL handle")
  let moved : Stmt := .decl .const "default" (.host "import.meta.url seed.mjs")
  if (sameUnits? [u] [(v.id, moved, v.env)]).isSome then
    throw (IO.userError "accepted a different module's URL handle")

private def abruptKey : IO Unit := do
  let fail := Func.mk (.fixed "") .normal false []
    [.expr (.prim .log [.str "key"]), .throw (.num 19)]
  let body := Func.mk (.fixed "") .method false [] [.throw (.num 23)]
  let define := fun key => Expr.obj [.method key body, .init (.str "after") (.call (.func fail) [])]
  let expr := define (.call (.func fail) [])
  unless (MachineScope.check expr).isSome do throw (IO.userError "refused a throwing key")
  let .throw (.num 19) s := Machine.runProgram World.probe [] 128 (.single [.expr expr])
    | throw (IO.userError "lost computed key throw")
  unless s.out == #["key"] do throw (IO.userError "visited a later property after a throw")
  if (MachineScope.check (define (.prim .awaitValue [.num 0]))).isSome then
    throw (IO.userError "accepted a key which can expose a suspended property frame")

private def abruptOperands : IO Unit := do
  let first := Expr.call (.func (.mk (.fixed "") .normal false []
    [.expr (.prim .log [.str "first"]), .throw (.num 19)])) []
  let later := Expr.prim .log [.str "later"]
  for expr in [Expr.hasProp first later, .prim .instanceOf [first, later]] do
    unless (MachineScope.check expr).isSome do throw (IO.userError "refused a throwing operand")
    let .throw (.num 19) s := Machine.runProgram World.probe [] 128 (.single [.expr expr])
      | throw (IO.userError "lost operand throw")
    unless s.out == #["first"] do throw (IO.userError "wrong operand order or state after throw")
  let pause := Expr.prim .awaitValue [.var "pending"]
  for expr in [Expr.hasProp (.str "key") pause, .prim .instanceOf [pause, .var "Ctor"]] do
    if (MachineScope.check expr).isSome then throw (IO.userError "accepted a pausing operand")

public def main : IO Unit := do
  pinnedUrl
  abruptOperands
  abruptKey
  effects
  classes false
  classes true
  exercise .var .literal
  exercise .const .literal
  exercise .const .membership
  exercise .const .instanceCheck
  exercise .const .computed
  exercise .var .regexp
  exercise .const .regexp
  exercise .const .spread
  exercise .const .record
  exercise .const .methods
  exercise .const .array
  exercise .const .method
  exercise .const .branch
