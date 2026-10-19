;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.experimental.hooks-codex/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.experimental.hooks-codex
                #:+codex-events+
                #:parse-codex-config
                #:parsed-codex-config-config
                #:parsed-codex-config-skipped
                #:skipped-codex-hook-event
                #:skipped-codex-hook-reason
                #:codex-hooks-for-event
                #:invalid-matcher-error
                #:invalid-matcher-error-event
                #:next-handler-id
                #:session-start-payload
                #:prompt-payload
                #:pre-tool-payload
                #:post-tool-payload
                #:stop-payload
                #:pre-tool-decision
                #:post-tool-decision
                #:pre-step-decision
                #:stop-steering-text
                #:context-message
                #:resolve-codex-config
                #:load-codex-config
                #:run-codex-point
                #:register-codex-hooks)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.experimental.hook-protocol
                #:matcher-group-matcher
                #:matcher-group-hooks
                #:command-hook-command
                #:command-hook-timeout-sec)
  (:export #:run-tests #:hooks-codex-suite))
