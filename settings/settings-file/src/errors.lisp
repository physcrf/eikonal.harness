;;;; errors.lisp --- the refusals the file-backed provider authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites in
;;;; packages/settings/settings-file/src.  The original throws an undifferentiated
;;;; `Error' at both of them, so the only thing a caller can match is the wording.
;;;; Each refusal gets a condition class here, the collection the sibling modules
;;;; already performed, and the reports reproduce that wording exactly.
;;;;
;;;; These two sites cannot join DSH.SETTINGS.SETTINGS' own family: they are the
;;;; provider's sentences, prefixed `settings-file:', and the provider is its own
;;;; module with its own refusals.  A shared base with two subclasses is still the
;;;; shape every sibling module uses, so it is kept.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  SETTINGS-FILE-ERROR-CODE is the
;;;;     programmatic tag, on the pattern the sibling modules set; no caller parses
;;;;     a report.  The base inherits the bare `error' for the reason the sibling
;;;;     modules' files give, and is named for the module.
;;;;   A report is derived from the condition's own slots
;;;;     Each refusal names a value the caller needs — the extension that was
;;;;     refused, the document path that parsed to the wrong shape — so that value
;;;;     is a slot and the report is computed from it, which is SESSION-
;;;;     PERSISTENCE's reading: one place a message can be wrong instead of two.

(in-package #:dsh.settings.settings-file)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition settings-file-error (error)
  ((code :initarg :code :reader settings-file-error-code))
  (:documentation
   "Base for every refusal this file-backed provider authors itself.

CODE is the stable machine-readable tag — `:extension-unsupported',
`:document-shape' — and is what a caller routes on.  Every subclass reports the
wording the original threw, so a surface that renders this family renders what it
rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (settings-file-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Resolving the document
;;; ---------------------------------------------------------------------------

(define-condition extension-unsupported-error (settings-file-error)
  ((extension :initarg :extension
              :reader extension-unsupported-error-extension))
  (:default-initargs :code :extension-unsupported)
  (:documentation
   "The configured document's extension is not one this port reads.

EXTENSION is the refused extension, spelled `\".yaml\"' or the empty string when
there was none, exactly as the original interpolated it.  A refused extension is
better than reading a document as a format it is not.")
  (:report (lambda (condition stream)
             (format stream "settings-file: extension ~s is not supported (this port reads .json only)"
                     (extension-unsupported-error-extension condition)))))

;;; ---------------------------------------------------------------------------
;;; Parsing the document
;;; ---------------------------------------------------------------------------

(define-condition document-shape-error (settings-file-error)
  ((file :initarg :file :reader document-shape-error-file))
  (:default-initargs :code :document-shape)
  (:documentation
   "The document parsed to something other than a map of namespace sections.

FILE is the document's path.  A root that is an array or a scalar names no
namespace, so it is a malformed document rather than an empty one.")
  (:report (lambda (condition stream)
             (format stream "settings-file: ~a must be a map of namespace sections"
                     (document-shape-error-file condition)))))