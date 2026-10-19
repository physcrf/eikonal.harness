;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.preset.agent-preset/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.preset.agent-preset
                #:agent-preset-plugin
                #:validate-config)
  (:import-from #:eikonal.harness.preset.agent-preset-registry
                #:+agent-presets-service-name+
                #:make-agent-preset-policy
                #:make-agent-preset-registry
                #:agent-preset-registry-rows
                #:agent-preset-registry-unregister)
  (:export #:run-tests #:agent-preset-plugin-suite))
