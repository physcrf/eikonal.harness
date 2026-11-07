;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose whole
;;;; runtime content is `src/index.ts'.  The three type-only imports —
;;;; `@deepseek-ai/dsh-llm' (for the `MessageSourceMap' augmentation),
;;;; `@deepseek-ai/dsh-scope' and `@deepseek-ai/schemastery' — contribute no
;;;; value here: the scope vocabulary is imported from the ported package, and
;;;; the invocation-source shape is a plain plist, so nothing declares it.
;;;;
;;;; EIKONAL.HARNESS.CORE.SCOPE is imported from rather than used: this module consumes the
;;;; two registries that package established — the insertion-ordered named table
;;;; and the scoped layer store — and `use' would adopt its whole context
;;;; vocabulary.  CORDIS stays qualified at each site, as the sibling service
;;;; packages keep it, so the framework's shadowed `provide' never reaches this
;;;; namespace.

(defpackage #:eikonal.harness.skill.skill
  (:use #:cl)
  (:import-from #:eikonal.harness.core.scope
                #:make-named-entries
                #:named-entries-insert
                #:named-entries-get
                #:named-entries-values
                #:named-entries-empty-p
                #:make-scoped-layers
                #:scoped-layers-global
                #:scoped-layers-peek
                #:scoped-layers-chain-layers
                #:scoped-layers-effect
                #:layer-empty-p
                #:scope-of
                #:scope-chain-of)
  (:import-from #:eikonal.harness.util.json
                #:json-stringify)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-aborted-p
                #:abort-signal-reason
                #:abort-signal-abort)
  (:export
   ;; configuration and rank
   #:+bundled-skill-rank+
   #:+skills-service-name+

   ;; name grammar and invocation policy
   #:skill-name-p
   #:skill-model-invocable-p
   #:skill-user-invocable-p
   #:skill-invocation-policy
   #:make-skill-invocation-policy
   #:skill-invocation-policy-p
   #:skill-invocation-policy-model-invocable
   #:skill-invocation-policy-user-invocable

   ;; resource base
   #:skill-resource-base
   #:skill-resource-base-p
   #:skill-resource-base-kind
   #:skill-resource-base-path
   #:skill-resource-base-url
   #:skill-resource-base-description
   #:make-skill-directory-base
   #:make-skill-url-base
   #:make-skill-opaque-base

   ;; summaries, candidates and definitions
   #:skill-summary
   #:make-skill-summary
   #:skill-summary-p
   #:skill-summary-name
   #:skill-summary-description
   #:skill-summary-when-to-use
   #:skill-summary-invocation
   #:skill-summary-source
   #:skill-summary-provider
   #:skill-summary-resource-base
   #:skill-summary-path
   #:skill-candidate
   #:make-skill-candidate
   #:skill-candidate-p
   #:skill-candidate-rank
   #:skill-candidate-locator
   #:skill-candidate-metadata
   #:skill-definition
   #:make-skill-definition
   #:skill-definition-p
   #:skill-definition-content
   #:skill-definition-metadata

   ;; the provider protocol
   #:skill-provider
   #:skill-provider-name
   #:skill-provider-list
   #:skill-provider-get
   #:skill-provider-control
   #:make-skill-provider-control
   #:skill-provider-control-signal
   #:skill-provider-control-invalidate
   #:skill-provider-observation
   #:make-skill-provider-observation
   #:skill-provider-observation-p
   #:skill-provider-observation-candidates
   #:skill-provider-observation-complete
   #:skill-catalog-snapshot
   #:skill-catalog-snapshot-p
   #:skill-catalog-snapshot-skills
   #:skill-catalog-snapshot-complete

   ;; rendering and the invocation source
   #:render-skill-content
   #:escape-text
   #:skill-invocation-source
   #:skill-invocation-source-p

   ;; the registry
   #:skill-registry
   #:skill-registry-list
   #:skill-registry-snapshot
   #:skill-registry-get
   #:skill-registry-register-provider
   #:skill-registry-register

   ;; conditions
   #:skill-error
   #:skill-error-code
   #:skill-provider-already-registered-error
   #:skill-provider-already-registered-error-name
   #:skill-provider-already-registered-error-scoped-p
   #:skill-provider-name-reserved-error
   #:skill-provider-name-reserved-error-name
   #:skill-provider-disposed-error
   #:skill-provider-disposed-error-name
   #:skill-config-error
   #:skill-config-error-name
   #:skill-config-error-minimum
   #:skill-config-error-value
   #:skill-provider-output-error
   #:skill-provider-output-error-message
   #:skill-provider-candidate-error
   #:skill-provider-candidate-error-message
   #:skill-registration-error
   #:skill-registration-error-message
   #:skill-definition-error
   #:skill-definition-error-message
   #:skill-thrown-error
   #:skill-thrown-error-message))
