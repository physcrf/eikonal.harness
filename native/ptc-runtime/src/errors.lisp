;;;; errors.lisp --- the refusal a runtime that implements nothing returns
;;;;
;;;; Port of the one plain throw in `packages/ptc-runtime/ptc-runtime/src'.  The
;;;; original declares `language', `isolation', `resolve' and `run' as
;;;; `abstract', so an unimplemented one is a compile-time obligation there.
;;;; Nothing is abstract in a dynamically typed language, so the port puts a
;;;; default method on the base class that refuses, and this file names that
;;;; refusal.  The other three members — execution instructions, sandbox mode and
;;;; timeout — have real defaults and never reach it.
;;;;
;;;; The original throws a bare `Error' at it, which carries no type, so the
;;;; class is new information rather than a ported shape: the base inherits the
;;;; bare `error' rather than a framework class, because the original matches
;;;; failures with `instanceof HarnessError' and an `error' that is not one
;;;; answers `undefined' there.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   A class and a code, on a root of its own
;;;;     UNIMPLEMENTED-OPERATION-ERROR carries `:unimplemented-operation', and
;;;;     PTC-RUNTIME-ERROR-CODE is the programmatic tag on the pattern
;;;;     SETTINGS-ERROR-CODE set; no caller parses a report.  The base is named
;;;;     for the module, as every sibling module's base is.
;;;;   A report is derived from the condition's own slots
;;;;     The refusal names the class the call reached and the hook it asked for,
;;;;     so both are slots and the report is computed from them: one place a
;;;;     message can be wrong instead of two.

(in-package #:eikonal.harness.native.ptc-runtime)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition ptc-runtime-error (error)
  ((code :initarg :code :reader ptc-runtime-error-code))
  (:documentation
   "Base for every refusal the PTC execution seam authors itself.

CODE is the stable machine-readable tag — `:unimplemented-operation' — and is
what a caller routes on.  Every subclass reports the wording the original threw,
so a surface that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (ptc-runtime-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The interface members nothing overrides
;;; ---------------------------------------------------------------------------

(define-condition unimplemented-operation-error (ptc-runtime-error)
  ((object-class :initarg :object-class
                 :reader unimplemented-operation-error-object-class)
   (operation :initarg :operation
              :reader unimplemented-operation-error-operation))
  (:default-initargs :code :unimplemented-operation)
  (:documentation
   "An interface member was read on a runtime that implements nothing for it.

OBJECT-CLASS is the class the call reached and OPERATION is the member's name,
each interpolated exactly as the original interpolated it.  The generic defaults
are here so a backend states the members it does implement by overriding them and
inherits a refusal for the rest.")
  (:report (lambda (condition stream)
             (format stream "~a does not implement ~a"
                     (unimplemented-operation-error-object-class condition)
                     (unimplemented-operation-error-operation condition)))))

(defun %unimplemented (runtime operation)
  "Report that RUNTIME implements nothing for OPERATION."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of runtime))
         :operation operation))
