import EditorInit.Deployment
import EsmSplit.CoreJS.RealmStaticMethods
import EsmSplit.CoreJS.HostPromise

/-! Stable bindings and property reads in the pinned editor's startup realm.
A missing entry leaves the read to another part of the page model. -/

open CoreJS

namespace EditorInit

def promises : List HostPromise :=
  [HostPromise.ecmascript, .importMetaAbsent "env", HostPromise.windowStartup]

def startupFacts := HostPromise.premisesFor promises

def embeddingRead (ref : HostRef) : Option HostValue := do
  if let some value := HostPremises.nativeStaticMethods.refs.lookup ref then return value
  match ref with
  | .property "window" "EXCALIDRAW_EXPORT_SOURCE" => some .undef
  | .property "root" "nodeType" => some (.number 0x3ff0000000000000)
  | .property "root" "ownerDocument" => some (.identity "document")
  | .property "root" key => do
    guard (["addEventListener", "removeEventListener"].contains key)
    return .identity s!"EventTarget.prototype.{key}"
  | .binding name | .property "window" name =>
    (NativeErrorKind.all.find? (·.name == name)).map fun k => .identity k.identity
  | _ => none

end EditorInit
