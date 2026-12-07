(in-package #:eikonal.harness.api/tests)

(def-suite api-suite
  :description "The seven-entry embedding API (RH1.2).")

(in-suite api-suite)

(defun run-tests ()
  (let ((result (run 'api-suite)))
    (explain! result)
    (unless (results-status result)
      (error "api tests failed."))))

(defparameter +expected-exports+
  '("OPEN-SESSION" "RUN-TURN" "REGISTER-TOOL" "ON-EVENT"
    "APPROVE" "CHECKPOINT" "DEFINE-CONTEXT-PROVIDER"
    "SET-APPROVAL-POLICY" "FLUSH-SESSION-STORE"
    "AGENT-CTX" "AGENT-SESSION"
    "EVENT-TYPE" "EVENT-DATA" "EVENT-TIME" "SESSION-EVENTS"
    "CONTEXT-GET" "CONTEXT-ROOT"
    "EXECUTION-AGENT" "EXECUTION-NAME" "EXECUTION-ARGUMENTS" "EXECUTION-CALL-ID"
    "SESSION-ID" "SESSION-DERIVE-MESSAGES" "SESSION-HEADER"
    "SESSION-HEADER-AGENT-PRESET" "SESSION-APPEND"
    "HOST-TREE-P" "CONTEXT-FIBER" "FIBER-PARENT"
    "SYSTEM-PROMPT-SECTION" "SYSTEM-PROMPT-GET-SECTION-ORDER"
    "SYSTEM-PROMPT-ASSEMBLE"
    "TOOL-RUNTIME-RESOLVE" "TOOL-RUNTIME-RESTRICT" "TOOL-SET-DEFINITIONS"
    "GOAL-SERVICE-GET" "GOAL-SERVICE-CREATE" "GOAL-SERVICE-CLEAR"
    "GOAL-SERVICE-PAUSE" "GOAL-SERVICE-RESUME" "GOAL-SERVICE-EDIT"
    "PERMISSION-PRESET-SERVICE-CURRENT" "PERMISSION-PRESET-SERVICE-SET"
    "PLAN-MODE-CONTROLLER-GET" "PLAN-MODE-CONTROLLER-SET"
    "CONTEXT-SERVICE" "CONTEXT-SECTIONS" "CONTEXT-PROMPT"
    "EXECUTION-SIGNAL"
    "USER-QUESTION-ERROR" "TOOL-APPROVAL-REFUSED" "TOOL-APPROVAL-REFUSED-OUTCOME"
    "PLAN-MODE-ERROR" "GOAL-ERROR"
    "AGENT-CANCEL" "AGENT-ID" "AGENT-WHEN-IDLE" "AGENT-PRESET-REGISTRY-GENERATION-FOR"
    "GENERATION-MOUNT" "PRESET-MOUNT-TREE" "ENTRY-OPTIONS" "ENTRY-SERVICE"
    "TREE-ENTRIES" "TREE-HOST" "CONTENT-BLOCK-ID" "LAST-ASSISTANT-STREAM-CHUNK"
    "CATALOG-MODEL-ID" "CATALOG-MODEL-NAME" "SANDBOX-POLICY-RESOLVE"
    "SESSION-PROJECTION-REGISTRY-STATE-OF" "SUBAGENT-RUNTIME-START"
    "DERIVE-TURN-TOKEN-USAGE" "DEFINE-TOOL" "RETRY-APPROVAL" "SETTLE-FOREGROUND-RUN"
    "+AGENTS-SERVICE-NAME+" "+AGENT-PRESETS-SERVICE-NAME+" "+GOAL-SERVICE-NAME+"
    "+DEFAULT-MODELS+" "+PERMISSION-PRESETS-SERVICE-NAME+"
    "+PLAN-MODE-SERVICE-NAME+" "+SANDBOX-POLICY-SERVICE-NAME+"
    "+SESSION-PROJECTIONS-SERVICE-NAME+" "+SUBAGENTS-SERVICE-NAME+"
    "+PERSONA-PREFIX-SECTION+" "+SYSTEM-PROMPT-SERVICE-NAME+"
    "+TOOL-RUNTIME-SERVICE-NAME+" "+WORKFLOW-ENGINE-SERVICE-NAME+")
  "The exact external surface.  A new export must be added here deliberately.")

(test api-export-surface-is-pinned
  (let ((actual '()))
    (do-external-symbols (symbol '#:eikonal.harness.api)
      (push (symbol-name symbol) actual))
    (setf actual (sort actual #'string<))
    (let ((expected (sort (copy-list +expected-exports+) #'string<)))
      (is (equal expected actual)
          (format nil "missing=~s extra=~s"
                  (set-difference expected actual :test #'string=)
                  (set-difference actual expected :test #'string=))))))

(test all-seven-entries-are-exported
  (dolist (name +expected-exports+)
    (multiple-value-bind (symbol status)
        (find-symbol name '#:eikonal.harness.api)
      (is (not (null symbol)))
      (is (eq status :external)))))

(test unknown-run-turn-keywords-are-caught-at-compile-time
  (let ((conditions '()))
    (handler-bind ((warning (lambda (condition)
                              (push condition conditions)
                              (muffle-warning)))
                   (error (lambda (condition)
                            (push condition conditions)
                            (muffle-warning))))
      (compile nil '(lambda (agent)
                      (eikonal.harness.api:run-turn agent "x" :bogus-keyword 1))))
    (is (not (null conditions))))
  (let ((conditions '()))
    (handler-bind ((warning (lambda (condition)
                              (push condition conditions)
                              (muffle-warning))))
      (compile nil '(lambda (agent)
                      (eikonal.harness.api:run-turn agent "x" :max-steps 2))))
    (is (null conditions))))

(test renamed-approval-and-flush-entries-exist
  (is (fboundp 'set-approval-policy))
  (is (fboundp 'flush-session-store))
  (is (search "Deprecated" (documentation 'approve 'function)))
  (is (search "Deprecated" (documentation 'checkpoint 'function))))

