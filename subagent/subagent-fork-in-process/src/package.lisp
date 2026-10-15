;;;; package.lisp --- package definition

(defpackage #:dsh.subagent.subagent-fork-in-process
  (:use #:cl)
  (:import-from #:dsh.subagent.subagent
                #:+subagents-service-name+
                #:make-subagent-provider
                #:subagent-runtime-register-provider)
  (:import-from #:dsh.subagent.subagent-in-process-driver
                #:start-in-process-run)
  (:import-from #:dsh.core.agent
                #:agent-session)
  (:import-from #:dsh.core.session
                #:session-events
                #:event-type
                #:event-seq)
  (:export
   #:+fork-provider-name+
   #:completed-turn-prefix
   #:fork-provider
   #:apply-subagent-fork-in-process))
