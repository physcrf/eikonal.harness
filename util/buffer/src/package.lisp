;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.buffer
  (:use #:cl)
  (:export
   #:make-byte-buffer
   #:byte-buffer-p
   #:buffer-append
   #:buffer-length
   #:buffer-drop-prefix
   #:buffer-contents
   #:buffer-aref
   #:buffer-find-sequence))
