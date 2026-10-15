;;;; driver.lisp --- the driver's own cases
;;;;
;;;; Port of `subagent-in-process-driver.spec.ts' and the two inheritance specs,
;;;; restated at this port's seam.  The original's cases await promises; a
;;;; synchronous run has already settled when it is answered, so the await is the
;;;; read.  The cases the structured runtime's spec covers are at the end.
;;;;
;;;; Deferred: the two `subagent-in-process-driver.spec.ts' cases that cancel a run
;;;; from inside its own turn.  A synchronous port cannot abort a turn from a
;;;; callback it is running, so the driver's cancellation arm is driven directly
;;;; here through READ-RESULT, and the loop-side cancellation is what the seam's
;;;; own cancellation cases cover.  The spec's `preset-inheritance' case is
;;;; deferred with it: it needs a mounted preset registry, and the port's preset
;;;; systems are not part of this module.

(in-package #:dsh.subagent.subagent-in-process-driver/tests)

(in-suite driver-suite)

;;; ---------------------------------------------------------------------------
;;; One published child, one turn, one result
;;; ---------------------------------------------------------------------------

(test a-fresh-child-runs-one-turn-and-answers-its-result
  (let* ((fixture (driver-fixture-for :script (list (text-response "done"))))
         (run (start-in-process-run (request-for fixture "go"))))
    (let ((result (run-result run))
          (child (subagent-run-local-agent run)))
      (is (eq :completed (subagent-result-stop-reason result)))
      (is (string= "done" (output-text result)))
      (is (stringp (subagent-run-run-id run)))
      ;; The descriptor lands inside the child's own initial turn, before its
      ;; first request, which is what identifies the delegation in the log.
      (is (member :subagent/descriptor (child-event-types run)))
      ;; And the child carries the depth a further delegation would be refused at.
      (is (= 1 (session-header-delegation-depth (session-header (agent-session child))))))))

(test a-failing-turn-reads-as-error
  (let* ((fixture (driver-fixture-for
                   :script (list (failing-response "provider exploded" "PROVIDER_ERROR"))))
         (run (start-in-process-run (request-for fixture "go"))))
    (let ((result (run-result run)))
      (is (eq :error (subagent-result-stop-reason result)))
      (is (string= "" (output-text result))))))

(test an-already-aborted-request-never-publishes-a-child
  (let* ((fixture (driver-fixture-for :script (list (text-response "unused"))))
         (signal (make-abort-signal)))
    (abort-signal-abort signal)
    (signals simple-error
      (start-in-process-run (request-for fixture "go" :signal signal)))))

(test a-cancelled-run-whose-turn-recorded-an-error-reads-as-aborted
  ;; The cancellation rule, driven directly.  Teardown can reach a child before
  ;; the loop records its ordinary aborted end, so a cancelled run that did not
  ;; complete must read as aborted rather than as the failure the log persists —
  ;; and the same events must still read as that failure when nobody cancelled.
  ;; The in-flight shape itself (a listener on the child's own scope) is what this
  ;; port's seam cancellation cases drive; see the file header.
  (let* ((fixture (driver-fixture-for
                   :script (list (failing-response "torn down" "PROVIDER_ERROR"))))
         (run (start-in-process-run (request-for fixture "go")))
         (child (subagent-run-local-agent run)))
    (is (eq :error (subagent-result-stop-reason (run-result run))))
    (is (eq :aborted (subagent-result-stop-reason (read-result child 0 t nil))))))

(test a-request-beyond-the-delegation-budget-is-refused
  (let ((fixture (driver-fixture-for :script (list (text-response "unused")))))
    (signals error
      (start-in-process-run (request-for fixture "go" :max-depth 0)))))

(test the-terminal-vocabulary-maps-the-session-outcomes
  (is (eq :completed (to-stop-reason (list :kind :completed))))
  (is (eq :max-tokens (to-stop-reason (list :kind :max-tokens))))
  (is (eq :aborted (to-stop-reason (list :kind :aborted))))
  ;; A pre-step rejection declined the task, so the caller must not read it as done.
  (is (eq :refusal (to-stop-reason (list :kind :blocked))))
  ;; `interrupted' reads as an error HERE, which is this file's own mapping; the
  ;; seam's epoch mapping answers `aborted' for it, and the two are separate
  ;; upstream files.
  (is (eq :error (to-stop-reason (list :kind :interrupted))))
  (is (eq :error (to-stop-reason nil))))

;;; ---------------------------------------------------------------------------
;;; A seeded child
;;; ---------------------------------------------------------------------------

(test a-seeded-run-inherits-the-prefix-and-reads-only-its-own-work
  (let* ((fixture (driver-fixture-for :script (list (text-response "first")
                                                    (text-response "child"))))
         (parent (driver-fixture-parent fixture)))
    ;; One completed turn on the parent, which is what a fork may inherit.
    (agent-followup parent (dsh.llm.llm:create-user-message
                            (vector (list :type :text :text "hello"))
                            (list :kind :user)))
    (let* ((prefix (session-events (agent-session parent)))
           (run (start-in-process-run (request-for fixture "child task")
                                      (list :seed prefix)))
           (result (run-result run))
           (child (agent-session (subagent-run-local-agent run))))
      (is (eq :completed (subagent-result-stop-reason result)))
      ;; The child's own answer, not the parent's history, is the result.
      (is (string= "child" (output-text result)))
      (is (= (length prefix) (session-inherited-event-count child)))
      (is (> (length (session-events child)) (length prefix))))))

;;; ---------------------------------------------------------------------------
;;; The structured runtime
;;; ---------------------------------------------------------------------------

(defun object-schema (&rest fields)
  "A closed object schema over FIELDS, each a (name . schema) pair."
  (list "type" "object"
        "properties" (loop for (name . schema) in fields
                           append (list name schema))
        "required" (coerce (mapcar #'car fields) 'vector)
        "additionalProperties" nil))

(test a-structured-run-captures-the-callers-arguments
  (let* ((schema (object-schema (cons "answer" (list "type" "number"))))
         (fixture (driver-fixture-for
                   :script (list (tool-call-response "c1" +structured-output-tool+
                                                     (list "answer" 42))))))
    (let* ((run (start-in-process-run (request-for fixture "go" :output-schema schema)))
           (result (run-result run)))
      (is (eq :completed (subagent-result-stop-reason result)))
      (is (subagent-result-structured-p result))
      (is (equal 42 (json-object-field (subagent-result-structured result) "answer"))))))

(test a-structured-run-that-never-called-the-tool-reads-as-error
  ;; The demand travels with the tool, so a plain text answer to a structured
  ;; request did not finish the run: reporting it as completed would hand the
  ;; caller prose where it asked for a value.
  (let* ((schema (object-schema (cons "answer" (list "type" "number"))))
         (fixture (driver-fixture-for :script (list (text-response "no tool call")))))
    (let ((result (run-result (start-in-process-run
                               (request-for fixture "go" :output-schema schema)))))
      (is (eq :error (subagent-result-stop-reason result)))
      (is (not (subagent-result-structured-p result)))
      ;; The answer itself survives: only the stop reason says it is not a result.
      (is (string= "no tool call" (output-text result))))))

(test a-structured-call-with-invalid-arguments-is-refused-by-the-tool
  ;; The caller's schema is enforced by the registered tool, so a wrong-typed
  ;; argument becomes an isError result and the model gets to retry within the
  ;; same turn; the run then finishes on the second, valid call.
  (let* ((schema (object-schema (cons "answer" (list "type" "number"))))
         (fixture (driver-fixture-for
                   :script (list (tool-call-response "c1" +structured-output-tool+
                                                     (list "answer" "not a number"))
                                 (tool-call-response "c2" +structured-output-tool+
                                                     (list "answer" 7))))))
    (let* ((run (start-in-process-run (request-for fixture "go" :output-schema schema)))
           (result (run-result run)))
      (is (eq :completed (subagent-result-stop-reason result)))
      (is (subagent-result-structured-p result))
      (is (equal 7 (json-object-field (subagent-result-structured result) "answer"))))))
