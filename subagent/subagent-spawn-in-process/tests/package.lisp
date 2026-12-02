;;;; package.lisp --- the test package

(defpackage #:eikonal.harness.subagent.subagent-spawn-in-process/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.llm
                #:llm-adapter
                #:llm-register-adapter
                #:adapter-stream
                #:adapter-resolve-model)
  (:import-from #:eikonal.harness.native.agent
                #:agent-session)
  (:import-from #:eikonal.harness.native.session
                #:session-events
                #:session-inherited-event-count)
  (:import-from #:eikonal.harness.subagent.subagent
                #:subagent-provider-name
                #:subagent-provider-capabilities
                #:subagent-provider-inherits-parent-context-p
                #:subagent-provider-start
                #:subagent-provider-prepare-continuable
                #:subagent-result-stop-reason)
  (:import-from #:eikonal.harness.subagent.subagent-spawn-in-process
                #:+spawn-provider-name+
                #:spawn-provider
                #:validate-config)
  (:import-from #:eikonal.harness.native.jobs
                #:job-completion-await)
  (:import-from #:eikonal.harness.test-support.agent-loop-testkit
                #:mount-agent-loop-test-dependencies
                #:mount-agent-loop-test-harness
                #:harness.create)
  (:export #:run-tests))
