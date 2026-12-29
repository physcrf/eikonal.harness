;;;; package.lisp --- package definition for the native system-prompt seam
;;;;
;;;; Port of EIKONAL.HARNESS.CORE.SYSTEM-PROMPT.  One package for the module,
;;;; because upstream is one npm package with one runtime entry point; the
;;;; invariant companion is a second entry point upstream and is not ported, so
;;;; there is no second package to make.
;;;;
;;;; The package is the native port's own, and the native service protocol is USEd
;;;; because SYSTEM-PROMPT is a DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE
;;;; are specializations.
;;;;
;;;; The service key, the centrally allocated names, the refusal family, and the
;;;; registration store are all owned here.  A consumer resolves the service by
;;;; +SYSTEM-PROMPT-SERVICE-NAME+; an agent preset shadows the deployment's persona
;;;; by naming the same +PERSONA-PREFIX-SECTION+/+PERSONA-SUFFIX-SECTION+; and a
;;;; deployment's tool order spells +TOOL-ORDER-REST+.  The refusal family is one
;;;; set of classes, so a handler catches the condition the registry signals.  The
;;;; prompt-layer struct is internal, since it is the aggregate a scope contributes
;;;; to rather than part of the module's published surface.
;;;;
;;;; HOST supplies the event bus
;;;;     `assemble' dispatches the `system-prompt/assemble' waterfall and the
;;;;     change notification through the context.  No service is ever resolved
;;;;     through a context lookup: the registry resolves no other service.

(defpackage #:eikonal.harness.native.system-prompt
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig)
  (:import-from #:host
                #:context-emit
                #:context-waterfall)
  (:import-from #:eikonal.harness.util.values
                #:snapshot-json-value)
  (:import-from #:eikonal.harness.core.scope
                #:layer-empty-p
                #:make-named-entries
                #:named-entries-insert
                #:named-entries-entries
                #:named-entries-empty-p
                #:make-anonymous-entries
                #:anonymous-entries-append
                #:anonymous-entries-values
                #:anonymous-entries-empty-p
                #:make-scoped-layers
                #:scoped-layers-global
                #:scoped-layers-chain-layers
                #:scoped-layers-merge
                #:scoped-layers-effect
                #:scope-target)
  (:export
   ;; the service name
   #:+system-prompt-service-name+

   ;; the registry
   #:system-prompt
   #:make-system-prompt
   #:system-prompt-service-context
   #:system-prompt-service-emit
   #:system-prompt-service-configuration
   #:system-prompt-config
   #:make-system-prompt-config
   #:system-prompt-config-include-harness-identity
   #:system-prompt-config-include-runtime-context
   #:system-prompt-config-persona-prefix
   #:system-prompt-config-persona-suffix
   #:system-prompt-config-tool-order
   #:system-prompt-section
   #:system-prompt-context
   #:system-prompt-suppress-runtime-context
   #:system-prompt-tools
   #:system-prompt-variable
   #:system-prompt-assemble
   #:system-prompt-get-section-order
   #:system-prompt-get-context-order

   ;; the centrally allocated names and the reserved order marker
   #:+persona-prefix-section+
   #:+persona-suffix-section+
   #:+tool-order-rest+

   ;; rendering
   #:render-prompt
   #:render-context-snapshot
   #:render-context-sections
   #:join-context-sections

   ;; the refusals this module re-exports, so one handler catches both spellings
   #:system-prompt-error
   #:system-prompt-error-code
   #:prompt-text-not-string-error
   #:prompt-text-not-string-error-kind
   #:prompt-text-not-string-error-name
   #:prompt-text-not-string-error-text
   #:prompt-reference-not-complete-error
   #:prompt-reference-not-complete-error-preview
   #:prompt-reference-not-complete-error-kind
   #:prompt-reference-not-complete-error-name
   #:prompt-reference-name-invalid-error
   #:prompt-reference-name-invalid-error-reference
   #:prompt-reference-name-invalid-error-kind
   #:prompt-reference-name-invalid-error-name
   #:unknown-prompt-variable-error
   #:unknown-prompt-variable-error-reference
   #:unknown-prompt-variable-error-kind
   #:unknown-prompt-variable-error-name
   #:unknown-prompt-variable-error-registered
   #:prompt-variable-without-value-error
   #:prompt-variable-without-value-error-reference
   #:prompt-variable-without-value-error-kind
   #:prompt-variable-without-value-error-name
   #:invalid-prompt-variable-name-error
   #:invalid-prompt-variable-name-error-name
   #:prompt-entry-order-not-finite-error
   #:prompt-entry-order-not-finite-error-role
   #:prompt-entry-order-not-finite-error-name
   #:multiple-complete-sections-error
   #:multiple-complete-sections-error-names
   #:tool-order-duplicate-error
   #:tool-order-duplicate-error-name
   #:tool-order-missing-rest-error
   #:tool-order-missing-rest-error-rest
   #:reserved-tool-name-error
   #:reserved-tool-name-error-name
   #:tool-order-unregistered-tools-error
   #:tool-order-unregistered-tools-error-unknown
   #:tool-order-unregistered-tools-error-known
   #:tool-parameters-not-lossless-error
   #:tool-parameters-not-lossless-error-tool-name))
