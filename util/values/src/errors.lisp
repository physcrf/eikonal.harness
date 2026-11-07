;;;; errors.lisp --- the refusals the JSON value helpers author on their own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' site in
;;;; packages/util/values/src/index.ts.  The original throws an undifferentiated
;;;; `Error' there, so the only thing a caller can match is the wording.  The
;;;; refusal gets a condition class here, the collection the sibling modules
;;;; already performed, and its report reproduces that wording exactly.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the class is new information
;;;;     rather than a ported shape.  VALUES-ERROR-CODE is the programmatic tag,
;;;;     on the pattern the sibling modules set; no caller parses a report.  The
;;;;     base inherits the bare `error' for the reason the sibling modules' files
;;;;     give, and is named for the module.
;;;;   A report is derived from the condition's own slots
;;;;     The refusal names the value that arrived and the switch site that named
;;;;     the closed union, so those are slots and the report is computed from
;;;;     them, which SESSION-PERSISTENCE's reading: one place a message can be
;;;;     wrong instead of two.

(in-package #:eikonal.harness.util.values)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition values-error (error)
  ((code :initarg :code :reader values-error-code))
  (:documentation
   "Base for every refusal these value helpers author themselves.

CODE is the stable machine-readable tag — `:unreachable-variant' — and is what a
caller routes on.  Every subclass reports the wording the original threw, so a
surface that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (values-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The variants a closed union said could not arrive
;;; ---------------------------------------------------------------------------

(define-condition unreachable-variant-error (values-error)
  ((context :initarg :context :initform nil
            :reader unreachable-variant-error-context)
   (value :initarg :value :reader unreachable-variant-error-value))
  (:default-initargs :code :unreachable-variant)
  (:documentation
   "ASSERT-NEVER was reached with a value a closed union said could not arrive.

CONTEXT names the switch site and is NIL when the caller stated none, in which
case the report leaves the clause out.  VALUE is the offending value, printed
with `~s' as the original printed it with JSON.stringify and its String fallback.")
  (:report (lambda (condition stream)
             (format stream "unreachable variant~@[ in ~a~]: ~s"
                     (unreachable-variant-error-context condition)
                     (unreachable-variant-error-value condition)))))
