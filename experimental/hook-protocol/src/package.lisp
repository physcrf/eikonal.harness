;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.experimental.hook-protocol
  (:use #:cl)
  (:import-from #:eikonal.harness.shell.shell
                #:shell-resolve
                #:shell-run
                #:shell-run-result-exit-code
                #:shell-run-result-stdout
                #:shell-run-result-stderr)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-object-p
                #:json-parse)
  (:export
   ;; types
   #:hook-output
   #:make-hook-output
   #:hook-output-exit-code
   #:hook-output-stop-reason
   #:hook-output-system-message
   #:hook-output-stderr
   #:hook-output-stdout
   #:hook-output-continue
   #:hook-output-stop-reason
   #:hook-output-decision
   #:hook-output-reason
   #:hook-output-hook-event-name
   #:hook-output-additional-context
   #:hook-output-system-message
   #:hook-output-updated-input
   #:command-hook
   #:make-command-hook
   #:command-hook-command
   #:command-hook-timeout-sec
   #:matcher-group
   #:make-matcher-group
   #:matcher-group-matcher
   #:matcher-group-hooks
   ;; matcher
   #:+match-all-p+
   #:matcher-literals-p
   #:matcher-diagnostic
   #:matches-matcher
   #:select-hook-groups
   ;; codec
   #:parse-hook-output
   ;; merge
   #:+merged-decisions+
   #:merged-hook-outcome
   #:make-merged-hook-outcome
   #:merge-hook-outputs
   #:merged-decision
   #:merged-reason
   #:merged-stop
   #:merged-stop-reason
   #:merged-additional-context
   #:merged-system-messages
   ;; runner
   #:+default-hook-timeout-ms+
   #:run-hook
   #:run-hook-point
   #:hook-decision-name
   #:run-hook-result
   #:run-hook-result-output
   #:run-hook-result-duration-ms
   ;; events
   #:hook-invoked
   #:append-hook-invoked
   #:append-hook-result
   #:summarize-stderr
   #:+default-stderr-summary-max-chars+))
