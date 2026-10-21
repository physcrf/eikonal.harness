;;;; errors.lisp --- the refusals the present delivery tool authors
;;;;
;;;; Port of the plain `Error' sites in
;;;; `packages/deliverables/tool-present/src/index.ts'.  Upstream throws a bare
;;;; `Error' whose message is the only distinction — the two built-in failures
;;;; it raises are `present requires a positive integer maxFiles' and the
;;;; per-call refusals — plus one typed `FsError' for a missing file, which this
;;;; module does not author: EIKONAL.HARNESS.FS.FS already owns that class and MAKE-FS-ERROR.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A plain `Error' becomes a harness.error subclass
;;;;     The tool pipeline converts a thrown `Error' into the canonical
;;;;     `Error: <message>' result text.  A HARNESS.ERROR here reports the same
;;;;     text and adds a stable code, so the message the model reads is
;;;;     unchanged while a caller can route on the code.
;;;;   The missing-file failure is the filesystem seam's own class
;;;;     `new FsError(message, 'FS_NOT_FOUND')' is EIKONAL.HARNESS.FS.FS's FS-ERROR built by
;;;;     MAKE-FS-ERROR with +FS-NOT-FOUND-CODE+, so the code and the cause chain
;;;;     are the same ones every other filesystem consumer reads.
;;;;   The invalid-argument code has no upstream counterpart
;;;;     The argument schema's own failures already carry `INVALID_ARGS'; the
;;;;     value and context constraints the schema cannot express are given the
;;;;     same code so every refused call is routable one way.
;;;;   The aborted refusal mirrors the port's tool-skill
;;;;     `exec.signal.throwIfAborted()' has no condition of its own upstream.  A
;;;;     condition reason is re-signalled whole; any other reason is carried by
;;;;     TOOL-PRESENT-ABORTED-ERROR, which is the sibling tool-skill's reading.

(in-package #:eikonal.harness.deliverables.tool-present)

;;; ---------------------------------------------------------------------------
;;; The base refusal
;;; ---------------------------------------------------------------------------

(define-condition tool-present-error (harness.error)
  ()
  (:default-initargs :message nil)
  (:documentation
   "Base for every refusal the present tool reaches a caller with.

CODE, inherited from HARNESS.ERROR, is the stable machine-readable tag;
MESSAGE defaults to NIL so a class that names the refusal through its code alone
still reports the code.  The throw sites always supply a message.")
  (:report (lambda (condition stream)
             (let ((message (harness.error.message condition)))
               (if message
                   (write-string message stream)
                   (write-string (harness.error.code condition) stream))))))

(defun tool-present-error-code (condition)
  "CONDITION's stable machine-readable code, through the harness base's reader."
  (harness.error.code condition))

;;; ---------------------------------------------------------------------------
;;; The refusals
;;; ---------------------------------------------------------------------------

(define-condition tool-present-config-error (tool-present-error)
  ()
  (:default-initargs :code "TOOL_PRESENT_CONFIG_ERROR")
  (:documentation
   "The deployment's `maxFiles' is not a positive integer.

The message is upstream's `present requires a positive integer maxFiles',
supplied at the one construction site."))

(define-condition tool-present-invalid-argument-error (tool-present-error)
  ()
  (:default-initargs :code "INVALID_ARGS")
  (:documentation
   "A `present' call the argument schema cannot refuse: a call with no agent, no
open turn, no workspace, an empty or oversized file list, a blank path, or a
path that is not a regular file.

The message is upstream's sentence, supplied at each construction site."))

(define-condition tool-present-aborted-error (tool-present-error)
  ((reason :initarg :reason :reader tool-present-aborted-error-reason))
  (:default-initargs :code "TOOL_PRESENT_ABORTED")
  (:documentation
   "The caller's signal was already aborted before the delivery was recorded.

REASON is the signal's reason rendered to a string; a condition reason is
re-signalled whole before this class is reached, so the slot is always a string
and the report prints it as the original's `throwIfAborted' would have thrown
the reason itself.")
  (:report (lambda (condition stream)
             (write-string (tool-present-aborted-error-reason condition) stream))))
