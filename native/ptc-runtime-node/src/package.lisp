;;;; package.lisp --- package definition
;;;;
;;;; One package for the whole module.  The defaults and ceilings, the
;;;; output-ledger and frame-decoder structures, the policy-processes structure,
;;;; and the condition family are authored here.  The module has no Cordis plugin
;;;; and no service: it is a library of provider decisions, and the launch
;;;; carriers and duplex stay composition.

(defpackage #:eikonal.harness.native.ptc-runtime-node
  (:use #:cl)
  (:export
   ;; the native condition family
   #:ptc-runtime-node-error
   #:ptc-runtime-node-error-code
   #:ptc-runtime-node-error-message
   #:node-config-error
   #:channel-frame-error
   #:channel-output-limit-error

   ;; the provider's bounds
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
