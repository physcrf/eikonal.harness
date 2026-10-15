;;;; package.lisp --- the test package

(defpackage #:dsh.subagent.subagent-in-process-driver/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.llm.llm
                #:llm-adapter
                #:llm-register-adapter
                #:adapter-stream
                #:adapter-resolve-model)
  (:import-from #:dsh.core.agent
                #:agent-followup
                #:agent-session
                #:agent-ctx)
  (:import-from #:dsh.core.session
                #:session-events
                #:event-type
                #:event-data
                #:session-header
                #:session-header-delegation-depth
                #:session-inherited-event-count)
  (:import-from #:dsh.subagent.subagent
                #:subagent-run-run-id
                #:subagent-run-local-agent
                #:subagent-run-result
                #:subagent-result-stop-reason
                #:subagent-result-output
                #:subagent-result-structured-p
                #:subagent-result-structured
                #:snapshot-subagent-descriptor)
  (:import-from #:dsh.core.tools
                #:json-object-field)
  (:import-from #:dsh.subagent.subagent-in-process-driver
                #:start-in-process-run
                #:to-stop-reason
                #:read-result
                #:+structured-output-tool+)
  (:import-from #:dsh.jobs.jobs
                #:job-completion-await)
  (:import-from #:dsh.util.timeout
                #:make-abort-signal
                #:abort-signal-abort)
  (:import-from #:dsh.util.json
                #:json-stringify)
  (:import-from #:dsh.test-support.agent-loop-testkit
                #:mount-agent-loop-test-dependencies
                #:mount-agent-loop-test-harness
                #:agent-loop-test-harness
                #:harness-create)
  (:export #:run-tests))
