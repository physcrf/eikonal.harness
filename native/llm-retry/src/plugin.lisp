;;;; plugin.lisp --- the Cordis plugin half of provider-routed request recovery
;;;;
;;;; Port of @deepseek-ai/dsh-llm-retry (src/index.ts), the plugin that retry.lisp
;;;; ports the decision core of.
;;;;
;;;; RETRY.LISP owns every policy question.  This file owns what the original's
;;;; `apply` closure owns around it: the `llmRetry` session projection that counts
;;;; one route's retries, the `agent/request-error` listener that consults it, the
;;;; durable records and the cancellable wait one scheduled retry performs, and the
;;;; plugin lifetime that ends the listener with its fiber.  The listener hands
;;;; RECOVER-REQUEST-ERROR the ENVIRONMENT that file documents, so no retryable
;;;; code, budget, delay, or identity rule is stated twice.
;;;;
;;;; Shapes:
;;;;
;;;;   projection state  a plist of RETRY-STATE-KEY -> (:retry N :retry-id "…")
;;;;   record names      :LLM/RETRY and :LLM/RETRY-STARTED, the session format's
;;;;                     own types, which EIKONAL.HARNESS.CORE.SESSION knows and
;;;;                     EIKONAL.HARNESS.LLM.TOKEN-METER consumes
;;;;
;;;; Differences from the original:
;;;;
;;;;   The listener and its wait are synchronous
;;;;     Upstream's `recover` is async and `cancellableDelay` returns a promise, so
;;;;     `ctx.effect` removes the listener, aborts the lifetime, and awaits every
;;;;     in-flight recovery before disposal completes.  A Common Lisp waterfall
;;;;     listener runs to completion before its dispatch returns, so no recovery can
;;;;     outlive its own call and there is nothing to drain.  The lifetime signal
;;;;     survives: it is what stops a callback the waterfall captured before
;;;;     disposal, and it is checked again after a wait.
;;;;   The wait polls the signal
;;;;     The original sleeps once for the whole `delayMs` and lets the platform's
;;;;     abort event wake it.  A blocking port has no event to race, so
;;;;     +DELAY-SLICE-MS+ divides the wait into short sleeps and the fused signal is
;;;;     read between them; a cancellation is therefore observed within one slice
;;;;     rather than immediately.  %RETRY-BACKOFF in retry.lisp owns the fuse.
;;;;   `internals.random` is not carried
;;;;     The original's third `apply` argument is a non-serializable test hook that
;;;;     replaces `Math.random`.  DEFPLUGIN takes one context and one config, and a
;;;;     function cannot travel through the loader's data file, so the hook has no
;;;;     home here.  RECOVER-REQUEST-ERROR still accepts a `:random' entry in
;;;;     ENVIRONMENT for a caller that drives the decision core directly, and a
;;;;     policy whose jitter ratio is zero is deterministic without one.
;;;;   The projection state is a string-keyed plist
;;;;     The original's zod record is a JSON object with string keys, and its empty
;;;;     value is `{}'.  A plist keyed by the same RETRY-STATE-KEY strings is the
;;;;     port's spelling; its empty value is NIL, because a plist cannot spell the
;;;;     empty object (see EIKONAL.HARNESS.UTIL.VALUES).  The state schema reads NIL back as the
;;;;     empty record, so the fold and the durable checkpoint are unaffected.
;;;;   The config validator is the plugin's declared validator
;;;;     The original calls `validateConfig` inside `apply`, after the schema has
;;;;     accepted the config.  Here it is the `:config` slot the loader runs before
;;;;     the body, so the row is refused before any registration lands and the body
;;;;     has already seen a valid configuration.
;;;;   The projection resets return the empty state
;;;;     `step/start` and `turn/end` answer a fresh NIL rather than a mutated one,
;;;;     which is the reference change the registry publishes on.

(in-package #:eikonal.harness.native.llm-retry)

;;; ---------------------------------------------------------------------------
;;; The cancellable wait
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +delay-slice-ms+ 25
  :test #'equalp
  :documentation "The longest single sleep one scheduled retry's wait may take.

The original suspends its event loop once and lets the abort event race the timer,
so a cancellation is immediate.  A blocking wait cannot be woken from outside, so
it sleeps in slices of at most this many milliseconds and reads the fused signal
between them.  The value trades wake-ups against cancellation latency; no policy
default and no recorded delay depends on it.")

(defun %cancellable-delay (delay-ms signal)
  "Wait up to DELAY-MS milliseconds, answering whether the wait completed.

Answers NIL when SIGNAL was already aborted or aborts during the wait, and T once
the full delay has elapsed.  This is ENVIRONMENT's `:delay', so it is what makes a
retry wait cancellable by the request that owns it or by the plugin lifetime."
  (when (eikonal.harness.util.timeout:abort-signal-aborted-p signal)
    (return-from %cancellable-delay nil))
  (let ((remaining (max 0 delay-ms)))
    (loop while (plusp remaining)
          do (when (eikonal.harness.util.timeout:abort-signal-aborted-p signal)
               (return-from %cancellable-delay nil))
             (let ((slice (min remaining +delay-slice-ms+)))
               (sleep (/ slice 1000))
               (decf remaining slice)))
    (not (eikonal.harness.util.timeout:abort-signal-aborted-p signal))))

;;; ---------------------------------------------------------------------------
;;; The retry-count projection
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +llm-retry-projection-key+ "llmRetry"
  :test #'equalp
  :documentation "The key the retry-count projection is registered and read under.

It is upstream's own `llmRetry', a string rather than a symbol because it is the
key a projection value and its checkpoint row carry; see
EIKONAL.HARNESS.SESSION.SESSION-PROJECTION on why projection keys stay strings.")

(defun %state-entry (state key)
  "The retry entry STATE holds for KEY, or NIL when it holds none."
  (and (consp state) (second (member key state :test #'equal))))

(defun %state-put (state key entry)
  "STATE with KEY bound to ENTRY, copying the spine rather than mutating it.

The projection contract is that an unchanged state answers its argument, so a
changed one answers a fresh structure no earlier reader shares."
  (let ((copy (copy-list state)))
    (let ((tail (member key copy :test #'equal)))
      (if tail
          (setf (second tail) entry)
          (setf copy (append copy (list key entry))))
      copy)))

(defun apply-llm-retry-projection (state event)
  "Fold one committed session EVENT into the `llmRetry` projection.

A `:step/start` or `:turn/end` answers the empty state, which is how a retry budget
becomes per-step: the next step starts counting from zero.  A `:llm/retry` names
the provider and policy its chain belongs to, and records that chain's attempt
number and identity; an event that repeats the recorded pair answers STATE itself
rather than rebuilding an equal one.  Every other event answers STATE.

Signals nothing: the retry count is this plugin's own and a malformed payload
belongs to the writer, which is the session log's own validation."
  (let ((type (event-type event)))
    (cond
      ((or (eq type :step/start) (eq type :turn/end)) nil)
      ((not (eq type +retry-event+)) state)
      (t (let* ((data (event-data event))
                (key (retry-state-key (getf data :provider) (getf data :policy-key)))
                (retry (getf data :retry))
                (retry-id (getf data :retry-id))
                (entry (%state-entry state key)))
           (if (and entry
                    (eql (getf entry :retry) retry)
                    (equal (getf entry :retry-id) retry-id))
               state
               (%state-put state key (list :retry retry :retry-id retry-id))))))))

(defparameter +llm-retry-state-schema+
  (schema-dict
   (schema-object
    (list :retry (schema-required (schema-natural))
          :retry-id (schema-required (schema-string))))
   (schema-is 'string))
  "The checkpoint state: a record from a RETRY-STATE-KEY string to its entry.

Each entry requires a non-negative attempt number and its identity, which is the
shape the original's `zod.record(zod.string(), zod.object({ retry, retryId }))'
accepts.  The dict's key schema is stated explicitly because a plist key is
normally a symbol and these are the wire names.")

(defparameter +llm-retry-projection-definition+
  (make-projection-definition
   :key +llm-retry-projection-key+
   :state-schema +llm-retry-state-schema+
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           nil)
   :apply #'apply-llm-retry-projection
   :state-version 1)
  "The `llmRetry` projection unit: one route's retry count and identity.

State version 1 is upstream's, and like every projection's it is the
persisted-cache invalidation version: a row written by another fold is discarded
rather than forward-applied into garbage.  The unit is host-only — upstream
registers no client view either — so a client snapshot does not carry it while its
checkpoint still does.")

;;; ---------------------------------------------------------------------------
;;; The decision environment
;;; ---------------------------------------------------------------------------

(defun %environment (logger handle session lifetime)
  "The ENVIRONMENT RECOVER-REQUEST-ERROR reads, over one request's own SESSION.

HANDLE is the retained projection reader the retry count is read through, CTX the plugin
context whose logger carries a delegated-recovery warning, and LIFETIME the
plugin's abort signal.  Every operation is built per request because the session
is what the append and the state read are bound to."
  (list :state-of (lambda (key)
                    (%state-entry
                     (projection-handle-state-of handle session)
                     key))
        :append (lambda (name data) (session-append session name data))
        :delay #'%cancellable-delay
        :warn (lambda (control &rest arguments)
                (apply #'logger-warn logger control arguments))
        :lifetime lifetime))

(defun %recover (logger handle lifetime payload next)
  "Recover one failed request attempt, or answer NIL when the plugin is gone.

Answers what RECOVER-REQUEST-ERROR answers: NIL when a wait did not complete, the
downstream continuation's own decision when this policy delegates, and
`(:kind :retry)' when a retry was scheduled and its wait completed.  A lifetime
that has already aborted answers NIL without entering the downstream policy, which
is upstream's guard against a callback captured before disposal."
  (if (eikonal.harness.util.timeout:abort-signal-aborted-p lifetime)
      nil
      (recover-request-error
       (%environment logger handle (agent-session (getf payload :agent)) lifetime)
       payload next)))

;;; ---------------------------------------------------------------------------
;;; The config
;;; ---------------------------------------------------------------------------

(defun %unknown-config-key (key)
  "KEY as the refusal sentence spells it.

The original prints the JavaScript object key, which is the camelCase string it
was written with.  This port's keys are keywords, so the report prints the
lowercase symbol name — the spelling EIKONAL.HARNESS.COMPACTION.COMPACTION-BASIC's config
refusal already uses."
  (if (symbolp key) (string-downcase (symbol-name key)) (princ-to-string key)))

(defun %validate-config (config)
  "Refuse any executor-level configuration, upstream's `validateConfig'.

The policy belongs to each provider's own registration, so a non-empty executor
config names either `retryPolicy' — the field that must move under a provider — or
an unknown key, and both are refused.  Answers (VALUES CONFIG NIL) for an absent
one and (VALUES NIL ISSUES) otherwise, which is the validator contract CORDIS's
RESOLVE-CONFIG runs."
  (let ((entries (and (listp config) config)))
    (cond
      ((null entries) (values config nil))
      ((or (eq (first entries) :retry-policy)
           (and (stringp (first entries))
                (string-equal (first entries) "retryPolicy")))
       (values nil (list (list "llm-retry: retryPolicy belongs under each provider configuration"
                               nil))))
      (t (values nil (list (list (format nil "llm-retry: unknown key \"~a\""
                                         (%unknown-config-key (first entries)))
                                 nil)))))))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(define-service llm-retry-service
    (:documentation
     "Provider-routed model-request recovery.

CONTEXT owns the projection registration and the listener; REGISTRY is the
projection registry; LOGGER carries the delegated-recovery warning.")
  ((context :initarg :context :reader llm-retry-service-context)
   (registry :initarg :registry :reader llm-retry-service-registry)
   (logger :initarg :logger :reader llm-retry-service-logger)
   (configuration :initarg :configuration :initform nil
                  :reader llm-retry-service-configuration)
   (lifetime :initform (eikonal.harness.util.timeout:make-abort-signal)
             :reader llm-retry-service-lifetime)
   (handle :initform nil :accessor llm-retry-service-handle)
   (disposers :initform '() :accessor llm-retry-service-disposers)))

(defmethod activate ((service llm-retry-service))
  ;; The executor takes no configuration of its own: a non-empty one names either
  ;; a field that must move under a provider or an unknown key, and both refuse.
  (multiple-value-bind (value issues)
      (%validate-config (llm-retry-service-configuration service))
    (declare (ignore value))
    (when issues
      (error "~{~a~^; ~}" (mapcar #'first issues))))
  (let ((ctx (llm-retry-service-context service))
        (lifetime (llm-retry-service-lifetime service)))
    (setf (llm-retry-service-handle service)
          (session-projection-registry-register
           (llm-retry-service-registry service) ctx +llm-retry-projection-definition+))
    (setf (llm-retry-service-disposers service)
          (list
           (cordis:context-on
            ctx 'agent/request-error
            (lambda (payload next)
              (%recover (llm-retry-service-logger service)
                        (llm-retry-service-handle service)
                        lifetime payload next)))
           (lambda ()
             (eikonal.harness.util.timeout:abort-signal-abort
              lifetime "llm-retry service disposed")
             nil))))
  service)

(defmethod deactivate ((service llm-retry-service))
  (dolist (dispose (reverse (llm-retry-service-disposers service)))
    (funcall dispose))
  (setf (llm-retry-service-disposers service) '())
  (values))
