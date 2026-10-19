;;;; spawn.lisp --- the spawn request, its validation, and its handle
;;;;
;;;; Port of the `spawn' specs in `subprocess/subprocess-local/tests'.  Every case
;;;; here runs a real POSIX shell through the service, so the launch, the
;;;; process-group ownership, the per-stream dispositions, and the termination
;;;; ladder are all exercised on a real child rather than on a fake one.

(in-package #:eikonal.harness.subprocess.subprocess-local/tests)

(in-suite subprocess-local-suite)

;;; ---------------------------------------------------------------------------
;;; Synchronous validation
;;; ---------------------------------------------------------------------------

(test a-grace-period-that-is-not-positive-and-finite-is-refused
  (dolist (grace (list 0 -1 nil 0.0))
    (let ((condition (signaled-condition
                      (lambda ()
                        (validate-subprocess-spec
                         (spec :argv #("/bin/true") :grace-ms grace))))))
      (is (typep condition 'invalid-grace-error))
      (is (eq :invalid-grace (subprocess-local-error-code condition)))))
  (is (signalled-with "positive finite number"
                      (lambda ()
                        (validate-subprocess-spec (spec :argv #("/bin/true")
                                                        :grace-ms 0))))))

(test an-already-aborted-signal-refuses-the-spawn
  (let ((signal (make-abort-signal)))
    (abort-signal-abort signal "host cancelled")
    (let ((condition (signaled-condition
                      (lambda ()
                        (validate-subprocess-spec
                         (spec :argv #("/bin/true") :signal signal))))))
      (is (typep condition 'spawn-aborted-error))
      (is (eq :spawn-aborted (subprocess-local-error-code condition)))
      (is (string= "host cancelled" (spawn-aborted-error-reason condition)))
      (is (signalled-with "host cancelled"
                          (lambda ()
                            (validate-subprocess-spec
                             (spec :argv #("/bin/true") :signal signal))))))))

(test an-absent-or-empty-argv-is-refused
  (dolist (argv (list nil #() #("")))
    (let ((condition (signaled-condition
                      (lambda ()
                        (validate-subprocess-spec (spec :argv argv))))))
      (is (typep condition 'invalid-argv-error))
      (is (eq :invalid-argv (subprocess-local-error-code condition))))))

(test a-valid-request-is-answered-unchanged
  (let ((request (spec :argv #("/bin/true"))))
    (is (eq request (validate-subprocess-spec request)))))

(test a-null-character-in-a-spawn-input-is-refused
  ;; The platform hands an argument, a directory, and an environment entry to the
  ;; kernel as C strings, so a null would silently truncate the value at that
  ;; boundary; the original's `validateNoNullByte' refuses each of them.
  (let ((condition (signaled-condition
                    (lambda ()
                      (validate-subprocess-spec
                       (spec :argv (vector "/bin/true"
                                           (format nil "a~c b" #\Null))))))))
    (is (typep condition 'nul-in-spawn-input-error))
    (is (eq :nul-in-spawn-input (subprocess-local-error-code condition)))
    (is (not (null (search "args[0]" (princ-to-string condition))))))
  (is (typep (signaled-condition
              (lambda ()
                (validate-subprocess-spec
                 (spec :argv #("/bin/true")
                       :cwd (format nil "/tmp~c" #\Null)))))
             'nul-in-spawn-input-error)))

;;; ---------------------------------------------------------------------------
;;; The launch and its handle
;;; ---------------------------------------------------------------------------

(test a-command-runs-and-its-exit-code-is-reported
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let* ((handle (subprocess-spawn
                    runtime (spec :argv (sh-argv runtime "exit 3")
                                  :stdout (collect-mode 1024)
                                  :stderr (collect-mode 1024)))))
      (is (typep handle 'local-subprocess-handle))
      (is (equal (list :exit-code 3 :signal nil)
                 (subprocess-handle-done handle)))
      (is (subprocess-handle-wait-for-exit handle)))))

(test a-command-runs-in-the-specified-directory
  (let* ((directory (make-scratch-dir))
         (marker (write-file (join directory "marker.txt") "marker body")))
    (declare (ignore marker))
    (with-runtime (runtime :spill-dir directory)
      (let* ((handle (subprocess-spawn
                      runtime (spec :argv (sh-argv runtime "cat marker.txt")
                                    :cwd directory
                                    :stdout (collect-mode 1024)
                                    :stderr (collect-mode 1024)))))
        (subprocess-handle-done handle)
        (is (string= "marker body" (collected-text handle :stdout)))))))

(test a-pipe-mode-stream-is-handed-to-the-caller-raw
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((handle (subprocess-spawn
                   runtime (spec :argv (sh-argv runtime "printf hi")
                                 :stdout :pipe
                                 :stderr :inherit))))
      (subprocess-handle-done handle)
      (is (string= "hi" (stream-text (subprocess-handle-stdout handle))))
      ;; a piped stream is never collected, so no reader is promised for it
      (is (null (subprocess-handle-collected handle))))))

(test a-batch-payload-reaches-the-command-and-closes-its-input
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((handle (subprocess-spawn
                   runtime (spec :argv (sh-argv runtime "cat")
                                 :stdin (list :data "ping")
                                 :stdout (collect-mode 1024)
                                 :stderr (collect-mode 1024)))))
      ;; the seam exposes stdin exactly when the spec asked for :pipe
      (is (null (subprocess-handle-stdin handle)))
      (subprocess-handle-done handle)
      (is (string= "ping" (collected-text handle :stdout))))))

(test a-protocol-stream-is-exposed-for-ongoing-writes
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((handle (subprocess-spawn
                   runtime (spec :argv (sh-argv runtime "cat")
                                 :stdin :pipe
                                 :stdout (collect-mode 1024)
                                 :stderr (collect-mode 1024)))))
      (is (streamp (subprocess-handle-stdin handle)))
      (write-string "ping" (subprocess-handle-stdin handle))
      (finish-output (subprocess-handle-stdin handle))
      (close (subprocess-handle-stdin handle))
      (subprocess-handle-done handle)
      (is (string= "ping" (collected-text handle :stdout))))))

(test collected-streams-are-kept-apart
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((handle (subprocess-spawn
                   runtime (spec :argv (sh-argv runtime "printf out; printf err 1>&2")
                                 :stdout (collect-mode 1024)
                                 :stderr (collect-mode 1024)))))
      (is (equal (list :exit-code 0 :signal nil)
                 (subprocess-handle-done handle)))
      (is (string= "out" (collected-text handle :stdout)))
      (is (string= "err" (collected-text handle :stderr)))
      ;; reading is non-consuming, so a second read from zero answers the same
      (is (string= "out" (collected-text handle :stdout))))))

(test a-death-by-signal-is-reported-as-a-signal-keyword
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((handle (subprocess-spawn
                   runtime (spec :argv (sh-argv runtime "kill -KILL $$")
                                 :stdout :inherit
                                 :stderr :inherit))))
      (is (equal (list :exit-code nil :signal :sigkill)
                 (subprocess-handle-done handle))))))

(test a-collected-read-reports-the-total-and-then-the-empty-tail
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((handle (subprocess-spawn
                   runtime (spec :argv (sh-argv runtime "printf abcde")
                                 :stdout (collect-mode 1024)
                                 :stderr :inherit))))
      (subprocess-handle-done handle)
      (let ((first (collected-read handle :stdout 0)))
        (is (string= "abcde" (getf first :text)))
        (is (= 5 (getf first :next-offset)))
        (is (null (getf first :lossy))))
      (let ((second (collected-read handle :stdout 5)))
        (is (string= "" (getf second :text)))
        (is (null (getf second :lossy)))))))

;;; ---------------------------------------------------------------------------
;;; Termination
;;; ---------------------------------------------------------------------------

(test terminate-stages-term-over-a-running-command
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((handle (subprocess-spawn
                   runtime (spec :argv (sh-argv runtime "sleep 30")
                                 :stdout :inherit
                                 :stderr :inherit
                                 :grace-ms 5000))))
      (subprocess-handle-terminate handle)
      (is (equal (list :exit-code nil :signal :sigterm)
                 (subprocess-handle-done handle)))
      (is (subprocess-handle-wait-for-exit handle)))))

(test the-abort-signal-starts-the-same-termination-ladder
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let* ((signal (make-abort-signal))
           (handle (subprocess-spawn
                    runtime (spec :argv (sh-argv runtime "sleep 30")
                                  :stdout :inherit
                                  :stderr :inherit
                                  :grace-ms 5000
                                  :signal signal))))
      (abort-signal-abort signal)
      (is (equal (list :exit-code nil :signal :sigterm)
                 (subprocess-handle-done handle))))))

(test wait-for-exit-answers-nil-when-the-signal-had-already-aborted
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let* ((signal (make-abort-signal))
           (handle (subprocess-spawn
                    runtime (spec :argv (sh-argv runtime "sleep 30")
                                  :stdout :inherit
                                  :stderr :inherit
                                  :grace-ms 5000))))
      (abort-signal-abort signal "already gone")
      (is (null (subprocess-handle-wait-for-exit handle signal)))
      (subprocess-handle-terminate handle)
      (subprocess-handle-done handle)
      (is (subprocess-handle-wait-for-exit handle)))))

;;; ---------------------------------------------------------------------------
;;; Refusals that reach the service
;;; ---------------------------------------------------------------------------

(test a-missing-program-is-refused-synchronously-from-the-spawn
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((condition (signaled-condition
                      (lambda ()
                        (subprocess-spawn
                         runtime (spec :argv #("no-such-program-xyz")))))))
      (is (typep condition 'subprocess-executable-not-found-error)))))

(test the-control-channel-marker-is-reserved-for-the-provider
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((condition (signaled-condition
                      (lambda ()
                        (subprocess-spawn
                         runtime (spec :argv (sh-argv runtime "true")
                                       :env (list (cons +subprocess-control-env+
                                                        "pipe"))))))))
      (is (typep condition 'reserved-control-marker-error))
      (is (eq :reserved-control-marker (subprocess-local-error-code condition))))))

(test a-control-channel-that-cannot-be-reserved-is-refused
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((condition (signaled-condition
                      (lambda ()
                        (subprocess-spawn
                         runtime (spec :argv (sh-argv runtime "true")
                                       :control :pipe))))))
      (is (typep condition 'control-channel-unavailable-error))
      (is (eq :control-channel-unavailable (subprocess-local-error-code condition))))))

(test an-output-mode-outside-the-vocabulary-is-refused
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((condition (signaled-condition
                      (lambda ()
                        (subprocess-spawn
                         runtime (spec :argv (sh-argv runtime "true")
                                       :stdout :bogus))))))
      (is (typep condition 'invalid-output-mode-error))
      (is (eq :bogus (invalid-output-mode-error-mode condition))))))
