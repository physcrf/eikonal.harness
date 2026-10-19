;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.output-retention
  (:use #:cl)
  (:export
   ;; budgets
   #:retention-error
   #:retention-error-message
   ;; omission metadata
   #:omitted-kind
   #:omitted-count
   #:retained-items-items
   #:retained-items-truncated
   #:retained-items-seen
   #:retained-items-kept
   #:retained-items-omitted
   #:retained-text-text
   #:retained-text-truncated
   #:retained-text-omitted-bytes
   ;; retainers
   #:item-retainer
   #:make-item-retainer
   #:item-retainer-push
   #:item-retainer-finish
   #:text-retainer
   #:make-text-retainer
   #:text-retainer-push
   #:text-retainer-finish
   ;; wording
   #:describe-omitted
   #:format-retention-notice))
