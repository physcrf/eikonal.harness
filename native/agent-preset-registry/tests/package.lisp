;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.agent-preset-registry/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.agent-preset-registry)
  (:import-from #:eikonal.harness.native.config
    #:validation-error)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-of
                #:scope-ctx
                #:scope-dispose)
  (:import-from #:eikonal.harness.native.agent
                #:+turn-boundary-projection-definition+)
  (:import-from #:eikonal.harness.native.session-projection
                #:session-projection-registry
                #:session-projection-registry-state-of
                #:session-projection-registry-register
                #:projection-definition-apply
                #:projection-definition-init
                #:projection-definition-key
                #:+session-projections-service-name+)
  (:import-from #:eikonal.harness.native.session
                #:session-create
                #:session-append
                #:session-events
                #:event-type
                #:event-data)
  (:import-from #:cordis-loader
                #:make-loader
                #:register-builtin
                #:entry-tree-root
                #:entry-tree-entries
                #:entry-group-update)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.native.compat
                #:host-service
                #:native-context-plugin)
  (:import-from #:eikonal.harness.test-support.session-projection-testkit
                #:mount-native-session-projection)
  (:export #:run-tests #:agent-preset-registry-suite))
