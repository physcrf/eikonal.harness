;;;; errors.lisp --- the refusals this module authors itself
;;;;
;;;; Port of the plain throws in `packages/skill/skill-filesystem/src/index.ts'.
;;;; The original throws a `TypeError' for an unsupported legacy invocation key
;;;; and an unparsable boolean, and a `yaml' library error for a malformed
;;;; frontmatter document; every one of them is caught at `parseSkillFile' and
;;;; turned into a warning that skips the one file.  Here each gets a condition
;;;; class on the module root, so the catch names a type instead of a string and
;;;; a caller could route on a code.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per family, on a root of its own
;;;;     `TypeError' and the `yaml' parser's error carry no domain type, so the
;;;;     classes are new information rather than a ported shape.
;;;;     SKILL-FILESYSTEM-ERROR-CODE is the programmatic tag; no caller parses a
;;;;     report.
;;;;   The sentence is reproduced verbatim, carried in a slot
;;;;     The original interpolates the field names into its diagnostics, and a
;;;;     ported test asserts those substrings, so the families keep the rendered
;;;;     sentence in a MESSAGE slot rather than rebuilding it from parts.
;;;;   The abort reason is re-signalled, not wrapped, only when it is one
;;;;     The original's `toError' answers an `Error' reason as it stands and wraps
;;;;     any other value.  Here a condition reason is re-signalled by the caller
;;;;     of ABORT-SIGNAL-REASON, so only a non-condition reason reaches
;;;;     SKILL-FILESYSTEM-THROWN-ERROR, whose slot is always a string.

(in-package #:eikonal.harness.native.skill-filesystem)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition skill-filesystem-error (error)
  ((code :initarg :code :reader skill-filesystem-error-code))
  (:documentation
   "Base for every refusal this provider authors itself.

CODE is the stable machine-readable tag — `:invalid-frontmatter',
`:thrown-value' — and is what a caller routes on.  Every subclass reports the
wording the original threw, so a surface that renders this family renders what it
rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (skill-filesystem-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The frontmatter reader
;;; ---------------------------------------------------------------------------

(define-condition frontmatter-error (skill-filesystem-error)
  ((message :initarg :message :reader frontmatter-error-message))
  (:default-initargs :code :invalid-frontmatter)
  (:documentation
   "A frontmatter document, or one of its fields, is not readable.

`parseSkillFile' catches this family and warns, so one unreadable file drops out
of the catalog without hiding its valid siblings.  The original's `yaml' parser
reports a position; only the sentence is kept here, because a frontmatter
document is short and the file path is named by the warning around it.")
  (:report (lambda (condition stream)
             (write-string (frontmatter-error-message condition) stream))))

;;; ---------------------------------------------------------------------------
;;; Cancellation
;;; ---------------------------------------------------------------------------

(define-condition skill-filesystem-thrown-error (skill-filesystem-error)
  ((message :initarg :message :reader skill-filesystem-thrown-error-message))
  (:default-initargs :code :thrown-value)
  (:documentation
   "A caller aborted a lookup with a reason that is not a condition.

The original's `toError' passes an `Error' reason through and wraps any other
value; here a condition reason is re-signalled whole before this class is
reached, so MESSAGE is always the rendered remainder.")
  (:report (lambda (condition stream)
             (write-string (skill-filesystem-thrown-error-message condition) stream))))

;;; ---------------------------------------------------------------------------
;;; Discovery isolation
;;; ---------------------------------------------------------------------------

(define-condition skill-file-skipped (condition)
  ((path :initarg :path :reader skill-file-skipped-path)
   (reason :initarg :reason :reader skill-file-skipped-reason)
   (cause :initarg :cause :initform nil :reader skill-file-skipped-cause))
  (:documentation
   "One skill file was skipped during discovery.

A CONDITION, not an ERROR: one unreadable file must neither hide its valid
siblings nor fail the whole discovery.  SIGNAL makes the skip observable to a
handler-bind; without one, the provider keeps its documented fallback — warn and
continue with the other files.  CAUSE is the frontmatter refusal when there is
one.")
  (:report (lambda (condition stream)
             (format stream "skill file ~a ignored: ~a"
                     (skill-file-skipped-path condition)
                     (skill-file-skipped-reason condition)))))
