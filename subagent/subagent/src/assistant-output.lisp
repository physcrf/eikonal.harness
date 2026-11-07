;;;; assistant-output.lisp --- selection of a child's final assistant output
;;;;
;;;; Port of `packages/subagent/subagent/src/assistant-output.ts'.  Backend run
;;;; results and `subagent/end.lastAssistantMessage' apply the same rule: select
;;;; the last non-empty assistant message, else the accumulated assistant text.
;;;; An empty-content message records usage only, so it does not replace earlier
;;;; output.  Selection is independent of the run's stop reason.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A message and its blocks are typed
;;;;     `event.data.message.content' is `(message-content (message-event-message
;;;;     event))', the typed view of a vector of content-block plists; the typed
;;;;     accessors fall back to the raw plist, so a log decoded lazily still
;;;;     reads.  `content.length > 0' is LENGTH on that vector.
;;;;   The fold keeps its streamed pieces in reverse
;;;;     `partial: string[]' accumulates with `push' and joins in order; here the
;;;;     list is accumulated and reversed on collect, so the join is one
;;;;     CONCATENATE.
;;;;   The fold's result is a vector, empty output is NIL
;;;;     `undefined' has no block vector spelling, so a child that produced
;;;;     neither a message nor any text answers NIL.

(in-package #:eikonal.harness.subagent.subagent)

(defstruct (assistant-output-fold (:constructor make-assistant-output-fold ()))
  "Incremental fold of the final-assistant-output selection rule.

MESSAGE is the last non-empty assistant message seen, or NIL; PARTIAL is the
streamed text pieces in reverse order."
  (message nil)
  (partial nil))

(defun %event-message-content (event)
  "The content blocks EVENT's `assistant/message' payload carries."
  (message-content (message-event-message event)))

(defun %event-stream (event)
  "The assistant stream EVENT carries."
  (message-event-stream event))

(defun assistant-output-fold-push (fold event)
  "Fold one session EVENT into FOLD.

A non-empty assistant message becomes the candidate final answer, while its
embedded stream and any log-only attempt extend the streamed fallback; every
other event contributes nothing."
  (let ((type (event-type event)))
    (when (eq type :assistant/message)
      (let ((content (%event-message-content event)))
        (when (plusp (length content))
          (setf (assistant-output-fold-message fold) content))))
    (when (member type '(:assistant/message :assistant/attempt))
      (assistant-output-fold-push-text fold (join-assistant-stream-text (%event-stream event)))))
  fold)

(defun assistant-output-fold-push-text (fold text)
  "Extend FOLD's streamed fallback with TEXT, an empty piece being a no-op."
  (when (plusp (length text))
    (push text (assistant-output-fold-partial fold)))
  fold)

(defun assistant-output-fold-collect (fold)
  "Select the final output folded into FOLD so far.

Answers the last non-empty assistant message, else the accumulated streamed text
as one text block, or NIL when the child produced neither."
  (or (assistant-output-fold-message fold)
      (let ((text (apply #'concatenate 'string
                         (nreverse (assistant-output-fold-partial fold)))))
        (when (plusp (length text))
          (vector (list :type :text :text text))))))

(defun final-assistant-output (events)
  "Apply the selection rule to one complete child-owned event suffix.

EVENTS is the child-owned events after any seed or epoch boundary; the answer is
the selected output vector, or NIL when the child produced none."
  (let ((fold (make-assistant-output-fold)))
    (loop for event across events
          do (assistant-output-fold-push fold event))
    (assistant-output-fold-collect fold)))
