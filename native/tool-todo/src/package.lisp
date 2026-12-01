;;;; package.lisp --- a native todo_write tool

(defpackage #:eikonal.harness.native.tool-todo
  (:use #:cl
        #:eikonal.harness.native.service
        #:eikonal.harness.native.config)
  (:import-from #:eikonal.harness.core.tools
                #:define-tool
                #:execution-agent
                #:tool-runtime-register)
  (:import-from #:eikonal.harness.core.agent-loop
                #:agent-session)
  (:import-from #:eikonal.harness.core.session
                #:event-data
                #:event-type
                #:session-append
                #:todo-write-event-todos)
  (:import-from #:eikonal.harness.session.session-projection
                #:make-projection-definition)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export
   #:todo-config #:make-todo-config #:todo-config-max-items
   #:todo-tool #:make-todo-tool
   #:todo-tool-registry #:todo-tool-configuration #:todo-tool-todos
   #:todo-tool-disposer #:todo-tool-recorder
   #:todo-tool-projections #:todo-tool-projection-handle
   #:todos-projection-definition #:todos-state-schema #:todos-fold
   #:+todo-write-tool-name+ #:+todo-statuses+))
