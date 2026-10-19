;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.api.remote-access
  (:use #:cl)
  (:export
   #:+follow-action+
   #:canonical-json
   #:same-resource-p
   #:same-actions-p
   #:grant-frames
   #:snapshot-for
   #:decide-access))
