;;;; package.lisp --- package definition
;;;;
;;;; The system name and the package name are the same dotted string, as they are
;;;; for every other system in this port.  The name is the directory's, which is
;;;; the plugin name the original registers under.

(defpackage #:cordis-logger-console
  (:use #:cl)
  (:export
   #:logger-console
   #:make-console-exporter))
