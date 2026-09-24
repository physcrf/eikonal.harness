;;;; package.lisp --- test package

(defpackage #:dsh.session.session-persistence/tests
  (:use #:cl #:fiveam #:dsh.session.session-persistence)
  (:import-from #:dsh.core.session
                #:+session-format-version+)
  (:import-from #:dsh.util.json
                #:+empty-object+)
  (:export #:run-tests))
