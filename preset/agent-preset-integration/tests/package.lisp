;;;; package.lisp --- test package definition

(defpackage #:dsh.preset.agent-preset-integration/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.core.scope
                #:create-scope
                #:scope-ctx
                #:scope-dispose)
  (:import-from #:dsh.preset.agent-preset-registry
                #:make-agent-preset-policy
                #:make-agent-preset-registry
                #:agent-preset-registry-register
                #:agent-preset-registry-composed-preset)
  (:import-from #:dsh.subagent.subagent
                #:agent-presets-composed-preset
                #:agent-presets-compose-from)
  (:export #:run-tests #:agent-preset-integration-suite))
