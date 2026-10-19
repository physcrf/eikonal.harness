;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.experimental.hooks-codex
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-object-p
                #:json-parse)
  (:import-from #:eikonal.harness.experimental.hook-protocol
                #:run-hook-point
                #:merged-decision
                #:merged-reason
                #:merged-additional-context
                #:make-command-hook
                #:make-matcher-group
                #:matcher-group-matcher
                #:matcher-group-hooks
                #:matcher-diagnostic)
  (:export
   #:+codex-events+
   #:codex-hook-config
   #:make-codex-hook-config
   #:parsed-codex-config
   #:parsed-codex-config-config
   #:parsed-codex-config-skipped
   #:skipped-codex-hook
   #:skipped-codex-hook-event
   #:skipped-codex-hook-reason
   #:+context-source+
   #:+permission-mode+
   #:next-handler-id
   #:blocks-to-text
   #:base-payload
   #:turn-base-payload
   #:command-of
   #:session-start-payload
   #:prompt-payload
   #:pre-tool-payload
   #:post-tool-payload
   #:stop-payload
   #:codex-config
   #:make-codex-config
   #:resolve-codex-config
   #:load-codex-config
   #:run-codex-point
   #:register-codex-hooks
   #:context-message
   #:pre-step-decision
   #:pre-tool-decision
   #:post-tool-decision
   #:stop-steering-text
   #:parse-codex-config
   #:codex-hooks-for-event
   #:invalid-matcher-error
   #:invalid-matcher-error-event
   #:invalid-matcher-error-diagnostic))
