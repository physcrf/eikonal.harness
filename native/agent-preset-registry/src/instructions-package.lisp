;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with five
;;;; source files (`config', `digest', `files', `render', `state') that `index'
;;;; re-exports, so the module is one namespace.
;;;;
;;;; Everything this module consumes from another seam is imported rather than
;;;; reached through a package prefix: the harness home and the three path
;;;; helpers; the JSON object and deep-equality readers; the message factory and
;;;; its readers; the session log, surface, and event readers; the live agent and
;;;; its inbox; the agent registry the turn boundary comes from; and the
;;;; filesystem seam whose optional provider arrives as a constructor argument.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE/DEACTIVATE are specializations.  The plugin's two injected
;;;; service names are not imported: the agent registry is a constructor
;;;; argument, and the projection registry the original injected but never read
;;;; is gone.  The `defconfig' configuration seam is imported from
;;;; EIKONAL.HARNESS.NATIVE.CONFIG, as the sibling native packages do.

(defpackage #:eikonal.harness.native.agent-instructions
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig)
  (:import-from #:eikonal.harness.util.home-paths
                #:resolve-dsh-home
                #:eikonal.harness.home-display
                #:join-path
                #:absolute-path-p
                #:normalize-path)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json
                #:snapshot-json-value)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:+empty-object+)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message
                #:message-id
                #:message-content
                #:message-source
                #:message-source-kind
                #:message-source-form)
  (:import-from #:eikonal.harness.native.session
                #:session-header
                #:session-header-cwd
                #:session-surface
                #:surface-manager-nodes
                #:session-at
                #:event-type
                #:event-data
                #:event-message)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent-registry-turn-boundary-of
                #:agent
                #:agent-session
                #:agent-inbox
                #:inbox-next-step
                #:inbox-remove
                #:inbox-prepend
                #:inbox-replace)
  (:import-from #:eikonal.harness.native.fs
                #:file-system-resolve
                #:file-system-stat
                #:file-system-stream-text
                #:fs-info-version
                #:fs-info-type
                #:fs-info-size
                #:+fs-not-found-code+
                #:fs-error)
  (:export
   ;; the native service and its configuration
   #:agent-instructions-service #:make-agent-instructions-service
   #:agent-instructions-service-agents
   #:agent-instructions-service-filesystem
   #:agent-instructions-service-on
   #:agent-instructions-service-warn
   #:agent-instructions-service-configuration
   #:agent-instructions-service-resolved
   #:+injects+
   #:agent-instructions-config
   #:make-agent-instructions-config
   #:agent-instructions-config-dsh-home
   #:agent-instructions-config-project-root-markers
   #:agent-instructions-config-max-bytes
   #:agent-instructions-config-max-source-bytes
   #:agent-instructions-config-instruction-file-candidates
   #:agent-instructions-config-local-instruction-file-candidates
   #:resolve-config
   #:resolve-service-config
   #:resolve-discovery-config
   #:workspace-baseline-identity

   ;; discovery, loading, and the on-disk shapes
   #:instruction-file
   #:loaded-instruction-file
   #:make-instruction-file
   #:make-loaded-instruction-file
   #:instruction-file-absolute-path
   #:instruction-file-display-path
   #:instruction-file-target
   #:instruction-file-version
   #:instruction-file-size
   #:instruction-file-chain
   #:loaded-instruction-file-content
   #:instruction-truncation
   #:make-instruction-truncation
   #:instruction-truncation-display-path
   #:instruction-truncation-original-bytes
   #:instruction-truncation-included-bytes
   #:instruction-render-item
   #:make-instruction-render-item
   #:instruction-render-item-change
   #:instruction-render-item-file
   #:instruction-baseline-set
   #:make-instruction-baseline-set
   #:instruction-baseline-set-rendered
   #:instruction-baseline-set-observed
   #:instruction-baseline-set-included
   #:discover-baseline-instruction-files
   #:load-baseline-instructions
   #:load-baseline-instruction-set
   #:find-project-root
   #:ancestor-chain
   #:descendant-dirs-between
   #:relative-display
   #:dedup-instruction-files-by-directory
   #:probe-scope-instruction
   #:read-scope-instruction

   ;; rendering
   #:render-agent-instructions
   #:render-agent-instruction-set
   #:render-instruction-changes
   #:scope-for-display-path
   #:candidate-scope-key
   #:instruction-scope-key
   #:decode-scope-key
   #:+user-global-directory+
   #:+user-global-file+

   ;; session-visible state and reconciliation
   #:baseline-instruction-state
   #:apply-instruction-version-updates
   #:retained-instruction-version-updates
   #:reconcile-instruction-context
   #:agent-instructions-message
   #:instruction-version-cache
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

   ;; refusals this module authors itself
   #:agent-instructions-error
   #:agent-instructions-error-code
   #:turn-boundary-projection-missing-error)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent
                #:execution-arguments
                #:execution-from-plist
                #:execution-name
                #:execution-parent
                #:execution-signal
                #:execution-token))
