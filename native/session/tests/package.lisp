;;;; package.lisp --- test package
;;;;
;;;; The tests reach the session log and the store through the native package,
;;;; and CORE.SCOPE for the scope carrier the dispatcher is filtered by.  The
;;;; native host is imported because the fixture is the composition root: it
;;;; states the hosted instantiation rule, mounts the native store service, and
;;;; resolves it under the consumer-visible key the store itself names.

(defpackage #:eikonal.harness.native.session/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.session #:eikonal.harness.native.llm #:eikonal.harness.core.scope
        #:eikonal.harness.util.values)
  ;; The host's logger MESSAGE is not the LLM typed MESSAGE, so the two
  ;; vocabularies cannot be USEd together; the four names the fixture calls are
  ;; imported explicitly.
  (:import-from #:eikonal.harness.native.host
                #:context-on
                #:fiber-dispose
                #:make-context
                #:message-args)
  (:import-from #:eikonal.harness.native.host
                #:define-hosted-service
                #:host-service)
  (:export #:run-tests))
