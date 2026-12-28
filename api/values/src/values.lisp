;;;; values.lisp --- the value accessors a host keeps in hand (RH2.4).
;;;;
;;;; These are not entry points: they read or pass values the host already holds
;;;; (an agent's session, a context lookup, a service name).  Keeping them in
;;;; their own system lets eikonal.harness.api stay the entry surface while a host
;;;; still has a supported way to inspect what an entry answered.

(in-package #:eikonal.harness.api.values)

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

(defun compaction-engine-compact-now (&rest arguments)
  (apply #'eikonal.harness.native.compaction:compaction-engine-compact-now
         arguments))

(defun compaction-result-shadowed-seqs (&rest arguments)
  (apply #'eikonal.harness.native.compaction:compaction-result-shadowed-seqs
         arguments))

(defun compaction-result-shadowed-token-count (&rest arguments)
  (apply #'eikonal.harness.native.compaction:compaction-result-shadowed-token-count
         arguments))


(defun tool-set-definitions (set)
  "The tool definitions RESOLVED by TOOL-RUNTIME-RESOLVE, as a list."
  (eikonal.harness.native.tools::resolved-tool-set-definitions set))
