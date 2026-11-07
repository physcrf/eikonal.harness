;;;; errors.lisp --- the refusals the timeout arithmetic authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites in
;;;; packages/util/timeout/src/index.ts.  The original throws an undifferentiated
;;;; `Error' at every one of them, so the only thing a caller can match is the
;;;; wording.  Each refusal therefore gets a condition class here, the collection
;;;; the sibling modules already performed, and the reports reproduce that wording
;;;; exactly.
;;;;
;;;; This file does not touch the class that predates it — TIMEOUT-REASON.  It is
;;;; not a refusal but the abort reason a capability signals, carrying the code it
;;;; owns and the seconds that elapsed, and TIMEOUT-OF reads it back; a bad
;;;; argument to CLAMP-TIMEOUT or MAKE-DEADLINE is a different thing.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  TIMEOUT-ERROR-CODE is the
;;;;     programmatic tag, on the pattern the sibling modules set; no caller parses
;;;;     a report.  The base inherits the bare `error' for the reason the sibling
;;;;     modules' files give, and is named for the module.
;;;;   A report is derived from the condition's own slots
;;;;     Each refusal names a value the caller needs — the field whose value was
;;;;     refused, the escape's position and the segment it sits in — so that value
;;;;     is a slot and the report is computed from it, which SESSION-PERSISTENCE's
;;;;     reading: one place a message can be wrong instead of two.  The refusals
;;;;     that name nothing write the text into `:report' instead.
;;;;   One class for the four sites that refuse a non-positive-finite bound
;;;;     `"~a must be a positive finite number"' is one sentence carrying four
;;;;     labels: the caller's own field name in CLAMP-TIMEOUT, the fixed "deadline
;;;;     timeout", and the fixed "idle watchdog timeout".  The only thing that
;;;;     differs between them is the label the sentence names, so the label is a
;;;;     slot and there is one class, which is SETTINGS/SETTINGS' reading of the
;;;;     templates that carry several labels.  A sentence that changes a fixed
;;;;     word stays its own class: "idle watchdog is disposed" and "idle watchdog
;;;;     already has a demand outstanding" are each their own thing a caller reads.

(in-package #:eikonal.harness.util.timeout)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition timeout-error (error)
  ((code :initarg :code :reader timeout-error-code))
  (:documentation
   "Base for every refusal the timeout arithmetic authors itself.

CODE is the stable machine-readable tag — `:invalid-timeout',
`:idle-watchdog-disposed', `:idle-watchdog-busy' — and is what a caller routes on.
Every subclass reports the wording the original threw, so a surface that renders
this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (timeout-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The bounds that must be positive and finite
;;; ---------------------------------------------------------------------------

(define-condition invalid-timeout-error (timeout-error)
  ((name :initarg :name :reader invalid-timeout-error-name))
  (:default-initargs :code :invalid-timeout)
  (:documentation
   "A timeout bound is not a positive finite number.

NAME is the label the sentence names, `deadline timeout', `idle watchdog timeout',
or the caller's own field name.  The non-positive range is the backend-owned
sentinel for untimed work and never a model- or plugin-facing knob, so zero is
refused along with a negative, an infinity, and a NaN.  One class for the four
sites because the sentence is one sentence at all of them.")
  (:report (lambda (condition stream)
             (format stream "~a must be a positive finite number"
                     (invalid-timeout-error-name condition)))))

;;; ---------------------------------------------------------------------------
;;; The watchdog that refuses a demand
;;; ---------------------------------------------------------------------------

(define-condition idle-watchdog-disposed-error (timeout-error)
  ()
  (:default-initargs :code :idle-watchdog-disposed)
  (:documentation
   "A demand was made on a watchdog that was disposed.

Disposal is permanent, so a later read is refused rather than arming a timer that
can no longer fire.  The sentence names no value, so the class holds none.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "idle watchdog is disposed"))))

(define-condition idle-watchdog-busy-error (timeout-error)
  ()
  (:default-initargs :code :idle-watchdog-busy)
  (:documentation
   "A second demand was made while one was already outstanding.

A watchdog arms one timer around one read, so a second concurrent demand would
arm a second timer over the first.  The sentence names no value, so the class
holds none.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "idle watchdog already has a demand outstanding"))))
