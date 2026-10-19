;;;; package.lisp --- package definition

(defpackage #:dsh.preset.agent-preset
  (:use #:cl)
  (:import-from #:cordis
                #:context-effect
                #:context-get
                #:context-inject)
  (:import-from #:dsh.preset.agent-preset-registry
                #:+agent-presets-service-name+
                #:agent-preset-registry-register)
  (:export
   #:agent-preset-plugin
   #:+agent-preset-config-schema+
   #:validate-config))
