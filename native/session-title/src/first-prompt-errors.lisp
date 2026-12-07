;;;; errors.lisp --- the refusals this module authors itself
;;;;
;;;; Port of the plain `Error's `session-title-llm/src/index.ts' throws for its
;;;; own policy failures — an oversized framed input, an unsupported finish
;;;; reason, tool-call output, and an empty title.  The terminal `error' and
;;;; `aborted' finishes stay the llm seam's own typed error, as upstream's
;;;; `new LlmError(...)' did, so a caller routes on that code rather than this
;;;; class.

(in-package #:eikonal.harness.native.session-title-first-prompt-llm)

(define-condition session-title-llm-error (error)
  ((message :initarg :message :initform nil :reader session-title-llm-error-message))
  (:documentation
   "A model-backed title policy refusal this module authors itself.

MESSAGE is the sentence the original's `Error` carries.")
  (:report (lambda (condition stream)
             (write-string (or (session-title-llm-error-message condition)
                               "session-title-llm error")
                           stream))))
