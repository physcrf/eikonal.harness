;;;; errors.lisp --- the refusals this module authors itself
;;;;
;;;; Port of the plain throws in `packages/session/session-log-deepseek/src/index.ts'.
;;;; The original throws a `new Error' at each of the three malformed-log points
;;;; the acceptance fold detects.  Here each gets a condition class on the module
;;;; root, so a caller catches a type rather than matching a message, and the
;;;; sentence the original threw is reproducible verbatim.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per family, on a root of its own
;;;;     `Error' carries no domain type, so the classes are new information
;;;;     rather than a ported shape.  SESSION-LOG-DEEPSEEK-ERROR-CODE is the
;;;;     programmatic tag; no caller parses a report.
;;;;
;;;;   The sentence is carried in a slot
;;;;     The original interpolates the offending position into its diagnostics,
;;;;     and a ported test asserts those substrings, so the families build the
;;;;     rendered sentence once at construction and keep it in a MESSAGE slot
;;;;     rather than re-deriving it in a reporter.

(in-package #:eikonal.harness.session.session-log-deepseek)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition session-log-deepseek-error (error)
  ((code :initarg :code :reader session-log-deepseek-error-code)
   (message :initarg :message :reader session-log-deepseek-error-message))
  (:documentation
   "Base for every refusal this plugin authors itself.

CODE is the stable machine-readable tag — `:missing-event',
`:malformed-acceptance-format-version', `:malformed-acceptance-watermark' — and
is what a caller routes on.  MESSAGE is the sentence the original threw.")
  (:report (lambda (condition stream)
             (write-string (session-log-deepseek-error-message condition) stream))))

;;; ---------------------------------------------------------------------------
;;; Reading a log
;;; ---------------------------------------------------------------------------

(define-condition missing-event-error (session-log-deepseek-error)
  ((index :initarg :index :reader missing-event-error-index)
   (length :initarg :length :reader missing-event-error-length))
  (:default-initargs :code :missing-event)
  (:documentation
   "A gap was read below the session's captured event count.

INDEX is the missing position and LENGTH the captured length the fold had
scanned up to, so the two are the same two numbers the original interpolates."))

(defun make-missing-event-error (index length)
  "Build one MISSING-EVENT-ERROR naming INDEX and LENGTH."
  (make-condition
   'missing-event-error
   :index index :length length
   :message (format nil "session-log-deepseek: missing event ~a below captured length ~a"
                    index length)))

(define-condition malformed-acceptance-format-version-error (session-log-deepseek-error)
  ((seq :initarg :seq :reader malformed-acceptance-format-version-error-seq))
  (:default-initargs :code :malformed-acceptance-format-version)
  (:documentation
   "An acceptance event carried a format generation that is not a non-negative
safe integer.

SEQ is the sequence number of the offending event."))

(defun make-malformed-acceptance-format-version-error (seq)
  "Build one MALFORMED-ACCEPTANCE-FORMAT-VERSION-ERROR naming SEQ."
  (make-condition
   'malformed-acceptance-format-version-error
   :seq seq
   :message (format nil "session-log-deepseek: malformed acceptance format version at seq ~a"
                    seq)))

(define-condition malformed-acceptance-watermark-error (session-log-deepseek-error)
  ((seq :initarg :seq :reader malformed-acceptance-watermark-error-seq))
  (:default-initargs :code :malformed-acceptance-watermark)
  (:documentation
   "An acceptance event carried a watermark that does not identify an earlier
event of a named session.

SEQ is the sequence number of the offending event."))

(defun make-malformed-acceptance-watermark-error (seq)
  "Build one MALFORMED-ACCEPTANCE-WATERMARK-ERROR naming SEQ."
  (make-condition
   'malformed-acceptance-watermark-error
   :seq seq
   :message (format nil "session-log-deepseek: malformed acceptance watermark at seq ~a"
                    seq)))
