;;;; continuation-messages.lisp --- the settlement notice a parent receives
;;;;
;;;; Port of `packages/subagent/subagent/tests/continuation-messages.spec.ts'.
;;;;
;;;; `tests/continuation-messages-adapter.spec.ts' is NOT ported: it is an
;;;; end-to-end case that mounts the JSONL persistence backend, the agent loop,
;;;; the subagent runtime AND the spawn provider, drives a real DeepSeek adapter
;;;; against a scripted SSE server, and asserts the exact request bodies the model
;;;; would receive.  It belongs with the spawn provider and the DeepSeek adapter's
;;;; own suite, both of which are separate ports; what it proves about THIS file —
;;;; that a reasoning-bearing child's notice carries only its closing text — is
;;;; asserted directly below.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A message and its blocks are plists and vectors
;;;;     `message.role' is `:ROLE', `message.content' is `:CONTENT', and a block is
;;;;     `(:TYPE :TEXT :TEXT "…")'.
;;;;   The settlement message is built by the shared user-message constructor
;;;;     `createUserMessage({ source, content })' is EIKONAL.HARNESS.LLM.LLM's
;;;;     CREATE-USER-MESSAGE, so the case reads the same two members it reads there.

(in-package #:eikonal.harness.subagent.subagent/tests)

(in-suite subagent-suite)

(defparameter +settled-child-id+ "settled-child")

(defun settlement-summary-text ()
  "The line the notice opens with for a child that completed."
  (format nil
          "Background subagent ~a finished and will do no further work unless you send it more."
          +settled-child-id+))

(defun text-block (text)
  "One text block carrying TEXT."
  (list :type :text :text text))

(defun reasoning-block (text)
  "One reasoning block carrying TEXT."
  (list :type :reasoning :text text))

(defun tool-call-block ()
  "One tool-call block, as an assistant message would carry it."
  (list :type :tool-call :id "child-call" :name "read" :arguments "{}"))

;;; ---------------------------------------------------------------------------
;;; The notice
;;; ---------------------------------------------------------------------------

(test reports-only-the-closing-text-and-preserves-the-input
  (dolist (case (list (list "reasoning before the answer"
                            (vector (reasoning-block "private child reasoning")
                                    (text-block "answer")))
                      (list "a tool call after the answer"
                            (vector (text-block "answer") (tool-call-block)))))
    (destructuring-bind (label output) case
      (declare (ignore label))
      (let ((original (copy-seq output))
            (message (create-settlement-message
                      +settled-child-id+
                      (list :stop-reason :completed :output output))))
        (is (eq :user (message-role message)))
        (is (equalp (vector (text-block (settlement-summary-text))
                            (text-block "Its closing message:")
                            (text-block "answer"))
                    (message-content message)))
        ;; The child's own output is never rewritten.
        (is (equalp original output))))))

(test reports-no-closing-message-when-the-child-left-none
  (dolist (case (list (list "absent output" nil)
                      (list "empty output" (vector))
                      (list "reasoning-only output"
                            (vector (reasoning-block "private child reasoning")))
                      (list "empty text" (vector (text-block "")))))
    (destructuring-bind (label output) case
      (declare (ignore label))
      (let ((message (create-settlement-message
                      +settled-child-id+
                      (if (null output)
                          (list :stop-reason :completed)
                          (list :stop-reason :completed :output output)))))
        (is (equalp (vector (text-block (settlement-summary-text))
                            (text-block "It left no closing message."))
                    (message-content message)))))))

(test preserves-text-block-order-and-bytes-around-omitted-blocks
  (let* ((first (text-block (format nil "  first~%")))
         (second (text-block (format nil "~%第二段  ")))
         (message (create-settlement-message
                   +settled-child-id+
                   (list :stop-reason :completed
                         :output (vector (reasoning-block "private child reasoning")
                                         first
                                         (tool-call-block)
                                         second)))))
    (is (equalp (vector (text-block (settlement-summary-text))
                        (text-block "Its closing message:")
                        first
                        second)
                (message-content message)))))
