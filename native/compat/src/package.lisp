;;;; package.lisp --- the bridge between the native kernel and cordis

(defpackage #:eikonal.harness.native.compat
  (:use #:cl #:eikonal.harness.native.service)
  (:export
   ;; native services inside a cordis tree
   #:native-context-plugin
   #:native-context-plugin-native
   #:instantiate-hosted-service
   #:define-hosted-service
   #:listener-capability #:emitter-capability #:host-service
   ;; cordis plugins inside a native tree
   #:cordis-context-service
   #:make-cordis-context-service
   #:cordis-context-service-context
   #:cordis-context-service-plugins
   #:cordis-context-service-plugin-classes))
