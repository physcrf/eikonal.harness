;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.experimental.speech-to-text-sensevoice/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.experimental.speech-to-text-sensevoice
                #:+languages+
                #:speech-input-error
                #:validate-input
                #:classify-download-failure
                #:speech-download-error
                #:speech-download-error-download)
  (:export #:run-tests #:sensevoice-suite))
