;;;; package.lisp --- package definition
;;;;
;;;; The system name and the package name are the same dotted string, as they are
;;;; for every other system in this port, and the directory mirrors the upstream
;;;; path `packages/boot/cmdline`.

(defpackage #:eikonal.harness.boot.cmdline
  (:use #:cl)
  (:export
   #:+cmdline-args-key+ #:+app-exit-key+ #:+app-ready-key+
   #:provide-cmdline
   #:cmdline-args #:app-exit #:app-ready))
