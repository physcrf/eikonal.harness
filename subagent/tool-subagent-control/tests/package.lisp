;;;; package.lisp --- the test package

(defpackage #:dsh.subagent.tool-subagent-control/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.core.agent
                #:+agents-service-name+
                #:agent
                #:agent-registry-enter
                #:agent-registry-get
                #:agent-status)
  (:import-from #:dsh.core.session
                #:session-create)
  (:import-from #:dsh.core.tools
                #:+empty-object+
                #:json-object-field)
  (:import-from #:dsh.subagent.subagent
                #:+subagents-service-name+
                #:is-adjacent-agent-send-message-tool)
  (:import-from #:dsh.subagent.tool-subagent-control
                #:+send-message-tool-name+
                #:+interrupt-agent-tool-name+
                #:+list-agents-tool-name+
                #:apply-tool-subagent-control
                #:apply-tool-subagent-list-agents
                #:interrupt-agent-tool-definition
                #:list-agents-tool-definition
                #:send-message-tool-definition)
  (:import-from #:dsh.test-support.agent-loop-testkit
                #:mount-agent-loop-test-dependencies)
  (:export #:run-tests))
