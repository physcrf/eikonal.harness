;;;; errors.lisp --- the refusal SCHEMA-FROM authors itself
;;;;
;;;; Port of the one throw left in the original's `schemaFrom'
;;;; (`vendor/schemastery/src/index.ts'): a source that is neither nullish, a
;;;; string, a number or a boolean, a schema, one of the four primitive
;;;; constructors, nor class-like or callable has no schema to infer, and the
;;;; original throws there.
;;;;
;;;; The original throws `new TypeError(`cannot infer schema from ${source}`)'.
;;;; A class and a code are new information rather than a ported shape.  The base
;;;; inherits the bare `error', not VALIDATION-ERROR: a source that cannot be read
;;;; as a schema is not data failing a schema, and the two answer different
;;;; questions.  VALIDATION-ERROR predates this file and is left alone — it is a
;;;; root of its own, with the message and the path of a failed validation.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     SCHEMA-INFERENCE-ERROR carries `:schema-inference', and
;;;;     SCHEMASTERY-ERROR-CODE is the programmatic tag on the pattern
;;;;     SETTINGS-ERROR-CODE set; no caller parses a report.  The base is named
;;;;     for the module, as every sibling module's base is.
;;;;   A report is derived from the condition's own slot
;;;;     The refusal names the value it could not read, so that value is a slot
;;;;     and the report is computed from it: one place a message can be wrong
;;;;     instead of two.

(in-package #:schemastery)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition schemastery-error (error)
  ((code :initarg :code :reader schemastery-error-code))
  (:documentation
   "Base for every refusal schemastery authors itself, other than the
VALIDATION-ERROR that predates it.

CODE is the stable machine-readable tag — `:schema-inference' — and is what a
caller routes on.  Every subclass reports the wording the original threw, so a
surface that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (schemastery-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Inference
;;; ---------------------------------------------------------------------------

(define-condition schema-inference-error (schemastery-error)
  ((source :initarg :source :reader schema-inference-error-source))
  (:default-initargs :code :schema-inference)
  (:documentation
   "SOURCE is not something a schema can be inferred from.

SOURCE is the value the caller passed to SCHEMA-FROM, interpolated the way the
original interpolated it.  Anything nullish, scalar, schema-shaped, one of the
four primitive constructors, class-like or callable has an answer, so reaching
here means the value is of a kind the inference does not cover.")
  (:report (lambda (condition stream)
             (format stream "cannot infer schema from ~s"
                     (schema-inference-error-source condition)))))
