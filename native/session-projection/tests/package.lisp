;;;; package.lisp --- test package
;;;;
;;;; The tests reach the registry through the native package and the session log
;;;; through CORE.SESSION.  The native host is imported because the fixture is
;;;; the composition root: it states the hosted instantiation rule, mounts the
;;;; native service, and resolves it under the consumer-visible old key.

(defpackage #:eikonal.harness.native.session-projection/tests
  (:use #:cl #:fiveam #:host
        #:eikonal.harness.native.session-projection
        #:eikonal.harness.native.session)
        (:import-from #:eikonal.harness.native.config
          #:schema-array
          #:schema-const
          #:schema-natural
          #:schema-object
          #:schema-string
          #:schema-union)
  (:import-from #:eikonal.harness.native.host
                #:define-hosted-service
                #:host-service
                #:listener-capability)
  (:export #:run-tests))
