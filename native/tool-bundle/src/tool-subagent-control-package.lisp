;;;; package.lisp --- package definition
;;;;
;;;; Upstream is one npm package with two independently loadable plugins: the
;;;; root `send_message' / `interrupt_agent' pair and the `list-agents' subpath.
;;;; A Common Lisp package has no subpath exports, so both plugins are exported
;;;; from here — but they stay separately mountable, which is the point of the
;;;; split: a deployment can register continuation delivery without exposing
;;;; discovery.

(defpackage #:eikonal.harness.native.tool-subagent-control
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
                #:defconfig)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent-id
                #:agent-registry-get
                #:agent-status)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:json-object-field
                #:tool-runtime-register
                #:tool-definition-plist
                #:tool-argument-raw)
  (:import-from #:eikonal.harness.native.subagent
                #:+subagents-service-name+
                #:mark-adjacent-agent-send-message-tool
                #:subagent-runtime-interrupt
                #:subagent-runtime-list-children
                #:subagent-runtime-list-descendants
                #:subagent-runtime-send-message)
  (:export
   #:tool-subagent-control
   #:tool-subagent-control-service
   #:make-tool-subagent-control-service
   #:tool-subagent-control-service-context
   #:tool-subagent-control-service-tools
   #:tool-subagent-control-service-subagents
   #:tool-subagent-control-service-configuration
   #:tool-subagent-list-agents
   #:tool-subagent-list-agents-service
   #:make-tool-subagent-list-agents-service
   #:tool-subagent-list-agents-service-context
   #:tool-subagent-list-agents-service-tools
   #:tool-subagent-list-agents-service-subagents
   #:tool-subagent-list-agents-service-agents
   #:tool-subagent-list-agents-service-configuration
   #:tool-subagent-control-config
   #:make-tool-subagent-control-config
   #:tool-subagent-control-config-send-message-tool-name
   #:tool-subagent-control-config-interrupt-agent-tool-name
   #:tool-subagent-list-agents-config
   #:make-tool-subagent-list-agents-config
   #:tool-subagent-list-agents-config-tool-name
   #:+send-message-tool-name+
   #:+interrupt-agent-tool-name+
   #:+list-agents-tool-name+
   #:send-message-tool-definition
   #:interrupt-agent-tool-definition
   #:list-agents-tool-definition
   #:apply-tool-subagent-control
   #:apply-tool-subagent-list-agents)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent
                #:execution-signal))
