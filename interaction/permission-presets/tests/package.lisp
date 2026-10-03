;;;; package.lisp --- test package definition
;;;;
;;;; The module's own package is used, not imported from; the services the suite
;;;; composes — the session store, the projection registry, the shell stand-in,
;;;; the approval service, the settings provider, and the command registry — are
;;;; reached through their own packages or through the context API.

(defpackage #:dsh.interaction.permission-presets/tests
  (:use #:cl #:fiveam #:dsh.interaction.permission-presets)
  (:import-from #:cordis
                #:defservice
                #:make-context
                #:context-plugin
                #:context-get
                #:context-on
                #:context-inject
                #:context-fiber
                #:fiber-state
                #:fiber-await
                #:fiber-dispose
                #:logger-service-add-exporter
                #:make-exporter
                #:message-level
                #:message-args
                #:+log-debug+
                #:+log-warn+)
  (:import-from #:dsh.core.session
                #:+sessions-service-name+
                #:session-create
                #:session-append
                #:session-events
                #:session-id
                #:session-next-seq
                #:session-store
                #:session-store-create
                #:session-store-get
                #:event-type
                #:event-data)
  (:import-from #:dsh.core.agent
                #:agent
                #:agent-session
                #:agent-inject)
  (:import-from #:dsh.core.scope
                #:create-scope)
  (:import-from #:dsh.util.json
                #:+empty-object+)
  (:import-from #:dsh.session.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry
                #:session-projection-registry-state-of
                #:session-projection-registry-snapshot
                #:session-projection-registry-on-changed)
  (:import-from #:dsh.interaction.user-approval
                #:+approval-service-name+
                #:approval-service)
  (:import-from #:dsh.shell.shell
                #:shell-executor
                #:shell-sandbox-mode)
  (:import-from #:dsh.settings.settings
                #:settings
                #:settings-update
                #:settings-provider-writable-p
                #:settings-provider-load
                #:settings-provider-persist)
  (:import-from #:dsh.interaction.commands
                #:+commands-service-name+
                #:command-runtime
                #:command-runtime-execute)
  (:import-from #:dsh.util.timeout
                #:make-abort-signal)
  (:export #:run-tests))