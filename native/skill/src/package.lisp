;;;; package.lisp --- package definition for the native skill registry seam
;;;;
;;;; Port of EIKONAL.HARNESS.SKILL.SKILL.  The package is the native port's own,
;;;; and the native service protocol is USEd because SKILL-REGISTRY is a
;;;; DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE are specializations.
;;;;
;;;; The vocabulary is imported, not copied
;;;;   A skill summary, candidate, and definition are structures, and a provider
;;;;   control, observation, and catalog snapshot are structures too.  A structure
;;;;   has one runtime class, so copying the definitions here would make a native
;;;;   provider's candidate a different type from the one the legacy registry
;;;;   reads: a legacy providers' observation would fail the native predicates and
;;;;   a native candidate would fail the legacy accessors.  The whole vocabulary is
;;;;   therefore imported from the legacy package and re-exported below, so both
;;;;   spellings name one object.  The provider protocol and the rendering helpers
;;;;   are plain code and are copied into INDEX.LISP.
;;;;
;;;; +SKILLS-SERVICE-NAME+ and +BUNDLED-SKILL-RANK+ are imported, not redefined
;;;;   The first is the key a consumer resolves the seam by; the adapter's
;;;;   `:provide' alist maps the native service onto this exact symbol.  The second
;;;;   is a precedence constant the native filesystem provider shares with the
;;;;   legacy providers.  Two packages spelling either name would intern two
;;;;   different symbols, which is the one thing a transition cannot survive.
;;;;
;;;; The refusal family is imported, not re-authored
;;;;   A legacy provider still signals the legacy conditions, and a native consumer
;;;;   catches them with the names this package exports.  Two packages spelling the
;;;;   same condition would be two classes, and no handler would catch the other.
;;;;
;;;; The framework is not referenced at all: the seam reads the logger and the
;;;; `skills/change' event bus from the context it was constructed with, and its
;;;; registrations take the caller's context explicitly.

(defpackage #:eikonal.harness.native.skill
  (:use #:cl #:eikonal.harness.native.service)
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
  ;; The vocabulary and the refusals are shared with the legacy package.  The
  ;; structures have one runtime class each; the conditions have one class each.
  (:import-from #:eikonal.harness.skill.skill
                ;; configuration and rank
                #:+bundled-skill-rank+
                #:+skills-service-name+

                ;; name grammar and invocation policy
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
                ;; The inherited summary slots of a definition also get
                ;; definition-prefixed readers in the source port; the service
                ;; body reads them, so they travel with the shared structure.
                #:skill-definition-name
                #:skill-definition-description
                #:skill-definition-when-to-use
                #:skill-definition-invocation
                #:skill-definition-source
                #:skill-definition-provider
                #:skill-definition-resource-base
                #:skill-definition-path
                #:skill-definition-content
                #:skill-definition-metadata

                ;; the provider lifecycle and observation records
                #:skill-provider-control
                #:make-skill-provider-control
                #:skill-provider-control-signal
                #:skill-provider-control-invalidate
                #:skill-provider-observation
                #:make-skill-provider-observation
                #:skill-provider-observation-p
                #:skill-provider-observation-candidates
                #:skill-provider-observation-complete

                ;; one catalog observation
                #:skill-catalog-snapshot
                #:skill-catalog-snapshot-p
                #:skill-catalog-snapshot-skills
                #:skill-catalog-snapshot-complete
                ;; the package-private constructor, shared so both registries
                ;; answer the one snapshot structure a consumer reads
                #:%make-skill-catalog-snapshot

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
                #:skill-thrown-error-message)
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
   #:skill-registry-disposers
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
