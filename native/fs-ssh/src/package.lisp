;;;; package.lisp --- package definition
;;;;
;;;; P3 migration of eikonal.harness.ssh.fs-ssh.  The package is renamed to eikonal.harness.native.fs-ssh, so the
;;;; condition classes, the structure, and every exported key this module owns
;;;; are re-homed here rather than in the legacy package.  There is no bridge:
;;;; a consumer loads this system by its native name and reads the native
;;;; package's symbols directly.

(defpackage #:eikonal.harness.native.fs-ssh
  (:use #:cl)
  (:export
   #:+fs-error-codes+
   #:fs-error-code-p
   #:remote-contains-p
   #:validate-sandbox-facts
   #:sandbox-unavailable-text))
