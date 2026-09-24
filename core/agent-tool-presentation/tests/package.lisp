;;;; package.lisp --- test package
;;;;
;;;; CORDIS, DSH.CORE.TOOLS, and DSH.CORE.SCOPE are used rather than qualified,
;;;; because every case mounts plugins, mints a scope, and reads the registry's
;;;; view; the remaining neighbours are imported by name, because what these
;;;; cases read from them is a handful of entry points.

(defpackage #:dsh.core.agent-tool-presentation/tests
  (:use #:cl #:fiveam #:cordis #:dsh.core.tools #:dsh.core.scope)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-assemble)
  (:import-from #:dsh.core.agent
                #:agent)
  (:import-from #:dsh.core.session
                #:session-create)
  (:import-from #:dsh.util.json
                #:json-object-field)
  (:import-from #:dsh.ptc-runtime.ptc-runtime
                #:+ptc-runtime-service-name+
                #:ptc-runtime
                #:ptc-runtime-language
                #:ptc-runtime-isolation
                #:ptc-runtime-resolve
                #:ptc-runtime-run)
  (:import-from #:dsh.core.agent-tool-presentation
                #:tool-presentation
                #:+config-schema+)
  (:export #:run-tests))