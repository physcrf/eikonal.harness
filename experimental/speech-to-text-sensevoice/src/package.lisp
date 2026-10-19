;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.experimental.speech-to-text-sensevoice
  (:use #:cl)
  (:import-from #:eikonal.harness.experimental.speech-to-text
                #:validate-wave)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-object-p)
  (:import-from #:cl-ppcre
                #:scan)
  (:export
   #:+languages+
   #:speech-input-error
   #:validate-input
   #:classify-download-failure
   #:speech-download-error
   #:speech-download-error-download))
