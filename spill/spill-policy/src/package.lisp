;;;; package.lisp --- package definition

(defpackage #:dsh.spill.spill-policy
  (:use #:cl)
  (:import-from #:dsh.util.output-retention
                #:describe-omitted)
  (:import-from #:dsh.spill.spill
                #:spill-ref-locator
                #:spill-ref-retrieval-hint
                #:spill-store
                #:save-text)
  (:import-from #:dsh.llm.llm
                #:attachment-store-image-host-path
                #:create-user-message
                #:filesystem-process-path-from-host-path
                #:llm
                #:llm-image-request-pricing
                #:resolve-image-attachment-access)
  (:import-from #:dsh.llm.token-meter
                #:estimate-content)
  (:import-from #:dsh.core.agent
                #:agent-session)
  (:import-from #:dsh.core.tools
                #:+tool-runtime-service-name+)
  (:import-from #:dsh.core.session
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
   #:has-spill-notice))
