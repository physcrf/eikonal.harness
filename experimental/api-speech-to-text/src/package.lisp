;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.experimental.api-speech-to-text
  (:use #:cl)
  (:import-from #:eikonal.harness.util.crypto
                #:base64-to-bytes
                #:bytes-to-base64)
  (:import-from #:eikonal.harness.experimental.speech-to-text
                #:speech-snapshot
                #:speech-resolve
                #:validate-wave)
  (:export
   #:speech-remote-error
   #:speech-remote-error-code
   #:speech-remote-error-meta
   #:+default-max-audio-bytes+
   #:+default-max-duration-seconds+
   #:speech-controller-config
   #:make-speech-controller-config
   #:speech-controller-config-max-audio-bytes
   #:speech-controller-config-max-duration-seconds
   #:resolve-speech-controller-config
   #:decode-speech-audio
   #:speech-catalog))
