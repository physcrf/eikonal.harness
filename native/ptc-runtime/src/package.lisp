;;;; package.lisp --- package definition for the native PTC execution seam
;;;;
;;;; Port of EIKONAL.HARNESS.PTC-RUNTIME.PTC-RUNTIME.  One package for the module,
;;;; because upstream is one npm package with two entry points: the root, which
;;;; carries the service and the four exclusion tables, and `types.ts', which
;;;; carries the request, spec, and result vocabulary.  `types.ts' has no runtime
;;;; counterpart (see INDEX.LISP), so the native package is the root's namespace.
;;;;
;;;; Three families are imported rather than re-authored, because their identity is
;;;; what makes the transition work:
;;;;
;;;;   +PTC-RUNTIME-SERVICE-NAME+ is imported, not redefined
;;;;     It is the key a consumer resolves the service by.  The adapter's
;;;;     `:provide' alist maps the native service onto this exact symbol, so both
;;;;     sides must name one key.
;;;;
;;;;   The four exclusion tables are imported, not redefined
;;;;     A backend imports +RESERVED-BINDING-GLOBALS+ and its peers instead of
;;;;     re-declaring them; the tables are the portable-identifier contract.  Two
;;;;     packages spelling the same table would be two lists, and a backend that
;;;;     imported one would not enforce the other.  The membership predicates
;;;;     travel with the data for the same reason.
;;;;
;;;;   the condition family is imported, not re-authored
;;;;     The legacy providers still signal the legacy conditions, and native
;;;;     consumers catch them with the names this package exports.  Two packages
;;;;     spelling the same condition would be two classes, and no handler would
;;;;     catch the other one.
;;;;
;;;; The native service protocol is USEd because PTC-RUNTIME is a DEFINE-SERVICE
;;;; class whose ACTIVATE and DEACTIVATE are specializations, and the nine generic
;;;; functions are re-homed here: they are the seam this package owns.

(defpackage #:eikonal.harness.native.ptc-runtime
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.ptc-runtime.ptc-runtime
                ;; the key a consumer resolves the service by
                #:+ptc-runtime-service-name+
                ;; the four exclusion tables every backend shares
                #:+reserved-binding-globals+
                #:+reserved-error-members+
                #:+portable-reserved-words+
                #:+dunder-member+
                #:reserved-binding-global-p
                #:reserved-error-member-p
                #:portable-reserved-word-p
                #:dunder-member-p
                ;; the refusal family the legacy providers still signal
                #:ptc-runtime-error
                #:ptc-runtime-error-code
                #:unimplemented-operation-error
                #:unimplemented-operation-error-object-class
                #:unimplemented-operation-error-operation)
  (:export
   ;; the service name, re-exported so the tree's `:provide' mapping and every
   ;; consumer import name one symbol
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
