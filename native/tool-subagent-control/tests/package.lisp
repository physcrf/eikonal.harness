;;;; package.lisp --- the test package

(defpackage #:eikonal.harness.native.tool-subagent-control/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent
                #:agent-registry-enter
                #:agent-registry-get
                #:agent-status)
  (:import-from #:eikonal.harness.native.session
                #:session-create)
  (:import-from #:eikonal.harness.native.tools
                #:+empty-object+
                #:+tool-runtime-service-name+
                #:json-object-field)
  (:import-from #:eikonal.harness.native.subagent
                #:+subagents-service-name+
                #:is-adjacent-agent-send-message-tool)
  (:import-from #:eikonal.harness.native.tool-subagent-control
                #:+send-message-tool-name+
                #:+interrupt-agent-tool-name+
                #:+list-agents-tool-name+
                #:apply-tool-subagent-control
                #:apply-tool-subagent-list-agents
                #:interrupt-agent-tool-definition
                #:list-agents-tool-definition
                #:send-message-tool-definition)
  (:import-from #:eikonal.harness.test-support.agent-loop-testkit
                #:mount-agent-loop-test-dependencies)
  (:export #:run-tests))
