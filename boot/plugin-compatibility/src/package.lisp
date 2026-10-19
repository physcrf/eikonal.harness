;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.boot.plugin-compatibility
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-object-p)
  (:export
   #:parse-version
   #:version<
   #:version=
   #:satisfies-range
   #:evaluate-plugin-compatibility
   #:plugin-compatibility
   #:plugin-compatibility-name
   #:plugin-compatibility-version
   #:plugin-compatibility-runtime-version
   #:plugin-compatibility-requirements
   #:plugin-compatibility-exempted
   #:plugin-compatibility-warning))
