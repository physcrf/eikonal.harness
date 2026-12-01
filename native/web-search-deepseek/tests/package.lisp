;;;; package.lisp --- test package
;;;;
;;;; The native source package is used, because the provider, its constructor,
;;;; the constants, the two response-mapping functions, and the native service
;;;; are resolved by the names a consumer would read.  EIKONAL.HARNESS.NATIVE.WEB is
;;;; used too, because the fixtures mount the web seam and read its
;;;; request/result vocabulary.
;;;;
;;;; HARNESS.ERROR.CODE and HARNESS.ERROR.MESSAGE are imported because the ported
;;;; cases assert the code and message a refused call carries, which are the
;;;; harness base's readers rather than names this module re-exports.
;;;; MAKE-ABORT-SIGNAL and ABORT-SIGNAL-ABORT are imported because the
;;;; cancellation cases build and trip an abort signal.
;;;;
;;;; The native compat bridge is reached with its package prefix at each mount,
;;;; the way the sibling native suites do: only the bridge knows how a native
;;;; service is mounted inside a cordis tree.

(defpackage #:eikonal.harness.native.web-search-deepseek/tests
  (:use #:cl #:fiveam #:cordis #:eikonal.harness.native.web
        #:eikonal.harness.native.web-search-deepseek)
  (:import-from #:eikonal.harness.native.llm
                #:harness.error.code
                #:harness.error.message)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort)
  (:import-from #:eikonal.harness.util.json
                #:json-parse
                #:json-stringify
                #:json-object-field)
  (:export #:run-tests))
