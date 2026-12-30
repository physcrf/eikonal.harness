# Type and performance conventions (P5)

> Status: P5 complete (2026-12-03; system name corrected 2026-12-30). Implements invariant I7 of
> [`native-architecture.md`](native-architecture.md) — domain types, boundary checks,
> public `ftype`s, typed hot loops, and a benchmark that can fail.
> The benchmark is [`tools/bench-native.lisp`](../tools/bench-native.lisp); numbers
> and method are in [`bench-baseline.md`](bench-baseline.md). It runs after wire-fixture
> replay in `tools/ci-test.sh` (image gate last); budgets are per case and configurable.
> This file is normative for new P5 work; a declaration that does not follow it is a
> review comment, not a style preference.

## 1. Three layers, three jobs

| Layer | Tool | Job | Where it belongs |
|---|---|---|---|
| Domain type | `deftype` | Name a shape the domain talks about | The package that **owns** the concept |
| Boundary check | `check-type` | Refuse a caller value that has no documented behavior | Public entry points only |
| Signature | `declaim (ftype ...)` | Tell the compiler what the public function promises | The file that defines the function |
| Hot loop | `(declare (optimize (speed 3) (safety 1)))` + `(type ...)` | Remove checked-generic overhead in a measured loop | The measured loop only |

They are not interchangeable: a `deftype` is documentation the compiler can use; an
`ftype` is a contract the call site can use; a `check-type` is a runtime refusal.

## 2. Domain types

Named after the concept, declared exactly once in the owning package, and exported.

| Type | Owner | Definition | Status |
|---|---|---|---|
| `event` | `eikonal.harness.native.session` | `(or session-event list)` — typed object or wire plist | P5 pilot |
| `event-seq` | `eikonal.harness.native.session` | `(integer 0 9007199254740991)` | P5 pilot |
| `session-id` | `eikonal.harness.native.session` | `string` | P5 pilot |
| `json-value` | `eikonal.harness.util.values` | `(satisfies is-json-value)`, recursive via a predicate | already existed; imported by session |
| `tool-call` | `eikonal.harness.native.tools` | `(or execution list)` | P5 remainder |
| `message` | `eikonal.harness.native.llm` | `(or typed-message list)` | P5 remainder |
| `event-name` | `eikonal.harness.native.host` | `(or symbol string)` | P5 pilot |
| `event-listener` | `eikonal.harness.native.host` | `(or function symbol)` | P5 pilot |

Rules:

1. **One definition.** `json-value` lives in `eikonal.harness.util.values`; `native/session`
   imports it and does **not** declare a second spelling. A consumer imports an owner's
   domain type like a function.
2. **Name the domain concept.** `event` is the union of typed object and wire plist because
   both are one domain value to a session log. A function that accepts any integer position
   and clamps it (`SESSION-EVENTS`) must say `integer`, not `event-seq`.
3. **Recursive shapes use `satisfies`.** A `deftype` body that expands to itself does not
   terminate in every implementation; `json-value` is the documented exception and its
   docstring says it costs a full walk and belongs in declarations, not a hot path.
4. **A class type is a domain type when the object *is* the domain.** The domain type
   cannot share the class's name (SBCL warns when a subclass is redefined), so `native/llm`'s
   class is `typed-message` and `message` is the union; `native/tools` keeps the class
   `execution` and names the union `tool-call`.
5. **Export it.** A domain type a consumer may use in its own `ftype` must be external;
   `event`, `event-seq`, `session-id`, `event-name`, `event-listener`, `tool-call`,
   `message` are exported.

## 3. Boundary `check-type`

Add `check-type` when **all** hold: the function is a public entry point (exported or
called from another module); the argument is caller-controlled data whose wrong type has
no documented behavior; the honest failure is a `type-error`.

Do not add it when the module already promises a domain error for a bad value.
`SESSION-SEQ` signals `INVALID-LOG-POSITION-ERROR` for `-1`; a `check-type` would replace
it with `TYPE-ERROR`. Do not add it to a pure accessor on a hot path.

Pilot declarations cover the event bus, session, tool runtime, execution conversion, and
messages (in the owning modules listed in §4).

**Documented exception.** `SESSION-NEXT-SEQ` has an `ftype` but no `check-type`: it is on
`SESSION-APPEND`'s hot path and only reads a fill pointer; a check measured **7.3 → 12.1 ns
per call**. The exception is allowed only with a benchmark number and a note at the
definition.

**Three more omissions, each for a stated reason.**

- `ENCODE-MESSAGE` is a generic with a compatibility method that passes a non-message
  value through untouched, so a `check-type` would change that documented pass-through;
  `DECODE-MESSAGE` is checked instead (about **4.6 ns per conversion**).
- `ENCODE-SEQ-RANGES` / `DECODE-SEQ-RANGES` already promise `SEQ-RANGES-*-ERROR`, so a
  check would replace a domain condition with `TYPE-ERROR`.
- `EVENT-LINE` hands its argument to the format catalog, whose encoder already refuses an
  event it cannot encode with `SESSION-FORMAT-ERROR`.

`check-type` may change the error a previously undefined call reports. That is the point;
it is why a patch that adds one runs the affected suites before the rest of the work.

## 4. `ftype`

Declare `ftype` on the **plain functions** of a public API, after the class/type it
mentions is defined. Pilot declarations cover event bus / session (`native/host/src/events.lisp`,
`native/session/src/index.lisp`, `types.lisp`, `event.lisp`, `seq-ranges.lisp`), JSONL
(`native/session-persistence-jsonl/src/format.lisp`), tools (`native/tools/src/execution.lisp`,
`registry.lisp`), and messages (`native/llm/src/typed-message.lisp`, `message.lisp`).

Rules:

1. **A generic function's `ftype` describes the generic's lambda list, not the union of
   its methods.** SBCL derives `(function (t) *)` for a generic whose methods disagree;
   a narrower proclamation is a style warning the warning gate reports. Event accessors
   keep `(declare (type session-event event))` in hot methods. `ENCODE-MESSAGE` is the
   same case: its pass-through method admits any value.
2. **State the values list the way SBCL normalizes it.** `decode-event` is
   `(values &optional session-event &rest t)`, not `(values session-event &optional)`.
3. **A result type must not contradict the derived type.** If the body ends in `funcall`,
   SBCL derives `*`; either put a guarded `(the ...)` in the body or leave it unstated.
4. **Inline only with a measurement.** `event-key`, `%safe-integer-p`,
   `%vector-push-extending`, `session-id`, `session-next-seq` are inline because they
   are called per dispatch/append.

## 5. Hot loops

Use, only in a loop or function the benchmark actually prices:

```lisp
(declare (optimize (speed 3) (safety 1))
         (type event-bus bus)
         (type event-name name))
```

Never `(safety 0)`: the port's error contract outranks the last few percent, and
`safety 1` still runs `check-type` and bounds checks. Do not use `sb-ext:truly-the`
unless a guard the compiler cannot see has already established the type; document the
guard. Prefer a type declaration over a cast.

Pilot hot functions are the event bus (`native/host/src/events.lisp`) and session
(`native/session/src/types.lisp`, `index.lisp`, `event.lisp`). Measured (`sb-sprof`)
and applied: `events-emit` walks an append-only hook list in place; `%tree-has-message-p`
starts with a list visited set and only allocates a hash table after 64 containers; the
append subject is a thunk; `tool-runtime-get` computes only the visible alist via
`%visible-entries`; `session-append` no longer snapshots an empty metadata plist. If a
rewrite changes a return value, an error, or ordering, it needs its own slice.

## 6. What a P5 patch must carry

Domain type declarations in the owning package (export if needed); `check-type`s on public
entry points or an omission note; `ftype`s on plain public functions; `optimize` + `type`
only in measured functions; before/after benchmark in the patch description;
`HOME=/home/crf ./run-tests.sh <affected systems>` green, then the full gate.

## 7. Method and P5 numbers

`tools/bench-native.lisp` is a wall-clock benchmark, not a sampler: one warmup call per
case; a doubling probe until the real-time clock sees at least 10 ms, sizing the timed
run to `*target-seconds*` (0.5 s); a **full GC before each timed run**; **three independent
runs from a fresh fixture**, reporting every run and the **median**; one `RESULT` line
per case with median/min/max and the budget. `sb-sprof` was used for attribution, not for
the gate (at 10–50 µs sample resolution it cannot price a 0.16 µs dispatch).

Key medians (µs/op, before → after): `event-dispatch-100` 0.8570 → 0.6573 (−23.3%,
budget 0.84), `session-append+seq` 2.4216 → 1.6252 (−32.9%, 2.35), `tool-lookup`
8.8749 → 2.0642 (−76.7%, 2.9), `tool-runtime-get` 13.4417 → 6.0509 (−55.0%, 8.5);
control `jsonl-encode` 3.6142 → 3.5885 (−0.7%, noise). Improved cases are budgeted
**below their before median**, so reverting them fails the gate. Nine P5 cases plus three
P0 cases (later a tenth `event-decode`) are counted by audit I7. Budgets are per case and
configurable:

```sh
BENCH_BUDGET_SCALE=2.0 sbcl --non-interactive --load tools/bench-native.lisp
BENCH_BUDGETS="session-append+seq=3.0;tool-lookup=4.0" \
  sbcl --non-interactive --load tools/bench-native.lisp
```

`session-next-seq` is not a separate case: it is a 7 ns accessor on which the boundary
check cost about 5 ns, and seq assignment is already inside `session-append+seq`.

`EXECUTION-FROM-PLIST` was rewritten as one pass over the plist (2026-12-09);
`tool-call-conversion` fell from 0.3011 to 0.1947 µs median (−35.3%). The `format-catalog`
encode path is in the pure `eikonal.harness.session.session-format-v3-to-v4` system
(`eikonal.harness.session.session-format` package), which does not depend on
`native/session`; declaring its event argument as `EVENT` would add a dependency cycle,
so its contract stays `event-line`'s.
