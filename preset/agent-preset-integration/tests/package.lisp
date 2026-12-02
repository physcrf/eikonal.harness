;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.preset.agent-preset-integration/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-ctx
                #:scope-dispose)
  (:import-from #:eikonal.harness.native.agent-preset-registry
                #:make-agent-preset-policy
                #:make-agent-preset-registry
                #:agent-preset-registry-register
                #:agent-preset-registry-composed-preset)
  (:import-from #:eikonal.harness.subagent.subagent
                #:agent-presets-composed-preset
                #:agent-presets-compose-from)
  (:export #:run-tests #:agent-preset-integration-suite))
