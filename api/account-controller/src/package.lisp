;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.api.account-controller
  (:use #:cl)
  (:export
   #:+account-provider+
   #:is-running-account-task-p
   #:has-running-account-tasks-p
   #:+signed-out-cancel-reason+
   #:signed-out-cancellations
   #:make-expiry-watcher
   #:expiry-watcher-pending
   #:record-session-expired
   #:take-expiry-notification
   #:expiry-watcher-closed-p
   #:close-expiry-watcher))
