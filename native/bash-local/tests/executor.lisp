;;;; executor.lisp --- the executor against a real bash and real processes
;;;;
;;;; Two upstream cases are not expressible here and are recorded as dropped:
;;;;   - `rejects invalid numeric config and timeout overrides' includes a NaN and a
;;;;     `graceMs: MAX_TIMER_DELAY_MS + 1' branch.  A NaN is checked directly by
;;;;     ASSERT-POSITIVE-FINITE below; the timer-bound branch has no counterpart
;;;;     because this port does not carry MAX_TIMER_DELAY_MS (LOG.MD §4.4).
;;;;   - `an asynchronous creation failure settles as killed with a stage-neutral
;;;;     note' relies on the Node provider reporting a bad workdir through `done',
;;;;     while the local provider refuses a bad directory synchronously at launch;
;;;;     the synchronous refusal is asserted instead, and the stage-neutral note is
;;;;     covered by the provider-rejection cases.
;;;; The `rejects on spawn failure (bad workdir)' case likewise reads this port's
;;;; own launch condition rather than Node's ENOENT-shaped one.
;;;;
;;;; Difference from the source suite:
;;;;
;;;;   The executor fiber is the mounting fiber
;;;;     The source's `plug' returned the Cordis plugin fiber and disposing it
;;;;     unloaded the executor while leaving the subprocess provider running.
;;;;     MOUNT-NATIVE-SHELL returns the adapter's fiber, whose disposal stops the
;;;;     native context — the same executor-only unload, read through the native
;;;;     container.

(in-package #:eikonal.harness.native.bash-local/tests)

(in-suite bash-local-suite)

(define-condition unprintable-error (error)
  ()
  (:report (lambda (condition stream)
             (declare (ignore condition stream))
             (error "this condition cannot be printed"))))

;;; ---------------------------------------------------------------------------
;;; Assertions the schema cannot state
;;; ---------------------------------------------------------------------------

(test assert-positive-finite-refuses-nan-infinity-and-non-positive-numbers
  (is (signalled-with "x must be a positive finite number"
                      (lambda () (assert-positive-finite "x" (sb-kernel:make-double-float
                                                              #x7ff80000 0)))))
  (is (signalled-with "x must be a positive finite number"
                      (lambda () (assert-positive-finite
                                  "x" sb-ext:double-float-positive-infinity))))
  (is (signalled-with "x must be a positive finite number"
                      (lambda () (assert-positive-finite "x" 0))))
  (is (signalled-with "x must be a positive finite number"
                      (lambda () (assert-positive-finite "x" -1))))
  (is (eql 5 (assert-positive-finite "x" 5))))

;;; ---------------------------------------------------------------------------
;;; shell-run
;;; ---------------------------------------------------------------------------

(test resolves-with-output-and-the-effective-timeout
  (with-setup (ctx bash provider (:timeout-ms 5000))
    (let ((result (shell-run bash (shell-resolve bash (list :command "echo hi")))))
      (is (eql 0 (shell-run-result-exit-code result)))
      (is (equal (format nil "hi~%") (collected-output-text (shell-run-result-stdout result))))
      (is (eql 5000 (shell-run-result-timeout-ms result))))))

(test uses-config-cwd-overridable-per-call
  (with-setup (ctx bash provider (:cwd "/tmp"))
    (let ((from-config (shell-run bash (shell-resolve bash (list :command "pwd")))))
      (is (string= "/tmp"
                   (string-trim '(#\Space #\Newline #\Return)
                                (collected-output-text (shell-run-result-stdout from-config))))))
    (let ((from-call (shell-run bash (shell-resolve bash (list :command "pwd" :workdir "/")))))
      (is (string= "/"
                   (string-trim '(#\Space #\Newline #\Return)
                                (collected-output-text (shell-run-result-stdout from-call))))))))

(test defaults-cwd-to-the-process-working-directory
  (with-setup (ctx bash provider)
    (let ((result (shell-run bash (shell-resolve bash (list :command "pwd")))))
      (is (string= (bash-local-current-directory)
                   (string-trim '(#\Space #\Newline #\Return)
                                (collected-output-text (shell-run-result-stdout result))))))))

(test caps-per-call-timeouts-at-max-timeout-ms
  (with-setup (ctx bash provider (:timeout-ms 1000 :max-timeout-ms 2000))
    (let ((result (shell-run bash (shell-resolve bash (list :command "true" :timeout-ms 99999)))))
      (is (eql 2000 (shell-run-result-timeout-ms result))))))

(test rejects-invalid-numeric-config-and-timeout-overrides
  (is (signalled-with "timeoutMs" (lambda () (setup '(:timeout-ms 0)))))
  (is (signalled-with "maxTimeoutMs" (lambda () (setup '(:max-timeout-ms 0)))))
  (is (signalled-with "maxOutputBytes" (lambda () (setup '(:max-output-bytes -1)))))
  (is (signalled-with "maxSpillBytes" (lambda () (setup '(:max-spill-bytes 0)))))
  (is (signalled-with "graceMs" (lambda () (setup '(:grace-ms 0)))))
  (with-setup (ctx bash provider)
    (is (signalled-with "request.timeoutMs"
                        (lambda () (shell-resolve bash (list :command "true" :timeout-ms 0)))))
    (is (signalled-with "request.timeoutMs"
                        (lambda () (shell-resolve bash (list :command "true" :timeout-ms -1)))))
    (is (signalled-with "request.stdoutMaxBytes"
                        (lambda () (shell-resolve bash (list :command "true"
                                                             :stdout-max-bytes 0)))))
    (is (signalled-with "request.stdoutMaxBytes"
                        (lambda () (shell-resolve bash (list :command "true"
                                                             :stdout-max-bytes -1)))))))

(test defaults-stdout-max-bytes-to-max-output-bytes-and-lets-callers-raise-stdout-only
  (with-setup (ctx bash provider (:max-output-bytes 100))
    (is (eql 100 (shell-exec-spec-stdout-max-bytes
                  (shell-resolve bash (list :command "true")))))
    (let* ((command (concatenate 'string
                                 "printf \"%.0sx\" $(seq 1 500); "
                                 "printf \"%.0se\" $(seq 1 500) >&2"))
           (result (shell-run bash (shell-resolve bash (list :command command
                                                             :stdout-max-bytes 500)))))
      (is (null (collected-output-truncated (shell-run-result-stdout result))))
      (is (equal (make-string 500 :initial-element #\x)
                 (collected-output-text (shell-run-result-stdout result))))
      (is (collected-output-truncated (shell-run-result-stderr result)))
      (is (<= (length (collected-output-text (shell-run-result-stderr result))) 100)))))

(test per-call-timeout-takes-precedence-under-the-cap-and-kills-on-expiry
  (with-setup (ctx bash provider (:timeout-ms 60000))
    (let ((result (shell-run bash (shell-resolve bash (list :command "sleep 60"
                                                            :timeout-ms 100)))))
      (is (shell-run-result-timed-out result))
      ;; Mutually exclusive: a timeout classifies as timedOut, never also aborted.
      (is (null (shell-run-result-aborted result)))
      (is (eql 100 (shell-run-result-timeout-ms result))))))

(test propagates-abort-signals
  (with-setup (ctx bash provider)
    (let ((signal (make-abort-signal))
          (outcome nil))
      (let ((thread (sb-thread:make-thread
                     (lambda ()
                       (sleep 0.05)
                       (abort-signal-abort signal (make-condition 'simple-error))))))
        (setf outcome (shell-run bash (shell-resolve bash (list :command "sleep 60"
                                                                :signal signal))))
        (sb-thread:join-thread thread))
      (is (shell-run-result-aborted outcome))
      ;; Mutually exclusive: an upstream cancel classifies as aborted, never also timedOut.
      (is (null (shell-run-result-timed-out outcome))))))

(test classifies-a-self-killed-command-as-neither-timed-out-nor-aborted
  (with-setup (ctx bash provider (:timeout-ms 60000))
    (let ((result (shell-run bash (shell-resolve bash (list :command "kill -TERM $$")))))
      (is (eq :sigterm (shell-run-result-signal result)))
      (is (null (shell-run-result-timed-out result)))
      (is (null (shell-run-result-aborted result))))))

(test rejects-on-spawn-failure-bad-workdir
  (with-setup (ctx bash provider)
    (is (signals-p (lambda ()
                     (shell-run bash (shell-resolve bash (list :command "true"
                                                               :workdir "/nonexistent-dsh"))))))))

(test resolve-carries-stdin-env-dsh-env-and-run-threads-them-to-the-command
  (with-setup (ctx bash provider)
    (let* ((spec (shell-resolve bash (list :command "cat; echo \"[$SEAM_VAR][$DSH_SEAM_VAR]\""
                                           :stdin (format nil "piped~%")
                                           :env '(("SEAM_VAR" . "env-ok"))
                                           :dsh-env '(("DSH_SEAM_VAR" . "dsh-ok"))))))
      (is (equal (format nil "piped~%") (shell-exec-spec-stdin spec)))
      (is (equal '(("SEAM_VAR" . "env-ok")) (shell-exec-spec-env spec)))
      (is (equal '(("DSH_SEAM_VAR" . "dsh-ok")) (shell-exec-spec-dsh-env spec)))
      (let ((result (shell-run bash spec)))
        (is (equal (format nil "piped~%[env-ok][dsh-ok]~%")
                   (collected-output-text (shell-run-result-stdout result))))))))

(test resolve-omits-stdin-env-dsh-env-when-the-request-supplies-none
  (with-setup (ctx bash provider)
    (let ((spec (shell-resolve bash (list :command "true"))))
      (is (null (member :stdin spec)))
      (is (null (member :env spec)))
      (is (null (member :dsh-env spec))))))

;;; ---------------------------------------------------------------------------
;;; shell-start
;;; ---------------------------------------------------------------------------

(test start-returns-immediately-with-a-running-handle-that-settles-as-completed
  (with-setup (ctx bash provider)
    (let ((process (shell-start bash (shell-resolve bash
                                                    (list :command "sleep 0.2; echo done")))))
      (is (eq :running (shell-process-status process)))
      (shell-process-done process)
      (is (eq :completed (shell-process-status process)))
      (is (eql 0 (shell-process-exit-code process))))))

(test threads-stdin-and-extra-env-into-a-background-process
  (with-setup (ctx bash provider)
    (let* ((spec (shell-resolve bash (list :command "cat; echo \"[$BG_VAR][$DSH_BG_VAR]\""
                                           :stdin (format nil "bg-stdin~%")
                                           :env '(("BG_VAR" . "bg-env"))
                                           :dsh-env '(("DSH_BG_VAR" . "bg-dsh-env")))))
           (process (shell-start bash spec))
           (output (read-until process "[bg-env][bg-dsh-env]")))
      (is (search "bg-stdin" output))
      (shell-process-done process)
      (is (eql 0 (shell-process-exit-code process))))))

(test read-output-is-consuming-and-reads-stay-valid-after-exit
  (with-setup (ctx bash provider)
    (let ((process (shell-start bash (shell-resolve bash
                                                    (list :command "echo first; sleep 1; echo second")))))
      (is (equal (format nil "first~%") (read-until process (format nil "first~%"))))
      (shell-process-done process)
      ;; Read-after-exit returns the remaining buffered output — once.
      (let ((second (shell-process-read-output process)))
        (is (equal (format nil "second~%") (shell-process-read-delta second)))
        (is (null (shell-process-read-lossy second)))
        (is (equal "" (shell-process-read-delta (shell-process-read-output process))))))))

(test read-output-marks-stderr-sections
  (with-setup (ctx bash provider)
    (let ((process (shell-start bash (shell-resolve bash
                                                    (list :command "echo out; echo err >&2")))))
      (shell-process-done process)
      (is (equal (format nil "out~%[stderr]~%err~%")
                 (shell-process-read-delta (shell-process-read-output process)))))))

(test read-output-reports-stderr-only-deltas-without-a-leading-newline
  (with-setup (ctx bash provider)
    (let ((process (shell-start bash (shell-resolve bash (list :command "echo err >&2")))))
      (shell-process-done process)
      (is (equal (format nil "[stderr]~%err~%")
                 (shell-process-read-delta (shell-process-read-output process)))))))

(test read-output-adds-a-separator-only-when-stdout-lacks-a-trailing-newline
  (with-setup (ctx bash provider)
    (let ((process (shell-start bash (shell-resolve bash
                                                    (list :command "printf out; echo err >&2")))))
      (shell-process-done process)
      (is (equal (format nil "out~%[stderr]~%err~%")
                 (shell-process-read-delta (shell-process-read-output process)))))))

(test read-output-flags-lossy-reads-and-reports-stdout-spill-paths
  (with-setup (ctx bash provider (:max-output-bytes 100))
    (let* ((command "for i in $(seq 1 100); do printf \"line-%04d\\n\" $i; done")
           (process (shell-start bash (shell-resolve bash (list :command command)))))
      (shell-process-done process)
      (let ((read (shell-process-read-output process)))
        ;; Window slid past offset 0 → lossy, spill path points at the full stream.
        (is (shell-process-read-lossy read))
        (is (not (null (shell-process-read-stdout-spill-path read))))))))

(test read-output-reports-stderr-spill-paths
  (with-setup (ctx bash provider (:max-output-bytes 100))
    (let* ((command "for i in $(seq 1 100); do printf \"line-%04d\\n\" $i >&2; done")
           (process (shell-start bash (shell-resolve bash (list :command command)))))
      (shell-process-done process)
      (let ((read (shell-process-read-output process)))
        (is (shell-process-read-lossy read))
        (is (not (null (shell-process-read-stderr-spill-path read))))
        (is (search "[stderr]" (shell-process-read-delta read)))))))

(test kill-requests-managed-range-termination-true-once-false-after-settlement
  (with-setup (ctx bash provider)
    (let ((process (shell-start bash (shell-resolve bash (list :command "sleep 60")))))
      (is (shell-process-kill process))
      (shell-process-done process)
      (is (eq :killed (shell-process-status process)))
      (is (eq :sigterm (shell-process-signal process)))
      (is (null (shell-process-kill process))))))

(test kill-returns-false-for-a-naturally-completed-process
  (with-setup (ctx bash provider)
    (let ((process (shell-start bash (shell-resolve bash (list :command "true")))))
      (shell-process-done process)
      (is (eq :completed (shell-process-status process)))
      (is (null (shell-process-kill process))))))

(test kill-escalation-uses-the-configured-grace-ms
  (with-setup (ctx bash provider)
    ;; The child echoes AFTER arming the trap, so waiting for the marker
    ;; guarantees SIGTERM is already ignored when the kill lands.
    (let ((process (shell-start bash (shell-resolve bash
                                                    (list :command "trap '' TERM; echo armed; sleep 60")))))
      (read-until process "armed")
      (shell-process-kill process)
      (shell-process-done process)
      (is (eq :killed (shell-process-status process)))
      (is (eq :sigkill (shell-process-signal process))))))

(test a-spec-signal-abort-settles-the-handle-as-killed-not-completed
  (with-setup (ctx bash provider)
    (let* ((signal (make-abort-signal))
           (process (shell-start bash (shell-resolve bash (list :command "sleep 60"
                                                                :signal signal)))))
      (abort-signal-abort signal (make-condition 'simple-error))
      (shell-process-done process)
      (is (eq :killed (shell-process-status process)))
      (is (eq :sigterm (shell-process-signal process))))))

(test a-self-signal-exit-settles-the-handle-as-killed-not-completed
  (with-setup (ctx bash provider)
    (let ((process (shell-start bash (shell-resolve bash (list :command "kill -TERM $$")))))
      (shell-process-done process)
      (is (eq :killed (shell-process-status process)))
      (is (null (shell-process-exit-code process)))
      (is (eq :sigterm (shell-process-signal process))))))

(test reports-both-unread-stderr-and-a-provider-rejection-exactly-once
  (with-scripted (ctx bash (make-fake-handle
                            :stderr "target stderr"
                            :failure (make-condition 'simple-error
                                                     :format-control "provider lost the direct outcome")))
    (let ((process (shell-start bash (shell-resolve bash (list :command "true")))))
      (shell-process-done process)
      (is (eq :killed (shell-process-status process)))
      (let ((output (shell-process-read-delta (shell-process-read-output process))))
        (is (search "target stderr" output))
        (is (search "subprocess failed before reporting an outcome:" output))
        (is (null (search "spawn failed:" output))))
      (is (equal "" (shell-process-read-delta (shell-process-read-output process)))))))

(test settles-an-unprintable-provider-rejection-instead-of-refusing-done
  (with-scripted (ctx bash (make-fake-handle :failure (make-condition 'unprintable-error)))
    (let ((process (shell-start bash (shell-resolve bash (list :command "true")))))
      (shell-process-done process)
      (is (eq :killed (shell-process-status process)))
      (is (search "unprintable provider failure"
                  (shell-process-read-delta (shell-process-read-output process))))
      (is (equal "" (shell-process-read-delta (shell-process-read-output process)))))))

;;; ---------------------------------------------------------------------------
;;; Process lifecycle ownership
;;; ---------------------------------------------------------------------------

(test a-background-process-survives-executor-fiber-disposal-and-dies-with-the-service
  (let* ((ctx (cordis:make-context))
         (manager (nth-value
                   1
                   (make-native-subprocess ctx :spill-dir *spill-dir*))))
    (unwind-protect
         (multiple-value-bind (executor executor-fiber)
             (mount-bash-local ctx :configuration (config))
           (declare (ignore executor))
           (let* ((bash (shell-of ctx))
                  ;; The child prints its own pid ($$ = the detached bash group
                  ;; leader) so the case can probe liveness through the public API.
                  (process (shell-start bash (shell-resolve bash
                                                            (list :command "echo $$; sleep 60"))))
                  (pid (parse-integer
                        (string-trim '(#\Space #\Newline #\Return)
                                     (read-until process (string #\Newline))))))
             (is (and (integerp pid) (plusp pid)))
             ;; Executor reload/disposal leaves background work running.
             (cordis:fiber-dispose executor-fiber)
             (is (eq :running (shell-process-status process)))
             (is (pid-alive-p pid))
             ;; Service disposal kills the group and awaits its exit (no orphans).
             (cordis:fiber-dispose manager)
             (wait-until (lambda () (not (eq :running (shell-process-status process)))))
             (is (not (pid-alive-p pid)))
             (shell-process-done process)
             (is (eq :killed (shell-process-status process)))))
      (ignore-errors (cordis:fiber-dispose (cordis:context-fiber ctx))))))

(test service-disposal-escalates-to-sigkill-for-term-trapping-children
  (let* ((ctx (cordis:make-context))
         (manager (nth-value
                   1
                   (make-native-subprocess ctx :spill-dir *spill-dir*))))
    (unwind-protect
         (progn
           (mount-bash-local ctx :configuration (config))
           (let* ((bash (shell-of ctx))
                  (finished (shell-start bash (shell-resolve bash (list :command "echo done"))))
                  (trapping (shell-start bash (shell-resolve bash
                                                             (list :command "trap '' TERM; echo armed; sleep 60")))))
             (shell-process-done finished)
             (is (eq :completed (shell-process-status finished)))
             (read-until trapping "armed")
             (cordis:fiber-dispose manager)
             ;; A settled process was untouched; the live one died by escalation.
             (is (eq :completed (shell-process-status finished)))
             (shell-process-done trapping)
             (is (eq :killed (shell-process-status trapping)))
             (is (eq :sigkill (shell-process-signal trapping)))))
      (ignore-errors (cordis:fiber-dispose (cordis:context-fiber ctx))))))
