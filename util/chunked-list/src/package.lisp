;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.chunked-list
  (:use #:cl)
  (:import-from #:eikonal.harness.native.config
                #:schema-array
                #:schema-const
                #:schema-lazy
                #:schema-max
                #:schema-min
                #:schema-object
                #:schema-union)
  (:export
   #:+chunk-capacity+
   #:chunked-list-values
   #:chunked-list-previous
   #:append-chunked-list
   #:iterate-chunked-list
   #:chunked-list-schema))
