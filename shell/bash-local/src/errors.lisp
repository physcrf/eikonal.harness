;;;; errors.lisp --- the refusals the local bash executor authors itself
;;;;
;;;; Port of the `throw new Error(…)` sites in `shell/bash-local/src/index.ts'.
;;;; Upstream writes two of them, both bare: the config assertion that names the
;;;; unusable field, and the defensive refusal for a subprocess implementation that
;;;; dropped a collect stream this executor requested.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     Every refusal here is a bare `Error' upstream, so the classes are new
;;;;     information rather than a ported shape.  BASH-LOCAL-ERROR-CODE is the
;;;;     programmatic tag, on the pattern PERSISTENT-BASH-ERROR-CODE and
;;;;     SHELL-ENV-ERROR-CODE set, and no caller parses a report.  The base inherits
;;;;     the bare `error' for the reason SUBPROCESS/SUBPROCESS's file header gives.
;;;;   The field name is a string, spelled as the original spelled it
;;;;     `assertPositiveFinite('timeoutMs', …)' interpolates a camelCase field name,
;;;;     and `request.stdoutMaxBytes' is the request-level one.  The slot keeps that
;;;;     string as it stands, so a caller reading the sentence sees the same field
;;;;     name upstream named.

(in-package #:eikonal.harness.shell.bash-local)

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
