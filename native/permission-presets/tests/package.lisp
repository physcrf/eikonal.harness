;;;; package.lisp --- test package definition
;;;;
;;;; The native package is used, because the service, its constructor arguments,
;;;; its readers, and its failure family are resolved by the names a consumer
;;;; would read.
;;;;
;;;; The compat bridge is imported because the fixture mounts the native service
;;;; through NATIVE-CONTEXT-PLUGIN with a `:provide' mapping onto the shared
;;;; consumer key; the shell, approval, session store, projection registry,
;;;; settings provider, and command registry the service takes as constructor
;;;; arguments are resolved with HOST-SERVICE from the tree the fixture already
;;;; mounted.
;;;
;;;; EIKONAL.HARNESS.CORE.SESSION, NATIVE.AGENT, and CORE.SCOPE build the
;;;; sessions and agents the cases drive; the native seams are the registries,
;;;; the executor, and the approval service the fixture mounts;
;;;; EIKONAL.HARNESS.NATIVE.SETTINGS carries the provider key and the update
;;;; entry point the default-setting cases use.

(defpackage #:eikonal.harness.native.permission-presets/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.permission-presets)
  (:import-from #:eikonal.harness.native.llm
                #:encode-message)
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
  (:import-from #:eikonal.harness.native.service
                #:service-name)
  (:import-from #:eikonal.harness.native.compat
                #:host-service
                #:native-context-plugin)
  (:import-from #:eikonal.harness.native.session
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
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-session
                #:agent-inject)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry
                #:session-projection-registry-state-of
                #:session-projection-registry-snapshot
                #:session-projection-registry-on-changed)
  (:import-from #:eikonal.harness.native.user-approval
                #:+approval-service-name+
                #:make-approval-service)
  (:import-from #:eikonal.harness.native.shell
                #:+shell-service-name+
                #:shell-executor
                #:shell-sandbox-mode)
  (:import-from #:eikonal.harness.native.settings
                #:settings
                #:settings-update
                #:settings-provider-writable-p
                #:settings-provider-load
                #:settings-provider-persist)
  (:import-from #:eikonal.harness.native.commands
                #:+commands-service-name+
                #:command-runtime-service
                #:command-runtime-execute)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal)
  (:export #:run-tests))
