;;;; package.lisp --- package definition
;;;;
;;;; The one package this system defines.  It reads the message-projection
;;;; protocol and the session log from EIKONAL.HARNESS.CORE.SESSION, the LLM failure
;;;; vocabulary and the agent/session service names its recovery listeners match
;;;; on, and the two value helpers it needs from EIKONAL.HARNESS.UTIL.VALUES; each is imported
;;;; rather than `:use'd, because a handful of names is not a vocabulary to adopt
;;;; wholesale (the reading EIKONAL.HARNESS.CORE.SESSION and EIKONAL.HARNESS.SESSION.SESSION-PROJECTION
;;;; already take).
;;;;
;;;; The empty-object keyword is not imported: this package's one durable value
;;;; is a targets array, and the predicate that validates a record refuses the
;;;; empty object on its own terms rather than spelling it.

(defpackage #:eikonal.harness.compaction.compaction-image-offload
  (:use #:cl)
  (:import-from #:eikonal.harness.util.values
                #:deep-freeze)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-reason)
  (:import-from #:eikonal.harness.core.session
                #:make-message-projection
                #:event-type
                #:event-data
                #:projection-context-nodes
                #:projection-context-events
                #:projection-context-base-seq
                #:projection-context-messages
                #:session
                #:session-at
                #:session-append
                #:session-derive-event-message
                #:session-surface
                #:surface-manager-nodes
                #:+sessions-service-name+
                #:session-store-register-message-projection)
  (:import-from #:eikonal.harness.core.agent
                #:+agents-service-name+
                #:agent-session)
  (:import-from #:eikonal.harness.llm.llm
                #:+image-offload-required-code+
                #:llm-error
                #:llm-error-failure
                #:llm-error-offload-images
                #:llm-failure-offload-images)
  (:export
   ;; index.ts: the plugin itself
   #:compaction-image-offload

   ;; project-message.ts: immutable application of one decision
   #:offload-message-images

   ;; projection.ts: the exact selection shape
   #:make-image-offload-target
   #:image-offload-target-seq
   #:image-offload-target-image-indexes

   ;; projection.ts: the exported pure interpreter
   #:+image-offload-projection+

   ;; image-offload.ts: selecting and recording the oldest retained occurrences
   #:offload-oldest-images

   ;; index.ts: the two recovery decisions
   #:offload-recover-request-error
   #:offload-recover-summary-error

   ;; the refusals this package authors itself
   #:image-offload-error
   #:image-offload-error-code
   #:image-offload-already-offloaded-error
   #:image-offload-already-offloaded-error-index
   #:image-offload-index-missing-error
   #:image-offload-index-missing-error-index
   #:image-offload-data-error
   #:image-offload-target-shape-error
   #:image-offload-duplicate-seq-error
   #:image-offload-duplicate-seq-error-seq
   #:image-offload-not-current-node-error
   #:image-offload-not-current-node-error-seq
   #:image-offload-target-type-error
   #:image-offload-target-type-error-seq
   #:image-offload-indexes-error))
