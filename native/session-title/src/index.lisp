;;;; index.lisp --- the session-title service, its projections, and its provider contract
;;;;
;;;; Port of `session-title/src/index.ts' (with the pure declarations of
;;;; `types.ts' and the re-export of `client.ts' folded in).  Titles are durable,
;;;; log-only state: every accepted revision is one `session/title' event, and
;;;; FOLD-SESSION-TITLE selects the latest, so a title survives replay, resume,
;;;; and fork exactly like any other event and never enters the model surface.
;;;; The service owns scheduling, supersession, and acceptance; a registered
;;;; provider owns generation.
;;;;
;;;; Differences from the original:
;;;;
;;;;   There is no event loop, so the provider call is synchronous
;;;;     A provider's `generate' answers a result directly instead of a promise,
;;;;     and the service commits it in the same stack frame.  Supersession and
;;;;     staleness are still real: a provider that reenters the log during its own
;;;;     call supersedes itself, and the revision, registration, session, and
;;;;     signal guards reject the stale completion.  The port has no in-flight
;;;;     promise set to drain, so disposal settles immediately.
;;;;   Automatic work drains at the model request, not on a microtask
;;;;     Upstream defers the fallback and the pending provider call to
;;;;     `Promise.resolve().then(…)'.  This port has no microtask queue, and a
;;;;     `session/event' listener may not append to the session it is observing
;;;;     (`APPEND-REENTERED-ERROR'), so the owed fallback and the pending automatic
;;;;     revision are drained by the `llm/stream' listener for a marked agent-loop
;;;;     request — the first safe point after the message, before the request is
;;;;     dispatched.  A host that wants a title before any request calls
;;;;     SESSION-TITLE-REFRESH.
;;;;   The `request/header' start path has no counterpart
;;;;     Upstream starts pending work the moment a `request/header' event's seq
;;;;     passes the pending watermark.  That listener fires inside the header's
;;;;     own append, where this port forbids appending, so the same start is taken
;;;;     at the following request stream instead.
;;;;   Abort signals carry conditions
;;;;     `AbortController' with an `Error' reason is an abort signal whose reason
;;;;     is a SESSION-TITLE-ERROR; an abort surfaces the reason as the signalled
;;;;     condition.
;;;;   No typert boundary, and no invariant companion
;;;;     The original's projection is exported for clients directly; the
;;;;     `@deepseek-ai/dsh-invariants' companion is recorded as not ported
;;;;     throughout this checkout, so its checks have no counterpart here.
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice' with an `:inject' list and a `CONFIG' validator
;;;;     becomes SESSION-TITLE-SERVICE.  The session store, the projection
;;;;     registry, the optional agent registry, the registration context, the two
;;;;     listener capabilities, and the host's warning sink are constructor
;;;;     arguments, so no body resolves a service through `cordis:context-get'.
;;;;     ACTIVATE resolves the configuration first, then registers the two units
;;;;     and the three listeners, keeping every disposer; DEACTIVATE runs them in
;;;;     reverse.  A provider registration is the one registration that happens
;;;;     after ACTIVATE, so SESSION-TITLE-REGISTER returns its disposer and also
;;;;     keeps it on the same stack.
;;;;   The legacy operations keep working on this class
;;;;     The legacy package's GET, RENAME, REFRESH, and REGISTER are plain
;;;;     functions over ten generic slot accessors and CORDIS:SERVICE-CTX.  The
;;;;     compatibility methods at the end of this file specialize those accessors,
;;;;     so a consumer that still imports the legacy functions can call them with
;;;;     the object the tree provides under +SESSION-TITLE-SERVICE-NAME+ and see no
;;;;     difference.  Native consumers call the functions defined here, which are
;;;;     the same operations on the native slots; the bridge goes away with the
;;;;     legacy package.

(in-package #:eikonal.harness.native.session-title)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------
;;; +SESSION-TITLE-SERVICE-NAME+ is imported from the legacy package rather than
;;; redefined here: it is the key a consumer imports to resolve the service by,
;;; and two packages spelling the same name intern two different symbols.  The
;;; adapter's `:provide' alist maps this class to that exact symbol.

(alexandria:define-constant +session-title-inject+
    (list +sessions-service-name+ +session-projections-service-name+)
  :test #'equalp
  :documentation "The services the original plugin injected, in its own order.

The native service takes the two instances as constructor arguments; this
constant is the row's `:inject' and hosted-rule spelling.  The optional agent
registry is not injected by the original — it read it defensively — so it is not
named here either.")

(alexandria:define-constant +title-projection-key+ "title"
  :test #'equalp
  :documentation "The client-visible projection key holding the accepted title string.")

(alexandria:define-constant +title-input-projection-key+ "titleInput"
  :test #'equalp
  :documentation "The host-only projection key holding the eligible title input aggregate.")

(alexandria:define-constant +first-prompt-mode+ :first-prompt
  :test #'equalp
  :documentation "Automatic cadence that titles a session from its first human message.")

(alexandria:define-constant +all-prompts-mode+ :all-prompts
  :test #'equalp
  :documentation "Automatic cadence that retitles on every human message.")

(defconstant +max-safe-integer+ (1- (expt 2 53))
  "JavaScript's `Number.MAX_SAFE_INTEGER', the largest exact integer.")

;;; ---------------------------------------------------------------------------
;;; The configuration
;;; ---------------------------------------------------------------------------

(defun %positive-integer-schema ()
  "A schema accepting integers of one or more."
  (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1))

(defparameter +session-title-config-schema+
  (schemastery:schema-object
   (list :fallback-max-words (%positive-integer-schema)
         :fallback-max-bytes (%positive-integer-schema)
         :max-title-bytes (%positive-integer-schema)))
  "The deployment configuration a title service accepts.

All three limits are required, as upstream's `.required()' fields are; the
cross-field rule that the fallback budget may not exceed the accepted-title budget
is checked by RESOLVE-SESSION-TITLE-CONFIG, which owns the sentence a caller sees.")

(defun %config-positive-integer (name value)
  "Refuse VALUE unless it is a configuration integer of one or more, naming NAME."
  (unless (and (integerp value) (plusp value))
    (error 'session-title-error
           :message (format nil "session-title: ~a must be a positive integer" name)))
  value)

(defun resolve-session-title-config (config)
  "Validate one deployment CONFIG and answer a detached resolved plist.

Missing configuration, a non-positive or fractional limit, and a fallback budget
larger than the accepted-title budget are each refused with the same sentence the
original throws."
  (unless (consp config)
    (error 'session-title-error :message "session-title: configuration is required"))
  (let ((words (%config-positive-integer "fallbackMaxWords" (getf config :fallback-max-words)))
        (bytes (%config-positive-integer "fallbackMaxBytes" (getf config :fallback-max-bytes)))
        (max-bytes (%config-positive-integer "maxTitleBytes" (getf config :max-title-bytes))))
    (when (> bytes max-bytes)
      (error 'session-title-error
             :message "session-title: fallbackMaxBytes must not exceed maxTitleBytes"))
    (deep-freeze (list :fallback-max-words words
                       :fallback-max-bytes bytes
                       :max-title-bytes max-bytes))))

;;; ---------------------------------------------------------------------------
;;; The provider registration vocabulary
;;; ---------------------------------------------------------------------------

(defun session-title-provider-id (value)
  "Brand a raw provider id.

VALUE must be a non-empty string; the answer is VALUE, because a brand is a
type-level device with no runtime counterpart."
  (unless (and (stringp value) (plusp (length value)))
    (error 'session-title-error
           :message "session-title provider id must be a non-empty string"))
  value)

(defun %validate-provider (provider)
  "Refuse a malformed PROVIDER registration before an effect is published."
  (unless (consp provider)
    (error 'session-title-error :message "session-title provider must be an object"))
  (let ((id (getf provider :id))
        (automatic (getf provider :automatic))
        (generate (getf provider :generate)))
    (unless (and (stringp id) (plusp (length id)))
      (error 'session-title-error
             :message "session-title provider id must be a non-empty string"))
    (unless (member automatic (list +first-prompt-mode+ +all-prompts-mode+))
      (error 'session-title-error
             :message "session-title provider automatic mode is invalid"))
    (unless (functionp generate)
      (error 'session-title-error
             :message (format nil "session-title provider \"~a\" requires generate()" id)))))

(defun make-session-title-provider (&key id automatic generate)
  "Build one validated provider registration.

ID is branded, AUTOMATIC is `:FIRST-PROMPT' or `:ALL-PROMPTS', and GENERATE is the
callable one revision runs."
  (let ((provider (list :id (session-title-provider-id id)
                        :automatic automatic
                        :generate generate)))
    (%validate-provider provider)
    provider))

(defun session-title-provider-identity (provider)
  "PROVIDER's stable id string."
  (getf provider :id))

(defun session-title-provider-automatic (provider)
  "PROVIDER's automatic cadence."
  (getf provider :automatic))

(defun session-title-provider-generate (provider)
  "PROVIDER's generation function."
  (getf provider :generate))

(defun session-title-request-session (request)
  "REQUEST's live session."
  (getf request :session))

(defun session-title-request-messages (request)
  "REQUEST's eligible human messages."
  (getf request :messages))

(defun session-title-request-route (request)
  "REQUEST's exact current logged main-request route, or NIL."
  (getf request :route))

(defun session-title-request-signal (request)
  "REQUEST's cancellation signal."
  (getf request :signal))

(defun session-title-result-title (result)
  "RESULT's proposed title text."
  (getf result :title))

(defun session-title-result-message-seqs (result)
  "RESULT's exact source message seqs."
  (getf result :message-seqs))

(defun session-title-result-model (result)
  "RESULT's auxiliary model route, or NIL."
  (getf result :model))

;;; ---------------------------------------------------------------------------
;;; The snapshot and its source
;;; ---------------------------------------------------------------------------

(defun session-title-snapshot-p (value)
  "Whether VALUE is a folded title snapshot."
  (and (consp value)
       (stringp (getf value :title))
       (vectorp (getf value :message-seqs))
       (consp (getf value :source))
       (integerp (getf value :event-seq))
       (integerp (getf value :updated-at))))

(defun session-title-snapshot-title (snapshot)
  "SNAPSHOT's normalized title text."
  (getf snapshot :title))

(defun session-title-snapshot-message-seqs (snapshot)
  "SNAPSHOT's exact source message seqs."
  (getf snapshot :message-seqs))

(defun session-title-snapshot-source (snapshot)
  "SNAPSHOT's durable ownership record."
  (getf snapshot :source))

(defun session-title-snapshot-event-seq (snapshot)
  "SNAPSHOT's `session/title' event seq."
  (getf snapshot :event-seq))

(defun session-title-snapshot-updated-at (snapshot)
  "SNAPSHOT's `session/title' event timestamp."
  (getf snapshot :updated-at))

(defun session-title-source-kind (source)
  "SOURCE's discriminant: `:FALLBACK', `:PROVIDER', or `:USER'."
  (getf source :kind))

(defun session-title-source-provider (source)
  "SOURCE's provider id, or NIL for a fallback or user title."
  (getf source :provider))

(defun session-title-source-model (source)
  "SOURCE's auxiliary model route, or NIL."
  (getf source :model))

(defun %copy-source (source)
  "A defensive copy of a logged title SOURCE, which must not alias the log."
  (case (getf source :kind)
    (:fallback (list :kind :fallback))
    (:provider (let ((model (getf source :model)))
                 (if model
                     (list :kind :provider
                           :provider (getf source :provider)
                           :model (list :provider (getf model :provider)
                                        :model (getf model :model)))
                     (list :kind :provider :provider (getf source :provider)))))
    (:user (list :kind :user))
    (otherwise (assert-never source "SessionTitleSource"))))

;;; ---------------------------------------------------------------------------
;;; Eligible input
;;; ---------------------------------------------------------------------------

(defun %join-text-blocks (content)
  "CONTENT's text blocks joined by newlines."
  (let ((texts '()))
    (loop for block across content
          do (when (eq (getf block :type) :text)
               (push (getf block :text) texts)))
    (format nil "~{~a~^~%~}" (nreverse texts))))

(defun %session-title-user-message-of (event)
  "One eligible human text message from EVENT, or NIL.

Only text blocks of a `user/message' whose source kind is `user' are eligible, and
an empty or whitespace-only text is not."
  (when (eq (event-type event) :user/message)
    (let ((data (event-data event)))
      (when (eq (getf (getf data :source) :kind) :user)
        (let* ((content (getf data :content))
               (text (%join-text-blocks content)))
          (unless (zerop (length (normalize-session-title text +max-safe-integer+)))
            (list :seq (event-seq event) :text text)))))))

(defun %collect-session-title-messages (events through-seq)
  "Eligible human text messages from EVENTS, in seq order.

THROUGH-SEQ, when stated, is an inclusive upper bound; the scan stops at the first
event past it."
  (let ((messages '()))
    (loop for event across events
          do (when (and through-seq (> (event-seq event) through-seq))
               (return))
             (let ((message (%session-title-user-message-of event)))
               (when message (push message messages))))
    (coerce (nreverse messages) 'vector)))

;;; ---------------------------------------------------------------------------
;;; The projections
;;; ---------------------------------------------------------------------------

(defparameter +title-projection-schema+
  (schemastery:schema-union
   (list (schemastery:schema-min (schemastery:schema-string) 1)
         (schemastery:schema-const 'null)))
  "The `title' projection's state: the latest accepted non-empty title or `NULL'.")

(defun %title-projection-apply (state event)
  "Fold one committed EVENT into the client-visible title string."
  (if (eq (event-type event) :session/title)
      (session-title-event-title event)
      state))

(defparameter +title-projection-definition+
  (make-projection-definition
   :key +title-projection-key+
   :state-schema +title-projection-schema+
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           'null)
   :apply #'%title-projection-apply
   :wire-view-schema +title-projection-schema+
   :wire-view #'identity
   :state-version 1)
  "The client-visible `title' unit: the latest logged title text, or `NULL'.

The wire view is the state itself, a plain string, which is the shape a client list
row consumes.")

(defparameter +title-input-message-schema+
  (schemastery:schema-object
   (list :seq (schemastery:schema-natural)
         :text (schemastery:schema-string)))
  "One eligible human message as the `titleInput' aggregate stores it.")

(defun %validate-title-input-state (state)
  "Check STATE's cross-field rule and answer it.

The state is either empty — no first message, no last seq, and a zero count — or
populated with all three, and the first seq cannot follow the last.  This is the
rule the original states through `.superRefine'."
  (let* ((first (getf state :first))
         (last-seq (getf state :last-seq))
         (count (getf state :count))
         (empty (and (json-null-p first) (json-null-p last-seq) (= count 0)))
         (populated (and (consp first)
                         (not (json-null-p last-seq))
                         (> count 0)
                         (<= (getf first :seq) last-seq))))
    (unless (or empty populated)
      (error 'schemastery:validation-error
             :message "title input state must pair its count with first and last message seqs"))
    state))

(defparameter +title-input-state-schema+
  (schemastery:schema-transform
   (schemastery:schema-object
    (list :first (schemastery:schema-union
                  (list +title-input-message-schema+
                        (schemastery:schema-const 'null)))
          :count (schemastery:schema-natural)
          :last-seq (schemastery:schema-union
                     (list (schemastery:schema-natural)
                           (schemastery:schema-const 'null)))))
   #'%validate-title-input-state
   t)
  "The strict `titleInput' checkpoint state.

The transform's callback runs the cross-field rule after the shape has resolved
and answers the state unchanged, which is upstream's schema plus `.superRefine'.")

(defun %title-input-apply (state event)
  "Fold one committed EVENT into the `titleInput' aggregate."
  (let ((message (%session-title-user-message-of event)))
    (if (null message)
        state
        (list :first (if (json-null-p (getf state :first))
                         message
                         (getf state :first))
              :count (1+ (getf state :count))
              :last-seq (getf message :seq)))))

(defparameter +title-input-projection-definition+
  (make-projection-definition
   :key +title-input-projection-key+
   :state-schema +title-input-state-schema+
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           (list :first 'null :count 0 :last-seq 'null))
   :apply #'%title-input-apply
   :state-version 3)
  "The host-only `titleInput' unit: the oldest eligible message, the count, and the
newest eligible seq, so scheduling and the fallback read are O(1).

It has no client view, so it is checkpointed but never served in a snapshot.")

;;; ---------------------------------------------------------------------------
;;; The pure fold
;;; ---------------------------------------------------------------------------

(defun fold-session-title (events)
  "Fold the latest logged title without consulting mutable metadata.

EVENTS is a live or persisted session log; the answer is the latest immutable title
snapshot, or NIL when no `session/title' event has landed."
  (let ((event (find-if (lambda (item) (eq (event-type item) :session/title))
                        events
                        :from-end t)))
    (when event
      (let ((data (event-data event)))
        (deep-freeze (list :title (getf data :title)
                           :message-seqs (copy-seq (getf data :message-seqs))
                           :source (%copy-source (getf data :source))
                           :event-seq (event-seq event)
                           :updated-at (event-time event)))))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service session-title-service
    (:documentation
     "The log-backed title service, as a native service.

Every session gets a durable title from the first eligible human message (a
deterministic fallback), an optional registered provider, or an explicit user
rename; every accepted revision is one log-only `session/title' event, so a title
survives replay, resume, and fork exactly like any other session event.  Two
projection units serve it: the client-visible `title' string and the host-only
`titleInput' aggregate.

CONTEXT owns the two projection registrations' lifetime; STORE is the session
store a live session is appended to, PROJECTIONS the registry the two units fold
into, and AGENTS the optional agent registry whose turn-boundary read the
automatic path prefers (the projection registry answers it when absent).  ON is
the host's listener capability for the two session listeners and ON-PREPEND the
same contract for the one global prepended `llm/stream' listener that drains
automatic work; WARN is the host's warning sink for a contained automatic
failure.  CONFIGURATION is the row's own config, so the three limits travel as
data.

ACTIVATE resolves the configuration first, then installs the lifecycle, the two
projection units, and the three listeners, keeping every disposer.  DEACTIVATE
runs them in reverse, which withdraws the listeners first and the lifecycle last —
the plugin fiber's effect order.")

  ((context :initarg :context :reader session-title-service-context)
   (store :initarg :store :reader session-title-service-store)
   (projections :initarg :projections
                :reader session-title-service-projections)
   (on :initarg :on :reader session-title-service-on)
   (on-prepend :initarg :on-prepend
                :reader session-title-service-on-prepend)
   (warn :initarg :warn :reader session-title-service-warn)
   (agents :initarg :agents :initform nil
           :reader session-title-service-agents)
   (configuration :initarg :configuration :initform nil
                  :reader session-title-service-configuration)
   (resolved :initform nil :accessor session-title-service-resolved)
   (registration :initform nil :accessor session-title-service-registration)
   ;; 0.2.1-rc.3: registration returns a retained reader; the service keeps it
   ;; instead of asking the registry for a key it may no longer own.
   (title-handle :initform nil
                 :accessor session-title-service-title-handle)
   (title-input-handle :initform nil
                       :accessor session-title-service-title-input-handle)
   (work :initform nil :accessor session-title-service-work)
   (lifetime :initform nil :accessor session-title-service-lifetime)
   (disposers :initform '() :accessor session-title-service-disposers)))

(defmethod activate ((service session-title-service))
  "Resolve the configuration, then install the lifecycle, units, and listeners.

The configuration is resolved before any registration, so a refused limit leaves
the projection registry and every listener untouched.  The lifecycle disposer is
kept first so reverse teardown runs it last; every registration's disposer is
kept the moment it lands, so a later failure is still withdrawn through
DEACTIVATE."
  (let ((disposers '()))
    (labels ((keep (dispose)
               (setf disposers (append disposers (list dispose))
                     (session-title-service-disposers service) disposers)))
      (setf (session-title-service-disposers service) '()
            (session-title-service-resolved service)
            (resolve-session-title-config
             (session-title-service-configuration service))
            (session-title-service-lifetime service) (make-abort-signal)
            (session-title-service-work service) (make-hash-table :test #'eq))
      (keep (lambda () (%dispose-service service)))
      (handler-case
          (progn
            (let ((handle
                    (session-projection-registry-register
                     (session-title-service-projections service)
                     (session-title-service-context service)
                     +title-projection-definition+)))
              (setf (session-title-service-title-handle service) handle)
              (keep (lambda () (projection-handle-dispose handle))))
            (let ((handle
                    (session-projection-registry-register
                     (session-title-service-projections service)
                     (session-title-service-context service)
                     +title-input-projection-definition+)))
              (setf (session-title-service-title-input-handle service) handle)
              (keep (lambda () (projection-handle-dispose handle))))
            (keep (funcall (session-title-service-on service)
                           'session/event
                           (lambda (session event)
                             (%on-session-event service session event))))
            ;; A global prepended listener so every marked agent-loop request is
            ;; seen before the adapter is reached, whichever context dispatches it.
            (keep (funcall (session-title-service-on-prepend service)
                           'llm/stream
                           (lambda (options next)
                             (%on-main-request service options)
                             (funcall next))))
            (keep (funcall (session-title-service-on service)
                           'session/disposed
                           (lambda (session)
                             (%on-session-disposed service session))))
            service)
        (error (condition)
          (deactivate service)
          (error condition))))))

(defmethod deactivate ((service session-title-service))
  "Withdraw the listeners, release the units, and abort any title work.

A failed ACTIVATE calls this too, so every step is safe after a partial start: an
empty disposer list is a no-op, a released handle is already disposed, and an
aborted lifetime keeps its first reason."
  (dolist (dispose (reverse (session-title-service-disposers service)))
    (funcall dispose))
  (setf (session-title-service-disposers service) '()
        (session-title-service-registration service) nil
        (session-title-service-title-handle service) nil
        (session-title-service-title-input-handle service) nil)
  (values))

;;; ---------------------------------------------------------------------------
;;; Service state
;;; ---------------------------------------------------------------------------

(defun %owner-fiber (service)
  "The fiber of the context that owns SERVICE's registrations.

The native context's active flag replaces the fiber-state read for ACTIVATE-time
and runtime decisions; this is the legacy bridge's answer, where the legacy
protocol asks whether the owning fiber is still `:active'."
  (context-fiber (session-title-service-context service)))

(defun %service-active-p (service)
  "Whether SERVICE can still start or commit title work.

The context sets the native active flag before ACTIVATE returns and clears it
before DEACTIVATE, so the lifetime signal is what separates a service being torn
down from one that never started.  A refused or aborted lifetime refuses work
even while the context still holds the service."
  (and (service-active-p service)
       (let ((lifetime (session-title-service-lifetime service)))
         (and lifetime (not (abort-signal-aborted-p lifetime))))))

(defun %assert-service-active (service)
  "Refuse work once the owning plugin fiber has begun unloading."
  (unless (%service-active-p service)
    (error 'session-title-error :message "session-title service disposed")))

(defun %abort-condition (signal &optional (fallback "session title generation aborted"))
  "SIGNAL's abort reason as the condition to signal.

A condition reason is answered as it stands so its identity survives; a string
reason becomes this module's condition; anything else takes FALLBACK."
  (let ((reason (abort-signal-reason signal)))
    (cond ((typep reason 'condition) reason)
          ((stringp reason)
           (make-condition 'session-title-error :message reason))
          (t (make-condition 'session-title-error :message fallback)))))

(defun %assert-not-aborted (signal)
  "Signal SIGNAL's abort reason when SIGNAL has already aborted."
  (when (and signal (abort-signal-aborted-p signal))
    (error (%abort-condition signal))))

(defun %state-for (service session)
  "SESSION's mutable work state for SERVICE, created on first touch."
  (or (gethash session (session-title-service-work service))
      (setf (gethash session (session-title-service-work service))
            (list :revision 0 :pending nil :active nil :fallback-owed nil))))

(defun %title-input-of (service session)
  "SESSION's folded `titleInput' state, or NIL when the unit is not registered."
  (projection-handle-state-of (session-title-service-title-input-handle service) session))

(defun %session-live-p (service session)
  "Whether SESSION is still the exact instance the store holds under its id."
  (eq (session-store-get (session-title-service-store service) (session-id session)) session))

(defun %assert-live (service session)
  "Refuse a session that is not live in this store."
  (unless (%session-live-p service session)
    (error 'session-title-error
           :message (format nil "session \"~a\" is not live in this store"
                            (session-id session)))))

(defun %warn (service session message)
  "Record one contained automatic-work failure.

The original logs through its plugin context's logger; the native service takes
the host's warning sink as a constructor argument, so it names no cordis logger."
  (funcall (session-title-service-warn service)
           "session \"~a\": ~a"
           (session-id session)
           message))

(defun %supersede (state reason)
  "Abort older active work and reserve the next session-local revision."
  (let ((active (getf state :active)))
    (when active
      (abort-signal-abort (getf active :controller)
                          (make-condition 'session-title-error :message reason))))
  (setf (getf state :pending) nil)
  (incf (getf state :revision)))

(defun %activate (service pending state &optional upstream)
  "Create and publish an active provider call from one fixed PENDING revision.

The work signal is the fusion of this call's own controller, the service lifetime,
and OPTIONAL UPSTREAM; it is what a provider watches and what supersession aborts."
  (let* ((controller (make-abort-signal))
         (others (if upstream
                     (list controller (session-title-service-lifetime service) upstream)
                     (list controller (session-title-service-lifetime service))))
         (work (append (list :controller controller
                             :signal (fuse-abort-signals others))
                       pending)))
    (setf (getf state :active) work)
    work))

(defun %dispose-service (service)
  "Cancel queued work and clear the work table as the plugin unloads."
  (abort-signal-abort (session-title-service-lifetime service)
                      (make-condition 'session-title-error
                                      :message "session-title service disposed"))
  (let ((registration (session-title-service-registration service)))
    (when registration (setf (getf registration :closing) t)))
  (setf (session-title-service-registration service) nil)
  (maphash (lambda (session state)
             (declare (ignore session))
             (setf (getf state :pending) nil)
             (let ((active (getf state :active)))
               (when active
                 (abort-signal-abort (getf active :controller)
                                     (make-condition 'session-title-error
                                                     :message "session-title service disposed")))))
           (session-title-service-work service))
  (clrhash (session-title-service-work service))
  nil)

;;; ---------------------------------------------------------------------------
;;; Reading and accepting
;;; ---------------------------------------------------------------------------

(defun session-title-get (service session)
  "Read SESSION's latest folded title from its live or replayed log."
  (fold-session-title (session-events session 0 nil :decode t)))

(defun %append-fallback (service session first)
  "Derive and append the deterministic fallback over whatever stands.

This is the explicit-refresh unpin path: overwriting a pinned user title is the
point.  It is synchronous on purpose, so no drain can separate derivation from
append, and an underivable fallback appends nothing."
  (let ((title (fallback-session-title (getf first :text)
                                       (getf (session-title-service-resolved service) :fallback-max-words)
                                       (getf (session-title-service-resolved service) :fallback-max-bytes))))
    (when (plusp (length title))
      (session-append session :session/title
                      (list :title title
                            :message-seqs (vector (getf first :seq))
                            :source (list :kind :fallback))))))

(defun %ensure-fallback (service session)
  "Create the first deterministic fallback if SESSION still lacks a title."
  (%assert-service-active service)
  (or (session-title-get service session)
      (let* ((input (%title-input-of service session))
             (first (getf input :first)))
        (if (json-null-p first)
            nil
            (let ((title (fallback-session-title
                          (getf first :text)
                          (getf (session-title-service-resolved service) :fallback-max-words)
                          (getf (session-title-service-resolved service) :fallback-max-bytes))))
              (if (zerop (length title))
                  nil
                  (progn
                    (%assert-live service session)
                    (or (session-title-get service session)
                        (progn
                          (session-append session :session/title
                                          (list :title title
                                                :message-seqs (vector (getf first :seq))
                                                :source (list :kind :fallback)))
                          (session-title-get service session))))))))))

(defun session-title-rename (service session title)
  "Accept an explicit user TITLE for SESSION and answer the accepted snapshot.

The `user' source pins the title: in-flight automatic generation is superseded and
later user messages schedule none; SESSION-TITLE-REFRESH stays the deliberate
unpin.  Signals SESSION-TITLE-INVALID-ERROR when the text normalizes to empty."
  (%assert-service-active service)
  (%assert-live service session)
  (let ((normalized (normalize-session-title title (getf (session-title-service-resolved service) :max-title-bytes))))
    (when (zerop (length normalized))
      (error 'session-title-invalid-error
             :message "session title must contain visible characters"))
    (let ((state (%state-for service session)))
      (%supersede state "user rename superseded automatic title generation")
      (session-append session :session/title
                      (list :title normalized
                            :message-seqs #()
                            :source (list :kind :user))))
    (let ((snapshot (session-title-get service session)))
      (unless snapshot
        (error 'session-title-error :message "renamed title failed to fold"))
      snapshot)))

(defun %request-route (session)
  "The exact provider/model durably routed for SESSION's latest request, or NIL."
  (let* ((config (getf (session-request-header session) :config))
         (provider (getf config :provider))
         (model (getf config :model)))
    (when (and (stringp provider) (plusp (length provider))
               (stringp model) (plusp (length model)))
      (list :provider provider :model model))))

(defun %validate-result (service result messages)
  "Validate and normalize provider RESULT against the supplied MESSAGES.

Answers a detached result whose title is normalized, whose seqs are a fresh vector,
and whose model route, when stated, carries non-empty strings."
  (unless (consp result)
    (error 'session-title-error
           :message "session-title provider returned an invalid result"))
  (unless (stringp (getf result :title))
    (error 'session-title-error
           :message "session-title provider title must be a string"))
  (let ((title (normalize-session-title (getf result :title)
                                        (getf (session-title-service-resolved service) :max-title-bytes))))
    (when (zerop (length title))
      (error 'session-title-error
             :message "session-title provider returned an empty title"))
    (let ((seqs (getf result :message-seqs)))
      (unless (and (vectorp seqs) (plusp (length seqs)))
        (error 'session-title-error
               :message "session-title provider must identify at least one source message seq"))
      (let ((order (make-hash-table :test #'eql)))
        (loop for index from 0 below (length messages)
              do (setf (gethash (getf (aref messages index) :seq) order) index))
        (let ((accepted '())
              (previous -1))
          (loop for seq across seqs
                do (let ((index (and (integerp seq) (gethash seq order))))
                     (unless (and index (> index previous))
                       (error 'session-title-error
                              :message "session-title provider messageSeqs must be unique, ordered seqs from the request"))
                     (push seq accepted)
                     (setf previous index)))
          (let ((model (getf result :model)))
            (when (and model
                       (not (and (consp model)
                                 (stringp (getf model :provider))
                                 (plusp (length (getf model :provider)))
                                 (stringp (getf model :model))
                                 (plusp (length (getf model :model))))))
              (error 'session-title-error
                     :message "session-title provider result model must contain non-empty provider and model strings"))
            (list :title title
                  :message-seqs (coerce (nreverse accepted) 'vector)
                  :model (and model
                              (list :provider (getf model :provider)
                                    :model (getf model :model))))))))))

(defun %provider-source (provider model)
  "The durable ownership record one accepted provider revision carries."
  (if model
      (list :kind :provider :provider (getf provider :id) :model model)
      (list :kind :provider :provider (getf provider :id))))

;;; ---------------------------------------------------------------------------
;;; Running one provider revision
;;; ---------------------------------------------------------------------------

(defun %assert-current (service session work)
  "Fail a completion whose provider, revision, session, or signal is stale."
  (%assert-service-active service)
  (%assert-not-aborted (getf work :signal))
  (let ((state (gethash session (session-title-service-work service))))
    (unless (and (eq (session-title-service-registration service) (getf work :registration))
                 (eq (getf state :active) work)
                 (eql (getf state :revision) (getf work :revision))
                 (%session-live-p service session))
      (error 'session-title-error
             :message "session title generation state changed without cancellation"))))

(defun %run-provider (service session work &optional route)
  "Execute and accept one current provider revision.

The fallback is materialized before generation and again the guards are checked
around the provider call, so a provider that reenters the log cannot commit a
revision older than the newest."
  (%assert-current service session work)
  (%ensure-fallback service session)
  (%assert-current service session work)
  (let* ((messages (%collect-session-title-messages (session-events session 0 nil :decode t)
                                                    (getf work :through-seq)))
         (provider (getf (getf work :registration) :provider))
         (request (list :session session
                        :messages messages
                        :route route
                        :signal (getf work :signal)))
         (result (funcall (getf provider :generate) request)))
    (%assert-current service session work)
    (let ((accepted (%validate-result service result messages)))
      (session-append session :session/title
                      (list :title (getf accepted :title)
                            :message-seqs (getf accepted :message-seqs)
                            :source (%provider-source provider (getf accepted :model))))
      (session-title-get service session))))

(defun %start-provider (service session work &optional route)
  "Run one tracked provider call and clear its active slot on every exit."
  (unwind-protect
       (%run-provider service session work route)
    (let ((state (gethash session (session-title-service-work service))))
      (when (and state (eq (getf state :active) work))
        (setf (getf state :active) nil)))))

(defun session-title-refresh (service session &optional signal)
  "Explicitly retry the registered provider, or materialize the built-in fallback.

SIGNAL is an optional caller cancellation.  Answers the latest accepted title, or
NIL when no eligible text exists.  Automatic failures are contained, but an
explicit refresh signals the provider's own failure."
  (%assert-not-aborted signal)
  (%assert-service-active service)
  (%assert-live service session)
  (let ((registration (session-title-service-registration service))
        (input (%title-input-of service session)))
    (if (or (null registration)
            (getf registration :closing)
            (json-null-p (getf input :last-seq)))
        ;; Explicit refresh is the unpin even without a provider: a standing user
        ;; title must not short-circuit the fallback into a no-op, so re-derive
        ;; and append it over the pin when one is derivable.
        (let ((current (session-title-get service session))
              (first (getf input :first)))
          (if (and (eq (getf (getf current :source) :kind) :user)
                   (not (json-null-p first)))
              (progn (%append-fallback service session first)
                     (%assert-not-aborted signal)
                     (session-title-get service session))
              (let ((fallback (%ensure-fallback service session)))
                (%assert-not-aborted signal)
                fallback)))
        (let* ((state (%state-for service session))
               (revision (%supersede state "explicit title refresh superseded older generation"))
               (work (%activate service
                                (list :registration registration
                                      :revision revision
                                      :through-seq (getf input :last-seq))
                                state
                                signal)))
          (%start-provider service session work (%request-route session))))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun %close-registration (service registration provider)
  "Withdraw one provider REGISTRATION and abort the work it owns.

Safe to call twice: a closed registration keeps its flag, and only work entries
that still name REGISTRATION are touched, so an early disposer followed by a
replacement registration withdraws exactly the old provider."
  (setf (getf registration :closing) t)
  (maphash (lambda (session state)
             (declare (ignore session))
             (let ((pending (getf state :pending))
                   (active (getf state :active)))
               (when (eq (getf pending :registration) registration)
                 (setf (getf state :pending) nil))
               (when (eq (getf active :registration) registration)
                 (abort-signal-abort
                  (getf active :controller)
                  (make-condition 'session-title-error
                                  :message (format nil "session-title provider \"~a\" was disposed"
                                                   (getf provider :id)))))))
           (session-title-service-work service))
  (when (eq (session-title-service-registration service) registration)
    (setf (session-title-service-registration service) nil))
  nil)

(defun session-title-register (service provider)
  "Register the sole optional title PROVIDER.

Answers the exact disposer, which aborts the provider's pending and active work
before another provider may register.  The registration is also kept on the
service's disposer stack, so DEACTIVATE withdraws it with every other
registration; calling the answered disposer early is what leaves the next
registration free."
  (%validate-provider provider)
  (when (session-title-service-registration service)
    (error 'session-title-error
           :message (format nil "session-title provider \"~a\" is already registered"
                            (getf (getf (session-title-service-registration service) :provider) :id))))
  (let ((registration (list :provider provider :closing nil)))
    (setf (session-title-service-registration service) registration)
    (let ((dispose (lambda () (%close-registration service registration provider))))
      (setf (session-title-service-disposers service)
            (append (session-title-service-disposers service) (list dispose)))
      dispose)))

;;; ---------------------------------------------------------------------------
;;; Automatic work
;;; ---------------------------------------------------------------------------

(defun %on-session-event (service session event)
  "Schedule automatic work for one committed session EVENT."
  (when (%service-active-p service)
    (when (eq (event-type event) :user/message)
      (%on-user-message service session event))))

(defun %on-user-message (service session event)
  "Schedule fallback creation and any provider cadence for one eligible event.

Nothing is appended here: a `session/event' listener may not append to the session
it observes, so the owed fallback is drained at the next model request."
  (unless (%session-title-user-message-of event)
    (return-from %on-user-message nil))
  ;; A user rename pins the title: no automatic revision may override it.
  (when (eq (getf (getf (session-title-get service session) :source) :kind) :user)
    (return-from %on-user-message nil))
  (let ((registration (session-title-service-registration service)))
    (when (and registration (not (getf registration :closing)))
      (let* ((count (getf (%title-input-of service session) :count))
             (automatic (getf (getf registration :provider) :automatic))
             (should (or (eq automatic +all-prompts-mode+)
                         (and (null (session-header-parent-session (session-header session)))
                              (eql count 1)
                              (null (session-title-get service session))))))
        (when should
          (let* ((state (%state-for service session))
                 (revision (%supersede state "newer user message superseded title generation")))
            (setf (getf state :pending)
                  (list :registration registration
                        :revision revision
                        :through-seq (event-seq event))))))))
  (unless (session-title-get service session)
    (let ((state (%state-for service session)))
      (setf (getf state :fallback-owed) t)))
  nil)

(defun %boundary-started-p (service session through-seq)
  "Whether SESSION's last step boundary is an open start after THROUGH-SEQ.

An absent `turnBoundary' projection answers NIL, which is upstream's optional read:
work scheduled before a boundary cannot start."
  (let* ((state
           ;; The agent registry owns turn state when the composition supplies it;
           ;; a bare controller mount falls back to the registry read.
           (let ((agents (session-title-service-agents service)))
             (if agents
                 (agent-registry-turn-boundary-of agents session)
                 (session-projection-registry-state-of
                  (session-title-service-projections service)
                  session "turnBoundary"))))
         (boundary (getf state :last-step-boundary)))
    (and (consp boundary)
         (eq (getf boundary :kind) :start)
         (> (getf boundary :seq) through-seq))))

(defun %route-matches-p (service session options)
  "Whether SESSION's logged request header names the same route as OPTIONS."
  (declare (ignore service))
  (let ((config (getf (session-request-header session) :config)))
    (and (stringp (getf config :provider))
         (stringp (getf config :model))
         (equal (getf config :provider) (getf options :provider))
         (equal (getf config :model) (getf options :model)))))

(defun %on-main-request (service options)
  "Drain SESSION's owed fallback and pending automatic revision for one request.

Only a marked agent-loop request with a live session is a drain point, and the
pending provider call starts only when the last step boundary opened after the
scheduling message and the request route matches the logged header."
  (when (%service-active-p service)
    (let ((id (getf options :session-id)))
      (when (and id (is-agent-loop-request options))
        (let ((session (session-store-get (session-title-service-store service) id)))
          (when session
            (let ((state (gethash session (session-title-service-work service))))
              (when state
                (when (getf state :fallback-owed)
                  (setf (getf state :fallback-owed) nil)
                  (handler-case (%ensure-fallback service session)
                    (error (condition)
                      (when (%service-active-p service)
                        (%warn service session
                               (format nil "fallback title update failed: ~a"
                                       (princ-to-string condition)))))))
                (let ((pending (getf state :pending)))
                  (when (and pending
                             (eq (getf pending :registration) (session-title-service-registration service))
                             (not (getf (getf pending :registration) :closing))
                             (eql (getf state :revision) (getf pending :revision))
                             (%boundary-started-p service session (getf pending :through-seq))
                             (%route-matches-p service session options))
                    (setf (getf state :pending) nil)
                    (let ((work (%activate service pending state)))
                      (handler-case
                          (%start-provider
                           service session work
                           (list :provider (getf options :provider)
                                 :model (getf options :model)))
                        (error (condition)
                          (unless (or (abort-signal-aborted-p (getf work :signal))
                                      (not (%service-active-p service)))
                            (%warn service session
                                   (format nil "automatic title generation failed: ~a"
                                           (princ-to-string condition)))))))))))))))))

(defun %on-session-disposed (service session)
  "Abort SESSION's in-flight title generation and forget its work state."
  (let ((state (gethash session (session-title-service-work service))))
    (when state
      (let ((active (getf state :active)))
        (when active
          (abort-signal-abort
           (getf active :controller)
           (make-condition 'session-title-error
                           :message "session disposed during title generation"))))
      (remhash session (session-title-service-work service)))))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge
;;; ---------------------------------------------------------------------------
;;; The legacy package's `session-title-get', `rename', `refresh', and `register'
;;; are plain functions over ten generic slot accessors and CORDIS:SERVICE-CTX.
;;; Specializing those accessors here makes every legacy operation work on the
;;; object an adapter provides under +SESSION-TITLE-SERVICE-NAME+, so a consumer
;;; that still imports the legacy package (EIKONAL.HARNESS.SESSION.SESSION-TITLE-LLM, the
;;; only one in this checkout) keeps working unchanged while the row is swapped.
;;; Native consumers call the functions above instead; both spellings see the
;;; same state.  The bridge goes away with the legacy package.

(defmethod eikonal.harness.session.session-title::%resolved
    ((service session-title-service))
  (session-title-service-resolved service))

(defmethod eikonal.harness.session.session-title::%owner-fiber
    ((service session-title-service))
  (%owner-fiber service))

(defmethod eikonal.harness.session.session-title::%store
    ((service session-title-service))
  (session-title-service-store service))

(defmethod eikonal.harness.session.session-title::%projections
    ((service session-title-service))
  (session-title-service-projections service))

(defmethod eikonal.harness.session.session-title::%registration
    ((service session-title-service))
  (session-title-service-registration service))

;; The legacy REGISTER writes this slot inside its own effect body, so the writer
;; is specialized as well as the reader; everything else the legacy functions do
;; with an accessor is a read.
(defmethod (setf eikonal.harness.session.session-title::%registration)
    (registration (service session-title-service))
  (setf (session-title-service-registration service) registration))

(defmethod eikonal.harness.session.session-title::%title-handle
    ((service session-title-service))
  (session-title-service-title-handle service))

(defmethod eikonal.harness.session.session-title::%title-input-handle
    ((service session-title-service))
  (session-title-service-title-input-handle service))

(defmethod eikonal.harness.session.session-title::%work
    ((service session-title-service))
  (session-title-service-work service))

(defmethod eikonal.harness.session.session-title::%lifetime
    ((service session-title-service))
  (session-title-service-lifetime service))

(defmethod eikonal.harness.session.session-title::%logger
    ((service session-title-service))
  "The context's logger, which is what the legacy WARN path logs through."
  (context-logger (session-title-service-context service)))

(defmethod service-ctx ((service session-title-service))
  "The registration context, so a legacy REGISTER keeps its effect on the tree.

This class is not a framework service, so the accessor answers the constructor
argument instead of a framework slot; that is what lets the legacy
SESSION-TITLE-REGISTER keep registering its disposer on the caller's fiber."
  (session-title-service-context service))
