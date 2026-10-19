;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.experimental.claude-code-mods
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field
                #:json-object-p
                #:json-stringify
                #:json-parse)
  (:import-from #:eikonal.harness.core.agent
                #:agent-id
                #:agent-session
                #:agent-options)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:make-deadline
                #:deadline-signal
                #:deadline-dispose
                #:timeout-of)
  (:import-from #:eikonal.harness.llm.llm
                #:create-user-message)
  (:import-from #:eikonal.harness.core.agent
                #:agent-followup)
  (:import-from #:eikonal.harness.interaction.commands
                #:command-runtime-execute
                #:command-runtime-list)
  (:import-from #:eikonal.harness.core.tools
                #:define-tool
                #:tool-runtime-execute
                #:tool-runtime-register
                #:tool-runtime-schemas)
  (:import-from #:eikonal.harness.core.scope
                #:scope-of)
  (:import-from #:eikonal.harness.core.agent
                #:agent-ctx)
  (:import-from #:eikonal.harness.subprocess.subprocess
                #:subprocess-spawn
                #:subprocess-handle-done
                #:subprocess-handle-collected
                #:subprocess-collected-stdout
                #:subprocess-collected-stderr
                #:subprocess-output-reader-read-from)
  (:import-from #:eikonal.harness.fs.fs
                #:fs-dir-entry-name
                #:fs-dir-entry-size
                #:fs-dir-entry-type
                #:fs-path-info-size
                #:fs-path-info-type
                #:file-system-list-dir
                #:file-system-lstat
                #:file-system-read-text
                #:file-system-resolve
                #:file-system-stat
                #:file-system-write-text)
  (:import-from #:eikonal.harness.storage.storage-domain
                #:make-domain-table
                #:domain-define
                #:domain-facility-open
                #:domain-table
                #:kv-table-get
                #:kv-table-put
                #:kv-table-delete)
  (:import-from #:eikonal.harness.core.session
                #:event-type
                #:session-derive-messages
                #:session-events
                #:session-header
                #:session-header-created-at
                #:session-header-cwd)
  (:export
   ;; tool names
   #:+default-tool-aliases+
   #:tool-aliases
   #:make-tool-aliases
   #:create-tool-name-aliases
   #:tool-alias-to-mod
   #:tool-alias-to-harness
   ;; event patterns
   #:+engine-events+
   #:+known-events+
   #:is-event-pattern
   #:event-matches
   ;; matchers
   #:make-regexp-value
   #:regexp-value
   #:make-regexp-value
   #:regexp-value-p
   #:value-matches
   #:matcher-matches
   #:describe-matcher
   ;; value helpers
   #:block-field
   #:message-of
   #:record
   #:require-string
   #:maybe-stringify
   ;; registration
   #:loaded-mod
   #:make-loaded-mod
   #:loaded-mod-name
   #:loaded-mod-version
   #:loaded-mod-root
   #:loaded-mod-options
   #:loaded-mod-order
   #:registered-hook
   #:make-registered-hook
   #:registered-hook-mod
   #:registered-hook-event
   #:registered-hook-matcher
   #:registered-hook-hook
   #:registered-hook-catch-handler
   #:registered-hook-reported
   #:hook-registry
   #:hook-registry-hooks
   #:hook-registry-mods
   #:hook-registry-list
   #:create-on
   #:register-mod
   #:hook-registry-add
   #:hook-registry-remove
   #:hook-registry-select
   #:hook-registry-unserved
   ;; mod definition
   #:+claude-code-mods-service-name+
   #:+mod-plugin-inject+
   #:mod-plugin
   #:prefixed-mod-plugin-name
   #:mod-plugin-inject
   #:mod-plugin-definition
   #:mod-plugin-apply
   #:mod-option-value-p
   #:mod-definition
   #:overlay-mod-options
   #:define-mod
   #:claude-code-mods-add
   ;; chain
   #:hook-timeout-error
   #:hook-timeout-error-budget-ms
   #:rewrite-refused-error
   #:budget-clock
   #:make-budget-clock
   #:budget-clock-remaining-ms
   #:budget-clock-expired-p
   #:budget-clock-start
   #:budget-clock-pause
   #:budget-clock-resume
   #:budget-clock-stop
   #:dispatch
   ;; engine
   #:op-denied
   #:op-denied-reason
   #:op-result-value
   #:op-result-deny
   #:finish-op
   #:state-store
   #:state-read
   #:state-write
   ;; host ops
   #:+mods-api-version+
   #:host-session-ops
   #:host-store-ops
   #:host-fs-ops
   #:host-http-ops
   #:host-process-ops
   #:host-tool-ops
   #:host-prompt-ops
   #:host-command-ops
   #:host-ui-ops
   #:+store-domain-spec+
   #:+fs-max-bytes+
   #:+store-max-bytes+
   #:+process-output-max-bytes+
   #:+http-max-bytes+
   #:mod-tool-name
   #:registered-name-p
   #:text-of
   #:tool-call-result-of
   #:arguments-of
   #:session-messages
   #:entry-kind
   #:entry-size
   ;; mods api
   #:api-binding
   #:make-api-binding
   #:mod-timer
   #:mod-timer-cancel
   #:timer-set
   #:mods-engine
   #:make-mods-engine
   #:timers-of
   #:mods-engine-registry
   #:mods-engine-state
   #:mods-engine-timer-sets
   #:mods-engine-next-order
   #:install-mods-bridge
   #:bridge-turn-ops
   #:mods-tool-listener
   #:install-mods-tool-bridge
   #:make-tool-replacements
   #:mods-post-execute-listener
   #:mods-result-listener
   #:make-bridge-turn-state
   #:prompt-messages
   #:rewrite-prompt-text
   #:append-prompt-context
   #:accept-prompt-submit
   #:claude-code-mods-service
   #:mods-service-engine
   #:mods-service-list
   #:mods-service-remove
   #:validate-mods-config
   #:+served-events+
   #:make-test-kit
   #:mod-test-kit
   #:kit-mods
   #:kit-on
   #:kit-raise
   #:kit-invoke
   #:kit-reports
   #:kit-dispose
   #:mock-store
   #:mock-env
   #:mock-clock
   #:ui-mount
   #:mounted-surface
   #:mounted-surface-tree
   #:mounted-surface-text
   #:mounted-surface-find
   #:mounted-surface-find-all
   #:ui-element-press
   #:mounted-surface-unmount
   #:engine-add
   #:engine-remove
   #:engine-raise
   #:engine-invoke
   #:engine-forget-session
   #:op-core
   #:make-timer-set
   #:timer-set-after
   #:timer-set-every
   #:timer-set-advance
   #:timer-set-close
   #:mods-api
   #:make-mods-api
   #:mods-api-call
   #:mods-api-fire
   #:mods-api-call-method
   ;; elements
   #:ui-element
   #:ui-element-p
   #:ui-element-type
   #:ui-element-props
   #:element-p
   #:box
   #:text
   #:button
   #:ui-elements
   #:children-of
   #:element-tree-error
   #:tree-problem
   #:serialize-tree
   #:find-all
   #:render-text
   ;; surfaces
   #:session-band
   #:make-session-band
   #:surface-table
   #:surface-table-bands
   #:surface-current
   #:surface-watch
   #:surface-refresh
   #:surface-press
   #:surface-state-read
   #:surface-state-written
   #:surface-forget
   #:surface-dispose))
