;;;; package.lisp --- the working-directory tool as a native service

(defpackage #:eikonal.harness.native.tool-working-directory
  (:use #:cl
        #:eikonal.harness.native.service
        #:eikonal.harness.native.config)
  (:import-from #:eikonal.harness.native.tools
                #:define-tool
                #:execution-agent
                #:execution-signal
                #:tool-runtime-register)
  (:import-from #:eikonal.harness.native.working-directory
                #:working-directory-service-ensure
                #:working-directory-service-set
                #:working-directory-agent-required-error
                #:+working-directory-service-name+)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export
   #:working-directory-tool-config #:make-working-directory-tool-config
   #:working-directory-tool-config-tool-name
   #:working-directory-tool #:make-working-directory-tool
   #:working-directory-tool-registry #:working-directory-tool-directory
   #:working-directory-tool-configuration
   #:+tool-name+ #:+description+
   #:+cd-description+ #:+cwd-description+))
