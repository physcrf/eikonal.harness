;;;; package.lisp --- package definition for the harness thread vocabulary

(defpackage #:eikonal.harness.util.threads
  (:nicknames #:eikonal.harness.threads)
  (:use #:cl)
  (:export
   ;; threads
   #:make-thread
   #:join-thread
   #:thread-alive-p
   #:thread-name
   #:current-thread
   #:all-threads
   #:interrupt-thread
   #:thread-yield
   ;; locks
   #:make-mutex
   #:with-mutex
   #:make-recursive-lock
   #:with-recursive-lock
   ;; condition variables
   #:make-waitqueue
   #:condition-wait
   #:condition-broadcast
   ;; semaphores
   #:make-semaphore
   #:wait-on-semaphore
   #:signal-semaphore))
