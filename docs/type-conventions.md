# Type and performance conventions (P5)

> Status: P5 complete (2026-12-03).  Implements invariant I7 of
> [`native-architecture.md`](native-architecture.md) — domain types, boundary
> checks, public `ftype`s, typed hot loops, and a benchmark that can fail — for
> the pilot modules (`native/host` event dispatch, `native/session` append/seq)
> and the remainder (`native/tools`, `native/llm`, session log readers, JSONL
> event encoding, seq ranges).
>
> The benchmark is [`tools/bench-native.lisp`](../tools/bench-native.lisp); the
> numbers and method are in §7 and in [`bench-baseline.md`](bench-baseline.md) §6.
> It runs after the wire-fixture replay in `tools/ci-test.sh` (the image gate runs last);
the budgets are per case and
> configurable, and the four cases this tranche improved are budgeted below their
> pre-tranche medians so a revert fails the gate.
>
> This file is normative for new P5 work.  A declaration that does not follow it
> is a review comment, not a style preference.

## 1. Three layers, three jobs

| Layer | Tool | Job | Where it belongs |
|---|---|---|---|
| Domain type | `deftype` | Name a shape the domain talks about | The package that **owns** the concept |
| Boundary check | `check-type` | Refuse a caller value that has no documented behavior | Public entry points only |
| Signature | `declaim (ftype ...)` | Tell the compiler what the public function promises | The file that defines the function |
| Hot loop | `(declare (optimize (speed 3) (safety 1)))` + `(type ...)` | Remove checked-generic overhead in a measured loop | The measured loop only |

They are not interchangeable.  A `deftype` is documentation the compiler can use;
an `ftype` is a contract the call site can use; a `check-type` is a runtime
refusal.  Adding all three blindly costs performance and changes error behavior,
which is why the rules below say where each one is allowed.

## 2. Domain types

A domain type is named after the concept, not after a representation.  It is
declared exactly once, in the owning package, and exported.

| Type | Owner | Definition | Status |
|---|---|---|---|
| `event` | `eikonal.harness.native.session` | `(or session-event list)` — typed object or wire plist | **P5 pilot** |
| `event-seq` | `eikonal.harness.native.session` | `(integer 0 9007199254740991)` | **P5 pilot** |
| `session-id` | `eikonal.harness.native.session` | `string` | **P5 pilot** |
| `json-value` | `eikonal.harness.util.values` | `(satisfies is-json-value)`, recursive via a predicate | already existed; imported by session |
| `tool-call` | `eikonal.harness.native.tools` | `(or execution list)` — typed execution or wire call plist | **P5 remainder** |
| `message` | `eikonal.harness.native.llm` | `(or typed-message list)` — typed message or wire plist | **P5 remainder** |
| `event-name` | `eikonal.harness.native.host` | `(or symbol string)` | **P5 pilot** |
| `event-listener` | `eikonal.harness.native.host` | `(or function symbol)` | **P5 pilot** |

Rules:

1. **One definition.**  `json-value` already lives in
   `eikonal.harness.util.values` next to `is-json-value` and
   `snapshot-json-value`.  `native/session` imports it; it does **not** declare a
   second, weaker `(or null number string ...)` spelling.  A consumer package
   imports an owner's domain type the same way it imports a function.
2. **Name the domain concept.** `event` is the union of the typed object and the
   wire plist because both are one domain value to a session log.  `event-seq` is
   the non-negative log position; a function that accepts any integer position and
   clamps it (for example `SESSION-EVENTS`) must say `integer`, not `event-seq`.
3. **Recursive shapes use `satisfies`.** A `deftype` body that expands to itself
   does not terminate in every implementation, so a recursive JSON shape is a
   predicate, not a structural type.  `json-value` is the documented exception;
   its docstring says it costs a full walk and belongs in declarations, not in a
   hot path.
4. **A class type is a domain type when the object *is* the domain.**  A `deftype`
   that is only `(or` of a class and its wire form is fine; a `deftype` that
   restates an implementation detail (`(vector t 7)`, an internal struct) is not.
   The domain type cannot share the class's name: SBCL permits a `deftype` over
   a class name but then warns when a subclass is redefined and can no longer
   find the specializer type, so `native/llm`'s class is `typed-message` and
   `message` is the union — exactly the `session-event`/`event` split in
   `native/session`.  `native/tools` keeps the class name `execution` and names
   the union `tool-call`, the concept the pipeline and the observer boundary both
   carry.
5. **Export it.** A domain type a consumer may use in its own `ftype` must be
   external in the owning package.  `event`, `event-seq`, `session-id`,
   `event-name`, and `event-listener` are exported for that reason; so are
   `tool-call` and `message`, and `native/session-persistence-jsonl` imports
   `event` for `EVENT-LINE`'s declaration.

## 3. Boundary `check-type`

Add `check-type` when **all** of these hold:

- the function is a public entry point (exported, or called from another module);
- the argument is caller-controlled data whose wrong type has no documented
  behavior;
- the honest failure is a `type-error` (not a domain condition the module already
  documents).

Do not add `check-type` when the module already promises a domain error for a bad
value.  `SESSION-SEQ` signals `INVALID-LOG-POSITION-ERROR` for `-1`; that condition
is the documented answer and a `check-type` would replace it with `TYPE-ERROR`.
Do not add it to a pure accessor on a hot path; see the exception below.

Pilot declarations:

| Function | Checks |
|---|---|
| `events-listeners`, `events-add-hook`, `events-remove-hook`, `events-dispatch`, `events-emit`, `events-clear` | bus is `event-bus`; name is `event-name`; listener is `event-listener` |
| `session-append` | session is `session`; `type-or-event` is `(or session-event symbol string)` |
| `session-at` | session is `session` (its position is `integer`: `-1` answers NIL and the seeded path relies on it) |
| `session-id` | session is `session` |
| `session-create`, `session-from-restore` | id is `session-id`; restore's `event-state` is `(member :detached :shared-frozen)` |
| `tool-runtime-get`, `tool-runtime-executable`, `resolve-execution` | registry is `tool-runtime-service`; name is `string` |
| `execution-from-plist`, `execution-to-plist` | value/execution is `tool-call` |
| `decode-message`, `freeze-message` | value/message is `message` |

**Documented exception.**  `SESSION-NEXT-SEQ` has an `ftype` but no `check-type`.
It is on `SESSION-APPEND`'s hot path and only reads a fill pointer; a check
measured **7.3 → 12.1 ns per call**, a 66% tax on the whole call.  Every caller
reaches it through a boundary that already admitted the session.  The exception is
allowed only with a benchmark number and a note at the definition, which is there.

**Three more omissions, each for a stated reason.**

- `ENCODE-MESSAGE` is a generic with a compatibility method that passes a
  non-message value through untouched (the inbox and the request waterfall splice
  context plists at the same point), so a `check-type` would change that
  documented pass-through.  `DECODE-MESSAGE`, the wire-to-object boundary, is
  checked instead; the check costs about **4.6 ns per conversion**, the
  `message-conversion` case's 0.0873 → 0.0919 µs in §7.
- `ENCODE-SEQ-RANGES` / `DECODE-SEQ-RANGES` already promise
  `SEQ-RANGES-*-ERROR` for a malformed stored array, so a boundary `check-type`
  would replace a domain condition with `TYPE-ERROR`.
- `EVENT-LINE` hands its argument to the format catalog, whose encoder already
  refuses an event it cannot encode with its own `SESSION-FORMAT-ERROR`; the
  `ftype` states the contract without changing that error.

`check-type` may change the error a *previously undefined* call reports.  That is
the point, and it is why step 3 of a patch that adds one runs the affected suites
before the rest of the work.  Any test that documents the old condition is a
signal that the check belongs somewhere else.

## 4. `ftype`

Declare `ftype` on the **plain functions** of a public API.  Place the declaration
after the class/type it mentions is defined (usually near the function, but after
any `defgeneric` it belongs to).

Pilot declarations:

- `native/host/src/events.lisp`: `event-key`, `events-listeners`,
  `events-add-hook`, `events-remove-hook`, `events-dispatch`, `events-emit`,
  `events-clear`.
- `native/session/src/index.lisp`: `session-p`, `session-id`,
  `session-next-seq`, `session-at`, `session-own-events`, `session-is-own-seq`,
  `%log-push`, `session-append`.
- `native/session/src/types.lisp`: `%safe-integer-p`, `%vector-push-extending`,
  `session-seq`, `session-log-offset`.
- `native/session/src/event.lisp`: `decode-event`.
- `native/session/src/index.lisp` (remainder): `session-events` (its
  `&OPTIONAL`-plus-`&KEY` lambda list is one declaration, not two),
  `session-create`, `session-from-restore`.
- `native/session/src/seq-ranges.lisp`: `%strictly-increasing-p`,
  `encode-seq-ranges`, `%stored-seq`, `decode-seq-ranges`.
- `native/session-persistence-jsonl/src/format.lisp`: `event-line`,
  `event-lines`.
- `native/tools/src/execution.lisp`: `execution-from-plist`,
  `execution-to-plist`.
- `native/tools/src/registry.lisp`: `tool-runtime-get`,
  `tool-runtime-executable`, `resolve-execution`.
- `native/llm/src/typed-message.lisp`: `message-p`, `decode-message`,
  `make-user-message`, `make-developer-message`,
  `make-assistant-message`, `make-system-message`, `make-tool-result-message`.
- `native/llm/src/message.lisp`: `freeze-message`, `create-message`,
  `create-tool-message`, `create-developer-message`, `create-user-message`,
  `create-assistant-message`, `create-system-message`,
  `create-tool-result-message`.

Rules:

1. **A generic function's `ftype` describes the generic's lambda list, not the
   union of its methods.**  SBCL derives `(function (t) *)` for a generic whose
   methods disagree, and a narrower proclamation is a style warning that the
   project warning gate reports.  The event accessors therefore keep
   `(declare (type session-event event))` in their hot methods instead of an
   `ftype`.  Do not "fix" that by widening the methods.  `ENCODE-MESSAGE` is the
   same case: its pass-through method admits any value, so the generic keeps its
   derived `(FUNCTION (T) *)` and the typed method is the contract.
2. **State the values list the way SBCL normalizes it.**  `decode-event`'s
   declaration is `(values &optional session-event &rest t)`, not
   `(values session-event &optional)`; the two spellings are the same type and
   only the first stops the recompile style warning.
3. **A result type must not contradict the derived type.**  If the body ends in
   `funcall`, SBCL derives `*`; either put a guarded `(the ...)` in the body (as
   `decode-event` does) or leave the result unstated.
4. **Inline only with a measurement.**  `event-key`, `%safe-integer-p`,
   `%vector-push-extending`, `session-id`, and `session-next-seq` are declared
   inline because they are called per dispatch/append.  `declaim` comes before the
   definition; callers compiled in other files see the declaration through the
   normal compilation order.

## 5. Hot loops

Use, only in a loop or function the benchmark actually prices:

```lisp
(declare (optimize (speed 3) (safety 1))
         (type event-bus bus)
         (type event-name name))
```

Never `(safety 0)`: the port's error contract outranks the last few percent, and
`safety 1` still runs `check-type` and bounds checks.  Do not use
`sb-ext:truly-the` unless a guard the compiler cannot see has already established
the type, and document the guard.  Prefer a type declaration over a cast.

Pilot hot functions and their declarations:

| File | Function | Optimize | What was fixed, and why |
|---|---|---|---|
| `native/host/src/events.lisp` | `event-key` | speed 3 / safety 1 | inlined; called 2–3× per dispatch |
| | `%listeners`, `%map-hooks` | speed 3 / safety 1 | typed bus/key; no per-dispatch list in emit |
| | `%internal-event-p`, `%admitted-listeners` | speed 3 / safety 1 | key reused instead of re-interned |
| | `events-dispatch`, `events-emit` | speed 3 / safety 1 | key normalized once per dispatch |
| `native/session/src/types.lisp` | `%vector-push-extending`, `%safe-integer-p` | speed 3 / safety 1 | log growth and seq admission |
| `native/session/src/index.lisp` | `session-id`, `session-next-seq`, `%log-push`, `session-at`, `session-append` | speed 3 / safety 1 | append path; seq and log push inlined |
| `native/session/src/event.lisp` | `decode-event`, `encode-event`, `encode-event-data` | speed 3 / safety 1 | codec receiver typed |

**Explicit fixes are part of the tranche, but only after a profile says so.**
Measured (`sb-sprof`, see §7) and applied:

1. **`events-emit` walks the hook list in place.**  `context-emit` used to call
   `events-dispatch`, which `mapcar`s one cons per listener so the `dolist` can
   consume it.  At 100 listeners that allocation was the dispatch.  To keep the
   snapshot semantics without the copy, `events-add-hook` now **appends instead of
   `nconc`ing**, so a published hook list is never mutated; `events-emit` walks it
   directly.  `events-dispatch` is unchanged and still answers a list for callers
   that run the listeners themselves.
2. **`%tree-has-message-p` starts its visited set as a list** and only allocates a
   hash table after 64 distinct containers.  A typical event payload has a handful,
   so the common append no longer pays for the cycle-safe uncommon one.
3. **The append subject is a thunk.**  `validate-session-event-data` used to be
   handed a freshly `format`ted `"session event X at seq N"` on every append, used
   only by an error message.  It now accepts a string or a thunk and calls
   `%subject-text` when a condition is signalled; the message text is unchanged.
4. **`tool-runtime-get` computes only the visible alist.**  The P5 profile of
   the 100-tool scoped lookup put 91.3% of the call inside `view`, and most of
   that was the `restrictable-names` `equal` hash table (`puthash`/`sxhash`/
   `grow-hash-table`), the `known-names` list, and the conditions-alist merge —
   three facts a lookup never reads.  The visible half moved to
   `%visible-entries`, which `view` and `tool-runtime-get` share; `view` still
   builds the other facts for restriction and prompt-order checks.  The same
   patch stops `tool-runtime-executable` and `tool-runtime-resolve` building
   `view` twice per call.  No `optimize` declaration was added: this was a
   computed-facts fix, measured at 8.87 → 2.06 µs (`tool-lookup`) and
   13.44 → 6.05 µs (`tool-runtime-get`).
5. **No snapshot of empty surface metadata.**  `session-append` used to call
   `snapshot-json-value` on a NIL metadata plist, allocating a visited table to
   walk NIL.  The answer is `(values nil t)` by definition.

Anything not on that list was a type declaration, not a rewrite.  If a rewrite
changes a return value, an error, or ordering, it is not a P5 type change; it needs
its own slice and tests.

## 6. What a P5 patch must carry

1. Domain type declarations in the owning package (and export if a consumer needs
   it).
2. `check-type`s on the public entry points, or a note saying why one is omitted.
3. `ftype`s on the plain public functions.
4. `optimize` + `type` declarations only in the measured functions.
5. The benchmark run before and after, quoted in the patch description.
6. `HOME=/home/crf ./run-tests.sh <affected systems>` green, then the full gate.

## 7. Method and P5 numbers

### Method

`tools/bench-native.lisp` is a wall-clock benchmark, not a sampler:

- one warmup call per case;
- a doubling probe until the real-time clock sees at least 10 ms, which sizes the
  timed run to `*target-seconds*` (0.5 s);
- a **full GC before each timed run**, so an append case cannot absorb a nursery
  collection it did not pay for in the probe;
- **three independent runs from a fresh fixture**, reporting every run and the
  **median**;
- one `RESULT` line per case with median/min/max and the budget.

`sb-sprof` was used for attribution, not for the gate: at 10–50 µs sample
resolution it cannot price a 0.16 µs dispatch.  The commands used:

```lisp
(require :sb-sprof)
(sb-sprof:with-profiling (:max-samples 8000 :report :flat
                          :loop nil :sample-interval 0.0001)
  (work 300000))
```

The two profiles found `mapcar` in `%listeners` (dispatch) and
`%tree-has-message-p`'s hash table plus the eager subject `format` (append).

### Before/after

Same machine, same SBCL (2.6.0.debian), same fasl cache policy, same script and
budgets.  "Before" is pristine `HEAD` extracted with `git archive`; "after" is the
P5 working tree.  Each cell is the median of the three run medians; the full logs
are `_p5-baseline-final*.log` and `_p5-after-final-*.log`.

| Case | Before (µs/op) | After (µs/op) | Delta | Budget |
|---|---:|---:|---:|---:|
| `event-dispatch-1` | 0.1669 | 0.1631 | −2.3% | 0.22 |
| `event-dispatch-10` | 0.2306 | 0.2205 | −4.4% | 0.28 |
| `event-dispatch-100` | 0.8570 | 0.6573 | **−23.3%** | 0.84 |
| `session-append+seq` | 2.4216 | 1.6252 | **−32.9%** | 2.35 |
| `tool-lookup` (untouched control) | 8.8330 | 8.8069 | −0.3% (noise) | 11.2 |
| `jsonl-encode` (untouched control) | 3.5365 | 3.5705 | +1.0% (noise) | 4.5 |

The two control cases are in the suite on purpose: they should not move, and the
≤1% they did move is the noise band of this method at 0.5 s.  The two improved
cases are budgeted **below their before median**, so reverting the improvement
fails the gate: all three pristine `HEAD` runs print
`BENCH-FAILED over-budget=event-dispatch-100,session-append+seq` (the fastest
pristine medians were 0.8524 against a 0.84 budget and 2.4033 against 2.35).

`session-next-seq` is not a separate case: it is a 7 ns accessor on which the
boundary type check cost about 5 ns — more than the work it does — and the seq
assignment is already inside `session-append+seq`.  Its typing note is in §3.

Budgets are per case and configurable:

```sh
BENCH_BUDGET_SCALE=2.0 sbcl --non-interactive --load tools/bench-native.lisp
BENCH_BUDGETS="session-append+seq=3.0;tool-lookup=4.0" \
  sbcl --non-interactive --load tools/bench-native.lisp
```

### P5 remainder (2026-12-03)

The same harness now carries nine cases; the three new ones cover the typed
`tool-call`, the typed `message`, and the scoped registry lookup the remainder
fixed.  "Before" is again pristine `HEAD` (`git archive HEAD` into
`../p5b-before`, with the new script copied in so both sides run the same
cases); "after" is the working tree.  Each invocation prints one median per
case, and the table below is the median of three invocations.  Logs:
`_p5b-before-{1,2,3}.log` and `_p5b-after-{1,2,3}.log`; profiles:
`_p5b-profile-head.log` and `_p5b-profile-after.log`.

| Case | Before (µs/op) | After (µs/op) | Delta | Budget |
|---|---:|---:|---:|---:|
| `event-dispatch-1` | 0.1597 | 0.1622 | +1.6% (noise) | 0.22 |
| `event-dispatch-10` | 0.2183 | 0.2166 | −0.8% (noise) | 0.28 |
| `event-dispatch-100` | 0.6560 | 0.6560 | 0.0% | 0.84 |
| `session-append+seq` | 1.6667 | 1.6420 | −1.5% | 2.35 |
| `tool-lookup` | 8.8749 | 2.0642 | **−76.7%** | 2.9 |
| `tool-runtime-get` | 13.4417 | 6.0509 | **−55.0%** | 8.5 |
| `jsonl-encode` (control) | 3.6142 | 3.5885 | −0.7% (noise) | 4.5 |
| `tool-call-conversion` (new) | 0.5876 | 0.5938 | +1.1% (noise) | 3.0 |
| `message-conversion` (new) | 0.0873 | 0.0919 | +5.3% (check-type) | 2.0 |

`jsonl-encode` stays the untouched control.  `tool-lookup` is no longer one: it
is the global half of the lookup fix, and the new `tool-runtime-get` case is the
scoped half (100 global tools plus a child scope that shadows one name).  Both
improved cases are budgeted **below their before median**, so a revert now
fails with `BENCH-FAILED over-budget=tool-lookup,tool-runtime-get`.
`tool-call-conversion` and `message-conversion` sit inside the noise band; the
latter's +4.6 ns is the `DECODE-MESSAGE` boundary `check-type` (§3), measured
rather than assumed.

### Profile attribution

The profiles are `sb-sprof:with-profiling` (`:report :flat :loop nil
:sample-interval 0.0001`) over 300,000 scoped `tool-runtime-get` calls, 2,000,000
message round trips, and 1,000,000 tool-call conversions, run once against
`HEAD` and once against the working tree.

**`tool-runtime-get` (100 global tools + one scoped layer).**  On `HEAD`, 91.3%
of the call's total samples are inside `VIEW`.  The largest self/total entries are
the `restrictable-names` `equal` hash table — `puthash/equal` 44.7%,
`grow-hash-table` 17.6%, `%sxhash-string/truncating` 5.8%, `insert-at` 24.0% —
plus the `known-names` `push`/`nreverse`, the conditions
alist merge (`%alist-set`), and the per-name restriction check (`every` →
`%map-for-effect-arity-1` 13.1%, `%layer-admits-p` 6.8%).  A lookup reads none of
those facts.  After the split, `%visible-entries` accounts for 90.9% of the call
and the hash-table construction is gone; the remaining cost is the shadow merge
into the visible alist (`%alist-set` 38.7% total, `%assoc-test` 46.2%,
`string=` 19.5%) and the restriction check (`%map-for-effect-arity-1` 25.1%).

**`message-conversion`.**  Both sides are dominated by `DECODE-MESSAGE`
(71.9% total on `HEAD`, 72.7% after): seven linear `%message-field` pair walks
(33.8% self) and one `make-instance` (PCL constructor lookup plus `ensure-cached-ctor`
about a quarter of the call).  `ENCODE-MESSAGE` on a decoded object answers the
stored source plist, so it is two samples in a 175-sample profile.  No fix was
applied: at 0.087 µs the whole case is one allocation and seven scans, and the only
change is the deliberate boundary check.

**`tool-call-conversion`.**  Unchanged and dominated by `EXECUTION-FROM-PLIST`'s
fourteen `JSON-OBJECT-FIELD` reads: 72.7% total, with `equal` at 53.0% of
samples, each read walking the fourteen-member plist.  A one-pass reader would
remove most of it, but the conversion is an observer-boundary path, not a
measured production hot loop, so the tranche records the attribution and leaves
the fix for a slice with a caller that needs it.

## 8. Remaining P5 checklist

- [x] Convention (this file).
- [x] `tools/bench-native.lisp`: ten cases, three-run median, per-case budgets,
      non-zero exit on an over-budget median; it runs in `tools/ci-test.sh` after
      wire fixtures and before the image gate.
- [x] `native/host` event dispatch typed; measured fix (`events-emit`, persistent
      hook lists).
- [x] `native/session` append/seq typed; three measured fixes.
- [x] `tool-call` domain type in `native/tools` (`(or execution list)`), `ftype`s
      and boundary checks on `tool-runtime-get` / `tool-runtime-executable` /
      `resolve-execution` / `execution-from-plist` / `execution-to-plist`; the
      measured fix split `view` into `%visible-entries` and made a lookup compute
      only what it reads (−76.7% / −55.0%).
- [x] `message` domain type in `native/llm` (`(or typed-message list)`; the class
      was renamed from `message` to `typed-message` so the type name can name the
      union), with `ftype`s on `decode-message`, the `make-*` constructors,
      `freeze-message`, and the `create-*` constructors.  `encode-message` is a
      generic with a pass-through method, so it carries no `ftype` (§4 rule 1).
- [x] `ftype`s in the two pilot modules themselves: `session-events` (its
      `&OPTIONAL`-plus-`&KEY` lambda list now carries one declaration instead of
      none), `session-create`, `session-from-restore`.
- [x] JSONL event encoding: `ftype`s on `event-line` / `event-lines`, with the
      `EVENT` domain type imported from `native/session`; `seq-ranges` typed
      (`encode-seq-ranges`, `decode-seq-ranges`, and the two helpers).
- [x] Before/after recorded for all ten cases; the untouched control
      (`jsonl-encode`) is inside the noise band.
- [x] `sb-sprof` re-run on the tool and LLM slices; attribution and the one
      applied fix are in §7.
- [x] `tools/audit-native.py`'s I7 counter counts the cases: 13 total
      (3 P0 + 10 P5), verified with `python3 tools/audit-native.py`.  The tenth
      P5 case is `event-decode` (added 2026-12-09 with the one-pass decoder).
- [x] Boundary tests and the full gate: affected suites green, `CI-TESTS-OK`,
      `check-warnings` project=0, ASD coverage and umbrellas unchanged.
- [x] **One deferred item resolved, one still deferred.**  (2) `EXECUTION-FROM-PLIST`
      was rewritten as one pass over the plist (2026-12-09); the bench case
      `tool-call-conversion` fell from 0.3011 to 0.1947 µs median (−35.3%), and
      all tool tests stay green.  The `tool-call` boundary readers are unchanged.
      (1) The `format-catalog` encode path
      (`session-format-catalog-encode-current-event`) is in the pure
      `eikonal.harness.session.session-format` system, which does not depend on
      `native/session`; declaring its event argument as the `EVENT` domain type
      would add a dependency cycle, so its contract stays `event-line`'s.