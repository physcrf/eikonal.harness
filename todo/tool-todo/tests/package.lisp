;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture mounts a
;;;; service, through that service's own package: the session log, the projection
;;;; registry, the tool registry, the prompt registry, the live agent and its
;;;; inbox, the message builder, and the JSON readers.

(defpackage #:dsh.todo.tool-todo/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.todo.tool-todo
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
  (:import-from #:dsh.core.session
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
  (:import-from #:dsh.core.agent
                #:agent
                #:inbox
                #:agent-session)
  (:import-from #:dsh.core.tools
                #:+tool-runtime-service-name+
                #:tool-runtime
                #:tool-runtime-execute
                #:tool-runtime-get
                #:tool-runtime-schemas)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt)
  (:import-from #:dsh.session.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry
                #:session-projection-registry-snapshot)
  (:import-from #:dsh.util.json
                #:+empty-object+
                #:json-object-field
                #:json-stringify)
  (:import-from #:dsh.util.values
                #:deep-equal-json)
  (:import-from #:dsh.util.timeout
                #:make-abort-signal)
  (:import-from #:dsh.llm.llm
                #:create-user-message)
  (:export #:run-tests))
