module

public import EsmSplit.CoreJS.ECMAScriptPremises
public import EsmSplit.CoreJS.WindowStorage

@[expose] public section

namespace CoreJS.HostPremises

/-- Selected Web APIs in a Window deployment. Optional capabilities such as
Worker and clipboard availability still require separate deployment evidence. -/
def windowStartup : HostPremises := Id.run do
  let functions := ["reportError", "setTimeout", "clearTimeout", "queueMicrotask", "MessageChannel",
    "AbortController", "requestAnimationFrame", "HTMLCanvasElement", "IDBKeyRange", "fetch", "atob", "btoa", "WebSocket", "MutationObserver"]
  let objects := ["document", "location", "navigator", "performance", "indexedDB"] ++ WindowStorage.owners
  let aliases := HostProfile.aliases.map fun n => (n, "window")
  let nativeBindings := aliases ++ sameNames objects ++ [("DOMException", "%DOMException%")]
  let globals := nativeBindings ++ sameNames functions
  let windowMembers := nativeBindings ++ sameNames (functions.filter fun n =>
      !["reportError", "setTimeout", "clearTimeout", "MessageChannel", "HTMLCanvasElement"].contains n) ++
      ecmascriptBindings.filter (fun (name, _) => ["Object", "Error", "Promise", "Iterator", "Symbol", "Map", "Set", "Math"].contains name)
  let typed := fun (t : TypeofTag) (names : List String) => names.map fun n => (n,t.text)
  return {
    typeofIdentities := typed .object ("window" :: objects) ++ typed .function (functions ++ ["%DOMException%",
      "MutationObserver.prototype.observe", "Document.prototype.createTextNode", "Performance.prototype.now", "IDBFactory.prototype.open", "get DOMException.prototype.code", "get DOMException.prototype.name",
      "get DOMException.prototype.message"] ++ WindowStorage.methods.map WindowStorage.identity)
    refs := bindings globals ++ (windowMembers.map fun (k,id) => (.property "window" k, .identity id)) ++
      [(.property "document" "getElementById", .identity "Document.prototype.getElementById"),
       (.property "document" "nodeType", .number 0x4022000000000000),
       (.property "fetch" "toString", .identity IntrinsicName.functionPrototypeToString),
       (.property "indexedDB" "open", .identity "IDBFactory.prototype.open"),
       (.property "document" "createTextNode", .identity "Document.prototype.createTextNode"),
       (.property "performance" "now", .identity "Performance.prototype.now"),
       (.property "HTMLCanvasElement" "prototype", .identity "HTMLCanvasElement.prototype")] ++
      (WindowStorage.owners.flatMap fun owner => WindowStorage.methods.map fun k =>
        (.property owner k, .identity (WindowStorage.identity k))) ++
      (["window", "document"].flatMap fun owner => ["addEventListener", "removeEventListener"].map fun k =>
        (.property owner k, .identity s!"EventTarget.prototype.{k}")) }

end CoreJS.HostPremises

end
