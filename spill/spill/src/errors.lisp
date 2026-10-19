;;;; errors.lisp --- the refusal the abstract SAVE-TEXT returns
;;;;
;;;; Port of the one plain throw in `packages/spill/spill/src'.  The original
;;;; declares `abstract saveText(input: SaveTextSpill): Promise<SpillRef>', so a
;;;; backend that does not implement it is a compile-time obligation there.
;;;; Nothing is abstract in a dynamically typed language, so the port puts a
;;;; method on SPILL-STORE that refuses, and this file names that refusal; see
;;;; the source file header for the rest of that deviation.
;;;;
;;;; The original throws a bare `Error' at it, which carries no type, so the
;;;; class is new information rather than a ported shape: the base inherits the
;;;; bare `error' rather than a Cordis class, because the original matches
;;;; failures with `instanceof HarnessError' and an `error' that is not one
;;;; answers `undefined' there.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   A class and a code, on a root of its own
;;;;     UNIMPLEMENTED-SAVE-TEXT-ERROR carries `:unimplemented-save-text', and
;;;;     SPILL-ERROR-CODE is the programmatic tag on the pattern
;;;;     SETTINGS-ERROR-CODE set; no caller parses a report.  The base is named
;;;;     for the module, as every sibling module's base is.
;;;;   A report is derived from the condition's own slot
;;;;     The refusal names the class the call reached, so that class is a slot
;;;;     and the report is computed from it.  SAVE-TEXT is the only member, so
;;;;     its name is in the sentence rather than in a slot of its own: one place
;;;;     a message can be wrong instead of two.

(in-package #:eikonal.harness.spill.spill)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition spill-error (error)
  ((code :initarg :code :reader spill-error-code))
  (:documentation
   "Base for every refusal the spill storage seam authors itself.

CODE is the stable machine-readable tag — `:unimplemented-save-text' — and is
what a caller routes on.  Every subclass reports the wording the original threw,
so a surface that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (spill-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The abstract method
;;; ---------------------------------------------------------------------------

(define-condition unimplemented-save-text-error (spill-error)
  ((object-class :initarg :object-class
                 :reader unimplemented-save-text-error-object-class))
  (:default-initargs :code :unimplemented-save-text)
  (:documentation
   "SAVE-TEXT was called on a store that implements nothing.

OBJECT-CLASS is the class the call reached, interpolated exactly as the port
interpolated it.  A backend states that it implements the method by overriding
it; the method on SPILL-STORE is what a backend that does not falls back to.")
  (:report (lambda (condition stream)
             (format stream "~a does not implement SAVE-TEXT"
                     (unimplemented-save-text-error-object-class condition)))))
