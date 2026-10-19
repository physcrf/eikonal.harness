# Tool and approval recovery restarts

`core/tools/src/recovery.lisp` adds an opt-in restart protocol at two boundaries:

- a tool body that signals an error (`TOOL-CALL-FAILED`);
- an approval channel that refuses a call (`TOOL-APPROVAL-REFUSED`).

It does **not** change the default pipeline. A failed body still becomes the
canonical `isError` result; a refusal still becomes the same denial result. The
protocol exists so a host that knows more than the pipeline — a failure is
transient, a cached value is good enough, the user just widened the policy — can
act without parsing messages.

## Why a condition instead of `handler-case`

The pipeline must turn a body failure into a durable result before it returns.
`handler-case` would consume the error at the innermost frame, leaving an outer
handler nothing to see. The pipeline therefore:

1. establishes `RETRY-TOOL-CALL`, `CONTINUE-TOOL-CALL`, and `ABORT-TOOL-CALL`;
2. catches the body error;
3. `signal`s `TOOL-CALL-FAILED`, carrying the original condition;
4. returns the canonical error result if no handler invokes a restart.

`signal` is synchronous but does not unwind. A handler that invokes a restart
transfers control to the restart clause; a handler that returns lets step 4
happen. Nothing is installed by default, because retrying a tool with side
effects is a composition decision.

## API

| Name | Kind | Meaning |
|---|---|---|
| `tool-call-failed` | condition | A body failed; recovery restarts are active. `tool-call-failed-cause` is the original condition, `-exec` the execution, `-attempt` the zero-based attempt. |
| `retry-tool-call` | function / restart | Run the body again. At most `*max-tool-retry-attempts*` retries (default 1). Exhaustion answers `TOOL_RETRY_EXHAUSTED`. |
| `continue-tool-call` | function / restart | Use the supplied value as the body's answer; it goes through the tool's normal success projection. |
| `abort-tool-call` | function / restart | End the call with a handler-supplied message and code (`TOOL_RECOVERY_ABORTED` by default). |
| `tool-approval-refused` | condition | The channel answered `:rejected`, `:cancelled`, or `:unavailable`. |
| `retry-approval` | function / restart | Ask again. At most `*max-approval-retries*` retries (default 1); every question is audited. |
| `deny-approval` | function / restart | Settle as denied without asking again. |
| `tool-recovery-unavailable-error` | condition | A recovery function was called outside its restart's extent, usually from the wrong thread. |

## Usage

```lisp
(handler-bind ((tool-call-failed
                 (lambda (condition)
                   (let ((cause (tool-call-failed-cause condition)))
                     (when (transient-transport-error-p cause)
                       (retry-tool-call "transport reset"))))))
  (tool-runtime-execute registry input))
```

```lisp
(handler-bind ((tool-approval-refused
                 (lambda (condition)
                   (declare (ignore condition))
                   ;; The host has just changed the permission preset.
                   (retry-approval))))
  (tool-runtime-execute registry input))
```

A handler runs on the thread that is executing the call. A restart cannot be
invoked from a different thread; hand the decision to the executing thread (the
approval seam already blocks on its answerer) and invoke it there.

## The default policy

The registry has one automatic policy, `retry-declared-tool-failure`. It runs
before `TOOL-CALL-FAILED` is signalled and retries only when the tool declared
the failure retryable:

```lisp
(define-tool
  (list :name "web_fetch"
        ...
        ;; T, NIL, or a predicate over the original condition.
        :retryable (lambda (cause)
                     (and (typep cause 'web-error)
                          (equal (harness-error-code cause) "WEB_PROVIDER_ERROR")))))
```

`web_fetch` is the first user: one transport failure is retried once; a blocked
URL, an unsupported content type, or a response over the size cap is not
declared and is answered as before. `TOOL-ARGS-ERROR` is never retried even
under `:retryable t`, because the same arguments would fail identically.

The policy is per registry:

```lisp
(tool-runtime-recovery-policy registry)        ; the current function
(setf (tool-runtime-recovery-policy registry) nil) ; disable automation
```

Disabling automation does not disable the restarts; an explicit `handler-bind`
still works. A custom policy may invoke any restart and should return NIL to
decline.

## Deliberately out of scope

- **No blanket automatic policy.** Nothing is retried unless the tool declares
  it (or the registry's policy is replaced). A composition that knows better
  installs the `handler-bind` above or replaces the policy.
- **No turn-level retry.** `RUN-TURN` re-sends a user message; retrying it would
  duplicate durable session events. The existing `agent/request-error` waterfall
  already owns request retry and runs after the failed attempt is settled.
- **No cross-thread invocation.** CL restarts are dynamic-extent objects; the
  protocol is for the thread that signalled.
- **No replacement for `post-execute`.** A successful retry still runs the
  normal post-execute, projection, and materialization stages.
