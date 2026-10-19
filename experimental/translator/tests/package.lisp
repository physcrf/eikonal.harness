;;;; package.lisp --- test package definition

(defpackage #:dsh.experimental.translator/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.experimental.translator
                #:translation-error
                #:translation-error-code
                #:anonymous-recipe
                #:normalized-language
                #:request-for
                #:translation-of
                #:translation-request-data
                #:translation-identity-key)
  (:import-from #:dsh.util.json
                #:json-object-field
                #:json-parse)
  (:export #:run-tests #:translator-suite))
