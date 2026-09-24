;;;; package.lisp --- test package

(defpackage #:dsh.core.system-prompt/tests
  (:use #:cl #:fiveam #:cordis #:dsh.core.system-prompt #:dsh.core.scope)
  (:import-from #:dsh.util.json
                #:+empty-object+)
  (:export #:run-tests))
