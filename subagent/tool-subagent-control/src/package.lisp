;;;; package.lisp --- package definition
;;;;
;;;; Upstream is one npm package with two independently loadable plugins: the
;;;; root `send_message' / `interrupt_agent' pair and the `list-agents' subpath.
;;;; A Common Lisp package has no subpath exports, so both plugins are exported
;;;; from here — but they stay separately mountable, which is the point of the
;;;; split: a deployment can register continuation delivery without exposing
;;;; discovery.

(defpackage #:dsh.subagent.tool-subagent-control
  (:use #:cl)
  (:import-from #:dsh.core.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:json-object-field
                #:tool-runtime-register)
  (:import-from #:dsh.subagent.subagent
                #:+subagents-service-name+
                #:mark-adjacent-agent-send-message-tool
                #:subagent-runtime-interrupt
                #:subagent-runtime-send-message)
  (:export
   #:+send-message-tool-name+
   #:+interrupt-agent-tool-name+
   #:send-message-tool-definition
   #:interrupt-agent-tool-definition
   #:apply-tool-subagent-control))
