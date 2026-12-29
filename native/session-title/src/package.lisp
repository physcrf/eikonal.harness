;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with five
;;;; source files: `index.ts' carries the service and the projection definitions,
;;;; `normalize.ts' the text cleaning and UTF-8 truncation, `types.ts' the pure
;;;; declarations, `client.ts' a pure re-export, and `invariant.ts' the companion
;;;; this port does not carry.  A Common Lisp package has no subpath exports, so
;;;; everything the module publishes is exported from here.  `client.ts' and
;;;; `types.ts' are folded in; `invariant.ts' is not ported.
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix: the session seam the event readers, the appender, the store, and its
;;;; service name, the projection seam the definition builder, the registration
;;;; call, the state reader, and the handle disposer, the llm seam the agent-loop
;;;; request marker, and the timeout seam the abort signals that replace
;;;; `AbortController'.
;;;;
;;;; The package is the native port's own, and the native service protocol is USEd
;;;; because this module defines one service whose ACTIVATE and DEACTIVATE are
;;;; specializations.  The service key, the projection keys, the conditions, the
;;;; configuration, and every operation live here; nothing is imported
;;;; from another session-title module.
;;;;
;;;; HOST is imported for one facility only
;;;;     The fiber the native active flag replaces in the liveness read.  No
;;;;     service is resolved through a runtime name lookup, and the native
;;;;     service takes its context, listeners, and warning sink as constructor
;;;;     arguments rather than reading a logger or a framework slot.

(defpackage #:eikonal.harness.native.session-title
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig
    #:schema-const
    #:schema-min
    #:schema-natural
    #:schema-number
    #:schema-object
    #:schema-step
    #:schema-string
    #:schema-transform
    #:schema-union
    #:validation-error)
  (:import-from #:host
                #:context-fiber)
  (:import-from #:eikonal.harness.native.agent
                #:agent-registry-turn-boundary-of)
  (:import-from #:eikonal.harness.util.values
                #:assert-never
                #:deep-freeze)
  (:import-from #:eikonal.harness.util.json
                #:json-null-p)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal
                #:abort-signal-p
                #:make-abort-signal
                #:abort-signal-aborted-p
                #:abort-signal-reason
                #:abort-signal-abort
                #:fuse-abort-signals)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:event-data
                #:event-seq
                #:event-time
                #:event-type
                #:session-append
                #:session-events
                #:session-header
                #:session-header-parent-session
                #:session-id
                #:session-request-header
                #:session-store-get
                #:session-title-event-title)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:make-projection-definition
                #:projection-handle-dispose
                #:projection-handle-state-of
                #:session-projection-registry-register
                #:session-projection-registry-state-of)
  (:import-from #:eikonal.harness.native.llm
                #:is-agent-loop-request)
  (:export
   ;; protocol constants
   #:+session-title-service-name+
   #:+title-projection-key+
   #:+title-input-projection-key+
   #:+first-prompt-mode+
   #:+all-prompts-mode+
   #:+max-safe-integer+

   ;; the projection declarations and the configuration
   #:session-title-config
   #:make-session-title-config
   #:session-title-config-fallback-max-words
   #:session-title-config-fallback-max-bytes
   #:session-title-config-max-title-bytes
   #:+title-projection-schema+
   #:+title-input-state-schema+
   #:+title-projection-definition+
   #:+title-input-projection-definition+

   ;; normalization and the pure fold
   #:truncate-title-utf8
   #:normalize-session-title
   #:fallback-session-title
   #:fold-session-title

   ;; provider identity, registration, and call vocabulary
   #:session-title-provider-id
   #:session-title-provider-identity
   #:session-title-provider-automatic
   #:session-title-provider-generate
   #:make-session-title-provider
   #:session-title-request-session
   #:session-title-request-messages
   #:session-title-request-route
   #:session-title-request-signal
   #:session-title-result-title
   #:session-title-result-message-seqs
   #:session-title-result-model

   ;; the snapshot and its source
   #:session-title-snapshot-p
   #:session-title-snapshot-title
   #:session-title-snapshot-message-seqs
   #:session-title-snapshot-source
   #:session-title-snapshot-event-seq
   #:session-title-snapshot-updated-at
   #:session-title-source-kind
   #:session-title-source-provider
   #:session-title-source-model

   ;; the native service, its constructor arguments, and the row's inject spelling
   #:+session-title-inject+
   #:session-title-service
   #:make-session-title-service
   #:session-title-service-context
   #:session-title-service-store
   #:session-title-service-projections
   #:session-title-service-on
   #:session-title-service-on-prepend
   #:session-title-service-warn
   #:session-title-service-agents
   #:session-title-service-configuration
   #:session-title-service-resolved
   #:session-title-service-registration
   #:session-title-service-title-handle
   #:session-title-service-title-input-handle
   #:session-title-service-work
   #:session-title-service-lifetime

   ;; the consumer-facing operations, under their legacy names
   #:session-title-get
   #:session-title-rename
   #:session-title-refresh
   #:session-title-register
   #:resolve-session-title-config

   ;; the refusals this module authors itself
   #:session-title-error
   #:session-title-error-message
   #:session-title-error-code
   #:session-title-invalid-error))
