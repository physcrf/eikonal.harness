;;;; errors.lisp --- the refusals the atomic writer authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' site in
;;;; packages/util/atomic-write/src/index.ts.  The original throws an
;;;; undifferentiated `Error' there, so the only thing a caller can match is the
;;;; wording.  The refusal gets a condition class here, the collection the sibling
;;;; modules already performed, and its report reproduces that wording exactly.
;;;;
;;;; This file does not touch the class that predates it — FILE-LOCK-TIMEOUT.  It
;;;; is already a typed refusal a caller matches by type, standing on the bare
;;;; `error' as its own root the way the ported `errors.ts' classes do; what is
;;;; here is the one refusal that had no type at all: the random-suffix temp file
;;;; this protocol creates exclusively and never expects to find already present.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the class is new information
;;;;     rather than a ported shape.  ATOMIC-WRITE-ERROR-CODE is the programmatic
;;;;     tag, on the pattern the sibling modules set; no caller parses a report.
;;;;     The base inherits the bare `error' for the reason the sibling modules'
;;;;     files give, and is named for the module because the pre-existing
;;;;     condition is its own root rather than a common one.
;;;;   A report is derived from the condition's own slots
;;;;     The refusal names the temp path it found occupied, so that is a slot and
;;;;     the report is computed from it, which SESSION-PERSISTENCE's reading: one
;;;;     place a message can be wrong instead of two.

(in-package #:eikonal.harness.util.atomic-write)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition atomic-write-error (error)
  ((code :initarg :code :reader atomic-write-error-code))
  (:documentation
   "Base for every refusal this writer authors itself, other than the typed
refusal FILE-LOCK-TIMEOUT already carries.

CODE is the stable machine-readable tag — `:temp-file-exists' — and is what a
caller routes on.  Every subclass reports the wording the original threw, so a
surface that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (atomic-write-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The replacement's temp file
;;; ---------------------------------------------------------------------------

(define-condition temp-file-exists-error (atomic-write-error)
  ((path :initarg :path :reader temp-file-exists-error-path))
  (:default-initargs :code :temp-file-exists)
  (:documentation
   "The random-suffix temp file a replacement writes already exists.

PATH is the temp path the exclusive create found occupied.  The suffix comes from
the kernel precisely so the name is unguessable, so a collision means something
planted the file; the replacement refuses rather than writing through it.  Only an
\"already exists\" answer reaches here — any other kernel error is resigned as the
kernel reported it.")
  (:report (lambda (condition stream)
             (format stream "The temporary file ~a already exists."
                     (temp-file-exists-error-path condition)))))
