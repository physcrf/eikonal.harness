;;;; errors.lisp --- the refusals the minimal driver authors on its own behalf
;;;;
;;;; The upstream minimal bundle is a `cordis.patch.yml', and its transport is a
;;;; Node JSON-RPC server whose refusals are thrown as bare `Error's.  Neither
;;;; has a Common Lisp counterpart with typed conditions, so every refusal this
;;;; module authors gets a class here, on the pattern CORE/SESSION, CORE/TOOLS,
;;;; and BOOT/APP-BOOT set for their own modules: a base carrying a `code' slot,
;;;; a `<family>-error-code' reader, and a report derived from the condition's
;;;; own slots so one place a message can be wrong.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  MINIMAL-DRIVER-ERROR-CODE is
;;;;     the programmatic tag — `:driver-config', `:unknown-method',
;;;;     `:invalid-params', `:server-stopped' — and nothing parses a report.
;;;;   The JSON-RPC failure codes are mapped, not stored
;;;;     JSON-RPC 2.0 gives a failed request a numeric code (-32601 for an
;;;;     unknown method, -32602 for invalid params, -32603 for an internal
;;;;     error).  That mapping belongs to the wire, so it lives in SERVER.LISP
;;;;     and the conditions stay wire-agnostic.

(in-package #:eikonal.harness.boot.minimal-driver)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition minimal-driver-error (error)
  ((code :initarg :code :reader minimal-driver-error-code))
  (:documentation
   "Base for every refusal the minimal driver authors itself.

CODE is the stable machine-readable tag and is what a caller routes on.  A report
prints the code, because there is no upstream wording to preserve.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (minimal-driver-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The driver configuration
;;; ---------------------------------------------------------------------------

(define-condition driver-config-error (minimal-driver-error)
  ((name :initarg :name :reader driver-config-error-name))
  (:default-initargs :code :driver-config)
  (:documentation
   "One START option is not the value the driver needs.

NAME is the offending key, and the report names it so a caller knows which
option to fix rather than only that one is wrong.")
  (:report (lambda (condition stream)
             (format stream "eikonal.harness.boot.minimal-driver: invalid option ~(~s~)"
                     (driver-config-error-name condition)))))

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
