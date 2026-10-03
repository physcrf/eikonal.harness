;;;; package.lisp --- test package definition
;;;;
;;;; Both source packages are used, not imported from, because a spec reaches the
;;;; seam's own readers and the backend's helpers side by side, exactly as the
;;;; local backend's suite does.  The sandbox policy service and the projection
;;;; registry it requires are reached through the framework's own context API.

(defpackage #:dsh.fs.fs-sandbox/tests
  (:use #:cl #:fiveam #:dsh.fs.fs-sandbox #:dsh.fs.fs #:dsh.fs.fs-local)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-get
                #:fiber-state
                #:fiber-await
                #:fiber-dispose)
  (:import-from #:dsh.sandbox.sandbox
                #:canonical-path
                #:writable-roots)
  (:import-from #:dsh.sandbox.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy-default-mode)
  (:export #:run-tests))