;;;; package.lisp --- test package definition

(defpackage #:dsh.skill.tool-workspace-dependencies/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.skill.tool-workspace-dependencies
                #:primary-runtime-error
                #:primary-runtime-error-message
                #:parse-primary-runtime
                #:workspace-dependency-paths)
  (:export #:run-tests #:runtime-suite))
