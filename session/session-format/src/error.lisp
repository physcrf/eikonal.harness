;;;; error.lisp --- the two failures this module reports
;;;;
;;;; Port of packages/session/session-format/src/error.ts.
;;;;
;;;; Two conditions, one a subtype of the other, so a caller that only cares
;;;; whether the format could be handled at all catches the base and a caller
;;;; that must tell "damaged" from "written by a newer harness" catches the
;;;; subtype.  The original gives each a `name' string, because a JavaScript
;;;; error carries its class only as a value; a Common Lisp condition carries
;;;; its class as its class, so the names are not ported.
;;;;
;;;; The MESSAGE is a slot rather than a format control, matching the original's
;;;; `super(message)' and EIKONAL.HARNESS.UTIL.JSON's JSON-ERROR: every message here is
;;;; built from values the caller cannot restate, and several are model-facing
;;;; enough that the exact sentence matters.  CAUSE carries the original
;;;; failure when this condition replaces one.

(in-package #:eikonal.harness.session.session-format)

(define-condition session-format-error (error)
  ((message :initarg :message :reader session-format-error-message)
   (cause :initarg :cause :initform nil :reader session-format-error-cause))
  (:documentation
   "A durable Session artifact cannot be restored or migrated losslessly.

The message is the whole of what this condition says: the original builds it
from the offending version, name, or value at each site, and the sites are what
know which facts belong in it.")
  (:report (lambda (condition stream)
             (format stream "~a" (session-format-error-message condition)))))

(define-condition session-format-unsupported-migration-error (session-format-error) ()
  (:documentation
   "A readable artifact whose released source policy has no supported migration.

Distinct from its parent because the two readings call for different words: the
log is intact and a newer or older build can interpret it, so the refusal must
not read as damage.  Every migration and restorer failure is wrapped into this
one, with the original failure in CAUSE — which is what lets a caller see that a
policy refused a value rather than that the value was malformed."))

(defun %detail (value)
  "VALUE rendered as the original's `error.message' or its `String' fallback.

A condition's report is its message and a string renders as itself, which is the
two branches the original's `error instanceof Error ? error.message : String(error)'
takes.  Everything thrown in a Common Lisp image is a condition, so what is left
of the distinction is between a report that says something and a value that has
to be printed.  The print is guarded: a report is the one render that can itself
signal, and it must not replace the failure it is describing."
  (handler-case
      (let ((text (princ-to-string value)))
        (if (plusp (length text)) text (format nil "~s" value)))
    (error () (format nil "~s" value))))
