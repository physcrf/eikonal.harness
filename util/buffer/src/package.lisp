;;;; package.lisp --- package definition

(defpackage #:dsh.util.buffer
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
