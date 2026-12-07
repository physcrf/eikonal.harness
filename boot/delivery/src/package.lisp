;;;; package.lisp --- the image deployment entry and its build
;;;;
;;;; This system owns the one thing neither profile driver owns: the process an
;;;; image becomes.  EIKONAL.HARNESS.BOOT.STANDARD-DRIVER mounts the composition
;;;; and reports it; this system turns that composition into an executable
;;;; `save-lisp-and-die' image, gives the image a command line, and keeps a dev
;;;; variant attachable through Slynk.
;;;;
;;;; Nothing here is loaded at image start: the image is saved after this system
;;;; and the standard driver are compiled, and ENTRY-POINT calls the driver's
;;;; already-compiled functions.  ASDF is not part of the startup path.

(defpackage #:eikonal.harness.boot.delivery
  (:use #:cl)
  (:export
   ;; the image itself
   #:*image-kind*
   #:image-kind
   #:image-build-info
   #:entry-point
   #:main
   ;; the command line and its configuration file
   #:+usage+
   #:+config-file-keys+
   #:parse-options
   #:read-config-file
   #:config-options
   ;; the debug policy seam (P4)
   #:*debug-policy*
   #:*debug-policy-installer*
   #:*start-function*
   #:debug-policy
   #:install-debug-policy
   #:lock-native-packages
   #:start-slynk
   ;; building
   #:checkout-root
   #:default-image-path
   #:build-image
   #:build-prod-image
   #:build-dev-image))
