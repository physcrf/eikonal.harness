;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.experimental.translator
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-object-p
                #:json-stringify
                #:json-parse)
  (:import-from #:eikonal.harness.util.crypto
                #:sha256-hex)
  (:export
   #:translation-error
   #:translation-error-code
   #:+anonymous-protocols+
   #:anonymous-recipe
   #:normalized-language
   #:request-for
   #:translation-of
   #:translation-request-data
   #:translation-identity-key))
