;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.ptc-runtime.ptc-runtime-node
  (:use #:cl)
  (:export
   #:+node-config-defaults+
   #:+max-timer-delay-ms+
   #:+max-frame-length+
   #:resolve-node-config
   #:validate-node-config
   #:policy-processes
   #:make-policy-processes
   #:policy-process-register
   #:policy-process-invalidate-for-mode-change
   #:policy-process-wait
   #:policy-process-count
   #:json-string-bytes-up-to
   #:truncate-json-string-bytes
   #:json-value-bytes-up-to
   #:output-ledger
   #:make-output-ledger

   #:output-ledger-logs
   #:output-ledger-admit
   #:output-ledger-success
   #:output-ledger-failure
   #:output-ledger-limit
   #:+channel-header-bytes+
   #:encode-channel-message
   #:frame-decoder
   #:make-frame-decoder
   #:frame-decoder-push
   #:channel-write-queue
   #:make-channel-write-queue
   #:channel-queue-write
   #:channel-complete-write))
