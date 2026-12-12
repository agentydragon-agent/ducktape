module

import EsmSplit.CoreJS.Eval
import EsmSplit.CoreJS.Runtime.ECMAScript.Startup

public section

open CoreJS

private def evaluate (expr : Expr) :=
  evalExpr 100 ⟨[], .undef, none⟩ expr (initialState ECMAScriptStartup.world 0 [])

private def result (fn : String) (args : List Expr) : IO Unit := do
  let .ok (.num number) _ := evaluate (.call (.host fn) args)
    | throw (IO.userError s!"{fn} did not return a number")
  if number.isNaN then IO.println "NaN" else IO.println number.toBits.toNat

def main : IO Unit := do
  let negativeZero := Float.ofBits 0x8000000000000000
  for key in ["imul", "trunc"] do
    -- Recognizing a function identity cannot establish a writable member read.
    match evaluate (.callMethod (.host IntrinsicName.math) (.str key) [.num 2, .num 3]) with
    | .unknown (.unansweredHostRef (.property _ _)) _ => pure ()
    | _ => throw (IO.userError s!"assumed an unobserved Math.{key}")
  for fn in ["%Math.imul%", "%Math.trunc%", "%Math.min%", "%Math.max%"] do
    unless evaluate (.call (.host fn) [.obj []]) matches .unknown .. do
      throw (IO.userError s!"assumed object coercion in {fn}")
  for fn in ["%Math.min%", "%Math.max%"] do
    for args in [[], [.num 0, .num negativeZero], [.num negativeZero, .num 0],
        [.num 12, .num (-3), .num 7], [.num Num.nan, .num 1], [.num 1, .undef],
        [.str "bad", .num 0], [.str "-0", .null], [.bool true, .str "2.5", .bool false]] do
      result fn args
  for args in [[], [.num 3], [.num 4294967295, .num 4294967295], [.num 2147483648, .num 3],
      [.num 4294967297, .num (-3)], [.num (-2.9), .str "3.8"], [.num Num.inf, .num 9],
      [.num Num.nan, .bool true], [.null, .num 4], [.str "0xff", .bool true, .num 99]] do
    result "%Math.imul%" args
  for args in [[], [.num negativeZero], [.num (-0.75)], [.num (-1.75)], [.str "1.75", .num 3],
      [.num Num.inf], [.num (-Num.inf)], [.num Num.nan], [.str "bad"], [.null], [.bool true],
      [.num (Float.ofBits 0x8000000000000001)], [.num (Float.ofBits 0x7fefffffffffffff)]] do
    result "%Math.trunc%" args
  for args in [[], [.null], [.bool true], [.str "-0", .num 4]] do
    result "Number" args
  for args in [[], [.num 0], [.num 1], [.num (-1)], [.num 2147483648],
      [.num 4294967297], [.str "4"], [.num 0.75], [.num Num.nan]] do
    result "%Math.clz32%" args
  for fn in ["%Math.abs%", "%Math.floor%"] do
    for args in [[], [.num negativeZero], [.num (-1.75)], [.str "1.75"], [.num Num.inf]] do
      result fn args
  let leadingBOM := JSString.ofUnits (0xfeff :: ("+.5e2px" : JSString).units)
  for args in [[], [.str "3.125.9"], [.str leadingBOM], [.str "1e+"], [.str "-0tail"],
      [.str "-Infinitytail"], [.str "x"], [.str "0x10"], [.str "4e500"], [.str "-4e-500"], [.num 12],
      [.str (JSString.ofUnits [0x0031, 0xd800, 0x0032])]] do
    result "parseFloat" args

end
