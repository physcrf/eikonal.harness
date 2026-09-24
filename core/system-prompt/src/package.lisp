;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with one
;;;; runtime entry point.  The invariant companion is a second entry point
;;;; upstream and is not ported, so there is no second package to make.
;;;;
;;;; The layer-store vocabulary is imported rather than used, the way
;;;; DSH.CORE.SESSION imports what it reads from its neighbours: this module is
;;;; a registry built ON that store, and `use' would also adopt the whole of
;;;; CORDIS, which DSH.CORE.SCOPE re-exports.

(defpackage #:dsh.core.system-prompt
  (:use #:cl)
  (:import-from #:dsh.util.values
                #:snapshot-json-value)
  (:import-from #:dsh.core.scope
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
   #:join-context-sections))
