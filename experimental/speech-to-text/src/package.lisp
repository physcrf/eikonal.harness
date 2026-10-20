;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.experimental.speech-to-text
  (:use #:cl)
  (:export
   #:+max-audio-bytes-default+
   #:+max-duration-seconds-default+
   #:max-encoded-length
   #:base64-decode
   #:base64-encode
   #:canonical-base64-p
   #:validate-wave
   #:checked-audio
   ;; registry.lisp --- the provider selection the host controller reads
   #:speech-selected-provider
   #:speech-resolve
   #:speech-snapshot))
