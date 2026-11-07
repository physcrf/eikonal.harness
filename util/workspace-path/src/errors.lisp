;;;; errors.lisp --- the refusals the address grammar authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites in
;;;; packages/util/workspace-path/src/file-address.ts.  The original throws an
;;;; undifferentiated `Error' at every one of them, so the only thing a caller can
;;;; match is the wording.  Each refusal therefore gets a condition class here, the
;;;; collection the sibling modules already performed, and the reports reproduce
;;;; that wording exactly.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the class is new information
;;;;     rather than a ported shape.  WORKSPACE-PATH-ERROR-CODE is the
;;;;     programmatic tag, on the pattern the sibling modules set; no caller parses
;;;;     a report.  The base inherits the bare `error' for the reason the sibling
;;;;     modules' files give, and is named for the module.
;;;;   A report is derived from the condition's own slots
;;;;     The refusal names the escape's position and the segment it sits in, so
;;;;     those are slots and the report is computed from them, which
;;;;     SESSION-PERSISTENCE's reading: one place a message can be wrong instead of
;;;;     two.
;;;;   One class for the two sites that refuse a malformed escape
;;;;     `%DECODE-SEGMENT' refuses with one sentence, "malformed escape at ~d of
;;;;     ~s", from two places: a `%' too near the end for a two-digit escape, and a
;;;;     `%XX' whose two digits are not both hexadecimal.  The only thing that
;;;;     differs between them is the position and segment the message names, so
;;;;     those are slots and there is one class.
;;;;
;;;; PARSE-FILE-ADDRESS catches this condition along with every other `error' and
;;;; answers NIL, which is how the original's `catch' reads its URIError; a
;;;; subclass of `error' keeps that reading.

(in-package #:eikonal.harness.util.workspace-path)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition workspace-path-error (error)
  ((code :initarg :code :reader workspace-path-error-code))
  (:documentation
   "Base for every refusal the address grammar authors itself.

CODE is the stable machine-readable tag — `:malformed-escape' — and is what a
caller routes on.  Every subclass reports the wording the original threw, so a
surface that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (workspace-path-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Decoding a percent escape
;;; ---------------------------------------------------------------------------

(define-condition malformed-escape-error (workspace-path-error)
  ((index :initarg :index :reader malformed-escape-error-index)
   (segment :initarg :segment :reader malformed-escape-error-segment))
  (:default-initargs :code :malformed-escape)
  (:documentation
   "A percent escape in an encoded segment is not a `%' followed by two hex digits.

INDEX is the character offset the `%' sits at and SEGMENT the encoded text it sits
in, each interpolated exactly as the original interpolated it.  This is what
`decodeURIComponent' refuses with its URIError.")
  (:report (lambda (condition stream)
             (format stream "malformed escape at ~d of ~s"
                     (malformed-escape-error-index condition)
                     (malformed-escape-error-segment condition)))))
