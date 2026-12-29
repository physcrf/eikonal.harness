;;;; continuation.lisp --- continuable-subagent orchestration
;;;;
;;;; Port of `packages/subagent/subagent/src/continuation.ts'.  The orchestration
;;;; behind `ctx.subagents': stable child ids, descriptor persistence, provider
;;;; preparation, cold resume, authorization, and message routing.  The registry
;;;; in continuation-activation.lisp owns the mutable process-local Activation
;;;; graph; this file owns the durable request shaping around it.
;;;;
;;;; A continuable child has one durable Session and at most one process-local
;;;; Activation.  The Agent inbox is the only turn queue, so this manager owns
;;;; durable orchestration while the Agent loop owns all turn ordering and
;;;; execution.  No continuable path creates a Task or an intermediate
;;;; result-bearing wrapper.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Every awaited step is synchronous
;;;;     The original awaits provider preparation, persistence `stat', and
;;;;     Agent-created promises.  This port has no event loop: the provider's
;;;;     `prepareContinuable', the persistence seam's STAT, and every registry
;;;;     operation answer their values, so the manager runs straight through.
;;;;     The cancellation checkpoints the awaits carried are kept as explicit
;;;;     %THROW-IF-ABORTED calls.
;;;;   A spec, a request, and a result are plists
;;;;     `ContinuableStartSpec', its `request', and `ContinuableStart' are plists
;;;;     keyed by keyword kebab-case, the shape the rest of this seam uses.  An
;;;;     optional member is stated only when present, so `spec.childId' is a
;;;;     MEMBER test and `request.persona' likewise.
;;;;   A host is a plist of two functions
;;;;     The `ContinuationHost' interface is `(:PREPARE-CONTINUABLE FN
;;;;     :OBSERVE-ACTIVATION FN)'; the service builds it, the registry consumes
;;;;     the observer builder, and this file calls the creator.
;;;;   A delivery option carries its own source only when one is stated
;;;;     `ChildDeliveryOptions.source?' is a MEMBER test, because a delivery with
;;;;     no source attributes an adjacent-Agent message to the parent rather than
;;;;     carrying the NULL sentinel.
;;;;   The optional services are read through the root context
;;;;     `ctx.get('tools')', `this.ctx.get('llm')', and the two required lookups
;;;;     all answer NIL for an unmounted service here.  A scoped `context-get'
;;;;     would run the `internal/get' waterfall and signal; the root read is the
;;;;     port's spelling of the original's `undefined' (see CHILD-AGENT.LISP's
;;;;     %OPTIONAL-SERVICE).
;;;;   `persistence.stat' is the ported seam's SESSION-PERSISTENCE-STAT
;;;;     The persistence seam IS ported, so the `stat' the duplicate-child check
;;;;     makes is its own generic function rather than a peer stand-in.
;;;;   `sessionQuery.observeSession' stays a peer generic
;;;;     `dsh-session-query' is not part of this port, so the observation is the
;;;;     SESSION-QUERY-OBSERVE-SESSION generic LIST-CHILDREN.LISP already states;
;;;;     its `:EVENTS' member and `:CLOSE' thunk are what cold resume reads, and
;;;;     `using source' is an UNWIND-PROTECT over `:CLOSE'.
;;;;   `ReasoningEffortId(…)', a brand, is the identity
;;;;     The reconstructed reasoning effort is the persisted string itself.

(in-package #:eikonal.harness.native.subagent)

(defconstant +llm-service-name+ (intern "LLM" :eikonal.harness.native.llm)
  "The service name the LLM registry registers under.

The image-capability preflight reads the registry through the root context, so
this is the key it names.  `LLM-RUNTIME' declares its own name (`:provide 'llm')
in its own package, and a context service key is compared by symbol identity, so
the lookup must name that exact symbol: a local `llm' symbol would find no
service and every image preflight would silently defer to projection.")

(defconstant +subagents-service-name+ 'subagents
  "The service name this seam's own runtime registers under.")

;;; ---------------------------------------------------------------------------
;;; The manager
;;; ---------------------------------------------------------------------------

(defstruct (subagent-continuation-manager
            (:constructor %make-subagent-continuation-manager
                (&key ctx host activations services)))
  "The continuable-subagent orchestration service behind `ctx.subagents'.

CTX is the runtime's registration context (it owns the logger and the structural
child scope), HOST the two-function plist the owning service supplied, ACTIVATIONS
the registry owning the process-local Activation graph, and SERVICES the
composition's SUBAGENT-SERVICES bundle."
  (ctx nil :read-only t)
  (host nil :read-only t)
  (activations nil :read-only t)
  (services nil :read-only t))

(defun make-subagent-continuation-manager
    (ctx host max-active-subagents services)
  "Build one continuation manager inside CTX.

HOST is `(:PREPARE-CONTINUABLE FN :OBSERVE-ACTIVATION FN)'; MAX-ACTIVE-SUBAGENTS
answers the live capacity and is handed to the registry unchanged; SERVICES is the
composition's SUBAGENT-SERVICES bundle."
  (%make-subagent-continuation-manager
   :ctx ctx
   :host host
   :services services
   :activations
   (make-continuable-activation-registry
    ctx
    services
    (lambda (provider child-id parent)
      (funcall (getf host :observe-activation) provider child-id parent))
    max-active-subagents)))

(defun dispose-subagent-continuation-manager (manager)
  "Stop MANAGER's Activation registry: drain every child, then release its scope.

Idempotent, so DEACTIVATE can call it after a partial ACTIVATE and after the
plugin fiber's own disposal already ran the same registrations."
  (dispose-continuable-activation-registry
   (subagent-continuation-manager-activations manager))
  (values))

(defun manager-service (manager key)
  "One optional collaborator from MANAGER's bundle, by KEY.

The manager keeps the composition's bundle rather than reading the tree, so the
same instance its owner was constructed with is the one these operations use."
  (let ((services (subagent-continuation-manager-services manager)))
    (ecase key
      (:persistence (subagent-services-persistence services))
      (:session-query (subagent-services-session-query services))
      (:tool-runtime (subagent-services-tool-runtime services))
      (:llm (subagent-services-llm services))
      (:agents (subagent-services-agents services))
      (:sessions (subagent-services-sessions services)))))

(defun %manager-activations (manager)
  "The Activation registry MANAGER owns."
  (subagent-continuation-manager-activations manager))

(defun %manager-ctx (manager)
  "MANAGER's own context."
  (subagent-continuation-manager-ctx manager))

;;; ---------------------------------------------------------------------------
;;; The optional and required services
;;; ---------------------------------------------------------------------------

(defun require-persistence (manager)
  "Resolve the persistence service continuable children require, or fail loud."
  (or (manager-service manager :persistence)
      (error 'persistence-unavailable-error
             :message
             "continuable subagents require session persistence (load a dsh-session-persistence backend)")))

(defun require-session-query (manager)
  "Resolve the Session query service used for cold child observations."
  (or (manager-service manager :session-query)
      (error 'continuation-unavailable-error
             :message
             "continuable subagents require session query (load @deepseek-ai/dsh-session-query)")))

(defun %adjacent-send-message-tool-p (manager agent)
  "Whether the standard adjacent-Agent messaging tool resolves for AGENT."
  (let ((tools (manager-service manager :tool-runtime)))
    (and tools
         (is-adjacent-agent-send-message-tool
          (tool-runtime-get tools "send_message" agent))
         t)))

;;; ---------------------------------------------------------------------------
;;; Starting a continuable child
;;; ---------------------------------------------------------------------------

(defun %continuable-descriptor (spec agent-options request)
  "Snapshot the durable descriptor for a continuable child.

SPEC names the provider and label; AGENT-OPTIONS carries the resolved route whose
provider, model, and reasoning effort are recorded when present; REQUEST carries
the optional persona and tool filter."
  (snapshot-subagent-descriptor
   (append (list :mode :continuable
                 :provider (getf spec :provider)
                 :label (getf spec :label))
           (when (member :provider agent-options)
             (list :agent-provider (getf agent-options :provider)))
           (when (member :model agent-options)
             (list :agent-model (getf agent-options :model)))
           (when (member :reasoning-effort agent-options)
             (list :agent-reasoning-effort (getf agent-options :reasoning-effort)))
           (when (member :persona request)
             (list :persona (getf request :persona)))
           (when (member :agent-preset request)
             (list :agent-preset (getf request :agent-preset)))
           (when (member :tool-filter request)
             (list :tool-filter (getf request :tool-filter))))))

(defun subagent-continuation-start-continuable (manager spec)
  "Start one continuable background child and answer at initial inbox acceptance.

Every earlier failure releases any parent hold and rolls back the Activation
without returning either id.  Answers `(:CHILD-ID … :MESSAGE-ID …)'."
  (let* ((request (getf spec :request))
         (parent (getf request :parent))
         (signal (getf spec :signal))
         (activations (%manager-activations manager)))
    (assert-admitting activations parent)
    (let ((persistence (require-persistence manager)))
      (assert-subagent-max-depth (getf request :max-depth))
      (let ((child-id (or (getf spec :child-id) (random-uuid))))
        (assert-child-id-available activations child-id)
        (let* ((child-depth (resolve-child-depth parent (getf request :max-depth)))
               ;; Snapshot before any wait: invalid descriptor JSON rejects the
               ;; call before a child exists, and the detached value is what
               ;; reaches the log.
               (agent-options (resolve-child-agent-options
                               parent (getf request :agent-options) child-depth))
               (descriptor (%continuable-descriptor spec agent-options request))
               ;; Capture before any wait: a later parent switch belongs to the
               ;; parent's future, not to this child.
               (delegated-policies
                 (capture-delegated-policy-overrides
                  parent (subagent-continuation-manager-services manager))))
          ;; An idle continuation-managed parent must not settle while a caller
          ;; is still creating its child.
          (let ((release-hold (hold-ownership activations parent child-id)))
            (unwind-protect
                 (let* ((prepared
                         (funcall (getf (subagent-continuation-manager-host manager)
                                        :prepare-continuable)
                                  (getf spec :provider)
                                  (list :session-id child-id
                                        :parent parent
                                        :signal signal)))
                        (seed (getf prepared :seed)))
                   (%throw-if-aborted signal)
                   (assert-admitting activations parent)
                   (let ((inherited-event-count (if seed (length seed) 0)))
                     (list
                      :child-id child-id
                      :message-id
                      (child-lock-run (continuable-activation-registry-locks activations)
                                      child-id
                        (lambda ()
                          (%throw-if-aborted signal)
                          (assert-admitting activations parent)
                          (assert-child-id-available activations child-id)
                          (when (member :child-id spec)
                            (let ((persisted (session-persistence-stat
                                              persistence child-id :signal signal)))
                              (%throw-if-aborted signal)
                              (assert-admitting activations parent)
                              (assert-child-id-available activations child-id)
                              (when persisted
                                (error 'duplicate-child-error
                                       :message (format nil
                                                        "subagent \"~a\" already exists"
                                                        child-id)))))
                          (let* ((activation
                                  (materialize
                                   activations
                                   (list :child-id child-id
                                         :provider (getf spec :provider)
                                         :parent parent
                                         :create (append
                                                  (list :meta (child-session-meta
                                                               parent child-depth
                                                               (and seed t)
                                                               (getf request :agent-preset)
                                                               (child-directory
                                                                parent (getf request :cwd)
                                                                (subagent-services-working-directory
                                                                 (subagent-continuation-manager-services manager)))
                                                               (subagent-services-agent-presets
                                                                (subagent-continuation-manager-services manager)))
                                                        :inherited-event-count inherited-event-count
                                                        :delegated-policies delegated-policies
                                                        :descriptor descriptor)
                                                  (when seed (list :seed seed)))
                                         :agent-options agent-options
                                         :composition (make-child-composition
                                                       :persona (getf request :persona)
                                                       :tool-filter (getf request :tool-filter)
                                                       :agent-preset (getf request :agent-preset))
                                         :signal signal)))
                                 (child (activation-agent activation))
                                 (child-header (session-header (agent-session child)))
                                 (prompt (if (%adjacent-send-message-tool-p manager child)
                                             (with-continuable-return-guidance
                                              (agent-id parent) (getf request :prompt))
                                             (getf request :prompt))))
                            (submit-materialized
                             manager activation prompt
                             (list :source (list :kind :user)
                                   :signal signal
                                   :delivery :queue)
                             parent
                             (lambda ()
                               (establish-catalog-child
                                (agent-session parent) child-header descriptor)))))))))
              (funcall release-hold))))))))

;;; ---------------------------------------------------------------------------
;;; Message routing
;;; ---------------------------------------------------------------------------

(defun subagent-continuation-send-message (manager sender target-id content options)
  "Deliver one model-authored message to a direct continuable child or the sender's parent.

A missing direct child cold-resumes through the ordinary continuation lifecycle.
Answers the accepted message's inbox id."
  (let* ((activations (%manager-activations manager))
         (agents (registry-agents activations)))
    (unless (eq (and agents (agent-registry-get agents (agent-id sender))) sender)
      (error 'unauthorized-error
             :message "message delivery requires the exact live sender agent"))
    (assert-admitting activations sender)
    (let ((sender-activation (registry-get activations (agent-id sender))))
      (when (and sender-activation
                 (eq (activation-agent sender-activation) sender)
                 (equal (activation-parent-session sender-activation) target-id))
        (%throw-if-aborted (getf options :signal))
        (return-from subagent-continuation-send-message
          (subagent-continuation-send-to-parent manager sender-activation sender content)))
      (when (equal (session-header-parent-session
                    (session-header (agent-session sender)))
                   target-id)
        (error 'unauthorized-error
               :message (format nil
                                "agent \"~a\" is not a resident continuable child and cannot send to parent \"~a\""
                                (agent-id sender) target-id)))
      (deliver-to-child manager sender target-id content
                        (list :signal (getf options :signal) :delivery :steer)))))

(defun subagent-continuation-queue-prompt (manager parent child-id content source signal)
  "Queue one human-authored prompt as a distinct child turn, answering its id."
  (deliver-to-child manager parent child-id content
                    (list :source source :signal signal :delivery :queue)))

(defun subagent-continuation-steer-prompt (manager parent child-id content source signal)
  "Steer one host-authored prompt at the nearest child step, answering its id."
  (deliver-to-child manager parent child-id content
                    (list :source source :signal signal :delivery :steer)))

(defun deliver-to-child (manager parent child-id content options)
  "Route one parent-originated delivery through residency and cold resume."
  (let* ((activations (%manager-activations manager))
         (release-hold (progn (assert-admitting activations parent)
                              (hold-ownership activations parent child-id))))
    (unwind-protect
         (deliver-followup manager parent child-id content options)
      (funcall release-hold))))

(defun deliver-followup (manager parent child-id content options)
  "The delivery loop behind DELIVER-TO-CHILD, run under the parent hold."
  (let ((activations (%manager-activations manager))
        (signal (getf options :signal)))
    (loop
      (let ((live
              (child-lock-run (continuable-activation-registry-locks activations)
                              child-id
                (lambda ()
                  (let ((activation (registry-get activations child-id)))
                    (cond
                      ((null activation)
                       (subagent-continuation-cold-resume
                        manager parent child-id content options))
                      ;; A delivery that lost the disposal cutoff retries once
                      ;; the close transaction has settled.
                      ((activation-closing-p activation) nil)
                      (t
                       (if (and (content-has-image content)
                                (progn
                                  (assert-image-capable manager
                                                        (activation-agent activation)
                                                        signal)
                                  (activation-closing-p activation)))
                           ;; The image check lost the disposal cutoff; the loop
                           ;; retries once the close transaction has settled.
                           nil
                           (%manager-submit-admitted
                            manager activation content options parent)))))))))
        (when live
          (return live))
        (assert-admitting activations parent)
        (%throw-if-aborted signal)))))

(defun subagent-continuation-send-to-parent (manager activation sender content)
  "Deliver one resident continuable child's message to its live direct parent."
  (when (activation-closing-p activation)
    (error 'activation-closing-error
           :message (format nil
                            "subagent \"~a\" activation is being disposed; the message was not delivered"
                            (agent-id sender))))
  (let* ((activations (%manager-activations manager))
         (agents (registry-agents activations))
         (parent (and agents
                      (agent-registry-get agents (activation-parent-session activation)))))
    (unless parent
      (error 'parent-unavailable-error
             :message "direct parent is not live; the message was not delivered"))
    (let ((message (create-agent-message sender content)))
      (send-agent-message manager parent message)
      (message-id message))))

(defun send-agent-message (manager parent message)
  "Send one Agent message while translating only the target's own rejection."
  (handler-case
      (send-waking (%manager-activations manager) parent message :steer)
    (error (condition)
      (error 'parent-unavailable-error
             :message "direct parent is not live; the message was not delivered"
             :cause condition))))

;;; ---------------------------------------------------------------------------
;;; Interrupt and draining
;;; ---------------------------------------------------------------------------

(defun subagent-continuation-interrupt (manager target-session-id authority)
  "Interrupt one live continuable child's current turn under AUTHORITY."
  (interrupt (%manager-activations manager) target-session-id authority)
  (values))

(defun subagent-continuation-drain (manager)
  "Close manager-wide admission and release every live Activation."
  (drain (%manager-activations manager))
  (values))

(defun subagent-continuation-drain-descendants (manager parents)
  "Stop only the continuable descendants of exact live host-owned PARENTS."
  (drain-descendants (%manager-activations manager) parents)
  (values))

(defun subagent-continuation-drain-children (manager parent child-ids)
  "Release selected resident direct children of one exact live PARENT."
  (drain-children (%manager-activations manager) parent child-ids)
  (values))

;;; ---------------------------------------------------------------------------
;;; Cold resume
;;; ---------------------------------------------------------------------------

(defun %descriptor-agent-options (descriptor)
  "The reconstruction options a persisted continuable DESCRIPTOR carries."
  (append (when (member :agent-provider descriptor)
            (list :provider (subagent-descriptor-agent-provider descriptor)))
          (when (member :agent-model descriptor)
            (list :model (subagent-descriptor-agent-model descriptor)))
          (when (member :agent-reasoning-effort descriptor)
            (list :reasoning-effort
                  ;; `ReasoningEffortId(…)' is a brand, so it is the identity.
                  (subagent-descriptor-agent-reasoning-effort descriptor)))))

(defun subagent-continuation-cold-resume (manager parent child-id content options)
  "Cold-resume a persisted child and submit the waiting turn.

The descriptor supplies every reconstruction input; no subagent provider is
dispatched."
  (let* ((signal (getf options :signal))
         (query (require-session-query manager))
         (activations (%manager-activations manager))
         (observation
           (handler-case (session-query-observe-session query child-id signal)
             (error (condition)
               (%throw-if-aborted signal)
               (error 'not-resumable-error
                      :message (format nil "subagent \"~a\" is unavailable" child-id)
                      :cause condition)))))
    (unwind-protect
         (progn
           (assert-admitting activations parent)
           (authorize-lineage activations parent child-id
                              (session-header-parent-session
                               (getf observation :header)))
           (let ((descriptor
                   (fold-subagent-descriptor
                    (nthcdr (getf observation :inherited-event-count)
                            (getf observation :events)))))
             (unless (and descriptor
                          (eq (subagent-descriptor-mode descriptor) :continuable))
               (error 'not-resumable-error
                      :message (format nil
                                       "subagent \"~a\" has no supported continuation state and cannot be resumed; choose a different target"
                                       child-id)))
             (let ((activation
                     (handler-case
                         (materialize
                          activations
                          (list :child-id child-id
                                :provider (subagent-descriptor-provider descriptor)
                                :parent parent
                                :agent-options (%descriptor-agent-options descriptor)
                                :composition (make-child-composition
                                              :persona (subagent-descriptor-persona descriptor)
                                              :tool-filter (subagent-descriptor-tool-filter descriptor)
                                              ;; Cold resume reapplies the preset the child was
                                              ;; started with; a descriptor that never recorded
                                              ;; one inherits from the parent as before.
                                              :agent-preset (subagent-descriptor-agent-preset descriptor))
                                :signal signal))
                       (error (condition)
                         (%throw-if-aborted signal)
                         (if (typep condition 'subagent-error)
                             (error condition)
                             (error 'not-resumable-error
                                    :message (format nil "subagent \"~a\" is unavailable"
                                                     child-id)
                                    :cause condition))))))
               (submit-materialized manager activation content options parent))))
      (let ((close (getf observation :close)))
        (when close (funcall close))))))

;;; ---------------------------------------------------------------------------
;;; Admission
;;; ---------------------------------------------------------------------------

(defun submit-materialized (manager activation content options parent &optional commit)
  "Admit a materialized child, commit its creation fact, and release it on failure."
  (handler-case
      (progn
        (when (content-has-image content)
          (assert-image-capable manager (activation-agent activation)
                                (getf options :signal))
          (when (activation-closing-p activation)
            (error 'activation-closing-error
                   :message (format nil "subagent \"~a\" is closing"
                                    (activation-child-id activation)))))
        (let ((message-id (%manager-submit-admitted manager activation content options parent)))
          (when commit (funcall commit))
          message-id))
    (error (condition)
      ;; The epoch was marked announced before the delivery so a child that settled
      ;; inside it would still be announced; this rollback is the other side of
      ;; that.  The original leaves `announced' false on its own failure path, so
      ;; the disposal below raises no settlement notice for a message that never
      ;; arrived.
      (set-activation-announced (%manager-activations manager) activation nil)
      (handler-case
          (let ((failure (%completion-error
                          (dispose-activation (%manager-activations manager) activation))))
            (when failure
              (host:logger-warn
               (host:context-logger (%manager-ctx manager)) "~a"
               (format nil
                       "subagent continuation: disposal after admission or catalog append failure also failed: ~a"
                       (render-thrown failure)))))
        (error (cleanup)
          (host:logger-warn
           (host:context-logger (%manager-ctx manager)) "~a"
           (format nil
                   "subagent continuation: disposal after admission or catalog append failure also failed: ~a"
                   (render-thrown cleanup)))))
      (error condition))))

(defun %manager-submit-admitted (manager activation content options parent)
  "Build and submit one message across the final synchronous admission cutoff."
  (let ((message (if (member :source options)
                     (create-user-message content (getf options :source))
                     (create-agent-message parent content))))
    (submit-admitted (%manager-activations manager) activation message
                     (getf options :delivery) parent (getf options :signal))))

(defun assert-image-capable (manager agent signal)
  "Refuse image content for a child whose fixed model accepts text only."
  (let* ((options (agent-options agent))
         (provider (getf options :provider))
         (model (getf options :model)))
    (when (and provider model)
      ;; Without an LLM registry, delivery defers to projection.
      (when (manager-service manager :llm)
        (let* ((info (llm-resolve-model-info (host:context-root (%manager-ctx manager))
                                             provider model signal))
               (modalities (getf info :input-modalities)))
          ;; The LLM seam's modalities are keywords (`#(:text :image)'), so this is
          ;; a FIND over a vector, not a MEMBER over wire strings.
          (when (and modalities
                     (not (find :image modalities)))
            (error 'model-does-not-support-images-error
                   :message (format nil "Model \"~a\" does not support image input." model))))))))
