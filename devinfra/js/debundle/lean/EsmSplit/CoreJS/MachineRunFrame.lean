module

public import EsmSplit.CoreJS.MachineResumeFrame

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop} {A : HeapNode → Prop}

/-- A nested run can deliver arguments, references or values as well as
a completed or suspended function body. Keep their edges until consumed. -/
@[expose] def Ret.Safe (A : HeapNode → Prop) : Ret → Prop
  | .val v => SafeVal A v
  | .vals vs => ∀ v ∈ vs, SafeVal A v
  | .ref location => ∀ node ∈ location.nodes, A node
  | .unit | .keys _ => True
  | result => ActivationSafe A result

@[expose] def Control.Safe (A : HeapNode → Prop) : Control → Prop
  | .expr env _ | .args env _ | .target env _ | .stmt env _ | .stmts env _
  | .loop env .. => Env.Safe A env
  | .props env a _ | .fields env a _ => Env.Safe A env ∧ A (.obj a)
  | .members env proto ctor _ => Env.Safe A env ∧ A (.obj proto) ∧ A (.obj ctor)
  | .chain env _ v receiver _ => Env.Safe A env ∧ SafeVal A v ∧ SafeVal A receiver
  | .bind env _ _ v | .bindProps env _ _ v | .forOfTurn env _ _ _ v => Env.Safe A env ∧ SafeVal A v
  | .bindElems env _ _ cursor _ | .bindRest env _ cursor _ =>
    Env.Safe A env ∧ ∀ c ∈ cursor, c.Safe A
  | .forOfNext env _ _ _ cursor => Env.Safe A env ∧ cursor.Safe A
  | .ret result => result.Safe A
  | .raise reason => SafeVal A reason

abbrev Config.Safe (A : HeapNode → Prop) (c : Config) :=
  c.1.Safe A ∧ ∀ node ∈ c.2.flatMap CoreJS.Frame.nodes, A node

/-- [Await](https://tc39.es/ecma262/#sec-await) retains the rest of the
stack. The statement form reads a binding, which can throw before the
pause; its target also retains the lexical environment. -/
theorem stop_reachFrame (away : Away r R A) (errors : NativeErrorsFramed W G r R [] A)
    {c : Config} (safe : Config.Safe A c) {action : M W Ret} (hit : c.stop? = some action) :
    ReachFrame G r R [] A (Ret.Safe A) action := by
  obtain ⟨hc, hk⟩ := safe
  unfold Config.stop? at hit
  split at hit
  · rename_i finished h
    unfold Config.finished? at h
    split at h <;> cases h <;> cases hit
    · exact reachFrame_pure r R [] A _ hc
    · exact ReachFrame.of_frames (frames_throwVal r R _) fun _ hs _ => ⟨hc, hs⟩
  · split at hit
    · rename_i read k h
      unfold Config.pause? at h
      split at h <;> cases h <;> cases hit
      · exact reachFrame_pure r R [] A _ ⟨hc _ (by simp), hk⟩
      · rw [map_eq_pure_bind]
        apply (reachFrame_readVar away errors _ _ hc).bind
        intro v hv
        apply reachFrame_pure
        refine ⟨hv, ?_⟩
        cases ‹AwaitTarget› <;> simp only [List.flatMap_append, List.flatMap_cons, List.flatMap_nil,
          CoreJS.Frame.nodes, Ref.nodes, List.append_nil, List.nil_append, List.mem_append]
        · exact hk
        all_goals exact fun node mem => mem.elim (hc node) (hk node)
    · contradiction

/-- Like the extent induction, each step can use nested expressions
as well as Call, Construct and host conversations at the previous fuel. -/
abbrev RunFrame (W : World) (G : Nat → Prop) (r : Nat) (R : Addr → Prop)
    (A : HeapNode → Prop) (n : Nat) :=
  ∀ c, Config.Safe A c → ReachFrame G r R [] A (Ret.Safe A) (run n c : M W Ret)

abbrev AdvanceFrame (W : World) (G : Nat → Prop) (r : Nat) (R : Addr → Prop) (A : HeapNode → Prop) :=
  ∀ n, InvocationFrames W G r R A n → RunFrame W G r R A n →
    ∀ c, Config.Safe A c → c.stop? = (none : Option (M W Ret)) →
      ReachFrame G r R [] A (Config.Safe A) (step (hooks W n) c)

theorem run_reachFrame (away : Away r R A) (errors : NativeErrorsFramed W G r R [] A)
    (advance : AdvanceFrame W G r R A) (n : Nat)
    (prev : ∀ k, k < n → InvocationFrames W G r R A k) : RunFrame W G r R A n := by
  induction n with
  | zero =>
    exact fun _ _ => ReachFrame.of_frames (frames_outOfFuel r R) fun _ _ _ => trivial
  | succ n ih =>
    have lower := ih (fun k hk => prev k (by omega))
    intro c safe
    rw [run]
    split
    · exact stop_reachFrame away errors safe (by assumption)
    · exact (advance n (prev n (by omega)) lower c safe (by assumption)).bind lower

/-- Forget only a successful result's extra information. In particular,
the thrown value remains safe when the caller catches it. -/
private theorem project {m : M W Ret} {P : Ret → Prop}
    (h : ReachFrame G r R [] A (Ret.Safe A) m) (weaken : ∀ v, Ret.Safe A v → P v) :
    ReachFrame G r R [] A P m := by
  refine ⟨h.replace, h.preserves, ?_⟩
  intro s access runs
  have kept := h.accessible s access runs
  cases result : m s <;> rw [result] at kept
  case ok v _ => exact ⟨weaken v kept.1, kept.2⟩
  all_goals exact kept

variable {n : Nat}

theorem RunFrame.activation (h : RunFrame W G r R A n) : ActivationRuns W G r R A n := by
  intro c k entry hk
  apply project (h (c, k) ⟨by cases entry <;> assumption, hk⟩)
  intro result safe
  cases result <;> first | exact safe | trivial

theorem RunFrame.arguments (h : RunFrame W G r R A n) (env : Env) (es : List Expr)
    (safe : Env.Safe A env) :
    ReachFrame G r R [] A (fun res => ∀ vs, res = .vals vs → ∀ v ∈ vs, SafeVal A v)
      (run n (.args env es, []) : M W Ret) := by
  apply project (h (.args env es, []) ⟨safe, by simp⟩)
  intro result kept vs eq
  subst result
  exact kept

theorem RunFrame.fields (h : RunFrame W G r R A n) (env : Env) (a : Addr)
    (fs : List (PropertyKey × Expr)) (safe : Env.Safe A env) (ha : A (.obj a)) :
    ReachFrame G r R [] A (fun _ => True) (run n (.fields env a fs, []) : M W Ret) :=
  project (h (.fields env a fs, []) ⟨⟨safe, ha⟩, by simp⟩) (fun _ _ => trivial)

/-- Close the mutual induction on the actual machine. Nested calls,
constructor bodies and saved continuations all use the same runner.
The only step premise left is preservation on a nonterminal transition. -/
theorem executionFrames (away : Away r R A)
    (objects : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (bindings : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) (advance : AdvanceFrame W G r R A)
    (fuel : Nat) : InvocationFrames W G r R A fuel ∧ RunFrame W G r R A fuel := by
  have runner (n : Nat) (lower : InvocationsThrough W G r R A n) : RunFrame W G r R A n :=
    run_reachFrame away (nativeErrorsFramed objects intrinsic) advance n
      (fun k hk => lower k (Nat.le_of_lt hk))
  have invoke : ∀ n, InvocationFrames W G r R A n :=
    invocationFrames away objects intrinsic bindings
      (fun n lower env ss safe => (runner n lower).activation _ [] (.body safe) (by simp))
      (fun n lower => activation_reachFrame away objects intrinsic n (lower n (Nat.le_refl n)))
      (resume_reachFrame away objects intrinsic (fun n lower => (runner n lower).activation))
      (fun n lower => (runner n lower).fields)
      (fun n lower => (runner n lower).arguments)
  exact ⟨invoke fuel, runner fuel (fun k _ => invoke k)⟩

end CoreJS.Machine

end
