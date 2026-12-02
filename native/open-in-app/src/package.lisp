;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.native.open-in-app
  (:use #:cl)
  (:export
   #:expand-candidate
   #:expand-registry-value
   #:parse-registry-dump
   #:+app-paths-roots+
   #:+uninstall-roots+
   #:+path-token+))
