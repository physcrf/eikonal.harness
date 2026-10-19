;;;; package.lisp --- package definition

(defpackage #:dsh.session.tool-working-directory
  (:use #:cl)
  (:import-from #:dsh.core.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-runtime-register)
  (:import-from #:dsh.session.working-directory
                #:+working-directory-service-name+
                #:working-directory-agent-required-error
                #:working-directory-service
                #:working-directory-service-ensure
                #:working-directory-service-set)
  (:import-from #:dsh.util.json
                #:json-object-field)
  (:export #:register-tool-working-directory
   #:+tool-name+
   #:+description+))
