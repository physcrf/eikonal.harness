;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.experimental.api-speech-to-text/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.experimental.api-speech-to-text
                #:speech-remote-error
                #:speech-remote-error-code
                #:speech-remote-error-meta
                #:+default-max-audio-bytes+
                #:+default-max-duration-seconds+
                #:make-speech-controller-config
                #:speech-controller-config-max-audio-bytes
                #:speech-controller-config-max-duration-seconds
                #:resolve-speech-controller-config
                #:decode-speech-audio
                #:speech-catalog)
  (:import-from #:eikonal.harness.util.crypto
                #:bytes-to-base64)
  (:import-from #:eikonal.harness.experimental.speech-to-text
                #:make-speech-provider
                #:make-speech-selection)
  (:export #:run-tests #:api-speech-suite))
