(in-package #:eikonal.harness.native.checkpoint-policy)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

;;; ---------------------------------------------------------------------------
;;; The three checkpoints
;;; ---------------------------------------------------------------------------

(define-condition checkpoint-failed (condition)
  ((cause :initarg :cause :reader checkpoint-failed-cause))
  (:documentation
   "One durable checkpoint flush failed; RETRY-CHECKPOINT is available to a handler.

SIGNALLED from inside %FLUSH-CHECKPOINT's restart-case, before the original CAUSE
is re-signalled.  The base wrapper retries once, because a transient durability
failure should not abort a turn; a second failure propagates exactly as before.")
  (:report (lambda (condition stream)
             (format stream "durable checkpoint failed: ~a"
                     (checkpoint-failed-cause condition)))))

(defun %flush-checkpoint (store session &optional (state (list nil)))
  "Flush SESSION through STORE, offering RETRY-CHECKPOINT and retrying once.

STATE is a one-element mutable list shared with the retry, so the outer
HANDLER-BIND sees that the budget is spent and does not retry again when the
retry's own condition unwinds back through it."
  (handler-bind
      ((checkpoint-failed
         (lambda (condition)
           (declare (ignore condition))
           (unless (car state)
             (setf (car state) t)
             (invoke-restart 'retry-checkpoint)))))
    (restart-case
        (handler-case (session-store-flush store session)
          (error (condition)
            (signal 'checkpoint-failed :cause condition)
            (error condition)))
      (retry-checkpoint ()
        :report "Retry the checkpoint flush once."
        (%flush-checkpoint store session state))
      (skip-checkpoint ()
        :report "Continue without completing this checkpoint."
        nil))))

(defun %checkpoint-model-request (store options next)
  "Make the request's logged prefix durable, then construct the downstream stream.

An absent or already-detached session id delegates untouched: neither names a live
session to flush."
  (let ((id (getf options :session-id)))
    (if (null id)
        (funcall next)
        (let ((session (session-store-get store id)))
          (if (null session)
              (funcall next)
              (progn (%flush-checkpoint store session)
                     (funcall next)))))))

(defun %checkpoint-tool-dispatch (store exec next)
  "Make a top-level call's recorded dispatch durable, then run the tool body.

A call with no agent, or one whose parent is stated, is a nested dispatch that
reuses its outer call's checkpoint and delegates immediately.  A call cancelled
while the checkpoint was in flight answers the canonical aborted-before-dispatch
result instead of running its body."
  (let ((agent (execution-agent exec)))
    (if (or (null agent) (execution-parent exec))
        (funcall next)
        (progn
          (%flush-checkpoint store (agent-session agent))
          (if (abort-signal-aborted-p (execution-signal exec))
              (tool-aborted-before-dispatch-result)
              (funcall next))))))

(defun %checkpoint-pre-step (store payload next)
  "Persist everything the preceding step committed, then continue pre-step.

The first step has nothing behind it beyond any prompt intake, so the flush is an
intentional no-op there."
  (%flush-checkpoint store (agent-session (getf payload :agent)))
  (funcall next))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(defun %install (store on)
  "Register the three checkpoints through ON and answer their disposers."
  (list
   (funcall on 'llm/stream
            (lambda (options next) (%checkpoint-model-request store options next)))
   (funcall on 'tools/execute
            (lambda (exec next) (%checkpoint-tool-dispatch store exec next)))
   (funcall on 'agent/pre-step
            (lambda (payload next) (%checkpoint-pre-step store payload next)))))

(define-service checkpoint-policy
    (:requires
     (list 'eikonal.harness.native.llm:llm
           eikonal.harness.native.session-persistence:+session-persistence-service-name+
           eikonal.harness.native.session:+sessions-service-name+
           eikonal.harness.native.tools:+tool-runtime-service-name+)
     :mixins disposable-service-mixin
     :documentation
     "The semantic durability checkpoints: request, tool dispatch, and step.

STORE is the session store every flush goes through; ON is the host listener
capability.  The other three services the ported plugin injected are the ROW's
dependencies: a composition only activates this policy where durability is
deployed, which is what the row-level `:inject' states.")
  ((store :initarg :store :reader checkpoint-policy-store)
   (on :initarg :on :reader checkpoint-policy-on)))

(defmethod activate ((service checkpoint-policy))
  (service-add-disposers
   service
   (reverse (%install (checkpoint-policy-store service)
                      (checkpoint-policy-on service))))
  service)
