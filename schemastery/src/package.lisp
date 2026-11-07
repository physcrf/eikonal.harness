;;;; package.lisp --- package definition
;;;;
;;;; The API is the original's, translated to CL call syntax.  `Schema.string()`
;;;; becomes SCHEMA-STRING, `schema.meta` becomes SCHEMA-META, and
;;;; `Schema.resolve(...)` becomes SCHEMA-RESOLVE.  Type names are keywords, so
;;;; the resolver table is keyed by :STRING rather than by "string".
;;;;
;;;; One name had to move: the original has both a `Schema.dict` factory and a
;;;; `schema.dict` field, which JavaScript tells apart by call position and CL
;;;; cannot.  The factory keeps SCHEMA-DICT and the reader became
;;;; SCHEMA-DICT-ENTRIES.
;;;;
;;;; There is no SCHEMA-DATE, and none is planned.  The original's date type
;;;; accepts a Date object or parses a datetime string into one, and no ported
;;;; package asks for either: time is stored in three layer-specific shapes
;;;; instead, epoch milliseconds in memory and in telemetry records, canonical
;;;; RFC 3339 UTC strings in the durable logs, and offset-plus-IANA-zone text
;;;; only for display.  The calendar arithmetic those shapes imply belongs to
;;;; the schedule port, so this package stays without a date type rather than
;;;; guessing at one.

(defpackage #:schemastery
  (:use #:cl)
  (:export
   ;; the object
   #:schema #:schema-p #:make-schema #:schema-copy #:schema-from
   #:schema-uid #:schema-type #:schema-meta #:schema-sk #:schema-inner
   #:schema-list #:schema-dict-entries #:schema-bits #:schema-callback
   #:schema-constructor #:schema-builder #:schema-value #:schema-preserve
   #:schema-refs
   ;; protocol
   #:schema-resolve #:schema-extend #:schema-validate #:schema-to-string
   #:validation-error #:validation-error-message #:validation-error-path
   #:validation-error-text
   ;; failures
   #:schemastery-error #:schemastery-error-code
   #:schema-inference-error #:schema-inference-error-source
   ;; bearers
   #:schema-any #:schema-never #:schema-const #:schema-string #:schema-number
   #:schema-natural #:schema-percent #:schema-boolean #:schema-function
   #:schema-is #:schema-bitset #:schema-array #:schema-dict #:schema-tuple
   #:schema-object #:schema-union #:schema-intersect #:schema-transform
   #:schema-lazy #:schema-regexp #:schema-array-buffer
   ;; meta builders
   #:schema-required #:schema-hidden #:schema-loose #:schema-disabled
   #:schema-collapse #:schema-default #:schema-comment #:schema-description
   #:schema-link #:schema-max #:schema-min #:schema-step #:schema-extra
   #:schema-role #:schema-pattern #:schema-deprecated #:schema-experimental
   ;; structure
   #:schema-set #:schema-push #:schema-simplify #:schema-i18n #:schema-to-json))
