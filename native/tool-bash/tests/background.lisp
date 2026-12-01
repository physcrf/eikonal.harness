;;;; background.lisp --- the generic-task adaptation of a process handle
;;;;
;;;; Port of `shell/tool-bash/tests/background-start.spec.ts'.  A stub process
;;;; handle whose exit the case releases on demand stands in for a real one, so a
;;;; case can observe the window between publication and exit.

(in-package #:eikonal.harness.native.tool-bash/tests)

(in-suite tool-bash-suite)

;;; ---------------------------------------------------------------------------
;;; A controlled process handle
;;; ---------------------------------------------------------------------------

(defclass stub-process (shell-process)
  ((read :initarg :read :initform (lambda () (list :delta "output" :lossy nil))
         :accessor stub-process-read)
   (released :initarg :released :initform nil :accessor stub-process-released)
   (kill-called :initform 0 :accessor stub-process-kill-called)
   (kill-error :initarg :kill-error :initform nil :accessor stub-process-kill-error))
  (:documentation
   "A hand-built process whose exit the case releases, and whose kill it counts."))

(defmethod shell-process-read-output ((process stub-process))
  (funcall (stub-process-read process)))

(defmethod shell-process-done ((process stub-process))
  (when (stub-process-released process)
    (job-completion-await (stub-process-released process)))
  nil)

(defmethod shell-process-kill ((process stub-process))
  (incf (stub-process-kill-called process))
  (when (stub-process-kill-error process)
    (error (stub-process-kill-error process)))
  ;; The termination request flips the facts; it does NOT release the exit, which
  ;; a case releases on its own — the original's `killed' promise is separate from
  ;; its `exited' one.
  (if (eq (shell-process-status process) :running)
      (progn
        (setf (shell-process-status process) :killed
              (shell-process-signal process) :sigterm)
        t)
      nil))

(defun process-handle (&key (read (lambda () (list :delta "output" :lossy nil)))
                             kill-error)
  "A running stub process, its exit completion, and its kill counter."
  (let ((released (make-job-completion)))
    (values (make-instance 'stub-process
                           :status :running
                           :exit-code nil
                           :signal nil
                           :read read
                           :released released
                           :kill-error kill-error)
            released)))

(defun settled-outcome (hooks &optional (seconds 5))
  "The outcome HOOKS' completion settles with, or a test failure when it times out."
  (multiple-value-bind (outcome error settled) (job-completion-await (job-hooks-done hooks) seconds)
    (declare (ignore error))
    (unless settled (error "the job did not settle within ~a seconds" seconds))
    outcome))

;;; ---------------------------------------------------------------------------
;;; processOutcome
;;; ---------------------------------------------------------------------------

(defun settled-process (&key (status :completed) (exit-code 0) (signal nil))
  "A process fixture whose facts are already stamped."
  (make-instance 'shell-process :status status :exit-code exit-code :signal signal))

(test process-outcome-maps-a-signal-killed-process
  (is (equal (list :status :killed :detail "signal: SIGTERM")
             (process-outcome (settled-process :status :killed :signal :sigterm)))))

(test process-outcome-maps-a-killed-process-without-a-recorded-signal
  (is (equal (list :status :killed :detail "killed before exit")
             (process-outcome (settled-process :status :killed :exit-code nil)))))

(test process-outcome-maps-a-completed-process-to-its-exit-code
  (is (equal (list :status :completed :detail "exit code: 3")
             (process-outcome (settled-process :exit-code 3)))))

(test process-outcome-reads-a-null-exit-code-as-zero
  (is (equal (list :status :completed :detail "exit code: 0")
             (process-outcome (settled-process :exit-code nil)))))

;;; ---------------------------------------------------------------------------
;;; processJob
;;; ---------------------------------------------------------------------------

(test keeps-output-empty-until-a-process-is-published-and-then-consumes-it
  (multiple-value-bind (child released) (process-handle)
    (let* ((prepared (make-job-completion))
           (render-called 0)
           (hooks (process-job
                   (lambda (signal)
                     (declare (ignore signal))
                     (job-completion-await prepared))
                   (lambda (process)
                     (incf render-called)
                     (getf (shell-process-read-output process) :delta)))))
      (is (equal "" (funcall (job-hooks-read-output hooks))))
      (is (= 0 render-called))
      (job-completion-settle prepared child)
      (is-true (wait-until (lambda () (equal "output" (funcall (job-hooks-read-output hooks))))))
      (setf (shell-process-status child) :completed
            (shell-process-exit-code child) 5)
      (job-completion-settle released t)
      (is (equal (list :status :completed :detail "exit code: 5")
                 (settled-outcome hooks))))))

(test aborts-pending-preparation-through-the-job-owned-signal
  (let ((received nil)
        (stop (make-job-completion)))
    (let ((hooks (process-job
                  (lambda (signal)
                    (setf received signal)
                    (abort-signal-listen signal (lambda (reason)
                                                  (job-completion-settle stop reason)))
                    (error "~a" (job-completion-await stop)))
                  (lambda (process)
                    (declare (ignore process))
                    "unreachable"))))
      (is-true (wait-until (lambda () received)))
      (is (null (abort-signal-aborted-p received)))
      (funcall (job-hooks-cancel hooks) "cancel pending confinement")
      (funcall (job-hooks-cancel hooks) "later cancellation")
      (is (equal "cancel pending confinement" (abort-signal-reason received)))
      (is (equal (list :status :killed :detail "cancel pending confinement")
                 (settled-outcome hooks)))
      (is (equal "" (funcall (job-hooks-read-output hooks)))))))

(test kills-a-process-that-materializes-after-cancellation-and-awaits-its-exit
  (multiple-value-bind (child released) (process-handle)
    (let* ((prepared (make-job-completion))
           (hooks (process-job (lambda (signal)
                                 (declare (ignore signal))
                                 (job-completion-await prepared))
                               (lambda (process)
                                 (declare (ignore process))
                                 "output"))))
      (funcall (job-hooks-cancel hooks) "cancel before process publication")
      (job-completion-settle prepared child)
      (is-true (wait-until (lambda () (plusp (stub-process-kill-called child)))))
      (is (= 1 (stub-process-kill-called child)))
      (is (null (nth-value 2 (job-completion-await (job-hooks-done hooks) 0.1))))
      (job-completion-settle released t)
      (is (equal (list :status :killed :detail "signal: SIGTERM")
                 (settled-outcome hooks))))))

(test cancels-a-published-process-once-and-keeps-done-pending-until-exit
  (multiple-value-bind (child released) (process-handle)
    (let ((hooks (process-job (lambda (signal)
                                (declare (ignore signal))
                                child)
                              (lambda (process)
                                (declare (ignore process))
                                "output"))))
      (is-true (wait-until (lambda () (equal "output" (funcall (job-hooks-read-output hooks))))))
      (funcall (job-hooks-cancel hooks) "stop")
      (funcall (job-hooks-cancel hooks) "stop again")
      (is (= 1 (stub-process-kill-called child)))
      (is (null (nth-value 2 (job-completion-await (job-hooks-done hooks) 0.1))))
      (job-completion-settle released t)
      (is (eq :killed (getf (settled-outcome hooks) :status))))))

(test joins-a-late-process-even-when-its-termination-request-throws
  (multiple-value-bind (child released) (process-handle :kill-error "termination failed")
    (let* ((prepared (make-job-completion))
           (hooks (process-job (lambda (signal)
                                 (declare (ignore signal))
                                 (job-completion-await prepared))
                               (lambda (process)
                                 (declare (ignore process))
                                 ""))))
      (funcall (job-hooks-cancel hooks) "stop before publication")
      (job-completion-settle prepared child)
      (is-true (wait-until (lambda () (plusp (stub-process-kill-called child)))))
      (is (null (nth-value 2 (job-completion-await (job-hooks-done hooks) 0.1))))
      (job-completion-settle released t)
      (is (equal (list :status :failed :detail "termination failed")
                 (settled-outcome hooks))))))

(test reports-a-startup-failure-through-job-completion-without-publishing-output
  (let ((render-called 0))
    (let ((hooks (process-job (lambda (signal)
                                (declare (ignore signal))
                                (error "remote sandbox unavailable"))
                              (lambda (process)
                                (declare (ignore process))
                                (incf render-called)
                                "unreachable"))))
      (is (equal (list :status :failed :detail "remote sandbox unavailable")
                 (settled-outcome hooks)))
      (is (equal "" (funcall (job-hooks-read-output hooks))))
      (is (= 0 render-called)))))

(test reports-a-primitive-upstream-abort-reason-as-a-failed-startup
  (let* ((upstream (make-abort-signal))
         (hooks nil))
    (abort-signal-abort upstream "upstream preparation stopped")
    (setf hooks (process-job
                 (lambda (signal)
                   (declare (ignore signal))
                   (when (abort-signal-aborted-p upstream)
                     (error (abort-signal-reason upstream)))
                   (error "unreachable"))
                 (lambda (process)
                   (declare (ignore process))
                   "")))
    (is (equal (list :status :failed :detail "upstream preparation stopped")
               (settled-outcome hooks)))))
