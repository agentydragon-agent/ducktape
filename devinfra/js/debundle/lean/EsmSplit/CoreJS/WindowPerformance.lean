module

public import EsmSplit.CoreJS.Value
public import Lean.Data.Json.FromToJson

@[expose] public section

namespace CoreJS.WindowPerformance

/-- Observations of one Window's monotonic clock and origin. The caller supplies
the samples and records how many were consumed by the replay. -/
structure Samples where
  now : Array Float
  timeOrigin : Float
  navigationStart : Float
  deriving Lean.FromJson

def ref (samples : Option Samples) (owner key : String) : Option HostValue := do
  guard (samples.isSome && owner == "performance" && key == "timing")
  return .identity "performance.timing"

def read (samples : Option Samples) (owner key : String) : Option WVal := do
  let data ← samples
  match owner, key with
  | "performance", "timeOrigin" => return .prim (.num data.timeOrigin)
  | "performance.timing", "navigationStart" => return .prim (.num data.navigationStart)
  | _, _ => none

def now (samples : Option Samples) (consumed : Nat) : Option Float :=
  samples.bind fun data => data.now[consumed]?

end CoreJS.WindowPerformance

end
