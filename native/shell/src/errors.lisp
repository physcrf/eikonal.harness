;;;; errors.lisp --- the refusal the bash execution seam authors on its own behalf
;;;;
;;;; Port of the bare `throw' an unimplemented abstract member would make in
;;;; `shell/shell/src/index.ts'.  Upstream the three members are TypeScript
;;;; `abstract' methods, so a provider that omits one is a build failure rather
;;;; than a runtime refusal; nothing is abstract in a dynamically typed language,
;;;; so each is a generic function whose base method signals.
;;;;
;;;; SHELL-ERROR and UNIMPLEMENTED-OPERATION-ERROR were the legacy package's,
;;;; imported by this one while the transition ran.  They are authored here now:
;;;; the legacy EIKONAL.HARNESS.SHELL.SHELL is gone, and one class means every
;;;; provider and consumer shares the condition family.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   A class and a code for the refusal, on a root of its own
;;;;     There is no condition upstream, so the class is new information rather
;;;;     than a ported shape.  SHELL-ERROR-CODE is the programmatic tag, on the
;;;;     pattern TERMINAL-ERROR-CODE and SUBPROCESS-ERROR-CODE set, and no caller
;;;;     parses a report.  The base inherits the bare `error' for the reason
;;;;     SUBPROCESS/SUBPROCESS's file header gives.
;;;;   The stand-in is one function for every member
;;;;     `resolve', `run', and `start' all refuse the same way, so %UNIMPLEMENTED
;;;;     is written once here — the first component loaded — and every base method
;;;;     reaches it.

(in-package #:eikonal.harness.native.shell)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition shell-error (error)
  ((code :initarg :code :reader shell-error-code))
  (:documentation
   "Base for every refusal the bash execution seam authors itself.

CODE is the stable machine-readable tag and is what a caller routes on.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (shell-error-code condition)))))

(define-condition unimplemented-operation-error (shell-error)
  ((object-class :initarg :object-class
                 :reader unimplemented-operation-error-object-class)
   (operation :initarg :operation
              :reader unimplemented-operation-error-operation))
  (:default-initargs :code :unimplemented-operation)
  (:documentation
   "A member of the executor or process interface was called on a provider that
implements nothing for it.

Upstream the members are TypeScript `abstract' methods and an interface, so a
provider that omits one is a build failure; here the member is a generic function
whose method on the class refuses.  OBJECT-CLASS is the class the call reached and
OPERATION is the member's name.")
  (:report (lambda (condition stream)
             (format stream "~a does not implement ~a"
                     (unimplemented-operation-error-object-class condition)
                     (unimplemented-operation-error-operation condition)))))

;;; ---------------------------------------------------------------------------
;;; The stand-in
;;; ---------------------------------------------------------------------------

(defun %unimplemented (object operation)
  "Report that OBJECT implements nothing for OPERATION."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of object))
         :operation operation))
