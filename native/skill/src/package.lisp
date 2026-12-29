;;;; package.lisp --- package definition for the native skill registry seam
;;;;
;;;; The one package of the skill registry seam.  The native service protocol is
;;;; USEd because SKILL-REGISTRY is a DEFINE-SERVICE class whose ACTIVATE and
;;;; DEACTIVATE are specializations.
;;;;
;;;; Everything the module publishes is defined here: the name grammar, the
;;;; invocation policy, the resource base, the summary/candidate/definition
;;;; structures, the provider control/observation/catalog records, the provider
;;;; protocol, the rendering helpers, the registry, and the whole refusal family.
;;;; No other skill package is named.
;;;;
;;;; The framework is not referenced at all: the seam reads the logger and the
;;;; `skills/change' event bus from the context it was constructed with, and its
;;;; registrations take the caller's context explicitly.

(defpackage #:eikonal.harness.native.skill
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig)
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

   ;; the native service and its constructor arguments
   #:skill-registry
   #:make-skill-registry
   #:skill-registry-context
   #:skill-registry-configuration
   #:skill-registry-config
   #:make-skill-registry-config
   #:skill-registry-config-collect-cache-max-entries
   #:skill-registry-list
   #:skill-registry-snapshot
   #:skill-registry-get
   #:skill-registry-register-provider
   #:skill-registry-register

   ;; conditions, re-exported so one handler catches both spellings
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
