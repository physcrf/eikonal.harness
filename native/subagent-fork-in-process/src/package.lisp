;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.native.subagent-fork-in-process
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:schema-default
    #:schema-object
    #:schema-string
    #:schema-validate
    #:validation-error)
  (:import-from #:eikonal.harness.native.subagent
                #:make-subagent-provider
                #:start-in-process-run
                #:subagent-runtime-register-provider)
  (:import-from #:eikonal.harness.native.agent
                #:agent-session)
  (:import-from #:eikonal.harness.native.session
                #:session-events
                #:event-type
                #:event-seq)
  (:export
   #:+fork-provider-name+
   #:+config-schema+
   #:validate-config
   #:resolve-subagent-fork-in-process-config
   #:completed-turn-prefix
   #:fork-provider
   #:apply-subagent-fork-in-process
   #:subagent-fork-in-process-service
   #:make-subagent-fork-in-process-service
   #:subagent-fork-in-process-service-runtime
   #:subagent-fork-in-process-service-configuration
   #:subagent-fork-in-process-service-disposers))
