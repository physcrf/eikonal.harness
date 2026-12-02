;;;; package.lisp --- test package
;;;;
;;;; The native package is used, because the service, its readers, and its mode
;;;; vocabulary are resolved by the names a consumer would read.  The testkit is
;;;; imported because the native service is mounted through the compat adapter
;;;; rather than as the source Cordis plugin.
;;;;
;;;; EIKONAL.HARNESS.CORE.AGENT is needed only for the live agent this module reads
;;;; a session from, so importing its class and reader keeps
;;;; `assemble-context-for''s own vocabulary out of scope.
;;;; EIKONAL.HARNESS.CORE.SYSTEM-PROMPT is the registry the request-time contribution
;;;; joins, and EIKONAL.HARNESS.NATIVE.SESSION-PROJECTION is the registry the fold
;;;; registers with; in both cases the test mounts the service by its native
;;;; constructor and reads it under the consumer-visible name.

(defpackage #:eikonal.harness.native.sandbox-policy/tests
  (:use #:cl #:fiveam #:cordis
        #:eikonal.harness.native.sandbox-policy
        #:eikonal.harness.core.session)
  (:import-from #:eikonal.harness.core.agent
                #:agent
                #:agent-session)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:render-context-snapshot
                #:render-prompt
                #:system-prompt
                #:system-prompt-assemble)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry
                #:session-projection-registry-state-of)
  (:import-from #:eikonal.harness.test-support.session-projection-testkit
                #:mount-native-session-projection)
  (:import-from #:eikonal.harness.test-support.sandbox-policy-testkit
                #:mount-native-sandbox-policy)
  (:export #:run-tests))
