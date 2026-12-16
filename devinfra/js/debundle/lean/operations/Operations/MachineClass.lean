module

public import Operations.MachineDeclaration
import Operations.MachinePlainObject
import Operations.MachineRead

public section

namespace EsmSplit.Approaches.Operations.MachineClass

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior MachineProjection MachinePlainObject

variable {s t : State World.probe} {env : Env} {name : DisplayName} {ctor : Func}
  {ms : List ClassMember} {proto c : Addr} {closed : Env}

private theorem start (made : baseClassStart env name ctor ms s = .ok (proto, c, closed) t)
    (w : World) (d : Display) :
    baseClassStart env name ctor ms (linkState w d s) = .ok (proto, c, closed) (linkState w d t) := by
  unfold baseClassStart at made ⊢
  obtain ⟨p, u, hp, rest⟩ := bind_ok made
  obtain ⟨a, v, ha, rest⟩ := bind_ok rest
  simp only [M.bind_apply, alloc_from_probe hp w d, alloc_from_probe ha w d]
  simp only [initializeObj, M.bind_apply] at rest ⊢
  by_cases h : p.region = v.region <;>
    simp only [show (linkState w d v).region = v.region from rfl, h, ↓reduceIte, modifyObj] at rest ⊢ <;>
    cases rest <;> rfl

private structure Element (s : State World.probe) (env : Env) (proto c : Addr) (m : ClassMember) where
  field : Option (Bool × PropertyKey)
  next : State World.probe
  run : ∀ w d ms k n, Machine.run (n+3) (.members env proto c (m :: ms), k) (linkState w d s) =
    Machine.run n (.members env proto c ms, .membersCons field :: k) (linkState w d next)

/-- MethodDefinitionEvaluation (#sec-runtime-semantics-methoddefinitionevaluation).
The machine creates the closure with its real home and display name. -/
private def method? (s : State World.probe) (env : Env) (home : Addr) (key affix : String)
    (f : Func) (desc : Val → Desc) :
    Option {t // ∀ w d, (do
      let v ← makeClassMethod env home (.str key) affix f
      defineOwn home (.str key) (desc v)) (linkState w d s) = .ok () (linkState w d t)} := do
  if own : home.region ≠ 0 then
    match made : makeFunc {env with home := some home} f (.fixed (affix ++ key)) s with
    | .ok v u =>
      match put : defineOwn home (.str key) (desc v) u with
      | .ok () t => return ⟨t, by
          intro w d
          simp only [makeClassMethod, M.bind_apply, makeFunc_from_probe made w d]
          exact defineOwn_link own put w d⟩
      | _ => none
    | _ => none
  else none

private theorem installed {w : World} {s t : State w} (make : M w Val) (put : Val → M w Unit)
    (done : (make >>= put) s = .ok () t)
    (env : Env) (proto c : Addr) (ms : List ClassMember) (k : List Frame) (n : Nat) :
    ((Next.over k <$> guarded (do
      let v ← make
      put v
      pure (.members env proto c ms, [.membersCons none]))) >>= Machine.run n) s =
      Machine.run n (.members env proto c ms, .membersCons none :: k) t := by
  obtain ⟨v, u, made, written⟩ := bind_ok done
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, made, written]
  rfl

private def element? (s : State World.probe) (env : Env) (proto c : Addr) :
    (m : ClassMember) → Option (Element s env proto c m)
  | .field st (.str (.text key)) _ => some ⟨some (st, .str key), s, fun _ _ _ _ _ => rfl⟩
  | .method st (.str (.text key)) f => do
    let ⟨t, put⟩ ← method? s env (if st then c else proto) key "" f fun v =>
      {value := some v, writable := some true, enumerable := some false, configurable := some true}
    return ⟨none, t, fun w d ms k n => installed _ _ (put w d) env proto c ms k n⟩
  | .getter st (.str (.text key)) f => do
    let ⟨t, put⟩ ← method? s env (if st then c else proto) key "get " f fun v =>
      {get := some v, enumerable := some false, configurable := some true}
    return ⟨none, t, fun w d ms k n => installed _ _ (put w d) env proto c ms k n⟩
  | .setter st (.str (.text key)) f => do
    let ⟨t, put⟩ ← method? s env (if st then c else proto) key "set " f fun v =>
      {set := some v, enumerable := some false, configurable := some true}
    return ⟨none, t, fun w d ms k n => installed _ _ (put w d) env proto c ms k n⟩
  | _ => none

private structure Members (s : State World.probe) (env : Env) (proto c : Addr) (ms : List ClassMember) where
  keys : List (Bool × PropertyKey)
  next : State World.probe
  run : ∀ w d k n, Machine.run (n+(4*ms.length+1)) (.members env proto c ms, k) (linkState w d s) =
    Machine.run n (.ret (.keys keys), k) (linkState w d next)

private def members? (s : State World.probe) (env : Env) (proto c : Addr) :
    (ms : List ClassMember) → Option (Members s env proto c ms)
  | [] => some ⟨[], s, fun _ _ _ _ => rfl⟩
  | m :: ms => do
    let head ← element? s env proto c m
    let tail ← members? head.next env proto c ms
    return ⟨head.field.toList ++ tail.keys, tail.next, by
      intro w d k n
      rw [show n+(4*(m :: ms).length+1) = n+1+(4*ms.length+1)+3 by simp; omega,
        head.run, tail.run]
      rfl⟩

private def eval (n : Nat) (env : Env) (e : Expr) : M w Val :=
  Machine.run n (.expr env e, []) >>= Ret.val?

private theorem literal {e : Expr} {v : Val} (lit : e.literalValue? = some v)
    (s : State w) (env : Env) (n : Nat) :
    eval n env e s = if 1 < n then .ok v s else .fuel := by
  unfold eval
  rw [M.bind_apply, (Reads.literal lit).result]
  by_cases h : 1 < n <;> simp only [h, ↓reduceIte] <;> rfl

private theorem statics (own : c.region ≠ 0) (env : Env)
    (xs : List (Option PropertyKey × Expr)) (safe : xs.all (fun p => p.2.literalValue?.isSome) = true)
    (ok : evalStaticInitializers (eval 2 env) c xs s = .ok () t) (w : World) (d : Display) (n : Nat) :
    evalStaticInitializers (eval n env) c xs (linkState w d s) = .ok () (linkState w d t) ∨
    (n < 2 ∧ evalStaticInitializers (eval n env) c xs (linkState w d s) = .fuel) := by
  induction xs generalizing s with
  | nil =>
    cases ok
    exact Or.inl rfl
  | cons p xs ih =>
    obtain ⟨key, e⟩ := p
    simp only [List.all_cons, Bool.and_eq_true, Option.isSome_iff_exists] at safe
    obtain ⟨⟨v, lit⟩, safe⟩ := safe
    simp only [evalStaticInitializers, M.bind_apply, literal lit, show 1 < 2 by decide, ↓reduceIte] at ok ⊢
    by_cases h : 1 < n
    · simp only [h, ↓reduceIte]
      cases key with
      | none => exact ih safe ok
      | some k =>
        simp only at ok ⊢
        cases put : createData c k v s with
        | ok val u =>
          cases val
          rw [put] at ok
          rw [createData_link own put w d]
          exact ih safe ok
        | _ => rw [put] at ok; cases ok
    · exact Or.inr ⟨by omega, by simp only [h, ↓reduceIte]⟩

private theorem finish {self : Bool} {keys : List (Bool × PropertyKey)} {v : Val}
    (own : c.region ≠ 0)
    (safe : (staticInitializers ms keys).all (fun p => p.2.literalValue?.isSome) = true)
    (done : baseClassFinish (eval 2) env name self ctor ms c closed keys s = .ok v t)
    (w : World) (d : Display) (n : Nat) :
    baseClassFinish (eval n) env name self ctor ms c closed keys (linkState w d s) =
      .ok v (linkState w d t) ∨
    (n < 2 ∧ baseClassFinish (eval n) env name self ctor ms c closed keys (linkState w d s) = .fuel) := by
  unfold baseClassFinish at done ⊢
  obtain ⟨_, u, code, done⟩ := bind_ok done
  obtain ⟨_, a, bound, done⟩ := bind_ok done
  obtain ⟨_, b, ok, done⟩ := bind_ok done
  cases done
  have update {f : Obj → Obj} (h : modifyObj c f s = .ok () u) :
      modifyObj c f (linkState w d s) = .ok () (linkState w d u) := by cases h; rfl
  simp only [M.bind_apply, update code, initSelf_from_probe bound w d]
  rcases statics own _ _ safe ok w d n with good | ⟨small, short⟩
  · left; rw [good]; rfl
  · right; exact ⟨small, by rw [short]⟩

private theorem enterClass {inner : Env} {u : State World.probe} {self : Bool}
    (scope : selfScope env self name.spelling s = .ok inner u)
    (made : baseClassStart inner name ctor ms u = .ok (proto, c, closed) t)
    (w : World) (d : Display) (k : List Frame) (n : Nat) :
    Machine.run (n+1) (.expr env (.cls name self ctor ms), k) (linkState w d s) =
      Machine.run n (.members inner proto c ms, .baseClassMembers inner name self ctor ms c closed :: k)
        (linkState w d t) := by
  change ((Next.over k <$> guarded (do
    let e ← selfScope env self name.spelling
    let (p, a, f) ← baseClassStart e name ctor ms
    pure (.members e p a ms, [.baseClassMembers e name self ctor ms a f]))) >>= Machine.run n)
    (linkState w d s) = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, selfScope_from_probe scope w d,
    start made w d]
  rfl

/-- ClassDefinitionEvaluation (#sec-runtime-semantics-classdefinitionevaluation)
for base classes with literal text keys. Instance initializers and method bodies
are deferred; only primitive literals may run as static initializers. -/
def check? (s : State World.probe) : (u : LinkedUnit) → Option (MachineDeclaration.Budget s u)
  | (id, .decl kind x (.cls name self ctor ms), env) => do
    match scope : selfScope env self name.spelling {s with region := id+1} with
    | .ok inner u =>
      match made : baseClassStart inner name ctor ms u with
      | .ok (proto, c, closed) t =>
        let members ← members? t inner proto c ms
        if own : c.region ≠ 0 then
          if safe : (staticInitializers ms members.keys).all (fun p => p.2.literalValue?.isSome) = true then
            match done : baseClassFinish (eval 2) inner name self ctor ms c closed members.keys members.next with
            | .ok v final =>
              MachineDeclaration.budgetWithin? (fun _ => True) s id env kind x (.cls name self ctor ms)
                (4*ms.length+3) v final (by
                  intro w _ d k n
                  rw [show n+(4*ms.length+3) = n+1+(4*ms.length+1)+1 by omega,
                    enterClass scope made w d, members.run]
                  let action : M w Next := do
                    give (.val (← baseClassFinish (eval n) inner name self ctor ms c closed members.keys))
                  change ((Next.over k <$> guarded action) >>= Machine.run n) (linkState w d members.next) =
                    _ ∨ (n < 2 ∧ ((Next.over k <$> guarded action) >>= Machine.run n)
                      (linkState w d members.next) = .fuel)
                  rcases finish own safe done w d n with ok | ⟨small, short⟩
                  · left
                    simp only [action, map_eq_pure_bind, guarded, attempt, M.bind_apply, ok]
                    rfl
                  · right
                    refine ⟨small, ?_⟩
                    simp only [action, map_eq_pure_bind, guarded, attempt, M.bind_apply, short])
            | _ => none
          else none
        else none
      | _ => none
    | _ => none
  | _ => none

end EsmSplit.Approaches.Operations.MachineClass

end
