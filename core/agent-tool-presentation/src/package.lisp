;;;; package.lisp --- package definition
;;;;
;;;; The plugin is almost the whole contract: a composition row names it and
;;;; states one mode.  The mode vocabulary, the presentation entry point, and the
;;;; two service names are imported from the packages that own them, because a
;;;; service is matched by its own symbol and a presentation is the same keyword
;;;; the registry's ladder speaks.  The configuration schema is exported for the
;;;; same reason the original exports `Config': a caller validating a row against
;;;; the module's own shape has a name for it, and the mount path runs it anyway.

(defpackage #:eikonal.harness.core.agent-tool-presentation
  (:use #:cl)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:+tool-presentation-modes+
                #:tool-runtime-present-as)
  (:import-from #:eikonal.harness.ptc-runtime.ptc-runtime
                #:+ptc-runtime-service-name+)
  (:export
   #:tool-presentation
   #:+config-schema+))
