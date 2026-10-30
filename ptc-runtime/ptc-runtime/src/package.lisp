;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with two
;;;; entry points: the root, which carries the service and the four exclusion
;;;; tables, and `types.ts', which carries the request, spec, and result
;;;; vocabulary.
;;;;
;;;; `types.ts' has no runtime counterpart.  Every member it declares belongs to
;;;; a plain object crossing this seam, so there is no interface to turn into an
;;;; abstract class and no value shape to give a reader here: the shapes are
;;;; recorded on PTC-RUNTIME-RESOLVE and PTC-RUNTIME-RUN, the two methods that
;;;; read and write them.  Accessors land with the first consumer that reads one.
;;;;
;;;; Nothing is imported from a neighbour.  `SandboxMode' is the only outside name
;;;; the module mentions and it is a type-level alias for three keywords, which
;;;; PTC-RUNTIME-SANDBOX-MODE's docstring spells out.

(defpackage #:eikonal.harness.ptc-runtime.ptc-runtime
  (:use #:cl)
  (:export
   ;; the service name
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

   ;; the seam
   #:ptc-runtime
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
