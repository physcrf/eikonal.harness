;;;; package.lisp --- test package
;;;;
;;;; CORDIS and the three neighbour packages are used rather than qualified: every
;;;; case mounts a session store and a projection registry, mints sessions, and
;;;; dispatches agent events.  The module under test is used too, so its classes
;;;; and operations read unqualified, as a consumer of the loop would spell them.
;;;; The LLM vocabulary stays imported: the driver cases drive a scripted adapter,
;;;; which is one class and one method rather than a whole vocabulary.

(defpackage #:eikonal.harness.native.agent-loop/tests
  (:use #:cl #:fiveam #:cordis
        #:eikonal.harness.core.session
        #:eikonal.harness.native.agent
        #:eikonal.harness.native.session-projection
        #:eikonal.harness.native.agent-loop)
  (:import-from #:eikonal.harness.native.llm
                #:adapter-resolve-model
                #:adapter-stream
                #:content-block-text
                #:create-assistant-message
                #:create-system-message
                #:encode-message
                #:create-user-message
                #:make-user-message
                #:error-chain
                #:is-agent-loop-request
                #:llm-error-failure
                #:make-llm-error
                #:message-content
                #:message-id
                #:message-role
                #:message-source
                #:message-source-form
                #:message-source-kind
                #:message-source-plugin
                #:message-source-sections
                #:llm-adapter
                #:llm-register-adapter)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+persona-prefix-section+
                #:+system-prompt-service-name+
                #:+tool-order-rest+
                #:system-prompt-assemble
                #:system-prompt-section)
  (:import-from #:eikonal.harness.native.settings
                #:settings
                #:settings-describe
                #:settings-provider-load
                #:settings-provider-persist
                #:settings-provider-writable-p
                #:settings-update)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:import-from #:eikonal.harness.session.session-persistence
                #:+session-persistence-service-name+
                #:session-persistence
                #:session-persistence-open
                #:session-handle-read
                #:session-handle-close)
  (:import-from #:eikonal.harness.core.tools
                #:+run-code-name+
                #:+tool-runtime-service-name+
                #:define-content-tool-fixture
                #:tool-runtime
                #:tool-runtime-get
                #:tool-runtime-register
                #:tool-runtime-execute
                #:make-native-tool-executor
                #:tool-runtime-set-executor)
  (:export #:run-tests)
  (:import-from #:eikonal.harness.core.tools
                #:execution-agent
                #:execution-call-id
                #:execution-defer-context
                #:execution-name
                #:execution-signal))
