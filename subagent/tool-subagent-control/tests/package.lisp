;;;; package.lisp --- the test package

(defpackage #:dsh.subagent.tool-subagent-control/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.core.tools
                #:json-object-field)
  (:import-from #:dsh.subagent.subagent
                #:+subagents-service-name+
                #:is-adjacent-agent-send-message-tool)
  (:import-from #:dsh.subagent.tool-subagent-control
                #:+send-message-tool-name+
                #:+interrupt-agent-tool-name+
                #:apply-tool-subagent-control
                #:interrupt-agent-tool-definition
                #:send-message-tool-definition)
  (:import-from #:dsh.test-support.agent-loop-testkit
                #:mount-agent-loop-test-dependencies)
  (:export #:run-tests))
