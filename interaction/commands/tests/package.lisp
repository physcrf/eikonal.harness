;;;; package.lisp --- test package
;;;;
;;;; The source package is used, because the service, its readers, the parser,
;;;; and the five condition families are resolved by the names a consumer would
;;;; read.
;;;;
;;;; EIKONAL.HARNESS.CORE.AGENT is imported from rather than used: the registry reads the
;;;; live agent's identity and session, and USE would adopt the whole agent
;;;; vocabulary into this namespace.  EIKONAL.HARNESS.CORE.SCOPE mints the agent-scoped
;;;; contexts the shadowing cases register through.  EIKONAL.HARNESS.ATTACHMENT.ATTACHMENT
;;;; supplies the store the command-attachment cases subclass, and
;;;; EIKONAL.HARNESS.UTIL.TIMEOUT the abort signal the platform would have given the
;;;; original.

(defpackage #:eikonal.harness.interaction.commands/tests
  (:use #:cl #:fiveam #:cordis
        #:eikonal.harness.interaction.commands
        #:eikonal.harness.core.session)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-session)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-ctx
                #:scope-dispose)
  (:import-from #:eikonal.harness.attachment.attachment
                #:attachment-store
                #:attachment-store-image-limits
                #:attachment-store-save-image
                #:attachment-store-validate-image
                #:save-image-attachment-media-type
                #:save-image-attachment-name)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export #:run-tests))
