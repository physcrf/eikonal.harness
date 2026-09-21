;;;; package.lisp --- package definition

(defpackage #:dsh.spill.spill-policy
  (:use #:cl)
  (:import-from #:dsh.util.output-retention
                #:describe-omitted)
  (:import-from #:dsh.spill.spill
                #:spill-ref-locator
                #:spill-ref-retrieval-hint)
  (:export
   #:format-spill-notice
   #:has-spill-notice))
