;;;; package.lisp --- test package definition
;;;;
;;;; The native package is used, because the service, the tool, the outcome
;;;; vocabulary, and the configuration validator are resolved by the names a
;;;; consumer would read.  CORDIS is used, as the sibling native suites use it,
;;;; because the fixtures mount cordis plugins and the native host, and the
;;;; tool registry's execution entry point is imported rather than adopted.

(defpackage #:eikonal.harness.native.tool-workflow/tests
  (:use #:cl #:fiveam #:host #:eikonal.harness.native.tool-workflow)
  (:import-from #:eikonal.harness.native.tools
                #:tool-runtime-execute
                #:tool-runtime-get
                #:tool-runtime-schemas)
  (:import-from #:eikonal.harness.native.system-prompt
                #:system-prompt)
  (:import-from #:eikonal.harness.native.host
                #:host-service)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal)
  (:export #:run-tests #:tool-workflow-suite))
