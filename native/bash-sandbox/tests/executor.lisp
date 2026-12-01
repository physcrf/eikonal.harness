;;;; executor.lisp --- the executor against a recording fake provider and real bash
;;;;
;;;; Upstream's asynchronous cases are dropped, with reasons:
;;;;   - `preserves cancellation when a pending subprocess launch later rejects',
;;;;     `cancels run/start while confinement is pending without spawning', and
;;;;     `publishes a background process only after confinement completes' need a
;;;;     confinement that is pending across turns and a mockable spawn that rejects
;;;;     later.  Confinement is a synchronous call in this port, so there is no
;;;;     pending window and no interleaving to cancel into.
;;;;   - `foreground-timeout.spec.ts' and the three `.e2e.ts' files need fake
;;;;     timers, the unported `dsh-sandbox-local' provider, bwrap, Landlock, or
;;;;     Seatbelt.  `partial-landlock.spec.ts' needs `dsh-sandbox-local' and
;;;;     `node-addon-system/landlock-run'.
;;;;   - `keeps Node-shaped synchronous ENOEXEC ordinary' and `classifies a
;;;;     synchronous SubprocessRuntime EACCES' are Node spawn-error shapes with no
;;;;     counterpart in a provider that resolves the executable before it starts.
;;;;   - the two background `invalid-workdir' cases need a provider that reports a
;;;;     bad directory through `done'; this port's provider refuses one synchronously
;;;;     at launch, which the ordinary-error cases below assert instead.

(in-package #:eikonal.harness.native.bash-sandbox/tests)

(in-suite bash-sandbox-suite)

(defun cwd ()
  (bash-sandbox-current-directory))

;;; ---------------------------------------------------------------------------
;;; The provider hand-off
;;; ---------------------------------------------------------------------------

(test hands-the-provider-the-exact-bash-argv-and-the-per-call-policy-and-runs-the-returned-argv
  (with-sandbox (ctx bash provider)
    (declare (ignore provider))
    (let* ((command "echo 'a b' \"c'd\"")
           (result (shell-run bash (shell-resolve bash (list :command command)))))
      (is (equal (format nil "a b c'd~%")
                 (collected-output-text (shell-run-result-stdout result))))
      (is (equal (list :mode :read-only :denied nil :enforcement :full)
                 (shell-run-result-sandbox result)))
      (is (same (list (list :argv (vector "bash" "-c" command)
                            :policy (list :mode :read-only :workspace-root (cwd))))
                (calls-of ctx))))))

(test workspace-write-rides-the-policy-with-the-root-falling-back-to-the-working-directory
  (with-sandbox-of (ctx bash provider) '(:config (:grace-ms 200) :mode :workspace-write)
    (declare (ignore provider))
    (let ((result (shell-run bash (shell-resolve bash (list :command "true")))))
      (is (equal (list :mode :workspace-write :denied nil :enforcement :full)
                 (shell-run-result-sandbox result)))
      (is (equal (list :mode :workspace-write :workspace-root (cwd))
                 (getf (first (calls-of ctx)) :policy))))))

(test an-explicit-workspace-root-on-the-policy-wins
  (with-sandbox-of (ctx bash provider) '(:config (:grace-ms 200 :cwd "/tmp")
                                         :mode :workspace-write :workspace-root "/ws")
    (declare (ignore provider))
    (shell-run bash (shell-resolve bash (list :command "true")))
    (is (equal "/ws" (getf (getf (first (calls-of ctx)) :policy) :workspace-root)))))

(test the-provider-is-consulted-per-wrap-run-and-start-each-hand-off
  (with-sandbox (ctx bash provider)
    (declare (ignore provider))
    (shell-run bash (shell-resolve bash (list :command "true")))
    (let ((process (shell-start bash (shell-resolve bash (list :command "true")))))
      (shell-process-done process))
    (is (= 2 (length (calls-of ctx))))))

;;; ---------------------------------------------------------------------------
;;; Fail closed
;;; ---------------------------------------------------------------------------

(test propagates-the-providers-structured-sandbox-unavailable-on-run-and-start
  (let ((throwing (lambda (argv policy)
                    (declare (ignore argv policy))
                    (error (make-sandbox-unavailable-error :read-only)))))
    (with-sandbox-of (ctx bash provider) (list :config (list :grace-ms 200) :behavior throwing)
      (declare (ignore ctx provider))
      (let ((spec (shell-resolve bash (list :command "echo hi"))))
        (let ((condition (signalled-condition (lambda () (shell-run bash spec)))))
          (is (typep condition 'eikonal.harness.sandbox.sandbox:sandbox-unavailable-error))
          (is (equal +sandbox-unavailable-code+ (harness.error.code condition))))
        (is (typep (signalled-condition (lambda () (shell-start bash spec)))
                   'eikonal.harness.sandbox.sandbox:sandbox-unavailable-error))))))

(test preserves-an-already-aborted-foreground-call-as-cancellation
  (with-sandbox (ctx bash provider)
    (declare (ignore ctx provider))
    (let* ((signal (make-abort-signal))
           (reason (make-condition 'simple-error :format-control "caller stopped preparation"))
           (spec (shell-resolve bash (list :command "true" :signal signal))))
      (abort-signal-abort signal reason)
      (is (eq reason (signalled-condition (lambda () (shell-run bash spec))))))))

(test keeps-an-invalid-workdir-ordinary-with-the-provider-runner-form
  (with-sandbox (ctx bash provider)
    (declare (ignore ctx provider))
    (let ((condition
            (signalled-condition
             (lambda ()
               (shell-run bash (shell-resolve bash
                                              (list :command "true"
                                                    :workdir "/nonexistent-dsh")))))))
      (is (not (null condition)))
      (is (not (typep condition 'eikonal.harness.sandbox.sandbox:sandbox-unavailable-error))))))

(test keeps-an-invalid-workdir-ordinary-when-danger-full-access-bypasses-the-provider
  (with-sandbox-of (ctx bash provider) '(:config (:grace-ms 200) :mode :danger-full-access)
    (declare (ignore provider))
    (let ((condition
            (signalled-condition
             (lambda ()
               (shell-run bash (shell-resolve bash
                                              (list :command "true"
                                                    :workdir "/nonexistent-dsh")))))))
      (is (not (null condition)))
      (is (not (typep condition 'eikonal.harness.sandbox.sandbox:sandbox-unavailable-error))))))

;;; ---------------------------------------------------------------------------
;;; danger-full-access
;;; ---------------------------------------------------------------------------

(test danger-full-access-runs-unwrapped-without-consulting-the-provider
  (with-sandbox-of (ctx bash provider) '(:config (:grace-ms 200) :mode :danger-full-access)
    (declare (ignore provider))
    (let ((result (shell-run bash (shell-resolve bash (list :command "echo free")))))
      (is (equal (format nil "free~%")
                 (collected-output-text (shell-run-result-stdout result))))
      (is (equal (list :mode :danger-full-access :denied nil)
                 (shell-run-result-sandbox result)))
      (is (equal '() (calls-of ctx))))))

(test danger-full-access-start-passes-through-unwrapped-and-stamps-nothing
  (with-sandbox-of (ctx bash provider) '(:config (:grace-ms 200) :mode :danger-full-access)
    (declare (ignore provider))
    (let ((process (shell-start bash (shell-resolve bash (list :command "echo free-bg")))))
      (shell-process-done process)
      (is (null (shell-process-sandbox process)))
      (is (search "free-bg" (shell-process-read-delta (shell-process-read-output process))))
      (is (equal '() (calls-of ctx))))))

;;; ---------------------------------------------------------------------------
;;; Per-call sandbox policy
;;; ---------------------------------------------------------------------------

(test exposes-the-configured-default-as-the-capability-fact-and-resolve-stamps-it
  (with-sandbox (ctx bash provider)
    (declare (ignore ctx provider))
    (is (eq :read-only (shell-sandbox-mode bash)))
    (is (equal (list :mode :read-only :workspace-root (cwd))
               (shell-exec-spec-sandbox-policy
                (shell-resolve bash (list :command "true")))))))

(test an-explicit-policy-outranks-the-default-and-the-wrap-follows-it
  (with-sandbox (ctx bash provider)
    (declare (ignore provider))
    (let ((explicit (list :mode :workspace-write :workspace-root "/session/project")))
      (is (equal explicit
                 (shell-exec-spec-sandbox-policy
                  (shell-resolve bash (list :command "true" :sandbox-policy explicit)))))
      (shell-run bash (shell-resolve bash (list :command "true" :sandbox-policy explicit)))
      (shell-run bash (shell-resolve bash (list :command "true")))
      (is (equal (list explicit (list :mode :read-only :workspace-root (cwd)))
                 (mapcar (lambda (call) (getf call :policy))
                         (reverse (calls-of ctx))))))))

(test an-escalated-run-reports-the-mode-it-actually-ran-under
  (with-sandbox (ctx bash provider)
    (declare (ignore ctx provider))
    (let ((result (shell-run bash (shell-resolve
                                   bash (list :command "true"
                                              :sandbox-policy (list :mode :workspace-write
                                                                    :workspace-root (cwd)))))))
      (is (equal (list :mode :workspace-write :denied nil :enforcement :full)
                 (shell-run-result-sandbox result))))))

(test escalating-to-danger-full-access-bypasses-the-provider-entirely
  (with-sandbox (ctx bash provider)
    (declare (ignore provider))
    (let ((result (shell-run bash (shell-resolve
                                   bash (list :command "echo free"
                                              :sandbox-policy (list :mode :danger-full-access
                                                                    :workspace-root (cwd)))))))
      (is (equal (format nil "free~%")
                 (collected-output-text (shell-run-result-stdout result))))
      (is (equal (list :mode :danger-full-access :denied nil)
                 (shell-run-result-sandbox result)))
      (is (equal '() (calls-of ctx))))))

(test overlapping-background-jobs-settle-with-their-own-modes
  (with-sandbox (ctx bash provider)
    (declare (ignore provider))
    (let* ((escalated (shell-start bash (shell-resolve
                                         bash (list :command "sleep 0.3; echo \"x: Permission denied\" >&2; exit 1"
                                                    :sandbox-policy (list :mode :workspace-write
                                                                          :workspace-root (cwd))))))
           (plain (shell-start bash (shell-resolve bash (list :command "true")))))
      (shell-process-done plain)
      (shell-process-done escalated)
      (is (equal (list :mode :workspace-write :denied t :enforcement :full)
                 (shell-process-sandbox escalated)))
      (is (equal (list :mode :read-only :denied nil :enforcement :full)
                 (shell-process-sandbox plain))))))

;;; ---------------------------------------------------------------------------
;;; Result facts
;;; ---------------------------------------------------------------------------

(test carries-the-providers-partial-enforcement-fact-through-unchanged
  (let ((partial (lambda (argv policy)
                   (declare (ignore policy))
                   (list :argv (copy-seq argv) :enforcement :partial
                         :denial-signatures +unix-signatures+
                         :runner-failure-rules +runner-failure+))))
    (with-sandbox-of (ctx bash provider) (list :config (list :grace-ms 200) :behavior partial)
      (declare (ignore ctx provider))
      (let ((result (shell-run bash (shell-resolve bash (list :command "true")))))
        (is (equal (list :mode :read-only :denied nil :enforcement :partial)
                   (shell-run-result-sandbox result)))))))

(test keeps-a-successfully-launched-wrapped-child-exit-126-and-127-ordinary
  (let ((wrap-env (lambda (argv policy)
                    (declare (ignore policy))
                    (list :argv (concatenate 'vector #("env") argv)
                          :enforcement :full
                          :denial-signatures +unix-signatures+
                          :runner-failure-rules +runner-failure+))))
    (with-sandbox-of (ctx bash provider) (list :config (list :grace-ms 200) :behavior wrap-env)
      (declare (ignore ctx provider))
      (dolist (code (list 126 127))
        (let ((result (shell-run bash (shell-resolve
                                       bash (list :command (format nil "exit ~d" code))))))
          (is (eql code (shell-run-result-exit-code result)))
          (is (equal (list :mode :read-only :denied nil :enforcement :full)
                     (shell-run-result-sandbox result))))))))

(test reports-a-real-permission-failure-as-a-sandbox-denial
  (let* ((root (make-scratch-dir "dsh-sandbox-denied-"))
         (locked (concatenate 'string root "/locked")))
    (sb-posix:mkdir locked #o555)
    (with-sandbox (ctx bash provider)
      (declare (ignore ctx provider))
      (let ((result (shell-run bash (shell-resolve
                                     bash (list :command (format nil "echo x > ~a/f" locked))))))
        (is (not (eql 0 (shell-run-result-exit-code result))))
        (is (equal (list :mode :read-only :denied t :enforcement :full)
                   (shell-run-result-sandbox result)))))))

;;; ---------------------------------------------------------------------------
;;; Background sandbox facts
;;; ---------------------------------------------------------------------------

(test stamps-a-settled-denial
  (with-sandbox (ctx bash provider)
    (declare (ignore ctx provider))
    (let ((process (shell-start bash (shell-resolve
                                      bash (list :command "echo \"x: Permission denied\" >&2; exit 1")))))
      (shell-process-done process)
      (is (equal (list :mode :read-only :denied t :enforcement :full)
                 (shell-process-sandbox process))))))

(test a-foreground-runner-failure-throws-the-fail-closed-error-never-a-result
  (with-sandbox (ctx bash provider)
    (declare (ignore ctx provider))
    (let ((condition
            (signalled-condition
             (lambda ()
               (shell-run bash (shell-resolve
                                bash (list :command "echo \"fake-runner: ruleset rejected\" >&2; exit 125")))))))
      (is (typep condition 'eikonal.harness.sandbox.sandbox:sandbox-unavailable-error))
      (is (equal +sandbox-unavailable-code+ (harness.error.code condition)))
      (is (search "fake-runner: ruleset rejected" (princ-to-string condition))))))

(test a-foreground-runner-failure-outranks-denial
  (with-sandbox (ctx bash provider)
    (declare (ignore ctx provider))
    (is (typep (signalled-condition
                (lambda ()
                  (shell-run bash
                             (shell-resolve
                              bash (list :command (concatenate
                                                   'string
                                                   "echo \"fake-runner: cannot open rule path: "
                                                   "/x: Permission denied\" >&2; exit 125"))))))
               'eikonal.harness.sandbox.sandbox:sandbox-unavailable-error))))

(test a-settled-background-runner-failure-stamps-runner-failed-not-denied
  (with-sandbox (ctx bash provider)
    (declare (ignore ctx provider))
    (let ((process (shell-start bash (shell-resolve
                                      bash (list :command (concatenate
                                                           'string
                                                           "echo \"fake-runner: cannot open rule path: "
                                                           "/x: Permission denied\" >&2; exit 125"))))))
      (shell-process-done process)
      (is (equal (list :mode :read-only :denied nil :enforcement :full :runner-failed t)
                 (shell-process-sandbox process))))))

(test a-signal-killed-task-is-never-a-denial
  (with-sandbox (ctx bash provider)
    (declare (ignore ctx provider))
    (let ((process (shell-start bash (shell-resolve
                                      bash (list :command "echo \"Permission denied\" >&2; sleep 30")))))
      (wait-until (lambda ()
                    (search "Permission denied"
                            (shell-process-read-delta (shell-process-read-output process)))))
      (shell-process-kill process)
      (shell-process-done process)
      (is (equal (list :mode :read-only :denied nil :enforcement :full)
                 (shell-process-sandbox process))))))

(test an-escalated-danger-full-access-background-job-carries-no-facts
  (with-sandbox (ctx bash provider)
    (declare (ignore provider))
    (let ((process (shell-start bash (shell-resolve
                                      bash (list :command "echo bg-free"
                                                 :sandbox-policy (list :mode :danger-full-access
                                                                       :workspace-root (cwd)))))))
      (shell-process-done process)
      (is (null (shell-process-sandbox process)))
      (is (equal '() (calls-of ctx))))))

(test disposal-kills-wrapped-background-jobs
  (with-sandbox (ctx bash provider)
    (declare (ignore provider))
    (let ((process (shell-start bash (shell-resolve bash (list :command "sleep 30")))))
      (cordis:fiber-dispose (cordis:context-fiber ctx))
      (wait-until (lambda () (not (eq :running (shell-process-status process)))))
      (is (eq :killed (shell-process-status process))))))
