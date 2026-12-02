;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with a
;;;; single source file and no service of its own.
;;;;
;;;; Three names are imported rather than written with a package prefix.  Two are
;;;; the constructors this plugin calls: CREATE-USER-MESSAGE builds the reminder
;;;; the guard injects, and JSON-STRINGIFY renders the canonical key and the
;;;; canonical arguments.  The third, +EMPTY-OBJECT+, is what an absent
;;;; configuration reads as on the wire, and the config resolver folds it away.
;;;;
;;;; CORDIS stays qualified in index.lisp, as the sibling guard package keeps it,
;;;; so the framework's shadowed names never reach this namespace.

(defpackage #:eikonal.harness.native.repeat-tool-reminder
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message
                #:message-source
                #:message-source-kind)
  (:import-from #:eikonal.harness.util.json
                #:json-stringify
                #:+empty-object+)
  (:export
   ;; the native service
   #:repeat-tool-reminder #:make-repeat-tool-reminder
   #:repeat-tool-reminder-on #:repeat-tool-reminder-disposers

   ;; configuration resolution, in the shape the plugin's CONFIG slot expects
   #:resolve-config
   #:validate-config

   ;; the refusals this module authors
   #:repeat-tool-reminder-error
   #:repeat-tool-reminder-error-code
   #:repeat-tool-reminder-error-message
   #:thresholds-empty-error
   #:threshold-invalid-error
   #:threshold-invalid-error-value
   #:thresholds-duplicate-error
   #:arguments-preview-chars-invalid-error
   #:arguments-preview-chars-invalid-error-value
   #:config-list-invalid-error
   #:config-list-invalid-error-key)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent
                #:execution-arguments
                #:execution-name))
