;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with a
;;;; single source file (TYPES.TS declares only types, which a Common Lisp
;;;; package does not have).
;;;;
;;;; Every name the module reaches across a seam is imported rather than written
;;;; with a package prefix, because each is the symbol a context matches a
;;;; service by, or the name a session reader is called by, and two packages
;;;; spelling the same name intern two different symbols: the session store and
;;;; the events one session is read through, the request-field registry an
;;;; official DeepSeek request is contributed to, and the position admitters a
;;;; watermark is validated with.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE and DEACTIVATE are specializations, and the service's
;;;; constructor and readers are exported for the composition root that states
;;;; the hosted rule.  CORDIS stays qualified in index.lisp, as
;;;; the sibling service packages keep it, so the framework's shadowed names
;;;; never reach this namespace; the schema operators are imported from
;;;; EIKONAL.HARNESS.NATIVE.CONFIG.

(defpackage #:eikonal.harness.native.session-log-deepseek
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:schema-boolean
    #:schema-default
    #:schema-object
    #:schema-validate
    #:validation-error)
  (:import-from #:eikonal.harness.util.json
                #:json-null-p)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:session-store-get
                #:session-id
                #:session-header
                #:session-header-version
                #:session-header-id
                #:session-header-created-at
                #:session-header-cwd
                #:session-header-parent-session
                #:session-header-is-seeded-p
                #:session-header-origin
                #:session-header-delegation-depth
                #:session-header-agent-preset
                #:session-next-seq
                #:session-at
                #:session-events
                #:session-append
                #:session-inherited-event-count
                #:event-type
                #:event-seq
                #:event-time
                #:event-data
                #:delivery-accepted-event-session-format-version
                #:event-ignorable
                #:event-surface-op
                #:event-source-event-seqs
                #:session-seq
                #:known-session-event-type-p
                #:replace-surface-op-p
                #:surface-op-start-seq
                #:surface-op-end-seq
                #:invalid-log-position-error)
  (:import-from #:eikonal.harness.native.deepseek-llm-api-extensions
                #:api-extension-register
                #:api-extension-request-session-id)
  (:export
   ;; the module's own names
   #:+session-log-deepseek-name+
   #:+session-log-deepseek-inject+
   #:+session-log-field-name+

   ;; the incremental watermark fold
   #:accepted-through

   ;; the configuration and its resolution
   #:+config-schema+
   #:validate-config
   #:resolve-session-log-deepseek-config

   ;; the installer and the native service
   #:apply-session-log-deepseek
   #:session-log-deepseek-service #:make-session-log-deepseek-service
   #:session-log-deepseek-service-context #:session-log-deepseek-service-store
   #:session-log-deepseek-service-configuration
   #:session-log-deepseek-service-disposers

   ;; the refusals this module authors itself
   #:session-log-deepseek-error
   #:session-log-deepseek-error-code
   #:session-log-deepseek-error-message
   #:missing-event-error
   #:missing-event-error-index
   #:missing-event-error-length
   #:malformed-acceptance-format-version-error
   #:malformed-acceptance-format-version-error-seq
   #:malformed-acceptance-watermark-error
   #:malformed-acceptance-watermark-error-seq))
