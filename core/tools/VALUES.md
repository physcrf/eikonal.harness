# Typed tool values and the one codec

A tool body may return a domain object instead of a hand-built wire plist. The
registry converts it exactly once, at `%snapshot-tool-value`, before the output
schema is validated, before `render` and `presentationMeta` run, and before the
result is materialized. Every later stage — and the durable log — sees the JSON
value, never the object.

## Protocol

```lisp
(defgeneric tool-value->json (value)
  (:method ((value t)) value))
```

The default is identity. A tool that owns a domain object specializes it:

```lisp
(defstruct (fetch-body (:constructor make-fetch-body (kind content)))
  (kind "text" :read-only t)
  (content "" :read-only t))

(defstruct (fetch-value (:constructor make-fetch-value (&key url status-code body truncated)))
  (url "" :read-only t)
  (status-code nil :read-only t)
  (body nil :read-only t)
  (truncated nil :read-only t))

(defmethod tool-value->json ((value fetch-body))
  (list "kind" (fetch-body-kind value)
        "content" (fetch-body-content value)))

(defmethod tool-value->json ((value fetch-value))
  (list "url" (fetch-value-url value)
        "statusCode" (fetch-value-status-code value)
        "body" (tool-value->json (fetch-value-body value))
        "truncated" (fetch-value-truncated value)))
```

The body then returns `(make-fetch-value …)`. `web_fetch` was the first user; its
wire value is unchanged, so the model-facing schema, the renderer, the
presentation projection, the retry declaration, and the replay path all keep
working without knowing the structs exist.

`read_image` followed with a nested pair: `read-image-value` holds a
`read-image-outcome`, and the outer codec calls `tool-value->json` on the inner
object. Composition stays explicit — a codec converts its own value and calls the
protocol for a member it holds, so the registry still converts exactly once at
the top.

## Order of stages

1. body returns a value;
2. `tool-value->json` converts it;
3. `snapshot-json-value` refuses a value that is not lossless JSON;
4. the tool's output schema is validated;
5. `render` and `presentationMeta` run on the JSON value;
6. the result is materialized and notified.

A codec that returns a non-lossless value is refused by step 3 with the canonical
`INVALID_TOOL_OUTPUT`, not by a type error.

## Constraints

- Conversion is **outbound only**. A tool that needs a typed value on replay must
  implement its own reader from the wire value; the registry does not invert the
  codec.
- `:retryable` predicates and failure paths see the original condition, not the
  value; the codec is not involved in failure classification.
- The codec is per value type, not per tool: two tools returning the same domain
  object share one method.
- This is not a replacement for the output schema. The schema still states the
  wire contract; the codec only produces a value that satisfies it.
