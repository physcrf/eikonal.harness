;;;; errors.lisp --- the refusals the local job registry authors itself
;;;;
;;;; Port of the `throw new Error(…)' sites in
;;;; `jobs/jobs-local/src/index.ts'.  Upstream writes eight of them, all bare; they
;;;; are split between `start' (its access and validation preflight) and `wait'
;;;; (its timeout and abort checks), and every one is a condition class here.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     Every refusal here is a bare `Error' upstream, so the classes are new
;;;;     information rather than a ported shape.  JOBS-LOCAL-ERROR-CODE is the
;;;;     programmatic tag, on the pattern TOOL-ERROR-CODE and SHELL-ERROR-CODE set,
;;;;     and no caller parses a report.
;;;;   A report is derived from the condition's own slots
;;;;     A refusal that names a value the caller needs keeps that value in a slot
;;;;     and computes the report from it, the reading TERMINAL-BASH-ERROR settled
;;;;     on: one place a message can be wrong.

(in-package #:eikonal.harness.native.jobs-local)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition jobs-local-error (error)
  ((code :initarg :code :reader jobs-local-error-code))
  (:documentation
   "Base for every refusal the local job registry authors itself.

CODE is the stable machine-readable tag — `:UNKNOWN-JOB', `:JOB-LIMIT',
`:WAIT-ABORTED' — and is what a caller routes on.  Every subclass reports the
wording the original threw, so a surface that renders this family renders what it
rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (jobs-local-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Lookup and the isolation fence
;;; ---------------------------------------------------------------------------

(define-condition unknown-job-error (jobs-local-error)
  ((id :initarg :id :reader unknown-job-error-id))
  (:default-initargs :code :unknown-job)
  (:documentation "A job id that no live record answers.")
  (:report (lambda (condition stream)
             (format stream "unknown job ~a" (unknown-job-error-id condition)))))

(define-condition job-foreign-access-error (jobs-local-error)
  ((id :initarg :id :reader job-foreign-access-error-id))
  (:default-initargs :code :foreign-job-access)
  (:documentation
   "One caller reached an id owned by another session, which the isolation fence
refuses.")
  (:report (lambda (condition stream)
             (format stream "job ~a belongs to another session"
                     (job-foreign-access-error-id condition)))))

;;; ---------------------------------------------------------------------------
;;; start's preflight
;;; ---------------------------------------------------------------------------

(define-condition empty-job-kind-error (jobs-local-error)
  ()
  (:default-initargs :code :empty-job-kind)
  (:documentation "A producer declared no kind, so no id prefix exists.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "invalid job kind: expected a non-empty string"))))

(define-condition empty-job-label-error (jobs-local-error)
  ()
  (:default-initargs :code :empty-job-label)
  (:documentation "A producer declared no label, so the model would see nothing.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "invalid job label: expected a non-empty string"))))

(define-condition invalid-output-limit-error (jobs-local-error)
  ((value :initarg :value :reader invalid-output-limit-error-value))
  (:default-initargs :code :invalid-output-limit)
  (:documentation
   "A production declared an output-limit byte cap that is not a positive safe
integer.")
  (:report (lambda (condition stream)
             (format stream "invalid outputLimitBytes: expected a positive safe integer, got ~s"
                     (invalid-output-limit-error-value condition)))))

(define-condition job-limit-error (jobs-local-error)
  ((limit :initarg :limit :reader job-limit-error-limit))
  (:default-initargs :code :job-limit)
  (:documentation
   "One owner already holds the configured maximum of live jobs.")
  (:report (lambda (condition stream)
             (format stream
                     "background job limit reached for this owner (limit: ~a); ~
                      use job_kill to stop an unneeded job, wait for it to finish, then retry"
                     (job-limit-error-limit condition)))))

(define-condition no-job-controller-error (jobs-local-error)
  ()
  (:default-initargs :code :no-job-controller)
  (:documentation
   "No attached job controller serves the spec's owner, so a producer cannot start
work that owner could not collect or stop.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream
                     "background jobs unavailable: no job controller serves this agent ~
                      (load @deepseek-ai/dsh-tool-jobs in its composition)"))))

(define-condition missing-agent-registry-error (jobs-local-error)
  ()
  (:default-initargs :code :missing-agent-registry)
  (:documentation
   "An owned job was registered with no agent registry mounted, so ownership cannot
be validated or cleaned up.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "background job ownership requires the agent registry ~
                             (load @deepseek-ai/dsh-agent)"))))

(define-condition stale-job-owner-error (jobs-local-error)
  ((id :initarg :id :reader stale-job-owner-error-id))
  (:default-initargs :code :stale-job-owner)
  (:documentation
   "The owner handed to `start' is not the agent currently registered under its id,
so the job could not be correlated with a live lifecycle.")
  (:report (lambda (condition stream)
             (format stream
                     "agent \"~a\" is not the registered agent instance ~
                      (background job owner must be live)"
                     (stale-job-owner-error-id condition)))))

;;; ---------------------------------------------------------------------------
;;; wait
;;; ---------------------------------------------------------------------------

(define-condition invalid-wait-timeout-error (jobs-local-error)
  ((value :initarg :value :reader invalid-wait-timeout-error-value))
  (:default-initargs :code :invalid-wait-timeout)
  (:documentation "A wait bound that is not a positive finite number of milliseconds.")
  (:report (lambda (condition stream)
             (format stream "invalid wait timeout: expected a positive number of milliseconds, got ~s"
                     (invalid-wait-timeout-error-value condition)))))

(define-condition wait-aborted-error (jobs-local-error)
  ()
  (:default-initargs :code :wait-aborted)
  (:documentation "The caller's signal cancelled the WAIT; the job itself stays live.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "wait aborted"))))
