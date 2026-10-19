;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a case has to
;;;; mount the deployment the tool runs inside, through each mounted service's
;;;; own package: the tool registry, the prompt registry, the agent registry, the
;;;; session store, and the user-questions seam.
;;;;
;;;; CORDIS is qualified rather than used, the way DSH.SHELL.TOOL-BASH's suite
;;;; does, so the scope-chain vocabulary the module itself never mentions stays
;;;; out of scope.

(defpackage #:dsh.interaction.tool-ask-user/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.interaction.tool-ask-user
                #:tool-ask-user
                #:+tool-name+
                #:ask-user-tool-definition
                #:register-tool-ask-user
                #:+timed-wait-parameter+
                #:+timed-ask-user-description+
                #:+pending-notice+
                #:validate-timed-timeout
                #:validate-question-ids
                #:timed-parameters-spec
                #:timed-output-schema-spec
                #:is-timed-ask-user-question-schema)
  (:import-from #:dsh.core.tools
                #:+tool-runtime-service-name+
                #:tool-runtime
                #:tool-runtime-get
                #:tool-runtime-schemas
                #:tool-runtime-execute)
  (:import-from #:dsh.core.system-prompt
                #:system-prompt)
  (:import-from #:dsh.core.agent
                #:+agents-service-name+
                #:agent
                #:agent-registry
                #:agent-registry-enter)
  (:import-from #:dsh.core.session
                #:session-create)
  (:import-from #:dsh.interaction.user-questions
                #:user-question-service)
  (:import-from #:dsh.util.json
                #:json-object-field)
  (:import-from #:dsh.util.values
                #:deep-equal-json)
  (:import-from #:dsh.util.timeout
                #:make-abort-signal)
  (:export #:run-tests))