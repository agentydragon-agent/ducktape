# Debundle engineering log

Keep the [plan](PLAN.md) current and record dated evidence here. For a
proof, name the production caller and the property the caller consumes.
For a regression, record the smallest failing case, the control and the
remaining limitation. Link the library evaluation separately.

## 2026-12-16: ordered placement and startup

[Ordered placement](Operations/OrderedCheck.lean) now retains exact machine
equality with the link and scope evidence. Reject missing scope or
first-tick evidence here. In particular, a leading inert declaration can
change the first tick of a direct await even though both schedules agree
from tick two. Requiring the proof at placement lets the [strict CLI](Operations/Main.lean)
apply [checkStartup](Operations/StartupTransfer.lean) without a second task,
timer or exchange decision. Still check the installed link, a normal source
run through the job drain and the staged output. Deployment previews can
require a separate check in one world.

Removing the evaluator fallback exposed a diagnostic regression. In
[the TDZ example](fixtures/initializer_exchange/tdz.mjs), moving unit 2
first crosses an independent multiplication, then its provider. The
[original refusal](https://app.buildbuddy.io/invocation/cf3eaa88-a816-474c-97bd-d09111f940f1)
stopped at 1/2. [Comparing both orders](Operations/MachineWritableSwap.lean)
from the checked prefix restores the [0/2 refusal](https://app.buildbuddy.io/invocation/42d45913-1a45-4934-993a-a727d6460d16).
The [small test](Operations/MachineWritableSwapTest.lean) updates a seed
before the swap and observes the new value in a throwing suffix. A refusal
alone is a poor regression oracle: compare which units blocked the request.

## 2026-12-16: one machine decision for exact exchanges

The [graph regression](Operations/GraphVarUndefinedCallTest.lean) caught
what the CLI sample missed. A redundant reset can cross a global call
with callbacks, provided none can access the cell. At tick three a
primitive callee has only scheduled its operands. A variable callee
instead needs proof that its binding is live. Use the same frame for
both long runs. [Both directions and negative captures](https://app.buildbuddy.io/invocation/5509a1d4-3eb2-430e-b164-cdf0b70ff01f)
exercise that distinction.

Removing the exact pivot shortcut lets the fallback return only
an endings or stop-preserving proof. This changes the type consumed
by placement. It does not replace the independent startup check.
The optional diagnostic inventory now omits a [RegExp pair](certified_startup_test.mjs)
that is provable under the supplied promises, while retaining the first
WeakMap blocker. [Comparison](https://app.buildbuddy.io/invocation/eb55d608-ca4c-4504-b6f9-8512d1a0f93d).

An unsupported adjacent exchange used to trigger a second checker on
the synchronous evaluator. Force a refusal on its success, keeping the
old failure reports. The [batch](https://app.buildbuddy.io/invocation/68a602d0-50d5-43dd-b23e-923289d64e7e)
and [sequential](https://app.buildbuddy.io/invocation/75e5c41c-140e-4992-809b-e2cdbf8cf215)
comparisons matched all 19 and 49 records respectively, including file
contents on the library ladder. [18 focused checks](https://app.buildbuddy.io/invocation/b2229950-b3d9-40fb-b13b-252b77c3b54d)
and [11 more](https://app.buildbuddy.io/invocation/9146853c-396a-4827-acc4-8f0d7b036052)
also passed. These comparisons measure coverage, not redundancy in general.

In the [paired trace](https://app.buildbuddy.io/invocation/44c628ad-9003-48b8-944d-bebb36ebb964)
all 861 CLI outputs matched. The machine supplied all 113 successful
strict exchanges (160 positions). The evaluator succeeded on individual
pairs in 18 rejected schedules, but finished none of its 332 attempts.
The two checkers [reported the same pair and position](https://app.buildbuddy.io/invocation/c2a1b535-7406-44a4-b689-2140802893f8)
in all 176 sampled dual refusals.

Return the first failed pair from the actual machine traversal. Only
the requested diagnostic inventory continues past refusals and it
certifies nothing. Use the same rules and host promises there. Keep
the runtime RegExp allocator; its evaluator proof has no other caller.

## 2026-12-16: retire the evaluator's projected retry

An empty base class can allocate its constructor, prototype and inner
binding in its own region. Its body need not execute. Static fields are
different: their initializers can read or overwrite the peer. After
adding the empty class rule, all 708 paired cases agree
[with](https://app.buildbuddy.io/invocation/9c9a2a37-24fe-4e7c-9a2c-5dc00d409bc1)
and [without](https://app.buildbuddy.io/invocation/a4942b95-b2ea-4248-9ce0-5d9e01f55162)
the retry, including diagnostic reasons and intermediate strengths.
476 succeed strictly. The [42 checks after deletion](https://app.buildbuddy.io/invocation/a317ca27-0d06-48df-b242-6730f62c38cd)
include all six minified library workflows. The synchronous checker
can still run once on the original units.

The [reset comparison](https://app.buildbuddy.io/invocation/a4d30930-b562-4dd2-a346-79276fa9a6fb)
matched all 861 CLI results. All reset moves use machine placement,
including the case where startup throws. The machine now checks 112 of
113 accepted strict exchanges in that sample.

The last case calls a constant function after an await. Check the
callee's frame at the reached state, then commute the call and its
peer using the same initializer law as for other expressions.
The regression now requires a uniform proof at every bound after
suspension. [20 focused checks](https://app.buildbuddy.io/invocation/beebf74f-ce3b-4125-89cc-eb6379122883)
pass, including the machine placement dependency checks.

Keep the ordered fallback for now. Among 42 deliberately targeted calls,
[requiring every tick](https://app.buildbuddy.io/invocation/d752e6da-9b4f-459a-9e07-49d5daa43cb5)
lost eight strict successes and changed five import lists relative to the
[baseline](https://app.buildbuddy.io/invocation/b8eee8fc-ba91-42c8-817c-7367812a7ab7).
Moving an inert declaration ahead of a lexical block exposes a first
tick obligation. Logical assignment exposes a different scope obligation.

After closing both, the [combined baseline](https://app.buildbuddy.io/invocation/6107b4c0-9cde-41d2-8479-2f04ab036db1)
and [forced machine version](https://app.buildbuddy.io/invocation/7fdd1582-7c0c-4654-923f-ec0d84eacf3a)
match on all 42 probes. Five additional strict cases certify. The wider
test set still needs scope evidence for a fixed host handle and first
tick evidence for opaque operations. Check those independently of
whether actual execution can complete.

## 2026-12-16: execution frames close the reset proof

[Execution frames](../EsmSplit/CoreJS/MachineAllFrames.lean) cover every
control and continuation at every bound. The [caller](Operations/MachineWritableSwap.lean)
uses the result for a call crossing a redundant reset. Check the active
prefix and call without the common suffix. An inert function declaration
can still capture the protected binding through the heap. Its body need
not run during linking for that edge to matter. Even an isolated target
needs a short-run proof: reading a missing callee can stop early.

[32 checks](https://app.buildbuddy.io/invocation/d670bcf9-e896-4d74-9b16-939b7aea4922)
cover the integrated rule, including directed swaps with and without a
hidden write, and ordered decision reuse. In the async regression both
calls queue one reaction. Comparing only job counts would miss the write.

## 2026-12-16: which placements still need the evaluator?

After composing reached initializers, replaying the same 708 placements
[with projection](https://app.buildbuddy.io/invocation/439e2f10-df7c-4d9b-b978-d326d1a7d436)
and [without it](https://app.buildbuddy.io/invocation/1f07561b-f716-4d9c-af1c-b04dce765e1a)
gave the same 468 strict successes, closing the previous 14 losses.
The intermediate decisions still differ. Moving a promised Math.PI read
past an empty class accounts for four exact placements that become weak
without projection. Both variants refuse publication in all four cases.
Preserve intermediate decisions too: partial ownership recovery can
depend on them.

In the [ordered CLI sample](https://app.buildbuddy.io/invocation/896e9795-d6f0-4bf8-8f79-4327ecacb496)
all 98 ordered operations (83 strict, 15 preview) have machine evidence
at every tick. This includes intermediate decisions. The temporary trace
forced the saved decision. All 109 successful or partial CLI results
matched the earlier sample. These are measurements, not a completeness
claim about ordered programs.

The [12 remaining evaluator previews in this sample](https://app.buildbuddy.io/invocation/3ad622ec-c19d-4f85-ab8a-9ae14ac319e0)
are exchanges. Four stop on a host operation. Eight finish startup but
move a class definition across an array push without an exact exchange
proof. All twelve strict twins refused and wrote no tree. Matching one
diagnostic trace cannot justify publishing any of these.

The [class probe](https://app.buildbuddy.io/invocation/39160e91-0f00-46ef-8e52-3d834797aa16)
gives a concrete counterexample to exact state equality. An admitted host
can decline Array.prototype.push. Both machines stop at the same call,
but one has already allocated the class. To compare observations directly,
account for private objects, retained callbacks and jobs on abrupt exits.
Do not infer host progress from a successful property lookup.

The [23-suite exchange audit](https://app.buildbuddy.io/invocation/44918718-d27f-409f-bf00-23a5f881a5ed)
matched all 852 existing CLI calls, normalizing one temporary path.
Nine new calls include three successful moves and six refusals. Of
113 strict exchanges, 109 used the machine. The four remaining evaluator
placements are three redundant resets and a constant call crossing
an alias. All four still needed successful startup on the machine.
This measurement predates the reset rule.

## 2026-12-16: initializers after a call

The [integration checks](https://app.buildbuddy.io/invocation/13220815-875f-4040-98a5-ea85a30fba50)
covered array and object initializers separately. Checking each in
isolation stranded the proof at a record containing an array. The
[combined rule](Operations/MachineReachedInitializer.lean) supplies both
confinement and successful execution to [writable swap](Operations/MachineWritableSwap.lean).
Thread the same reached bindings through array elements and field
values. Array allocation follows the elements. A record already has a
receiver, so each field value must preserve it and its earlier fields.
[Focused checks](https://app.buildbuddy.io/invocation/9e6a90ab-7899-4d83-8bf0-6f8fff8b0e36)
exercise a live read under both kinds of initializer after a call, and
reject a read of the peer in the same position. Capturing the peer in a
closure is different from reading it.

The [opaque statement probe](https://app.buildbuddy.io/invocation/5591a172-41e8-4def-9b94-87228b88ae8b)
found machine evidence for both ordered previews after checking scope.
Strict still refuses them. A proof about placement does not prove that
the original program finishes startup.

## 2026-12-16: machine placement decision

The [combined checks](https://app.buildbuddy.io/invocation/60526b52-a305-4cd3-9a5e-54d653d2a19a)
cover the new placement boundary, ordered evidence, mixed initializer
budgets, and host call and resume proofs. The production caller is
[`checkExactMove`](Operations/Schedule.lean). [Machine placement](Operations/MachinePlacement.lean)
supplies the schedule before draining jobs. An unsupported exchange
retains the checked initial states and delayed export comparison for
diagnostics and fallback. It supplies no equivalence proof.

The machine can now thread a different state through each element of
a literal array. A linked budget for `[()=>1]` works when the preceding
state is known. If a prefix can run arbitrary code, prove the initializer
works in every state it could leave, including after the peer executes.
Test this difference with a prefix that cannot receive a linked budget.

## 2026-12-16: separating placement from evaluator evidence

The [ordered sample](https://app.buildbuddy.io/invocation/c68f077a-312f-4af1-8232-086ab34df2c0)
covered 22 CLI integrations. Count each accepted move or batch, including
accepted portions of partial requests. Of 98 ordered operations, 96 had
machine evidence at every bound, including all 83 in certified results.
The two remaining cases came from one preview in `opaque_var_blocks_test`:
an opaque unit's environment changed. None needed a first-tick exception.
Do not infer that an exception is safe. The synthetic direct await in
`OrderedAliasTest` really does distinguish `unknown` from `fuel` at one.

Repeat the 708 mixed probes after sharing mutable stores and member
reads. Compare [projection enabled](https://app.buildbuddy.io/invocation/91f0df9c-3bae-431c-bd97-9e9d72645e64)
with [disabled](https://app.buildbuddy.io/invocation/ad59e557-8314-4f0d-8be7-9da4b1cb4c73).
Removing projection now weakens 74 placements and causes no new placement
refusals. Strict successes fall from 360 to 346. Four losses involve a
fresh object, four a function and six two exchanges with a function in
an array. A working rule for the first pair need not cover the second.

The [61 combined checks](https://app.buildbuddy.io/invocation/36692b92-4ae9-4773-99a9-4b4efd6cfdcc)
include arrows and named functions. Creation may allocate a prototype
and a private self binding. Check both storage rows, then use
`Extends.cells` to preserve the writable destination. The declaration
proof now also handles a primitive result with no new storage. A closure
that has been created still needs a separate proof before it can be
called across another statement.

The [23 CLI suites and 12 audits](https://app.buildbuddy.io/invocation/8e7864fc-a475-4c21-9c8f-951e8e1bd45b)
matched all 850 previous outputs and exit statuses after normalizing one
temporary directory. Machine placement rose from 103 to 105 of the 109
accepted exchanges. The conditional and post-call arithmetic now pass.
Four direct evaluator successes remain: one call after suspension and
three exchanges involving a reset. No projection success occurred in
these suites; the broader mixed probes above remain necessary.

## 2026-12-16: mixed initializers and conditional reads

Compare [baseline previews](https://app.buildbuddy.io/invocation/1c4628ea-f36d-4a31-af8a-3586999b2bf7)
with [projection removed](https://app.buildbuddy.io/invocation/3016d366-405d-4873-9403-eab000ac695c).
Of 708 pairs, 102 lost all-outcomes placement and two became refusals.
Among the 104 affected pairs, [24 passed strict mode](https://app.buildbuddy.io/invocation/2b3cb885-d189-4e3b-a8ce-7b1de3de2dff)
and [none passed without projection](https://app.buildbuddy.io/invocation/5cce5d13-80c4-4e3c-8fa0-8b83732c24bd).
Try `1; var y=[1,,2]; var x=new RegExp("x");` with the first and
third statements together. A proof about two literal arrays alone
will never cover this pair. Combine guarantees per initializer.

The [mixed exchange checks](https://app.buildbuddy.io/invocation/9dc424dd-cab8-448e-911e-6ecd61b1c51a)
exercise both orders of a constructor with a RegExp literal, arithmetic,
a dense array or an array with an elision. The construction runs out of
fuel at 13 and succeeds at 14. The same store rule checks mutable
destinations after the prefix. A frozen cell throws and a destination
redirected to the peer fails the independence check.

The [conditional and frame checks](https://app.buildbuddy.io/invocation/5dc57060-fa0c-4a09-becc-18da641071ba)
exercise the selected arm and its exact tick boundary. An unresolved
name in the other arm need not be readable. Diagnostic replay now
consumes the same exchange script. Reachability and region frame laws
can be imported without bringing in the evaluator.

## 2026-12-16: exchange under host promises

The [41 checks](https://app.buildbuddy.io/invocation/fbfe70f9-e087-4d9f-9f5e-e7d8200caee5)
cover the shared declaration and assignment exit, closed calculations,
inherited method calls and the admission of stable reads and direct RegExp
construction. The constructor needs both a live destination and a real
allocation region. Use the actual successful prefix for those facts.
When the prefix throws, preserve that throw. Never assume the prefix can
only call a particular method because the source spells it `push`.

The [93 paired previews](https://app.buildbuddy.io/invocation/c25f663c-a225-40c2-b9a3-e06301788df1)
preserved status and proof strength. A [larger set](https://app.buildbuddy.io/invocation/1c4628ea-f36d-4a31-af8a-3586999b2bf7)
still used projection 104 times in 708 probes. Exercise different peer
shapes before dropping the retry. In particular an intrinsic read can
cross an allocating declaration, not just another primitive store.

## 2026-12-16: calls crossing resets

Compare [the live array checkpoint](https://app.buildbuddy.io/invocation/2cc1a185-1df1-4aac-b1cf-84aeb8922c8f)
to [the binding checkpoint](https://app.buildbuddy.io/invocation/abe31bc3-a0cc-40a0-b1eb-81105848e2d5)
including the saved factory case on both sides. All 850 statuses, 394
strict plans and 61 preview plans matched. One temporary path changed.
Of 271 strict successes, the same 162 used ordered evidence. Machine
placement covered 103 of 109 exchanges, up from 92. The eleven new
cases include four arrays after suspension, four reads from temporary
objects, a branch, a computed key and a caught throw.

Six still used evaluator placement. Check closed arithmetic after an
unchanged push without assuming that push is native. Check the
conditional alias against its reached binding. For a call through a
binding after suspension, liveness alone does not establish that the
callee is still the same object. The other three involve moving a var
reset across a call. An initialized mutable cell is not necessarily
undefined. Prove that the reset has no effect both before the call and
after every normal exit. A throw can bypass the later reset.

## 2026-12-16: keep the original heads

The naming check, link boundary, order check and lazy machine evidence
now share the same [linked rows](Operations/OrderedExecution.lean).
The full list matters at zero and one tick, even when an inert row can
be removed from the exchange script. Keep both lists tied to their link.
The equality proofs erase and the scope decision remains lazy.

An unchanged first statement under a different environment can still
have the same first tick. Compare the linked cells and use the generic
machine statement law. That law also covers both guarded call forms,
so the extra guard decision and proof in OrderedCall are gone. An
argument that suspends can retain its scope and needs separate evidence.

## 2026-12-16: reads after suspension

The [123 checks](https://app.buildbuddy.io/invocation/20eade94-7f9a-43eb-9f72-3f04f4d53813)
include all six minified splits. For `[seed, 4]` after suspension,
derive the element values from initialized bindings when execution
reaches the array. Check both orders and reject a peer that initializes
the source. Reuse the argument-list proof for literal elements.
The actual declaration frame now establishes initialization for any
successful initializer, including calls. A paused frame does not.

For `({read}).read`, check the descriptor in the receiver's resulting
state. Evaluate a computed key before its value. Keep the address of a
closure even when it is reached through a temporary object. The same
run exercises branch selection, a caught throw in an immediate call and
the RegExp literal test through the production exchange decision.

## 2026-12-16: measure placement independently of startup

Compare [the binding checkpoint](https://app.buildbuddy.io/invocation/abe31bc3-a0cc-40a0-b1eb-81105848e2d5)
to [the deployment checkpoint](https://app.buildbuddy.io/invocation/96013c5c-2b3e-42ca-8ea4-3040b0420b1a)
on the same 849 calls across 23 CLI targets. All exit statuses, 393 strict
plans and 61 preview plans matched. One output contains a randomized
temporary directory. The other 848 matched byte for byte. Keep the
additional saved factory case out of paired counts.

Of 270 successful strict calls, 162 used the saved ordered proof. Machine
placement covered 91 of 108 exchanges, up from 58. Of those 91, 17 used
binding stores alone, 14 used the general region rule, 54 used ordinary
prefix budgets and six required host premises. The 17 remaining exchanges
used direct evaluator placement and machine startup. All 70 weaker pivot
placements still failed the strict gate. Among 83 previews, 58 used pivots.

All 17 misses first failed in the source prefix. Eleven were before
any displacement: five async calls, four reads from temporary objects,
a conditional alias and a push. Six were inside the displacement: three
calls crossing a var reset, computed keys, a caught throw in an immediate
call and an if statement. All 17 suffix checks succeeded. Keep the suffix
join: nine newly successful prefixes failed a whole-program comparison.

## 2026-12-16: live cells through arbitrary calls

The [53 checks](https://app.buildbuddy.io/invocation/3e63659e-f60d-46b3-a133-287f3f8a79ef)
cover the strengthened storage invariant, class definitions, compound
assignment and exchange after suspension. The same induction now proves
that the machine cannot remove a binding or return an initialized
binding to the temporal dead zone. This includes throws caught before
the next unit and callbacks that write through a captured cell.

The [combined exchange checks](https://app.buildbuddy.io/invocation/b6454bad-a20f-4848-96b6-0d380033f2b6)
use the binding fact at the reached prefix. A read can cross a peer
allocation if the peer cannot change that cell. Exercise both directions
with a suspended job, a live alias and a RegExp literal. Reject the same
move before lexical initialization. Test the array boundary on the
machine itself: four transitions per element and six for the declaration.

Do not delete the projection retry just because the usual workflows
pass. In 93 placement previews [with](https://app.buildbuddy.io/invocation/d4a7bcb1-f502-4e27-8b7c-c627fe7c88d4)
and [without](https://app.buildbuddy.io/invocation/9da4ad00-3b7d-40ef-9944-e0ae8cdf4bfe)
it, 20 lost exact placement. Swapping a stable intrinsic read or direct
RegExp construction with a constant after an unchanged call should
require no prediction of that call's effects. Establish the host
premises and destination facts only if execution reaches the swap.

## 2026-12-16: nested calls and reached bindings

The [25 checks](https://app.buildbuddy.io/invocation/bc6f8e81-6eb7-4495-aded-30040187b3a4)
include prefix costs, array elements, assignments, arrow calls and
ordinary RegExp construction. The direct constructor and the forwarding
factory share a proof of construction. The factory needs the current
closure and its parameter cell. A saved alias can still refer to the
original function after the source variable is reassigned.

Both forms need the existing RegExp host evidence. Check the actual
declaration budget at 13/14 ticks for direct construction and 26/27 for
the factory. A nested call can exhaust its budget before the enclosing
declaration does. Share the [destination check](Operations/MachineDeclaration.lean)
with single-return arrows while allowing each call rule to prove its own
cutoff. Name reflection tests now use the machine's call operation too.

## 2026-12-16: exchange after suspension

The [52 checks](https://app.buildbuddy.io/invocation/d620c5a8-68c9-41be-96d4-62e5e5c11465)
cover the machine storage invariant, exchange replay and the native laws
and tests migrated from the recursive evaluator. Layout and startup now
use [the same exchange decision](Operations/MachineWritableSwap.lean).
Two independent array declarations after an async call have an all-fuel
proof. Reading one array from the other still blocks the exchange.

Keep the predicate on stateful results beside `Res`. Importing a stronger
reachability frame just to recover the heap size reintroduced the
evaluator through its transitive dependencies. The no-Eval check caught
that. Each machine callback now needs only the storage law at smaller
fuel. The scheduler can discard the prefix confinement scan, its cache
and the permutation proof maintained for that cache.

## 2026-12-16: measuring the remaining placement fallback

At [the deployment checkpoint](https://app.buildbuddy.io/invocation/8814bd8c-5327-4a57-ba4d-e0dcb5d261a3),
compare [23 CLI targets](https://app.buildbuddy.io/invocation/96013c5c-2b3e-42ca-8ea4-3040b0420b1a)
against their [earlier strict runs](https://app.buildbuddy.io/invocation/c299a653-f684-46f6-b43b-26f7208f72f5)
and [previews](https://app.buildbuddy.io/invocation/c8236c49-69c1-4500-9104-87b467e22951).
All 849 exit codes matched. All output matched after normalizing a single
temporary directory in a direct eval refusal. Of 764 strict invocations,
270 succeeded: 162 ordered and 108 reordered. Machine placement covered
58 of the 108, up from 43. All 70 weak pivot placements were refused in
strict mode. The 83 previews and two invalid arguments are separate.

Of the 50 successful reorders still using evaluator placement, 24 missed
before the first displacement, including 12 with the same async call on
both sides. All 50 passed the suffix check. Requiring a full description
of an unchanged call loses useful exchanges. Instead establish what
the adjacent pair actually needs from **any** successful prefix. A bound
on the number of regions suffices for local allocations. It says nothing
about binding values, descriptors or which jobs are pending.

## 2026-12-16: reuse the completed source execution

The [82-target integration](https://app.buildbuddy.io/invocation/91808dea-4d26-4c83-a96f-b2fa3eff5f22)
includes the six minified library workflows. A deployment can use the
completed source execution only at the same world, display and bound.
In particular, sealing the array iterator for a closed spread changes
the world. Check input consumption on the source final state, prove
machine transfer to the installed candidate and use the resulting
equality for its final observations. Keep constructor sites separate:
they describe the two static layouts.

For ordered placement, [checking the key and preserving the home object
and receiver](https://app.buildbuddy.io/invocation/89308caf-3164-439c-8eaf-d15a29ef1ddb)
closed both remaining scope gaps in the 48-pair sample. All 48 now
have machine evidence at every bound. Exactly 45 pass strict startup.
The inherited getter test distinguishes the receiver from the object
containing the descriptor. Calling a super method still needs a separate
proof, even if both programs finish normally in the test world.

## 2026-12-16: machine placement under host promises

The [initializer integration](https://app.buildbuddy.io/invocation/0ff37f80-ae66-4cc5-b63a-92871c4da4c1)
and [shared allocation and arithmetic laws](https://app.buildbuddy.io/invocation/fd72e3f8-bc48-456e-9022-b9aeac8bd985)
each passed 64 targets. At the first checkpoint, the
[before](https://app.buildbuddy.io/invocation/73c761b1-3e46-41ea-88b7-b1b8a15585d5)
and [after](https://app.buildbuddy.io/invocation/c299a653-f684-46f6-b43b-26f7208f72f5)
CLI outputs and exit codes agreed in 766 calls after normalizing one
temporary directory name. This counts 764 strict calls and two invalid
arguments. It excludes previews.

Of 108 accepted exchanges, 41 used unconditional machine evidence, two
used the selected host contract and 65 still used evaluator placement.
The latter count fell by 17. Both intrinsic reads (`Object.defineProperty`
and `Math.PI`) needed ten ticks including the declaration. The probe world
did not supply those bindings. Transport the descriptor evidence, not a
successful probe run. A getter or a missing supplier still blocks the rule.

In the ordered sample, checking entry to ordinary expressions and `if`
[raised all-bound coverage from 41 to 46](https://app.buildbuddy.io/invocation/b729a85b-2ce4-476e-b8ba-a04ebc289dc6),
including all 43 strict successes. Preserve the first-tick counterexample:
an inert row before a top-level await can replace an immediate model stop
with fuel exhaustion.

## 2026-12-16: changing a prefix

After rejoining the unchanged suffix, the [baseline](https://app.buildbuddy.io/invocation/b70ec370-51c4-46de-8036-b4ea20afad64)
and [instrumented CLI](https://app.buildbuddy.io/invocation/904538fa-c891-42ac-8683-5acaff1c960a)
passed 42 targets each. The same 270 of 764 strict invocations succeeded.
Of 96 evaluator placements, 14 moved to the machine. Seven needed the
suffix split. Of the remaining 82, all passed the suffix check and 34
missed on a unit preceding the first displacement. Fifteen of the 21
first misses on calls involved async closures, 14 in an unchanged prefix.
For these, reason about the store after a successful prefix and propagate
every other result. A probe execution need not succeed.

Separately, in a targeted sample of 48 ordered pairs, machine scope and
small-fuel checks covered 41 at all bounds. Five worked from two ticks.
Two class initializers reading a property via `super` lacked scope proofs
and failed strict startup. This sample tests specific heads and captures;
it does not estimate the frequency of such inputs in bundles.

## 2026-12-16: measure placement separately from startup

After the writable-cell change, [baseline](https://app.buildbuddy.io/invocation/d681eed3-0d8b-490e-9c03-bfce1463c722)
and [instrumented](https://app.buildbuddy.io/invocation/93103ce4-c4eb-478a-a488-673a0d2cfa75)
runs passed 42 targets. Across the affected CLI tests, 270 of 764 strict
invocations succeeded: 162 ordered, 9 writable literal, 3 dense spread
and 96 still using the evaluator for exchange placement. Of the 96, the
startup proof worked uniformly for 14 and at the reached state for 82.
All 70 weaker pivot placements failed strict admission, including 12
with a normal reference. Count whole invocations: a single move can use
more than one exchange rule.

The [next integration](https://app.buildbuddy.io/invocation/8adad96b-931e-414e-a68b-11c85a25d3f1)
passed 51 targets including the six minified splits. Declarations and
arrays now share an absolute threshold. Compare costs and snapshots only
through the last displacement, then rejoin the ordered suffix using
[machine composition](Operations/MachineSchedule.lean). Requiring every
later unit to terminate normally would lose valid moves before throws.

## 2026-12-16: closed spreads on the machine

Removing the evaluator depth estimate [in isolation](https://app.buildbuddy.io/invocation/ec3ff642-4e7d-4643-a55b-f565f2c7ae98)
lost exactly three of the 45 initializer cases. [Machine placement](Operations/Schedule.lean)
restored all three, including the empty spread, and the negative controls
still passed ([24 targets](https://app.buildbuddy.io/invocation/58800dfc-64b6-4a78-987d-0bb29e55c703)).
The two schedules must agree on the first successful budget as well as
the final snapshot. Each unit gets a fresh budget, so take the maximum.
The iterator must finish within the budget left after earlier arguments.
Neither array length nor the length of a flattened equivalent gives that
cost. Keep the explicit native iteration premise and both iterator seals.

## 2026-12-16: exchange coverage

Removing the non-suspending mode and using the production call hooks
passed [205 checks](https://app.buildbuddy.io/invocation/d25265db-682c-49e2-9bf9-b1ad82feb9ea)
and [24 startup and queue checks](https://app.buildbuddy.io/invocation/12424bf3-6d89-4daf-8a40-140c753afda0).
Check test logs for invalid row accesses even when the runner exits zero.
The reference now uses the machine for dense spread admission; the
[26 focused checks](https://app.buildbuddy.io/invocation/cdb8b596-9bc2-47f7-9361-4308c5875411)
also cover literal exchanges through the two-tick inert-row boundary.
One tick can expose an initial await. Compare original heads before
claiming equality at that budget.

On the single-mode base, [instrumented strict CLI calls](https://app.buildbuddy.io/invocation/c8c768ad-7521-4272-ad9c-740847e336c0)
included 142 accepted invocations with exact exchanges. The machine
family covered 49 directly and 9 via the probe; 84 used a reached
transfer. These are invocations, not Bazel targets or distinct programs.
All 84 missed the source prefix. In a [second run](https://app.buildbuddy.io/invocation/af86bfe4-63c4-4597-94c6-68eb44a7f34c)
the static and uniform checks also missed every first crossing. Of the
121 individual swaps, 118 still failed when tested in isolation.

Do not assume a binding is ready because it is linked. In 22 cases
the first pair required the preceding effects even in the admitted world.
Another trap: a hoisted var needs a live writable cell. If the write
throws, a lexical declaration advanced across it changes the throw state.
Track writability through the prefix; it need not preserve the old value.

## 2026-12-16: what still needs the placement evaluator

[Removing shared replay](https://github.com/agentydragon-agent/ducktape/commit/8298132a50cdb35816f56c0af0dc53af0ce19ae9)
passed [142/142](https://app.buildbuddy.io/invocation/0cab541e-c141-40f6-946e-476cab5092da),
including all six minified workflows. That run still used the recursive
evaluator for placement. The pivot fallback has two quite different uses:

- [Refusing only exact pivot successes](https://app.buildbuddy.io/invocation/41f490f2-ca89-4cc6-b6cc-af6fa12b6330)
  left 46 of 47 focused targets passing. The three failures in
  `initializer_effects_test` involve native array iteration: advancing a
  spread, an empty spread and two spreads. Replace the upgrade with a
  machine proof for the reached prefix, preserving iterator assumptions.
- [Refusing only weaker successes](https://app.buildbuddy.io/invocation/ad588621-50f3-4354-8112-a12e62e95801)
  affected previews and diagnostics. In the manual Excalidraw preview,
  the batch crossing 3362/3421 failed. Accepted owners fell from 399 to 29.
  Count the first failed exchange before treating dependent import
  failures as independent proof gaps. The reference stopped; the original
  preview was never evidence of a strict publication.

## 2026-12-16: ordered transfer without replay

[SemVer](https://app.buildbuddy.io/invocation/604f83d8-23f7-4ba8-ac1b-9b39b72c06aa)
passed with the shared fallback replaced by a refusal in a scratch build
with the call and assignment rules. This tests the final layout on one
pin. It does not remove the recursive placement guarantee.

In a [second scratch run](https://app.buildbuddy.io/invocation/238e8a4e-96f0-44b5-a851-cba1ddaf178b)
with method calls and branching, D3 Shape passed. Disabling replay
exposed three remaining units in D3 Array (one class and two derived
classes), 13 in Acorn (including `new RegExp`), 54 in yaml and 78 in
Marked. These counts identify enclosing statements, not necessarily
the unsupported subexpressions. Zod, outside the six-package baseline,
had 90. The scratch run failed where the diagnostic replaced replay.

Two small controls explain what the machine proof needs:

- [Staged await](Operations/StagedAwaitTest.lean): both `40` and `39 + 1`
  transfer across the scope change. The live cell starts undefined. The
  queued continuation writes 42 and fulfills the promise with 42. Equality
  of startup values before the drain would miss a wrong continuation.
- [One tick](Operations/OrderedAliasTest.lean): putting an inert declaration
  before an unsupported pause delays the stop. [Ordered evidence](https://github.com/agentydragon/ducktape/pull/25246)
  preserves the exact non-fuel result in every world and display. The
  first tick can still differ. Matching stops never supplies the normal
  completion required by the CLI.

## 2026-12-16: scope transfer across the library splits

All six [instrumented splits](https://app.buildbuddy.io/invocation/ff276bd4-2ce0-4c1a-8a41-341efb782ad5)
passed strict startup with ordered active units. All six used the shared
fragment. The counters scanned every active unit in each final accepted
layout on `fcbac0af34` plus the proposed machine prefix transfer. This
baseline uses the 44-file YAML spec. All 797 environments differed.
The last column counts units outside the direct scope proof.

| Input    | Active | Unsupported |
| -------- | -----: | ----------: |
| Acorn    |    401 |         338 |
| SemVer   |     58 |          49 |
| D3 Array |     14 |          10 |
| D3 Shape |     63 |          49 |
| Marked   |    121 |         103 |
| yaml     |    140 |         100 |

Try SemVer first: 48 direct calls and one nested property read. Across
these splits 352 of the 649 gaps are property assignments. Count by
outer syntax only to prioritize work. A proof for the outer expression
can still require proofs for its children. A getter can have effects in
both layouts. Agreeing on the receiver, key and continuation can justify
running it under either scope, but says nothing about moving it across
another effect.

## 2026-12-16: which checks should share work?

The [ordinary selector path](Operations/SelectorReadback.lean) first tries
the derived import lists. For a batch with inferred imports it can retry
in source order. Both proposals go through the same decision. Explicit
lists remain authoritative. Preserve that separation between proposing
a layout and proving the one we accept.

On an ordered graph, [checkExactMove](Operations/Schedule.lean) has
already checked the links and captures. Instrumenting the CLI at
`96ef7aa950` with the 44-file YAML selectors counted seven links: the
original, two candidate proposals and four startup links. Startup linked
the pair once for execution and again to rediscover its schedule. The
ordered witness lives in Prop and cannot supply executable heap data.
Keep both actual probe links with the decision, then specialize them to
the final world and display. Retaining the last candidate costs memory.
These are call counts, not timings.

After [retaining the links](https://github.com/agentydragon/ducktape/pull/25225),
the same YAML workload took three links: one original and two proposals.
The ordered and exchanged two-declaration controls each took two links.
None ran the layout checker again at startup. The instrumented and
uninstrumented binaries agreed byte for byte on reports and emitted files.
For an exchange, keep the proposed adjacent indices through projection,
diagnostics and machine replay. Each replay still proves its steps and
checks the final target. An empty script, an invalid index and a swap
followed by its inverse all fail to prove a required single swap.

The YAML layout also needed the shared-fragment fallback. A structural
capture proof alone does not justify execution under changed scopes
across a suspension. The fallback runs both schedules on the restricted
machine. Its proof uses the old evaluator; the CLI does not run the old
interpreter a second time. Port the missing machine rules before deleting
the bridge. See [one machine and one schedule](PLAN.md#one-machine-and-one-schedule).

In contrast, [physical readback](Operations/Main.lean) has a different
input. The staged imports, binding spellings and bodies may disagree
with the plan. Keep the check on those files even when the layout proof
is reused. Check that a captured reference still resolves to the intended
cell after a rename, including when the wrong cell has the same value.

## 2026-12-16: distinguish iterator receivers from results

With `Object.prototype[Symbol.iterator] = [].values`, spreading `1`
succeeds and produces an empty array. [Array.prototype.values](https://tc39.es/ecma262/#sec-array.prototype.values)
applies `ToObject` to its receiver. The evaluator used to require an
object as it does for the iterator result. This invented a catchable
TypeError and [certified a normal exit](https://app.buildbuddy.io/invocation/c3bd16eb-cb56-4b50-ab7d-0354d43acb29)
when the real program threw after a successful spread.
[Saved calls and implicit iteration](https://github.com/agentydragon/ducktape/pull/25206)
now share the receiver check. Unmodeled boxing stops certification.

Before skipping a method call, check its live identity. Array iteration,
string snapshots and `super(...arguments)` share
[`checkOwnDataMethod`](../EsmSplit/CoreJS/Runtime/Object/Properties.lean).
The [frame proof](../EsmSplit/CoreJS/Request/Property.lean) applies to
any reachable prototype, property key and expected method. The
[forwarding control](https://app.buildbuddy.io/invocation/54652328-6a04-4017-bc87-b7cf10497297)
passes 42 to the base constructor. When a replacement `next` throws,
the shortcut must stop before forwarding the arguments.

## 2026-12-16: consuming an iterable without callbacks

The [yaml trial](https://app.buildbuddy.io/invocation/f6c8c8bd-658c-45ea-a250-188ae91c2af4)
stopped at a string passed to the [Set constructor](https://tc39.es/ecma262/#sec-set-iterable).
The [reduced case](https://app.buildbuddy.io/invocation/1a431e1b-326c-4e46-aa84-c67c1eeb0f1e)
was `new Set("aab")`. The array path already accepted a dense array
of the same elements.

After checking the adder, [readStringIterator](../EsmSplit/CoreJS/Runtime/ECMAScript/String/Iterator.lean)
checks the live iterator method and the cached `next` method. It can
then take a snapshot by code point: native Set insertion of strings
runs no callbacks between steps. [Differential tests](https://app.buildbuddy.io/invocation/edd28452-dcbe-44ee-a61c-f5698bab5851)
cover lone surrogates, astral characters and method replacement. Recheck
the exit path before applying this shortcut elsewhere. For example,
Map rejects a string entry and must perform
[IteratorClose](https://tc39.es/ecma262/#sec-iteratorclose), which can
call user code.

## 2026-12-16: private names across modules

The [Zod selectors](../integration/library_splits/zod/MULTIFILE_LAYOUT.md)
keep the public `parse.validateAsync` spelling and name the private
schema helper `validateStandardAsync`. Both files originally used
`validateAsync`. Separate [Module Environment Records](https://tc39.es/ecma262/#sec-module-environment-records)
allow this. Importing both into one scope requires distinct local names.

In a [small reproduction](https://app.buildbuddy.io/invocation/93db6c4a-dcb6-4449-a4b1-fbec38f5e3d2),
two private functions in separate outputs still failed the duplicate
name check. Distinct aliases or disabling renames preserved the result.
The printer and reader share one table per input chunk.
[`Renames.Separated.restore_display`](Operations/Rename.lean) uses
injectivity to recover the original binding from a printed identifier.
Dropping the duplicate check would lose that inverse.

For private names, index the inverse by the final owner and check all
uses there, including nested scopes. Keep the existing capture and
opaque-code checks. For cross-module references, check both ends of
each generated import, preserve public keys and account for observable
function names. Test a nested parameter that would capture a renamed
reference even though the module's own declarations are distinct.

## 2026-12-15: follow the imports from the entry

- **Read the whole refusal.** Matching `var local;` on the minified
  Zod entry [found five bindings](https://app.buildbuddy.io/invocation/89c3ce67-221a-4d9d-af5c-b39522895c7d).
  The test used to print only the first rejection reason. The
  [shared runner](../integration/library_splits/operations_ladder/replay.mjs)
  prints the CLI's `selectorFailure` rows. Check the other selectors
  before retrying. Anchor a temporary on the initializer that uses it.
- **Which imports matter?** On the 34-function Zod layout, removing
  only `chunk_imports` [preserved startup and the consumer](https://app.buildbuddy.io/invocation/83ec4030-c5b1-4ea6-bf18-35a2a2cd6727).
  [Keeping only import_order](https://app.buildbuddy.io/invocation/9af0321b-177a-4754-94b3-deb0bdd17d9d)
  put the body before the registrations. [Inferring external's imports](https://app.buildbuddy.io/invocation/5cffcbab-0db9-49e8-83ba-258f5ea31cbd)
  put its registration before the root's. Recheck both orders as
  initializers move out of the body.
- **Zod.** A selector based on the last getter matched two namespaces.
  Use the root's `z: () => external` relationship to bind both receivers.
  Selecting the calls by receiver then recovers the two registrations.
  The [emitted graph](https://app.buildbuddy.io/invocation/a3623ce9-f473-4617-9d51-3aaa8f62da46)
  enters through `body`, then visits `v4/classic/external`, whose side-effect
  import lets `index` finish first. The getters read their targets later.
  [Certified startup and the consumer](https://app.buildbuddy.io/invocation/ed851ce0-32bb-4677-ac33-58c7cbe95ac2)
  passed on the complete minified entry. The catchall gives no evidence
  of where the remaining implementations belong.
- **Two order constraints.** Grouping the early registrations in one
  module put the error setup [before registration](https://app.buildbuddy.io/invocation/2f0c8adb-aa17-41c9-822a-ac3134b8dddf).
  Changing the imports put it [after later initializers](https://app.buildbuddy.io/invocation/34fe8f96-c0b8-4ec9-9188-97a8a4a1129c).
  Visit the error module from the body and have it request its
  prerequisites. Check the order in which modules finish. Keep
  `defineLazyInternal` with the mutable cells it writes: an imported
  binding is read-only even when the exporter can assign it.
- **Lodash.** The [reduced call](https://app.buildbuddy.io/invocation/0718bb2d-8a1f-4513-8a5a-71735ddf826f)
  is `Function.prototype.toString.call(Object.prototype.hasOwnProperty)`.
  The receiver is a built-in. [Function.prototype.toString](https://tc39.es/ecma262/#sec-function.prototype.tostring)
  leaves the native text implementation-defined. Evidence tying a user
  closure to its source range cannot supply this observation. Keep
  native text tied to the selected deployment and receiver identity.

## 2026-12-15: which proof does the CLI use?

- [ReportSink.check](Operations/Main.lean) passes the normal reference
  certificate and the final layout's `all-outcomes` proof into
  [checkStartup](Operations/StartupTransfer.lean). The transfer compares
  machine results before the job drain, then carries that equality
  through the queued work. The schedule alone does not imply completion.
- For reordered units, `transferUnits` first tries a prefix proof via
  [SuspendExchange.checkPrefix](Operations/SuspendExchange.lean).
  Failing that, `reachedFrom` calls
  [MachineExchange.checkSchedule?](Operations/MachineExchange.lean).
  It checks each conditional exchange in the state reached by the
  current prefix and composes the results. The CLI infers the effects;
  [explicit summary rows](Operations/EffectBridgeTest.lean) exercise a
  separate test interface. If both schedule routes fail, `beforeTransfer`
  requires both runs to stay in the shared synchronous fragment.
- **Test the claim the proof needs.** In the
  [array test](machine_exchange_test.mjs), a suspended reader resumes to
  42 after an independent exchange. Changing `[seed]` to `[a]` reads the
  crossed binding and blocks the exchange. For a
  [retained reader](https://app.buildbuddy.io/invocation/8f831ff8-673f-40bc-8d02-c821f3f835e0),
  redirecting the capture can leave the result at 42. Check the linked
  cell and call the reader after a write.
- **Check compatible assumptions at composition.** A
  [negative presence claim](https://github.com/agentydragon/ducktape/pull/25166)
  could coexist with a callable method in the initial world. The shared
  check rejects a recorded value other than `undefined` for an absent
  property. Neither an unanswered read nor `undefined` proves absence.

## 2026-12-15: find the shared operation

- A [Math replacement](https://github.com/agentydragon/ducktape/pull/25153)
  exercises the point at which a call captures its callee. The same
  [CLI controls](https://app.buildbuddy.io/invocation/9a9a261c-a363-4657-b8df-459304d430ea)
  apply to direct calls, methods and constructors. The evaluator's
  [writable global laws](../EsmSplit/CoreJS/WritableGlobal.lean) need a
  data descriptor and a saved cell. Only initial realm facts need the
  built-in catalog. These are evaluator lemmas; the CLI runs the machine.
- Reentry can separate a decision from its application. In a
  [Reflect.set comparison](https://app.buildbuddy.io/invocation/0fc0b4b3-98a5-4de5-9516-39380ca9bb2d),
  a getter for the Proxy's `defineProperty` trap deleted an existing
  property. [OrdinarySetWithOwnDescriptor](https://tc39.es/ecma262/#sec-ordinarysetwithowndescriptor)
  had already chosen a value-only descriptor. Repeating that decision
  after the deletion made the recreated property writable. A second
  write succeeded in CoreJS and failed in Node. Preserve the descriptor
  across the getter, then validate it against the current target.

## 2026-12-15: check the origin of the claim

- **Placement can be wrong even when the consumer succeeds.** In a
  [strict CLI probe](https://app.buildbuddy.io/invocation/5c606e0c-2e28-4de4-9d21-b686c17ef09f),
  `const a=5; const b=9,c=()=>a; export const result=b+c(5);` returned
  14 on both sides. An anonymous statement selector matched the reference
  to `a` in the packed declaration. It silently selected `b`, the first
  unit, even though a different owner claimed `c`. Coverage and readback
  preserved that wrong selection. Check the final matched source node
  before projecting its ordinal. Even a wildcard can match a declaration.
  Use binding selectors for declarators. Preserve a whole control statement
  with a nested `var` as a possible [anonymous statement](../../docs/selectors.md#anonymous-side-effect-statements).
- **Carry routing through resolution.** [Catchall routing](https://github.com/agentydragon/ducktape/pull/25142)
  checks the residual units. A [test caller](https://app.buildbuddy.io/invocation/4726bcb9-167d-479f-b529-e043ef0e44f5)
  could omit an optional policy argument and thereby skip the check.
  [Bind the policy to the selector receipt](https://github.com/agentydragon/ducktape/pull/25151)
  and require the production checker to consume that value.
- **Audit clients as well as producers.** [Preview reporting](https://github.com/agentydragon/ducktape/pull/25141)
  exposed an [editor fixture](../integration/excalidraw/editor_init_runner_certificate_test.mjs)
  requesting placement only while asserting a certificate. The same
  fixture [passed in strict mode](https://app.buildbuddy.io/invocation/d8869c23-5f02-416a-a7b1-967299c15892)
  with the event registration and random input observations intact.
  Omitting the promise about `require` now fails at the reference read.
  [Removed the unused log route](https://github.com/agentydragon/ducktape/pull/25144).

## 2026-12-15: publication and proof boundaries

Audit baseline: [080e1c3341](https://github.com/agentydragon/ducktape/commit/080e1c33415d3b626b194b216ef97f11385e9787).

- **Production.** In [Main](Operations/Main.lean), both the operation log
  and the authored route check the final graph. `ReportSink.check` requires
  a normal [source run](Operations/Reference.lean), the final layout's
  [all-outcomes proof](../EsmSplit/CoreJS/ThrowEquivalent.lean) and
  [startup transfer](Operations/StartupTransfer.lean). Matching unknown
  outcomes alone cannot supply the first premise. File publication checks
  the staged decode. With `--keep-going`, inspect the retained operations:
  exit 2 covers a subset. [Gate tests](https://app.buildbuddy.io/invocation/34153410-3274-469c-a15f-356a82485a7c).
- **Reporting gap.** A [deployment replay](https://app.buildbuddy.io/invocation/6abd403b-64eb-4d15-8077-4e2fccba63d4)
  with `--placement-only` could report `candidateCertifiedNormal` for an
  `up-to-stop` layout that strict publication rejected. One concrete
  replay can finish normally even when the stronger claim fails. Reserve
  the certificate field for strict publication. Make preview and certified
  results distinct types so a reporter cannot confuse them.
- **Reachability.** [MachineStartup](Operations/MachineStartup.lean) and
  [OrderedPublication](Operations/OrderedPublication.lean) have test clients.
  Do not count a theorem there as a CLI feature without tracing its use
  through the publication decision. Remove the unused private `checkLog`
  and `applyOperations` path in Main after checking its callers.
- **Composition.** [Array exchange](https://github.com/agentydragon/ducktape/pull/25121)
  checks one successful order at the reached prefix and derives the other
  from region isolation. The continuation resumes to 42. Reading the first
  array while initializing the second blocks the move. Share allocation
  proofs across dense and sparse arrays. Keep the synchronous fallback for
  cases the machine cannot yet transfer. Different fuel accounts need a
  bridge, not an assumption that two counters agree.

## 2026-12-15: authoring and recovery

- The [Zod trial](https://app.buildbuddy.io/invocation/2ea0f2d2-d250-45cf-beb3-0b0a98eaa75d)
  resolved 13 additional declarations. The [three utility helpers](https://github.com/agentydragon/ducktape/pull/25136)
  passed separately. The executable order remained a distinct obstacle.
  In a [small example](https://app.buildbuddy.io/invocation/5f8b8826-ce0a-48b9-ab38-19a169e54c06)
  a lazy getter can refer to a later binding. Requesting the private body
  first preserves registration order; requesting the registration module
  first exposes an early read. Test order by changing only the request list.
- [Catchall control](https://app.buildbuddy.io/invocation/5d1546b1-62f4-45c0-bbcd-9202cb664f4b):
  Lean parsed the policy but routed unclaimed code to the entry. Matching
  the set of owner names is too weak: for `const a=1,b=2,c=3`, pinning
  only `a` to A should produce A,R,R. An incorrect A,A,R has the same
  owner set. Prove membership by split ordinal before exclusions and retries.

## 2026-12-15: JavaScript model audit

These are coverage gaps found in small comparisons with native JavaScript,
not evidence of wrong normal results. [Model checks](https://app.buildbuddy.io/invocation/84d999bb-46bc-47f2-bcb8-f9b1b715baf6).
Use the ECMA-262 abstract operation as the unit of reuse. Each new rule
needs a native comparison, a nearby adverse case and a production caller.

- [RegExpExec](https://tc39.es/ecma262/#sec-regexpexec): for `/a+/g`
  starting at index 1 in `"aaa"`, `exec` advances to 3 while the Boolean
  matcher for `test` stops. Share dispatch and the intrinsic transition
  for supported patterns. Preserve replaced methods and observable writes.
- [PromiseResolve](https://tc39.es/ecma262/#sec-promise-resolve):
  assigning `p.constructor = Promise` can leave `Promise.resolve(p)`
  supported but stop `await p`. Share the observable constructor lookup
  and identity test. Keep internal await reactions distinct from invoking
  a user-visible `then` property. Test getters, throws and FIFO order.
- [ArraySetLength](https://tc39.es/ecma262/#sec-arraysetlength):
  shrinking past a non-configurable index can delete a higher element
  before failing. Preserve those partial effects across assignment,
  property definition and reflection. Reject unsupported cases until
  the common operation accounts for them.
