module

public import EsmSplit.CoreJS.Eval
public import EsmSplit.CoreJS.NativeRecord

public section

namespace CoreJS.NativeRecord

set_option maxHeartbeats 1000000 in
/-- Evaluate the actual initializer in a fresh object region. The surrounding
realm and cells, output, and the arbitrary world's entire state survive. The
result has exactly two own data properties; its resolver captures no cells. -/
theorem initial_heap (url : String) (id : Nat) (vars : List (Name × Addr)) (realm : Array Obj)
    (cells : Array (Array Binding)) (out : Array String) (jobs : Array Job) (host : Host W) (display : Display)
    (errors : Array Val := #[]) :
    let s : State W := ⟨#[realm, #[]], cells, 1, out, jobs, errors, host, display⟩
    let a : Addr := ⟨1, 0⟩
    let f : Addr := ⟨1, 1⟩
    let record : Obj :=
      { proto := none,
        props :=
          [("url", .data (.str url) true true true), ("resolve", .data (.obj f) true true true)] }
    let fn : Obj :=
      { proto := some functionProto
        code := some (.closure (resolver id) ⟨[], .undef, none⟩ [])
        props :=
          [("length", .data (.num (Float.ofNat 1)) false false true),
            ("name", .data (.str "resolve") false false true)] }
    evalExpr 10 ⟨vars, .undef, none⟩ (initial url id) s =
      .ok (.obj a) { s with heap := #[realm, #[record, fn]] } := by
  rfl

end CoreJS.NativeRecord

end
