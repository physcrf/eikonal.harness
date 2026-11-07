;;;; package.lisp --- test package
;;;;
;;;; CORDIS, EIKONAL.HARNESS.CORE.TOOLS, and EIKONAL.HARNESS.CORE.SCOPE are used rather than qualified,
;;;; because every case mounts plugins, mints a scope, and reads the registry's
;;;; view; the remaining neighbours are imported by name, because what these
;;;; cases read from them is a handful of entry points.

(defpackage #:eikonal.harness.core.agent-tool-presentation/tests
  (:use #:cl #:fiveam #:cordis #:eikonal.harness.core.tools #:eikonal.harness.core.scope)
  (:import-from #:eikonal.harness.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-assemble)
  (:import-from #:eikonal.harness.core.agent
                #:agent)
  (:import-from #:eikonal.harness.core.session
                #:session-create)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.ptc-runtime.ptc-runtime
                #:+ptc-runtime-service-name+
                #:ptc-runtime
                #:ptc-runtime-language
                #:ptc-runtime-isolation
                #:ptc-runtime-resolve
                #:ptc-runtime-run)
  (:import-from #:eikonal.harness.core.agent-tool-presentation
                #:tool-presentation
                #:+config-schema+)
  (:export #:run-tests))
