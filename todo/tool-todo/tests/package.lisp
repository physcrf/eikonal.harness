;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture mounts a
;;;; service, through that service's own package: the session log, the projection
;;;; registry, the tool registry, the prompt registry, the live agent and its
;;;; inbox, the message builder, and the JSON readers.

(defpackage #:eikonal.harness.todo.tool-todo/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.todo.tool-todo
                #:+tool-todo-name+
                #:+tool-todo-inject+
                #:+todo-write-tool-name+
                #:+config-schema+
                #:+todo-statuses+
                #:+todos-projection-definition+
                #:todo-write-description
                #:apply-tool-todo
                #:validate-config
                #:tool-todo
                #:tool-todo-error
                #:tool-todo-error-code
                #:tool-todo-invalid-argument-error
                #:tool-todo-agent-required-error)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-get
                #:fiber-state
                #:fiber-error
                #:fiber-dispose
                #:find-plugin-by-name
                #:plugin-spec-name
                #:plugin-spec-inject
                #:plugin-spec-callback)
  (:import-from #:eikonal.harness.core.session
                #:session-create
                #:session-id
                #:session-append
                #:session-events
                #:session-next-seq
                #:session-derive-messages
                #:session-surface
                #:surface-manager-nodes
                #:event-type
                #:event-data
                #:event-seq)
  (:import-from #:eikonal.harness.core.agent
                #:agent
                #:inbox
                #:agent-session)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:tool-runtime
                #:tool-runtime-execute
                #:tool-runtime-get
                #:tool-runtime-schemas)
  (:import-from #:eikonal.harness.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt)
  (:import-from #:eikonal.harness.session.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry
                #:session-projection-registry-snapshot)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field
                #:json-stringify)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal)
  (:import-from #:eikonal.harness.llm.llm
                #:create-user-message)
  (:export #:run-tests))
