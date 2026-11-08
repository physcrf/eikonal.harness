;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.interaction.user-approval/tests)

(def-suite approval-suite
  :description "The approval capability seam: the request path, the audit pair, and the policy fold.")

(in-suite approval-suite)

;;; ---------------------------------------------------------------------------
;;; Failure helpers
;;; ---------------------------------------------------------------------------

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT.

The failures that are not a typed error carry no class to match, so the report is
what this port can match — the same reason the original matches by message."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun ensure-projections (ctx)
  "Mount the projection registry on CTX unless its composition already provides one.

The approval service owns the `approvalState' unit, so it requires the registry;
composing that implicitly keeps every case here about approval rather than about
the registry it sits on."
  (unless (cordis:context-get ctx
                              eikonal.harness.session.session-projection:+session-projections-service-name+
                              :strict nil)
    (cordis:context-plugin
     ctx 'eikonal.harness.session.session-projection:session-projection-registry))
  ctx)

(defun load-plugin (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering the fiber.

Cordis records a startup failure on the fiber instead of signalling out of the
load, so a case that means to observe the failure calls FIBER-AWAIT, which
rethrows it."
  (ensure-projections ctx)
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defun mounted (&optional config)
  "Mount the approval service on a fresh context, answering CTX.

No system prompt is mounted: a deployment may answer approval requests without
ever rendering the policy, which is the composition every non-prompt case here
uses."
  (let ((ctx (make-context)))
    (load-plugin ctx 'approval-service config)
    ctx))

(defun approval-of (ctx)
  "The approval service CTX provides, read by the name a consumer would use."
  (context-get ctx +approval-service-name+))

;;; ---------------------------------------------------------------------------
;;; Sessions and agents
;;; ---------------------------------------------------------------------------
;;; The original's fake agent wraps a plain object exposing `seq', `eventAt', and
;;; `append'.  A real session's log is read and written through ordinary
;;; functions here, so the stub is a real detached session instead — which is
;;; also what the original's own policy describe does with `Session.create'.
;;; Only the turn opener is seeded: a `user/message' is validated against the
;;; ordered surface, and nothing in this module reads it.

(defun open-session (id)
  "A detached session named ID, inside an open turn.

The opened turn satisfies the request path's enclosure precondition."
  (let ((session (session-create id)))
    (session-append session :turn/start (list :turn 1))
    session))

(defclass recording-agent (agent)
  ((injected :initform '() :accessor recording-agent-injected))
  (:documentation
   "A live agent that records what was injected instead of queueing it.

The original spreads a `vi.fn()' over the stand-in object; here the injection is
a generic function, so recording it is a method."))

(defmethod agent-inject ((agent recording-agent) message)
  "Record MESSAGE on AGENT and answer it."
  (push message (recording-agent-injected agent))
  message)

(defun agent-for (session &optional (class 'agent))
  "A live agent over SESSION, with the members this module never reads defaulted.

The original casts an object literal to `Agent'; here an interface is a class, so
the stub is an instance of it, given the two members that would otherwise be
unbound."
  (make-instance class :id (session-id session) :session session
                       :inbox nil :ctx nil))

;;; ---------------------------------------------------------------------------
;;; Requests and the audit log
;;; ---------------------------------------------------------------------------

(defun request-of (agent &rest overrides)
  "The request a case asks about, with OVERRIDES winning over the defaults.

The original spreads OVERRIDES over `{agent, toolName: 'echo'}'.  Appending the
defaults puts the overrides first, and GETF reads the first occurrence."
  (append overrides (list :agent agent :tool-name "echo")))

(defun approval-events (session)
  "The approval audit and policy events SESSION carries, oldest first.

The original records what its fake `append' received; a real log is read back
instead, and the three approval types are what this module writes."
  (loop for event across (session-events session 0 nil :decode nil)
        when (member (event-type event) '(:approval/asked :approval/decided :approval/policy)
                     :test #'eq)
          collect event))

(defun event-types (events)
  "The types of EVENTS, in order."
  (mapcar #'event-type events))

(defun last-event (session)
  "The newest event SESSION carries, or NIL for an empty log."
  (let ((events (session-events session 0 nil :decode nil)))
    (if (zerop (length events)) nil (aref events (1- (length events))))))

;;; ---------------------------------------------------------------------------
;;; Warnings
;;; ---------------------------------------------------------------------------

(defvar *warnings* '()
  "Warnings the current test's sink received, newest first.")

(defun %message-text (message)
  "MESSAGE's arguments rendered, which is what the logger would print."
  (apply #'format nil (message-args message)))

(defun capture-logger-warnings (ctx)
  "Route CTX's WARN-level log messages into *WARNINGS*.

The sink is reset here, so each test reads only the warnings it caused."
  (setf *warnings* '())
  (logger-service-add-exporter
   ctx
   (make-exporter
    :levels (let ((table (make-hash-table :test 'equal)))
              (setf (gethash :default table) +log-warn+)
              table)
    :export-fn (lambda (message) (push (%message-text message) *warnings*)))))

(defun recorded-warnings ()
  "The warnings the current test's sink recorded, oldest first."
  (nreverse *warnings*))

(defun warned-about (fragment)
  "Whether the current test's sink recorded a warning naming FRAGMENT."
  (some (lambda (text) (search fragment text)) (recorded-warnings)))

;;; ---------------------------------------------------------------------------
;;; Reading the request-time contribution
;;; ---------------------------------------------------------------------------

(defun policy-entry (ctx context)
  "The `approval:policy' record in the assembly CONTEXT produces, or NIL.

An absent record and a record rendering the empty string are different answers,
so the entry itself is what the disposal case reads.  The entry name is spelled
here rather than read from the module, as the original's own case does."
  (find "approval:policy"
        (getf (system-prompt-assemble (context-get ctx +system-prompt-service-name+)
                                      ctx context)
              :contexts)
        :key (lambda (entry) (getf entry :name))
        :test #'equal))

(defun policy-context (ctx context)
  "The rendered `approval:policy' text for CONTEXT, or NIL without the entry."
  (let ((entry (policy-entry ctx context)))
    (and entry (getf entry :text))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests approval-suite "Harness approval seam Common Lisp port")
