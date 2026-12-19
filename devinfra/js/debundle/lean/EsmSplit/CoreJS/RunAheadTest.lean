module

import EsmSplit.CoreJS.RunAhead

open CoreJS CoreJS.LinkedBehavior

private def row (rhs : Expr) (region := 1) : LinkedUnit :=
  (0, .decl .var "saved" rhs, { vars := [("saved", ⟨region, 0⟩)], this := .undef })

private def require (ok : Bool) (why : String) : IO Unit :=
  unless ok do throw (IO.userError why)

public def main : IO Unit := do
  let math := StableIntrinsic.standardMathPI
  let half := row (.binary .div math.readExpr (.num 2))
  let ps := [HostPromise.intrinsic math]
  require (runsAhead ps half) "missing admitted Math.PI division"
  require (!(runsAhead (HostPromise.withoutReads [.binding "Math"] ps).1 half)) "accepted a written binding"
  require (!(runsAhead ps (row math.readExpr 2))) "accepted a write into another region"
  let symbol := row (StableIntrinsic.unreplacedSymbol.registryExpr "brand")
  require (runsAhead [.ecmascript] symbol && !runsAhead [] symbol) "registry admitted without its descriptor"

  let closed := Expr.binary .add (.str "left") (.unary .toString (.str "right"))
  require ((localPivotShape? [] (row closed)).isSome) "missing closed initializer"
  require ((localPivotShape? [] (row (.binary .add (.str "left") (.var "right")))).isNone)
    "closed initializer read an unknown cell"
  let data := PropDef.init (.str "items") (.new (.prim (.globalRef "Set") []) [])
  let vals := row (.obj [data])
  require (runsAhead [.ecmascript] vals && !runsAhead [] vals) "nested collection ignored its host premise"
  require (!(runsAhead [.ecmascript] (row (.obj [data, data])))) "duplicate record keys"

  let factory := OrdinaryEnum.factory (.fixed "") "target" (.seq (.field "key" "text") .receiver)
  let fallback (name : Name) (object : Expr) :=
    row (.call (.func factory) [.logical .or (.var name) object])
  let plain := fallback "saved" (.obj [])
  require (!runsAhead [] plain && runsAhead [.objectPrototypeOwnAbsent "key"] plain)
    "ordinary enum ignored its prototype property"
  require (runsAhead [] (fallback "saved" (.obj [.proto .null]))) "missing null-prototype enum"
  require (!runsAhead [.objectPrototypeOwnAbsent "key"] (fallback "other" (.obj [])))
    "projected a different binding's fallback"
