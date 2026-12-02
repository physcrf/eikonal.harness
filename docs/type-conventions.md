# Type and performance conventions (P5)

> Status: P5 pilot (2026-12-03).  Implements invariant I7 of
> [`native-architecture.md`](native-architecture.md) — domain types, boundary
> checks, public `ftype`s, typed hot loops, and a benchmark that can fail — for
> two modules: `native/host` event dispatch and `native/session` append/seq.
>
> The benchmark is [`tools/bench-native.lisp`](../tools/bench-native.lisp); the
> numbers and method are in §7 and in [`bench-baseline.md`](bench-baseline.md) §6.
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
| `tool-call` | `eikonal.harness.native.tools` | the `:tool/call` payload | remaining (see §8) |
| `message` | `eikonal.harness.native.llm` | the wire/typed message | remaining (see §8) |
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
5. **Export it.** A domain type a consumer may use in its own `ftype` must be
   external in the owning package.  `event`, `event-seq`, `session-id`,
   `event-name`, and `event-listener` are exported for that reason.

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

**Documented exception.**  `SESSION-NEXT-SEQ` has an `ftype` but no `check-type`.
It is on `SESSION-APPEND`'s hot path and only reads a fill pointer; a check
measured **7.3 → 12.1 ns per call**, a 66% tax on the whole call.  Every caller
reaches it through a boundary that already admitted the session.  The exception is
allowed only with a benchmark number and a note at the definition, which is there.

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

Rules:

1. **A generic function's `ftype` describes the generic's lambda list, not the
   union of its methods.**  SBCL derives `(function (t) *)` for a generic whose
   methods disagree, and a narrower proclamation is a style warning that the
   project warning gate reports.  The event accessors therefore keep
   `(declare (type session-event event))` in their hot methods instead of an
   `ftype`.  Do not "fix" that by widening the methods.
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
4. **No snapshot of empty surface metadata.**  `session-append` used to call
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
BENCH_BUDGETS="session-append+seq=3.0;tool-lookup=20" \
  sbcl --non-interactive --load tools/bench-native.lisp
```

## 8. Remaining P5 checklist

- [x] Convention (this file).
- [x] `tools/bench-native.lisp` with six cases, three-run median, budget gate.
- [x] `native/host` event dispatch typed; measured fix (`events-emit`, persistent
      hook lists).
- [x] `native/session` append/seq typed; three measured fixes.
- [x] Before/after recorded; controls unchanged.
- [ ] `tool-call` domain type in `native.tools`, `ftype`s on
      `tool-runtime-get` / `tool-runtime-executable` / `resolve-execution`.
      `tool-lookup` is already measured (8.8 µs at 100 tools); `view` rebuilds the
      whole per-scope alist on every lookup, which is the likely next fix.
- [ ] `message` domain type in `native.llm`, with `ftype`s on the message
      conversion entry points (`decode-message`, `encode-message`, the
      constructor/reader family).
- [ ] JSONL event encoding: `ftype`s on `event-line` / `event-lines` and the
      format-catalog encode path; type `seq-ranges` (`encode-seq-ranges`,
      `decode-seq-ranges`) for compact source sequences.
- [ ] Finish `ftype` coverage in the two pilot modules themselves:
      `session-events` (blocked by its `&optional`+`&key` lambda list, which
      SBCL style-warns), `session-create`/`session-from-restore`.
- [ ] Wire `tools/bench-native.lisp` into `tools/ci-test.sh` (or a CI job) once
      the budget is stable across the CI machine; today it is a manual gate.
- [x] Extend `tools/audit-native.py`'s I7 counter to include the native benchmark
      script (now 9 cases: 3 P0 + 6 P5).
- [ ] Re-run `sb-sprof` on the tool and LLM slices, where the next measured fix is
      likely `tool-runtime-get`'s `view` call and message conversion allocation.
