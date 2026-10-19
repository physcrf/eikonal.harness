;;;; package.lisp --- package definition

(defpackage #:dsh.spill.spill-policy/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.spill.spill-policy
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
  (:import-from #:dsh.spill.spill
                #:spill-store
                #:save-text)
  (:import-from #:dsh.core.session
                #:session-create)
  (:import-from #:dsh.core.agent
                #:agent-session)
  (:import-from #:dsh.core.tools
                #:+tool-runtime-service-name+)
  (:export #:run-tests #:spill-policy-suite))
