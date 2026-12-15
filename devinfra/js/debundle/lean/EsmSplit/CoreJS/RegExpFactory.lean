module

public import EsmSplit.CoreJS.CalleeReadPrefix
public import EsmSplit.CoreJS.EvaluatorFrame
public import EsmSplit.CoreJS.HostPromise
public import EsmSplit.CoreJS.LinkedCells
public import EsmSplit.CoreJS.LinkWorld
public import EsmSplit.CoreJS.OpaqueFrame
public import EsmSplit.CoreJS.ReadyCompletion

public section

namespace CoreJS.RegExpFactory

open LinkedBehavior

variable {w : World}

def body (p : Name) : Expr :=
  .new (.prim (.globalRef "RegExp") []) [.var p]

private def factory (label : DisplayName) (self : Bool) (p : Name) (site : Option (Nat × Nat)) : Func :=
  .mk label .normal self [p] [.ret (body p)] site

private theorem enter (closed : Env) (label : DisplayName) (self : Bool) (p : Name)
    (site : Option (Nat × Nat)) (text : JSString)
    (noArgs : "arguments" ∉ freeStmts [.ret (body p)])
    (noTarget : newTargetName ∉ freeStmts [.ret (body p)]) :
    enterFunction (W := w) (factory label self p site) closed .undef [.str text] =
      (newCell { value := some (.str text), mutable := true } >>= fun c =>
        pure { closed with this := .undef, vars := (p, c) :: closed.vars }) := by
  simp [factory, enterFunction, enterBlock, strictArgumentsBindings, newTargetBindings, noArgs, noTarget,
    parameterBindings, fixedParameterBindings, declare, varNamesOf, Stmt.varNames,
    lexDecls, funDecls, newCells, pure_bind, Func.kind, Func.params, Func.body, FuncKind.isArrow]

theorem body_eval {s : State w} {env : Env} {p : Name} {cell : Addr}
    {text : JSString} {data : RegExpData}
    (read : w.StableRead (.binding "RegExp") (.identity IntrinsicName.regExp))
    (valid : regexpConstructorData [.str text] = .ok data)
    (address : env.vars.lookup p = some cell)
    (value : s.cellAt cell = some ⟨some (.str text), true⟩) (n : Nat) :
    evalExpr (n + 3) env (body p) s =
      (alloc (regexpObject data) >>= fun a => pure (Val.obj a)) s := by
  have arg : readVar env p s = .ok (.str text) s := by
    simp [readVar, address, M.bind_apply, getState, value]; rfl
  change (readObservedRef (.binding "RegExp") >>= fun f =>
    evalArgs (n + 2) env [.var p] >>= constructTarget (n + 2) f f) s = _
  rw [read.readObservedRef_eq_pure (by decide), pure_bind]
  have args : evalArgs (n + 2) env [.var p] s = .ok [.str text] s := by
    simp only [evalArgs, Expr.argument, evalExpr, M.bind_apply, arg, Bool.false_eq_true, ↓reduceIte]
    rfl
  rw [bind_of_ok args]
  change constructRegExp [.str text] s = _
  unfold constructRegExp
  rw [valid]
  rfl

private def allocate (text : JSString) (data : RegExpData) : M w Val := do
  let _ ← newCell { value := some (.str text), mutable := true }
  let a ← alloc (regexpObject data)
  pure (.obj a)

private theorem invoke {s : State w} {a : Addr} {o : Obj} {label : DisplayName}
    {self : Bool} {p : Name} {site : Option (Nat × Nat)} {closed : Env}
    {text : JSString} {data : RegExpData}
    (read : w.StableRead (.binding "RegExp") (.identity IntrinsicName.regExp))
    (valid : regexpConstructorData [.str text] = .ok data)
    (noArgs : "arguments" ∉ freeStmts [.ret (body p)])
    (noTarget : newTargetName ∉ freeStmts [.ret (body p)])
    (obj : s.objAt a = some o) (plain : o.proxy = none)
    (code : o.code = some (.closure (factory label self p site) closed []))
    (sized : Sized s) (n : Nat) :
    callFn (n + 1) (.obj a) .undef [.str text] s =
      if n < 5 then .fuel else allocate text data s := by
  rw [callFn_local obj plain code rfl rfl]
  change (enterFunction (factory label self p site) closed .undef [.str text] >>= fun inner =>
    execStmts n inner [.ret (body p)] >>= Flow.functionResult) s = _
  rw [enter _ _ _ _ _ _ noArgs noTarget]
  obtain ⟨cell, t, made, _⟩ := total_newCell {value := some (.str text), mutable := true} s sized
  simp only [allocate, M.bind_apply, made]
  match n with
  | 0 | 1 | 2 | 3 | 4 => rfl
  | n + 5 =>
    let inner := { closed with this := .undef, vars := (p, cell) :: closed.vars }
    have ev := body_eval (env := inner) (p := p) read valid (by simp [inner]) (newCell_value made) n
    change ((continueBody (.ret <$> evalExpr (n + 3) inner (body p))
      (execStmts (n + 4) inner []) >>= Flow.functionResult) t) = _
    change (((evalExpr (n + 3) inner (body p) >>= fun v => pure (Flow.ret v))
      >>= fun flow => (match flow with | .normal => execStmts (n + 4) inner [] | other => pure other))
      >>= Flow.functionResult) t = _
    simp only [M.bind_apply, ev, ite_eq_right (show ¬ n + 5 < 5 by omega)]
    cases alloc (W := w) (regexpObject data) t <;> rfl

private structure ResolvedCall (ready : State World.probe) (pre : List LinkedUnit)
    (env : Env) (f : Name) (text : JSString) (data : RegExpData) : Prop where
  eval : ∀ (w : World), w.StableRead (.binding "RegExp") (.identity IntrinsicName.regExp) →
    ∀ display n (s : State w) r, runUnits n pre (linkState w display ready) = .ok () s →
    Sized { s with region := r } → ∀ fuel,
    evalExpr fuel env (.call (.var f) [.str text]) { s with region := r } =
      if fuel < 7 then .fuel else allocate text data { s with region := r }

private def checkCall (ready : State World.probe) (pre : List LinkedUnit)
    (env : Env) (f : Name) (text : JSString) (data : RegExpData)
    (valid : regexpConstructorData [.str text] = .ok data) :
    Option (PLift (ResolvedCall ready pre env f text data)) := do
  match linked : env.vars.lookup f with
  | some src =>
    match binding : ready.cellAt src with
    | some ⟨some (.obj fn), mutability⟩ =>
      if safe : pre.all (CalleeReadPrefix.checkUnit src fn) then
        match found : ready.objAt fn with
        | some o =>
          match plain : o.proxy, code : o.code with
          | none, some (.closure (.mk label .normal self [p] [.ret
              (.new (.prim (.globalRef "RegExp") []) [.var x])] site) closed []) =>
            if ok : x = p ∧ "arguments" ∉ freeStmts [.ret (body p)] ∧
                newTargetName ∉ freeStmts [.ret (body p)] then
              return ⟨by
                obtain ⟨rfl, noArgs, noTarget⟩ := ok
                constructor
                intro w read display n s r run sized fuel
                obtain ⟨cell, obj⟩ := CalleeReadPrefix.preserves safe run
                let active := { s with region := r }
                have readFn : readVar env f active = .ok (.obj fn) active := by
                  have atCell : active.cellAt src = some ⟨some (.obj fn), mutability⟩ := cell.trans binding
                  simp [readVar, linked, M.bind_apply, getState, atCell]; rfl
                match fuel with
                | 0 | 1 => rfl
                | 2 =>
                  dsimp only [active] at readFn
                  simp only [evalExpr, directExprCall, M.bind_apply, readFn]
                  rfl
                | k + 3 =>
                  change (readVar env f >>= fun fn =>
                    callFn (k + 2) fn .undef [.str text]) active = _
                  rw [bind_of_ok readFn]
                  have called := invoke (s := active) read valid noArgs noTarget
                    (obj.trans found) plain code sized (k + 1)
                  rw [called]
                  split <;> split <;> first | rfl | omega⟩
            else none
          | _, _ => none
        | none => none
      else none
    | _ => none
  | none => none

private def store (env : Env) (x : Name) (text : JSString) (data : RegExpData) : M w Flow := do
  let v ← allocate text data
  writeVar env x v
  pure .normal

private def readyVar (ready : State World.probe) (id : Nat) (env : Env) (x : Name) : Prop :=
  id + 1 < ready.heap.size ∧ id + 1 < ready.cells.size ∧
    ∃ a, env.vars.lookup x = some a ∧ a.region = id + 1 ∧ Writable ready a

private def checkVar (ready : State World.probe) (id : Nat) (env : Env) (x : Name) :
    Option (PLift (readyVar ready id env x)) := do
  match link : env.vars.lookup x with
  | none => none
  | some a =>
    if h : id + 1 < ready.heap.size ∧ id + 1 < ready.cells.size ∧
        a.region = id + 1 ∧ writableAt ready a = true then
      return ⟨⟨h.1, h.2.1, a, link, h.2.2.1, writable_of_writableAt h.2.2.2⟩⟩
    else none

private theorem readyVar.after {ready : State World.probe} {pre : List LinkedUnit}
    {id n : Nat} {env : Env} {x : Name} {s : State w} {d : Display}
    (ok : readyVar ready id env x)
    (run : runUnits n pre (linkState w d ready) = .ok () s) :
    Sized { s with region := id + 1 } ∧ DeclReady env .var x { s with region := id + 1 } := by
  obtain ⟨heap, cells, a, link, _, writable⟩ := ok
  obtain ⟨hh, hc⟩ := runUnits_preservesRegionCounts run
  exact ⟨⟨by change (s.heap[id + 1]?).isSome; simp [hh, heap, linkState],
    by change (s.cells[id + 1]?).isSome; simp [hc, cells, linkState], Nat.succ_ne_zero _⟩,
    a, link, fun _ => show Writable s a from runUnits_preservesWritable run writable⟩

private theorem resolvedStep {ready : State World.probe} {pre : List LinkedUnit}
    {id : Nat} {env : Env} {x f : Name} {text : JSString} {data : RegExpData}
    (ok : readyVar ready id env x) (resolved : ResolvedCall ready pre env f text data)
    (read : w.StableRead (.binding "RegExp") (.identity IntrinsicName.regExp))
    {d : Display} {n : Nat} {s : State w} (run : runUnits n pre (linkState w d ready) = .ok () s) :
    runUnit n env id (.decl .var x (.call (.var f) [.str text])) s =
      if n < 8 then .fuel else CoreJS.inRegion id (store env x text data) s := by
  obtain ⟨hs, _⟩ := ok.after run
  cases n with
  | zero => rfl
  | succ n =>
    have applyCall := resolved.eval w read d _ s _ run hs n
    by_cases low : n < 7
    · have short : n + 1 < 8 := by omega
      simp only [runUnit, CoreJS.inRegion, execStmt, M.bind_apply, modifyState, applyCall, low, short, ite_true]
    · have enough : ¬ n + 1 < 8 := by omega
      simp only [runUnit, CoreJS.inRegion, execStmt, M.bind_apply, modifyState, applyCall,
        ite_eq_right low, ite_eq_right enough, store]

private theorem store_done {ready : State World.probe} {pre : List LinkedUnit}
    {id : Nat} {env : Env} {x : Name} (text : JSString) (data : RegExpData)
    (ok : readyVar ready id env x) {d : Display} {n : Nat} {s : State w}
    (run : runUnits n pre (linkState w d ready) = .ok () s) :
    ∃ t, CoreJS.inRegion id (store env x text data) s = .ok .normal t := by
  obtain ⟨hs, a, link, writable⟩ := ok.after run
  obtain ⟨old, value⟩ := writable rfl
  obtain ⟨_, t, cell, sized, _⟩ := total_newCell {value := some (.str text), mutable := true} _ hs
  obtain ⟨addr, u, obj, sizedU, _⟩ := total_alloc (regexpObject data) t sized
  have keep := (newCell_ok cell).2.trans (alloc_ok obj).2
  obtain ⟨v, write, _⟩ := writeVar_ok (.obj addr) link ⟨old, keep.cells _ _ value⟩ sizedU
  refine ⟨_, inRegion_of (u := v) ?_⟩
  have allocated : allocate text data { s with region := id + 1 } = .ok (.obj addr) u := by
    simp only [allocate, M.bind_apply, cell, obj]
    rfl
  unfold store
  rw [bind_of_ok allocated, bind_of_ok write]
  rfl

private theorem marker_done {ready : State World.probe} {pre : List LinkedUnit}
    {id : Nat} {env : Env} {x : Name} (data : RegExpData)
    (ok : readyVar ready id env x) {d : Display} {n : Nat} {s : State w}
    (run : runUnits (n + 2) pre (linkState w d ready) = .ok () s) :
    ∃ f t, runUnit (n + 2) env id (.decl .var x (.regexp data)) s = .ok f t := by
  obtain ⟨sized, own⟩ := ok.after run
  obtain ⟨f, t, done, _⟩ := decl_completes (e := .regexp data) rfl rfl (n := n + 2)
    (by change 1 + 1 ≤ n + 2; omega) env _ sized (by simp [Initialized, Expr.readsNow])
    (by simp [Keyed, Expr.keyReads]) own
  exact ⟨f, _, runUnit_of done⟩

private theorem swap {ready : State World.probe} {pre : List LinkedUnit}
    {i j : Nat} {env other : Env} {x y f : Name} {text : JSString} {data marker : RegExpData}
    (different : i ≠ j) (first : readyVar ready i env x) (second : readyVar ready j other y)
    (before : ResolvedCall ready pre env f text data)
    (after : ResolvedCall ready (pre ++ [(j, .decl .var y (.regexp marker), other)]) env f text data)
    (read : w.StableRead (.binding "RegExp") (.identity IntrinsicName.regExp)) (d : Display) (n : Nat) :
    let a : LinkedUnit := (i, .decl .var x (.call (.var f) [.str text]), env)
    let b : LinkedUnit := (j, .decl .var y (.regexp marker), other)
    runUnits n (pre ++ [a,b]) (linkState w d ready) =
      runUnits n (pre ++ [b,a]) (linkState w d ready) := by
  intro a b
  simp only [runUnits_append, M.bind_apply]
  cases run : runUnits n pre (linkState w d ready) with
  | throw | unknown | fuel | violated => rfl
  | ok _ s =>
    change runUnits n [a,b] s = runUnits n [b,a] s
    match n with
    | 0 | 1 => rfl
    | n + 2 =>
      obtain ⟨g, t, stepB⟩ := marker_done marker second run
      have step : unitStep (n + 2) b s = .ok g t := stepB
      have tail : runUnits (n + 2) (pre ++ [b]) (linkState w d ready) = .ok () t := by
        simp only [runUnits_append, M.bind_apply, run, runUnits_cons_apply, step]
        rfl
      have left := resolvedStep first before read run
      have right := resolvedStep first after read tail
      have left' : unitStep (n + 2) a s =
          (if n + 2 < 8 then .fuel else CoreJS.inRegion i (store env x text data) s) := left
      have right' : unitStep (n + 2) a t =
          (if n + 2 < 8 then .fuel else CoreJS.inRegion i (store env x text data) t) := right
      rw [runUnits_cons_apply _ a [b], runUnits_cons_apply _ b [a], step, left']
      simp only [runUnits_cons_apply, right']
      by_cases low : n + 2 < 8
      · simp only [low, ite_true]
      simp only [ite_eq_right low]
      obtain ⟨u, done⟩ := store_done text data first tail
      have localA : Local (i + 1) (fun _ => False) (store (w := w) env x text data) := by
        obtain ⟨_, _, src, link, region, _⟩ := first
        exact ((local_newCell _).bind' fun _ => (local_alloc _).bind' fun _ => local_pure _).bind'
          fun v => (local_writeVar (fun _ h => (congrArg Addr.region (Option.some.inj (h.symm.trans link))).trans region) v).bind'
            fun _ => local_pure _
      have localB : Local (j + 1) (fun _ => False)
          (execStmt (W := w) (n + 2) other (.decl .var y (.regexp marker))) := by
        obtain ⟨_, _, src, link, region, _⟩ := second
        exact decl_local rfl _ _ _ _ (by simp [Within, Expr.readsNow])
          (fun _ h => (congrArg Addr.region (Option.some.inj (h.symm.trans link))).trans region)
      obtain ⟨mid, firstStep, secondStep⟩ := local_inRegion_commute different.symm localB localA
        nofun nofun s t u _ _ stepB done
      have finalStep : unitStep (n + 2) b mid = .ok g u := secondStep
      simp only [firstStep, done, finalStep]

/-- Check the actual linked factory and its prefix in both orders. Only a
direct global constructor with one modeled primitive string is eligible. -/
def check? (ps : List HostPromise) (ready : State World.probe) (pre : List LinkedUnit) :
    (a b : LinkedUnit) → Option (PLift (∀ w, HostPromise.Worlds ps w → ∀ d n,
      runUnits n (pre ++ [a,b]) (linkState w d ready) =
        runUnits n (pre ++ [b,a]) (linkState w d ready)))
  | (i, .decl .var x (.call (.var f) [.str text]), env), (j, .decl .var y (.regexp marker), other) => do
    if different : i ≠ j then
      let ⟨first⟩ ← checkVar ready i env x
      let ⟨second⟩ ← checkVar ready j other y
      match valid : regexpConstructorData [.str text] with
      | .error _ => none
      | .ok data =>
        let ⟨before⟩ ← checkCall ready pre env f text data valid
        let ⟨after⟩ ← checkCall ready (pre ++ [(j, .decl .var y (.regexp marker), other)]) env f text data valid
        ps.attach.findSome? fun
          | ⟨.observations _ obs, mem⟩ => do
            let ⟨read⟩ ← HostPromise.readEvidence obs (.binding "RegExp") (.identity IntrinsicName.regExp)
            return ⟨fun w hw => swap different first second before after (read w (hw _ mem))⟩
          | _ => none
    else none
  | _, _ => none

end CoreJS.RegExpFactory

end
