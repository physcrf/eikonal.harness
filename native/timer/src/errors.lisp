;;;; errors.lisp --- the refusal the timer helpers author on their own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' site in
;;;; @deepseek-ai/cordis-plugin-timer's src.  The original throws an
;;;; undifferentiated `Error', so the only thing a caller can match is the
;;;; wording.  The refusal therefore gets a condition class here, the collection
;;;; CORDIS already performed for property access and the sibling modules for
;;;; their own refusals, and the report reproduces that wording exactly: the text
;;;; is what a surface renders and what a test in this module matches with
;;;; `search'.
;;;;
;;;; The family lives in the native package rather than importing the source
;;;; system's conditions: a caller that catches it is a consumer of this module,
;;;; and the source system is being retired independently.
;;;;
;;;; One site, so the base and its single subclass are all a family of one needs.
;;;; The base is kept rather than signalling the subclass directly, because a
;;;; caller routes on TIMER-ERROR-CODE and a later refusal can join without
;;;; changing the shape every sibling module uses.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the class is new information
;;;;     rather than a ported shape.  TIMER-ERROR-CODE is the programmatic tag, on
;;;;     the pattern SESSION-ERROR-CODE already set; no caller parses a report.
;;;;     The base inherits the bare `error' rather than a framework condition,
;;;;     because the refusal is this helper's own and the base is named for the
;;;;     module, as every sibling module's base is.
;;;;   The report is the original's sentence, which names no value
;;;;     "Context has been disposed" carries no value a caller needs — the fiber
;;;;     that is gone is the one the caller is already waiting in — so there is no
;;;;     slot and the report is the sentence itself.  The reading that puts a
;;;;     named value in a slot applies where a refusal names one.

(in-package #:eikonal.harness.native.timer)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition timer-error (error)
  ((code :initarg :code :reader timer-error-code))
  (:documentation
   "Base for every refusal the timer helpers author themselves.

CODE is the stable machine-readable tag — `:context-disposed' — and is what a
caller routes on.  The subclass reports the wording the original threw, so a
surface that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (timer-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; A wait that outlived its service
;;; ---------------------------------------------------------------------------

(define-condition context-disposed-error (timer-error)
  ()
  (:default-initargs :code :context-disposed)
  (:documentation
   "A blocking wait was interrupted because the service it belongs to is gone.

The original's `timeout(delay)' hands back a promise that rejects once the wait's
effect is disposed, and the wait then signals the way that promise rejects.  Here
the service's own abort signal stands in for the disposed fiber.  The sentence
names no value, so the class holds none.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "Context has been disposed"))))
