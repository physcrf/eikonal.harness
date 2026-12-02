;;;; package.lisp --- test package
;;;;
;;;; CORDIS and EIKONAL.HARNESS.CORE.SCOPE are used rather than qualified, because the
;;;; runtime cases mount plugins, listen on dispatches, and mint scopes at nearly
;;;; every assertion; the remaining neighbours are imported selectively, because
;;;; what these cases read from them is a handful of named entry points.

(defpackage #:eikonal.harness.native.tools/tests
  (:use #:cl #:fiveam #:cordis #:eikonal.harness.native.tools #:eikonal.harness.core.scope)
  (:import-from #:eikonal.harness.native.compat
                #:host-service
                #:native-context-plugin)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field
                #:json-stringify)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal
                #:make-abort-signal
                #:abort-signal-abort
                #:abort-signal-aborted-p)
  (:import-from #:eikonal.harness.native.llm
                #:harness.error
                #:harness.error.cause
                #:harness.error.code
                #:harness.error.message
                #:create-user-message
                #:encode-message)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-assemble)
  (:import-from #:eikonal.harness.native.session
                #:session-create
                #:session-append
                #:session-events
                #:session-id
                #:event-type
                #:event-data)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-id
                #:agent-session
                #:agent-inject)
  (:import-from #:eikonal.harness.native.ptc-runtime
                #:+ptc-runtime-service-name+
                #:ptc-runtime
                #:ptc-runtime-language
                #:ptc-runtime-isolation
                #:ptc-runtime-program-format
                #:ptc-runtime-resolve
                #:ptc-runtime-run
                #:ptc-runtime-sandbox-mode
                #:ptc-runtime-timeout)
  (:import-from #:eikonal.harness.native.sandbox
                #:validate-escalation-args)
  (:export #:run-tests))
