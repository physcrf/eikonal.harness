;;;; package.lisp --- the wire exit protocol

(defpackage #:eikonal.harness.native.wire
  (:use #:cl)
  (:export
   #:wire-exit #:wire-exit-p #:make-wire-exit
   #:wire-exit-name #:wire-exit-encode #:wire-exit-decode
   #:wire-exit-documentation
   #:register-wire-exit #:find-wire-exit #:wire-exit-names
   #:encode-wire #:decode-wire
   #:wire-error #:wire-error-message
   #:unknown-wire-exit #:unknown-wire-exit-name
   #:duplicate-wire-exit #:duplicate-wire-exit-name
   #:decode-not-supported #:decode-not-supported-name
   #:invalid-wire-exit #:invalid-wire-exit-reason))
