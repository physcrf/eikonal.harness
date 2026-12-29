;;;; inbox.lisp --- activation-local admission around one continuable child
;;;;
;;;; Port of `packages/subagent/subagent/src/inbox.ts'.  Delegate Queue and Steer
;;;; to one live Agent until its Activation starts closing.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The close transaction is a job-completion
;;;;     `closingPromise: Promise<void> | undefined' and
;;;;     `Promise.withResolvers<void>()' have no direct counterpart; the port's
;;;;     synchronous-completion stand-in is EIKONAL.HARNESS.JOBS.JOBS:JOB-COMPLETION, which
;;;;     is what CLOSING memoizes and what CLOSE answers.
;;;;   `release' answers the completion it starts, not a promise
;;;;     The original takes `release: () => Promise<void>' and chains
;;;;     `release().then(resolve, reject)'.  Here RELEASE answers the
;;;;     job-completion of the work it started, and CLOSE listens on it, so a
;;;;     synchronous release that fails is rejected through the same pair.
;;;;   Delivery is synchronous
;;;;     `agent.steer' and `agent.followup' are the synchronous generics
;;;;     EIKONAL.HARNESS.CORE.AGENT spells AGENT-STEER and AGENT-FOLLOWUP.

(in-package #:eikonal.harness.native.subagent)

(alexandria:define-constant +subagent-deliveries+ '(:queue :steer)
  :test #'equalp
  :documentation "The two Agent inbox destinations a human prompt may select.")

(defun subagent-delivery-p (delivery)
  "Whether DELIVERY is one of the admitted destinations."
  (and (member delivery +subagent-deliveries+) t))

(defstruct (subagent-inbox (:constructor make-subagent-inbox (agent)))
  "One live continuable Agent's activation-local admission gate.

AGENT is the Agent whose inbox receives accepted deliveries, and CLOSING is the
memoized close transaction, or NIL while delivery remains open.  LOCK guards
the memoization: a settlement on the child's runner and a host teardown may both
reach the same close."
  (agent nil)
  (closing nil)
  (lock (eikonal.harness.threads:make-mutex :name "subagent inbox close")
        :read-only t))

(defun subagent-inbox-has-pending-p (inbox)
  "Whether INBOX's underlying Agent still has accepted work to claim."
  (let ((agent-inbox (agent-inbox (subagent-inbox-agent inbox))))
    (or (plusp (length (inbox-next-turn agent-inbox)))
        (plusp (length (inbox-next-step agent-inbox))))))

(defun subagent-inbox-deliver (inbox message delivery)
  "Submit MESSAGE through INBOX's Agent only while its Activation remains resident.

DELIVERY is :STEER to target the nearest step or :QUEUE to queue a distinct turn.
Signals ACTIVATION-CLOSING-ERROR once admission has closed, naming the child, as
the original's `ACTIVATION_CLOSING' arm does."
  (when (subagent-inbox-closing inbox)
    (error 'activation-closing-error
           :message (format nil
                            "subagent \"~a\" activation is being disposed; the message was not accepted"
                            (agent-id (subagent-inbox-agent inbox)))))
  (let ((agent (subagent-inbox-agent inbox)))
    (if (eq delivery :steer)
        (agent-steer agent message)
        (agent-followup agent message))))

(defun subagent-inbox-close (inbox release)
  "Close admission synchronously and share one asynchronous release.

RELEASE is a function of no arguments answering the job-completion of the one
release operation to run.  Answers the memoized close transaction: a second call
returns the first call's completion rather than starting a second release."
  (let ((existing nil)
        (completion nil))
    (eikonal.harness.threads:with-mutex ((subagent-inbox-lock inbox))
      (setf existing (subagent-inbox-closing inbox))
      (unless existing
        (setf completion (make-job-completion)
              (subagent-inbox-closing inbox) completion)))
    (if existing
        existing
        (progn
          (job-completion-listen
           (funcall release)
           (lambda (value error)
             (declare (ignore value))
             (if error
                 (job-completion-fail completion error)
                 (job-completion-settle completion nil))))
          completion))))
