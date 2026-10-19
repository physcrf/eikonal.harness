;;;; package.lisp --- package definition
;;;;
;;;; The provider vocabulary — a target, a version, an observation, a write
;;;; intent, a request — is re-used from EIKONAL.HARNESS.FS.FS rather than restated, because
;;;; the codes and the shapes must be the same ones a backend raises; only the
;;;; two it raises itself and the target readers it needs are imported.
;;;;
;;;; The plugin and the actor seam are exported.  The gate is not: a consumer
;;;; reaches this policy by loading the plugin and dispatching `fs/*`, which is
;;;; the whole contract, and nothing outside this package has a reason to touch
;;;; the recorded state directly.

(defpackage #:eikonal.harness.fs.fs-observation-policy
  (:use #:cl)
  (:import-from #:eikonal.harness.fs.fs
                #:make-fs-error
                #:+fs-not-observed-code+
                #:+fs-not-found-code+
                #:fs-target-target-key
                #:fs-target-display-path
                #:fs-observation-kind
                #:fs-observation-version)
  (:export
   #:fs-observation-policy
   #:fs-observation-owner))
