;;;; package.lisp --- package definition
;;;;
;;;; The system name is the upstream package path, so this is DSH.CORE.TOOLS for
;;;; `packages/core/tools'.  Its own files land batch by batch: the schema layer
;;;; first (JSON-SCHEMA and SCHEMA), the runtime, PTC, and presentation later.
;;;;
;;;; Four symbols are imported rather than qualified, because they are the
;;;; port's spellings of the two boundaries this layer sits on: the harness error
;;;; base it extends, the lossless-JSON judgement it makes at the raw-schema
;;;; edge, and the wire-object reader plus empty-object marker the schema model
;;;; is written with.

(defpackage #:dsh.core.tools
  (:use #:cl)
  (:import-from #:dsh.llm.llm
                #:harness-error
                #:harness-error-code
                #:harness-error-message
                #:harness-error-cause)
  (:import-from #:dsh.util.values
                #:is-json-value
                #:assert-never)
  (:import-from #:dsh.util.json
                #:+empty-object+
                #:json-object-p
                #:json-object-field
                #:json-stringify)
  (:export
   ;; json-schema.lisp --- the enforced raw JSON Schema subset
   #:json-schema-error
   #:json-schema-error-violations
   #:make-json-schema-error
   #:+unsupported-schema-code+
   #:is-json-schema-record
   #:is-plain-json-array
   #:assert-supported-json-schema
   #:assert-object-json-schema
   #:validate-json-schema-value
   ;; schema.lisp --- the author-facing schema DSL
   #:value-schema-spec-to-json-schema
   #:parameter-schema-spec-to-json-schema
   #:tool-args-error
   #:tool-args-error-violations
   #:make-tool-args-error
   #:+invalid-args-code+
   #:validate-args
   ;; ts-types.lisp --- the TypeScript SDK projection
   #:json-schema-to-ts
   #:render-tools-sdk
   ;; py-types.lisp --- the Python SDK projection
   #:json-schema-to-py
   #:render-tools-sdk-py))