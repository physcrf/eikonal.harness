;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.preset.agent-preset-integration
  (:use #:cl)
  (:import-from #:eikonal.harness.preset.agent-preset-registry
                #:agent-preset-registry
                #:agent-preset-registry-composed-preset
                #:agent-preset-registry-compose-from
                #:agent-preset-registry-mount)
  (:export
   #:agent-presets-composed-preset
   #:agent-presets-compose-from))
