;;;; package.lisp --- package definition

(defpackage #:dsh.experimental.tool-ralph
  (:use #:cl)
  (:export
   #:+ralph-tool-name+
   #:resolve-ralph-config
   #:normalized-text-p
   #:normalized-list-p
   #:validated-round-report
   #:round-outcome
   #:round-failed-outcome))
