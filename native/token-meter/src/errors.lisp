;;;; errors.lisp --- the refusals this module authors itself
;;;;
;;;; Port of the plain `Error's `token-meter/src/*.ts' throws for its own policy
;;;; failures: an invalid replacement range, a route that answered the wrong
;;;; number of image prices, a step lifecycle that does not close, and a
;;;; replacement with no adjacent shadow price.  The seam's own
;;;; MISSING-TOKEN-METER-ERROR stays the compaction seam's condition.

(in-package #:eikonal.harness.native.token-meter)

(define-condition token-meter-error (error)
  ((message :initarg :message :initform nil :reader token-meter-error-message))
  (:documentation
   "A token-meter refusal this module authors itself.

MESSAGE is the sentence the original's `Error` carries.")
  (:report (lambda (condition stream)
             (write-string (or (token-meter-error-message condition)
                               "token-meter error")
                           stream))))
