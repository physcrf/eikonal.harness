;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.spill.spill-policy/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.spill.spill-policy
                #:spill-policy
                #:retain-content
                #:retained-content-head
                #:retained-content-tail
                #:retained-content-omitted-bytes
                #:retained-content-omitted-images
                #:text-block-p
                #:image-block-p
                #:retainable-block-p
                #:format-spill-notice
                #:has-spill-notice)
  (:import-from #:eikonal.harness.spill.spill
                #:spill-store
                #:save-text)
  (:import-from #:eikonal.harness.core.session
                #:session-create)
  (:import-from #:eikonal.harness.core.agent
                #:agent-session)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+)
  (:export #:run-tests #:spill-policy-suite))
