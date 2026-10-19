;;;; threads.lisp --- the harness thread vocabulary over BORDEAUX-THREADS
;;;;
;;;; Every name here is the name the source already used for SB-THREAD, so a
;;;; call site changes its package prefix and nothing else.  The three names
;;;; BORDEAUX-THREADS does not answer are implemented below.

(in-package #:eikonal.harness.util.threads)

;;; ---------------------------------------------------------------------------
;;; Threads
;;; ---------------------------------------------------------------------------

(defun make-thread (function &key name)
  "Start FUNCTION on a new thread called NAME."
  (bt:make-thread function :name name))

(defun thread-alive-p (thread)
  "Whether THREAD is still running."
  (bt:thread-alive-p thread))

(defun thread-name (thread)
  "THREAD's name, or NIL."
  (bt:thread-name thread))

(defun current-thread ()
  "The thread executing this call."
  (bt:current-thread))

(defun all-threads ()
  "Every live thread the implementation knows about."
  (bt:all-threads))

(defun interrupt-thread (thread function)
  "Run FUNCTION on THREAD."
  (bt:interrupt-thread thread function))

(defun thread-yield ()
  "Give the scheduler a chance to run another thread."
  (bt:thread-yield))

(defun join-thread (thread &key (timeout nil timeout-p) (default nil))
  "Wait for THREAD, answering its result.

With no TIMEOUT this is BORDEAUX-THREADS' join.  With TIMEOUT, wait at most
TIMEOUT seconds and answer DEFAULT when the thread is still running; a thread
that finished inside the window is joined normally, so its value is returned.
The polling interval is deliberately small: the harness uses this only for
reader/watcher threads, not for high-frequency scheduling."
  (if (not timeout-p)
      (bt:join-thread thread)
      (let ((deadline (+ (get-internal-real-time)
                         (round (* timeout internal-time-units-per-second)))))
        (loop while (and (bt:thread-alive-p thread)
                         (< (get-internal-real-time) deadline))
              do (sleep 0.001))
        (if (bt:thread-alive-p thread)
            default
            (bt:join-thread thread)))))

;;; ---------------------------------------------------------------------------
;;; Locks
;;; ---------------------------------------------------------------------------

(defun make-mutex (&key name)
  "Create a non-recursive lock called NAME."
  (bt:make-lock name))

(defmacro with-mutex ((mutex) &body body)
  "Hold MUTEX while running BODY.  MUTEX is a place, as with SB-THREAD."
  `(bt:with-lock-held (,mutex) ,@body))

(defun make-recursive-lock (&key name)
  "Create a lock that the owning thread may acquire again."
  (bt:make-recursive-lock name))

(defmacro with-recursive-lock ((lock) &body body)
  "Hold recursive LOCK while running BODY."
  `(bt:with-recursive-lock-held (,lock) ,@body))

;;; ---------------------------------------------------------------------------
;;; Condition variables
;;; ---------------------------------------------------------------------------

(defun make-waitqueue (&key name)
  "Create a condition variable called NAME."
  (bt:make-condition-variable :name name))

(defun condition-wait (queue mutex &key timeout)
  "Wait on QUEUE, releasing MUTEX; answer whether the wait was notified."
  (bt:condition-wait queue mutex :timeout timeout))

(defun condition-broadcast (queue)
  "Wake every thread waiting on QUEUE.

BORDEAUX-THREADS has only CONDITION-NOTIFY, which wakes one waiter.  The
harness uses broadcast for its completion queues, where every waiter must
re-check its own predicate.  On SBCL the condition variable is an
SB-THREAD waitqueue, so the native broadcast is used; another implementation
would replace this one function."
  #+sbcl
  (sb-thread:condition-broadcast queue)
  #-sbcl
  (error "CONDITION-BROADCAST is not implemented for this Lisp."))

;;; ---------------------------------------------------------------------------
;;; Semaphores
;;; ---------------------------------------------------------------------------

(defun make-semaphore (&key name (count 0))
  "Create a semaphore called NAME with COUNT available permits."
  (bt:make-semaphore :name name :count count))

(defun wait-on-semaphore (semaphore &key timeout)
  "Take one permit from SEMAPHORE, waiting at most TIMEOUT seconds."
  (bt:wait-on-semaphore semaphore :timeout timeout))

(defun signal-semaphore (semaphore &key (count 1))
  "Return COUNT permits to SEMAPHORE."
  (bt:signal-semaphore semaphore :count count))
