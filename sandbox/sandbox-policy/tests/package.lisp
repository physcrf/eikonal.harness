;;;; package.lisp --- test package
;;;;
;;;; The source package is used, because the service, its readers, and its mode
;;;; vocabulary are resolved by the names a consumer would read.
;;;;
;;;; Three packages are imported from rather than used.  DSH.CORE.AGENT is needed
;;;; only for the live agent this module reads a session from, so importing its
;;;; class and reader keeps `assemble-context-for''s own vocabulary out of scope.
;;;; DSH.CORE.SYSTEM-PROMPT is the registry the request-time contribution joins,
;;;; and DSH.SESSION.SESSION-PROJECTION is the registry the fold registers with;
;;;; in both cases the test mounts the service by its class name, so the name has
;;;; to be the provider's own symbol rather than a fresh one in this package.

(defpackage #:dsh.sandbox.sandbox-policy/tests
  (:use #:cl #:fiveam #:cordis
        #:dsh.sandbox.sandbox-policy
        #:dsh.core.session)
  (:import-from #:dsh.core.agent
                #:agent
                #:agent-session)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+
                #:render-context-snapshot
                #:render-prompt
                #:system-prompt
                #:system-prompt-assemble)
  (:import-from #:dsh.session.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry
                #:session-projection-registry-state-of)
  (:export #:run-tests))
