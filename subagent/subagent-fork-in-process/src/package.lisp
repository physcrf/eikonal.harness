;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.subagent.subagent-fork-in-process
  (:use #:cl)
  (:import-from #:eikonal.harness.subagent.subagent
                #:+subagents-service-name+
                #:make-subagent-provider
                #:subagent-runtime-register-provider)
  (:import-from #:eikonal.harness.subagent.subagent
                #:start-in-process-run)
  (:import-from #:eikonal.harness.core.agent
                #:agent-session)
  (:import-from #:eikonal.harness.core.session
                #:session-events
                #:event-type
                #:event-seq)
  (:export
   #:+fork-provider-name+
   #:completed-turn-prefix
   #:fork-provider
   #:apply-subagent-fork-in-process))
