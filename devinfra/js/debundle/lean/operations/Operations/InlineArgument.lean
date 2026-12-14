module

public import Operations.ArgumentSource
public import Operations.SourceAllocation

public section

namespace EsmSplit.Approaches.Operations.InlineArgument

open CoreJS ModuleFiles LiveClosureSource SourceAllocation

variable {p : CallableReceiver.Plan} {tree : Readback} {c : SourceReplayWorld.Certified p tree}
    {program : Program} {fuel index : Nat}

/-- One inline argument of a direct call in a linked const initializer.
The schedule before this unit and all argument expressions run stock.
The body and parameters of the ordinary anonymous closure are unrestricted. -/
structure Row (c : SourceReplayWorld.Certified p tree) (program : Program) (fuel index : Nat) where
  checked : program = p.initial.installed ∨ program = c.candidate
  linked : LinkedBehavior.CheckedLink program World.probe p.final.startupDisplay
  id : Nat
  name : Name
  env : Env
  callee : Expr
  pre : List Expr
  fn : Func
  rest : List Expr
  unitAt : (unitsOf linked.linked)[index]? =
    some (id, .decl .const name (.call callee (pre ++ .func fn :: rest)), env)
  normal : fn.kind = .normal
  anonymous : fn.self = false
  part : Nat
  site : fn.sourceSite = some (id, part)
  text : String
  source : c.view.input.entries.lookup (id, part) = some text
  n : Nat
  budget : fuel = n + 2 + pre.length + 2
  prior : State World.probe
  reached : runUnits fuel ((unitsOf linked.linked).take index) linked.ready = .ok () prior
  target : Val
  base : State World.probe
  evaluated : evalExpr (n + 2 + pre.length) env callee { prior with region := id + 1 } = .ok target base
  xs : List Val
  before : State World.probe
  earlier : evalArgs (n + 2 + pre.length) env pre base = .ok xs before
  addr : Addr
  created : State World.probe
  made : evalExpr (n + 1) env (.func fn) before = .ok (.obj addr) created
  ys : List Val
  ready : State World.probe
  later : evalArgs (n + 1) env rest created = .ok ys ready

theorem Row.fresh (r : Row c program fuel index) :
    r.before.objAt r.addr = none ∧ Live r.created r.addr r.env r.fn :=
  allocated r.normal r.anonymous r.made

/-- The ordinary argument evaluator actually passes this address. Prefix
length counts expressions, even when a spread produces several values. -/
theorem Row.passed (r : Row c program fuel index) (call : Nat → Call World.probe) :
    rhs call (fuel - 1) r.env (.call r.callee (r.pre ++ .func r.fn :: r.rest))
      { r.prior with region := r.id + 1 } =
    call (r.n + 2 + r.pre.length) r.target .undef (r.xs ++ .obj r.addr :: r.ys) r.ready := by
  have depth : fuel - 1 = r.n + 2 + r.pre.length + 1 := by have := r.budget; omega
  rw [depth, rhs, callSite, ArgumentSource.split_args r.env r.pre _ (r.n + 1)]
  simp only [directExprCall, evalArgs, Expr.argument, Bool.false_eq_true, ↓reduceIte,
    pure_bind, M.bind_apply, r.evaluated, r.earlier, r.made, r.later]
  rfl

def derive? (c : SourceReplayWorld.Certified p tree)
    (checked : program = p.initial.installed ∨ program = c.candidate)
    (fuel index position : Nat) : Option (Row c program fuel index) := do
  match hl : link program (initialState World.probe program.regions p.final.startupDisplay) with
  | .ok linked initial =>
    match hu : (unitsOf linked)[index]? with
    | some (id, .decl .const name (.call callee args), env) =>
      let pre := args.take position
      match cut : args.drop position with
      | .func fn :: rest =>
        let ⟨normal⟩ ← SyntaxMatch.scalarEq fn.kind .normal
        let ⟨anonymous⟩ ← SyntaxMatch.scalarEq fn.self false
        let some (_, part) := fn.sourceSite | none
        let ⟨site⟩ ← SyntaxMatch.scalarEq fn.sourceSite (some (id, part))
        let n := fuel - (pre.length + 4)
        let k := n + 2 + pre.length
        let ⟨budget⟩ ← SyntaxMatch.scalarEq fuel (k + 2)
        match source : c.view.input.entries.lookup (id, part) with
        | some text =>
          match hr : runUnits fuel ((unitsOf linked).take index) initial with
          | .ok () prior =>
            match he : evalExpr k env callee { prior with region := id + 1 } with
            | .ok target base =>
              match hx : evalArgs k env pre base with
              | .ok xs before =>
                match hm : evalExpr (n + 1) env (.func fn) before with
                | .ok (.obj addr) created =>
                  match hy : evalArgs (n + 1) env rest created with
                  | .ok ys ready =>
                    have argsEq : pre ++ .func fn :: rest = args := by
                      rw [← cut]; exact List.take_append_drop position args
                    return ⟨checked, ⟨linked, initial, hl⟩, id, name, env, callee, pre, fn, rest,
                      by rw [argsEq]; exact hu, normal, anonymous, part, site, text, source,
                      n, budget, prior, hr, target, base, he, xs, before, hx, addr, created, hm, ys, ready, hy⟩
                  | _ => none
                | _ => none
              | _ => none
            | _ => none
          | _ => none
        | none => none
      | _ => none
    | _ => none
  | _ => none

end EsmSplit.Approaches.Operations.InlineArgument

end
