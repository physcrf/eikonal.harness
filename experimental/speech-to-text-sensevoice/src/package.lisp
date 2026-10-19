;;;; package.lisp --- package definition

(defpackage #:dsh.experimental.speech-to-text-sensevoice
  (:use #:cl)
  (:import-from #:dsh.experimental.speech-to-text
                #:validate-wave)
  (:import-from #:dsh.util.json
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
