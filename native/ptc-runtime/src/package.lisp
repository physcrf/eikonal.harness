;;;; package.lisp --- package definition for the native PTC execution seam
;;;;
;;;; Port of EIKONAL.HARNESS.PTC-RUNTIME.PTC-RUNTIME into the native package.  One
;;;; package for the module, because upstream is one npm package with two entry
;;;; points: the root, which carries the service and the four exclusion tables,
;;;; and `types.ts', which carries the request, spec, and result vocabulary.
;;;; `types.ts' has no runtime counterpart (see INDEX.LISP), so the native package
;;;; is the root's namespace.
;;;;
;;;; This package owns every name the retired source module published: the
;;;; service key, the four exclusion tables and their predicates, the condition
;;;; family, and the nine protocol generic functions.  There is no second package
;;;; spelling the same object, so a backend imports one shared table and a
;;;; consumer catches one condition class.
;;;;
;;;; The native service protocol is USEd because PTC-RUNTIME is a DEFINE-SERVICE
;;;; class whose ACTIVATE and DEACTIVATE are specializations.

(defpackage #:eikonal.harness.native.ptc-runtime
  (:use #:cl #:eikonal.harness.native.service)
  (:export
   ;; the service name
   #:+ptc-runtime-service-name+

   ;; the four exclusion tables every backend shares, and their predicates
   #:+reserved-binding-globals+
   #:+reserved-error-members+
   #:+portable-reserved-words+
   #:+dunder-member+
   #:reserved-binding-global-p
   #:reserved-error-member-p
   #:portable-reserved-word-p
   #:dunder-member-p

   ;; the native service and its constructor arguments
   #:ptc-runtime
   #:make-ptc-runtime
   #:ptc-runtime-disposers

   ;; the seam
   #:ptc-runtime-language
   #:ptc-runtime-program-format
   #:ptc-runtime-retains-state
   #:ptc-runtime-isolation
   #:ptc-runtime-execution-instructions
   #:ptc-runtime-sandbox-mode
   #:ptc-runtime-timeout
   #:ptc-runtime-resolve
   #:ptc-runtime-run

   ;; failures
   #:ptc-runtime-error
   #:ptc-runtime-error-code
   #:unimplemented-operation-error
   #:unimplemented-operation-error-object-class
   #:unimplemented-operation-error-operation))
