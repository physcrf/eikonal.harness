;;;; package.lisp --- the test package

(defpackage #:dsh.subagent.subagent-fork-in-process/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.llm.llm
                #:llm-adapter
                #:llm-register-adapter
                #:adapter-stream
                #:adapter-resolve-model)
  (:import-from #:dsh.core.agent
                #:agent-session)
  (:import-from #:dsh.core.session
                #:session-events
                #:session-inherited-event-count)
  (:import-from #:dsh.subagent.subagent
                #:subagent-provider-name
                #:subagent-provider-capabilities
                #:subagent-provider-inherits-parent-context-p
                #:subagent-provider-start
                #:subagent-provider-prepare-continuable
                #:subagent-result-stop-reason)
  (:import-from #:dsh.subagent.subagent-fork-in-process
                #:+fork-provider-name+
                #:completed-turn-prefix
                #:fork-provider
                #:validate-config)
  (:import-from #:dsh.jobs.jobs
                #:job-completion-await)
  (:import-from #:dsh.test-support.agent-loop-testkit
                #:mount-agent-loop-test-dependencies
                #:mount-agent-loop-test-harness
                #:harness-create)
  (:export #:run-tests))
