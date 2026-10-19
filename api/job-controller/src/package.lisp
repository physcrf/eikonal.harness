;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.api.job-controller
  (:use #:cl)
  (:export
   #:+default-observe-flush-ms+
   #:+default-observe-max-frame-bytes+
   #:job-controller-config
   #:job-row-event-p
   #:job-rows-frame
   #:job-rows-frames
   #:is-terminal-status-p #:observe-offset-valid-p #:output-frames
   #:+max-safe-integer+))
