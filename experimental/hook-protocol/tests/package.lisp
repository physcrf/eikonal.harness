;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.experimental.hook-protocol/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.experimental.hook-protocol
                #:make-hook-output
                #:hook-output-decision
                #:hook-output-reason
                #:hook-output-continue
                #:hook-output-stdout
                #:hook-output-stderr
                #:hook-output-additional-context
                #:hook-output-updated-input
                #:hook-output-hook-event-name
                #:make-command-hook
                #:make-matcher-group
                #:matcher-group-matcher
                #:+match-all-p+
                #:matcher-diagnostic
                #:matches-matcher
                #:select-hook-groups
                #:parse-hook-output
                #:merge-hook-outputs
                #:merged-decision
                #:merged-reason
                #:merged-stop
                #:merged-stop-reason
                #:merged-additional-context
                #:merged-system-messages
                #:hook-output-stop-reason
                #:hook-output-system-message
                #:summarize-stderr
                #:run-hook
                #:run-hook-point
                #:run-hook-result
                #:run-hook-result-output
                #:run-hook-result-duration-ms
                #:hook-output-exit-code)
  (:export #:run-tests #:hook-protocol-suite))
