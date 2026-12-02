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
;;;; Four families are imported rather than re-authored, because their identity is
;;;; what makes the transition work:
;;;;
;;;;   The service key and the centrally allocated names
;;;;     +SYSTEM-PROMPT-SERVICE-NAME+ is the key a consumer resolves the service
;;;;     by, and a second package spelling the same name would intern a second
;;;;     symbol.  The adapter's `:provide' alist maps the native service onto this
;;;;     exact symbol, so both sides must name one key.  +PERSONA-PREFIX-SECTION+,
;;;;     +PERSONA-SUFFIX-SECTION+, and +TOOL-ORDER-REST+ are shared deployment
;;;;     vocabulary: an agent preset shadows the deployment's persona by naming
;;;;     the same section, and a deployment's tool order spells the same reserved
;;;;     marker.  They are re-exported below.
;;;;
;;;;   The refusal family is imported, not re-authored
;;;;     The legacy registry still signals the legacy conditions and a native
;;;;     consumer catches them with the names this package exports.  Two packages
;;;;     spelling the same condition would be two classes, and no handler would
;;;;     catch the other one.  TOOL-PARAMETERS-NOT-LOSSLESS-ERROR is internal in
;;;;     the legacy package (the source suite never names it), so it is imported
;;;;     with a double colon and exported here as part of the family.
;;;;
;;;;   The registration store is imported, not re-authored
;;;;     The layer struct and its accessors are the internal aggregate a scope
;;;;     contributes to the registry.  Both protocol spellings operate on ONE
;;;;     layer object: this package's functions read the same store the legacy
;;;;     functions read, and the legacy functions therefore work on a native
;;;;     instance, which is the return half of the bridge.  The store is not part
;;;;     of the module's published surface, so nothing here exports it.
;;;;
;;;;   CORDIS supplies the event bus and the service bridge
;;;;     `assemble' dispatches the `system-prompt/assemble' waterfall and the
;;;;     change notification through the context, and the legacy protocol reads
;;;;     its registration context and configuration through CORDIS:SERVICE-CTX and
;;;;     CORDIS:SERVICE-CONFIG.  No service is ever resolved through
;;;;     `cordis:context-get': the registry resolves no other service.

(defpackage #:eikonal.harness.native.system-prompt
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:cordis
                #:context-emit
                #:context-waterfall
                #:service-config
                #:service-ctx)
  (:import-from #:eikonal.harness.util.values
                #:snapshot-json-value)
  (:import-from #:eikonal.harness.core.scope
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
  (:import-from #:eikonal.harness.core.system-prompt
                ;; the key a consumer resolves the service by, and the shared
                ;; deployment vocabulary; re-exported so both packages name one
                ;; object
                #:+system-prompt-service-name+
                #:+persona-prefix-section+
                #:+persona-suffix-section+
                #:+tool-order-rest+
                ;; the shared registration store
                #:%layers
                #:%tool-order
                #:%make-prompt-layer
                #:prompt-layer-sections
                #:prompt-layer-contexts
                #:prompt-layer-runtime-context-suppressors
                #:prompt-layer-tool-providers
                #:prompt-layer-variables
                ;; the refusal family the legacy registry still signals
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
                #:tool-parameters-not-lossless-error-tool-name)
  (:export
   ;; the service name
   #:+system-prompt-service-name+

   ;; the registry
   #:system-prompt
   #:make-system-prompt
   #:system-prompt-service-context
   #:system-prompt-service-emit
   #:system-prompt-service-configuration
   #:system-prompt-service-disposers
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
