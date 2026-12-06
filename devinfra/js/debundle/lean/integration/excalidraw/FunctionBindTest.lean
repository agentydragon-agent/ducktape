import EditorInit.Page
import EsmSplit.CoreJS.Run

open CoreJS

private def listener : Expr :=
  .func (.mk (.fixed "listener") .normal false ["type", "flags", "target", "event"] [
    .ret <| .logical .and
      (.binary .strictEq .this .null)
      (.logical .and
        (.binary .strictEq (.var "type") (.str "click"))
        (.logical .and
          (.binary .strictEq (.var "flags") (.num 4))
          (.logical .and
            (.binary .strictEq (.var "target") (.var "targetObject"))
            (.binary .strictEq (.var "event") (.str "event")))))] )

private def reactListenerBind : Expr :=
  .callMethod (.var "listener") (.str "bind")
    [.null, .str "click", .num 4, .var "targetObject"]

private def program : Program :=
  .single [
    .decl .const "targetObject" (.obj []),
    .decl .const "listener" listener,
    .decl .const "bound" reactListenerBind,
    .ite (.call (.var "bound") [.str "event"])
      (.block [])
      (.throw (.str "bound listener lost its null receiver or i.bind(null, t, a, e) arguments")),
    .expr (.prim .defineProperty [
      .var "listener", .str "name", .obj [.init (.str "value") (.num 42)]]),
    .decl .const "boundAgain" reactListenerBind,
    .ite (.binary .strictEq (.get (.var "boundAgain") (.str "name")) (.str "bound "))
      (.block [])
      (.throw (.str "bind coerced a non-string target name")),
    .ite (.binary .strictNe (.var "bound") (.var "boundAgain"))
      (.block [])
      (.throw (.str "bind did not produce a fresh callable identity")),
    .ite (.binary .strictEq (.get (.var "bound") (.str "name")) (.str "bound listener"))
      (.block [])
      (.throw (.str "bound function name")),
    .ite (.binary .strictEq (.get (.var "bound") (.str "length")) (.num 1))
      (.block [])
      (.throw (.str "bound function length")),
    .expr (.callMethod (.host "window") (.str "addEventListener") [.str "click", .var "bound"])]

def main : IO Unit := do
  match runProgram (EditorInit.page "https://example.test" {}) [] 1000 program with
  | .ok _ state =>
    unless state.world.state.events.calls.size == 1 do
      throw (IO.userError "bound listener was not retained")
    unless state.world.state.events.arguments[0]?.map (·.listenerKind) == some "function" do
      throw (IO.userError "bound listener was not classified as a function")
  | .throw _ _ => throw (IO.userError "bound listener test threw")
  | .unknown reason _ => throw (IO.userError s!"bound listener test was not modeled: {reason}")
  | .fuel => throw (IO.userError "bound listener test exhausted fuel")
  | .violated promise => throw (IO.userError s!"bound listener test violated: {promise}")
