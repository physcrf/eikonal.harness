;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.ssh.ssh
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
