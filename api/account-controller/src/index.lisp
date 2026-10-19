;;;; index.lisp --- the account controller's decisions
;;;;
;;;; Port of the decision half of `packages/api/account-controller/src/index.ts' and
;;;; `packages/credentials/deepseek-account/src/account-tasks.ts': which agents are
;;;; running account work, what a sign-out cancels, and how the expiry stream's
;;;; notifications coalesce.
;;;;
;;;; Differences from the original:
;;;;   Agents are plain facts
;;;;     `IS-RUNNING-ACCOUNT-TASK-P' takes an agent's status and the provider of its
;;;;     session's latest request, which is what the original reads through accessors.
;;;;   The expiry stream is a counter
;;;;     The original is an async generator with a wake promise.  `RECORD-SESSION-EXPIRED'
;;;;     counts, `TAKE-EXPIRY-NOTIFICATION' answers one at a time, and the carrier to be
;;;;     woken is the caller's.

(in-package #:eikonal.harness.api.account-controller)

(defparameter +account-provider+ "deepseek-account"
  "The provider route whose work a sign-out cancels.")

(defparameter +signed-out-cancel-reason+ "deepseek-account/signed-out"
  "The cancellation reason a signed-out account names.")

(defun is-running-account-task-p (status provider)
  "Whether an agent with STATUS and PROVIDER is running account work.

Only a running agent on the account route is cancelled by a sign-out: a throttled or
idle agent has no request to lose."
  (and (eq status :running) (equal provider +account-provider+)))

(defun has-running-account-tasks-p (agents)
  "Whether any of AGENTS is running account work.

AGENTS is a list of `(:status … :provider …)' plists."
  (some (lambda (agent)
          (is-running-account-task-p (getf agent :status) (getf agent :provider)))
        agents))

(defun signed-out-cancellations (agents)
  "The cancellations a sign-out publishes, one per running account task.

The reason is forwarded verbatim, and the inbox is kept: the user's next turn should
still see the work it had queued."
  (loop for agent in agents
        when (is-running-account-task-p (getf agent :status) (getf agent :provider))
          collect (list :agent-id (getf agent :id)
                        :kind :hook
                        :reason +signed-out-cancel-reason+
                        :keep-inbox t)))

(defstruct (expiry-watcher (:constructor make-expiry-watcher ()))
  "The credential-expiry notifications a client has not yet consumed."
  (pending 0)
  (closed-p nil))

(defun record-session-expired (watcher)
  "Count one `session-expired' notification."
  (unless (expiry-watcher-closed-p watcher)
    (incf (expiry-watcher-pending watcher)))
  watcher)

(defun take-expiry-notification (watcher)
  "One notification, oldest first, or NIL when none is pending.

Prior notifications are never replayed to a new subscriber: only what this watcher
counted is available."
  (when (and (not (expiry-watcher-closed-p watcher))
             (plusp (expiry-watcher-pending watcher)))
    (decf (expiry-watcher-pending watcher))
    :session-expired))

(defun close-expiry-watcher (watcher)
  "Stop the watcher: later notifications are dropped."
  (setf (expiry-watcher-closed-p watcher) t)
  watcher)
