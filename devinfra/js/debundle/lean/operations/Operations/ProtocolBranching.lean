module

public import Operations.PrefixOutcomes

@[expose] public section

namespace EsmSplit.Approaches.Operations.ProtocolBranching

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink

/-- The first interaction is a direct call. Its finite replies do not
change state. Further interactions run in the ordinary evaluator. -/
inductive Reply where
  | returned (value : Val)
  | raised (error : Val)
  deriving DecidableEq

structure Protocol where
  operation : String
  receiver : Val
  arguments : List Val
  allowed : List Reply

variable {p q : Program} {w : World} {d : Display} {n : Nat} {spec : Protocol}

def Reply.result (r : Reply) (s : State w) : Res w Val :=
  match r with
  | .returned v => .ok v s
  | .raised e => .throw e s

/-- Substitute a reply only at this suspension. A throw skips the
initializer assignment and the entire continuation. -/
def finish (c : OpenCall w) (s : State w) (r : Reply) : Res w Unit :=
  c.invoke (fun _ _ _ => r.result) s

def Observed : Res w Unit → Prop
  | .ok () _ | .throw _ _ => True
  | _ => False

structure Request (p q : Program) (w : World) (d : Display) (n : Nat) (spec : Protocol) where
  site : TerminalCall
  rest : List LinkedUnit
  atCall : State w
  operation : site.callee = .host spec.operation
  receiver : spec.receiver = .undef
  arguments : [site.argument] = spec.arguments
  source : Reaches p d callFn (n + 2) site.id (site.withRest callFn n rest) atCall
  target : Reaches q d callFn (n + 2) site.id (site.withRest callFn n rest) atCall

def Request.call (req : Request p q w d n spec) : OpenCall w :=
  req.site.withRest callFn n req.rest

def Request.reverse (req : Request p q w d n spec) : Request q p w d n spec :=
  ⟨req.site, req.rest, req.atCall, req.operation, req.receiver, req.arguments, req.target, req.source⟩

end EsmSplit.Approaches.Operations.ProtocolBranching

namespace EsmSplit.Approaches.Operations.ReplyTree

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink ProtocolBranching

variable {p q : Program} {w : World} {d : Display} {n : Nat} {spec : Protocol}

/-- Keep the source cursor as well as the matching suspension. It is
the only way to reach a child, by resuming this initializer. -/
structure Cursor (p q : Program) (w : World) (d : Display) (n : Nat) (spec : Protocol)
    extends ProtocolBranching.Request p q w d n spec where
  unit : LinkedUnit
  before : State w
  position : AfterPrefix p d callFn n (unit :: rest) before
  direct : directInitializer? before unit = some site
  region : atCall = { before with region := site.id + 1 }

def suspendAt (cut : ExchangeCut.Checked p q) (spec : Protocol)
    {unit : LinkedUnit} {rest : List LinkedUnit} {s : State w}
    (position : AfterPrefix p d callFn n (unit :: rest) s) :
    Except String { c : Cursor p q w d n spec // c.unit = unit ∧ c.rest = rest ∧ c.before = s } := do
  match found : directInitializer? s unit with
  | none => throw "expected a direct initializer"
  | some site =>
    let .isTrue request := (inferInstance : Decidable
      (site.callee = .host spec.operation ∧ spec.receiver = .undef ∧ [site.argument] = spec.arguments))
      | throw "request mismatch"
    let .isTrue outside := (inferInstance : Decidable (site.id ∉ cut.left.map LinkedUnit.id))
      | throw "call inside exchange"
    have hit := position.reaches found
    return ⟨⟨⟨site, rest, { s with region := site.id + 1 }, request.1, request.2.1,
      request.2.2, hit, cut.reaches outside hit⟩, unit, s, position, found, rfl⟩, rfl, rfl, rfl⟩

def root (cut : ExchangeCut.Checked p q) (w : World) (d : Display) (n count : Nat) (spec : Protocol) :
    Except String (Cursor p q w d n spec) := do
  let linked := cut.pair.before.forWorld w d
  let .isTrue initial := (inferInstance : Decidable (linked.ready.region = 0)) | throw "not at root"
  let ⟨s, ⟨before⟩⟩ ← PrefixOutcomes.advance p w d n count (executableUnits linked) linked.ready
    (.start linked initial)
  match shape : (executableUnits linked).drop count with
  | [] => throw "missing root"
  | u :: rest =>
    have cursor : AfterPrefix p d callFn n (u :: rest) s := shape ▸ before
    return (← suspendAt cut spec cursor).val

end EsmSplit.Approaches.Operations.ReplyTree

namespace EsmSplit.Approaches.Operations.ProtocolBranching

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink

variable {p q : Program} {w : World} {d : Display} {n : Nat} {spec : Protocol}

/-- Finite alternatives use the same reached request as a tree root,
without needing the cursor for a later call. -/
def locate (cut : ExchangeCut.Checked p q) (w : World) (d : Display)
    (n count : Nat) (spec : Protocol) : Except String (Request p q w d n spec) := do
  return (← ReplyTree.root cut w d n count spec).toRequest

structure Certificate (p q : Program) (w : World) (d : Display) (n : Nat) (spec : Protocol)
    extends Request p q w d n spec where
  nonempty : spec.allowed ≠ []
  complete : ∀ r ∈ spec.allowed, Observed (finish toRequest.call atCall r)

def checkReplies (c : OpenCall w) (s : State w) : (rs : List Reply) →
    Except String (PLift (∀ r ∈ rs, Observed (finish c s r)))
  | [] => .ok ⟨by simp⟩
  | r :: rs => do
    let current ← (show Except String (PLift (Observed (finish c s r))) from
      match finish c s r with
      | .ok () _ => .ok ⟨True.intro⟩
      | .throw _ _ => .ok ⟨True.intro⟩
      | .fuel => .error "reply exhausted fuel"
      | .unknown _ _ => .error "unanswered reply branch"
      | .violated _ => .error "reply violated a premise")
    let ⟨tail⟩ ← checkReplies c s rs
    return ⟨by
      intro a mem
      rcases List.mem_cons.mp mem with rfl | later
      · exact current.down
      · exact tail a later⟩

def check (req : Request p q w d n spec) (cases : List Reply) :
    Except String (Certificate p q w d n spec) := do
  let .isTrue nonempty := (inferInstance : Decidable (spec.allowed ≠ [])) | throw "empty protocol"
  let .isTrue coverage := (inferInstance : Decidable (spec.allowed.Perm cases)) | throw "incomplete protocol"
  let ⟨done⟩ ← checkReplies req.call req.atCall cases
  return ⟨req, nonempty, fun r mem => done r (coverage.mem_iff.mp mem)⟩

def Certificate.reverse (cert : Certificate p q w d n spec) : Certificate q p w d n spec :=
  ⟨cert.toRequest.reverse, cert.nonempty, cert.complete⟩

def Handles (req : Request p q w d n spec) (r : Reply) (after : State w) : Prop :=
  callFn (n + 2) (.host spec.operation) spec.receiver spec.arguments req.atCall = r.result after

/-- The ordinary evaluator resumes in the state *returned by dispatch*.
A raised reply instead ends there, including all preceding effects. -/
theorem Handles.runs {r : Reply} {req : Request p q w d n spec} {after : State w}
    (handled : Handles req r after) :
    runProgram w d (n + 4) p = finish req.call after r ∧
    runProgram w d (n + 4) q = finish req.call after r := by
  unfold Handles at handled
  rw [req.receiver, ← req.arguments, ← req.operation] at handled
  rw [req.source.runProgram, req.target.runProgram]
  simp only [finish, Request.call, OpenCall.invoke, TerminalCall.withRest, M.bind_apply, handled]
  exact ⟨rfl, rfl⟩

/-- The open check also covers ordinary startup whenever its handler
supplies the selected reply. It does not posit several answers from
one deterministic world. -/
theorem Certificate.realize (cert : Certificate p q w d n spec) {r : Reply}
    (allowed : r ∈ spec.allowed)
    (reply : callFn (n + 2) (.host spec.operation) spec.receiver spec.arguments cert.atCall =
      r.result cert.atCall) :
    Observed (runProgram w d (n + 4) p) ∧
    runProgram w d (n + 4) p = runProgram w d (n + 4) q := by
  have handled : Handles cert.toRequest r cert.atCall := reply
  obtain ⟨left, right⟩ := handled.runs
  exact ⟨left.symm ▸ cert.complete r allowed, left.trans right.symm⟩

theorem Certificate.installed {state : GraphState} {actual : Except String Program}
    (cert : Certificate state.installed state.layout.installed w state.startupDisplay n spec)
    {output : Program}
    (files : state.CertifiedOutput actual output) :
    Nonempty (Certificate state.installed output w state.startupDisplay n spec) ∧
    Nonempty (Certificate output state.installed w state.startupDisplay n spec) := by
  rw [files.target]
  exact ⟨⟨cert⟩, ⟨cert.reverse⟩⟩

end EsmSplit.Approaches.Operations.ProtocolBranching

end
