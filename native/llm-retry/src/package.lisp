;;;; package.lisp --- package definition
;;;;
;;;; The retry policy's own two files read four neighbours: the policy vocabulary
;;;; EIKONAL.HARNESS.LLM.LLM resolved from each provider registration, the plugin protocol and
;;;; logger of CORDIS, the session log and agent accessor the listener writes
;;;; through, and the projection registry the retry count is kept in.  A handful of
;;;; names is not a vocabulary to adopt wholesale, so each is imported rather than
;;;; `:use'd — the reading EIKONAL.HARNESS.COMPACTION.COMPACTION-IMAGE-OFFLOAD and
;;;; EIKONAL.HARNESS.SESSION.SESSION-PROJECTION already take.
;;;;
;;;; The abort signal stays package-qualified in RETRY.LISP and PLUGIN.LISP, which
;;;; is the same reading EIKONAL.HARNESS.UTIL.TIMEOUT's other callers take.

(defpackage #:eikonal.harness.native.llm-retry
  (:use #:eikonal.harness.native.service #:cl)
  (:import-from #:eikonal.harness.native.llm
                #:retry-policy-mode
                #:retry-policy-max-retries
                #:retry-policy-retryable-codes
                #:retry-policy-initial-delay-ms
                #:retry-policy-max-delay-ms
                #:retry-policy-jitter-ratio)
  (:import-from #:cordis
                #:context-effect
                #:context-get
                #:context-logger
                #:context-on
                #:defplugin
                #:logger-warn)
  (:import-from #:eikonal.harness.native.session
                #:event-data
                #:event-type
                #:session-append)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent-session)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:make-projection-definition
                #:session-projection-registry-register
                #:projection-handle-state-of
                #:session-projection-registry-state-of)
  (:import-from #:eikonal.harness.native.config
                #:schema-dict
                #:schema-is
                #:schema-natural
                #:schema-object
                #:schema-required
                #:schema-string)
  (:export
   ;; the durable records a scheduled retry writes
   #:+retry-event+
   #:+retry-started-event+
   ;; one route policy's identity, and the state entry keyed by it
   #:retry-policy-key
   #:retry-state-key
   ;; the delay one attempt waits
   #:local-delay
   ;; the decision
   #:recover-request-error
   ;; the plugin, the retry-count projection it registers, and that projection's key
   #:llm-retry
   #:+llm-retry-projection-key+
   #:+llm-retry-projection-definition+
   #:apply-llm-retry-projection
   #:llm-retry-service #:make-llm-retry-service
   #:llm-retry-service-context #:llm-retry-service-registry
   #:llm-retry-service-logger #:llm-retry-service-configuration
   #:llm-retry-service-disposers))
