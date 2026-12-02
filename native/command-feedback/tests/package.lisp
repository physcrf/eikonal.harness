;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture mounts a
;;;; service, through that service's own package: the session and its log, the
;;;; agent whose session the command records onto, the command registry the
;;;; command service registers into, the JSON reader and the empty-object
;;;; sentinel, the anonymous identity the acknowledgement reports, and the abort
;;;; signal the platform would have given the original.
;;;;
;;;; The native bridge is imported too, because the fixture mounts the two native
;;;; services through NATIVE-CONTEXT-PLUGIN with `:provide nil': the dependency
;;;; instances are resolved with HOST-SERVICE, and the constructed service
;;;; instances are what the cases hold rather than a context key.
;;;;
;;;; FIVEAM is imported name by name rather than `:use'd, the reading
;;;; EIKONAL.HARNESS.NATIVE.COMMAND-COMPACT's suite takes; its own `RUN' is what the entry
;;;; point executes the suite with, so the fixture's execution helper is named
;;;; `EXECUTE' after the registry's own entry point instead.

(defpackage #:eikonal.harness.native.command-feedback/tests
  (:use #:cl)
  (:import-from #:fiveam
                #:def-suite
                #:in-suite
                #:test
                #:is
                #:run
                #:results-status
                #:explain!)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-get
                #:fiber-state
                #:fiber-await
                #:fiber-dispose)
  (:import-from #:eikonal.harness.native.command-feedback
                #:+command-feedback-name+
                #:+command-feedback-inject+
                #:+feedback-categories+
                #:+feedback-usage+
                #:+session-feedback-service-name+
                #:record-feedback
                #:session-feedback-service
                #:make-session-feedback-service
                #:session-feedback-service-store
                #:session-feedback-record
                #:command-feedback-service
                #:make-command-feedback-service
                #:command-feedback-service-context
                #:command-feedback-service-runtime
                #:command-feedback-service-disposers)
  (:import-from #:eikonal.harness.native.service
                #:service-name
                #:service-active-p)
  (:import-from #:eikonal.harness.native.compat
                #:host-service)
  (:import-from #:eikonal.harness.native.commands
                #:+commands-service-name+
                #:command-runtime-execute
                #:command-runtime-find
                #:command-runtime-list)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:session-store
                #:session-store-create
                #:session-events
                #:session-id
                #:session-derive-messages
                #:session-surface
                #:surface-manager-nodes
                #:derive-event-message
                #:event-type
                #:event-data)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-session)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field
                #:json-stringify)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort)
  (:import-from #:eikonal.harness.util.home-paths
                #:+eikonal.harness.home-env+)
  (:import-from #:eikonal.harness.identity.anonymous-user-id
                #:get-or-create-anonymous-user-id)
  (:export #:run-tests))
