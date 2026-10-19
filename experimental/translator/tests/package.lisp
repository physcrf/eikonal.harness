;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.experimental.translator/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.experimental.translator
                #:translation-error
                #:translation-error-code
                #:anonymous-recipe
                #:normalized-language
                #:request-for
                #:translation-of
                #:translation-request-data
                #:translation-identity-key)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-parse)
  (:export #:run-tests #:translator-suite))
