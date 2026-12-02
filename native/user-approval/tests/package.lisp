;;;; package.lisp --- test package
;;;;
;;;; The native package is used, because the service, its constructor arguments,
;;;; its readers, and its two closed vocabularies are resolved by the names a
;;;; consumer would read.
;;;;
;;;; The compat bridge is imported because the fixture mounts the native service
;;;; through NATIVE-CONTEXT-PLUGIN with a `:provide' mapping: the projection
;;;; registry and the optional prompt registry the service takes as constructor
;;;; arguments are resolved with HOST-SERVICE, and the instance is read back under
;;;; the same service key the legacy module exports.
;;;;
;;;; Five packages are imported from rather than used.  EIKONAL.HARNESS.CORE.AGENT is
;;;; needed for the live agent the service asks about and for the injection the
;;;; policy switch queues, so importing its class and generic keeps the assembly
;;;; fixture's own vocabulary out of scope.  EIKONAL.HARNESS.CORE.SCOPE
;;;; mints the agent-scoped contexts the dispatch cases route through,
;;;; EIKONAL.HARNESS.CORE.SYSTEM-PROMPT is the registry the request-time contribution
;;;; joins, EIKONAL.HARNESS.NATIVE.LLM is what a queued notice is read back with,
;;;; and EIKONAL.HARNESS.UTIL.TIMEOUT supplies the abort signal the platform would
;;;; have given the original.

(defpackage #:eikonal.harness.native.user-approval/tests
  (:use #:cl #:fiveam #:cordis
        #:eikonal.harness.native.user-approval
        #:eikonal.harness.core.session)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-inject)
  (:import-from #:eikonal.harness.core.scope
                #:carrier-key-of
                #:create-scope
                #:scope-ctx)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt
                #:system-prompt-assemble)
  (:import-from #:eikonal.harness.native.llm
                #:message-content
                #:message-source)
  (:import-from #:eikonal.harness.native.compat
                #:host-service
                #:native-context-plugin)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:export #:run-tests))
