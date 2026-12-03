# Restarts and typed boundaries

> 2026-12 归档：移植期交接记录，路径（如 `core/tools/...`）已被 `native/` 取代。
> 当前契约见 [`../condition-outcome.md`](../condition-outcome.md) 与
> [`../condition-protocol.md`](../condition-protocol.md)。

This note records the changes made in response to the architecture review: where
the code now uses Lisp's condition system and type/object model, where it
deliberately still speaks the wire plist, and which recommendations were not
adopted. It is the hand-off document for the `log.md` batch §7.301–§7.327.

## 1. Restarts (P0)

`core/tools/src/recovery.lisp`:

- A tool body failure `signal`s `TOOL-CALL-FAILED` from inside three restarts:
  `RETRY-TOOL-CALL`, `CONTINUE-TOOL-CALL`, `ABORT-TOOL-CALL`.
- An approval refusal `signal`s `TOOL-APPROVAL-REFUSED` with `RETRY-APPROVAL`
  and `DENY-APPROVAL`.
- The signal is a `CONDITION`, not an `ERROR`: with no handler the pipeline
  produces the same canonical failed result as before. A handler invokes a
  restart to take control.
- `TOOL-RESULT` and `TOOL-STAGE` are the typed views; `TOOL-RESULT-TO-PLIST`
  keeps the public boundary byte-for-byte (a view read from a plist keeps that
  plist as its `source`).

The registry has one automatic policy, `RETRY-DECLARED-TOOL-FAILURE`. A tool
opts in with `DEFINE-TOOL`'s `:retryable` (`T`, `NIL`, or a predicate over the
original condition). `web_fetch` declares `WEB_PROVIDER_ERROR` retryable and
retries one transport failure. `TOOL-ARGS-ERROR` is never retried, and an
already-cancelled call is never retried.

Not done: a turn-level retry. `RUN-TURN` re-sends a user message, so retrying it
would duplicate durable session events; `agent/request-error` already owns
request retry after the failed attempt is settled.

## 2. Typed boundaries (P1)

- **Empty object**: `COSMOKIT:EMPTY-OBJECT-P` is a protocol. The JSON reader
  registers its `:empty-object` marker on it; `schemastery`'s object and dict
  resolvers accept both NIL and the marker. See `log.md` §7.312.
- **Typed tool values**: `TOOL-VALUE->JSON` converts a body's domain object once,
  before schema validation, `render`, and `presentationMeta`. `web_fetch` returns
  `FETCH-VALUE` (with `FETCH-BODY`), `read_image` returns `READ-IMAGE-VALUE`
  (with a nested `READ-IMAGE-OUTCOME`). The wire values are unchanged.
  See `core/tools/VALUES.md`.
- **Typed result**: `TOOL-RESULT` (with explicit presence for value/error/meta/
  contexts) is the consumer-side view. `core/agent-loop` and the `run_code`
  sub-dispatch bridge read it; the staged scheduler's `:finalize`/`:finish`
  answer it. See `core/tools/RESULTS.md`.
- **Typed stage**: `TOOL-STAGE` is the answer of `:prepare` and `:dispatch`.
- **Public boundary**: `TOOL-RUNTIME-EXECUTE` defaults to the wire plist;
  `:result-form :typed` opts into `TOOL-RESULT`. `tools/result` observers still
  receive the plist, as the durable log and plugin contract require.
- **Presence vocabulary**: `JSON-NULL-P` and `JSON-FIELD-PRESENT-P` live in
  `util/json`. Every application module that already depends on `util/json`
  uses them; the remaining `(eq x 'null)` sites are the definitions themselves
  (`util/json`, `util/values`, `cosmokit`) plus one false positive in
  `todo/tool-todo`. `session-title`, `session-log-deepseek`, and
  `storage-domain` gained the `util/json` dependency for this.

## 3. Debuggability (P2, partial)

- dsh: `print-object`/`describe-object` for `session`, `agent`,
  `tool-runtime`, `tool-result`, `tool-stage`, `context`, `fiber`, and
  `harness.error` (the last one only `describe-object`, so `~a` keeps its
  `:report`).
- eikonal: `describe-object` for `chat-session` and `chat-message`, plus
  `print-object` for `chat-message`; the existing `chat-session` printer is
  preserved. Verified by `dev/audits/check-chat-inspect.lisp` (14/14).

## 4. Decisions

- **Public plist contract retained.** The durable `tool/result` event and the
  `tools/result` observer are a plugin API. Changing them would break every
  plugin at once; the typed view is opt-in and the boundary codec is exact.
- **No CLOS method combination for the event waterfall.** Cordis listeners are
  fiber-owned and must unload with their plugin; CLOS methods have no equivalent
  lifetime. The listener list is the right representation for that ownership.
  A method-combination rewrite would trade a real property for a syntactic one.
- **CLIM presentations deferred.** The chat panel draws top-level output
  records with explicit coordinates; wrapping messages in presentations changes
  local/absolute coordinate behavior and needs a UI design pass, not a
  mechanical port. The data needed for future cards (typed values, `:meta`) is
  now available.
- **No automatic retry beyond a tool's own declaration.** Retrying side-effecting
  tools is a composition decision.

## 5. Verification

The changes were verified with the per-system FiveAM suites and the eikonal
audits. Representative results:

| System | Checks |
|---|---|
| `core.tools` | 2088 |
| `core.agent-loop` | 2432 |
| `core.session` | 1222 |
| `llm.llm` | 685 |
| `llm.llm-deepseek` | 615 |
| `fs.tool-fs` | 440 |
| `cordis` | 432 |
| `web.tool-web` | 225 |
| `settings.settings` | 220 |
| `schemastery` | 209 |
| `fs.tool-str-replace-editor` | 113 |
| `eikonal` chat inspect audit | 14 |

## 6. If work continues

1. Add a real recovery policy where a host can observe it (the eikonal chat
   bridge already runs turns on a background thread; a policy must live on the
   execution thread, which is why `web_fetch`'s `:retryable` is the first user).
2. Type the remaining tool values (`web_search`, `bash`) with
   `TOOL-VALUE->JSON`; type the PTC run result separately.
3. Design the CLIM presentation pass for tool cards (diff, image, file) against
   the existing output-record coordinates.
4. Migrate the remaining `(eq x 'null)` sites only if the dependency direction is
   acceptable; do not force `util/json` into a lower layer.
