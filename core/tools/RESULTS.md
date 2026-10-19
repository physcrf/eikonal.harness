# The typed tool result

The registry still answers a tool result as the plist the durable log and
`tools/result` observers expect:

```lisp
(:content #(...) :is-error nil :value ... :error ... :meta ... :additional-contexts ...)
```

That is the wire model. Changing it would change every plugin contract at once,
so the typed view lives on the consumer side first.

## `tool-result`

`tool-result-from-plist` reads the wire plist once; `tool-result-p` accepts an
already-typed value, so a later migration does not need a second path.

```lisp
(let ((result (tool-result-from-plist raw)))
  (tool-result-content result)
  (tool-result-is-error-p result)
  (tool-result-value result)
  (tool-result-error result)
  (tool-result-error-info result)
  (when (tool-result-meta-present-p result)
    (tool-result-meta result))
  (tool-result-additional-contexts result)
  (tool-result-concludes-turn-p result))
```

`meta` and `additional-contexts` carry a separate presence flag: NIL is a legal
value for both, and an absent entry also reads as NIL. The flag is what keeps a
stated `false` or a stated `nil` from being treated as an omission.

## Who uses it

`core/agent-loop` is the first consumer: `%commit-settled` converts each settled
result once and the durable `tool/result` append reads the typed fields. The
event written is byte-for-byte the same.

`run_code`'s sub-dispatch bridge followed: `%dispatch-ptc-sub-call` returns the
typed view, and `%ptc-binding`, `%forward-ptc-result`, and `%append-ptc-settle`
read it. The `tool/ptc-dispatch` event is unchanged.

The staged scheduler is now typed on both halves: `:prepare` and `:dispatch`
answer a `tool-stage`, while `:finalize` and `:finish` answer a `tool-result`.
`tool-runtime-execute` converts the terminal view back with
`tool-result-to-plist` at the public boundary. A view read from a plist keeps that
plist as its `source`, so the public answer is byte-for-byte the observer's plist,
key order included.

A caller that wants the typed view opts in with
`(tool-runtime-execute registry input :result-form :typed)`; the default stays the
wire plist, so no existing caller or plugin contract changes.

In the REPL a result prints as `ok blocks=2 value=yes` or
`error CODE blocks=1`, and `describe` lists the presence flags instead of the
whole content. A stage prints as `dispatch exec=yes result=no`; `describe` names
its kind and the presence of the two optional members.

## What is not done

- `tool-runtime-execute` still answers the wire plist, and `tools/result`
  observers still receive it.
- `%run-code-output` reads the PTC runtime's own run result (logs/sandbox/error),
  not a tool result, so it is outside this migration.

When the registry itself returns the object, this file is the only codec and every
caller already speaks the accessors.
