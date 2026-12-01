;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with one
;;;; source file.  What another seam owns is imported rather than reached through
;;;; a package prefix: the session seam the appender and the id reader, the title
;;;; seam the provider registration, the request vocabulary, and the normalizer,
;;;; the llm seam the message builder, the stream, the block assembler, the finish
;;;; readers, and the harness error, the json seam the framing writer, and the
;;;; timeout seam the deadline that replaces `deadline()'.

(defpackage #:eikonal.harness.session.session-title-llm
  (:use #:cl)
  (:import-from #:eikonal.harness.core.session
                #:session-append
                #:session-id)
  (:import-from #:eikonal.harness.session.session-title
                #:+max-safe-integer+
                #:+session-title-service-name+
                #:normalize-session-title
                #:session-title-provider-id
                #:session-title-register
                #:session-title-request-messages
                #:session-title-request-route
                #:session-title-request-session
                #:session-title-request-signal)
  (:import-from #:eikonal.harness.native.llm
                #:assembler-blocks
                #:assembler-finish
                #:assembler-push
                #:content-block-type
                #:make-user-message
                #:finish-reason-failure
                #:finish-reason-kind
                #:llm-failure-code
                #:llm-failure-message
                #:llm-stream
                #:make-block-assembler
                #:make-llm-error)
  (:import-from #:eikonal.harness.util.json
                #:json-stringify)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-reason
                #:deadline-dispose
                #:deadline-signal
                #:make-deadline)
  (:export
   ;; capability constants
   #:+session-title-timeout-code+

   ;; the shared configuration
   #:+session-title-llm-config-schema+
   #:session-title-llm-config-fields
   #:resolve-session-title-llm-config

   ;; the provider policy
   #:register-session-title-llm-provider
   #:generate-session-title-with-llm

   ;; the refusals this module authors itself
   #:session-title-llm-error
   #:session-title-llm-error-message))
