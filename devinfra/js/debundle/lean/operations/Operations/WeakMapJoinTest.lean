module

import Operations.WeakMapJoin
import Operations.OfferTreeFixture

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

public def main : IO Unit := do
  let (s,b) ← BatchSelection.OfferTree.Fixture.lastUse "new WeakMap([])" "{id:7}"
  let requests := [("entry.mjs", ["key.mjs", "alias.mjs"])]
  let motion ← IO.ofExcept ((s.observeBeforeMotion [] b.moves requests .checked false).mapError (·.reason))
  let pair := motion.pair
  unless s.promises == [.ecmascript] && (WeakMapJoin.Prefix pair.before).map (·.id) == [0,1] &&
      (WeakMapJoin.Prefix pair.after).map (·.id) == [1,0] do throw (IO.userError "wrong joined prefix")
  for (name, wanted) in requests ++ [("alias.mjs",["table.mjs"]), ("key.mjs",[]), ("table.mjs",[])] do
    let some m := motion.candidate.find name | throw (IO.userError s!"missing {name}")
    unless (m.imports.map (·.source)).eraseDups == wanted do throw (IO.userError s!"wrong requests: {name}")
  match hit : WeakMapJoin.check pair with
  | none => throw (IO.userError "no common prefix checkpoint")
  | some ⟨_, _⟩ =>
    have _allWorlds := WeakMapJoin.joins pair hit
    IO.println "Joined [0,1] and [1,0] in every admitted world and display."
