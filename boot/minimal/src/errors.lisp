;;;; errors.lisp --- the refusals the minimal profile authors on its own behalf
;;;;
;;;; The profile's configuration is read by the embedding host (the image entry,
;;;; or an editor in the same image).  The one refusal they share is a
;;;; configuration value that is not the shape the rows need, so it is defined
;;;; here rather than in each host.
;;;;
;;;; One difference from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  MINIMAL-DRIVER-ERROR-CODE is
;;;;     the programmatic tag — currently `:driver-config' — and nothing parses
;;;;     the report; the name is historical.
;;;;


(in-package #:eikonal.harness.boot.minimal)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition minimal-profile-error (error)
  ((code :initarg :code :reader minimal-profile-error-code))
  (:documentation
   "Base for every refusal the minimal profile authors itself.

CODE is the stable machine-readable tag and is what a caller routes on.  A report
prints the code, because there is no upstream wording to preserve.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (minimal-profile-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The driver configuration
;;; ---------------------------------------------------------------------------

(define-condition driver-config-error (minimal-profile-error)
  ((name :initarg :name :reader driver-config-error-name))
  (:default-initargs :code :driver-config)
  (:documentation
   "One START option is not the value the driver needs.

NAME is the offending key, and the report names it so a caller knows which
option to fix rather than only that one is wrong.")
  (:report (lambda (condition stream)
             (format stream "eikonal.harness.boot.minimal: invalid option ~(~s~)"
                     (driver-config-error-name condition)))))
