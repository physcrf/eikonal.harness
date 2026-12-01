;;;; index.lisp --- the basic replay-aware compaction backend
;;;;
;;;; Port of `compaction-basic/src/index.ts'.  BASIC-COMPACTION-ENGINE is the
;;;; concrete `compaction' service: it prices the latest durable routed request
;;;; through the conversation meter, forces a balanced reduction on a confirmed
;;;; context overflow, compacts for step-boundary pressure above the routed
;;;; model's threshold, and runs one manual idle-session compaction below it.
;;;; `summarize' is the sole subclass customization hook; the replay and durable
;;;; mutation strategy stays fixed so every pricing decision uses one meter.
;;;;
;;;; Six differences from the original:
;;;;
;;;;   The engine is a DEFSERVICE, and the plugin names are symbols
;;;;     `export default BasicCompactionEngine' with `inject = ["llm", "tokenMeter",
;;;;     "sessions"]' is a service registered under the `compaction' name a
;;;;     subclass of the seam reaches (the seam pins it); `:inject' lists the
;;;;     service names this port resolves by (see EIKONAL.HARNESS.SHELL.SHELL's
;;;;     +SHELL-SERVICE-NAME+).  `+LLM-SERVICE-NAME+' is spelled here because
;;;;     EIKONAL.HARNESS.LLM.LLM exports no constant for its `llm' name.
;;;;   `dsh-token-meter' is substituted, not injected from a port
;;;;     The original injects `tokenMeter'.  That package is not ported in this
;;;;     checkout, so the engine reads a meter from the `token-meter' seam
;;;;     (meter.lisp) through the context, and `:inject' names it so a composition
;;;;     supplies one.  A test may also pass `:meter' to MAKE-INSTANCE directly.
;;;;   `dsh-compaction-tool-result-pruner' is an optional service
;;;;     `this.ctx.get("toolResultPruner")' is resolved through
;;;;     +TOOL-RESULT-PRUNER-SERVICE-NAME+ and invoked when present.  That name
;;;;     and its `pruneSession' entry point are imported from the provider's own
;;;;     package, because a context resolves a name by identity; the lookup stays
;;;;     optional, so an absent registration means no pruning.
;;;;   `await' is a direct call and `reject' a condition
;;;;     There is no event loop: `compactIfNeeded', `compactNow', and the two
;;;;     listeners call each other directly and signal conditions instead of
;;;;     rejecting.  The automatic listeners answer their decision value.
;;;;   `runMaintenance' wrap is decided by whether the task started
;;;;     The original's outer `catch' wraps only a synchronous refusal from
;;;;     `runMaintenance' (a busy agent), because the returned promise is not
;;;;     awaited.  A synchronous port cannot tell the two apart on the stack, so
;;;;     the task sets STARTED before it runs and only a failure before that is
;;;;     re-wrapped as the `:busy' MANUAL-COMPACTION-ERROR.
;;;;   The invariant companion is not ported
;;;;     `@deepseek-ai/dsh-invariants' is recorded as not ported throughout this
;;;;     checkout, so the companion that registered durable-goal-stream checks has
;;;;     no counterpart.

(in-package #:eikonal.harness.compaction.compaction-basic)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defconstant +llm-service-name+ 'llm
  "The name EIKONAL.HARNESS.LLM.LLM registers its service under.

The symbol is imported from that package rather than spelled here: a context
resolves a name by identity, so a symbol of this package's own spelling would
never reach the `llm' registration.  Found by the standard driver's whole-tree
mount, which is the only test that resolves this row's injections.")

;;; The service name and the prune-session entry point come from
;;; EIKONAL.HARNESS.COMPACTION.COMPACTION-TOOL-RESULT-PRUNER (see PACKAGE.LISP).  A context
;;; resolves a name by identity, so spelling `tool-result-pruner' here would
;;; never reach that registration, and the two-value `%CONTEXT-GET-OPTIONAL'
;;; lookup below would answer NIL forever — silently skipping every pruning.
;;;
;;; The lookup stays optional: a deployment that does not mount the pruner gets
;;; NIL and no pruning, which is the original's absent service member.

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(cordis:defservice basic-compaction-engine (compaction-engine)
    ((resolved :initform nil :accessor %engine-config)
     (meter :initarg :meter :initform nil :accessor %engine-meter-slot)
     (warned-targets :initform (make-hash-table :test #'equal)
                     :accessor %warned-pressure-config-targets)
     (overflow-retries :initform (make-hash-table :test #'eq)
                       :accessor %overflow-retries)
     (overflow-agents :initform (make-hash-table :test #'eq)
                      :accessor %overflow-agents))
  :config #'validate-config
  :inject (list +llm-service-name+ +token-meter-service-name+ +sessions-service-name+)
  :documentation
  "The replay-aware basic compaction backend, registered as `compaction'.

See the file header for the differences from the original and for how the
token-meter seam is substituted and the optional tool-result pruner is resolved.")

(defmethod initialize-instance :after ((engine basic-compaction-engine)
                                       &key &allow-other-keys)
  "Resolve the configuration and install the automatic listeners when enabled."
  (setf (%engine-config engine) (resolve-config (cordis:service-config engine)))
  (unless (%engine-meter-slot engine)
    (setf (%engine-meter-slot engine)
          (%context-get-optional (cordis:service-ctx engine) +token-meter-service-name+)))
  (when (resolved-config-auto (%engine-config engine))
    (%register-automatic-compaction engine))
  nil)

;;; ---------------------------------------------------------------------------
;;; Context helpers
;;; ---------------------------------------------------------------------------

(defun %engine-ctx (engine)
  "The context the engine is mounted on."
  (cordis:service-ctx engine))

(defun %engine-logger (engine)
  "The engine's named logger facade."
  (cordis:context-logger (%engine-ctx engine)))

(defun %context-get-optional (ctx name)
  "Read service NAME from CTX, or NIL when it is not registered."
  (handler-case (cordis:context-get ctx name)
    (error () nil)))

(defun %meter (engine)
  "The conversation meter ENGINE prices through, or a refusal."
  (or (%engine-meter-slot engine)
      (error 'missing-token-meter-error)))

(defun %tool-result-pruner (engine)
  "The optional model-free pruner, or NIL when none is mounted."
  (%context-get-optional (%engine-ctx engine) +tool-result-pruner-service-name+))

(defun %routed-target (session)
  "The exact provider/model durably routed for SESSION's latest request."
  (let* ((config (getf (session-request-header session) :config))
         (provider (getf config :provider))
         (model (getf config :model)))
    (when (and (stringp provider) (plusp (length provider))
               (stringp model) (plusp (length model)))
      (list :provider provider :model model))))

(defun %conversation-target (agent)
  "The conversation target used to select an optional policy override.

The durable routed request wins over the AgentOptions pair."
  (or (%routed-target (agent-session agent))
      (let ((provider (agent-options-provider (agent-options agent)))
            (model (agent-options-model (agent-options agent))))
        (when (and (stringp provider) (plusp (length provider))
                   (stringp model) (plusp (length model)))
          (list :provider provider :model model)))))

(defun %reserved-completion-tokens (header info)
  "The output tokens one routed request reserves for HEADER's target.

HEADER is the envelope the request will carry: the session's committed one for a
pressure check, or the proposed one when a model switch is being priced.  Its
config wins, because that is what the next request will actually ask for;
otherwise the adapter's per-request default, which it materializes when the
envelope omits one.  No declared cap means no reservation."
  (let* ((configured (getf (getf header :config) :max-tokens))
         (default (getf info :default-max-tokens)))
    (or configured default 0)))

(defun %log-result (engine result trigger)
  "Record one successful compaction at info level."
  (cordis:logger-info (%engine-logger engine)
                      "compaction (~a): shadowed ~a surface nodes (seqs ~a-~a, ~a tokens)"
                      trigger
                      (length (compaction-result-shadowed-seqs result))
                      (getf (compaction-result-shadowed-range result) :start)
                      (getf (compaction-result-shadowed-range result) :end)
                      (compaction-result-shadowed-token-count result)))

;;; ---------------------------------------------------------------------------
;;; The transaction dependencies
;;; ---------------------------------------------------------------------------

(defun %recover-summary-error (engine condition agent source-event-seqs signal)
  "Run the `compaction/summary-error' waterfall, answering whether progress was made."
  (cordis:context-waterfall
   (%engine-ctx engine)
   'compaction/summary-error
   (append (list :session (agent-session agent)
                 :source-event-seqs source-event-seqs
                 :error condition)
           (when signal (list :signal signal)))
   (lambda (&rest ignored)
     (declare (ignore ignored))
     nil)))

(defun %region-dependencies (engine)
  "Bind the effective token meter and the summarizer and recovery hooks."
  (list :meter (%meter engine)
        :summarize (lambda (input agent signal)
                     (compaction-engine-summarize engine input agent signal))
        :recover (lambda (condition agent source-event-seqs signal)
                   (%recover-summary-error engine condition agent
                                           source-event-seqs signal))))

;;; ---------------------------------------------------------------------------
;;; The summarizer hook
;;; ---------------------------------------------------------------------------

(defgeneric %summarize-once (engine input agent signal)
  (:documentation
   "Run one summarization attempt, without the recovery wrapper.

A subclass that wants a different provider overrides this rather than
COMPACTION-ENGINE-SUMMARIZE, so the retry/skip policy stays the base class's.")
  (:method ((engine basic-compaction-engine) input agent signal)
    (let* ((target (%conversation-target agent))
           (config (if target
                       (resolve-target-policy (%engine-config engine) target)
                       (%engine-config engine))))
      (summarize-with-llm (%engine-ctx engine) config input agent signal))))

(defgeneric compaction-engine-summarize (engine input agent &optional signal)
  (:documentation
   "Summarize the replayed conversation region INPUT for AGENT.

The sole subclass customization hook, `summarize' upstream.  The default replays
the region through a one-shot LLM call whose prefix reuses the conversation's own
system prompt, tools, and messages, so the provider's KV cache is not invalidated.
Override %SUMMARIZE-ONCE for a template or remote summarizer; override this method
only when the recovery policy itself must change.

A failed attempt signals COMPACTION-FAILED from inside RETRY-COMPACTION and
SKIP-COMPACTION.  The base handler retries once, so a transient provider failure
does not abort the turn; a second failure re-signals the original condition and
the caller's existing error path runs.")
  (:method ((engine basic-compaction-engine) input agent &optional signal)
    (let ((retried nil))
      (handler-bind
          ((compaction-failed
             (lambda (condition)
               (declare (ignore condition))
               (unless retried
                 (setf retried t)
                 (invoke-restart 'retry-compaction)))))
        (labels ((attempt ()
                   (handler-case (%summarize-once engine input agent signal)
                     (error (condition)
                       (signal 'compaction-failed :cause condition)
                       (error condition)))))
          (restart-case (attempt)
            (retry-compaction ()
              :report "Retry the summarization call once."
              (attempt))
            (skip-compaction ()
              :report "Skip this compaction and continue without a summary."
              nil)))))))

;;; ---------------------------------------------------------------------------
;;; compactIfNeeded
;;; ---------------------------------------------------------------------------

(defmethod compaction-engine-compact-if-needed ((engine basic-compaction-engine)
                                                agent trigger signal)
  "Consider automatic compaction for one explicit TRIGGER.

`:pressure' prices the committed request envelope; `:context-overflow' bypasses the
normal threshold and retained-tail policy so it can force one useful balanced
reduction.  Answers the latest summary compaction result, or NIL when no summary
ran."
  (let* ((session (agent-session agent))
         (target (%routed-target session)))
    (when (null target)
      (return-from compaction-engine-compact-if-needed nil))
    (case trigger
      (:context-overflow
       (let* ((meter (%meter engine))
              (pruner (%tool-result-pruner engine))
              (measurement (token-meter-measure meter session)))
         (when pruner
           (tool-result-pruner-prune-session pruner session)
           (setf measurement (token-meter-measure meter session)))
         (let ((range (select-compactable-range session measurement 0)))
           (if (null range)
               nil
               (compaction-engine-compact-region engine
                                                 (getf range :start)
                                                 (getf range :end)
                                                 agent signal)))))
      (t (%compact-pressure engine agent (session-request-header session) signal nil)))))

(defun %compact-pressure (engine agent header signal require-below-threshold)
  "Compact AGENT's session when HEADER's target is above its pressure threshold.

HEADER is the request envelope being priced: the committed one for step pressure,
or the proposed one when the caller is switching models.  REQUIRE-BELOW-THRESHOLD
makes the check a precondition rather than an optimization — a model switch must
leave the history below the new model's threshold, so a range that cannot get there
is a failure instead of a no-op."
  (let* ((session (agent-session agent))
         (target (getf (getf header :config) :provider))
         (model (getf (getf header :config) :model)))
    (when (or (null target) (null model) (equal target "") (equal model ""))
      (return-from %compact-pressure nil))
    (let* ((config (%engine-config engine))
           (policy (resolve-target-policy config (list :provider target :model model)))
           (meter (%meter engine))
           (measurement (token-meter-measure meter session header))
           (pruner (%tool-result-pruner engine))
           (info (llm-resolve-model-info (%engine-ctx engine) target model signal)))
      (assert-no-active-compaction session "automatic pressure compaction")
      (let* ((target-key (format nil "~a/~a" target model))
             (context (getf info :context)))
        (when (null context)
          (error 'target-pressure-config-error
                 :target-key target-key
                 :message (format nil "compaction-basic: no context capacity for ~a; configure contextWindow on that adapter model"
                                  target-key)))
        (let* ((spec (resolve-compact-spec
                      policy (getf context :context-window)
                      (%reserved-completion-tokens header info)))
               (threshold (resolved-compact-spec-threshold-tokens spec)))
          (when (< (token-measurement-total-tokens measurement) threshold)
            (return-from %compact-pressure nil))
          (when pruner
            (tool-result-pruner-prune-session pruner session)
            (setf measurement (token-meter-measure meter session header)))
          (when (< (token-measurement-total-tokens measurement) threshold)
            (return-from %compact-pressure nil))
          (let ((result nil))
            (block attempts
              (loop for attempt from 0 to (resolved-compact-spec-compaction-retries spec)
                    do (let ((range (select-compactable-range
                                     session measurement
                                     (resolved-compact-spec-retain-tokens spec))))
                         (when (null range)
                           (cond
                             ((and (null result) (not require-below-threshold))
                              (return-from attempts nil))
                             ((and (null result) require-below-threshold)
                              (error "no safe compaction range can reduce context below threshold (~a estimated tokens >= threshold ~a)"
                                     (token-measurement-total-tokens measurement) threshold))
                             (t (return))))
                         (setf result (compaction-engine-compact-region
                                       engine (getf range :start) (getf range :end)
                                       agent signal))
                         (setf measurement (token-meter-measure meter session header))
                         (when (< (token-measurement-total-tokens measurement) threshold)
                           (return-from attempts result))))
            (error 'compaction-above-threshold-error
                   :attempts (1+ (resolved-compact-spec-compaction-retries spec))
                   :total-tokens (token-measurement-total-tokens measurement)
                   :threshold-tokens threshold))))))))

;;; ---------------------------------------------------------------------------
;;; compactRegion
;;; ---------------------------------------------------------------------------

(defmethod compaction-engine-compact-region ((engine basic-compaction-engine)
                                             start end agent &optional signal)
  "Compact one inclusive positional range from the agent-owned surface."
  (compact-surface-region (%region-dependencies engine)
                          (agent-session agent)
                          start end agent
                          (list :owner :current-turn :stability :whole-surface)
                          signal))

;;; ---------------------------------------------------------------------------
;;; compactNow
;;; ---------------------------------------------------------------------------

(defun %flush-session (engine session)
  "Durably checkpoint SESSION through the sessions service."
  (let ((store (%context-get-optional (%engine-ctx engine) +sessions-service-name+)))
    (when store (session-store-flush store session))))

(defmethod compaction-engine-compact-now ((engine basic-compaction-engine)
                                          agent signal &optional source-command-id)
  "Force one useful idle-session compaction below the pressure threshold."
  (%throw-if-aborted signal)
  (let ((started nil))
    (handler-case
        (agent-run-maintenance
         agent
         (lambda (agent-signal)
           (setf started t)
           (let ((operation-signal (fuse-abort-signals (list agent-signal signal))))
             (handler-case
                 (progn
                   (%throw-if-aborted operation-signal)
                   (let* ((session (agent-session agent))
                          (range (select-compactable-range
                                  session (token-meter-measure (%meter engine) session) 0)))
                     (if (null range)
                         nil
                         (compact-surface-region
                          (%region-dependencies engine) session
                          (getf range :start) (getf range :end) agent
                          (append (list :owner nil :stability :selected-span)
                                  (when source-command-id
                                    (list :source-command-id source-command-id))
                                  (list :flush (lambda () (%flush-session engine session))))
                          operation-signal))))
               (error (condition)
                 (if (and (abort-signal-aborted-p agent-signal)
                          (equal (abort-signal-reason operation-signal)
                                 (abort-signal-reason agent-signal)))
                     (error 'manual-compaction-error
                            :code :cancelled
                            :message "manual compaction was cancelled")
                     (progn
                       (%throw-if-aborted operation-signal)
                       (error condition))))))))
      (error (condition)
        (if started
            (error condition)
            (error 'manual-compaction-error
                   :code :busy
                   :message "manual compaction requires an idle agent with no waking queued work"))))))

;;; ---------------------------------------------------------------------------
;;; The automatic listeners
;;; ---------------------------------------------------------------------------

(defun %pre-step-listener (engine payload next)
  "Compact before a step above threshold, warning and continuing on failure."
  (let ((agent (getf payload :agent))
        (signal (getf payload :signal))
        (warn-message nil))
    (unless (abort-signal-aborted-p signal)
      (handler-case
          (let ((result (compaction-engine-compact-if-needed engine agent :pressure signal)))
            (when result (%log-result engine result "step pressure")))
        (target-pressure-config-error (condition)
          (let ((key (target-pressure-config-error-target-key condition)))
            (unless (gethash key (%warned-pressure-config-targets engine))
              (setf (gethash key (%warned-pressure-config-targets engine)) t)
              (setf warn-message (target-pressure-config-error-message condition)))))
        (error (condition)
          (setf warn-message (princ-to-string condition)))))
    (when warn-message
      (cordis:logger-warn (%engine-logger engine)
                          "step compaction failed: ~a; continuing the turn"
                          warn-message))
    (funcall next)))

(defun %status-listener (engine payload)
  "Clear one agent's overflow-recovery sequence when it goes idle."
  (when (eq (getf payload :status) :idle)
    (remhash (getf payload :agent) (%overflow-retries engine)))
  nil)

(defun %session-event-listener (engine session event)
  "Clear one agent's overflow-recovery sequence after a successful assistant message."
  (when (eq (event-type event) :assistant/message)
    (let ((agent (gethash session (%overflow-agents engine))))
      (when agent (remhash agent (%overflow-retries engine)))))
  nil)

(defun %request-error-listener (engine payload next)
  "Recover one canonical context overflow by forcing a balanced reduction."
  (let ((agent (getf payload :agent))
        (failure (getf payload :failure))
        (signal (getf payload :signal)))
    (if (or (not (equal (getf failure :code) +context-window-exceeded-code+))
            (abort-signal-aborted-p signal))
        (funcall next)
        (let* ((session (agent-session agent))
               (target (%routed-target session)))
          (setf (gethash session (%overflow-agents engine)) agent)
          (if (null target)
              (funcall next)
              (let* ((policy (resolve-target-policy (%engine-config engine) target))
                     (retries (or (gethash agent (%overflow-retries engine)) 0)))
                (if (>= retries (resolved-target-policy-max-overflow-retries policy))
                    (funcall next)
                    (let ((generation (surface-manager-replace-generation
                                       (session-surface session))))
                      (handler-case
                          (let ((result (compaction-engine-compact-if-needed
                                         engine agent :context-overflow signal)))
                            (if (or (abort-signal-aborted-p signal)
                                    (<= (surface-manager-replace-generation
                                         (session-surface session))
                                        generation))
                                (funcall next)
                                (progn
                                  (when result
                                    (%log-result engine result "context overflow recovery"))
                                  (setf (gethash agent (%overflow-retries engine))
                                        (1+ retries))
                                  (list :kind :retry))))
                        (error (condition)
                          (if (and (not (abort-signal-aborted-p signal))
                                   (> (surface-manager-replace-generation
                                       (session-surface session))
                                      generation))
                              (progn
                                (cordis:logger-warn
                                 (%engine-logger engine)
                                 "context-overflow compaction failed after durable surface progress: ~a; retrying from the replacement surface"
                                 (princ-to-string condition))
                                (setf (gethash agent (%overflow-retries engine))
                                      (1+ retries))
                                (list :kind :retry))
                              (progn
                                (cordis:logger-warn
                                 (%engine-logger engine)
                                 "context-overflow compaction failed: ~a; ~a"
                                 (princ-to-string condition)
                                 (if (abort-signal-aborted-p signal)
                                     "cancellation prevents retry"
                                     "preserving the original request error"))
                                (funcall next)))))))))))))

(defun %model-switch-listener (engine payload next)
  "Price a model switch before the request leaves with the new route.

A switch may point at a smaller context window than the history already occupies,
so the proposed envelope is priced and the history compacted against it.  A failure
is raised, not swallowed: the caller asked for a route the history cannot afford,
and continuing would send the request to a model that cannot take it."
  (let* ((agent (getf payload :agent))
         (signal (getf payload :signal))
         (config (funcall next))
         (session (agent-session agent))
         (previous (session-request-header session))
         (provider (getf config :provider))
         (model (getf config :model)))
    (when (or (abort-signal-aborted-p signal)
              (null previous)
              (null provider) (equal provider "")
              (null model) (equal model "")
              (and (equal (getf (getf previous :config) :provider) provider)
                   (equal (getf (getf previous :config) :model) model)))
      (return-from %model-switch-listener config))
    (let ((header (copy-list previous)))
      (setf (getf header :config) config)
      (handler-case
          (progn
            (let ((result (%compact-pressure engine agent header signal t)))
              (when result (%log-result engine result "model switch")))
            config)
        (error (condition)
          (cond
            ((abort-signal-aborted-p signal) (error condition))
            (t
             (error (make-llm-error
                     (format nil "Cannot switch to ~a/~a: context compaction failed: ~a. The previous request model is preserved; retry or select a model with a larger context window."
                             provider model condition)
                     "MODEL_SWITCH_COMPACTION_FAILED"
                     :cause condition)))))))))

(defun %register-automatic-compaction (engine)
  "Register between-step pressure, model-switch pressure, and overflow recovery."
  (let ((ctx (%engine-ctx engine)))
    (cordis:context-on ctx 'agent/pre-step
                       (lambda (payload next) (%pre-step-listener engine payload next)))
    ;; Prepended, so the routing listeners' final selection is known while the
    ;; committed header still names the model that can summarize the history.
    (cordis:context-on ctx 'agent/request
                       (lambda (payload next) (%model-switch-listener engine payload next))
                       :prepend t)
    (cordis:context-on ctx 'agent/status
                       (lambda (payload) (%status-listener engine payload)))
    (cordis:context-on ctx 'session/event
                       (lambda (session event)
                         (%session-event-listener engine session event)))
    (cordis:context-on ctx 'agent/request-error
                       (lambda (payload next) (%request-error-listener engine payload next))))
  nil)
