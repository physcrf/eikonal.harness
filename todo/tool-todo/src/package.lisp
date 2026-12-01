;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package.  Two of its
;;;; source files carry no runtime content: `client.ts' re-exports `types.ts', and
;;;; `types.ts' is the declaration-merge home of the `todos' projection key — both
;;;; are dropped (see INDEX.LISP's header).
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix.  Two names are the service keys a context matches by symbol identity,
;;;; so they must be the very symbols the providing packages intern: `tools' from
;;;; EIKONAL.HARNESS.CORE.TOOLS and `sessionProjections' from EIKONAL.HARNESS.SESSION.SESSION-PROJECTION.
;;;; The harness error base is imported for the same reason the sibling tool
;;;; packages import it: the refusals here extend it and read its code and message
;;;; through the same readers.
;;;;
;;;; CORDIS and SCHEMASTERY stay qualified in the source files, as the sibling
;;;; service packages keep the first two, so the framework's shadowed names never
;;;; reach this namespace.

(defpackage #:eikonal.harness.todo.tool-todo
  (:use #:cl)
  (:import-from #:eikonal.harness.llm.llm
                #:define-harness-error
                #:harness.error
                #:harness.error.code
                #:harness.error.message)
  (:import-from #:eikonal.harness.core.session
                #:event-data
                #:event-seq
                #:event-type
                #:session-append
                #:session-events
                #:todo-write-event-todos)
  (:import-from #:eikonal.harness.core.agent
                #:agent-session)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-runtime-get
                #:tool-runtime-register
                #:tool-runtime-schemas)
  (:import-from #:eikonal.harness.session.session-projection
                #:+session-projections-service-name+
                #:make-projection-definition
                #:session-projection-registry-register)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-stringify)
  (:export
   ;; the Cordis plugin
   #:tool-todo
   #:apply-tool-todo
   #:validate-config

   ;; the plugin's names, defaults, and projection unit
   #:+tool-todo-name+
   #:+tool-todo-inject+
   #:+todo-write-tool-name+
   #:+config-schema+
   #:+todo-statuses+
   #:+todos-projection-definition+
   #:todo-write-description

   ;; the refusals this module authors itself
   #:tool-todo-error
   #:tool-todo-error-code
   #:tool-todo-invalid-argument-error
   #:tool-todo-agent-required-error)
  (:import-from #:eikonal.harness.core.tools
                #:execution-agent))
