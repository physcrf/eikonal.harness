;;;; package.lisp --- test package
;;;;
;;;; The source suite used CORDIS-TIMER directly and mounted the `timer' plugin.
;;;; This suite uses the native package and mounts TIMER-SERVICE through the
;;;; native host.  The bridge names are imported one by one rather than
;;;; adopting the whole CORDIS package, because the cases only mount a plugin,
;;;; dispose its fiber, and resolve the provided instance.

(defpackage #:eikonal.harness.native.timer/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.timer)
  (:import-from #:host
                #:fiber-dispose
                #:make-context)
  (:import-from #:eikonal.harness.native.host
                #:host-service)
  (:export #:run-tests #:timer-suite))
