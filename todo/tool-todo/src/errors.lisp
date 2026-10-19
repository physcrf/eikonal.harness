;;;; errors.lisp --- the refusals the model-facing todo tool authors
;;;;
;;;; Port of the plain `Error' sites in `packages/todo/tool-todo/src/index.ts'.
;;;; Upstream throws one `Error' whose message is the only distinction — there is
;;;; no code at all — so the message is what a caller reads.  Here each refusal is
;;;; a class on the harness base, which keeps the port's usual routable code and
;;;; cause chain while the message stays upstream's wording.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A plain `Error' becomes a harness-error subclass
;;;;     `toTodoList' and the agent check throw a bare `Error' upstream, which the
;;;;     tool pipeline converts to the canonical `Error: <message>' result text.
;;;;     A HARNESS-ERROR here reports the same text and adds a stable code, so the
;;;;     message the model reads is unchanged.
;;;;   The argument code has no upstream counterpart
;;;;     The schema's own argument failures already carry `INVALID_ARGS'; the value
;;;;     constraints the schema cannot express (trimming, dedupe, the parallel
;;;;     policy) are given the same code so every refused call is routable one way.

(in-package #:eikonal.harness.todo.tool-todo)

;;; ---------------------------------------------------------------------------
;;; The base refusal
;;; ---------------------------------------------------------------------------

(define-condition tool-todo-error (harness-error)
  ()
  (:default-initargs :message nil)
  (:documentation
   "Base for every refusal the model-facing todo tool reaches a caller with.

CODE, inherited from HARNESS-ERROR, is the stable machine-readable tag; MESSAGE
defaults to NIL so a class that names the refusal through its code alone still
reports the code.  The throw sites always supply a message.")
  (:report (lambda (condition stream)
             (let ((message (harness-error-message condition)))
               (if message
                   (write-string message stream)
                   (write-string (harness-error-code condition) stream))))))

(defun tool-todo-error-code (condition)
  "CONDITION's stable machine-readable code, through the harness base's reader."
  (harness-error-code condition))

;;; ---------------------------------------------------------------------------
;;; The two refusals
;;; ---------------------------------------------------------------------------

(define-condition tool-todo-invalid-argument-error (tool-todo-error)
  ()
  (:default-initargs :code "INVALID_ARGS")
  (:documentation
   "A value constraint the argument schema cannot express: a blank or duplicate
todo `content', or more than one `in_progress' item when the deployment forbids
parallel work."))

(define-condition tool-todo-agent-required-error (tool-todo-error)
  ()
  (:default-initargs :code "TODO_TOOL_AGENT_REQUIRED")
  (:documentation
   "The execution carried no agent, so there is no owning session whose todo list
could be appended to."))
