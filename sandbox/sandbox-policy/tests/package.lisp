;;;; package.lisp --- test package
;;;;
;;;; The source package is used, because the service, its readers, and its mode
;;;; vocabulary are resolved by the names a consumer would read.
;;;;
;;;; Three packages are imported from rather than used.  EIKONAL.HARNESS.CORE.AGENT is needed
;;;; only for the live agent this module reads a session from, so importing its
;;;; class and reader keeps `assemble-context-for''s own vocabulary out of scope.
;;;; EIKONAL.HARNESS.CORE.SYSTEM-PROMPT is the registry the request-time contribution joins,
;;;; and EIKONAL.HARNESS.SESSION.SESSION-PROJECTION is the registry the fold registers with;
;;;; in both cases the test mounts the service by its class name, so the name has
;;;; to be the provider's own symbol rather than a fresh one in this package.

(defpackage #:eikonal.harness.sandbox.sandbox-policy/tests
  (:use #:cl #:fiveam #:cordis
        #:eikonal.harness.sandbox.sandbox-policy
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
  (:export #:run-tests))
