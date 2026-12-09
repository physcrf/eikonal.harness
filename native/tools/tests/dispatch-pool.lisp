;;;; dispatch-pool.lisp --- cancelling one group's running bodies

(in-package #:eikonal.harness.native.tools/tests)

(in-suite tools-suite)

(test a-cancelled-dispatch-group-kills-its-running-body
  ;; B3: before this, an early-ended parallel group left uncooperative bodies
  ;; running on the pool.  kill-tasks with a per-group category stops them, and
  ;; the killed worker is replaced so the pool stays usable.
  (let* ((pool (make-dispatch-pool :limit (lambda () 2)))
         (channel (dispatch-pool-open pool))
         (category (gensym "DISPATCH-TEST-"))
         (started (sb-thread:make-semaphore :count 0)))
    (unwind-protect
         (progn
           (dispatch-pool-submit
            pool channel :hang
            (lambda ()
              (sb-thread:signal-semaphore started)
              (loop (sleep 1)))
            :category category)
           (is (sb-thread:wait-on-semaphore started :timeout 2))
           (is (>= (dispatch-pool-cancel-group pool category) 1))
           (sleep 0.3)
           ;; lparallel surfaces the kill as TASK-KILLED-ERROR on the channel;
           ;; what matters is that no `:settled'/`:failed' tool result was posted.
           (let ((killed nil))
             (handler-case
                 (multiple-value-bind (report presentp)
                     (dispatch-pool-try-receive channel 0.2)
                   (declare (ignore report))
                   (is (not presentp) "a killed body must not post a result"))
               (lparallel:task-killed-error ()
                 (setf killed t)))
             (is (eq t killed) "the killed body surfaces as TASK-KILLED-ERROR, not a result"))
           ;; The killed lane is replaced: a later task still runs.
           (let ((channel2 (dispatch-pool-open pool)))
             (dispatch-pool-submit pool channel2 :ok
                                   (lambda () 42) :category (gensym "LATER-"))
             (multiple-value-bind (report presentp)
                 (dispatch-pool-try-receive channel2 3)
               (is (eq t presentp))
               (is (eq :settled (second report)))
               (is (= 42 (cddr report))))))
      (dispatch-pool-dispose pool))))

(test a-hung-body-is-bounded-by-the-group-timeout
  ;; RH1.1 chaos: a body that ignores every deadline must make the group's
  ;; bounded receive answer (NIL NIL), not block the turn forever.
  (let* ((pool (make-dispatch-pool :limit (lambda () 1)))
         (channel (dispatch-pool-open pool))
         (category (gensym "HUNG-TEST-"))
         (started (sb-thread:make-semaphore :count 0)))
    (unwind-protect
         (let ((*dump-thread-backtraces-on-timeout* nil))
           (dispatch-pool-submit
            pool channel :hang
            (lambda ()
              (sb-thread:signal-semaphore started)
              (loop (sleep 1)))
            :category category)
           (is (sb-thread:wait-on-semaphore started :timeout 2))
           (multiple-value-bind (report presentp)
               (dispatch-pool-try-receive channel 0.15)
             (is (not presentp) "the group gives up instead of waiting forever")
             (is (null report)))
           (is (>= (dispatch-pool-cancel-group pool category) 1)))
      (dispatch-pool-dispose pool))))

(test a-settled-body-answers-before-the-group-timeout
  (let* ((pool (make-dispatch-pool :limit (lambda () 1)))
         (channel (dispatch-pool-open pool)))
    (unwind-protect
         (progn
           (dispatch-pool-submit pool channel :fast (lambda () :done))
           (multiple-value-bind (report presentp)
               (dispatch-pool-try-receive channel 2)
             (is (eq t presentp))
             (is (eq :fast (first report)))
             (is (eq :settled (second report)))
             (is (eq :done (cddr report)))))
      (dispatch-pool-dispose pool))))

(test a-pooled-body-sees-the-dispatch-worker-binding
  ;; The batch scheduler reads this binding to run a nested group inline instead
  ;; of submitting it back to the pool its own worker came from (the subagent
  ;; deadlock).  The turn thread must keep the NIL value.
  (is (null eikonal.harness.native.tools::*dispatch-worker*))
  (let* ((pool (make-dispatch-pool :limit (lambda () 1)))
         (channel (dispatch-pool-open pool)))
    (unwind-protect
         (progn
           (dispatch-pool-submit pool channel :probe (lambda () eikonal.harness.native.tools::*dispatch-worker*))
           (multiple-value-bind (report presentp)
               (dispatch-pool-try-receive channel 2)
             (is (eq t presentp))
             (is (eq :settled (second report)))
             (is (eq t (cddr report)))))
      (dispatch-pool-dispose pool))))
