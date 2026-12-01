;;;; errors.lisp --- the refusals the persistent-bash tool authors itself
;;;;
;;;; Port of the `throw new Error(…)' sites in `shell/tool-bash-persistent/src/
;;;; index.ts'.  Upstream writes seven of them, all bare, and the two the tool
;;;; body raises reach the model as a tool error; the five in `apply' fail the
;;;; service activation.
;;;;
;;;; Three differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     Every refusal here is a bare `Error' upstream, so the classes are new
;;;;     information rather than a ported shape.  PERSISTENT-BASH-ERROR-CODE is the
;;;;     programmatic tag, on the pattern TOOL-ERROR-CODE and TERMINAL-BASH-ERROR-
;;;;     CODE set, and no caller parses a report.  The base inherits the bare
;;;;     `error' for the reason SUBPROCESS/SUBPROCESS's file header gives.
;;;;   A report is derived from the condition's own slots
;;;;     A refusal that names a value the caller needs keeps that value in a slot
;;;;     and computes the report from it, the reading TERMINAL-BASH-ERROR settled
;;;;     on: one place a message can be wrong.
;;;;   The shell's initialization failure keeps the observation it failed on
;;;;     `persistent bash shell did not accept initialization' is thrown inside the
;;;;     creation of a shell, where the caller has just settled a send; the wait
;;;;     reason and the session status of that settlement are what a reader would
;;;;     have looked at next, so they are slots here rather than gone.

(in-package #:eikonal.harness.native.tool-bash-persistent)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition persistent-bash-error (error)
  ((code :initarg :code :reader persistent-bash-error-code))
  (:documentation
   "Base for every refusal the persistent-bash tool authors itself.

CODE is the stable machine-readable tag — `:EMPTY-COMMAND', `:MISSING-OWNER',
`:SHELL-NOT-INITIALIZED' — and is what a caller routes on.  Every subclass reports
the wording the original threw, so a surface that renders this family renders what
it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (persistent-bash-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(define-condition empty-backend-type-error (persistent-bash-error)
  ()
  (:default-initargs :code :empty-backend-type)
  (:documentation
   "The configured PTY backend type is empty, so no spawn could select it.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "tool-bash-persistent: backendType must be non-empty"))))

(define-condition invalid-config-number-error (persistent-bash-error)
  ((name :initarg :name :reader invalid-config-number-error-name))
  (:default-initargs :code :invalid-config-number)
  (:documentation
   "One configuration field is not a positive safe integer.")
  (:report (lambda (condition stream)
             (format stream "tool-bash-persistent: ~(~a~) must be a positive safe integer"
                     (invalid-config-number-error-name condition)))))

(define-condition empty-description-error (persistent-bash-error)
  ()
  (:default-initargs :code :empty-description)
  (:documentation
   "The configured tool description is blank, so the model would be told nothing
about what the tool does.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "tool-bash-persistent: description must be non-empty"))))

;;; ---------------------------------------------------------------------------
;;; One call
;;; ---------------------------------------------------------------------------

(define-condition empty-command-error (persistent-bash-error)
  ()
  (:default-initargs :code :empty-command)
  (:documentation
   "The model asked for a command that is blank, which cannot be run.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "command must be a non-empty string"))))

(define-condition missing-owner-error (persistent-bash-error)
  ()
  (:default-initargs :code :missing-owner)
  (:documentation
   "The tool ran with no owning agent, and a persistent shell belongs to exactly
one agent.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "bash requires an owning agent session"))))

;;; ---------------------------------------------------------------------------
;;; Shell creation
;;; ---------------------------------------------------------------------------

(define-condition shell-not-initialized-error (persistent-bash-error)
  ((wait-reason :initarg :wait-reason :reader shell-not-initialized-error-wait-reason)
   (session-status :initarg :session-status
                   :reader shell-not-initialized-error-session-status))
  (:default-initargs :code :shell-not-initialized)
  (:documentation
   "A freshly spawned shell did not accept its initialization.

WAIT-REASON and SESSION-STATUS are the settlement that failed the check: the
shell had already exited, or the send ran out of time.  Both are kept so a reader
does not have to re-derive which of the two it was.")
  (:report (lambda (condition stream)
             (format stream "persistent bash shell did not accept initialization: ~(~a~)"
                     (shell-not-initialized-error-wait-reason condition)))))
