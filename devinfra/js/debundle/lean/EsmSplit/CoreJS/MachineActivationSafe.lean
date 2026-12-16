module

public import EsmSplit.CoreJS.Machine
public import EsmSplit.CoreJS.ReachFrame

public section

namespace CoreJS.Machine

/-- Only returns and pauses can pass values or saved frames from the
runner to the activation. Other result kinds stop at a machine mismatch. -/
@[expose] def ActivationSafe (A : HeapNode → Prop) : Ret → Prop
  | .flow f => ∀ v, f = .ret v → SafeVal A v
  | .paused v k => SafeVal A v ∧ ∀ node ∈ k.flatMap CoreJS.Frame.nodes, A node
  | _ => True

end CoreJS.Machine

end
