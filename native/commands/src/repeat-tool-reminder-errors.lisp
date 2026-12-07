;;;; errors.lisp --- the refusals this module authors itself
;;;;
;;;; Port of the plain throws in `packages/guard/repeat-tool-reminder/src/index.ts'.
;;;; The original throws a `new Error' for each misconfiguration its fail-loud
;;;; contract names — an empty `thresholds' list, a non-integer, a value below 2,
;;;; a duplicate, and a non-positive or fractional `argumentsPreviewChars'.  Here
;;;; each gets a condition class on the module root, so the plugin's CONFIG slot
;;;; catches a type rather than matching a message, and a caller could route on a
;;;; code.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per family, on a root of its own
;;;;     `Error' carries no domain type, so the classes are new information rather
;;;;     than a ported shape.  REPEAT-TOOL-REMINDER-ERROR-CODE is the
;;;;     programmatic tag; no caller parses a report.
;;;;   The sentence is reproduced verbatim, carried in a slot
;;;;     The original interpolates the offending value into its diagnostics and a
;;;;     ported test asserts those substrings, so the families keep the rendered
;;;;     sentence in a MESSAGE slot rather than rebuilding it from parts.

(in-package #:eikonal.harness.native.repeat-tool-reminder)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition repeat-tool-reminder-error (error)
  ((code :initarg :code :reader repeat-tool-reminder-error-code)
   (message :initarg :message :reader repeat-tool-reminder-error-message))
  (:documentation
   "Base for every refusal this plugin authors itself.

CODE is the stable machine-readable tag — `:thresholds-empty',
`:threshold-invalid', `:thresholds-duplicate',
`:arguments-preview-chars-invalid', `:config-list-invalid' — and is what a caller
routes on.  MESSAGE is the sentence the original threw, verbatim, so a surface
that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (write-string (repeat-tool-reminder-error-message condition) stream))))

;;; ---------------------------------------------------------------------------
;;; Configuration refusals
;;; ---------------------------------------------------------------------------

(define-condition thresholds-empty-error (repeat-tool-reminder-error)
  ()
  (:default-initargs
   :code :thresholds-empty
   :message "repeat-tool-reminder: `thresholds` must not be empty")
  (:documentation
   "`thresholds' was an empty list, so no run length could ever be announced."))

(define-condition threshold-invalid-error (repeat-tool-reminder-error)
  ((value :initarg :value :reader threshold-invalid-error-value))
  (:default-initargs :code :threshold-invalid)
  (:documentation
   "One threshold was not an integer of at least 2.

VALUE is the offending element, kept so a caller can report it without parsing
the message."))

(defun make-threshold-invalid-error (value)
  "Build one THRESHOLD-INVALID-ERROR naming VALUE."
  (make-condition
   'threshold-invalid-error
   :value value
   :message (format nil "repeat-tool-reminder: invalid threshold ~a — every threshold must be an integer >= 2"
                    value)))

(define-condition thresholds-duplicate-error (repeat-tool-reminder-error)
  ()
  (:default-initargs
   :code :thresholds-duplicate
   :message "repeat-tool-reminder: `thresholds` must not contain duplicates")
  (:documentation
   "Two thresholds were equal, so the escalation would announce the same run length twice."))

(define-condition arguments-preview-chars-invalid-error (repeat-tool-reminder-error)
  ((value :initarg :value :reader arguments-preview-chars-invalid-error-value))
  (:default-initargs :code :arguments-preview-chars-invalid)
  (:documentation
   "`argumentsPreviewChars' was not an integer of at least 1.

VALUE is the offending setting, kept so a caller can report it without parsing
the message."))

(defun make-arguments-preview-chars-invalid-error (value)
  "Build one ARGUMENTS-PREVIEW-CHARS-INVALID-ERROR naming VALUE."
  (make-condition
   'arguments-preview-chars-invalid-error
   :value value
   :message (format nil "repeat-tool-reminder: invalid argumentsPreviewChars ~a — must be an integer >= 1"
                    value)))

(define-condition config-list-invalid-error (repeat-tool-reminder-error)
  ((key :initarg :key :reader config-list-invalid-error-key))
  (:default-initargs :code :config-list-invalid)
  (:documentation
   "An `include' or `exclude' setting was not a list of strings.

KEY names the offending field, so the message can say which one it was."))

(defun make-config-list-invalid-error (key)
  "Build one CONFIG-LIST-INVALID-ERROR naming KEY."
  (make-condition
   'config-list-invalid-error
   :key key
   :message (format nil "repeat-tool-reminder: `~a` must be an array of strings" key)))
