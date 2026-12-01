;;;; errors.lisp --- the refusals the local bash executor authors itself
;;;;
;;;; Copied from `shell/bash-local/src/errors.lisp'.  Upstream writes two of
;;;; them, both bare: the config assertion that names the unusable field, and the
;;;; defensive refusal for a subprocess implementation that dropped a collect
;;;; stream this executor requested.
;;;;
;;;; Two differences from the copied file:
;;;;
;;;;   The root is this package's own
;;;;     BASH-LOCAL-ERROR stays this module's class, and the module is its own
;;;;     native system now, so a caller routes on BASH-LOCAL-ERROR-CODE exactly as
;;;;     it did before.
;;;;   The field name is a string, spelled as the original spelled it
;;;;     `assertPositiveFinite('timeoutMs', …)' interpolates a camelCase field name,
;;;;     and `request.stdoutMaxBytes' is the request-level one.  The slot keeps that
;;;;     string as it stands, so a caller reading the sentence sees the same field
;;;;     name upstream named.

(in-package #:eikonal.harness.native.bash-local)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition bash-local-error (error)
  ((code :initarg :code :reader bash-local-error-code))
  (:documentation
   "Base for every refusal the local bash executor authors itself.

CODE is the stable machine-readable tag — `:INVALID-CONFIG-NUMBER',
`:DROPPED-COLLECT-STREAM' — and is what a caller routes on.  Every subclass
reports the wording the original threw.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (bash-local-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The refusals
;;; ---------------------------------------------------------------------------

(define-condition invalid-config-number-error (bash-local-error)
  ((name :initarg :name :reader invalid-config-number-error-name))
  (:default-initargs :code :invalid-config-number)
  (:documentation
   "A configuration field, or a request's override, is not a positive finite number.

NAME is the field the original interpolated: a resolved config member such as
`timeoutMs' or `graceMs', or the request-level `request.stdoutMaxBytes'.")
  (:report (lambda (condition stream)
             (format stream "bash-local: ~a must be a positive finite number"
                     (invalid-config-number-error-name condition)))))

(define-condition dropped-collect-stream-error (bash-local-error)
  ()
  (:default-initargs :code :dropped-collect-stream)
  (:documentation
   "A subprocess implementation answered a handle without the collect readers this
executor requested.

The collect dispositions expose both readers by the seam contract, so this is
defensive; upstream marks the site with a v8 ignore.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "bash-local: subprocess implementation dropped a requested collect stream"))))
