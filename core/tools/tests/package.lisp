;;;; package.lisp --- test package
;;;;
;;;; CORDIS and DSH.CORE.SCOPE are used rather than qualified, because the
;;;; runtime cases mount plugins, listen on dispatches, and mint scopes at nearly
;;;; every assertion; the remaining neighbours are imported selectively, because
;;;; what these cases read from them is a handful of named entry points.

(defpackage #:dsh.core.tools/tests
  (:use #:cl #:fiveam #:cordis #:dsh.core.tools #:dsh.core.scope)
  (:import-from #:dsh.util.values
                #:deep-equal-json)
  (:import-from #:dsh.util.json
                #:+empty-object+
                #:json-object-field
                #:json-stringify)
  (:import-from #:dsh.util.timeout
                #:make-abort-signal
                #:abort-signal-abort
                #:abort-signal-aborted-p)
  (:import-from #:dsh.llm.llm
                #:harness-error
                #:harness-error-code
                #:harness-error-message
                #:create-user-message)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-assemble)
  (:import-from #:dsh.core.session
                #:session-create
                #:session-append
                #:session-events
                #:session-id
                #:event-type
                #:event-data)
  (:import-from #:dsh.core.agent
                #:agent
                #:agent-id
                #:agent-session
                #:agent-inject)
  (:import-from #:dsh.ptc-runtime.ptc-runtime
                #:+ptc-runtime-service-name+
                #:ptc-runtime
                #:ptc-runtime-language
                #:ptc-runtime-isolation
                #:ptc-runtime-run)
  (:import-from #:dsh.sandbox.sandbox
                #:validate-escalation-args)
  (:export #:run-tests))