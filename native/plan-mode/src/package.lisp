;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with three
;;;; source files: `index.ts' carries the projection, the controller service, and
;;;; the exit tool; `types.ts' the pure plan-domain types; `client.ts' a pure
;;;; re-export of `types.ts'.  A Common Lisp package has no subpath exports, so
;;;; everything the module publishes is exported from here.  `invariant.ts' is
;;;; not ported, as every `invariant.ts' in this repository is not.
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix: the projection registry lends the definition builder, the
;;;; registration call, and the state reader; the prompt registry the section
;;;; registration and the centrally allocated placement; the tool registry the
;;;; definition builder, the registration call, and the service name; the agent
;;;; seam the live agent and its session; the session seam the log writer and the
;;;; two event readers the fold uses; the llm seam the message builder; and the
;;;; json seam the field reader the tool body uses.
;;;;
;;;; The native service protocol is USEd because PLAN-MODE-CONTROLLER is a
;;;; DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE are specializations.
;;;; CORDIS stays qualified at the listener and logger sites, as the sibling
;;;; native packages keep it.

(defpackage #:eikonal.harness.native.plan-mode
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
                #:schema-boolean
                #:schema-const
                #:schema-object
                #:schema-string
                #:schema-union)
  (:import-from #:eikonal.harness.util.json
                #:json-null-p
                #:json-object-field)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message)
  (:import-from #:eikonal.harness.native.session
                #:event-data
                #:event-type
                #:session-append)
  (:import-from #:eikonal.harness.native.agent
                #:agent-inject
                #:agent-registry-turn-boundary-of
                #:agent-session)
  (:import-from #:eikonal.harness.native.tools
                #:define-tool
                #:execution-agent
                #:tool-runtime-register)
  (:import-from #:eikonal.harness.native.system-prompt
                #:system-prompt-get-section-order
                #:system-prompt-section)
  (:import-from #:eikonal.harness.native.session-projection
                #:make-projection-definition
                #:projection-handle-dispose
                #:session-projection-registry-register
                #:session-projection-registry-state-of)
  (:export
   ;; the service name and the model-facing tool name
   #:+plan-mode-service-name+
   #:+exit-plan-mode-name+
   #:+plan-policy-section-name+

   ;; index.ts --- the projection
   #:+plan-projection-definition+
   #:+plan-state-schema+
   #:+plan-view-schema+

   ;; index.ts --- the deployment guidance validator
   #:resolve-config

   ;; index.ts --- the controller service, its constructor, and its constructor
   ;; arguments
   #:plan-mode-controller
   #:make-plan-mode-controller
   #:plan-mode-controller-context
   #:plan-mode-controller-tools
   #:plan-mode-controller-prompts
   #:plan-mode-controller-projections
   #:plan-mode-controller-agents
   #:plan-mode-controller-configuration
   #:plan-mode-controller-disposers
   #:plan-mode-controller-section
   #:plan-mode-controller-get
   #:plan-mode-controller-set

   ;; index.ts --- the exit tool's pure helpers
   #:first-heading
   #:+exit-plan-mode-output-schema+

   ;; the refusals this module authors itself
   #:plan-mode-error
   #:plan-mode-error-code
   #:plan-mode-config-string-error
   #:plan-mode-config-blank-error
   #:plan-mode-config-unknown-key-error
   #:plan-mode-config-unknown-key-error-keys
   #:plan-mode-projection-missing-error
   #:plan-mode-projection-missing-error-projection
   #:exit-plan-mode-agent-required-error
   #:exit-plan-mode-inactive-error
   #:exit-plan-mode-plan-shape-error
   #:plan-review-unavailable-error))
