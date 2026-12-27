module

import CoreJS.Modules.ProgramLink
import CoreJS.Runtime.EvalOps

public section

open CoreJS

private def realm : World := { World.probe with errorRealm := some .node }

private def noCall : Call realm := fun _ _ _ => unknown "unexpected call"

private def capture (op : BinOp) (state : State realm) : IO Unit := do
  let failure : M realm Val := applyBinary noCall op (.bigint 42) (.bigint 0)
  let .ok (.error (.obj first)) afterFirst := attempt failure state
    | throw (IO.userError "expected a catchable BigInt zero-divisor error")
  let .ok (.error (.obj second)) afterSecond := attempt failure afterFirst
    | throw (IO.userError "second BigInt zero-divisor error was not catchable")
  let some firstObject := afterSecond.objAt first
    | throw (IO.userError "first BigInt error was not retained")
  let message := firstObject.props.lookup (.str "message")
  let rangePrototype := errorFamilyProto true (some .range)
  let correctPrototype := firstObject.proto == some rangePrototype
  let correctMessage := message == some (.data (.str "Division by zero") true false true)
  unless correctPrototype && correctMessage && first != second do
    throw (IO.userError "BigInt zero-divisor error observation differs from the Node snapshot")
  IO.println s!"RangeError\tDivision by zero\t{correctPrototype}\t{correctMessage}\t{first != second}"

def main : IO Unit := do
  let state : State realm := { initialState realm 1 [] with region := 1 }
  capture .div state
  capture .mod state

end
