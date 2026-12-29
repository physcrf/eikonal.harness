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

(defpackage #:eikonal.harness.native.persona
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:+persona-prefix-section+
                #:+persona-suffix-section+
                #:system-prompt-section
                #:system-prompt-suppress-runtime-context
                #:system-prompt-get-section-order)
  (:export
   ;; the plugin and its configuration
   #:persona
   #:persona-config
   #:make-persona-config
   #:persona-config-prefix
   #:persona-config-suffix
   #:persona-config-complete
   #:persona-config-include-runtime-context
   #:register-persona
   #:persona-service #:make-persona-service
   #:persona-service-context #:persona-service-prompts
   #:persona-service-configuration

   ;; the section names this row shares with the deployment persona
   #:+persona-prefix-section+
   #:+persona-suffix-section+))
