;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.experimental.hooks-claude-code/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.experimental.hooks-claude-code
                #:+claude-events+
                #:substitute-command
                #:parse-claude-code-config
                #:parsed-claude-config-config
                #:parsed-claude-config-skipped
                #:skipped-hook-event
                #:skipped-hook-type
                #:hooks-for-event
                #:invalid-matcher-error
                #:invalid-matcher-error-event
                #:next-handler-id
                #:session-start-payload
                #:prompt-payload
                #:pre-tool-payload
                #:post-tool-payload
                #:stop-payload
                #:subagent-payload
                #:hook-environment
                #:pre-tool-decision
                #:post-tool-decision
                #:pre-step-decision
                #:stop-steering-text
                #:context-message
                #:resolve-claude-config
                #:load-hook-config
                #:run-claude-point
                #:register-claude-hooks
                )
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.experimental.hook-protocol
                #:matcher-group-matcher
                #:matcher-group-hooks
                #:command-hook-command
                #:command-hook-timeout-sec)
  (:export #:run-tests #:hooks-claude-code-suite))
