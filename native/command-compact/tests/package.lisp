;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture mounts a
;;;; service, through that service's own package: the session and its log, the
;;;; agent whose session the command rewrites, the command registry the plugin
;;;; registers into, the compaction seam's engine and canned result, the JSON
;;;; reader, and the abort signal the platform would have given the original.
;;;;
;;;; FIVEAM is imported name by name rather than `:use'd, the reading
;;;; EIKONAL.HARNESS.GOAL.COMMAND-GOAL's suite takes; its own `RUN' is what the entry point
;;;; executes the suite with, so the fixture's execution helper is named `EXECUTE'
;;;; after the registry's own entry point instead.

(defpackage #:eikonal.harness.native.command-compact/tests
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
  (:import-from #:eikonal.harness.native.command-compact
                #:+command-compact-name+
                #:+command-compact-inject+
                #:+compact-usage+
                #:command-compact-service #:make-command-compact-service
                #:command-compact-service-context #:command-compact-service-runtime
                #:command-compact-service-compaction #:command-compact-service-disposers)
  (:import-from #:eikonal.harness.compaction.compaction
                #:+compaction-service-name+
                #:compaction-engine
                #:compaction-engine-compact-if-needed
                #:compaction-engine-compact-now
                #:compaction-engine-compact-region
                #:compaction-id
                #:manual-compaction-error
                #:compaction-result-compaction-id
                #:compaction-result-summary
                #:compaction-result-shadowed-range
                #:compaction-result-shadowed-seqs
                #:compaction-result-shadowed-token-count)
  (:import-from #:eikonal.harness.native.commands
                #:+commands-service-name+
                #:command-runtime-service
                #:command-runtime-execute
                #:command-runtime-find
                #:command-runtime-list)
  (:import-from #:eikonal.harness.core.session
                #:session-create
                #:session-id
                #:session-append
                #:session-events
                #:session-derive-messages
                #:session-surface
                #:surface-manager-nodes
                #:event-type
                #:event-data)
  (:import-from #:eikonal.harness.core.agent
                #:agent
                #:agent-session)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort)
  (:export #:run-tests))
