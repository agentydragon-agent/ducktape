# cdk8s contract backlog

Priority and overall direction: [PLAN.md](PLAN.md). Remaining hand-written manifests,
overlays and application payloads: [remainder backlog](../docs/cdk8s_remainder.md).
Remove entries when their acceptance conditions land; this is not a history of the
conversion.

## Watch GitHub secret inputs declaratively (deferred)

Keep the current polling and Attic rotator Workspace notification for now.
The deployed provider-opentofu v1.2.0 defaults to a 10-minute poll interval
with plus-or-minus one minute of jitter, so unrelated Secret changes normally
propagate on the next poll, plus OpenTofu execution time.

Before adding production watch infrastructure, evaluate native Secret dependency
watches in provider-opentofu. Its Secret references currently supply values at
reconcile time without triggering reconciliation; dependencies read inside HCL
would need an explicit declaration. A Crossplane required-resource Composition
watch with Workspace UID/resourceVersion annotations is a verified alternative;
see the [spike](../debug/native_secret_watch.md). The production implementation
is deferred by decision on 2026-10-30. The Attic rotator still patches the
Workspace after reading its Secret. A replacement must promptly reconcile on any
input Secret change, including changes outside the rotator; survive retries and
controller restarts; keep credential values out of Workspace metadata/spec;
remove the rotator's Workspace patch permission; and preserve OpenTofu as the
sole GitHub secret owner without changing the Workspace identity or state.
