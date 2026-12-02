;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.preset.agent-preset
  (:use #:cl)
  (:import-from #:cordis
                #:context-effect
                #:context-get
                #:context-inject)
  (:import-from #:eikonal.harness.native.agent-preset-registry
                #:+agent-presets-service-name+
                #:agent-preset-registry-register)
  (:export
   #:agent-preset-plugin
   #:+agent-preset-config-schema+
   #:validate-config))
