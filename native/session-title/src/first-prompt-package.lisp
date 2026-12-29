;;;; package.lisp --- package definition
;;;;
;;;; Upstream is one npm package with one source file that exports `name',
;;;; `inject', `Config', and `apply'.  A Common Lisp plugin is one DEFPLUGIN, so
;;;; the four are the plugin's declaration and the installer it names; the
;;;; package re-exports the name, the inject list, the configuration, and the installer
;;;; for the suite and for a host that composes the plugin by hand.
;;;;
;;;; This package also owns the shared model-backed title policy that used to be
;;;; `EIKONAL.HARNESS.SESSION.SESSION-TITLE-LLM'.  That legacy system is retired and
;;;; its only consumer was this provider, so the policy, its condition family,
;;;; and its configuration helpers live here under their original names.
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix: the title seam the service key, the provider registration, the
;;;; request vocabulary, and the normalizer, the session seam the appender and
;;;; the id reader, the llm seam the message builder, the stream, the block
;;;; assembler, the finish readers, and the harness error, the json seam the
;;;; framing writer, and the timeout seam the deadline that replaces
;;;; `deadline()'.

(defpackage #:eikonal.harness.native.session-title-first-prompt-llm
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig
    #:schema-min
    #:schema-number
    #:schema-object
    #:schema-required
    #:schema-step
    #:schema-string)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:session-append
                #:session-id)
  (:import-from #:eikonal.harness.native.session-title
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
                #:make-llm-error
                #:llm)
  (:import-from #:eikonal.harness.util.json
                #:json-stringify)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-reason
                #:deadline-dispose
                #:deadline-signal
                #:make-deadline)
  (:export
   ;; this plugin
   #:+first-prompt-plugin-name+
   #:+first-prompt-inject+
   #:first-prompt-config
   #:make-first-prompt-config
   #:first-prompt-config-target-words
   #:first-prompt-config-target-cjk-characters
   #:first-prompt-config-max-input-bytes
   #:first-prompt-config-max-output-tokens
   #:first-prompt-config-timeout-ms
   #:first-prompt-config-provider
   #:first-prompt-config-model
   #:session-title-first-prompt-select-messages
   #:apply-session-title-first-prompt-llm
   #:first-prompt-service #:make-first-prompt-service
   #:first-prompt-service-context #:first-prompt-service-configuration
   #:session-title-first-prompt-llm

   ;; the shared model-backed title policy
   #:+session-title-timeout-code+
   #:+session-title-llm-config-schema+
   #:session-title-llm-config-fields
   #:resolve-session-title-llm-config
   #:register-session-title-llm-provider
   #:generate-session-title-with-llm

   ;; the refusals this module authors itself
   #:session-title-llm-error
   #:session-title-llm-error-message))
