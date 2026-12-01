;;;; errors.lisp --- the refusals the bash tool authors itself
;;;;
;;;; Port of the `throw new Error(…)' sites in `shell/tool-bash/src/index.ts'.
;;;; Upstream writes six bare errors of its own; the pairing rule the two enforcing
;;;; tool families share is `dsh-sandbox''s and is signalled from there, so only
;;;; these six are classes here.  Four reach the model as a tool error (the body's
;;;; argument checks and the two background guards), and two fail the plugin load.
;;;;
;;;; Three differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     Every refusal here is a bare `Error' upstream, so the classes are new
;;;;     information rather than a ported shape.  TOOL-BASH-ERROR-CODE is the
;;;;     programmatic tag and no caller parses a report.  `HarnessError' with the
;;;;     TOOL_ABORTED code is NOT one of these: an abort is the pipeline's own
;;;;     canonical outcome here (see index.lisp's header), so the port never builds
;;;;     that error at all.
;;;;   A report is derived from the condition's own slots
;;;;     A refusal that names a value the caller needs keeps that value in a slot
;;;;     and computes the report from it: one place a message can be wrong.
;;;;   The two load refusals are one class each
;;;;     `tool-bash: the mounted bash executor confines but ctx.sandboxPolicy is
;;;;     missing' and `tool-bash: the mounted bash executor confines but
;;;;     ctx.sandboxPolicy is missing' are separate sentences with separate fixes,
;;;;     so they stay separate classes rather than one parameterized report.

(in-package #:eikonal.harness.native.tool-bash)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition tool-bash-error (error)
  ((code :initarg :code :reader tool-bash-error-code))
  (:documentation
   "Base for every refusal the bash tool authors itself.

CODE is the stable machine-readable tag and is what a caller routes on; the
tool-result channel reports the class name through the shared error vocabulary, so
a surface that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (tool-bash-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The tool body's argument checks
;;; ---------------------------------------------------------------------------

(define-condition invalid-command-error (tool-bash-error)
  ()
  (:default-initargs :code :invalid-command)
  (:documentation
   "The model asked for a command that is blank, which cannot be run.  The
parameter schema proves the argument is a string; this is the value constraint it
cannot state.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "invalid command: expected a non-empty string"))))

(define-condition invalid-description-error (tool-bash-error)
  ()
  (:default-initargs :code :invalid-description)
  (:documentation
   "The model supplied no description, so the call has no UI label.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "invalid description: expected a non-empty string"))))

(define-condition invalid-timeout-error (tool-bash-error)
  ((value :initarg :value :reader invalid-timeout-error-value))
  (:default-initargs :code :invalid-timeout)
  (:documentation "A per-call timeout that is not a positive finite number.")
  (:report (lambda (condition stream)
             (format stream "invalid timeoutMs: expected a positive number, got ~s"
                     (invalid-timeout-error-value condition)))))

;;; ---------------------------------------------------------------------------
;;; The composition guards
;;; ---------------------------------------------------------------------------

(define-condition sandbox-policy-missing-error (tool-bash-error)
  ()
  (:default-initargs :code :sandbox-policy-missing)
  (:documentation
   "A confining executor is mounted but no shared sandbox-policy resolver is, so
the tool cannot resolve the per-call policy the executor advertises.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "tool-bash: the mounted bash executor confines but ctx.sandboxPolicy is missing"))))

;;; ---------------------------------------------------------------------------
;;; The background guards
;;; ---------------------------------------------------------------------------

(define-condition run-in-background-disabled-error (tool-bash-error)
  ()
  (:default-initargs :code :run-in-background-disabled)
  (:documentation
   "The deployment removed `run_in_background' but the call sent it anyway.

The schema omits the parameter, and undeclared keys are still allowed through
validation, so execution enforces the opt-out the schema only advertises.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "run_in_background is disabled for this deployment (enableRunInBackground: false)"))))

(define-condition jobs-unavailable-error (tool-bash-error)
  ()
  (:default-initargs :code :jobs-unavailable)
  (:documentation
   "A background call arrived with no `ctx.jobs' mounted, so no job could own it.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "background jobs unavailable: load @deepseek-ai/dsh-jobs and @deepseek-ai/dsh-tool-jobs"))))

(define-condition escalation-unavailable-error (tool-bash-error)
  ()
  (:default-initargs :code :escalation-unavailable)
  (:documentation
   "The call asked to escalate but the composition mounts no confining executor to
escalate, so the fields were unadvertised and the request is refused.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "sandbox_permissions is not available in this composition (no sandboxing executor to escalate)"))))
