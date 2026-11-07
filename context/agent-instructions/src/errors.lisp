;;;; errors.lisp --- the refusals the instruction loader authors itself
;;;;
;;;; Port of the one `throw new Error(…)' site in
;;;; `context/agent-instructions/src/index.ts'.  Upstream writes a single bare
;;;; error of its own, when the turn-boundary session projection the projection
;;;; lifecycle reads is not registered; every other failure in the module is
;;;; caught and turned into "skip this candidate" or "leave the request alone".
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code for the refusal, on a root of its own
;;;;     The refusal is a bare `Error' upstream, so the class is new information
;;;;     rather than a ported shape.  AGENT-INSTRUCTIONS-ERROR-CODE is the
;;;;     programmatic tag and no caller parses a report.

(in-package #:eikonal.harness.context.agent-instructions)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition agent-instructions-error (error)
  ((code :initarg :code :reader agent-instructions-error-code))
  (:documentation
   "Base for every refusal the workspace instruction loader authors itself.

CODE is the stable machine-readable tag and is what a caller routes on.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (agent-instructions-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The projection lifecycle
;;; ---------------------------------------------------------------------------

(define-condition turn-boundary-projection-missing-error (agent-instructions-error)
  ()
  (:default-initargs :code :turn-boundary-projection-missing)
  (:documentation
   "The turn-boundary session projection is not registered, so the loader cannot
tell whether a tool result landed inside an open step.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "agent-instructions requires the turnBoundary session projection"))))
