(in-package #:eikonal.harness.api/tests)

(def-suite api-suite
  :description "The seven-entry embedding API (RH1.2).")

(in-suite api-suite)

(defun run-tests ()
  (let ((result (run 'api-suite)))
    (explain! result)
    (unless (results-status result)
      (error "api tests failed."))))

(test all-seven-entries-are-exported
  (dolist (name '("OPEN-SESSION" "RUN-TURN" "REGISTER-TOOL" "ON-EVENT"
                  "APPROVE" "CHECKPOINT" "DEFINE-CONTEXT-PROVIDER"
                  "AGENT-CTX" "AGENT-SESSION"
                  "EVENT-TYPE" "EVENT-DATA" "EVENT-TIME" "SESSION-EVENTS"
                  "CONTEXT-GET" "CONTEXT-ROOT"
                  "EXECUTION-AGENT" "EXECUTION-NAME" "EXECUTION-ARGUMENTS"
                  "EXECUTION-CALL-ID"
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
                  "AGENT-CANCEL" "AGENT-ID" "AGENT-WHEN-IDLE" "AGENT-PRESET-REGISTRY-GENERATION-FOR" "GENERATION-MOUNT" "PRESET-MOUNT-TREE" "ENTRY-OPTIONS" "ENTRY-SERVICE" "TREE-ENTRIES" "TREE-HOST" "CONTENT-BLOCK-ID" "LAST-ASSISTANT-STREAM-CHUNK" "CATALOG-MODEL-ID" "CATALOG-MODEL-NAME" "SANDBOX-POLICY-RESOLVE" "SESSION-PROJECTION-REGISTRY-STATE-OF" "SUBAGENT-RUNTIME-START" "DERIVE-TURN-TOKEN-USAGE" "DEFINE-TOOL" "RETRY-APPROVAL" "SETTLE-FOREGROUND-RUN"))
    (multiple-value-bind (symbol status)
        (find-symbol name '#:eikonal.harness.api)
      (is (not (null symbol)))
      (is (eq status :external)))))

(test on-event-subscribes-through-the-host-bus
  (let* ((ctx (eikonal.harness.native.host:make-context))
         (calls 0))
    (on-event ctx :api/test (lambda (&rest arguments)
                              (declare (ignore arguments))
                              (incf calls)))
    (eikonal.harness.native.host:context-emit ctx :api/test)
    (is (= 1 calls))
    ;; PREPEND is forwarded, not silently dropped.
    (let ((order '()))
      (on-event ctx :api/order (lambda (&rest arguments)
                                 (declare (ignore arguments))
                                 (push :late order)))
      (on-event ctx :api/order (lambda (&rest arguments)
                                 (declare (ignore arguments))
                                 (push :early order))
                :prepend t)
      (eikonal.harness.native.host:context-emit ctx :api/order)
      (is (equal '(:late :early) order)))))

(test define-context-provider-delegates
  (let ((eikonal.harness.native.context-provider:*context-providers* '()))
    (eval '(eikonal.harness.api:define-context-provider :api-test
             :collect (lambda (ctx) (declare (ignore ctx)) "from api")))
    (is (equal "from api"
               (eikonal.harness.native.context-provider:context-section-text
                (first (eikonal.harness.native.context-provider:context-sections
                        nil)))))))

(test approve-and-checkpoint-delegate-to-the-services
  (let* ((ctx (eikonal.harness.native.host:make-context))
         (_ (eikonal.harness.test-support.session-testkit:mount-native-session ctx))
         (store (eikonal.harness.native.host:context-get
                 ctx eikonal.harness.native.session:+sessions-service-name+))
         (session (eikonal.harness.native.session:session-store-create
                   store ctx "api-approve")))
    (approve session :never)
    (is (find :approval/policy
              (eikonal.harness.native.session:session-events
               session 0 nil :decode t)
              :key #'eikonal.harness.native.session:event-type))
    ;; No persistence listener is attached here, so the flush answers NIL but
    ;; must not signal.
    (is (null (checkpoint store session)))))

(test approve-refuses-an-invalid-policy
  (let* ((ctx (eikonal.harness.native.host:make-context))
         (_ (eikonal.harness.test-support.session-testkit:mount-native-session ctx))
         (store (eikonal.harness.native.host:context-get
                 ctx eikonal.harness.native.session:+sessions-service-name+))
         (session (eikonal.harness.native.session:session-store-create
                   store ctx "api-approve-invalid")))
    (signals error (approve session :definitely-not-a-policy))))

(test context-accessors-delegate
  (let ((ctx (eikonal.harness.native.host:make-context)))
    (eikonal.harness.native.host:context-provide ctx :api/value 42)
    (is (= 42 (context-get ctx :api/value)))
    (is (= 42 (context-service ctx :api/value)))
    (is (null (context-service ctx :api/missing :errorp nil)))))
