;;;; internal.lisp --- continuation markers and host adapters
;;;;
;;;; Port of `packages/subagent/subagent/src/internal.ts'.  The markers and host
;;;; adapters that sit outside the public Service Definition and the
;;;; model-facing Agent messaging contract.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A tool definition is marked by an extra plist member
;;;;     `Object.defineProperty(definition, Symbol.for(…), { value: true })'
;;;;     installs a symbol-keyed non-enumerable property on the definition
;;;;     object without touching its model-visible schema.  A definition is a
;;;;     plist here, so the equivalent is a distinguished keyword member added at
;;;;     the front; the model-visible members are untouched.
;;;;   The host adapter calls a generic function, not a symbol-keyed method
;;;;     `runtime[deliverSubagentPrompt](…)' reaches a method installed under a
;;;;     process-stable symbol.  Here the deliverer is the generic function
;;;;     SUBAGENT-RUNTIME-DELIVER-PROMPT, whose only method the runtime adds — the
;;;;     process-stable-symbol trick exists to reach a member across module
;;;;     instances, which a Common Lisp generic function does intrinsically.
;;;;   The delivery is synchronous
;;;;     The original answers `Promise<MessageId>'; there is no event loop here,
;;;;     so the accepted message's inbox id is answered directly.

(in-package #:dsh.subagent.subagent)

(defparameter +adjacent-agent-send-message-tool-key+
  :dsh.subagent/adjacent-agent-send-message-tool
  "The distinguished member that marks the standard adjacent-Agent messaging tool.

Stands in for the original's `Symbol.for(\"dsh.subagent.adjacentAgentSendMessageTool\")'.")

(defun mark-adjacent-agent-send-message-tool (definition)
  "Mark DEFINITION as the standard adjacent-Agent messaging tool.

Answers the same definition with its internal identity installed, leaving the
model-visible schema unchanged."
  (list* +adjacent-agent-send-message-tool-key+ t definition))

(defun is-adjacent-agent-send-message-tool (definition)
  "Whether DEFINITION is the standard adjacent-Agent messaging tool."
  (and definition
       (eq t (getf definition +adjacent-agent-send-message-tool-key+))
       t))

(defgeneric subagent-runtime-deliver-prompt
    (runtime parent child-id content source signal delivery)
  (:documentation
   "Deliver one host-protocol message to a durable direct child without exposing
another Service operation.

RUNTIME owns continuation residency; PARENT is the exact live direct parent
authorizing delivery; CHILD-ID a durable direct-child session id; CONTENT the
host-authored content blocks; SOURCE the durable host-protocol source descriptor;
SIGNAL the caller's cancellation before inbox acceptance; and DELIVERY :QUEUE or
:STEER.  Answers the accepted message's inbox id, or NIL when the child admitted
nothing.  The only method is added by SUBAGENT-RUNTIME (see index.lisp), which is
the original's `runtime[deliverSubagentPrompt]'."))

(defun queue-host-subagent-prompt (runtime parent child-id content source signal)
  "Queue one host-protocol message, answering its accepted inbox id."
  (subagent-runtime-deliver-prompt runtime parent child-id content source signal :queue))

(defun steer-host-subagent-prompt (runtime parent child-id content source signal)
  "Steer one host-protocol message at the nearest step, answering its inbox id."
  (subagent-runtime-deliver-prompt runtime parent child-id content source signal :steer))