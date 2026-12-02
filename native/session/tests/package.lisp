;;;; package.lisp --- test package
;;;;
;;;; The tests reach the session log and the store through the native package,
;;;; and CORE.SCOPE for the scope carrier the dispatcher is filtered by.  The
;;;; compat bridge is imported because the fixture is the composition root: it
;;;; states the hosted instantiation rule, mounts the native store service, and
;;;; resolves it under the consumer-visible key the store itself names.

(defpackage #:eikonal.harness.native.session/tests
  (:use #:cl #:fiveam #:cordis #:eikonal.harness.native.session #:eikonal.harness.native.llm #:eikonal.harness.core.scope
        #:eikonal.harness.util.values)
  (:import-from #:eikonal.harness.native.compat
                #:define-hosted-service
                #:host-service
                #:native-context-plugin)
  (:export #:run-tests))
