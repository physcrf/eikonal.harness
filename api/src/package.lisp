(defpackage #:eikonal.harness.api
  (:use #:cl)
  ;; The API's public surface is the entries below: the original ten plus the
  ;; HN1.1 driver/turn/session entries.  The macro is imported because callers
  ;; expand it; value accessors, service names and conditions live in
  ;; EIKONAL.HARNESS.API.VALUES.
  (:import-from #:eikonal.harness.native.tools #:define-tool)
  (:import-from #:eikonal.harness.boot.turn
                #:turn-job
                #:turn-job-p
                #:turn-job-agent
                #:turn-job-thread
                #:turn-job-done-p
                #:turn-job-wait
                #:turn-job-cancel)
  (:export
   #:open-session
   #:run-turn
   #:start-turn
   #:turn-job
   #:turn-job-p
   #:turn-job-agent
   #:turn-job-thread
   #:turn-job-done-p
   #:turn-job-wait
   #:turn-job-cancel
   #:register-tool
   #:on-event
   #:set-approval-policy
   #:flush-session-store
   #:define-context-provider
   #:context-sections
   #:context-prompt
   #:define-tool
   ;; HN1.1: eikonal no longer reaches boot.minimal / boot.standard-driver /
   ;; boot.turn directly for these.
   #:resolve-config
   #:configuration-option
   #:boot-tree
   #:dispose-tree
   #:resume-agent
   #:turn-transcript
   #:default-recovery-policy))
