;;;; index.lisp --- the approval capability seam as a native service
;;;;
;;;; Port of @deepseek-ai/dsh-user-approval (src/index.ts).
;;;;
;;;; The single owner of the deployment's approval policy and of the ask/outcome
;;;; audit pair: the request path applies the session policy before any answerer
;;;; sees the question, dispatches the composed answerers through the requesting
;;;; agent's own carrier, and logs both halves of the pair to the requesting
;;;; session.  Missing answerers fail closed, and a grant applies only to the
;;;; action that was asked about.
;;;;
;;;; Differences from the original (besides the native lifecycle):
;;;;
;;;;   The dependencies are constructor arguments
;;;;     The source's plugin injected `sessionProjections' (mandatory)
;;;;     and depended on the prompt registry through an optional injection
;;;;     (optional), while reading both from the context in
;;;;     INITIALIZE-INSTANCE.  Here PROJECTIONS and SYSTEM-PROMPT are `:initarg's
;;;;     and CONTEXT is the registration context that owns the two effects.  No
;;;;     body resolves a service through a context lookup.  A deployment may
;;;;     answer approval requests without ever rendering the policy, so
;;;;     SYSTEM-PROMPT is optional; when it is stated, ACTIVATE contributes the
;;;;     request-time context.
;;;;
;;;;   Registration happens in ACTIVATE, not construction
;;;;     The source registered its projection fold in INITIALIZE-INSTANCE and its
;;;;     prompt context through CONTEXT-INJECT.  A native service stores every
;;;;     disposer and DEACTIVATE runs them in reverse, so both registrations move
;;;;     to ACTIVATE: the projection handle's disposer first, the prompt context's
;;;;     disposer second.  Construction still validates the configuration, so an
;;;;     unusable deployment fails before any registration exists.
;;;;
;;;;   The protocol reads the registration context through HOST
;;;;     APPROVAL-SERVICE-REQUEST, -OVERRIDE-OF, and -SET-POLICY are ordinary
;;;;     functions, not generic functions, so they cannot be specialized.  The
;;;;     native class holds the retained %STATE-HANDLE and specializes
;;;;     HOST:SERVICE-CTX and HOST:SERVICE-CONFIG on itself, so the waterfall
;;;;     dispatches from the constructor's context and the configured default
;;;;     answers like a framework service's.
;;;;
;;;;   The two closed unions are keyword vocabularies
;;;;
;;;;     `ApprovalOutcome' and `ApprovalPolicy' are keywords, so `cond' and
;;;;     `member' can dispatch and validate by EQL.  `ApprovalRequestId' is a
;;;;     branded string with an identity constructor; a brand is a type-level
;;;;     device with no runtime counterpart, so an id is a plain string here.
;;;;
;;;;   `types.ts' has no runtime content
;;;;
;;;;     It declares the id brand, the outcome union, and the request-event
;;;;     interface.  A Common Lisp package has no type-only module, so the shapes
;;;;     live in the docstrings of the functions that carry them instead of in a
;;;;     file of their own.
;;;;
;;;;   `invariant.ts' is not ported
;;;;
;;;;     Its declarations belong to `dsh-invariants', which this port records as
;;;;     not ported, so there is nothing for it to register with.
;;;;
;;;;   Configuration keys are keywords
;;;;
;;;;     `static Config' becomes the service's CONFIGURATION slot, as it does for
;;;;     every other ported service, and `:POLICY' is the one key it carries.
;;;;
;;;;   The request-time contribution is an optional injection
;;;;     `ctx.inject(['systemPrompt'], …)' runs its callback when that service
;;;;     appears and again whenever its provider changes.  The native service
;;;;     takes the registry instance, mounts and answers requests with no prompt
;;;;     registry at all, and contributes the context only when one was injected.
;;;;
;;;;   An absent optional member is NIL
;;;;
;;;;     The original spreads `callId' and `reason' in only when they are not
;;;;     `undefined', so a member explicitly set to `null' still reaches the
;;;;     event.  Here an absent member is NIL and the spread is a `when' on the
;;;;     value, and JSON null is the symbol `NULL', which is not NIL — so an
;;;;     explicit null reaches the event exactly as it does upstream.  Only a
;;;;     false is dropped, and no producer emits one for these two string
;;;;     members — the case that pins the shape omits them rather than nulling
;;;;     them — and an empty string survives in both, because `""' is true in
;;;;     Common Lisp just as it is not in JavaScript.
;;;;
;;;;   `request' is synchronous, and the abort race is a second check
;;;;
;;;;     The original awaits the answerer phase and races it against the request
;;;;     signal, so an abort that lands while an answerer is still pending wins
;;;;     and the late answer is discarded.  There is no event loop here: the
;;;;     answerer phase completes inside the call, so an abort can only be
;;;;     observed before the dispatch or during it, and the second check after
;;;;     the dispatch is what decides the race.  An abort after the dispatch
;;;;     returns is, by construction, too late to matter — which is exactly what
;;;;     the original's settled-promise no-op does.
;;;;
;;;;   A throwing answerer is contained by `handler-case'
;;;;
;;;;     The original enters the promise chain before dispatching so that a
;;;;     listener which throws before its first await lands in the same rejection
;;;;     path as an async one.  A Common Lisp dispatch has one path, so
;;;;     `handler-case' around the waterfall covers both, and a rogue return
;;;;     value outside the vocabulary is normalized the same way.

(in-package #:eikonal.harness.native.user-approval)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defconstant +approval-service-name+ 'approval
  "The name the approval service registers under, as a context key.

See EIKONAL.HARNESS.CORE.SESSION's +SESSIONS-SERVICE-NAME+ for why this is a symbol rather
than the original's string.")

(alexandria:define-constant +approval-outcomes+
    '(:allowed-once :rejected :cancelled :unavailable)
  :test #'equalp
  :documentation "Every outcome, for runtime normalization of answerer returns.")

(alexandria:define-constant +approval-policies+ '(:ask :never)
  :test #'equalp
  :documentation "Every policy, for option advertisement and runtime validation of untrusted input.")

(defgeneric approval-required-p (policy safety)
  (:documentation
   "Whether an action whose tool declares SAFETY needs a question under POLICY.

POLICY is one of +APPROVAL-POLICIES+; SAFETY is a tool's declared class
(:READ/:SESSION/:WRITE/:EXECUTE/:NETWORK, see TOOL-SAFETY; :SESSION is a
write to the session log only (todo, goal, working directory, present), not to
the host, so it needs no question).  The generic is the one place
the policy's meaning lives: :NEVER asks about nothing, :ASK asks before actions
that touch durable state, run a process, or leave the host, and a policy a
deployment adds answers with its own method.  It does not replace the sandbox:
approval decides whether to ask, the sandbox decides what is possible.")
  (:method ((policy (eql :never)) safety)
    (declare (ignore safety))
    nil)
  (:method ((policy (eql :ask)) safety)
    ;; :UNKNOWN is asked too: a tool that cannot say what it touches is
    ;; exactly the case a prompt exists for, and silence here would make
    ;; every unclassified (e.g. remote MCP) tool a hole in the table.
    (member safety '(:write :execute :network :unknown) :test #'eq))
  (:method (policy safety)
    (declare (ignore policy safety))
    nil))

(defgeneric tool-allowed-p (policy safety)
  (:documentation
   "Whether a call with SAFETY may run without a question under POLICY.

This is the complement APPROVAL-REQUIRED-P states, named because a host asks the
question in that direction: `may I run this now?'.  A policy that needs every
call confirmed answers NIL for the same classes APPROVAL-REQUIRED-P covers.")
  (:method (policy safety)
    (not (approval-required-p policy safety))))

(defparameter +never-sentence+
  (concatenate 'string
               "Approval prompts are disabled in this session: actions that "
               "require approval are rejected automatically — do not request "
               "sandbox escalation (do not set `sandbox_permissions`).")
  "The model-facing statement for the deterministic `never' policy, verbatim.")

(defparameter +ask-sentence+
  (concatenate 'string
               "Approval policy: ask. Operations that require approval may ask "
               "through the configured answerers; without an available answerer, "
               "the request fails closed.")
  "The model-facing statement for an interactive policy that may still fail closed.")

(alexandria:define-constant +policy-context-name+ "approval:policy"
  :test #'equalp
  :documentation "The runtime-context entry the current policy is rendered into.

A string, because it is the name a model-facing snapshot shows and the name a
composition would shadow.")

(defparameter +policy-schema+
  (schema-union
   (mapcar (lambda (policy) (schema-const policy)) +approval-policies+))
  "The closed policy vocabulary as a schema.")

(defparameter +config-schema+
  (schema-object
   (list :policy (schema-default +policy-schema+ :ask)))
  "The plugin's configuration shape: the deployment's default policy.

`:POLICY' defaults to `:ASK' — delegate to the composed answerers, fail closed
with none — so a deployment that wants the deterministic CI stance opts in
explicitly.")

(defun validate-config (config)
  "Validate CONFIG against the service's schema.

Answers two values like the native SCHEMA-VALIDATE, which is the
shape a host config channel expects: (VALUES CONFIG NIL) or (VALUES NIL ISSUES).
A NIL CONFIG is the schemaless construction the source test pins, and passes
through as NIL so the effective-policy fallback supplies :ASK."
  (schema-validate +config-schema+ config))

(defun resolve-configuration (configuration)
  "Validate CONFIGURATION, signalling the framework's validation condition.

Construction calls this before any registration, so a refused policy leaves no
half-mounted service behind."
  (multiple-value-bind (validated issues) (validate-config configuration)
    (when issues
      (error 'validation-error :issues issues))
    validated))

;;; ---------------------------------------------------------------------------
;;; The audit precondition
;;; ---------------------------------------------------------------------------

(defparameter +approval-state-schema+
  (schema-object
   (list :policy (schema-union
                  (list (schema-const "ask")
                        (schema-const "never")
                        (schema-const nil)))
         :turn-open (schema-boolean)))
  "The approval state: the session's override (or NIL) and whether a turn is open.

The policy is stored as the WIRE string the original's `'ask' | 'never'` enum is,
not as this port's keyword: the state is persisted to the projection cache and read
back through JSON, where a keyword round-trips as its name.  A keyword-constrained
schema would therefore reject every restored row; POLICY-WIRE / POLICY-KEYWORD do
the conversion at the boundary instead.

The turn flag mirrors the agent registry's enclosure without requiring that
service, which is why the fold owns a copy of it.")

(defun policy-wire (policy)
  "POLICY as the string its state and wire forms carry, or NIL.

Accepts this port's keyword and the wire string, because a log replayed from a
resumed session carries the string the durable event was written with."
  (cond ((null policy) nil)
        ((keywordp policy) (string-downcase (symbol-name policy)))
        ((stringp policy) (string-downcase policy))
        (t nil)))

(defun policy-keyword (value)
  "VALUE as this port's policy keyword, or NIL when nothing is recorded.

Accepts the stored string, so a restored row and a folded one read alike."
  (cond ((null value) nil)
        ((keywordp value) value)
        ((stringp value)
         (find-symbol (string-upcase value) :keyword))
        (t nil)))

(defun %approval-state-apply (state event)
  "Fold one committed EVENT into STATE, answering the same reference when unchanged.

Unchanged references are what suppress downstream work, so a policy event that
repeats the current policy and a turn boundary that is already in the requested
position both answer STATE itself."
  (case (event-type event)
    (:approval/policy
     (let ((policy (policy-wire (approval-policy-event-policy event))))
       (if (equal (getf state :policy) policy)
           state
           (list :policy policy :turn-open (getf state :turn-open)))))
    (:turn/start
     (if (getf state :turn-open)
         state
         (list :policy (getf state :policy) :turn-open t)))
    (:turn/end
     (if (getf state :turn-open)
         (list :policy (getf state :policy) :turn-open nil)
         state))
    (otherwise state)))

(defparameter +approval-state-projection-definition+
  (make-projection-definition
   :key "approvalState"
   :state-schema +approval-state-schema+
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           (list :policy nil :turn-open nil))
   :apply #'%approval-state-apply
   :state-version 1)
  "The host projection of the approval policy and the turn enclosure.

Host-only: no client view is declared, because the policy reaches clients through
the runtime-context snapshot and the switch notices instead.  The state version is
what tells a stored checkpoint whether its policy and turn flag were folded the
same way.")

;;; ---------------------------------------------------------------------------
;;; The policy write path
;;; ---------------------------------------------------------------------------

(defun set-approval-policy (session policy)
  "Append the sole durable representation of a session policy override.

An invalid value signals before the log changes; consumers fold the new value on
each read."
  (unless (member policy +approval-policies+ :test #'eq)
    (error 'invalid-approval-policy-error))
  (session-append session :approval/policy (list :policy policy)))

(defun %policy-name (policy)
  "POLICY spelled the way the original interpolates it into a notice."
  (string-downcase (symbol-name policy)))

;;; ---------------------------------------------------------------------------
;;; The rendered policy
;;; ---------------------------------------------------------------------------

(defun %context-session (context)
  "The session of the agent an assembly is for, or NIL without one.

CONTEXT is the caller's per-assembly plist.  A context that states no agent, or
states something that is not one, is an assembly with no session to state."
  (let ((value (getf context :agent)))
    (if (typep value 'agent) (agent-session value) nil)))

(defun %policy-context-text (service context)
  "The runtime-context text SERVICE renders for CONTEXT's agent.

An agentless assembly contributes the empty string rather than omitting the
entry, which is what the original's `?? \'\'' does."
  (let ((session (%context-session context)))
    (if session
        (if (eq (%effective-policy service session) :never)
            +never-sentence+
            +ask-sentence+)
        "")))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service approval-service
    (:mixins disposable-service-mixin
     :documentation
     "The approval service, registered as the `approval' service.

Applies the session policy before answerers and logs every ask/outcome pair to
the requesting session.  It exposes deterministic policy changes to the model
through the runtime-context snapshot and switch notices.

CONFIGURATION is the row's own configuration plist (`:CONFIG' is the same
argument).  PROJECTIONS is the mandatory projection registry the `approvalState'
unit registers with; SYSTEM-PROMPT is the optional prompt registry the
request-time context is contributed to; CONTEXT is the registration context that
owns both effects.
Construction validates the configuration first, so an unusable deployment leaves
no half-mounted service.  ACTIVATE registers the fold and the prompt context,
keeping every disposer; DEACTIVATE runs them in reverse.")
  ((configuration :initarg :configuration
                  :initarg :config
                  :initform nil
                  :accessor approval-service-configuration)
   (context :initarg :context
            :initform nil
            :reader approval-service-context)
   (projections :initarg :projections
                :initarg :session-projections
                :initform nil
                :reader approval-service-projections)
   (system-prompt :initarg :system-prompt
                  :initform nil
                  :reader approval-service-system-prompt)
   ;; The retained registration reader the request path and the session reads
   ;; both use.  It is internal: consumers read the policy through
   ;; APPROVAL-SERVICE-OVERRIDE-OF, never through the handle.
   (state-handle :initform nil
                 :accessor %state-handle)))

(defmethod initialize-instance :after ((service approval-service) &key &allow-other-keys)
  "Validate the configuration before anything is registered.

The source validated through the plugin's configuration channel; a native service
does it here, so an invalid `:POLICY' fails the construction that would otherwise
leave a half-mounted service behind."
  (setf (approval-service-configuration service)
        (resolve-configuration (approval-service-configuration service))))

(defmethod activate ((service approval-service))
  "Register the approval-state fold and, when a prompt registry is stated, its context.

Every registration's disposer is kept the moment it lands, so a later failure is
withdrawn through DEACTIVATE and the context's rollback never leaves a handler
naming a dead service.  The projection registry is mandatory, as it was for the
source's injection."
  (let ((projections (approval-service-projections service))
        (context (approval-service-context service)))
    (unless projections
      (error "approval-service requires a :PROJECTIONS registry instance"))
    (setf (%state-handle service) nil)
    (labels ((keep (dispose)
               (service-add-disposer service dispose)))
        (handler-case
            (progn
              (let ((handle (session-projection-registry-register
                             projections context
                             +approval-state-projection-definition+)))
                (setf (%state-handle
                       service)
                      handle)
                (keep (lambda () (projection-handle-dispose handle))))
              (let ((prompts (approval-service-system-prompt service)))
                (when prompts
                  (keep (system-prompt-context
                         prompts context
                         (list :name +policy-context-name+
                               :order (system-prompt-get-context-order
                                       prompts :approval-policy)
                               :text (lambda (assemble-context)
                                       (%policy-context-text service
                                                             assemble-context)))))))
              service)
          (error (condition)
            (deactivate service)
            (error condition))))))

(defmethod deactivate ((service approval-service))
  "Run every registration's disposer, in reverse registration order.

A failed ACTIVATE calls this too, so every step is safe after a partial start: an
empty disposer list is a no-op and a released handle is already disposed."
  (call-next-method)
  (setf (%state-handle service) nil)
  (values))

(defun %state-of (service session)
  "SERVICE's folded approval state for SESSION: its policy override and turn enclosure.

The unit is the durable log's fold, so it answers exactly what a backward scan
would: the last `:approval/policy' and whether a `:turn/start' is still open.  It
is the service's own registration — consumers read the policy through
APPROVAL-SERVICE-OVERRIDE-OF or through the service's decisions, never by scanning
the log behind the owner's back.

A session the unit has not seen folds the whole log on first read, which is what
makes a resumed session answer its recovered policy without an activation step."
  (projection-handle-state-of
   (%state-handle service)
   session))

(defun approval-service-override-of (service session)
  "Read SESSION's override without applying the configured default.

Answers the projected policy, or NIL without one — the original's `undefined',
which is also how this port spells an absent member."
  (policy-keyword (getf (%state-of service session) :policy)))

(defun %effective-policy (service session)
  "SESSION's effective policy: its own override, else the configured default.

The schema already defaulted an omitted policy to `:ASK'; the fallback here only
narrows an optional CONFIGURATION slot, which a direct construction can leave
unset.  CONFIGURATION is read through HOST:SERVICE-CONFIG, which this class
specializes onto its constructor argument."
  (or (approval-service-override-of service session)
      (getf (host:service-config service) :policy)
      :ask))

(defun approval-service-effective-policy (service session)
  "The approval policy in force for SESSION: its durable override, or SERVICE's
configured default when the session never stated one."
  (%effective-policy service session))

(defun approval-service-turn-open-p (service session)
  "Whether SESSION has a turn open, the enclosure an approval pair needs.

An ask outside a turn cannot be audited (see APPROVAL-SERVICE-REQUEST), so the
built-in safety gate only asks when this answers true; a tool call a host makes
outside a turn keeps its pre-approval behaviour instead of failing on an
unappendable audit pair."
  (getf (%state-of service session) :turn-open))

(defun approval-service-set-policy (service agent policy)
  "Switch one live agent's policy and queue the transition for its next model step.

Session initialization uses SET-APPROVAL-POLICY directly, because there is no
previously visible policy to change."
  (let ((previous (%effective-policy service (agent-session agent))))
    (unless (eq previous policy)
      (set-approval-policy (agent-session agent) policy)
      (agent-inject
       agent
       (create-user-message
        (vector (list :type :text
                      :text (format nil
                                    "The approval policy changed from \"~a\" to \"~a\" (changed by the user)."
                                    (%policy-name previous) (%policy-name policy))))
        (list :kind :user-approval))))))

(defun %ask-answerers (service request)
  "Dispatch the composed answerers for REQUEST, contained and normalized.

A missing or throwing answerer answers `:UNAVAILABLE' (fail closed), and a rogue
non-vocabulary return value is normalized the same way rather than leaking into
callers' closed-union switches.  The context is read through HOST:SERVICE-CTX,
which this class specializes onto its constructor argument."
  (let* ((ctx (host:service-ctx service))
         (agent (getf request :agent)))
    (handler-case
        (let ((outcome (host:context-waterfall
                        (scope-target ctx agent agent)
                        'approval/request
                        request
                        (lambda (req next)
                          (declare (ignore req next))
                          :unavailable))))
          (if (member outcome +approval-outcomes+ :test #'eq) outcome :unavailable))
      (error () :unavailable))))

(defun %decide (service request session)
  "Decide REQUEST under the signal it carries and SESSION's policy.

The `never' policy is decided here, before any dispatch: a listener registered
with `:prepend' after this service mounts would sit ahead of any gate LISTENER,
so a listener-shaped gate cannot keep the documented promise that `never'
rejects deterministically regardless of registration order — only the service's
own request path can."
  (let ((signal (getf request :signal)))
    (cond ((and signal (abort-signal-aborted-p signal)) :cancelled)
          ((eq (%effective-policy service session) :never) :rejected)
          (t (let ((answer (%ask-answerers service request)))
               ;; An abort that landed during the question wins over the answer
               ;; it raced; an abort after this point is too late to matter.
               (if (and signal (abort-signal-aborted-p signal)) :cancelled answer))))))

(defun approval-service-request (service request)
  "Ask the composed answerers to decide one readonly same-process REQUEST.

REQUEST is a plist of `:AGENT' (the agent on whose behalf the question is
asked, whose session receives the audit events), `:TOOL-NAME' (the tool the
question is about), and the optional `:CALL-ID' (the exact tool call being
decided), `:REASON' (the asker's explanation of why it is asking), and
`:SIGNAL' (an abort signal whose aborting withdraws the question).

The request requires an open turn because the audit pair must be enclosed by the
durable log's commit/replay boundary; an idle ask rejects before appending
anything.  The answerer phase always produces an outcome.  A failure that
prevents either audit append from committing still rejects, because returning an
unlogged decision would violate the pair.  Session contains post-commit observer
failures, so an authoritative append cannot reject the request or suppress its
matching audit event.

Answers the closed outcome; `:ALLOWED-ONCE' is the only grant.
Every service read goes through the two HOST accessors or the retained
%STATE-HANDLE."
  (let* ((agent (getf request :agent))
         (session (agent-session agent)))
    (unless (getf (%state-of service session) :turn-open)
      (error (concatenate 'string
                          "approval.request() outside an open turn: the approval/asked + "
                          "approval/decided audit pair must be turn-enclosed (a bare event "
                          "between turns is crash-tail garbage on reload). Ask from inside "
                          "the turn that needs the decision.")))
    (let ((id (random-uuid)))
      (session-append session :approval/asked
                      (append (list :id id :tool-name (getf request :tool-name))
                              (when (getf request :call-id)
                                (list :call-id (getf request :call-id)))
                              (when (getf request :reason)
                                (list :reason (getf request :reason)))))
      (let ((outcome (%decide service request session)))
        (session-append session :approval/decided (list :id id :outcome outcome))
        outcome))))

;;; ---------------------------------------------------------------------------
;;; The framework accessors this class answers
;;; ---------------------------------------------------------------------------
;;; The service protocol reads the registration context and the configuration
;;; through the framework's accessors.  A native instance is not a framework
;;; service, so the accessors answer the constructor arguments instead.

(defmethod host:service-ctx ((service approval-service))
  "The registration context the approval answerer waterfall dispatches from.

This class is not a framework service, so the accessor answers the constructor
argument instead of a framework slot."
  (approval-service-context service))

(defmethod host:service-config ((service approval-service))
  "The configuration the effective-policy read answers.

Reads the constructor argument the same way HOST:SERVICE-CONFIG reads a
framework service's slot."
  (approval-service-configuration service))
