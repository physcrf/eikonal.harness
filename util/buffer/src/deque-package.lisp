;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.deque
  (:use #:cl)
  (:export
   #:deque
   #:deque-size
   #:deque-push-back
   #:deque-push-front
   #:deque-pop-front
   #:deque-clear))
