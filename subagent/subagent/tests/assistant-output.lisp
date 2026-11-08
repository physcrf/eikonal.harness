;;;; assistant-output.lisp --- the final-assistant-output selection rule
;;;;
;;;; Port of `packages/subagent/subagent/tests/assistant-output.spec.ts'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A message and its blocks are plists and vectors
;;;;     `{ type: 'text', text: 'x' }' is `(:type :text :text "x")' and its array is
;;;;     a vector, so a case builds `(:stream #() :message (:content #(…)))'.
;;;;   `undefined' is NIL
;;;;     A child that produced neither a message nor any text answers NIL, which is
;;;;     also how an empty output vector would be told apart: the port answers NIL
;;;;     rather than an empty vector, exactly as the original answers `undefined'
;;;;     rather than `[]'.
;;;;   The ACP chunk-transport fold pushes text directly
;;;;     `new AssistantOutputFold()' is MAKE-ASSISTANT-OUTPUT-FOLD, and its
;;;;     `pushText' is ASSISTANT-OUTPUT-FOLD-PUSH-TEXT.

(in-package #:eikonal.harness.subagent.subagent/tests)

(in-suite subagent-suite)

;;; ---------------------------------------------------------------------------
;;; Events
;;; ---------------------------------------------------------------------------

(defun assistant-message-event (&optional (content (vector)))
  "One `assistant/message' event carrying CONTENT."
  (let ((session (session-create "assistant-output-probe")))
    (session-append session :assistant/message
                    (list :stream (vector)
                          :message (list :id "assistant-1" :role :assistant
                                         :source (list :kind :model
                                                       :provider "probe"
                                                       :model "probe")
                                         :content content))
                    :surface-op :append)
    (aref (session-events session 0 nil :decode nil) 0)))

(defun attempt-event (kind text)
  "One `assistant/attempt' event carrying one streamed text piece."
  (let ((session (session-create "assistant-output-probe")))
    (session-append session :assistant/attempt
                    (list :stream (vector (list :type kind :time0 0 :index 0
                                                :dt (vector) :texts (vector text)))))
    (aref (session-events session 0 nil :decode nil) 0)))

(defun tool-result-event (text)
  "One `tool/result' event carrying a tool result whose text is TEXT."
  (let ((session (session-create "assistant-output-probe")))
    (session-append session :tool/result
                    (list :message
                          (list :content
                                (vector (list :type :tool-result
                                              :tool-call-id "call-1"
                                              :content (vector (list :type :text :text text))
                                              :is-error nil))))
                    :surface-op :append)
    (aref (session-events session 0 nil :decode nil) 0)))

(defun text-blocks (text)
  "One text block vector carrying TEXT."
  (vector (list :type :text :text text)))

;;; ---------------------------------------------------------------------------
;;; finalAssistantOutput
;;; ---------------------------------------------------------------------------

(test selects-the-last-non-empty-message-past-a-later-empty-usage-only-message
  (is (equalp (text-blocks "step two")
              (final-assistant-output
               (vector (assistant-message-event (text-blocks "step one"))
                       (assistant-message-event (text-blocks "step two"))
                       (assistant-message-event (vector)))))))

(test prefers-a-non-empty-message-over-text-streamed-before-and-after-it
  (is (equalp (text-blocks "complete answer")
              (final-assistant-output
               (vector (attempt-event :text-chunks "earlier partial")
                       (assistant-message-event (text-blocks "complete answer"))
                       (attempt-event :text-chunks "later partial")
                       (assistant-message-event (vector)))))))

(test treats-textless-assistant-content-as-a-non-empty-message
  (let ((content (vector (list :type :reasoning :text "complete reasoning"))))
    (is (equalp content
                (final-assistant-output
                 (vector (attempt-event :text-chunks "streamed text")
                         (assistant-message-event content)
                         (attempt-event :text-chunks "later partial")))))))

(test falls-back-to-text-deltas-without-reasoning-or-tool-result-content
  (is (equalp (text-blocks "partial answer")
              (final-assistant-output
               (vector (attempt-event :reasoning-chunks "thinking")
                       (attempt-event :text-chunks "partial ")
                       (tool-result-event "tool output")
                       (attempt-event :text-chunks "answer")
                       (assistant-message-event (vector)))))))

(test answers-nil-when-the-child-produced-neither-messages-nor-text
  (is (null (final-assistant-output (vector))))
  (is (null (final-assistant-output
             (vector (attempt-event :reasoning-chunks "thinking")
                     (assistant-message-event (vector)))))))

;;; ---------------------------------------------------------------------------
;;; AssistantOutputFold
;;; ---------------------------------------------------------------------------

(test the-fold-joins-raw-text-pieces-into-the-streamed-fallback
  (let ((fold (make-assistant-output-fold)))
    (assistant-output-fold-push-text fold "partial ")
    (assistant-output-fold-push-text fold "")
    (assistant-output-fold-push-text fold "answer")
    (is (equalp (text-blocks "partial answer") (assistant-output-fold-collect fold)))))

(test the-fold-collects-nil-until-any-output-is-folded
  (is (null (assistant-output-fold-collect (make-assistant-output-fold)))))
