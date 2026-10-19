;;;; errors.lisp --- the refusals this module authors itself
;;;;
;;;; Port of the one typed failure of `session-title/src/index.ts',
;;;; `SessionTitleInvalidError', plus the plain `Error's the rest of the module
;;;; signals.  The original distinguishes the explicit-rename input failure — the
;;;; one a wire translates onto `title-invalid' — from liveness and disposal
;;;; failures by class; here that class is SESSION-TITLE-INVALID-ERROR and every
;;;; other refusal is a SESSION-TITLE-ERROR, both carrying the sentence a caller
;;;; and the test suite read.

(in-package #:eikonal.harness.session.session-title)

(define-condition session-title-error (error)
  ((message :initarg :message :initform nil :reader session-title-error-message)
   (code :initarg :code :initform nil :reader session-title-error-code))
  (:documentation
   "A session-title refusal.

MESSAGE is the sentence the original's `Error` carries; CODE names the family when
one is stable.  The original has no common base class — most failures are plain
`Error's — so this condition is what gives them one read path.")
  (:report (lambda (condition stream)
             (write-string (or (session-title-error-message condition)
                               "session-title error")
                           stream))))

(define-condition session-title-invalid-error (session-title-error)
  ()
  (:default-initargs :code :session-title-invalid)
  (:documentation
   "An explicit user title whose text normalizes to empty.

The one REFUSAL of RENAME that blames its input, so a caller translating rename
failures onto a wire narrows on this class; liveness and disposal failures stay
plain SESSION-TITLE-ERRORs."))
