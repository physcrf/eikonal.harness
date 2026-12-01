;;;; package.lisp --- a native fs_read tool

(defpackage #:eikonal.harness.native.tool-fs
  (:use #:cl
        #:eikonal.harness.native.service
        #:eikonal.harness.native.config)
  (:import-from #:eikonal.harness.core.tools
                #:define-tool
                #:execution-signal
                #:tool-runtime-register)
  (:import-from #:eikonal.harness.fs.fs
                #:file-system
                #:file-system-read-text
                #:file-system-resolve
                #:file-system-stat
                #:fs-info-size
                #:fs-target-display-path
                #:make-fs-error
                #:+fs-too-large-code+)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export
   #:fs-config #:make-fs-config #:fs-config-max-bytes
   #:fs-read-tool #:make-fs-read-tool
   #:fs-read-tool-filesystem #:fs-read-tool-configuration
   #:+fs-read-tool-name+))
