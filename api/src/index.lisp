;;;; index.lisp --- the seven-entry embedding API (RH1.2 first slice)

(in-package #:eikonal.harness.api)

(defun open-session (ctx config cwd &key preset)
  "Create one agent/session under CTX for CONFIG and answer (VALUES AGENT ID DISPOSE)."
  (eikonal.harness.boot.turn:create-agent ctx config cwd nil :preset preset))

(declaim (ftype (function (t t
                           &key (:max-steps t) (:max-wall-ms t)
                                (:max-tokens t) (:max-cost t) (:prices t)
                                (:checkpoint t) (:recovery-policy t))
                          (values t t t))
                run-turn))

(defun run-turn (agent prompt &key max-steps max-wall-ms max-tokens
                                max-cost prices checkpoint recovery-policy)
  "Drive one synchronous turn with explicit keywords (no &REST pass-through).

The explicit lambda list is what makes the FTYPE above checkable: a misspelled
keyword is a compile-time warning at the caller, not a silently ignored argument
the old APPLY shape would have passed through."
  (eikonal.harness.boot.turn:run-turn
   agent prompt
   :max-steps max-steps
   :max-wall-ms max-wall-ms
   :max-tokens max-tokens
   :max-cost max-cost
   :prices prices
   :checkpoint checkpoint
   :recovery-policy recovery-policy))

(defun register-tool (runtime ctx tool)
  "Register TOOL in RUNTIME for CTX."
  (eikonal.harness.native.tools:tool-runtime-register runtime ctx tool))

(defun on-event (ctx name listener &key prepend global)
  "Subscribe LISTENER to the event NAME on CTX's host event bus.

PREPEND/GLOBAL have the same meaning as the host's CONTEXT-ON."
  (eikonal.harness.native.host:context-on ctx name listener
                                          :prepend prepend :global global))

(defun set-approval-policy (session policy)
  "Set SESSION's approval policy (:always/:never/:on-write/…, see the approval vocabulary)."
  (eikonal.harness.native.user-approval:set-approval-policy session policy))

(defun flush-session-store (store session)
  "Flush SESSION through STORE; answers whether a persistence listener took part."
  (eikonal.harness.native.session:session-store-flush store session))

;;; Approved-but-misnamed entries kept for the editor's existing calls.  The
;;; names say something they do not do (APPROVE does not decide a pending
;;; request; CHECKPOINT does not mark a checkpoint), so new code uses the two
;;; functions above and these will be removed once the editor migrates.

(defun approve (session policy)
  "Deprecated alias for SET-APPROVAL-POLICY; APPROVE does not answer a request."
  (set-approval-policy session policy))

(defun checkpoint (store session)
  "Deprecated alias for FLUSH-SESSION-STORE; CHECKPOINT does not mark a point."
  (flush-session-store store session))

(defmacro define-context-provider (name &rest arguments)
  "Register an editor context provider (see EIKONAL.HARNESS.NATIVE.CONTEXT-PROVIDER)."
  `(eikonal.harness.native.context-provider:define-context-provider
       ,name ,@arguments))


;;; ---------------------------------------------------------------------------
;;; Values a host keeps in hand (not entry points)
;;; ---------------------------------------------------------------------------

(defun agent-ctx (agent)
  (eikonal.harness.native.agent:agent-ctx agent))

(defun agent-session (agent)
  (eikonal.harness.native.agent:agent-session agent))

(defun event-type (event)
  (eikonal.harness.native.session:event-type event))

(defun event-data (event)
  (eikonal.harness.native.session:event-data event))

(defun event-time (event)
  (eikonal.harness.native.session:event-time event))

(defun session-events (session &rest arguments)
  (apply #'eikonal.harness.native.session:session-events session arguments))

(defun context-get (context name &rest arguments)
  (apply #'eikonal.harness.native.host:context-get context name arguments))

(defun context-root (context)
  (eikonal.harness.native.host:context-root context))

(defun execution-agent (execution)
  (eikonal.harness.native.tools:execution-agent execution))

(defun execution-name (execution)
  (eikonal.harness.native.tools:execution-name execution))

(defun execution-arguments (execution)
  (eikonal.harness.native.tools:execution-arguments execution))

(defun execution-call-id (execution)
  (eikonal.harness.native.tools:execution-call-id execution))


(defun session-id (session)
  (eikonal.harness.native.session:session-id session))

(defun session-derive-messages (session)
  (eikonal.harness.native.session:session-derive-messages session))

(defun session-header (session)
  (eikonal.harness.native.session:session-header session))

(defun session-header-agent-preset (session)
  (eikonal.harness.native.session:session-header-agent-preset session))

(defun session-append (session type-or-event &rest arguments)
  (apply #'eikonal.harness.native.session:session-append
         session type-or-event arguments))

(defun host-tree-p (value)
  (eikonal.harness.native.host:host-tree-p value))

(defun context-fiber (context)
  (eikonal.harness.native.host:context-fiber context))

(defun fiber-parent (fiber)
  (eikonal.harness.native.host:fiber-parent fiber))


(defun system-prompt-section (registry ctx section)
  (eikonal.harness.native.system-prompt:system-prompt-section
   registry ctx section))

(defun system-prompt-get-section-order (registry name)
  (eikonal.harness.native.system-prompt:system-prompt-get-section-order
   registry name))

(defun system-prompt-assemble (registry &rest arguments)
  (apply #'eikonal.harness.native.system-prompt:system-prompt-assemble
         registry arguments))

(defun tool-runtime-resolve (runtime name &rest arguments)
  (apply #'eikonal.harness.native.tools:tool-runtime-resolve
         runtime name arguments))

(defun tool-runtime-restrict (runtime names &rest arguments)
  (apply #'eikonal.harness.native.tools:tool-runtime-restrict
         runtime names arguments))


(defun goal-service-get (&rest arguments)
  (apply #'eikonal.harness.native.goal:goal-service-get arguments))

(defun goal-service-create (&rest arguments)
  (apply #'eikonal.harness.native.goal:goal-service-create arguments))

(defun goal-service-clear (&rest arguments)
  (apply #'eikonal.harness.native.goal:goal-service-clear arguments))

(defun goal-service-pause (&rest arguments)
  (apply #'eikonal.harness.native.goal:goal-service-pause arguments))

(defun goal-service-resume (&rest arguments)
  (apply #'eikonal.harness.native.goal:goal-service-resume arguments))

(defun goal-service-edit (&rest arguments)
  (apply #'eikonal.harness.native.goal:goal-service-edit arguments))

(defun permission-preset-service-current (&rest arguments)
  (apply #'eikonal.harness.native.permission-presets:permission-preset-service-current
         arguments))

(defun permission-preset-service-set (&rest arguments)
  (apply #'eikonal.harness.native.permission-presets:permission-preset-service-set
         arguments))

(defun plan-mode-controller-get (&rest arguments)
  (apply #'eikonal.harness.native.plan-mode:plan-mode-controller-get arguments))

(defun plan-mode-controller-set (&rest arguments)
  (apply #'eikonal.harness.native.plan-mode:plan-mode-controller-set arguments))


(defun context-service (context name &rest arguments)
  (apply #'eikonal.harness.native.host:context-service context name arguments))

(defun context-sections (ctx &rest arguments)
  (apply #'eikonal.harness.native.context-provider:context-sections ctx arguments))

(defun context-prompt (sections &rest arguments)
  (apply #'eikonal.harness.native.context-provider:context-prompt sections arguments))

(defun execution-signal (execution)
  (eikonal.harness.native.tools:execution-signal execution))


(defun agent-cancel (&rest arguments)
  (apply #'eikonal.harness.native.agent:agent-cancel arguments))

(defun agent-id (&rest arguments)
  (apply #'eikonal.harness.native.agent:agent-id arguments))

(defun agent-when-idle (&rest arguments)
  (apply #'eikonal.harness.native.agent:agent-when-idle arguments))

(defun agent-preset-registry-generation-for (&rest arguments)
  (apply #'eikonal.harness.native.agent-preset-registry:agent-preset-registry-generation-for
         arguments))

(defun generation-mount (&rest arguments)
  (apply #'eikonal.harness.native.agent-preset-registry:generation-mount arguments))

(defun preset-mount-tree (&rest arguments)
  (apply #'eikonal.harness.native.agent-preset-registry:preset-mount-tree arguments))

(defun entry-options (&rest arguments)
  (apply #'eikonal.harness.native.host:entry-options arguments))

(defun entry-service (&rest arguments)
  (apply #'eikonal.harness.native.host:entry-service arguments))

(defun tree-entries (&rest arguments)
  (apply #'eikonal.harness.native.host:tree-entries arguments))

(defun tree-host (&rest arguments)
  (apply #'eikonal.harness.native.host:tree-host arguments))

(defun content-block-id (&rest arguments)
  (apply #'eikonal.harness.native.llm:content-block-id arguments))

(defun last-assistant-stream-chunk (&rest arguments)
  (apply #'eikonal.harness.native.llm:last-assistant-stream-chunk arguments))

(defun catalog-model-id (&rest arguments)
  (apply #'eikonal.harness.native.llm-deepseek:catalog-model-id arguments))

(defun catalog-model-name (&rest arguments)
  (apply #'eikonal.harness.native.llm-deepseek:catalog-model-name arguments))

(defun sandbox-policy-resolve (&rest arguments)
  (apply #'eikonal.harness.native.sandbox-policy:sandbox-policy-resolve arguments))

(defun session-projection-registry-state-of (&rest arguments)
  (apply #'eikonal.harness.native.session-projection:session-projection-registry-state-of
         arguments))

(defun subagent-runtime-start (&rest arguments)
  (apply #'eikonal.harness.native.subagent:subagent-runtime-start arguments))

(defun derive-turn-token-usage (&rest arguments)
  (apply #'eikonal.harness.native.token-meter:derive-turn-token-usage arguments))

(defun retry-approval (&rest arguments)
  (apply #'eikonal.harness.native.tools:retry-approval arguments))

(defun settle-foreground-run (&rest arguments)
  (apply #'eikonal.harness.native.tool-subagent:settle-foreground-run arguments))


(defun tool-set-definitions (set)
  "The tool definitions RESOLVED by TOOL-RUNTIME-RESOLVE, as a list."
  (eikonal.harness.native.tools::resolved-tool-set-definitions set))
