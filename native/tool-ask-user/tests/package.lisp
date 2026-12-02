;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a case has to
;;;; mount the deployment the tool runs inside, through each mounted service's
;;;; own package: the tool registry, the prompt registry, the agent registry, the
;;;; session store, and the user-questions seam.
;;;;
;;;; CORDIS is qualified rather than used, the way EIKONAL.HARNESS.SHELL.TOOL-BASH's suite
;;;; does, so the scope-chain vocabulary the module itself never mentions stays
;;;; out of scope.

(defpackage #:eikonal.harness.native.tool-ask-user/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.tool-ask-user
                #:+tool-name+
                #:ask-user-tool-definition
                #:ask-user-tool-service #:make-ask-user-tool-service
                #:ask-user-tool-registry #:ask-user-tool-context
                #:ask-user-tool-questions #:ask-user-tool-disposer
                #:+timed-wait-parameter+
                #:+timed-ask-user-description+
                #:+pending-notice+
                #:validate-timed-timeout
                #:validate-question-ids
                #:timed-parameters-spec
                #:timed-output-schema-spec
                #:is-timed-ask-user-question-schema)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:tool-runtime
                #:tool-runtime-get
                #:tool-runtime-schemas
                #:tool-runtime-execute)
  (:import-from #:eikonal.harness.native.system-prompt
                #:system-prompt)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent
                #:agent-registry
                #:agent-registry-enter)
  (:import-from #:eikonal.harness.native.session
                #:session-create)
  (:import-from #:eikonal.harness.native.user-questions
                #:+user-questions-service-name+
                #:make-user-question-service)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal)
  (:export #:run-tests))
