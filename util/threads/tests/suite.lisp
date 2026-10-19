;;;; suite.lisp --- the suite, its cases, and its entry point
;;;;
;;;; The cases use short sleeps and join every thread they start, so a failure
;;;; reports instead of leaving a live thread behind.

(in-package #:eikonal.harness.util.threads/tests)

(def-suite threads-suite
  :description "Threads, locks, condition variables, and semaphores over BORDEAUX-THREADS.")

(in-suite threads-suite)

(test a-thread-runs-and-joins
  (let ((thread (make-thread (lambda () 42) :name "threads-test-value")))
    (is (string= "threads-test-value" (thread-name thread)))
    (is (eql 42 (join-thread thread)))
    (is (not (thread-alive-p thread)))))

(test join-thread-times-out-with-a-default
  (let ((thread (make-thread (lambda () (sleep 0.3) :late)
                             :name "threads-test-timeout")))
    (is (eq :timeout (join-thread thread :timeout 0.01 :default :timeout)))
    (is (eq :late (join-thread thread)))))

(test with-mutex-protects-a-counter
  (let ((lock (make-mutex :name "threads-test-lock"))
        (counter 0)
        (threads '()))
    (dotimes (i 8)
      (push (make-thread
             (lambda ()
               (dotimes (j 100)
                 (with-mutex (lock) (incf counter))))
             :name (format nil "threads-test-counter-~d" i))
            threads))
    (dolist (thread threads) (join-thread thread))
    (is (= 800 counter))))

(test with-recursive-lock-can-be-reentered
  (let ((lock (make-recursive-lock :name "threads-test-recursive"))
        (depth 0))
    (with-recursive-lock (lock)
      (with-recursive-lock (lock)
        (incf depth)))
    (is (= 1 depth))))

(test condition-broadcast-wakes-every-waiter
  (let ((lock (make-mutex :name "threads-test-condition"))
        (queue (make-waitqueue :name "threads-test-condition-queue"))
        (ready 0)
        (woken 0)
        (threads '()))
    (dotimes (i 2)
      (push (make-thread
             (lambda ()
               (with-mutex (lock)
                 (incf ready)
                 (condition-wait queue lock)
                 (incf woken)))
             :name (format nil "threads-test-waiter-~d" i))
            threads))
    ;; Wait until both waiters hold the queue; then broadcast under the lock.
    (loop until (= ready 2) do (sleep 0.001))
    (with-mutex (lock) (condition-broadcast queue))
    (dolist (thread threads) (join-thread thread))
    (is (= 2 woken))))

(test semaphore-permits-are-counted
  (let ((semaphore (make-semaphore :name "threads-test-semaphore" :count 2)))
    (is (wait-on-semaphore semaphore :timeout 0.01))
    (is (wait-on-semaphore semaphore :timeout 0.01))
    (is (not (wait-on-semaphore semaphore :timeout 0.01)))
    (signal-semaphore semaphore)
    (is (wait-on-semaphore semaphore :timeout 0.01))))

(test the-current-thread-is-known
  (is (typep (current-thread) 'bt:thread))
  (is (member (current-thread) (all-threads))))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'threads-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness threads Common Lisp port~%" passed)
    (unless passed
      (error "The harness threads test suite failed."))
    passed))
