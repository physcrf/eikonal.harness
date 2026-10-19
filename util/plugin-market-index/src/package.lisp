;;;; package.lisp --- package definition

(defpackage #:dsh.util.plugin-market-index
  (:use #:cl)
  (:import-from #:dsh.util.json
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
