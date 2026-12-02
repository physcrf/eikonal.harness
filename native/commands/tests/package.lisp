;;;; package.lisp --- test package
;;;;
;;;; The native package is used, because the service, its readers, the parser,
;;;; and the five condition families are resolved by the names a consumer would
;;;; read.
;;;;
;;;; The compat bridge is imported because the fixture mounts the native service
;;;; through NATIVE-CONTEXT-PLUGIN with `:provide nil': the attachment store the
;;;; executor takes as a constructor argument is resolved with HOST-SERVICE, and
;;;; the warning sink is the host's logger, which the constructor takes instead
;;;; of looking a service up.
;;;;
;;;; EIKONAL.HARNESS.CORE.AGENT is imported from rather than used: the registry reads the
;;;; live agent's identity and session, and USE would adopt the whole agent
;;;; vocabulary into this namespace.  EIKONAL.HARNESS.CORE.SCOPE mints the agent-scoped
;;;; contexts the shadowing cases register through.  EIKONAL.HARNESS.ATTACHMENT.ATTACHMENT
;;;; supplies the store the command-attachment cases subclass, and
;;;; EIKONAL.HARNESS.UTIL.TIMEOUT the abort signal the platform would have given the
;;;; original.

(defpackage #:eikonal.harness.native.commands/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.native.commands
        #:eikonal.harness.native.session)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-session)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-ctx
                #:scope-dispose)
  (:import-from #:eikonal.harness.attachment.attachment
                #:+attachments-service-name+
                #:attachment-store
                #:attachment-store-image-limits
                #:attachment-store-save-image
                #:attachment-store-validate-image
                #:save-image-attachment-media-type
                #:save-image-attachment-name)
  (:import-from #:eikonal.harness.native.compat
                #:host-service
                #:native-context-plugin)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:cordis
                #:+log-warn+
                #:context-logger
                #:context-on
                #:context-plugin
                #:fiber-await
                #:fiber-dispose
                #:fiber-state
                #:logger-service-add-exporter
                #:logger-warn
                #:make-context
                #:make-exporter
                #:message-args)
  (:export #:run-tests))
