;;;; package.lisp --- package definition
;;;;
;;;; P3 migration of eikonal.harness.ssh.ssh-helper-runtime.  The package is renamed to eikonal.harness.native.ssh-helper-runtime, so the
;;;; condition classes, the structure, and every exported key this module owns
;;;; are re-homed here rather than in the legacy package.  There is no bridge:
;;;; a consumer loads this system by its native name and reads the native
;;;; package's symbols directly.

(defpackage #:eikonal.harness.native.ssh-helper-runtime
  (:use #:cl)
  (:export
   #:+helper-not-packaged-message+
   #:+ptc-entry-variable+
   #:+runner-entry-variable+
   #:helper-runtime-entry
   #:helper-runtime-consumed-variables))
