;;;; package.lisp --- the test package

(defpackage #:eikonal.harness.native.subagent-fork-in-process/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.config
    #:config-type-error)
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
  (:import-from #:eikonal.harness.native.subagent
                #:+subagents-service-name+
                #:subagent-provider-p
                #:subagent-provider-name
                #:subagent-provider-capabilities
                #:subagent-provider-inherits-parent-context-p
                #:subagent-provider-start
                #:subagent-provider-prepare-continuable
                #:subagent-result-stop-reason
                #:subagent-runtime
                #:subagent-runtime-get-provider)
  (:import-from #:eikonal.harness.native.subagent-fork-in-process
                #:+fork-provider-name+
                #:completed-turn-prefix
                #:fork-provider
                #:subagent-fork-in-process-config
                #:make-subagent-fork-in-process-config
                #:subagent-fork-in-process-config-provider-name
                #:apply-subagent-fork-in-process
                #:subagent-fork-in-process-service
                #:make-subagent-fork-in-process-service
                #:subagent-fork-in-process-service-runtime
                #:subagent-fork-in-process-service-configuration
               )
  (:import-from #:eikonal.harness.native.service
                #:activate)
  (:import-from #:eikonal.harness.native.jobs
                #:job-completion-await)
  (:import-from #:eikonal.harness.test-support.agent-loop-testkit
                #:mount-agent-loop-test-dependencies
                #:mount-agent-loop-test-harness
                #:harness.create)
  (:export #:run-tests))
