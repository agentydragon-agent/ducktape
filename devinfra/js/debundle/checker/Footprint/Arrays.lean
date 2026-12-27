module

public import Checker.Footprint.Run
import CoreJS.Runtime.OwnDataRead

public section

/-! Array binding and spread use the live native iterator. Its method,
cached next and early return all depend on mutable objects in the realm. -/

namespace Debundle.Checker.Footprint

open CoreJS CoreJS.Machine HostFree

variable {s : Probe}

/-- The three walks underlying [[Get]] agree on this ordinary path.
The evaluator bounds them by the size of the *whole* heap. We need not
read that size: a hit at depth d on an object with index ≥ d implies
enough fuel in every agreeing heap. A miss is a miss even with less fuel. -/
private structure Path (s : Probe) (a : Addr) (key : PropertyKey) (depth : Nat) where
  reads : List Point
  result : Option Property
  enough : ∀ {w} (t : State w), Alike reads s.state t → result.isSome → depth < t.objectCount
  walk : ∀ {w} (t : State w), Alike reads s.state t → ∀ steps, depth + steps = t.objectCount →
    (findOnPrototype t (proxyLookupStep t key) steps a).join = none ∧
    (findOnPrototype t (hostConstructorLookupStep t key) steps a).getD false = false ∧
    findProp t steps a key = .known result

private def path? (s : Probe) (key : PropertyKey) : Nat → (depth : Nat) → (a : Addr) → Search (Path s a key depth)
  | 0, _, _ => failure
  | fuel+1, depth, a => do
    match found : s.objAt a with
    | none => failure
    | some o =>
      if plain : o.proxy = none ∧ o.integerView = none ∧ (o.proto == some functionProto) = false then
        match own : o.props.lookup key with
        | some (.data v b e c) =>
          if large : depth ≤ a.index then
            return ⟨[.object a], some (.data v b e c), fun t agree _ => by
              have here := agree.object (a := a) (by simp)
              rw [s.state_objAt, found] at here
              exact Nat.lt_of_le_of_lt large (index_lt_objectCount here), by
                intro w t agree steps count
                have here := agree.object (a := a) (by simp)
                rw [s.state_objAt, found] at here
                have := index_lt_objectCount here
                cases steps with
                | zero => omega
                | succ n =>
                  simp [findProp, findOnPrototype, here, proxyLookupStep, hostConstructorLookupStep, propertyAt,
                    plain.1, own]⟩
          else failure
        | none =>
          match parent : o.proto with
          | none =>
            return ⟨[.object a], none, (fun _ _ h => by cases h), by
                intro w t agree steps _
                have here := agree.object (a := a) (by simp)
                rw [s.state_objAt, found] at here
                cases steps <;> simp [findProp, findOnPrototype, here, proxyLookupStep, hostConstructorLookupStep,
                  propertyAt, plain.1, plain.2.1, own, parent]⟩
          | some p => do
            let tail ← path? s key fuel (depth+1) p
            return ⟨.object a :: tail.reads, tail.result, fun t agree hit =>
              Nat.lt_trans (Nat.lt_succ_self _) (tail.enough t (agree.mono fun _ h => List.mem_cons_of_mem _ h) hit), by
                intro w t agree steps count
                have here := agree.object (a := a) (by simp)
                rw [s.state_objAt, found] at here
                have rest : Alike tail.reads s.state t := agree.mono fun _ h => List.mem_cons_of_mem _ h
                cases steps with
                | zero =>
                  have miss : tail.result = none := by
                    cases h : tail.result with
                    | none => rfl
                    | some v =>
                      have := tail.enough t rest (by simp [h])
                      omega
                  simp [findProp, findOnPrototype, miss]
                | succ n =>
                  have noHost := plain.2.2
                  rw [parent] at noHost
                  simpa [findProp, findOnPrototype, here, proxyLookupStep, hostConstructorLookupStep, propertyAt,
                    plain.1, plain.2.1, own, parent, noHost] using tail.walk t rest n (by omega)⟩
        | _ => failure
      else failure

private theorem Path.lookup {a key} (path : Path s a key 0) {w} {t : State w}
    (agree : Alike path.reads s.state t) :
    proxyLookup t a key = none ∧ lookupProp a key t = .ok path.result t := by
  obtain ⟨proxy, host, prop⟩ := path.walk t agree t.objectCount (Nat.zero_add _)
  change proxyLookup t a key = none at proxy
  change hostConstructorLookup t a key = false at host
  exact ⟨proxy, by simp [lookupProp, proxy, host, prop]⟩

private def readData? (n : Nat) (a : Addr) (key : String) :
    Search (Run s (fun w => (getProp (Machine.call n) (.obj a) (.str key) : M w Val))) := do
  let path ← path? s (.str key) n 0 a
  match found : path.result with
  | some (.data v ..) =>
    return ⟨path.reads, [], .ok v, fun w t _ agree => ⟨trivial, fun _ => by
      obtain ⟨proxy, prop⟩ := path.lookup agree
      change getFrom (Machine.call n) a (.obj a) (.str key) t = _
      rw [getFrom_of_noProxy _ _ proxy]
      simp only [getOrdinaryFromWith, M.bind_apply, prop, found]
      rfl⟩⟩
  | none =>
    return ⟨path.reads, [], .ok .undef, fun w t _ agree => ⟨trivial, fun _ => by
      obtain ⟨proxy, prop⟩ := path.lookup agree
      change getFrom (Machine.call n) a (.obj a) (.str key) t = _
      rw [getFrom_of_noProxy _ _ proxy]
      simp only [getOrdinaryFromWith, M.bind_apply, prop, found]
      rfl⟩⟩
  | _ => failure

private def acquire? (n : Nat) (source : Val) :
    Search (Run s (fun w => (getIterator (Machine.call n) source : M w IteratorCursor))) := do
  match src : source with
  | .obj a =>
    let path ← path? s (.symbol (.wellKnown .iterator)) n 0 a
    match method : path.result, next : s.objAt arrayIteratorProto with
    | some (.data (.host "%Array.prototype.values%") ..), some o =>
      match own : o.props.lookup (.str "next") with
      | some (.data (.obj addr) ..) =>
        if ok : o.proxy = none ∧ (addr == arrayIteratorNextAddr) = true then
          return ⟨.object arrayIteratorProto :: path.reads, [], .ok (.array a 0), fun w t _ agree =>
            ⟨trivial, fun _ => by
              have here := agree.object (a := arrayIteratorProto) (by simp)
              rw [s.state_objAt, next] at here
              obtain ⟨proxy, prop⟩ := path.lookup (t := t) (agree.mono fun _ h => List.mem_cons_of_mem _ h)
              have get : getProp (Machine.call n) (.obj a) (.symbol (.wellKnown .iterator)) t =
                  .ok (.host "%Array.prototype.values%") t := by
                change getFrom _ a _ (.symbol (.wellKnown .iterator)) t = _
                rw [getFrom_of_noProxy _ _ proxy]
                simp only [getOrdinaryFromWith, M.bind_apply, prop, method]
                rfl
              have check : (checkArrayIteratorNext : M w Unit) t = .ok () t := by
                simp only [checkArrayIteratorNext, checkOwnDataMethod, M.bind_apply, getNonProxyObj, here,
                  ok.1, own, ok.2, Option.isSome_none, Bool.false_eq_true, ↓reduceIte]
                rfl
              simp only [src, getIterator, M.bind_apply, get, arrayValuesSource, pure_bind, check]
              rfl⟩⟩
        else failure
      | _ => failure
    | _, _ => failure
  | _ => failure

private def advance? (n : Nat) (cursor : IteratorCursor) (readValue : Bool) :
    Search (Run s (fun w => (iteratorStep (Machine.call n) cursor readValue :
      M w (Option (Val × IteratorCursor))))) :=
  match cursor with
  | .object .. => failure
  | .array a index => do
    tick
    (← readData? n a "length").bind fun
      | .num _ => do
        Run.branch (fun _ => return .ret none) fun _ => do
          (← readData? n a (toString index)).then_ fun _ _ => blind_pure _
      | _ => failure

private def collect? (n : Nat) : (fuel : Nat) → (cursor : IteratorCursor) → (s : Probe) →
    Search (Run s (fun w => (collectIterator (Machine.call n) fuel cursor : M w (List Val))))
  | 0, _, _ => failure
  | fuel+1, cursor, _ => do
    (← advance? n cursor true).bind fun
      | none => return .ret []
      | some (v, next) => do
        return (← (← collect? n fuel next _).then_
          (g := fun w vs => (pure (v :: vs) : M w (List Val))) fun _ _ => blind_pure _).cast
            fun _ _ _ _ => by simp only [map_eq_pure_bind]

def spread? (n : Nat) (env : Env) (es : List Expr) (v : Val) :
    Search (Run s (fun w => resume (Machine.hooks w n) (.val v) (.argHead env true es))) := do
  let values ← (← acquire? (s := s) n v).bind
    (g := fun w cursor => (collectIterator (Machine.call n) n cursor : M w (List Val))) fun cursor =>
      collect? n n cursor _
  return (← values.then_ (g := fun w vs => (pure (.args env es, [.argTail vs]) : M w Next))
    fun _ _ => blind_pure _).cast fun _ _ _ _ => rfl

/-- Both a short pattern and an abrupt binding must close the iterator.
A modified return method is outside the native fast path, even on a throw. -/
private def close? {α : Type} (n : Nat) (cursor : IteratorCursor) (completion : Except Val α) :
    Search (Run s (fun w => (iteratorClose (Machine.call n) cursor completion : M w α))) :=
  match cursor with
  | .object .. => failure
  | .array a i => do
    let path ← path? s (.str "return") n 0 arrayIteratorProto
    if absent : (path.result matches none | some (.data .undef ..) | some (.data .null ..)) then
      return ⟨path.reads, [], (match completion with | .ok v => .ok v | .error v => .throw v),
        fun w t _ agree => ⟨trivial, fun _ => by
          have ret : callIteratorReturn (Machine.call n) (.array a i) t = .ok none t := by
            simp only [callIteratorReturn, M.bind_apply, (path.lookup agree).2]
            generalize path.result = result at absent ⊢
            cases result with
            | none => rfl
            | some desc =>
              cases desc with
              | data v _ _ _ => cases v <;> first | rfl | cases absent
              | _ => cases absent
          simp only [iteratorClose, M.bind_apply, CoreJS.attempt, ret]
          cases completion <;> rfl⟩⟩
    else failure

def arrayBind? (n : Nat) (env : Env) (kind : DeclKind) (elems : List (Option BindingPattern))
    (rest : Option BindingPattern) (v : Val) :
    Search (Run s (fun w => enter (Machine.hooks w n) (.bind env kind (.array elems rest) v))) := do
  return (← (← acquire? n v).then_
    (g := fun w cursor => (pure (.bindElems env kind elems (some cursor) rest, []) : M w Next))
    fun _ _ => blind_pure _).cast fun _ _ _ _ => rfl

private def onCursor? {α : Type} (cursor : Option IteratorCursor) (done : α)
    {f : ∀ w, IteratorCursor → M w α} (active : ∀ c, Search (Run s (fun w => f w c))) :
    Search (Run s (fun w => cursor.elim (pure done) (f w))) :=
  match cursor with
  | none => return .ret done
  | some c => active c

def bindElems? (n : Nat) (env : Env) (kind : DeclKind) (elems : List (Option BindingPattern))
    (cursor : Option IteratorCursor) (rest : Option BindingPattern) :
    Search (Run s (fun w => enter (Machine.hooks w n) (.bindElems env kind elems cursor rest))) :=
  match elems with
  | [] => return .ret ((.bindRest env kind cursor rest, []) : Next)
  | pattern :: tail => do
    let step ← onCursor? (s := s) cursor none
      (f := fun w c => (iteratorStep (Machine.call n) c pattern.isSome : M w (Option (Val × IteratorCursor))))
      fun c => advance? n c pattern.isSome
    step.then_ fun _ _ => by cases pattern <;> exact blind_pure _

def bindRest? (n : Nat) (env : Env) (kind : DeclKind)
    (cursor : Option IteratorCursor) (rest : Option BindingPattern) :
    Search (Run s (fun w => enter (Machine.hooks w n) (.bindRest env kind cursor rest))) :=
  match cursor, rest with
  | none, none => return .ret ((.ret .unit, []) : Next)
  | some c, none => do (← close? n c (.ok ())).then_ fun _ _ => blind_pure _
  | next, some p => do
    let values ← onCursor? (s := s) next []
      (f := fun w => (collectIterator (Machine.call n) n : IteratorCursor → M w (List Val)))
      fun c => collect? n n c _
    return (← values.bind (g := fun w vs => (do
      pure (.bind env kind p (.obj (← alloc (arrayObject vs))), []) : M w Next)) fun vs => do
      (← alloc? (arrayObject vs)).then_ fun _ _ => blind_pure _).cast fun _ _ _ _ => by cases next <;> rfl

def unwindElem? (n : Nat) (env : Env) (kind : DeclKind) (elems : List (Option BindingPattern))
    (cursor : IteratorCursor) (rest : Option BindingPattern) (v : Val) :
    Search (Run s (fun w => unwind (Machine.hooks w n) v (.bindElemGuard env kind elems (some cursor) rest))) := do
  (← close? (α := Option IteratorCursor) n cursor (.error v)).then_ fun _ _ => blind_pure _

end Debundle.Checker.Footprint
end
