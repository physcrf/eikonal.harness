;;;; package.lisp --- test package

(defpackage #:eikonal.harness.compaction.compaction-image-offload/tests
  (:use #:cl #:fiveam #:eikonal.harness.core.session #:eikonal.harness.llm.llm
        #:eikonal.harness.compaction.compaction-image-offload #:eikonal.harness.util.values)
  (:import-from #:eikonal.harness.util.json
                #:json-stringify)
  (:import-from #:eikonal.harness.core.agent
                #:agent-registry)
  (:export #:run-tests))
