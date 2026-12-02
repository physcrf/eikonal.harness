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
;;;; specializations.  Three names are shared with the legacy package on purpose:
;;;;
;;;;   +SESSION-TITLE-SERVICE-NAME+ is imported, not redefined
;;;;     It is the key a consumer imports to resolve the service by, and two
;;;;     packages spelling the same name intern two different symbols.  The
;;;;     adapter's `:provide' alist maps the native service to this exact symbol,
;;;;     so both sides must name one symbol.
;;;;
;;;;   the legacy accessors are specialized in INDEX.LISP
;;;;     The legacy package's exported operations are plain functions over ten
;;;;     generic slot accessors plus CORDIS:SERVICE-CTX.  Consumers still call
;;;;     those functions with whatever the tree provides under the service name;
;;;;     the compatibility methods at the end of INDEX.LISP make every one of them
;;;;     work on this class unchanged until consumers switch their imports to this
;;;;     package.
;;;;
;;;;   CORDIS is imported for the three facilities the legacy bridge still needs
;;;;     The fiber the native active flag replaces in the legacy liveness read,
;;;;     the logger the legacy warning path logs through, and the SERVICE-CTX
;;;;     accessor a legacy REGISTER puts its effect on.  No service is ever
;;;;     resolved through `cordis:context-get'.

(defpackage #:eikonal.harness.native.session-title
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:cordis
                #:context-fiber
                #:context-logger
                #:service-ctx)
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
  (:import-from #:eikonal.harness.core.session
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
  (:import-from #:eikonal.harness.session.session-title
                #:+session-title-service-name+)
  (:export
   ;; protocol constants
   #:+session-title-service-name+
   #:+title-projection-key+
   #:+title-input-projection-key+
   #:+first-prompt-mode+
   #:+all-prompts-mode+
   #:+max-safe-integer+

   ;; the projection declarations and the config schema
   #:+session-title-config-schema+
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
   #:session-title-service-disposers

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
