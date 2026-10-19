;;;; package.lisp --- package definition

(defpackage #:dsh.preset.agent-preset-integration
  (:use #:cl)
  (:import-from #:dsh.preset.agent-preset-registry
                #:agent-preset-registry
                #:agent-preset-registry-composed-preset
                #:agent-preset-registry-compose-from
                #:agent-preset-registry-mount)
  (:export
   #:agent-presets-composed-preset
   #:agent-presets-compose-from))
