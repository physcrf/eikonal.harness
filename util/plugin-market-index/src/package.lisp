;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.plugin-market-index
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field
                #:json-object-p
                #:json-stringify)

  (:export
   #:market-index-error
   #:market-index-error-path
   #:market-index-error-reason
   #:+max-inline-icon-bytes+
   #:parse-market-index
   #:market-install-target
   ;; version ordering
   #:parse-semver
   #:semver<
   #:semver>
   #:semver-rcompare))
