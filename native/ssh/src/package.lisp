;;;; package.lisp --- package definition
;;;;
;;;; P3 migration of eikonal.harness.ssh.ssh.  The package is renamed to eikonal.harness.native.ssh, so the
;;;; condition classes, the structure, and every exported key this module owns
;;;; are re-homed here rather than in the legacy package.  There is no bridge:
;;;; a consumer loads this system by its native name and reads the native
;;;; package's symbols directly.

(defpackage #:eikonal.harness.native.ssh
  (:use #:cl)
  (:export
   #:+ssh-protocol-version+
   #:ssh-validation-error
   #:ssh-validation-error-message
   #:remote-path-p
   #:sha256-hex-p
   #:validate-spawn
   #:validate-hello
   #:validate-stream-endpoint
   #:validate-outcome
   #:validate-output-snapshot
   #:output-snapshot-frame-limit
   #:+ssh-max-process-handles+
   #:+ssh-max-text-streams+
   #:+ssh-stream-tls-options+
   #:stream-capability-key
   #:validate-stream-authentication
   #:stream-authentication-failure
   #:assert-process-handle-budget
   #:assert-text-stream-budget))
