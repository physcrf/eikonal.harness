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
;;;; its inbox; the projection registry the turn boundary comes from; and the
;;;; filesystem seam whose optional provider is read live.

(defpackage #:eikonal.harness.context.agent-instructions
  (:use #:cl)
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
  (:import-from #:eikonal.harness.llm.llm
                #:create-user-message
                #:message-id
                #:message-content
                #:message-source
                #:message-source-kind
                #:message-source-form)
  (:import-from #:eikonal.harness.core.session
                #:session-header
                #:session-header-cwd
                #:session-surface
                #:surface-manager-nodes
                #:session-at
                #:event-type
                #:event-data
                #:event-message)
  (:import-from #:eikonal.harness.core.agent
                #:+agents-service-name+
                #:agent-registry-turn-boundary-of
                #:agent
                #:agent-session
                #:agent-inbox
                #:inbox-next-step
                #:inbox-remove
                #:inbox-prepend
                #:inbox-replace)
  (:import-from #:eikonal.harness.session.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry-state-of)
  (:import-from #:eikonal.harness.fs.fs
                #:+fs-service-name+
                #:file-system
                #:file-system-resolve
                #:file-system-stat
                #:file-system-read-text
                #:file-system-stream-text
                #:fs-target-target-key
                #:fs-target-display-path
                #:fs-info-version
                #:fs-info-type
                #:fs-info-size
                #:make-fs-error
                #:+fs-not-found-code+
                #:fs-error)
  (:export
   ;; the plugin and its configuration
   #:agent-instructions
   #:+config-schema+
   #:validate-config
   #:resolve-config
   #:resolve-discovery-config
   #:workspace-baseline-identity

   ;; discovery, loading, and the on-disk shapes
   #:instruction-file
   #:loaded-instruction-file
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

   ;; refusals this module authors itself
   #:agent-instructions-error
   #:agent-instructions-error-code
   #:turn-boundary-projection-missing-error)
  (:import-from #:eikonal.harness.core.tools
                #:execution-agent
                #:execution-arguments
                #:execution-from-plist
                #:execution-name
                #:execution-parent
                #:execution-signal
                #:execution-token))
