;;;; package.lisp --- test package
;;;;
;;;; The source package is used, not imported from: the seam is resolved by the
;;;; name a consumer would read, so the test has to reach that same name.  The
;;;; agent vocabulary is imported instead, because EIKONAL.HARNESS.CORE.AGENT exports
;;;; UNIMPLEMENTED-OPERATION-ERROR as this package does and `use' would make the
;;;; two collide.

(defpackage #:eikonal.harness.terminal.terminal/tests
  (:use #:cl #:fiveam #:eikonal.harness.terminal.terminal)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent
                #:agent-ctx
                #:agent-registry
                #:agent-registry-get
                #:agent-registry-register)
  (:import-from #:eikonal.harness.native.session
                #:session-create)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:abort-signal-reason
                #:make-abort-signal)
  (:export #:run-tests))
