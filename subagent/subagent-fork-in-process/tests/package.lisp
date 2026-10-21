;;;; package.lisp --- the test package

(defpackage #:eikonal.harness.subagent.subagent-fork-in-process/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.llm.llm
                #:llm-adapter
                #:llm-register-adapter
                #:adapter-stream
                #:adapter-resolve-model)
  (:import-from #:eikonal.harness.core.agent
                #:agent-session)
  (:import-from #:eikonal.harness.core.session
                #:session-events
                #:session-inherited-event-count)
  (:import-from #:eikonal.harness.subagent.subagent
                #:subagent-provider-name
                #:subagent-provider-capabilities
                #:subagent-provider-inherits-parent-context-p
                #:subagent-provider-start
                #:subagent-provider-prepare-continuable
                #:subagent-result-stop-reason)
  (:import-from #:eikonal.harness.subagent.subagent-fork-in-process
                #:+fork-provider-name+
                #:completed-turn-prefix
                #:fork-provider
                #:validate-config)
  (:import-from #:eikonal.harness.jobs.jobs
                #:job-completion-await)
  (:import-from #:eikonal.harness.test-support.agent-loop-testkit
                #:mount-agent-loop-test-dependencies
                #:mount-agent-loop-test-harness
                #:harness.create)
  (:export #:run-tests))
