;;;; prompt.lisp --- the model-visible continuation prompt
;;;;
;;;; Port of `goal/goal-round-driver/src/prompt.ts'.  One text block is retained
;;;; in session history as the whole instruction an automatic goal round runs on.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `JSON.stringify' is JSON-STRINGIFY
;;;;     `Objective: ${JSON.stringify(goal.objective)}' quotes and escapes the
;;;;     objective so a multi-line or quote-bearing objective cannot break the
;;;;     delimiters around it.  EIKONAL.HARNESS.UTIL.JSON's writer spells a Common Lisp string
;;;;     the same way, so the objective reaches the model as the same JSON string.
;;;;   The block is a vector, not an array
;;;;     `ContentBlock[]' is a JSON array, and this port's array is a general
;;;;     vector everywhere message content is built.

(in-package #:eikonal.harness.native.goal-round-driver)

(alexandria:define-constant +goal-round-continuation-instruction+ "Continue working toward the objective in this same session. Treat the current workspace, tool results, and durable session state as authoritative; inspect them instead of assuming earlier narration is still current. Make concrete progress and verify the result. Before claiming completion, gather evidence that the whole objective is achieved, read the current goal, and mark it complete. If work remains, leave the goal active for the next round. Follow the configured goal-tool policy before reporting a blocker."
  :test #'equalp
  :documentation "The fixed instruction every goal round carries after its header line.

One paragraph rather than the original's six adjacent string literals: JavaScript
splits them only for source width, and the value is the concatenation.")

(defun render-goal-round-prompt (goal round)
  "Render the complete goal-round instruction retained in session history.

GOAL is the exact active revision being admitted and ROUND the next positive
round number.  Answers a fresh one-block content vector for AGENT-FOLLOWUP."
  (vector
   (list :type :text
         :text (format nil "<goal_round>~%Objective: ~a~%Round: ~a/~a~%~%~a~%</goal_round>"
                       (json-stringify (getf goal :objective))
                       round
                       (getf goal :max-goal-rounds)
                       +goal-round-continuation-instruction+))))
