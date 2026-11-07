;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with one
;;;; runtime source file.  Everything the module publishes is exported: the
;;;; plugin, its config schema, and the two section names it re-exports from
;;;; `dsh-system-prompt'.
;;;;
;;;; The prompt registry this row contributes to is imported rather than used:
;;;; this module is a consumer of that seam, and `use' would adopt the whole
;;;; registry vocabulary.

(defpackage #:eikonal.harness.preset.persona
  (:use #:cl)
  (:import-from #:eikonal.harness.core.system-prompt
                #:+system-prompt-service-name+
                #:+persona-prefix-section+
                #:+persona-suffix-section+
                #:system-prompt-section
                #:system-prompt-suppress-runtime-context
                #:system-prompt-get-section-order)
  (:export
   ;; the plugin and its configuration
   #:persona
   #:+config-schema+
   #:check-config
   #:register-persona

   ;; the section names this row shares with the deployment persona
   #:+persona-prefix-section+
   #:+persona-suffix-section+))
