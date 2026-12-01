;;;; package.lisp --- a native todo_write tool

(defpackage #:eikonal.harness.native.tool-todo
  (:use #:cl
        #:eikonal.harness.native.service
        #:eikonal.harness.native.config)
  (:import-from #:eikonal.harness.core.tools
                #:define-tool
                #:tool-runtime-register)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export
   #:todo-config #:make-todo-config #:todo-config-max-items
   #:todo-tool #:make-todo-tool
   #:todo-tool-registry #:todo-tool-configuration #:todo-tool-todos
   #:todo-tool-disposer
   #:+todo-write-tool-name+ #:+todo-statuses+))
