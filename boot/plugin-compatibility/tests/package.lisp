;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.boot.plugin-compatibility/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.boot.plugin-compatibility
                #:parse-version
                #:version<
                #:version=
                #:satisfies-range
                #:evaluate-plugin-compatibility
                #:plugin-compatibility-name
                #:plugin-compatibility-version
                #:plugin-compatibility-requirements
                #:plugin-compatibility-exempted
                #:plugin-compatibility-warning)
  (:export #:run-tests #:plugin-compatibility-suite))
