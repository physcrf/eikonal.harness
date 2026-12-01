;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.session.tool-working-directory
  (:use #:cl)
  (:import-from #:schemastery
                #:schema-object #:schema-default #:schema-string #:schema-validate)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-runtime-register)
  (:import-from #:eikonal.harness.session.working-directory
                #:+working-directory-service-name+
                #:working-directory-agent-required-error
                #:working-directory-service
                #:working-directory-service-ensure
                #:working-directory-service-set)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export #:register-tool-working-directory
   #:+tool-name+
   #:+config-schema+
   #:resolve-tool-name
   #:+description+)
  (:import-from #:eikonal.harness.core.tools
                #:execution-agent
                #:execution-signal))
