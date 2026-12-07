;;;; package.lisp --- the observed-state gate as a native service

(defpackage #:eikonal.harness.native.fs-observation
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.fs
                #:make-fs-error
                #:+fs-not-observed-code+
                #:+fs-not-found-code+
                #:fs-target-target-key
                #:fs-target-display-path
                #:fs-observation-owner
                #:fs-observation-kind
                #:fs-observation-version)
  (:export
   #:fs-observation #:make-fs-observation
   #:fs-observation-on #:fs-observation-gate
   #:fs-observation-owner
   #:make-observed-state-gate
   #:gate-write-intent #:gate-edit-intent #:gate-delete-intent #:gate-observe
   #:gate-clear))
