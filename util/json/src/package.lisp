;;;; package.lisp --- package definition

(defpackage #:dsh.util.json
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
   ;; failure
   #:json-error
   #:json-error-message
   #:json-error-position))
