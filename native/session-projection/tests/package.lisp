;;;; package.lisp --- test package
;;;;
;;;; The tests reach the registry through the native package and the session log
;;;; through CORE.SESSION.  The compat bridge is imported because the fixture is
;;;; the composition root: it states the hosted instantiation rule, mounts the
;;;; native service, and resolves it under the consumer-visible old key.

(defpackage #:eikonal.harness.native.session-projection/tests
  (:use #:cl #:fiveam #:cordis
        #:eikonal.harness.native.session-projection
        #:eikonal.harness.native.session)
        (:import-from #:eikonal.harness.native.config
          #:schema-array
          #:schema-const
          #:schema-natural
          #:schema-object
          #:schema-string
          #:schema-union)
  (:import-from #:eikonal.harness.native.compat
                #:define-hosted-service
                #:host-service
                #:listener-capability
                #:native-context-plugin)
  (:export #:run-tests))
