;;;; errors.lisp --- the refusals this module authors itself
;;;;
;;;; Port of the plain `Error's `session-projection-cache/src/index.ts' throws for
;;;; its own policy failures.  A checkpoint whose state is not losslessly JSON has
;;;; no durable spelling at all, so it is refused here rather than half-written;
;;;; the durable-domain and storage refusals stay those seams' own conditions.

(in-package #:eikonal.harness.session.session-projection-cache)

(define-condition session-projection-cache-error (error)
  ((message :initarg :message :initform nil :reader session-projection-cache-error-message))
  (:documentation
   "A projection-cache refusal this module authors itself.

MESSAGE is the sentence the original's `Error` carries.")
  (:report (lambda (condition stream)
             (write-string (or (session-projection-cache-error-message condition)
                               "session-projection-cache error")
                           stream))))
