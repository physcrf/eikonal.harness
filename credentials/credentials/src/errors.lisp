;;;; errors.lisp --- the refusal a provider that implements nothing returns
;;;;
;;;; Port of the one plain throw in `packages/credentials/credentials/src'.
;;;; The original declares RESOLVE, DESCRIBE, SET, UNSET, READ-RECORD,
;;;; DESCRIBE-RECORD, LIST-RECORDS, MODIFY-RECORD and DELETE-RECORD as
;;;; `abstract', so an unimplemented one is a compile-time obligation there.
;;;; Nothing is abstract in a dynamically typed language, so the port puts a
;;;; default method on the base class that refuses, and this file names that
;;;; refusal.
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
;;;;     UNIMPLEMENTED-OPERATION-ERROR carries `:unimplemented-operation', and
;;;;     CREDENTIALS-ERROR-CODE is the programmatic tag on the pattern
;;;;     SETTINGS-ERROR-CODE set; no caller parses a report.  The base is named
;;;;     for the module, as every sibling module's base is.
;;;;   A report is derived from the condition's own slots
;;;;     The refusal names the class the call reached and the hook it asked for,
;;;;     so both are slots and the report is computed from them: one place a
;;;;     message can be wrong instead of two.

(in-package #:eikonal.harness.credentials.credentials)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition credentials-error (error)
  ((code :initarg :code :reader credentials-error-code))
  (:documentation
   "Base for every refusal the credential-reference seam authors itself.

CODE is the stable machine-readable tag — `:unimplemented-operation' — and is
what a caller routes on.  Every subclass reports the wording the original threw,
so a surface that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (credentials-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The provider hooks nothing overrides
;;; ---------------------------------------------------------------------------

(define-condition unimplemented-operation-error (credentials-error)
  ((object-class :initarg :object-class
                 :reader unimplemented-operation-error-object-class)
   (operation :initarg :operation
              :reader unimplemented-operation-error-operation))
  (:default-initargs :code :unimplemented-operation)
  (:documentation
   "A provider hook was called on a provider that implements nothing for it.

OBJECT-CLASS is the class the call reached and OPERATION is the hook's name,
each interpolated exactly as the original interpolated it.  The generic defaults
are here so a provider states the hooks it does implement by overriding them and
inherits a refusal for the rest.")
  (:report (lambda (condition stream)
             (format stream "~a does not implement ~a"
                     (unimplemented-operation-error-object-class condition)
                     (unimplemented-operation-error-operation condition)))))
