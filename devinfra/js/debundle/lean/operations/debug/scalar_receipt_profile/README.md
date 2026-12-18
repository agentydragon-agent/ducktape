# Profile one successful scalar receipt

Use the [profile runner](../../Operations/ScalarReceiptProfile.lean) to count work from authored resolution through physical publication for the unchanged four-row scalar fixture. It runs one successful callback at fuel 128. The ordinary receipt test also runs refusals; combining them in one profile obscures the cost of acceptance. This runner uses the original resolver, staging, tree realization, reinstallation, all-outcomes proof, normal startup transfer and live result check. It accepts a reference file separately from the selected path.

Run on the BuildBuddy outer runner with its installed Valgrind. From the repository root, inside a `bbr --script`:

```bash
set -euo pipefail
p=devinfra/js/debundle/lean/operations
bazelisk build --remote_download_outputs=toplevel \
  "//$p:scalar_receipt_profile_runner" "//$p:scalar_authored_capture"
fixture="$p/fixtures/cli/scalar_authored"
out=$(mktemp -d)
export SCALAR_CAPTURE="$PWD/bazel-bin/$p/scalar_authored_capture"
valgrind --tool=callgrind --callgrind-out-file="$BUILDBUDDY_ARTIFACTS_DIRECTORY/receipt.callgrind" \
  "bazel-bin/$p/scalar_receipt_profile_runner" "$fixture" "$fixture/main.js" "$out"
test -f "$out/emitted/main.mjs"
test ! -e "$out/work"
```

The [profile on 2ef7b043](https://app.buildbuddy.io/invocation/ee876596-dc3a-4f65-b65d-db15cb662370) has one call from `ScalarAuthored.receipt` to `ScalarJoined.verify`, then one to `ScalarSchedule.check`, which used 2.37 million inclusive instructions. `ScalarTree.prepareFor` ran twice: once from `ScalarAuthored.Handoff.prepare` (5.18 million instructions) and once from Lean's initialization of the independent module-level example `ScalarTree.prepare` (5.20 million). Keep these edges separate; they are not two publications. Each went through the legacy move check. There was no recorded `ExchangeScript.planFor` function entry in this profile. This is one small workload, not a proof that every accepted path avoids planning.

For the larger [linked lookup benchmark](https://app.buildbuddy.io/invocation/dbae4990-d0e5-425c-a540-37c11ba72c89), compare calls to `ScopeIndex.of` with real map builds (the specialized `bindingMap` fold). On 256 grouped literals, 2,048 requests led to 519 builds. Four link initializations account for 514: each of the two source links uses one scope; each of the two target links alternates owners in original ID order and rebuilds 256 times. The two alignment passes need only five builds between them: each projection uses one source scope, and the two actual lists have respectively one and two scopes. The extra candidate startup is part of this benchmark; the receipt transfers source startup instead. A lookup-table optimization can remove row-list materialization without removing these per-row builds during linking.

The [publication cost gate](../../ALGORITHM.md#cost) calls for larger shared-seed layouts and unchanged library inputs. Neither this four-row receipt nor the literal-only scaling probe measures that gate in full.
