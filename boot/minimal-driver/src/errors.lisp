;;;; errors.lisp --- the refusals the socket host authors on its own behalf
;;;;
;;;; These three are facts about the wire, not about the profile: a request named
;;;; a method the server does not implement, a request's params are the wrong
;;;; shape, or a caller asked a stopping server to take work.  They subclass the
;;;; profile's MINIMAL-DRIVER-ERROR so a caller can still route on one root, and
;;;; SERVER.LISP maps them onto JSON-RPC's numeric codes.

(in-package #:eikonal.harness.boot.minimal-driver)

;;; ---------------------------------------------------------------------------
;;; The wire
;;; ---------------------------------------------------------------------------

(define-condition unknown-method-error (minimal-driver-error)
  ((method :initarg :method :reader unknown-method-error-method))
  (:default-initargs :code :unknown-method)
  (:documentation
   "A request named a method this server does not implement.

METHOD is the name as the request spelled it.  The server maps this to JSON-RPC
error -32601.")
  (:report (lambda (condition stream)
             (format stream "unknown method ~s" (unknown-method-error-method condition)))))

(define-condition invalid-params-error (minimal-driver-error)
  ((method :initarg :method :reader invalid-params-error-method)
   (detail :initarg :detail :reader invalid-params-error-detail))
  (:default-initargs :code :invalid-params)
  (:documentation
   "A request's params are not the shape its method requires.

METHOD is the method named and DETAIL is the sentence describing what was wrong,
already rendered at the construction site because only the method's own reader
knows what it expected.  The server maps this to JSON-RPC error -32602.")
  (:report (lambda (condition stream)
             (format stream "invalid params for ~s: ~a"
                     (invalid-params-error-method condition)
                     (invalid-params-error-detail condition)))))

(define-condition server-stopped-error (minimal-driver-error)
  ()
  (:default-initargs :code :server-stopped)
  (:documentation
   "A caller asked a server to take work after it began stopping.

The listener is closed first and the accept loop checks its stop flag between
polls, so a request that arrives in that window is refused rather than left
unanswered.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "the minimal driver server is stopping"))))
