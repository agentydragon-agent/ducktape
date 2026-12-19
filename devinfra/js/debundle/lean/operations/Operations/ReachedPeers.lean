module

public import Operations.ReachedCallGuard
public import Operations.TwoCallCuts

@[expose] public section
namespace EsmSplit.Approaches.Operations.ReachedPeers

open CoreJS CoreJS.LinkedBehavior ScheduleFrontier ReachedCallEffects

local instance : DecidableEq Access := fun ⟨a,b⟩ ⟨c,d⟩ =>
  decidable_of_iff (a = c ∧ b = d) (by simp)

abbrev Engine (machine : Bool) (n : Nat) : List LinkedUnit → M w Unit :=
  if machine then Machine.runUnits n else runUnits n

abbrev Diamond (s : State World.probe) (u call : LinkedUnit) :=
  ∀ machine (w : World) d n, Engine machine n [u,call] (linkState w d s) =
    Engine machine n [call,u] (linkState w d s)

theorem swap {s : State World.probe} {u c : LinkedUnit}
    (law : ConstantCallPlacement.Runs s [c,u] [u,c])
    (a : OrderedMachine.pureStart [c,u] = true) (b : OrderedMachine.pureStart [u,c] = true) :
    Diamond s u c := by
  intro m w d n
  have h := ReachedCallCut.pair law a b (w := w) (d := d) rfl n
  cases m
  exact h.1.symm
  exact h.2.symm

structure Call (s : State World.probe) (call : LinkedUnit) where
  fx : Effect
  cross : ∀ {j env x e}, (p : MachineIntrinsicBudget.Capture [] s env x e .const) →
    Except String (PLift (Independent (peerEffects p) fx → Diamond s (peerRow j env x e) call))

def call? (s : State World.probe) : (u : LinkedUnit) → Option (Call s u)
  | (i,.decl .const x (.call (.var f) []),env) => do
    if let some wr := Writer.check? s i env f x then
      return ⟨wr.effects, fun {j _ _ rhs} p => do
        let some ⟨_,lit⟩ := rhs.literalValue?.attach | throw "writer needs a literal peer"
        let .isTrue empty := decEq p.source.cells [] | throw "literal reads a cell"
        return ⟨fun ind => swap (writer (j := j) wr p.bound lit (by simpa [peerEffects, empty] using ind)) rfl rfl⟩⟩
    else
      let c ← SharedPrefix.callee? s env f
      let ⟨dst,bound⟩ ← (env.vars.lookup x).attach
      let .isFalse ne := decEq c.src dst | none
      return ⟨readerEffects c dst, fun {j _ _ _} p =>
        .ok ⟨fun ind => swap (reader (i := i) (j := j) c bound ne p ind) rfl rfl⟩⟩
  | _ => none

abbrev Reaches (s t : State World.probe) (u : LinkedUnit) :=
  ∀ m (w : World) d n z, Engine m n [u] (linkState w d s) = .ok () z → z = linkState w d t

structure Frame (s : State World.probe) (u call : LinkedUnit) where
  next : State World.probe
  reached : Reaches s next u
  fx : Effect
  cross : ∀ cf, Except String (PLift (Independent fx cf → Diamond s u call))

def lexical? (s : State World.probe) (call : LinkedUnit) : (u : LinkedUnit) → Option (Frame s u call)
  | (j,.decl .const x e,env) => do
    let p ← MachineIntrinsicBudget.capture? [] s env x e .const
    let r ← SharedPrefix.resolve? env x e
    let ⟨budget, done⟩ ← MachineDeclaration.lexicalBudget? s j (kind := .const) (by decide) r
    return ⟨budget.next, by
      intro m w d n z
      have h := ReachedCallGuard.peerRuns (kind := .const) (by decide) done w d n
      cases m
      exact TwoCallCuts.reached h.1
      exact TwoCallCuts.reached h.2, peerEffects p, fun cf => do
        let some c := call? s call | throw "call not reached at peer"
        let .isTrue same := decEq c.fx cf | throw "call footprint changed"
        let ⟨law⟩ ← c.cross (j := j) p
        return ⟨same ▸ law⟩⟩
  | _ => none

/-- Uncrossed prefix rows only need a singleton success law. A barrier can
never supply a crossed pair, even when it is an inert source declaration. -/
def frame? (s : State World.probe) (call u : LinkedUnit) : Option (Frame s u call) := do
  if let some f := lexical? s call u then return f
  let barrier : ∀ cf, Except String (PLift (Independent none cf → Diamond s u call)) :=
    fun _ => .error "crossed an opaque prefix row"
  if let some a := ScalarFrames.Write.check? u then
    return ⟨{s.assign a.cell a.value with region := 0}, by
      intro m w d n z; cases m
      exact TwoCallCuts.reached (a.evalStep w n _)
      exact TwoCallCuts.reached (a.machineStep w n _), none, barrier⟩
  let .isTrue idle := decEq u.stmt.inert true | none
  let .isTrue tick := decEq (OrderedMachine.pureStart [u]) true | none
  let .isTrue root := decEq s.region 0 | none
  return ⟨s, by
    intro m w d n z
    have h := TwoCallCuts.hoistStep u idle tick (t := linkState w d s) root n
    cases m
    exact h.1 z
    exact h.2 z, none, barrier⟩

end EsmSplit.Approaches.Operations.ReachedPeers
end
