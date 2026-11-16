;;;; package.lisp --- package definition for the DEFCONFIG resolved-view macro
;;;;
;;;; DEFCONFIG lives below the settings service so a leaf system can generate a
;;;; config view without pulling the service, its provider, or its file layer.
;;;; See docs/lispification-status.md §10.3.

(defpackage #:eikonal.harness.settings.config
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export #:defconfig))
