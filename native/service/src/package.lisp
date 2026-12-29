;;;; package.lisp --- the native service protocol
;;;;
;;;; The native service protocol of docs/native-architecture.md (I3/I5).  The
;;;; vocabulary is small on purpose: a service is an object, its dependencies
;;;; are named services, and the context owns the start/stop order.  There is no registry lookup by string and no
;;;; lifecycle hook beyond the four generic functions below.

(defpackage #:eikonal.harness.native.service
  (:use #:cl)
  (:export
   ;; service
   #:service #:service-p
   #:service-name #:service-dependencies #:service-dependency-names
   #:service-owner #:service-active-p
   #:define-service
   ;; the disposable-service mixin and its registration helpers
   #:disposable-service-mixin
   #:service-disposers #:service-add-disposer #:service-add-disposers
   #:service-clear-disposers #:service-remove-disposer
   ;; lifecycle
   #:activate #:deactivate #:migrate-state #:reload-service
   ;; context
   #:service-context #:make-service-context #:service-context-p
   #:context-register #:context-service #:context-service-names
   #:context-start #:context-stop #:context-reload #:context-started-p
   #:context-order
   ;; conditions
   #:service-error #:service-error-message
   #:unimplemented-operation-condition
   #:unimplemented-operation-error-object-class
   #:unimplemented-operation-error-operation
   #:missing-dependency #:missing-dependency-service #:missing-dependency-dependency
   #:duplicate-service #:duplicate-service-name
   #:dependency-cycle #:dependency-cycle-services
   #:context-already-started #:service-not-active
   #:service-activation-failed #:service-activation-failed-service
   #:service-activation-failed-cause
   #:retry-service #:skip-service #:abort-start
   #:unknown-service #:unknown-service-name))
