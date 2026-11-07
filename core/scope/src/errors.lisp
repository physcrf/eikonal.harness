;;;; errors.lisp --- the refusals the scope primitive authors on its own behalf
;;;;
;;;; Port of the two plain `throw new Error("…")' sites in
;;;; @deepseek-ai/dsh-scope's src/index.ts.  The original throws an
;;;; undifferentiated `Error' at both of them, so the only thing a caller can
;;;; match is the wording.  Each refusal gets a condition class here, the
;;;; collection the sibling modules already performed, and the reports reproduce
;;;; that wording exactly.
;;;;
;;;; Both sites guard one parent relation.  The first rejects a link that would
;;;; close a cycle, and is shared by the bind and every rebind because every
;;;; chain consumer walks parents to the root.  The second rejects a re-link
;;;; from anyone but the binder that owns the key.  Neither sentence names a
;;;; value — the key is the one the caller just passed — so neither class carries
;;;; a slot, and the sentence itself is the report.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  SCOPE-ERROR-CODE is the
;;;;     programmatic tag, on the pattern the sibling modules set; no caller
;;;;     parses a report.  The base inherits the bare `error' because the
;;;;     refusals are this module's own, and is named for the module.
;;;;   A report is the original's sentence, which names no value
;;;;     "…would form a cycle" and "…is already bound to a parent" carry no value
;;;;     a caller needs beyond the key it just passed, so there is no slot and
;;;;     the report is the sentence.  The reading that puts a named value in a
;;;;     slot applies where a refusal names one.

(in-package #:eikonal.harness.core.scope)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition scope-error (error)
  ((code :initarg :code :reader scope-error-code))
  (:documentation
   "Base for every refusal the scope primitive authors itself.

CODE is the stable machine-readable tag — `:cycle', `:already-bound' — and is
what a caller routes on.  Every subclass reports the wording the original threw,
so a surface that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (scope-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Linking the parent chain
;;; ---------------------------------------------------------------------------

(define-condition scope-cycle-error (scope-error)
  ()
  (:default-initargs :code :cycle)
  (:documentation
   "A parent link would close a cycle, and every chain walk would hang on it.

The refusal is shared by the bind and the rebind, because both run the same
check.  The sentence names no value, so the class holds none.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "dsh-scope: scope parent link would form a cycle"))))

(define-condition scope-already-bound-error (scope-error)
  ()
  (:default-initargs :code :already-bound)
  (:documentation
   "A key that already has a parent was re-bound from the outside.

There is no open re-link path: only the binding the original binder received
may move the key, so the sentence points the caller back at that binding.  It
names no value, so the class holds none.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "dsh-scope: scope key is already bound to a parent; re-linking requires the binding returned by the original bind"))))
