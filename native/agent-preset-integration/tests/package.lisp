;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.agent-preset-integration/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.agent-preset-integration
                #:agent-preset-configuration-error
                #:make-agent-preset-integration-service
                #:agent-presets-composed-preset
                #:agent-presets-compose-from
                #:agent-presets-mount
                #:validate-config)
  (:import-from #:eikonal.harness.native.agent-preset-registry
                #:+agent-presets-service-name+
                #:agent-preset-registry-rows
                #:agent-preset-registry-register
                #:make-agent-presets-service)
  (:import-from #:eikonal.harness.native.compat
                #:host-service
                #:native-context-plugin)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-ctx
                #:scope-dispose)
  (:export #:run-tests #:agent-preset-integration-suite))
