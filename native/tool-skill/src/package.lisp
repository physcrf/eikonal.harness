;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose whole
;;;; runtime content is `src/index.ts'.  The three type-only imports —
;;;; `@deepseek-ai/dsh-agent' (for `Agent' and `PreStepDecision'),
;;;; `@deepseek-ai/dsh-llm' (for the `MessageSourceMap' augmentation) and
;;;; `@deepseek-ai/dsh-session' (for `SessionSeq' and `UserMessage') —
;;;; contribute no value here: the agent and session vocabularies are imported
;;;; from the ported packages, and the catalog's source shape is a plain plist,
;;;; so nothing declares it.
;;;;
;;;; Five neighbour vocabularies are imported rather than used, the way
;;;; EIKONAL.HARNESS.CORE.AGENT imports what it reads: this module consumes the tool
;;;; registry, the live agent, the session log and its surface, the message
;;;; constructors, and the skill registry, and `use' would adopt the whole of
;;;; each.  CORDIS stays qualified at each listener site, as the sibling native
;;;; packages keep it, and the native service protocol is USEd because this
;;;; module defines one service whose ACTIVATE/DEACTIVATE are specializations.

(defpackage #:eikonal.harness.native.tool-skill
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:schema-default
    #:schema-number
    #:schema-object
    #:schema-validate
    #:validation-error)
  (:import-from #:eikonal.harness.native.skill
                #:+skills-service-name+
                #:skill-name-p
                #:skill-model-invocable-p
                #:skill-user-invocable-p
                #:skill-summary-name
                #:skill-summary-description
                #:skill-summary-provider
                #:skill-summary-resource-base
                #:skill-resource-base-kind
                #:skill-resource-base-path
                #:skill-resource-base-url
                #:skill-resource-base-description
                #:skill-definition-content
                #:skill-catalog-snapshot-skills
                #:skill-catalog-snapshot-complete
                #:skill-registry-list
                #:skill-registry-snapshot
                #:skill-registry-get
                #:skill-invocation-source
                #:render-skill-content
                #:escape-text
                #:make-skill-definition
                #:make-skill-directory-base
                #:make-skill-url-base
                #:make-skill-opaque-base)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-runtime-register
                #:tool-definition-plist
                #:tool-argument-raw
                #:tool-runtime-get)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent-session)
  (:import-from #:eikonal.harness.native.session
                #:session-at
                #:session-seq
                #:session-next-seq
                #:session-surface
                #:surface-manager-nodes
                #:event-type
                #:event-seq
                #:event-data
                #:session-header
                #:session-header-cwd
                #:event-message)
  (:import-from #:eikonal.harness.native.llm
                #:message-content
                #:create-user-message
                #:message-id
                #:message-source
                #:message-source-kind)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-stringify)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-reason)
  (:export
   ;; the module's names and the tool it publishes
   #:+tool-skill-name+
   #:+tool-skill-inject+
   #:+tool-name+
   #:register-tool-skill

   ;; configuration
   #:+config-schema+
   #:+default-catalog-description-max-length+
   #:validate-config
   #:resolve-tool-skill-config

   ;; the durable catalog vocabulary
   #:catalog-source-entries
   #:catalog-description
   #:digest-catalog-entries
   #:read-catalog-entries
   #:render-catalog-message
   #:render-catalog-update
   #:invoked-skill-names
   #:skill-gesture-name

   ;; the native service
   #:tool-skill-service #:make-tool-skill-service
   #:tool-skill-service-context #:tool-skill-service-services
   #:tool-skill-service-configuration #:tool-skill-service-disposers

   ;; conditions
   #:tool-skill-error
   #:tool-skill-error-code
   #:tool-skill-config-error
   #:tool-skill-config-error-name
   #:tool-skill-config-error-minimum
   #:tool-skill-config-error-value
   #:invalid-skill-argument-error
   #:invalid-skill-argument-error-name
   #:unknown-skill-error
   #:unknown-skill-error-name
   #:skill-not-model-invocable-error
   #:skill-not-model-invocable-error-name
   #:tool-skill-aborted-error
   #:tool-skill-aborted-error-reason
   #:catalog-seq-error
   #:catalog-seq-error-seq)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent
                #:execution-signal))
