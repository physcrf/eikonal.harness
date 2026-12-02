;;;; package.lisp --- package definition
;;;;
;;;; Upstream is one npm package with two independently loadable plugins: the
;;;; root `send_message' / `interrupt_agent' pair and the `list-agents' subpath.
;;;; A Common Lisp package has no subpath exports, so both plugins are exported
;;;; from here — but they stay separately mountable, which is the point of the
;;;; split: a deployment can register continuation delivery without exposing
;;;; discovery.

(defpackage #:eikonal.harness.subagent.tool-subagent-control
  (:use #:cl)
  (:import-from #:schemastery
                #:schema-object
                #:schema-default
                #:schema-string
                #:schema-validate)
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
  (:import-from #:eikonal.harness.subagent.subagent
                #:+subagents-service-name+
                #:mark-adjacent-agent-send-message-tool
                #:subagent-runtime-interrupt
                #:subagent-runtime-list-children
                #:subagent-runtime-list-descendants
                #:subagent-runtime-send-message)
  (:export
   #:tool-subagent-control
   #:tool-subagent-list-agents
   #:+config-schema+
   #:+list-agents-config-schema+
   #:resolve-control-tool-names
   #:resolve-list-agents-tool-name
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
