;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.spill.spill-policy
  (:use #:cl)
  (:import-from #:eikonal.harness.util.output-retention
                #:describe-omitted)
  (:import-from #:eikonal.harness.spill.spill
                #:spill-ref-locator
                #:spill-ref-retrieval-hint
                #:spill-store
                #:save-text)
  (:import-from #:eikonal.harness.llm.llm
                #:attachment-store-image-host-path
                #:create-user-message
                #:filesystem-process-path-from-host-path
                #:llm
                #:llm-image-request-pricing
                #:resolve-image-attachment-access)
  (:import-from #:eikonal.harness.llm.token-meter
                #:estimate-content)
  (:import-from #:eikonal.harness.core.agent
                #:agent-session)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+)
  (:import-from #:eikonal.harness.core.session
                #:session-header
                #:session-header-id
                #:session-request-header)
  (:export
   #:text-block-p
   #:apply-spill-policy
   #:check-config
   #:+config-schema+
   #:image-block-p
   #:retainable-block-p
   #:retained-content
   #:retained-content-head
   #:retained-content-tail
   #:retained-content-omitted-bytes
   #:retained-content-omitted-images
   #:retain-content
   #:format-spill-notice
   #:has-spill-notice)
  (:import-from #:eikonal.harness.core.tools
                #:execution-agent
                #:execution-call-id
                #:execution-name
                #:execution-parent))
