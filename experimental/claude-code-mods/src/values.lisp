;;;; values.lisp --- small value helpers shared by the engine and the host
;;;;
;;;; Port of `packages/experimental/claude-code-mods/src/values.ts'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A thrown value is a condition
;;;;     `error.message' is the condition's report; a non-condition renders
;;;;     through PRINC-TO-STRING.
;;;;   `stringify' answers NIL where JSON cannot carry the value
;;;;     The original's `JSON.stringify' answers undefined for those values; this
;;;;     port uses NIL for that same absence.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defun message-of (error)
  "The message ERROR reports: a condition's report, anything else as text."
  (princ-to-string error))

(defun record (input)
  "INPUT as a field record; anything that is not a JSON object reads as empty."
  (if (json-object-p input) input +empty-object+))

(defun require-string (value what)
  "VALUE when it is a string, or a refusal naming WHAT."
  (unless (stringp value)
    (error 'simple-error
           :format-control "~a must be a string"
           :format-arguments (list what)))
  value)

(defun maybe-stringify (value)
  "VALUE as JSON text, or NIL when JSON cannot carry it."
  (handler-case (json-stringify value)
    (error () nil)))
