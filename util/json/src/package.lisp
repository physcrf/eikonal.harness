;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.json
  (:use #:cl)
  (:export
   ;; reading
   #:json-parse
   ;; writing
   #:json-stringify
   ;; the two values the plist model could not otherwise spell
   #:+empty-object+
   ;; reading a wire object, whose keys are strings
   #:json-object-p
   #:json-object-field
   #:json-field-present-p
   #:json-null-p
   ;; failure
   #:json-error
   #:json-error-message
   #:json-error-position))
