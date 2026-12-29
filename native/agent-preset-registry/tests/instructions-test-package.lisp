;;;; package.lisp --- package definition for the test suite

(defpackage #:eikonal.harness.native.agent-instructions/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.agent-instructions
                #:agent-instructions-service
                #:make-agent-instructions-service
                #:agent-instructions-service-agents
                #:agent-instructions-service-filesystem
                #:agent-instructions-service-on
                #:agent-instructions-service-warn
                #:agent-instructions-service-configuration
                #:agent-instructions-service-resolved
                #:make-agent-instructions-config
                #:agent-instructions-config-max-bytes
                #:agent-instructions-config-max-source-bytes
                #:agent-instructions-config-project-root-markers
                #:agent-instructions-config-instruction-file-candidates
                #:agent-instructions-config-local-instruction-file-candidates
                #:resolve-discovery-config
                #:workspace-baseline-identity
                #:instruction-content-sha1
                #:trimmed-instruction-digest
                #:scope-for-display-path
                #:candidate-scope-key
                #:instruction-scope-key
                #:decode-scope-key
                #:+user-global-directory+
                #:+user-global-file+
                #:render-agent-instructions
                #:render-agent-instruction-set
                #:render-instruction-changes
                #:make-instruction-file
                #:make-loaded-instruction-file
                #:instruction-file-absolute-path
                #:instruction-file-display-path
                #:instruction-file-version
                #:loaded-instruction-file-content
                #:instruction-truncation
                #:make-instruction-truncation
                #:instruction-truncation-display-path
                #:instruction-truncation-original-bytes
                #:instruction-truncation-included-bytes
                #:discover-baseline-instruction-files
                #:load-baseline-instructions
                #:load-baseline-instruction-set
                #:find-project-root
                #:ancestor-chain
                #:descendant-dirs-between
                #:dedup-instruction-files-by-directory
                #:baseline-instruction-state
                #:instruction-version-cache
                #:apply-instruction-version-updates
                #:retained-instruction-version-updates
                #:instruction-change
                #:make-instruction-change
                #:instruction-change-action
                #:instruction-change-scope
                #:instruction-change-path
                #:instruction-change-digest
                #:instruction-change-plist
                #:instruction-version-state
                #:make-instruction-version-state
                #:instruction-version-state-path
                #:instruction-version-state-version
                #:instruction-version-state-digest
                #:instruction-version-state-trimmed-digest
                #:instruction-version-update
                #:make-instruction-version-update
                #:instruction-version-update-change
                #:instruction-version-update-state
                #:instruction-baseline-state
                #:make-instruction-baseline-state
                #:instruction-baseline-state-changes
                #:instruction-baseline-state-changes-order
                #:instruction-baseline-state-versions
                #:instruction-baseline-state-versions-order
                #:reconcile-instruction-context
                #:agent-instructions-message
                #:turn-boundary-projection-missing-error)
  (:import-from #:eikonal.harness.native.session
                #:+session-format-version+
                #:session-create
                #:session-append
                #:session-header
                #:session-header-cwd
                #:event-type
                #:event-data
                #:session-at
                #:session-surface
                #:surface-manager-nodes
                #:session-events)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent
                #:agent-session
                #:agent-inbox
                #:inbox-next-step
                #:inbox-append
                #:inbox-prepend
                #:inbox-replace
                #:inbox-remove
                #:inbox-clear
                #:agent-events
                #:agent-registry
                #:agent-dispatch-waterfall)
  (:import-from #:eikonal.harness.native.agent
                #:+turn-boundary-projection-definition+)
  (:import-from #:eikonal.harness.native.agent-loop
                #:+agent-loop-service-name+)
  (:import-from #:eikonal.harness.test-support.agent-loop-testkit
                #:mount-agent-loop-test-dependencies
                #:mount-agent-loop-test-harness
                #:agent-loop-test-harness
                #:harness.create
                #:harness.claim)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry
                #:session-projection-registry-register)
  (:import-from #:eikonal.harness.native.host
                #:host-service
                #:listener-capability)
  (:import-from #:eikonal.harness.native.service
                #:service-active-p)
  (:import-from #:eikonal.harness.native.fs-local
                #:local-file-system
                #:make-local-file-system)
  (:import-from #:eikonal.harness.native.fs
                #:+fs-service-name+
                #:file-system
                #:file-system-sandbox-mode
                #:file-system-resolve
                #:file-system-stat
                #:file-system-read-text
                #:file-system-stream-text
                #:file-system-list-dir
                #:file-system-write-text
                #:file-system-edit-text
                #:fs-target-target-key
                #:fs-target-display-path
                #:fs-info-version
                #:fs-info-type
                #:fs-info-size
                #:make-fs-error
                #:+fs-not-found-code+)
  (:import-from #:eikonal.harness.native.session
                #:make-replace-surface-op
                #:event-seq)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:tool-runtime-register
                #:tool-runtime-execute
                #:tool-runtime-get
                #:define-content-tool-fixture)
  (:import-from #:eikonal.harness.util.home-paths
                #:join-path)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message
                #:message-content
                #:message-source
                #:message-id
                #:message-source-kind
                #:message-source-form)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.util.home-paths
                #:normalize-path)
  (:import-from #:eikonal.harness.native.host
                #:make-context
                #:context-get
                #:fiber-await
                #:fiber-dispose
                #:fiber-state
                #:host-service
                #:listener-capability
                #:service-active-p)
  (:export #:run-tests)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent))
