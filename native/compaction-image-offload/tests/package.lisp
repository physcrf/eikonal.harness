;;;; package.lisp --- test package
;;;;
;;;; The fixture mounts the native session store and agent registry, the native
;;;; projection registry through the test-support helper, then the native
;;;; image-offload service through the compat bridge.  HOST-SERVICE resolves the
;;;; two service instances the constructor takes; LISTENER-CAPABILITY is the
;;;; host's listener sink.  The service publishes nothing back to the tree
;;;; (`:provide nil`), so a fixture keeps its fiber and reads the store directly.

(defpackage #:eikonal.harness.native.compaction-image-offload/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.session #:eikonal.harness.native.llm
        #:eikonal.harness.native.compaction-image-offload #:eikonal.harness.util.values)
  (:import-from #:eikonal.harness.util.json
                #:json-stringify)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent-registry)
  (:import-from #:eikonal.harness.native.compat
                #:host-service
                #:listener-capability
                #:native-context-plugin)
  (:export #:run-tests))
