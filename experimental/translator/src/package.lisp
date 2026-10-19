;;;; package.lisp --- package definition

(defpackage #:dsh.experimental.translator
  (:use #:cl)
  (:import-from #:dsh.util.json
                #:json-object-field
                #:json-object-p
                #:json-stringify
                #:json-parse)
  (:import-from #:dsh.util.crypto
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
