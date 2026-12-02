;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose only
;;;; file carries the tool definition.  Everything the module publishes is
;;;; exported from here.
;;;;
;;;; Three neighbour vocabularies are imported rather than used, the way
;;;; EIKONAL.HARNESS.NATIVE.TOOLS imports what it reads: this module builds on the tool
;;;; definition DSL and the registry it registers against, asks through the
;;;; user-questions seam, and reads its arguments and writes its value with the
;;;; shared JSON model, and `use' would adopt the whole of each.

(defpackage #:eikonal.harness.native.tool-ask-user
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-runtime-register
                #:tool-definition-plist
                #:tool-argument-raw)
  (:import-from #:eikonal.harness.native.user-questions
                #:+user-questions-service-name+
                #:user-question-service-ask)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-stringify)
  (:export
   #:+timed-wait-parameter+
   #:+timed-ask-user-description+
   #:+pending-notice+
   #:validate-timed-timeout
   #:validate-question-ids
   #:timed-parameters-spec
   #:timed-output-schema-spec
   #:is-timed-ask-user-question-schema
   ;; the tool
   #:+tool-name+
   #:ask-user-tool-definition
   #:ask-user-tool-service #:make-ask-user-tool-service
   #:ask-user-tool-registry #:ask-user-tool-context
   #:ask-user-tool-questions #:ask-user-tool-disposer

   ;; the plugin
   #:tool-ask-user)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent
                #:execution-signal))
