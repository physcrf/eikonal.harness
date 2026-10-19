;;;; combinators.lisp --- parallel(), pipeline(), and the agent-slot pool
;;;;
;;;; Port of the combinators in `packages/workflow/workflow-ptc/src/runtime.ts': `parallel()`
;;;; maps each thunk's ordinary failure to `null` and lets a fatal workflow error abort the
;;;; whole script; `pipeline()` runs each item's stages in order with **no barrier between
;;;; stages**; and the agent slots are granted in FIFO order so a script cannot starve the
;;;; call it started first.
;;;;
;;;; Differences from the original:
;;;;   Concurrency is sequential here
;;;;     The original returns promises and awaits them together.  This port runs the same
;;;;     discipline over a synchronous list, which keeps the observable rules — which failure
;;;;     becomes `null`, which aborts, and what order per-item stages see — identical and
;;;;     testable without a scheduler.
;;;;   The slot pool answers a ticket
;;;;     `ACQUIRE-AGENT-SLOT' answers `:acquired' or a ticket; releasing wakes the oldest
;;;;     waiter, which is the FIFO promise chain.

(in-package #:eikonal.harness.workflow.workflow-ptc)

(defun %run-protected (thunk)
  "THUNK's value, `:null' for an ordinary failure, or a propagated fatal workflow error."
  (handler-case (funcall thunk)
    (workflow-error (condition)
      (if (workflow-error-fatal-p condition)
          (error condition)
          :null))
    (error () :null)))

(defun run-parallel (thunks)
  "THUNKS run, answering one entry each: its value or `:null'.

A fatal workflow error is re-signalled: a typo'd option or a tripped cap must kill the script
loudly, while a child's ordinary failure is that item's null."
  (mapcar #'%run-protected thunks))

(defun run-pipeline (items stages)
  "ITEMS run through STAGES, each item's stages in order and no barrier between stages.

Stage N+1 of one item starts as soon as that item finished stage N; another item may still be
in stage N.  The per-item failure rule is `run-parallel's': an ordinary failure becomes that
item's `:null' and stops its remaining stages; a fatal error aborts the whole script."
  (mapcar (lambda (item)
            (let ((value item)
                  (index 0)
                  (done nil))
              (dolist (stage stages)
                (unless done
                  (setf value (%run-protected (lambda () (funcall stage value item index))))
                  (if (eq value :null)
                      (setf done t)
                      (incf index))))
              value))
          items))

;;; ---------------------------------------------------------------------------
;;; The agent-slot pool
;;;;

(defstruct (agent-slot-pool (:constructor make-agent-slot-pool (max-slots)))
  (max-slots 1 :read-only t)
  (active 0)
  (waiters '()))

(defun acquire-agent-slot (pool)
  "Take a slot, answering `:acquired' or a ticket that `RELEASE-AGENT-SLOT' may grant.

A ticket is `(:waiter . FUNCTION)'; the caller keeps it and is called back when a slot frees.
Nothing is ever skipped: the queue is FIFO, so the first call to wait is the first granted."
  (if (< (agent-slot-pool-active pool) (agent-slot-pool-max-slots pool))
      (progn (incf (agent-slot-pool-active pool)) :acquired)
      ;; The callback member exists from the start: SETF GETF on an absent key would rebind the
      ;; plist instead of filling the pool's own copy.
      (let ((waiter (list :waiter nil :callback nil)))
        (setf (agent-slot-pool-waiters pool)
              (append (agent-slot-pool-waiters pool) (list waiter)))
        waiter)))

(defun release-agent-slot (pool)
  "Free one slot, granting the oldest waiter if there is one."
  (let ((waiter (pop (agent-slot-pool-waiters pool))))
    (if waiter
        ;; The slot passes straight to the waiter: ACTIVE stays where it was.
        (let ((callback (getf waiter :callback)))
          (when callback (funcall callback)))
        (when (plusp (agent-slot-pool-active pool))
          (decf (agent-slot-pool-active pool))))))

(defun set-waiter-callback (waiter callback)
  "Attach CALLBACK to WAITER, so a release can grant it."
  (setf (getf waiter :callback) callback)
  waiter)
