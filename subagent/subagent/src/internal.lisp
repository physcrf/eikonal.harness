;;;; internal.lisp --- continuation markers and host adapters
;;;;
;;;; Port of `packages/subagent/subagent/src/internal.ts'.  The markers and host
;;;; adapters that sit outside the public Service Definition and the
;;;; model-facing Agent messaging contract.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A tool definition is marked through an identity table, not a member
;;;;     `Object.defineProperty(definition, Symbol.for(…), { value: true })'
;;;;     installs a symbol-keyed non-enumerable property on the definition
;;;;     object without touching its model-visible schema, and answers that very
;;;;     object.  A definition is a plist here, so it has no comparable place to
;;;;     hide a member: a keyword added at the front would be visible to every
;;;;     walker of the definition, and one appended at the end would be shared by
;;;;     every list sharing that tail.  The mark is therefore an entry in the EQ
;;;;     table *ADJACENT-AGENT-SEND-MESSAGE-TOOLS*, keyed by the definition
;;;;     object itself — invisible to the definition's own members, seen by every
;;;;     holder of the same object, and not inherited by a copy, which are exactly
;;;;     the three properties the property definition provides.  An entry keeps its
;;;;     definition alive for the life of the image where the property would die
;;;;     with its object; a definition lives for the life of its composition, so
;;;;     the table is not weakened.
;;;;   Nothing installs the mark in this port, and nothing registers the tool
;;;;     The original's only caller is `tool-subagent-control', which registers the
;;;;     marked `send_message' definition.  That package and the port's other
;;;;     model-facing subagent tools are not ported, and no package registers a
;;;;     `send_message' tool, so IS-ADJACENT-AGENT-SEND-MESSAGE-TOOL answers NIL
;;;;     throughout the shipped composition and the return guidance it gates (see
;;;;     CONTINUATION.LISP) is never appended.  Both entry points stay exported for
;;;;     a host that registers the standard tool the way the original does.
;;;;   The host adapter calls a generic function, not a symbol-keyed method
;;;;     `runtime[deliverSubagentPrompt](…)' reaches a method installed under a
;;;;     process-stable symbol.  Here the deliverer is the generic function
;;;;     SUBAGENT-RUNTIME-DELIVER-PROMPT, whose only method the runtime adds — the
;;;;     process-stable-symbol trick exists to reach a member across module
;;;;     instances, which a Common Lisp generic function does intrinsically.
;;;;   The delivery is synchronous
;;;;     The original answers `Promise<MessageId>'; there is no event loop here,
;;;;     so the accepted message's inbox id is answered directly.

(in-package #:eikonal.harness.subagent.subagent)

(defvar *adjacent-agent-send-message-tools* (make-hash-table :test #'eq)
  "The definitions marked as the standard adjacent-Agent messaging tool.

Stands in for the original's symbol-keyed property on the definition object: the
definition itself is the key, so the mark follows object identity rather than
sitting in the definition's members.  Not synchronized — a composition installs
the mark while it is being built, the same window in which it registers the
definition.")

(defun mark-adjacent-agent-send-message-tool (definition)
  "Mark DEFINITION as the standard adjacent-Agent messaging tool.

Answers DEFINITION itself, with its internal identity installed and its
model-visible schema unchanged."
  (when definition
    (setf (gethash definition *adjacent-agent-send-message-tools*) t))
  definition)

(defun is-adjacent-agent-send-message-tool (definition)
  "Whether DEFINITION is the standard adjacent-Agent messaging tool."
  (and definition
       (gethash definition *adjacent-agent-send-message-tools*)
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
