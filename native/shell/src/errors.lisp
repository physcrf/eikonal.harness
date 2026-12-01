;;;; errors.lisp --- the refusal the bash execution seam authors on its own behalf
;;;;
;;;; Port of the bare `throw' an unimplemented abstract member would make in
;;;; `shell/shell/src/index.ts'.  Upstream the three members are TypeScript
;;;; `abstract' methods, so a provider that omits one is a build failure rather
;;;; than a runtime refusal; nothing is abstract in a dynamically typed language,
;;;; so each is a generic function whose base method signals.
;;;;
;;;; SHELL-ERROR and UNIMPLEMENTED-OPERATION-ERROR are the legacy package's,
;;;; imported and re-exported by PACKAGE.LISP: the still-loaded providers and the
;;;; legacy base methods signal that exact family, and a second class under this
;;;; package would be an unrelated type no shared HANDLER-CASE could catch.  What
;;;; stays here is the stand-in the three native base methods reach.

(in-package #:eikonal.harness.native.shell)

;;; ---------------------------------------------------------------------------
;;; The stand-in
;;; ---------------------------------------------------------------------------

(defun %unimplemented (object operation)
  "Report that OBJECT implements nothing for OPERATION."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of object))
         :operation operation))
