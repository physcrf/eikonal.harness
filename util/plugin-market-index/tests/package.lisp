;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.util.plugin-market-index/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.util.plugin-market-index
                #:market-index-error
                #:market-index-error-path
                #:market-index-error-reason
                #:+max-inline-icon-bytes+
                #:parse-market-index
                #:market-install-target
                #:parse-semver
                #:semver<
                #:semver>
                #:semver-rcompare)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export #:run-tests #:market-index-suite))
