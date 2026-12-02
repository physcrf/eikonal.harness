;;;; errors.lisp --- the refusals the job-registry seam authors itself
;;;;
;;;; Port of the refusal sites in `jobs/jobs/src/index.ts'.  Upstream writes two,
;;;; both bare: the abstract-seam guard in the constructor, and nothing else —
;;;; the abstract methods are TypeScript `abstract', so a subclass that omits one
;;;; is a build failure rather than a runtime one.  Nothing is abstract here, so
;;;; each method's base method signals instead, which is what the port's
;;;; UNIMPLEMENTED-OPERATION-ERROR exists for.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     Every refusal here is a bare `Error' upstream, so the classes are new
;;;;     information rather than a ported shape.  JOB-REGISTRY-ERROR-CODE is the
;;;;     programmatic tag and no caller parses a report.
;;;;   A report is derived from the condition's own slots
;;;;     A refusal that names a value the caller needs keeps that value in a slot
;;;;     and computes the report from it: one place a message can be wrong.

(in-package #:eikonal.harness.native.jobs)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition job-registry-error (error)
  ((code :initarg :code :reader job-registry-error-code))
  (:documentation
   "Base for every refusal the job-registry seam authors itself.

CODE is the stable machine-readable tag — `:UNIMPLEMENTED-OPERATION',
`:ABSTRACT-JOB-REGISTRY' — and is what a caller routes on.  Every subclass reports
the wording the original threw, so a surface that renders this family renders what
it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (job-registry-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The seam's two refusals
;;; ---------------------------------------------------------------------------

(define-condition unimplemented-operation-error (job-registry-error)
  ((object-class :initarg :object-class :reader unimplemented-operation-error-object-class)
   (operation :initarg :operation :reader unimplemented-operation-error-operation))
  (:default-initargs :code :unimplemented-operation)
  (:documentation
   "One abstract registry member was called and the implementation owes nothing.

The original's `abstract' erases at runtime, so a concrete registry that omits a
member fails at the call; nothing is abstract here, so the base method signals
this instead, naming the class and the operation.  A second implementation
registering under the same context is the host's duplicate-service refusal and
not this one.")
  (:report (lambda (condition stream)
             (format stream "~a does not implement ~(~a~)"
                     (unimplemented-operation-error-object-class condition)
                     (unimplemented-operation-error-operation condition)))))

(define-condition abstract-job-registry-error (job-registry-error)
  ()
  (:default-initargs :code :abstract-job-registry)
  (:documentation
   "The abstract seam itself was mounted as a composition row.

`abstract' erases at runtime upstream, so a composition row naming this package
would register a `jobs' service with no method implementations and fail far from
the misconfiguration.  The constructor refuses instead, which is the loud failure
the original's `new.target === JobRegistry' check buys.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream
                     "@deepseek-ai/dsh-jobs is the abstract job registry seam; ~
                      load an implementation such as @deepseek-ai/dsh-jobs-local instead"))))

;;; ---------------------------------------------------------------------------
;;; Event delivery
;;; ---------------------------------------------------------------------------

(define-condition job-event-listener-failed (condition)
  ((event :initarg :event :reader job-event-listener-failed-event)
   (cause :initarg :cause :reader job-event-listener-failed-cause))
  (:documentation
   "One job event listener failed while the stream was delivering EVENT.

It is a CONDITION rather than an ERROR: delivery is the emitter's loop, and the
failure must neither stop the other listeners nor unwind the publisher.  SIGNAL
makes the failure observable to a handler-bind, while the stream's documented
fallback continues with the remaining listeners (the original's callbacks are
`contained by the registry, never awaited').")
  (:report (lambda (condition stream)
             (format stream "job event listener failed: ~a"
                     (job-event-listener-failed-cause condition)))))
