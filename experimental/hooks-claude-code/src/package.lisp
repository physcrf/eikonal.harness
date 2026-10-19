;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.experimental.hooks-claude-code
  (:use #:cl)
  (:import-from #:cl-ppcre)
  (:import-from #:eikonal.harness.experimental.hook-protocol
                #:run-hook-point)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+)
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
   #:+claude-events+
   #:claude-code-hook-config
   #:make-claude-code-hook-config
   #:parsed-claude-config
   #:parsed-claude-config-config
   #:parsed-claude-config-skipped
   #:skipped-hook
   #:skipped-hook-event
   #:skipped-hook-type
   #:substitute-command
   #:+subagent-type+
   #:+context-source+
   #:next-handler-id
   #:blocks-to-text
   #:base-payload
   #:session-start-payload
   #:prompt-payload
   #:pre-tool-payload
   #:post-tool-payload
   #:stop-payload
   #:subagent-payload
   #:hook-environment
   #:context-message
   #:prepend-context
   #:pre-step-decision
   #:pre-tool-decision
   #:post-tool-decision
   #:stop-steering-text
   #:claude-config
   #:make-claude-config
   #:resolve-claude-config
   #:load-hook-config
   #:run-claude-point
   #:register-claude-hooks
   #:parse-claude-code-config
   #:hooks-for-event
   #:invalid-matcher-error
   #:invalid-matcher-error-event
   #:invalid-matcher-error-diagnostic))
