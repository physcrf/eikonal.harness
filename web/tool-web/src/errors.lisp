;;;; errors.lisp --- the refusals the model-facing web tools author
;;;;
;;;; Port of the plain `Error' sites in
;;;; `packages/web/tool-web/src/{index,search,fetch}.ts'.  Upstream throws one
;;;; `Error' whose message is the only distinction — there is no code at all —
;;;; so the message is what a caller reads.  Here each refusal is a class on the
;;;; harness base, which keeps the port's usual routable code and cause chain
;;;; while the message stays upstream's wording.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A plain `Error' becomes a harness-error subclass
;;;;     `assertPositiveInteger' and the two argument validators throw a bare
;;;;     `Error' upstream, which the tool pipeline converts to the canonical
;;;;     `Error: <message>' result text.  A HARNESS-ERROR here reports the same
;;;;     text and adds a stable code, so the message the model reads is
;;;;     unchanged.
;;;;   The argument code has no upstream counterpart
;;;;     The schema's own argument failures already carry `INVALID_ARGS'; the
;;;;     value constraints the schema cannot express are given the same code so
;;;;     every refused call is routable one way.

(in-package #:eikonal.harness.web.tool-web)

;;; ---------------------------------------------------------------------------
;;; The base refusal
;;; ---------------------------------------------------------------------------

(define-condition tool-web-error (harness-error)
  ()
  (:default-initargs :message nil)
  (:documentation
   "Base for every refusal the model-facing web tools reach a caller with.

CODE, inherited from HARNESS-ERROR, is the stable machine-readable tag;
MESSAGE defaults to NIL so a class that names the refusal through its code alone
still reports the code.  The throw sites always supply a message.")
  (:report (lambda (condition stream)
             (let ((message (harness-error-message condition)))
               (if message
                   (write-string message stream)
                   (write-string (harness-error-code condition) stream))))))

(defun tool-web-error-code (condition)
  "CONDITION's stable machine-readable code, through the harness base's reader."
  (harness-error-code condition))

;;; ---------------------------------------------------------------------------
;;; The two refusals
;;; ---------------------------------------------------------------------------

(define-condition tool-web-config-error (tool-web-error)
  ()
  (:default-initargs :code "TOOL_WEB_CONFIG_ERROR")
  (:documentation
   "A deployment configuration field that is not a positive integer.

The message names the field in upstream's camelCase spelling, so a reader of the
original's message reads the same one here."))

(define-condition tool-web-invalid-argument-error (tool-web-error)
  ()
  (:default-initargs :code "INVALID_ARGS")
  (:documentation
   "A value constraint the argument schema cannot express: a `web_search' query
list that is empty, over the deployment's bound, or carries a blank entry, or a
`web_fetch' URL that is blank."))