;;;; projection.lisp --- the plan projection unit
;;;;
;;;; Port of tests/projection.spec.ts.  Nine cases in one FiveAM suite, in the
;;;; same order.
;;;;
;;;; Difference from the original: the harness mounts the projection registry, the
;;;; prompt registry, and the tool registry but no session store, and the session
;;;; is detached.  The registry materializes a cell by folding the session's own
;;;; log on first read, so a detached session serves the same value a
;;;; store-published one would; the original's `ctx.sessions.create' and
;;;; `ctx.agents.register' exist there only to publish the session.

(in-package #:eikonal.harness.plan.plan-mode/tests)

(in-suite plan-mode-suite)

;;; ---------------------------------------------------------------------------
;;; The harness
;;; ---------------------------------------------------------------------------

(defun projection-harness (&optional (with-plan-mode t))
  "Mount the projection seam and, when WITH-PLAN-MODE, the plan-mode service.
Answers (VALUES CTX SESSION)."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (load-plugin ctx 'tool-runtime)
    (tool-runtime-set-executor (context-get ctx +tool-runtime-service-name+)
                               (make-native-tool-executor))
    (when with-plan-mode
      (load-plugin ctx 'plan-mode-controller (list :section "plan policy")))
    (values ctx (make-test-session))))

(defun projection-snapshot (ctx session)
  "The snapshot the projection registry serves for SESSION."
  (session-projection-registry-snapshot
   (context-get ctx +session-projections-service-name+) session))

(defun plan-values (ctx session)
  "The `plan' client view in SESSION's snapshot, or NIL."
  (field (getf (projection-snapshot ctx session) :values) "plan"))

(defun plan-key-present-p (ctx session)
  "Whether SESSION's snapshot carries a `plan' key at all."
  (nth-value 1 (json-object-field (getf (projection-snapshot ctx session) :values)
                                  "plan")))

(defun plan-unit-state (ctx session)
  "The `plan' host state the registry holds for SESSION."
  (session-projection-registry-state-of
   (context-get ctx +session-projections-service-name+) session "plan"))

;;; ---------------------------------------------------------------------------
;;; The logged command shapes
;;; ---------------------------------------------------------------------------

(defun run-plan-command (session args index)
  "Append one logged `/plan' selection record carrying ARGS, as the command
executor's `command/run' writes it.  Answers the command id."
  (let ((command-id (format nil "plan-proj-~d" index)))
    (session-append session :command/run
                    (list :command-id command-id :name "plan" :args args
                          :source (list :kind :user)))
    command-id))

(defun run-plan-command-without-args (session index)
  "Append one plan command the caller gave no input, so it carries no selection."
  (let ((command-id (format nil "plan-proj-~d" index)))
    (session-append session :command/run
                    (list :command-id command-id :name "plan"
                          :source (list :kind :user)))
    command-id))

(defun settle-plan-command (session command-id kind)
  "Append the paired settlement for one projected plan command."
  (session-append session :command/done (list :command-id command-id :kind kind)))

(defun commit-plan-mode (session active turn)
  "Commit one plan/mode flip inside an open turn, the invariant's enclosure rule."
  (session-append session :turn/start (list :turn turn))
  (session-append session :plan/mode (list :active active))
  (session-append session :turn/end (list :turn turn :reason (list :kind :completed))))

;;; ---------------------------------------------------------------------------
;;; The cases
;;; ---------------------------------------------------------------------------

(test serves-inactive-not-pending-for-the-empty-log
  (multiple-value-bind (ctx session) (projection-harness)
    (is (same (list :active nil :pending nil) (plan-values ctx session)))))

(test a-logged-plan-selection-reads-pending-until-plan-mode-records-it
  (multiple-value-bind (ctx session) (projection-harness)
    (let ((command-id (run-plan-command session "" 0)))
      (is (same (list :active nil :pending t) (plan-values ctx session)))
      (settle-plan-command session command-id :success)
      (is (same (list :active nil :pending t) (plan-values ctx session)))
      (commit-plan-mode session t 0)
      (is (same (list :active t :pending nil) (plan-values ctx session))))))

(test drops-a-plan-selection-when-its-command-settles-with-an-error
  (multiple-value-bind (ctx session) (projection-harness)
    (commit-plan-mode session t 0)
    (let ((command-id (run-plan-command session "off" 0)))
      (is (same (list :active t :pending t) (plan-values ctx session)))
      (settle-plan-command session command-id :error)
      (is (same (list :active t :pending nil) (plan-values ctx session))))))

(test folds-off-args-and-non-plan-commands-and-a-matching-selection-is-not-pending
  (multiple-value-bind (ctx session) (projection-harness)
    (commit-plan-mode session t 0)
    ;; Another command's record never touches plan state.
    (session-append session :command/run
                    (list :command-id "other-1" :name "compact" :args ""
                          :source (list :kind :user)))
    (is (same (list :active t :pending nil) (plan-values ctx session)))
    ;; A command lifecycle with omitted input carries no plan selection.
    (run-plan-command-without-args session 0)
    (is (same (list :active t :pending nil) (plan-values ctx session)))
    (run-plan-command session " off" 1)
    (is (same (list :active t :pending t) (plan-values ctx session)))
    (commit-plan-mode session nil 1)
    (is (same (list :active nil :pending nil) (plan-values ctx session)))
    ;; Selecting the already-committed state folds to not-pending (net zero).
    (run-plan-command session "off" 2)
    (is (same (list :active nil :pending nil) (plan-values ctx session)))))

(test a-plan-message-argument-selection-targets-plan-mode
  (multiple-value-bind (ctx session) (projection-harness)
    (run-plan-command session " sketch the refactor first" 0)
    (is (same (list :active nil :pending t) (plan-values ctx session)))))

(test freezes-the-active-state-across-a-request-header-into-active-at-last-header
  (multiple-value-bind (ctx session) (projection-harness)
    (commit-plan-mode session t 0)
    (is (same (list :active t :pending nil) (plan-values ctx session)))
    (is (eq 'null (getf (plan-unit-state ctx session) :active-at-last-header)))
    (header session)
    (is (same (list :active t :pending nil) (plan-values ctx session)))
    (is (eq t (getf (plan-unit-state ctx session) :active-at-last-header)))
    (commit-plan-mode session nil 1)
    (is (same (list :active nil :pending nil) (plan-values ctx session)))
    (is (eq t (getf (plan-unit-state ctx session) :active-at-last-header)))
    (session-append session :request/header
                    (list :header (list :config (list :provider "test" :model "test-model"))
                          :reason :change))
    (is (same (list :active nil :pending nil) (plan-values ctx session)))
    (is (null (getf (plan-unit-state ctx session) :active-at-last-header)))))

(test has-no-plan-key-when-plan-mode-is-not-composed
  (multiple-value-bind (ctx session) (projection-harness nil)
    (is (not (plan-key-present-p ctx session)))))

(test drops-the-key-when-the-plan-mode-fiber-unloads
  (multiple-value-bind (ctx session) (projection-harness nil)
    (let ((fiber (load-plugin ctx 'plan-mode-controller (list :section "plan policy"))))
      (is (same (list :active nil :pending nil) (plan-values ctx session)))
      (fiber-dispose fiber)
      (is (not (plan-key-present-p ctx session))))))

(test cold-replay-recovers-pending-from-the-log-alone
  (multiple-value-bind (ctx session) (projection-harness)
    (run-plan-command session "" 0)
    ;; A second registry over the same log, the cold-read shape: no service
    ;; memory involved, the fold alone answers inactive/pending.
    (multiple-value-bind (cold cold-session) (projection-harness)
      (loop for event across (session-events session 0 nil :decode nil)
            when (member (event-type event) '(:command/run :command/done :plan/mode))
              do (session-append cold-session (event-type event) (event-data event)))
      (is (same (list :active nil :pending t) (plan-values cold cold-session))))))
