;;;; package.lisp --- package definition

(defpackage #:dsh.skill.tool-workspace-dependencies
  (:use #:cl)
  (:import-from #:dsh.util.json
                #:+empty-object+
                #:json-object-field
                #:json-object-p)
  (:export
   #:primary-runtime-error
   #:primary-runtime-error-message
   #:parse-primary-runtime
   #:workspace-dependency-paths))
