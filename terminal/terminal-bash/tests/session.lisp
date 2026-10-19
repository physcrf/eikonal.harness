;;;; session.lisp --- the persistent PTY session's readiness and teardown
;;;;
;;;; Port of the cases in `terminal-bash/tests/session.spec.ts' and the
;;;; session-level cases of `session-buffer.spec.ts'.  The original has 54 session
;;;; cases and this file has a subset of them, because the majority exist to pin
;;;; the interleaving of a promise chain that this port does not have: an
;;;; inspection that rejects while a terminal reply is pending, a timer that fires
;;;; while a write is draining, a stale poll continuation, and so on.  Every one of
;;;; those collapses into a single synchronous step here, so what is left to state
;;;; is the behaviour itself — which reads and signals happened, in what order, and
;;;; what the readiness contract decided.  LOG.MD's §八 records the mapping.

(in-package #:eikonal.harness.terminal.terminal-bash/tests)

(in-suite terminal-bash-suite)

;;; ---------------------------------------------------------------------------
;;; Helpers
;;; ---------------------------------------------------------------------------

(defun read-page (session &key offset count)
  "One scrollback page from SESSION."
  (terminal-backend-session-read session (list :offset offset :count count)))

(defun retained-text (session)
  "Everything SESSION's scrollback currently retains."
  (bounded-text-buffer-snapshot (pty-session-scrollback session)))

(defun wait-for-retained (session fragment &key (seconds 5))
  "Wait until SESSION's scrollback holds FRAGMENT."
  (wait-until (lambda () (search fragment (retained-text session))) :seconds seconds))

(defun call-with-session (overrides body)
  "Run BODY over a fresh session and its terminal, closing the session afterwards.

OVERRIDES is a plist of configuration overrides."
  (multiple-value-bind (session terminal)
      (apply #'open-session overrides)
    (unwind-protect (funcall body session terminal)
      (close-session session))))

(defmacro with-session ((session terminal &rest overrides) &body body)
  "Bind SESSION and TERMINAL over a fresh session, closing it afterwards."
  `(call-with-session (list ,@overrides)
     (lambda (,session ,terminal) ,@body)))

;;; ---------------------------------------------------------------------------
;;; Startup and readiness
;;; ---------------------------------------------------------------------------

(test startup-captures-the-controlled-prompt-as-motd
  (with-session (session terminal)
    (is (null (initialize-session session terminal)))
    (is (string= +controlled-prompt+ (terminal-backend-session-motd session)))
    (is (eq :running (getf (terminal-backend-session-status session) :kind)))))

(test a-prompt-settles-a-send-as-stdin-read-with-its-readable-viewport
  (with-session (session terminal)
    (initialize-session session terminal)
    (let ((operation (start-send session "" nil)))
      (emit-prompt terminal)
      (let ((result (terminal-send-operation-done operation)))
        (is (eq :stdin-read (terminal-send-result-wait-reason result)))
        (is (string= +controlled-prompt+ (terminal-send-result-viewport result)))
        (is (eq :running (getf (terminal-send-result-session-status result) :kind)))
        (is (null (terminal-send-result-truncated result)))
        ;; A settled operation refuses a second cancel, which is what makes a
        ;; speculative cancel safe.
        (is (null (terminal-send-operation-cancel operation)))))))

(test writes-the-requested-text-and-submits-explicitly
  ;; The Enter sequence is a carriage return character, spelled with `~c' rather
  ;; than a backslash escape: a Common Lisp string literal has no `\r'.
  (let ((return (string #\Return)))
    (with-session (session terminal)
      (initialize-session session terminal)
      (let ((operation (start-send session "hello" t)))
        (emit-prompt terminal)
        (terminal-send-operation-done operation)
        (is (equal (list (concatenate 'string "hello" return))
                   (fake-terminal-writes terminal))))
      (let ((operation (start-send session "no-submit" nil)))
        (emit-prompt terminal)
        (terminal-send-operation-done operation)
        (is (equal (list (concatenate 'string "hello" return) "no-submit")
                   (fake-terminal-writes terminal)))))))

(test does-not-reuse-a-pre-write-stdin-wait-as-post-write-readiness
  ;; The group is already waiting when the send starts, so that wait is not
  ;; evidence about this command; only a wait the group returns to counts.
  (with-session (session terminal :idle-silence-ms 500 :timeout-ms 3000)
    (initialize-session session terminal)
    (setf (fake-terminal-input-waiting terminal) t)
    (let ((operation (start-send session "echo ready" t)))
      (is (null (terminal-send-operation-settled-p operation)))
      (sleep 0.05)
      (is (null (terminal-send-operation-settled-p operation)))
      (setf (fake-terminal-input-waiting terminal) nil)
      (sleep 0.05)
      (is (null (terminal-send-operation-settled-p operation)))
      (setf (fake-terminal-input-waiting terminal) t)
      (is (eq :stdin-read
              (terminal-send-result-wait-reason
               (terminal-send-operation-done operation)))))))

(test an-exact-foreground-wait-settles-a-send
  ;; A child that took the foreground and is reading input is readiness even
  ;; without the controlled prompt, which is what an interactive child looks like.
  (with-session (session terminal :idle-silence-ms 500 :timeout-ms 3000)
    (initialize-session session terminal)
    (setf (fake-terminal-input-waiting terminal) t)
    (let ((operation (start-send session "python3" t)))
      ;; The pre-write inspection must have seen the shell's own group, so that the
      ;; child's group is a different one by the time readiness is probed.
      (is (wait-until (lambda () (member (concatenate 'string "python3" (string #\Return))
                                         (fake-terminal-writes terminal)
                                         :test #'equal))))
      (setf (fake-terminal-foreground-pgid terminal) 789)
      (emit-string terminal (format nil "Python~%>>> "))
      (let ((result (terminal-send-operation-done operation)))
        (is (eq :stdin-read (terminal-send-result-wait-reason result)))
        (is (string= (format nil "Python~%>>> ") (terminal-send-result-viewport result)))
        (is (eq :running (getf (terminal-send-result-session-status result) :kind)))))))

(test falls-back-to-inferred-idle-after-silence
  ;; Ordinary output with no prompt marker and no foreground wait: silence past
  ;; the idle bound is the only bound left, and it is what settles the send.
  (with-session (session terminal :idle-silence-ms 30 :exact-probe-after-ms 1000
                                      :timeout-ms 3000)
    (initialize-session session terminal)
    (let ((operation (start-send session "build" t)))
      (emit-string terminal (format nil "compiling~%"))
      (let ((result (terminal-send-operation-done operation)))
        (is (eq :inferred-idle (terminal-send-result-wait-reason result)))
        (is (string= (format nil "compiling~%") (terminal-send-result-viewport result)))))))

(test a-send-that-never-settles-times-out
  (with-session (session terminal :idle-silence-ms 10000 :exact-probe-after-ms 10000
                                      :timeout-ms 60)
    (declare (ignore terminal))
    (let ((operation (start-send session "" nil)))
      (let ((result (terminal-send-operation-done operation)))
        (is (eq :timeout (terminal-send-result-wait-reason result)))
        (is (eq :running (getf (terminal-send-result-session-status result) :kind)))))))

(test an-exit-settles-a-send-as-session-exit
  (with-session (session terminal :timeout-ms 3000)
    (let ((operation (start-send session "exit" t)))
      (fake-terminal-exit terminal :exit-code 3)
      (let ((result (terminal-send-operation-done operation)))
        (is (eq :session-exit (terminal-send-result-wait-reason result)))
        (is (eq :exited (getf (terminal-send-result-session-status result) :kind)))
        (is (= 3 (getf (terminal-send-result-session-status result) :exit-code)))))))

(test refuses-a-second-send-while-one-is-in-flight
  (with-session (session terminal :timeout-ms 3000)
    (let ((operation (send-then-prompt session terminal "slow" t)))
      (is (signalled-with "already has an active send"
                          (lambda () (start-send session "other" t))))
      (is (eq :stdin-read
              (terminal-send-result-wait-reason
               (terminal-send-operation-done operation))))
      ;; Once the first has settled its slot is free again.
      (let ((successor (send-then-prompt session terminal "next" t)))
        (is (eq :stdin-read
                (terminal-send-result-wait-reason
                 (terminal-send-operation-done successor))))))))

(test a-session-that-has-exited-refuses-a-send
  (with-session (session terminal :timeout-ms 3000)
    (fake-terminal-exit terminal)
    (is (wait-until (lambda () (eq :exited
                                   (getf (terminal-backend-session-status session)
                                         :kind)))))
    (is (signalled-with "has exited" (lambda () (start-send session "ls" t))))))

;;; ---------------------------------------------------------------------------
;;; Output retention
;;; ---------------------------------------------------------------------------

(test read-output-consumes-exactly-what-one-send-produced
  (with-session (session terminal)
    (initialize-session session terminal)
    (let ((operation (start-send session "" nil)))
      (emit-string terminal "abc")
      (is (wait-for-retained session "abc"))
      (is (equal (list :delta "abc" :truncated nil)
                 (terminal-send-operation-read-output operation)))
      (is (equal (list :delta "" :truncated nil)
                 (terminal-send-operation-read-output operation)))
      (emit-prompt terminal)
      (terminal-send-operation-done operation))))

(test validates-pagination-and-enforces-line-and-byte-bounds
  (with-session (session terminal :scrollback-lines 3 :scrollback-max-bytes 12
                                      :max-read-bytes 6)
    (is (string= "" (getf (read-page session) :text)))
    (initialize-session session terminal)
    (let ((operation (start-send session "" nil)))
      (emit-string terminal (format nil "一~%二~%三~%四"))
      (is (wait-until (lambda () (= 3 (getf (read-page session) :total-lines)))))
      (is (not (null (terminal-send-result-truncated
                      (terminal-send-operation-done operation)))))
      (let ((page (read-page session :offset 0 :count 3)))
        (is (<= (utf8-length (getf page :text)) 6))
        (is (not (null (getf page :truncated)))))
      (let ((page (read-page session :offset 999)))
        (is (string= "" (getf page :text)))
        (is (= 999 (getf page :line-begin)))
        (is (= 999 (getf page :line-end))))
      (is (signalled-with "offset" (lambda () (read-page session :offset -1))))
      (is (signalled-with "count" (lambda () (read-page session :count 0)))))))

(test a-read-cap-smaller-than-one-character-returns-nothing
  (with-session (session terminal :max-read-bytes 1 :timeout-ms 3000)
    (initialize-session session terminal)
    (let ((operation (start-send session "" nil)))
      (emit-string terminal "一")
      (is (wait-for-retained session "一"))
      (terminal-send-operation-done operation)
      (is (string= "" (getf (read-page session :offset 0 :count 1) :text))))))

(test replaces-invalid-utf-8-terminal-output
  (with-session (session terminal)
    (let ((operation (start-send session "" nil)))
      (emit-octets terminal (make-array 1 :element-type '(unsigned-byte 8)
                                          :initial-element #xFF))
      (is (wait-until (lambda () (plusp (length (retained-text session))))))
      (is (equal (list :delta (string (code-char #xFFFD)) :truncated nil)
                 (terminal-send-operation-read-output operation))))))

(test flushes-an-incomplete-utf-8-sequence-at-end-of-output
  (with-session (session terminal :timeout-ms 3000)
    (let ((operation (start-send session "" nil)))
      (emit-octets terminal (make-array 1 :element-type '(unsigned-byte 8)
                                          :initial-element #xE2))
      (fake-terminal-exit terminal)
      (is (string= (string (code-char #xFFFD))
                   (terminal-send-result-viewport
                    (terminal-send-operation-done operation)))))))

;;; ---------------------------------------------------------------------------
;;; Terminal protocol
;;; ---------------------------------------------------------------------------

(test answers-a-cursor-position-query-and-writes-the-reply
  (with-session (session terminal)
    (initialize-session session terminal)
    (let ((operation (start-send session "" nil)))
      ;; The prompt already moved the cursor to column six, and nothing has been
      ;; printed since, so the reply reports where the shell last left it.
      (emit-string terminal (format nil "~c[6n" #\Escape))
      (is (wait-until (lambda () (member (format nil "~c[1;6R" #\Escape)
                                         (fake-terminal-writes terminal)
                                         :test #'equal))))
      (emit-prompt terminal)
      (terminal-send-operation-done operation))))

(test drains-a-pending-reply-before-the-callers-input
  ;; The reply's own write is held open, so a protocol query is still outstanding
  ;; when the send begins; the drain in front of the caller's write is what keeps
  ;; the terminal's two readers from interleaving.
  (with-session (session terminal :timeout-ms 3000)
    (initialize-session session terminal)
    (let ((gate (sb-thread:make-semaphore :count 0))
          (held nil))
      (setf (fake-terminal-write-hook terminal)
            (lambda (data)
              (unless held
                (when (search (format nil "~c[" #\Escape) data)
                  (setf held t)
                  (sb-thread:wait-on-semaphore gate)))))
      ;; The query arrives while no send owns the session, so the reader takes it
      ;; and blocks in the reply's write.
      (emit-string terminal (format nil "~c[6n" #\Escape))
      (is (wait-until (lambda () held)))
      (is (pty-session-protocol-work-pending-p session))
      (is (equal '() (fake-terminal-writes terminal)))
      (let ((operation (start-send session "caller input" t)))
        ;; The drain holds the caller's write back until the reply has landed.
        (sleep 0.05)
        (is (equal '() (fake-terminal-writes terminal)))
        (sb-thread:signal-semaphore gate)
        (is (wait-until (lambda ()
                          (member (concatenate 'string "caller input" (string #\Return))
                                  (fake-terminal-writes terminal)
                                  :test #'equal))))
        (is (equal (list (format nil "~c[1;6R" #\Escape)
                         (concatenate 'string "caller input" (string #\Return)))
                   (fake-terminal-writes terminal)))
        (setf (fake-terminal-write-hook terminal) nil)
        (emit-prompt terminal)
        (terminal-send-operation-done operation)))))

;;; ---------------------------------------------------------------------------
;;; Signals and cancellation
;;; ---------------------------------------------------------------------------

(test signals-verified-groups-and-refuses-unresolved-or-shell-targeted-hard-kills
  (with-session (session terminal)
    (is (equal (list :delivered t :target-pgid 456)
               (terminal-backend-session-signal session :sigint)))
    (is (equal '((456 :sigint)) (fake-terminal-groups terminal)))
    (setf (fake-terminal-foreground-pgid terminal) 123)
    (is (signalled-with "terminate the terminal session"
                        (lambda () (terminal-backend-session-signal session :sigkill))))
    (setf (fake-terminal-foreground-pgid terminal) nil)
    (is (signalled-with "cannot resolve"
                        (lambda () (terminal-backend-session-signal session :sigterm))))))

(test cancelling-delivers-sigint-and-then-refuses-once-settled
  (with-session (session terminal :timeout-ms 3000)
    (initialize-session session terminal)
    (let ((operation (send-then-prompt session terminal "sleep 60" t)))
      (is (not (null (terminal-send-operation-cancel operation))))
      (is (equal '((456 :sigint)) (fake-terminal-groups terminal)))
      ;; The shell answers the interrupt by returning to its prompt.
      (emit-prompt terminal)
      (is (eq :stdin-read
              (terminal-send-result-wait-reason
               (terminal-send-operation-done operation))))
      (is (null (terminal-send-operation-cancel operation))))))

(test a-caller-signal-cancels-the-send-it-was-stated-for
  (with-session (session terminal :timeout-ms 3000)
    (initialize-session session terminal)
    (let ((signal (make-abort-signal)))
      (let ((operation (start-send session "sleep 60" t :signal signal)))
        (wait-for-write terminal (concatenate 'string "sleep 60" (string #\Return)))
        (abort-signal-abort signal "test aborted the send")
        (is (wait-until (lambda () (equal '((456 :sigint))
                                          (fake-terminal-groups terminal)))))
        (emit-prompt terminal)
        (is (eq :stdin-read
                (terminal-send-result-wait-reason
                 (terminal-send-operation-done operation))))))))

(test a-cancellation-during-the-pre-write-inspection-writes-nothing
  ;; The entry check cannot see a cancellation that lands while the foreground
  ;; inspection is open.  This port polls the caller's signal where the original
  ;; registers an abort listener, so the write guard re-reads it: without that
  ;; re-check the cancelled command was written to the shell and only then
  ;; interrupted, which is the opposite of what cancellation promises.
  (with-session (session terminal :timeout-ms 3000)
    (initialize-session session terminal)
    (let ((signal (make-abort-signal)))
      (setf (fake-terminal-inspect-hook terminal)
            (lambda ()
              ;; Cleared inside the hook so the send thread cannot miss the abort
              ;; to a race with the assertion below.
              (setf (fake-terminal-inspect-hook terminal) nil)
              (abort-signal-abort signal "test aborted during the inspection")))
      (let ((operation (start-send session "sleep 60" t :signal signal)))
        ;; The interrupt is delivered instead of the command.
        (is (wait-until (lambda () (equal '((456 :sigint))
                                          (fake-terminal-groups terminal)))))
        (is (null (fake-terminal-writes terminal)))
        (emit-prompt terminal)
        (is (eq :stdin-read
                (terminal-send-result-wait-reason
                 (terminal-send-operation-done operation))))))))

;;; ---------------------------------------------------------------------------
;;; Failures
;;; ---------------------------------------------------------------------------

(test a-failed-inspection-fails-the-operation
  (with-session (session terminal :timeout-ms 3000)
    (setf (fake-terminal-inspect-error terminal) "inspect failed")
    (let ((operation (start-send session "" nil)))
      (is (signalled-with "inspect failed"
                          (lambda () (terminal-send-operation-done operation)))))))

(test a-transport-failure-fails-the-operation-and-keeps-the-first-cause
  (with-session (session terminal :timeout-ms 3000)
    (declare (ignore terminal))
    (let ((operation (start-send session "run" t)))
      (pty-session-on-transport-failure session "output transport failed")
      (is (signalled-with "output transport failed"
                          (lambda () (terminal-send-operation-done operation))))
      (is (eq :exited (getf (terminal-backend-session-status session) :kind)))
      ;; A later symptom of the same broken transport is not what the caller reads.
      (pty-session-on-transport-failure session "later failure")
      (is (signalled-with "output transport failed"
                          (lambda () (terminal-backend-session-status-close session)))))))

(defun terminal-backend-session-status-close (session)
  "Close SESSION, which re-reports the retained transport failure."
  (terminal-backend-session-close session "transport"))

(test closing-is-idempotent-and-refuses-new-signals
  (let ((terminal (make-fake-terminal)))
    (setf (fake-terminal-throw-kill terminal) t)
    (let ((session (make-local-pty-session terminal (test-config :dispose-grace-ms 1))))
      (is (signalled-with "PTY cleanup failed (test)"
                          (lambda () (terminal-backend-session-close session "test"))))
      ;; The closing mark is never cleared, so a send and a signal are both
      ;; refused from here on.
      (is (signalled-with "closing" (lambda () (start-send session "" nil))))
      (is (signalled-with "closing"
                          (lambda () (terminal-backend-session-signal session :sigterm))))
      ;; A retry is a new attempt and reports its own reason.  The original states
      ;; this as `close('other')' answering the SAME pending promise, which only a
      ;; promise can do; the synchronous port re-runs the close instead.
      (is (signalled-with "PTY cleanup failed (other)"
                          (lambda () (terminal-backend-session-close session "other")))))))

(test reports-a-cleanup-failure-and-permits-a-retry
  (let ((terminal (make-fake-terminal)))
    (setf (fake-terminal-auto-exit terminal) nil
          (fake-terminal-terminate-error terminal)
          (make-condition 'simple-error :format-control "terminal cleanup failed"))
    (let ((session (make-local-pty-session terminal (test-config))))
      (let ((condition (signalled-condition
                        (lambda () (terminal-backend-session-close session "survivor")))))
        (is (typep condition 'pty-cleanup-error))
        (is (equal "survivor" (pty-cleanup-error-reason condition)))
        (is (string= "terminal cleanup failed"
                     (princ-to-string (pty-cleanup-error-cause condition)))))
      (is (equal '() (fake-terminal-kills terminal)))
      ;; The terminal is fixed, so the same close now succeeds.
      (setf (fake-terminal-terminate-error terminal) nil
            (fake-terminal-auto-exit terminal) t)
      (is (null (terminal-backend-session-close session "retry")))
      (is (equal '("SIGTERM") (fake-terminal-kills terminal))))))

(test stays-closed-only-once-the-retry-has-succeeded
  (let ((terminal (make-fake-terminal)))
    (let ((session (make-local-pty-session terminal (test-config))))
      (is (null (terminal-backend-session-close session "first")))
      (is (null (terminal-backend-session-close session "second")))
      ;; One termination, because the second close answered the existing state.
      (is (equal '("SIGTERM") (fake-terminal-kills terminal))))))

(test settles-an-active-send-as-session-exit-when-closed-mid-operation
  (with-session (session terminal :dispose-grace-ms 50 :timeout-ms 3000)
    (initialize-session session terminal)
    (let ((operation (start-send session "run" t)))
      ;; The shell returns to its prompt while the send is active; a running
      ;; readiness poll would otherwise mis-settle this as stdin_read once close
      ;; begins, so teardown must stop polling first.
      (emit-prompt terminal)
      (setf (fake-terminal-auto-exit terminal) nil)
      (let ((closing (sb-thread:make-thread
                      (lambda () (terminal-backend-session-close session "mid-send")))))
        (sleep 0.02)
        (fake-terminal-exit terminal :signal :sigterm)
        (is (eq :session-exit
                (terminal-send-result-wait-reason
                 (terminal-send-operation-done operation))))
        (sb-thread:join-thread closing)))))

;;; ---------------------------------------------------------------------------
;;; Failure settlement
;;; ---------------------------------------------------------------------------

(test a-failed-provider-write-settles-the-send-and-frees-the-session
  ;; A provider write failure used to escape the send's own thread: the operation
  ;; never settled, DONE waited without a bound, and the active slot stayed taken,
  ;; so every later send refused with a send-active error.
  (with-session (session terminal)
    (initialize-session session terminal)
    (setf (fake-terminal-throw-write terminal) t)
    (let ((operation (start-send session "boom" t)))
      ;; The failure reaches the caller through DONE rather than hanging forever.
      (is (signalled-with "write failed"
                          (lambda () (terminal-send-operation-done operation)))))
    ;; The slot is free again: a successor starts and settles normally.
    (setf (fake-terminal-throw-write terminal) nil)
    (let ((next (start-send session "" nil)))
      (emit-prompt terminal)
      (is (eq :stdin-read
              (terminal-send-result-wait-reason
               (terminal-send-operation-done next)))))))
