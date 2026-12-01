;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with a
;;;; single source file.
;;;;
;;;; Two service names are imported rather than written with a package prefix,
;;;; because each is the symbol a context matches a service by and two packages
;;;; writing the same spelling intern two different symbols: `tools' is the tool
;;;; registry this plugin wraps, and its live definitions are what the wrapper
;;;; reads the `timeout-ms' budget from.
;;;;
;;;; CORDIS stays qualified in index.lisp, as the sibling service packages keep
;;;; it, so the framework's shadowed names never reach this namespace.

(defpackage #:eikonal.harness.guard.timeout-policy
  (:use #:cl)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:tool-runtime-get)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.util.timeout
                #:deadline-dispose
                #:deadline-signal
                #:make-deadline
                #:timeout-of)
  (:export
   ;; the Cordis plugin
   #:timeout-policy
   #:apply-timeout-policy

   ;; the code this plugin owns, used both to classify its deadline and to stamp
   ;; the replacement result
   #:+tool-timeout+)
  (:import-from #:eikonal.harness.core.tools
                #:execution-agent
                #:execution-name
                #:execution-signal))
