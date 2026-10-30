;;;; audit.lisp --- startup policy: which inactive entries are fatal

(in-package #:eikonal.harness.boot.app-boot/tests)

(in-suite app-boot-suite)

(defun only-failure (ctx)
  "The single inactive entry CTX's tree holds, asserting that there is exactly one."
  (let ((failures (inactive-entries ctx)))
    (is (= 1 (length failures)))
    (first failures)))

;;; ---------------------------------------------------------------------------
;;; Rendering a failure
;;; ---------------------------------------------------------------------------

(test format-activation-error-renders-a-plain-value-as-it-stands
  (is (equal "plain text" (format-activation-error "plain text")))
  (is (equal "boom"
             (format-activation-error (make-condition 'simple-error
                                                      :format-control "boom")))))

(test format-activation-error-renders-every-wrapped-condition-once
  (let* ((inner (make-condition 'simple-error :format-control "boom"))
         ;; the same condition reachable twice, which is what a failed plugin
         ;; produces: it is both a member of the aggregate and its own cause
         (aggregate (make-condition 'cordis:aggregate-error
                                    :errors (list inner inner)
                                    :detail "activation failures"))
         (outer (make-condition 'boot-error :message "outer failed" :cause aggregate)))
    (is (equal (format nil "outer failed~%~a~%boom" (princ-to-string aggregate))
               (format-activation-error outer)))))

(test failure-detail-leads-with-the-phase-the-failure-happened-in
  (is (equal "during load: boom"
             (failure-detail (eikonal.harness.boot.app-boot::make-startup-outcome
                              :kind :failed :error "boom" :phase "during load"))))
  ;; a failure with no phase is just its message
  (is (equal "boom"
             (failure-detail (eikonal.harness.boot.app-boot::make-startup-outcome
                              :kind :failed :error "boom")))))

;;; ---------------------------------------------------------------------------
;;; Reading the settled tree
;;; ---------------------------------------------------------------------------

(test an-active-entry-is-not-reported
  (multiple-value-bind (ctx loader) (make-test-loader)
    (is (eq :active (cordis:fiber-state
                     (mount-entry loader '(:id "ok" :name "app-boot-ok")))))
    (is (null (inactive-entries ctx)))))

(test a-failed-plugin-is-reported-with-its-own-error
  (multiple-value-bind (ctx loader) (make-test-loader)
    (mount-entry loader '(:id "bad" :name "app-boot-fail"))
    (let* ((failure (only-failure ctx))
           (outcome (inactive-entry-outcome failure)))
      (is (eq :failed (startup-outcome-kind outcome)))
      (is (search "refused to start"
                  (format-activation-error (startup-outcome-error outcome))))
      (is (search "bad (app-boot-fail): " (inactive-diagnostic failure)))
      (is (search "refused to start" (inactive-diagnostic failure))))))

(test a-pending-plugin-is-reported-with-the-service-it-waits-for
  (multiple-value-bind (ctx loader) (make-test-loader)
    (mount-entry loader '(:id "waiting" :name "app-boot-pending"
                          :inject ((app-boot-missing . nil))))
    (let* ((failure (only-failure ctx))
           (outcome (inactive-entry-outcome failure)))
      (is (eq :pending (startup-outcome-kind outcome)))
      (is (equal (list 'app-boot-missing) (startup-outcome-missing outcome)))
      ;; the missing names are what a reader acts on, so they are in the text too
      (is (search "pending (waiting for service:"
                  (inactive-diagnostic failure))))))

(test a-pending-entry-with-nothing-missing-still-gives-a-reason
  ;; the original writes `missing.join(', ') || 'unknown'`: an empty list joins to
  ;; the empty string, which JavaScript reads as absent.  A Common Lisp string is
  ;; never false, so the emptiness has to be tested, and a reason has to appear
  ;; whether or not any name is missing.
  (multiple-value-bind (ctx loader) (make-test-loader)
    (declare (ignore ctx))
    (mount-entry loader '(:id "waiting" :name "app-boot-pending"))
    (let* ((entry (first (cordis-loader:entry-tree-entries loader)))
           (failure (eikonal.harness.boot.app-boot::make-inactive-entry
                     :entry entry
                     :outcome (eikonal.harness.boot.app-boot::make-startup-outcome
                               :kind :pending :missing '()))))
      (is (search "pending (waiting for services: unknown)"
                  (inactive-diagnostic failure)))
      ;; the grouped diagnostic prints the same text for the same reason
      (is (search "unknown"
                  (eikonal.harness.boot.app-boot::startup-diagnostic "test" (list failure) '()))))))

(test an-entry-whose-plugin-name-does-not-resolve-has-no-fiber
  ;; a failed import leaves the entry without a fiber, which is the only trace a
  ;; host has of a name the plugin table does not hold
  (multiple-value-bind (ctx loader) (make-test-loader)
    (let ((*error-output* (make-string-output-stream)))
      (is (null (mount-entry loader '(:id "broken" :name "app-boot-no-such-plugin")))))
    (let* ((failure (only-failure ctx))
           (outcome (inactive-entry-outcome failure)))
      (is (eq :failed (startup-outcome-kind outcome)))
      (is (equal "failed to import" (startup-outcome-error outcome))))))

(test a-disabled-expression-that-throws-is-an-entry-failure
  ;; ENTRY-UPDATE evaluates the expression while it is creating the entry, so the
  ;; failure leaves through the create rather than being recorded on a fiber
  (multiple-value-bind (ctx loader) (make-test-loader)
    (handler-case (mount-entry loader '(:id "x" :name "app-boot-ok"
                                        :disabled (:expr (error "boom"))))
      (error () nil))
    (let* ((failure (only-failure ctx))
           (outcome (inactive-entry-outcome failure)))
      (is (eq :failed (startup-outcome-kind outcome)))
      (is (equal "disabled expression failed" (startup-outcome-phase outcome)))
      (is (search "boom" (format-activation-error (startup-outcome-error outcome)))))))

(test a-disabled-entry-is-not-an-entry-failure
  ;; the policy is about an entry that was meant to activate and did not
  (multiple-value-bind (ctx loader) (make-test-loader)
    (mount-entry loader '(:id "off" :name "app-boot-ok" :disabled t))
    (is (null (inactive-entries ctx)))))

;;; ---------------------------------------------------------------------------
;;; The audit
;;; ---------------------------------------------------------------------------

(test an-inactive-required-entry-fails-the-boot
  (multiple-value-bind (ctx loader) (make-test-loader)
    (mount-entry loader '(:id "agent-loop" :name "app-boot-fail"))
    (let ((condition (handler-case (progn (audit-startup-entries ctx "test") nil)
                       (startup-error (condition) condition))))
      (is (typep condition 'startup-error))
      (is (search "test: startup failed: 1 required plugin did not activate"
                  (boot-error-message condition)))
      (is (search "agent-loop (required)" (boot-error-message condition)))
      (is (search "Package: app-boot-fail" (boot-error-message condition)))
      ;; the entries carry the same facts, for a caller that does not parse text
      (let ((diagnostic (first (startup-error-entries condition))))
        (is (equal "agent-loop" (startup-entry-diagnostic-id diagnostic)))
        (is (equal "app-boot-fail" (startup-entry-diagnostic-module diagnostic)))
        (is (startup-entry-diagnostic-required diagnostic))
        (is (eq :failed (startup-entry-diagnostic-fiber-state diagnostic)))))))

(test an-inactive-executor-entry-fails-the-boot
  ;; The execution form is a composition decision, so an enabled executor row that
  ;; did not activate leaves a deployment with no way to run a tool.
  (dolist (id '("tool-executor-native" "tool-executor-ptc"))
    (multiple-value-bind (ctx loader) (make-test-loader)
      (mount-entry loader (list :id id :name "app-boot-fail"))
      (let ((condition (handler-case (progn (audit-startup-entries ctx "test") nil)
                         (startup-error (condition) condition))))
        (is (typep condition 'startup-error))
        (is (search (format nil "~a (required)" id) (boot-error-message condition)))))))

(test an-inactive-entry-that-is-not-required-only-warns
  (multiple-value-bind (ctx loader) (make-test-loader)
    (mount-entry loader '(:id "bad" :name "app-boot-fail"))
    (let ((*error-output* (make-string-output-stream)))
      (is (null (audit-startup-entries ctx "test")))
      (let ((text (get-output-stream-string *error-output*)))
        (is (search "test: warning: 1 entry did not activate" text))
        (is (search "bad (app-boot-fail): " text))
        (is (search "refused to start" text))))))

(test a-required-id-that-is-not-in-the-tree-is-not-a-failure
  ;; a missing or disabled required id does not affect startup
  (multiple-value-bind (ctx loader) (make-test-loader)
    (mount-entry loader '(:id "ok" :name "app-boot-ok"))
    (is (null (audit-startup-entries ctx "test")))))

(test an-idle-tree-is-not-a-failure
  (multiple-value-bind (ctx loader) (make-test-loader)
    (declare (ignore loader))
    (is (null (audit-startup-entries ctx "test")))))
