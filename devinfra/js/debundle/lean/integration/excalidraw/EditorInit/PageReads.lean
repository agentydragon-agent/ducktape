import EditorInit.Deployment
import EsmSplit.CoreJS.HostPromise

/-! Stable bindings and property reads in the pinned editor's startup realm.
A missing entry leaves the read to another part of the page model. -/

open CoreJS

namespace EditorInit

def promises : List HostPromise :=
  [HostPromise.ecmascript, .importMetaAbsent "env", HostPromise.windowStartup]

def startupFacts := HostPromise.premisesFor promises

def embeddingRead : HostRef → Option HostValue
  | .property "window" "EXCALIDRAW_EXPORT_SOURCE" => some .undef
  | .property "root" "nodeType" => some (.number 0x3ff0000000000000)
  | .property "root" "ownerDocument" => some (.identity "document")
  | .property "%Object%" "setPrototypeOf" => some (.identity "%Object.setPrototypeOf%")
  | .property IntrinsicName.math key => do
    guard (["floor", "log", "max", "min", "random", "round"].contains key)
    return .identity (IntrinsicIdentity.staticMethod "Math" key).handle
  | .property "String" "fromCharCode" => some (.identity "%String.fromCharCode%")
  | .property "root" key => do
    guard (["addEventListener", "removeEventListener"].contains key)
    return .identity s!"EventTarget.prototype.{key}"
  | _ => none

end EditorInit
