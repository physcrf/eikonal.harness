;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Differences from the original:
;;;;
;;;;   The service is mounted as a native service
;;;;     The source fixture loaded the Cordis plugin `approval-service' with
;;;;     CONTEXT-PLUGIN and read it back with CONTEXT-GET.  Here
;;;;     MOUNT-NATIVE-APPROVAL constructs APPROVAL-SERVICE from the projection
;;;;     registry, the optional prompt registry, and the row's configuration, and
;;;;     mounts it through the host's service-bundle row with a `:provide' mapping
;;;;     onto this module's service key.  A case reads the
;;;;     instance back with HOST-SERVICE, which is the production read a
;;;;     deployment row performs; no body in the service resolves a sibling.
;;;;
;;;;   The projection registry remains visible to the fixture
;;;;     The source mounted it implicitly for the `approvalState' unit.  The
;;;;     native service takes the registry instance as a mandatory constructor
;;;;     argument, so ENSURE-PROJECTIONS mounts the testkit's native registry and
;;;;     MOUNT-NATIVE-APPROVAL resolves it with HOST-SERVICE.

(in-package #:eikonal.harness.native.user-approval/tests)

(def-suite approval-suite
  :description "The native approval capability seam: the request path, the audit pair, the policy fold, and the service protocol.")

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
  (unless (host:context-get ctx
                              eikonal.harness.native.session-projection:+session-projections-service-name+
                              :strict nil)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx))
  ctx)

(defun load-plugin (ctx plugin &optional config)
  "Mount PLUGIN under CTX through the native host, answering its scope fiber."
  (eikonal.harness.util.test-support:mount-test-plugin ctx plugin config))

(defun mount-native-approval (ctx &optional configuration)
  "Mount the native approval service over CTX, answering (VALUES SERVICE FIBER).

CONFIGURATION is the row's own configuration plist, the same shape the source
plugin's config channel took: `:POLICY' is the one key.  PROJECTIONS is the
service's mandatory constructor argument and is resolved with HOST-SERVICE from
the registry the fixture mounted; SYSTEM-PROMPT is optional and resolved the same
way when a prompt registry is present.

The instance is constructed from those services (never resolved through a
context key inside the service) and mounted through the host's
NATIVE-CONTEXT-PLUGIN, whose `:provide' alist publishes it under
EIKONAL.HARNESS.NATIVE.USER-APPROVAL:+APPROVAL-SERVICE-NAME+ — the exact symbol
a consumer resolves.  Disposing the answered fiber stops the native context,
which runs the service's DEACTIVATE and withdraws both registrations."
  (ensure-projections ctx)
  (let* ((projections (host-service
                       ctx
                       eikonal.harness.native.session-projection:+session-projections-service-name+))
         (prompts (host-service ctx +system-prompt-service-name+))
         (service (make-approval-service
                   :context ctx
                   :projections projections
                   :system-prompt prompts
                   :configuration
                   (eikonal.harness.native.user-approval:make-approval-config
                    configuration))))
    (values
     service
     (load-plugin ctx 'native-context-plugin
                  (list :services (list service)
                        :provide
                        (list (cons :approval-service
                                    +approval-service-name+)))))))

(defun mounted (&optional config)
  "Mount the approval service on a fresh context, answering CTX.

No system prompt is mounted: a deployment may answer approval requests without
ever rendering the policy, which is the composition every non-prompt case here
uses."
  (let ((ctx (make-context)))
    (mount-native-approval ctx config)
    ctx))

(defun approval-of (ctx)
  "The approval service CTX provides, read by the name a consumer would use."
  (host-service ctx +approval-service-name+))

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
  "Route CTX's WARN-and-error log records into *WARNINGS*.

The host logger service owns one sink, and a child context shares it, so
replacing the sink here observes what any service logging through CTX reports."
  (setf *warnings* '())
  (setf (host:logger-service-sink (host:context-logger-service ctx))
        (lambda (message)
          (when (member (host:message-level message)
                        (list host:+log-error+ host:+log-warn+))
            (push (%message-text message) *warnings*)))))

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
    run-tests approval-suite "Harness native approval service")

;;; ---------------------------------------------------------------------------
;;; The policy decisions (RH2.4)
;;; ---------------------------------------------------------------------------

(test the-policy-decides-which-safety-classes-ask
  ;; :never asks about nothing; :ask asks before state-changing, process-running
  ;; and network actions, and not before reads.
  (dolist (safety '(:read :session :write :execute :network))
    (is (not (approval-required-p :never safety)))
    (is (tool-allowed-p :never safety)))
  (is (not (approval-required-p :ask :read)))
  (is (tool-allowed-p :ask :read))
  (dolist (safety '(:write :execute :network))
    (is (approval-required-p :ask safety))
    (is (not (tool-allowed-p :ask safety)))))

(test an-unknown-policy-asks-about-nothing
  (is (not (approval-required-p :some-future-policy :write)))
  (is (tool-allowed-p :some-future-policy :write)))
