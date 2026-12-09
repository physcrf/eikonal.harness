;;;; tool.lisp --- the stable exit tool
;;;;
;;;; Port of the `exit_plan_mode' block of tests/plan-mode.spec.ts.  The cases
;;;; that need the user-questions channel are not ported: the seam
;;;; (`@deepseek-ai/dsh-user-questions') has no counterpart in this repository, so
;;;; the call always degrades through upstream's own absence refusal.  The
;;;; unported cases are the NO_PROVIDER degradation, the runtime-owned-agent
;;;; refusal, the approval path, the PTC-mode review, the approved-exit
;;;; projection, the exit-flush narration, the four keep-planning shapes, the
;;;; presentation intent, the dismissal and abort failures, the abort-signal
;;;; forwarding, and the disposed-while-reviewing failure.  Each needs a question
;;;; answerer to exist at all; the port keeps the one case that is reachable
;;;; without it.

(in-package #:eikonal.harness.native.plan-mode/tests)

(in-suite plan-mode-suite)

(defun schema-names (ctx)
  "The registered tool names, in view order."
  (map 'list (lambda (schema) (getf schema :name)) (tool-runtime-schemas (registry-of ctx))))

(defun keys-of (plist)
  "The wire keys of PLIST."
  (loop for (key) on plist by #'cddr collect key))

(defun call-exit (ctx agent &optional (plan (format nil "# The plan~%~%do things")))
  "Execute the exit tool with one plan argument and answer the final result."
  (call-tool ctx +exit-plan-mode-name+ (list "plan" plan) :agent agent))

(test registers-the-tool-with-one-required-plan-argument
  (let* ((ctx (setup))
         (schema (schema-of ctx +exit-plan-mode-name+))
         (parameters (getf schema :parameters))
         (properties (field parameters "properties")))
    (is (contains "Use only in plan mode." (getf schema :description)))
    (is (equal '("plan") (keys-of properties)))
    (is (same (vector "plan") (field parameters "required")))))

(test rejects-an-agent-less-call
  ;; A call outside a step has no admission to run under, and exit_plan_mode is
  ;; conditional — so the answer is the executor's unknown-tool refusal rather than
  ;; a plan-mode diagnostic: the tool's body never runs.
  (let ((ctx (setup)))
    (let ((result (call-exit ctx nil)))
      (is (getf result :is-error))
      (is (contains "unknown tool" (result-text result))))))

(test rejects-a-call-outside-plan-mode-while-remaining-advertised
  ;; The registration is unconditional; the DISCLOSURE is not.  A step that never
  ;; entered plan mode resolves a set without this tool, so the call is refused as
  ;; unknown before the body's own inactive check could run.
  (let* ((ctx (setup))
         (agent (agent-with-session)))
    (is (member +exit-plan-mode-name+ (schema-names ctx) :test #'equal))
    (let ((result (call-exit ctx agent)))
      (is (getf result :is-error))
      (is (contains "unknown tool" (result-text result))))))

(test rejects-an-empty-or-heading-less-plan-before-asking-the-reviewer
  (let* ((ctx (setup))
         (agent (agent-with-session :active t)))
    (dolist (plan '("" "do things"))
      (let ((result (call-exit ctx agent plan)))
        (is (getf result :is-error))
        (is (equal "Error: exit_plan_mode requires a non-empty markdown plan starting with a # heading"
                   (result-text result)))))
    (is (fold-plan-mode (session-events (agent-session agent) 0 nil :decode nil)))))

(test degrades-to-the-manual-exit-when-no-user-questions-seam-is-composed
  (let* ((ctx (setup))
         (agent (agent-with-session :id "agent-1" :active t)))
    (let ((result (call-exit ctx agent)))
      (is (getf result :is-error))
      (is (equal "Error: no user-questions channel is available to review the plan; ask the user to switch the session mode instead"
                 (result-text result))))
    (is (fold-plan-mode (session-events (agent-session agent) 0 nil :decode nil)))))

(test presents-the-call-as-a-generic-card-titled-by-the-plan-first-heading
  (let* ((ctx (setup))
         (definition (definition-of ctx +exit-plan-mode-name+))
         (present-call (field definition "present-call")))
    (is (same (list :card :generic :title "Fix the flake" :kind :other
                    :content (vector (list :type :text
                                           :text (format nil "## Fix the flake~%~%steps"))))
              (funcall present-call (list "plan" (format nil "## Fix the flake~%~%steps")))))
    (is (same (list :card :generic :title "Plan" :kind :other
                    :content (vector (list :type :text :text "no heading here")))
              (funcall present-call (list "plan" "no heading here"))))))

(test presents-the-result-as-a-generic-review-card
  (let* ((ctx (setup))
         (definition (definition-of ctx +exit-plan-mode-name+))
         (present-result (field definition "present-result"))
         (content (vector (list :type :text :text "ok"))))
    (is (same (list :card :generic :title "Plan review" :content content)
              (funcall present-result (list "plan" "# P")
                       (list :content content :is-error nil))))))
