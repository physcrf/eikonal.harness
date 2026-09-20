;;;; package.lisp --- package definition

(defpackage #:dsh.util.deque
  (:use #:cl)
  (:export
   #:deque
   #:deque-size
   #:deque-push-back
   #:deque-push-front
   #:deque-pop-front
   #:deque-clear))
