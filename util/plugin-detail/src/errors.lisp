;;;; errors.lisp --- the stable failure a detail read reports

(in-package #:eikonal.harness.util.plugin-detail)

(define-condition detail-failure (error)
  ((reason :initarg :reason :reader detail-failure-reason
           :documentation "The failure kind: :too-large, :network, :denied, :git-unavailable, or :invalid.")
   (message :initarg :message :reader detail-failure-message))
  (:report (lambda (condition stream)
             (format stream "~(~a~): ~a"
                     (detail-failure-reason condition)
                     (detail-failure-message condition))))
  (:documentation
   "Why a detail document or one of its images cannot be read.

REASON is the stable kind a Host route maps to an HTTP status; MESSAGE names the
source.  The original's `cause' is not carried: a Common Lisp condition chain
already records it when the caller re-signals."))

(defun detail-failure-p (condition)
  "Whether CONDITION is a detail failure, for the readers that must rethrow one."
  (typep condition 'detail-failure))
