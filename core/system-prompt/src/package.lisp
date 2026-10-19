;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with one
;;;; runtime entry point.  The invariant companion is a second entry point
;;;; upstream and is not ported, so there is no second package to make.
;;;;
;;;; The layer-store vocabulary is imported rather than used, the way
;;;; EIKONAL.HARNESS.CORE.SESSION imports what it reads from its neighbours: this module is
;;;; a registry built ON that store, and `use' would also adopt the whole of
;;;; CORDIS, which EIKONAL.HARNESS.CORE.SCOPE re-exports.

(defpackage #:eikonal.harness.core.system-prompt
  (:use #:cl)
  (:import-from #:eikonal.harness.util.values
                #:snapshot-json-value)
  (:import-from #:eikonal.harness.core.scope
                #:layer-empty-p
                #:make-named-entries #:named-entries-insert #:named-entries-entries
                #:named-entries-empty-p
                #:make-anonymous-entries #:anonymous-entries-append
                #:anonymous-entries-values #:anonymous-entries-empty-p
                #:make-scoped-layers #:scoped-layers-global
                #:scoped-layers-chain-layers #:scoped-layers-merge
                #:scoped-layers-effect)
  (:export
   ;; the service name
   #:+system-prompt-service-name+

   ;; the registry
   #:system-prompt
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

   ;; the refusals this module authors itself
   #:system-prompt-error #:system-prompt-error-code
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
   #:tool-order-unregistered-tools-error-known))
