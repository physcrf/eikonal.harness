;;;; controller.lisp --- the configuration, the selection logic, and the soft layer
;;;;
;;;; Port of tests/plan-mode.spec.ts, except the `/plan' command block (that
;;;; registry is not ported), the five PTC-mode soft-layer cases (they re-drive
;;;; `dsh-core.tools'' own PTC projection, whose fake runtime belongs to that
;;;; suite), and the exit-tool review cases (the user-questions seam is not
;;;; ported; see tests/tool.lisp).
;;;;
;;;; Two cases are expressed differently from the original:
;;;;
;;;;   `fails when the required plan projection key is absent'
;;;;     The original spies on `sessionProjections.stateOf' to answer undefined.
;;;;     The port has no mocking layer, so the same reader is called directly on a
;;;;     composition where the `plan' unit is absent, which is the state the spy
;;;;     simulated.
;;;;   The two append-failure cases
;;;;     The original replaces `session.append' with a throwing function.  The port
;;;;     stubs the `eikonal.harness.native.session:session-append' symbol's function cell for the
;;;;     duration of the case, which is the same substitution on a function rather
;;;;     than a method.  The cases also drop the original's `logger.warn' spy and
;;;;     assert the observable outcome instead: the prompt is not blocked and the
;;;;     selection stays pending.

(in-package #:eikonal.harness.native.plan-mode/tests)

(in-suite plan-mode-suite)

;;; ---------------------------------------------------------------------------
;;; resolveConfig
;;; ---------------------------------------------------------------------------

(test requires-string-non-empty-plan-instructions
  (is (signalled-with "needs a string `section`"
                      (lambda () (resolve-config +empty-object+))))
  (is (signalled-with "needs a string `section`"
                      (lambda () (resolve-config (list :section 5)))))
  (is (signalled-with "needs a non-empty `section`"
                      (lambda () (resolve-config (list :section "   "))))))

(test returns-a-detached-plan-config
  (let* ((config (list :section +test-plan-section+))
         (resolved (resolve-config config)))
    (is (same config resolved))
    (is (not (eq resolved config)))))

(test rejects-fields-outside-the-plan-policy-config
  (is (signalled-with "unknown key(s) tools — config is { section }"
                      (lambda ()
                        (resolve-config (list :section +test-plan-section+
                                              :tools (vector "read")))))))

;;; ---------------------------------------------------------------------------
;;; foldPlanMode
;;; ---------------------------------------------------------------------------

(test folds-an-empty-log-to-inactive-and-takes-the-last-plan-mode-otherwise
  (let ((session (make-test-session "fold")))
    (is (null (fold-plan-mode (session-events session 0 nil :decode nil))))
    (session-append session :plan/mode (list :active t))
    (session-append session :plan/mode (list :active nil))
    (session-append session :plan/mode (list :active t))
    (is (fold-plan-mode (session-events session 0 nil :decode nil)))))

(test folds-a-prefix-when-end-is-given
  (let ((session (make-test-session "fold-prefix")))
    (session-append session :plan/mode (list :active t))
    (session-append session :plan/mode (list :active nil))
    (is (fold-plan-mode (session-events session 0 nil :decode nil) 1))
    (is (null (fold-plan-mode (session-events session 0 nil :decode nil) 0)))))

;;; ---------------------------------------------------------------------------
;;; get/set
;;; ---------------------------------------------------------------------------

(test does-not-activate-without-the-required-projection-registry
  ;; The source plugin's injection list kept it from activating; the native
  ;; service's mandatory constructor argument refuses ACTIVATE instead, which the
  ;; adapter's failed fiber re-signals from the mount.
  (let ((ctx (make-context)))
    (mount-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (tool-runtime-set-executor (context-get ctx +tool-runtime-service-name+)
                               (make-native-tool-executor))
    (let ((fiber (mount-plan-mode ctx +plan-config+)))
      ;; The native service's mandatory constructor argument refuses ACTIVATE;
      ;; the mount records it on the answered fiber.
      (is (eq :failed (fiber-state fiber)))
      (is (signals-p (lambda () (fiber-await fiber)))))))

(test fails-when-the-required-plan-projection-key-is-absent
  (let ((ctx (make-context)))
    (mount-projection-seam ctx)
    (mount-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (tool-runtime-set-executor (context-get ctx +tool-runtime-service-name+)
                               (make-native-tool-executor))
    (let ((session (make-test-session))
          (controller (apply #'make-plan-mode-controller (plan-mode-services ctx))))
      (is (signalled-with "plan-mode requires the plan session projection"
                          (lambda ()
                            (eikonal.harness.native.plan-mode::%plan-state
                             controller session)))))))

(test registers-plan-state-directly-but-requires-turn-boundary-state
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (mount-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (tool-runtime-set-executor (context-get ctx +tool-runtime-service-name+)
                               (make-native-tool-executor))
    (let* ((agent (agent-with-session))
           (controller (progn (mount-plan-mode ctx +plan-config+)
                              (plan-mode-of ctx))))
      (is (same (list :active nil) (plan-mode-controller-get controller agent)))
      (is (signalled-with "plan-mode requires the turnBoundary session projection"
                          (lambda ()
                            (plan-mode-controller-set controller agent t)))))))

(test reads-the-folded-state
  (let* ((ctx (setup))
         (agent (agent-with-session))
         (controller (plan-mode-of ctx)))
    (is (same (list :active nil) (plan-mode-controller-get controller agent)))
    (session-append (agent-session agent) :plan/mode (list :active t))
    (is (same (list :active t) (plan-mode-controller-get controller agent)))))

(test selects-inactive-as-the-plan-exit-target-during-an-open-turn
  (let* ((ctx (setup))
         (agent (agent-with-session))
         (controller (plan-mode-of ctx)))
    (session-append (agent-session agent) :plan/mode (list :active t))
    (open-turn (agent-session agent))
    (is (eq :queued (plan-mode-controller-set controller agent nil)))
    (is (same (list :active t :pending nil) (plan-mode-controller-get controller agent)))))

(test drops-a-no-op-set
  (let* ((ctx (setup))
         (agent (agent-with-session))
         (controller (plan-mode-of ctx)))
    (open-turn (agent-session agent))
    (is (eq :noop (plan-mode-controller-set controller agent nil)))
    (is (same (list :active nil) (plan-mode-controller-get controller agent)))
    (is (eq :queued (plan-mode-controller-set controller agent t)))
    (is (eq :noop (plan-mode-controller-set controller agent t)))
    (is (same (list :active nil :pending t) (plan-mode-controller-get controller agent)))))

(test a-between-turns-selection-commits-plan-mode-immediately
  (let* ((ctx (setup))
         (agent (agent-with-session :id "agent-idle"))
         (controller (plan-mode-of ctx))
         (session (agent-session agent)))
    (is (eq :committed (plan-mode-controller-set controller agent t)))
    (is (fold-plan-mode (session-events session 0 nil :decode nil)))
    (is (same (list :active t) (plan-mode-controller-get controller agent)))
    ;; Immediately reversible, still without a boundary.
    (is (eq :committed (plan-mode-controller-set controller agent nil)))
    (is (null (fold-plan-mode (session-events session 0 nil :decode nil))))
    ;; A later boundary finds nothing pending — no double append.
    (boundary ctx agent :step-start)
    (is (= 2 (plan-mode-event-count session)))))

(test a-between-turns-reversal-of-a-mid-turn-pending-intent-cancels-without-logging
  (let* ((ctx (setup))
         (agent (agent-with-session))
         (controller (plan-mode-of ctx))
         (session (agent-session agent)))
    (open-turn session)
    (is (eq :queued (plan-mode-controller-set controller agent t)))
    (close-turn session)
    ;; Back to the logged state: the pending intent clears, nothing lands.
    (is (eq :cancelled (plan-mode-controller-set controller agent nil)))
    (is (zerop (plan-mode-event-count session)))
    (is (same (list :active nil) (plan-mode-controller-get controller agent)))))

(test a-between-turns-commit-narrates-when-the-last-header-told-the-model-otherwise
  (let* ((ctx (setup))
         (agent (agent-with-session :id "agent-idle-narrate"))
         (session (agent-session agent)))
    (header session)
    (plan-mode-controller-set (plan-mode-of ctx) agent t)
    (is (equal '("The user switched this session to plan mode.")
               (notice-texts session)))))

;;; ---------------------------------------------------------------------------
;;; The boundary flush
;;; ---------------------------------------------------------------------------

(test is-inert-when-no-selection-is-pending
  (let* ((ctx (setup))
         (agent (agent-with-session))
         (controller (plan-mode-of ctx))
         (session (agent-session agent)))
    (is (not (signals-p (lambda ()
                          (eikonal.harness.native.plan-mode::%on-boundary controller session)))))
    (is (zerop (plan-mode-event-count session)))))

(test flushes-from-pre-step-before-the-following-step-start
  (let* ((ctx (setup))
         (agent (agent-with-session))
         (controller (plan-mode-of ctx))
         (session (agent-session agent)))
    (open-turn session)
    (plan-mode-controller-set controller agent t)
    (boundary ctx agent :pre-step)
    (is (fold-plan-mode (session-events session 0 nil :decode nil)))
    (is (same (list :active t) (plan-mode-controller-get controller agent)))))

(test removes-the-pre-step-flush-when-the-plugin-fiber-is-disposed
  (let ((ctx (make-context)))
    (mount-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (tool-runtime-set-executor (context-get ctx +tool-runtime-service-name+)
                               (make-native-tool-executor))
    (mount-projection-seam ctx)
    (let* ((fiber (mount-plan-mode ctx +plan-config+))
           (agent (agent-with-session))
           (session (agent-session agent)))
      (open-turn session)
      (plan-mode-controller-set (plan-mode-of ctx) agent t)
      (fiber-dispose fiber)
      (boundary ctx agent :pre-step)
      (is (zerop (plan-mode-event-count session))))))

(test flushes-at-the-between-step-seam-too
  (let* ((ctx (setup))
         (agent (agent-with-session))
         (session (agent-session agent)))
    (plan-mode-controller-set (plan-mode-of ctx) agent t)
    (boundary ctx agent :step-start)
    (is (fold-plan-mode (session-events session 0 nil :decode nil)))))

(test nets-out-a-flip-sequence-that-returns-to-the-folded-mode
  (let* ((ctx (setup))
         (agent (agent-with-session))
         (controller (plan-mode-of ctx))
         (session (agent-session agent)))
    (open-turn session)
    (plan-mode-controller-set controller agent t)
    (plan-mode-controller-set controller agent nil)
    (boundary ctx agent :pre-step)
    (is (zerop (plan-mode-event-count session)))
    (is (null (notice-texts session)))))

(test narrates-nothing-before-the-first-request-header
  (let* ((ctx (setup))
         (agent (agent-with-session))
         (session (agent-session agent)))
    (plan-mode-controller-set (plan-mode-of ctx) agent t)
    (boundary ctx agent :pre-step)
    (is (null (notice-texts session)))))

(test narrates-once-when-the-flushed-mode-differs-from-what-the-last-header-told-the-model
  (let* ((ctx (setup))
         (agent (agent-with-session))
         (session (agent-session agent)))
    (header session)
    (plan-mode-controller-set (plan-mode-of ctx) agent t)
    (boundary ctx agent :step-start)
    (is (equal '("The user switched this session to plan mode.")
               (notice-texts session)))
    (boundary ctx agent :step-start)
    (is (equal '("The user switched this session to plan mode.")
               (notice-texts session)))))

(test narrates-a-switch-back-to-the-default-mode-with-the-default-wording
  (let* ((ctx (setup))
         (agent (agent-with-session))
         (session (agent-session agent)))
    (session-append session :plan/mode (list :active t))
    (header session)
    (plan-mode-controller-set (plan-mode-of ctx) agent nil)
    (boundary ctx agent :step-start)
    (is (equal '("The user switched this session back to the default mode.")
               (notice-texts session)))))

(test stays-silent-when-the-header-already-reflects-the-flushed-mode
  (let* ((ctx (setup))
         (agent (agent-with-session))
         (session (agent-session agent)))
    (session-append session :plan/mode (list :active t))
    (header session)
    (session-append session :plan/mode (list :active nil))
    (plan-mode-controller-set (plan-mode-of ctx) agent t)
    (boundary ctx agent :step-start)
    (is (fold-plan-mode (session-events session 0 nil :decode nil)))
    (is (null (notice-texts session)))))

(defmacro with-failing-plan-mode-append (&body body)
  "Run BODY with a `session-append' that refuses every `plan/mode' write."
  `(let ((original (symbol-function 'eikonal.harness.native.session:session-append)))
     (unwind-protect
          (progn
            (setf (symbol-function 'eikonal.harness.native.session:session-append)
                  (lambda (target type data &key surface-op source-event-seqs)
                    (if (eq type :plan/mode)
                        (error "backend gone")
                        (funcall original target type data
                                 :surface-op surface-op
                                 :source-event-seqs source-event-seqs))))
            ,@body)
       (setf (symbol-function 'eikonal.harness.native.session:session-append) original))))

(test contains-an-append-failure-instead-of-blocking-the-prompt-or-the-turn
  (let* ((ctx (setup))
         (agent (agent-with-session))
         (controller (plan-mode-of ctx))
         (session (agent-session agent)))
    (open-turn session)
    (plan-mode-controller-set controller agent t)
    (with-failing-plan-mode-append
      (boundary ctx agent :step-start))
    ;; The failed flush re-parks the intent (cleared only after a landed append),
    ;; so the next healthy boundary converges the log with the picker's optimistic
    ;; state instead of dropping the switch forever.
    (is (same (list :active nil :pending t) (plan-mode-controller-get controller agent)))
    (boundary ctx agent :step-start)
    (is (fold-plan-mode (session-events session 0 nil :decode nil)))
    (is (not (member :pending (plan-mode-controller-get controller agent))))))

(test contains-a-pre-step-append-failure-and-keeps-the-intent-pending
  (let* ((ctx (setup))
         (agent (agent-with-session))
         (controller (plan-mode-of ctx))
         (session (agent-session agent)))
    (open-turn session)
    (plan-mode-controller-set controller agent t)
    (with-failing-plan-mode-append
      (boundary ctx agent :pre-step))
    (is (same (list :active nil :pending t) (plan-mode-controller-get controller agent)))))

;;; ---------------------------------------------------------------------------
;;; The soft layer
;;; ---------------------------------------------------------------------------

(test keeps-the-tool-schemas-identical-across-default-and-plan-mode
  (let* ((ctx (setup))
         (agent (agent-with-session))
         (default-assembly nil))
    (register-named-tools ctx '("read" "write"))
    (setf default-assembly (assemble-for ctx agent))
    (is (equal (list +exit-plan-mode-name+ "read" "write")
               (assembly-tool-names default-assembly)))
    (is (equal "" (assembly-section-text default-assembly +plan-policy-section-name+)))
    (session-append (agent-session agent) :plan/mode (list :active t))
    (let ((plan-assembly (assemble-for ctx agent)))
      (is (same (getf default-assembly :tools)
                (getf plan-assembly :tools)))
      (is (equal +test-plan-section+
                 (assembly-section-text plan-assembly +plan-policy-section-name+))))))

(test leaves-an-agent-less-assembly-untouched
  (let ((ctx (setup)))
    (register-named-tools ctx '("read"))
    (let ((assembly (system-prompt-assemble
                     (context-get ctx +system-prompt-service-name+) ctx)))
      (is (equal (list +exit-plan-mode-name+ "read")
                 (assembly-tool-names assembly)))
      (is (equal "" (assembly-section-text assembly +plan-policy-section-name+))))))

(test keeps-the-full-toolset-in-plan-mode-and-renders-the-configured-mode-section
  (let* ((ctx (setup))
         (agent (agent-with-session :id "agent-1" :active t)))
    (register-named-tools ctx '("read" "write" "todo_write"))
    (let ((assembly (assemble-for ctx agent)))
      (is (equal (list +exit-plan-mode-name+ "read" "todo_write" "write")
                 (sort (assembly-tool-names assembly) #'string<)))
      (is (equal +test-plan-section+
                 (assembly-section-text assembly +plan-policy-section-name+))))))

(test leaves-foreign-assemble-additions-alone
  ;; Plan guidance does not filter the registry, and since 0.2.1-rc.2 the waterfall
  ;; does not carry declarations at all: a listener that appends one is ignored
  ;; rather than merged, because availability belongs to registration conditions.
  (let ((ctx (make-context))
        (saw-tools 'unset))
    (mount-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (tool-runtime-set-executor (context-get ctx +tool-runtime-service-name+)
                               (make-native-tool-executor))
    (mount-projection-seam ctx)
    (context-on ctx 'system-prompt/assemble
                (lambda (assembly context next)
                  (declare (ignore assembly context))
                  (let ((final (funcall next)))
                    (setf saw-tools (getf final :tools :absent))
                    final)))
    (mount-plan-mode ctx +plan-config+)
    (register-named-tools ctx '("read"))
    (let* ((planning (agent-with-session :id "planning" :active t))
           (names (assembly-tool-names (assemble-for ctx planning))))
      (is (eq :absent saw-tools))
      (is (equal (list +exit-plan-mode-name+ "read") names)))
    (let ((defaulted (agent-with-session :id "defaulted")))
      (is (equal (list +exit-plan-mode-name+ "read")
                 (assembly-tool-names (assemble-for ctx defaulted)))))))

(test discloses-the-exit-tool-only-after-plan-mode-is-entered
  (let* ((ctx (setup))
         (registry (context-get ctx +tool-runtime-service-name+))
         (signal (make-abort-signal))
         (names (lambda (agent)
                  (let ((set (tool-runtime-resolve registry
                                                   (list :agent agent :signal signal))))
                    (prog1 (mapcar #'car (resolved-tool-set-view set agent))
                      (resolved-tool-set-dispose set)))))
         (active (agent-with-session :id "disclose-active" :active t))
         (blank (agent-with-session :id "disclose-blank")))
    ;; A Session that never entered plan mode is not offered a way out of it.
    (is (not (member +exit-plan-mode-name+ (funcall names blank) :test #'equal)))
    (is (member +exit-plan-mode-name+ (funcall names active) :test #'equal))
    ;; The disclosure latches: leaving plan mode does not withdraw the tool.
    (session-append (agent-session active) :plan/mode (list :active nil))
    (is (member +exit-plan-mode-name+ (funcall names active) :test #'equal))))

;;; ---------------------------------------------------------------------------
;;; No execution gating beyond the exit tool
;;; ---------------------------------------------------------------------------

(test passes-agent-less-and-default-mode-executions-through
  (let* ((ctx (setup))
         (agent (agent-with-session)))
    (register-named-tools ctx '("write"))
    (is (not (getf (call-tool ctx "write" +empty-object+) :is-error)))
    (is (not (getf (call-tool ctx "write" +empty-object+ :agent agent) :is-error)))))

(test runs-every-call-in-plan-mode-untouched
  (let* ((ctx (setup))
         (agent (agent-with-session :id "agent-1" :active t)))
    (register-named-tools ctx '("read" "write" "bash"))
    (dolist (name '("read" "write" "bash"))
      (is (not (getf (call-tool ctx name +empty-object+ :agent agent) :is-error))))))

;;; ---------------------------------------------------------------------------
;;; HMR disposal
;;; ---------------------------------------------------------------------------

(test unregisters-the-service-listeners-prompt-section-and-stable-exit-tool
  (let ((ctx (make-context)))
    (mount-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (tool-runtime-set-executor (context-get ctx +tool-runtime-service-name+)
                               (make-native-tool-executor))
    (mount-projection-seam ctx)
    (let* ((fiber (mount-plan-mode ctx +plan-config+))
           (agent (agent-with-session :id "disposed-recovery"))
           (session (agent-session agent)))
      (open-turn session)
      (plan-mode-controller-set (plan-mode-of ctx) agent t)
      (is (typep (plan-mode-of ctx) 'plan-mode-controller))
      (is (not (null (definition-of ctx +exit-plan-mode-name+))))
      (is (member +plan-policy-section-name+
                  (map 'list (lambda (section) (getf section :name))
                       (getf (system-prompt-assemble
                              (context-get ctx +system-prompt-service-name+) ctx)
                             :sections))
                  :test #'equal))
      (fiber-dispose fiber)
      (is (null (plan-mode-of ctx)))
      (is (null (definition-of ctx +exit-plan-mode-name+)))
      (is (not (member +plan-policy-section-name+
                       (map 'list (lambda (section) (getf section :name))
                            (getf (system-prompt-assemble
                                   (context-get ctx +system-prompt-service-name+) ctx)
                                  :sections))
                       :test #'equal)))
      (boundary ctx agent :step-start)
      (is (zerop (plan-mode-event-count session))))))
