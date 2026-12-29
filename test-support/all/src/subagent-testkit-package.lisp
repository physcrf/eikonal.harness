;;;; package.lisp --- mount helpers for the native subagent family

(defpackage #:eikonal.harness.test-support.subagent-testkit
  (:use #:cl)
  (:import-from #:eikonal.harness.native.subagent
                #:+subagents-service-name+
                #:make-subagent-config
                #:make-subagent-runtime
                #:make-subagent-services)
  (:import-from #:eikonal.harness.native.tool-subagent
                #:+subagent-model-selection-service-name+
                #:make-subagent-model-selection-config
                #:make-subagent-model-selection-preference-config
                #:make-tool-subagent-service)
  (:import-from #:eikonal.harness.native.tool-subagent-control
                #:make-tool-subagent-control-service
                #:make-tool-subagent-list-agents-service)
  (:import-from #:eikonal.harness.native.host
                #:host-service)
  (:export
   #:optional-host-service
   #:collect-subagent-services
   #:mount-native-subagent-runtime
   #:mount-native-model-selection-config
   #:mount-native-tool-subagent
   #:mount-native-tool-subagent-control
   #:mount-native-tool-subagent-list-agents))
