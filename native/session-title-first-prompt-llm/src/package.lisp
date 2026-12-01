;;;; package.lisp --- package definition
;;;;
;;;; Upstream is one npm package with one source file that exports `name',
;;;; `inject', `Config', and `apply'.  A Common Lisp plugin is one DEFPLUGIN, so
;;;; the four are the plugin's declaration and the installer it names; the
;;;; package re-exports the name, the inject list, the schema, and the installer
;;;; for the suite and for a host that composes the plugin by hand.

(defpackage #:eikonal.harness.native.session-title-first-prompt-llm
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.core.session
                #:+sessions-service-name+)
  (:import-from #:eikonal.harness.native.llm
                #:llm)
  (:import-from #:eikonal.harness.session.session-title
                #:+session-title-service-name+)
  (:import-from #:eikonal.harness.session.session-title-llm
                #:register-session-title-llm-provider
                #:session-title-llm-config-fields
                #:session-title-llm-error)
  (:export
   #:+first-prompt-plugin-name+
   #:+first-prompt-inject+
   #:+first-prompt-config-schema+
   #:validate-first-prompt-config
   #:session-title-first-prompt-select-messages
   #:apply-session-title-first-prompt-llm
   #:first-prompt-service #:make-first-prompt-service
   #:first-prompt-service-context #:first-prompt-service-configuration
   #:first-prompt-service-disposers
   #:session-title-first-prompt-llm))
