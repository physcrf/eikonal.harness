;;;; errors.lisp --- the refusals the file-backed credentials provider authors
;;;;
;;;; Port of the `throw new Error("…")' and `throw new TypeError("…")' sites in
;;;; packages/credentials/credentials-local/src/index.ts.  The original throws an
;;;; undifferentiated `Error' or `TypeError' at every one of them, so the only
;;;; thing a caller can match is the wording.  Each family gets a condition class
;;;; here, on the pattern the sibling providers already set, and every report
;;;; reproduces the sentence the original interpolated.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per family, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  CREDENTIALS-LOCAL-ERROR-CODE is
;;;;     the programmatic tag; no caller parses a report.
;;;;
;;;;   The Error/TypeError split is not preserved
;;;;     The original reaches for `TypeError' where a value has the wrong type
;;;;     and for `Error' everywhere else.  Both are conditions here, and no
;;;;     caller dispatches on which one was thrown, so one class per family
;;;;     carries both — the distinction is a JavaScript artefact and nothing in
;;;;     the ported behaviour depends on it.
;;;;
;;;;   A document refusal's sentence is a slot, not a fixed report
;;;;     DOCUMENT-SHAPE-ERROR and RECORD-WRITE-ERROR carry the message the parse
;;;;     or validation site built, because the original builds those sentences
;;;;     inline from the entry under judgement and the document's path.  The
;;;;     class supplies the `credentials-local: ' prefix and the rest of the
;;;;     condition's type; the sentence stays where the facts are.

(in-package #:eikonal.harness.credentials.credentials-local)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition credentials-local-error (error)
  ((code :initarg :code :reader credentials-local-error-code))
  (:documentation
   "Base for every refusal this file-backed credentials provider authors itself.

CODE is the stable machine-readable tag — `:extension-unsupported',
`:document-shape', `:document-mode', `:empty-value', `:shadowed-write',
`:disposed', `:record-write' — and is what a caller routes on.  Every subclass
reports the wording the original threw, so a surface that renders this family
renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (credentials-local-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Resolving the document
;;; ---------------------------------------------------------------------------

(define-condition extension-unsupported-error (credentials-local-error)
  ((extension :initarg :extension
              :reader extension-unsupported-error-extension))
  (:default-initargs :code :extension-unsupported)
  (:documentation
   "The configured document's extension is not one this port reads.

EXTENSION is the refused extension, spelled `\".yaml\"' or the empty string when
there was none.  A refused extension is better than reading a document as a
format it is not.")
  (:report (lambda (condition stream)
             (format stream "credentials-local: extension ~s is not supported (this port reads .json only)"
                     (extension-unsupported-error-extension condition)))))

(define-condition document-mode-error (credentials-local-error)
  ((file :initarg :file :reader document-mode-error-file)
   (mode :initarg :mode :reader document-mode-error-mode))
  (:default-initargs :code :document-mode)
  (:documentation
   "The document is readable beyond its owner.

MODE holds the permission bits that offend, so the report can say which ones and
prescribe the fix, exactly as the original did.  Serving secrets out of a
world-readable file would make the 0600 the provider writes meaningless.")
  (:report (lambda (condition stream)
             (format stream "credentials-local: ~a is readable beyond its owner (mode ~o); run \"chmod 600 ~a\" before starting again"
                     (document-mode-error-file condition)
                     (document-mode-error-mode condition)
                     (document-mode-error-file condition)))))

;;; ---------------------------------------------------------------------------
;;; Reading the document
;;; ---------------------------------------------------------------------------

(define-condition document-shape-error (credentials-local-error)
  ((file :initarg :file :reader document-shape-error-file)
   (detail :initarg :detail :reader document-shape-error-detail))
  (:default-initargs :code :document-shape)
  (:documentation
   "The document could not be read as this build's layout.

FILE is the document's path and DETAIL is the sentence the parse or validation
site built, which names the entry under judgement — a key name, or the document's
own version — and never a value.  Everything in this document is rejected rather
than skipped, because an ignored entry would read as \"the credential I stored
has no effect\".")
  (:report (lambda (condition stream)
             (format stream "credentials-local: ~a" (document-shape-error-detail condition)))))

;;; ---------------------------------------------------------------------------
;;; Writing a reference
;;; ---------------------------------------------------------------------------

(define-condition empty-value-error (credentials-local-error)
  ((ref :initarg :ref :reader empty-value-error-ref))
  (:default-initargs :code :empty-value)
  (:documentation
   "An empty string cannot be stored as a reference's value.

An empty stored value is absent everywhere in the seam, so storing one would
silently mean \"unset\"; CREDENTIAL-UNSET is the operation that says that.")
  (:report (lambda (condition stream)
             (format stream "credentials-local: an empty value cannot be stored for ~s; use unset"
                     (empty-value-error-ref condition)))))

(define-condition shadowed-write-error (credentials-local-error)
  ((ref :initarg :ref :reader shadowed-write-error-ref)
   (verb :initarg :verb :reader shadowed-write-error-verb))
  (:documentation
   "A write would be shadowed into apparent no-effect by the launching environment.

VERB is `set' or `unset'.  Only the inherited environment can shadow a write:
everything else this provider resolves ranks below the document being written.")
  (:default-initargs :code :shadowed-write)
  (:report (lambda (condition stream)
             (format stream "credentials-local: ~s is supplied read-only by the launching environment, so ~a would be shadowed; unset it in the shell you start dsh from instead"
                     (shadowed-write-error-ref condition)
                     (shadowed-write-error-verb condition)))))

;;; ---------------------------------------------------------------------------
;;; Writing after teardown
;;; ---------------------------------------------------------------------------

(define-condition disposed-error (credentials-local-error)
  ((subject :initarg :subject :reader disposed-error-subject)
   (verb :initarg :verb :reader disposed-error-verb))
  (:default-initargs :code :disposed)
  (:documentation
   "The provider was disposed and refuses the write.

SUBJECT is the reference or record key the caller addressed and VERB the
operation, so a captured handle that outlives its fiber fails with the operation
the caller attempted rather than with a bare \"closed\".")
  (:report (lambda (condition stream)
             (format stream "credentials-local is disposed: cannot ~a ~s"
                     (disposed-error-verb condition)
                     (disposed-error-subject condition)))))

;;; ---------------------------------------------------------------------------
;;; Writing a record
;;; ---------------------------------------------------------------------------

(define-condition record-write-error (credentials-local-error)
  ((key :initarg :key :reader record-write-error-key)
   (detail :initarg :detail :reader record-write-error-detail))
  (:default-initargs :code :record-write)
  (:documentation
   "A record a mutation returned could not be persisted.

KEY is the record's address and DETAIL the sentence naming what was wrong.  Every
write is validated before it is rendered, so a caller can never persist a
document the next boot rejects — a durable-boundary write is judged where it is
written.  Neither the record's payload nor any nested value is quoted.")
  (:report (lambda (condition stream)
             (format stream "credentials-local: ~a" (record-write-error-detail condition)))))
