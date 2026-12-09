;;;; scheduler.lisp --- the scheduled execution pipeline and the tool runtime
;;;;
;;;; Extracted from INDEX.LISP.  The registry owns definitions, views, and the
;;;; execution waterfall; this file owns the stage machine that runs one call:
;;;; around-dispatch, the body, post-execute, finalize/finish, and the scheduler
;;;; object BATCH and RUN-CODE drive.
;;;;
;;;; Loaded after INDEX and before BATCH: INDEX does not refer to it, BATCH and
;;;; RUN-CODE do, so the order carries the dependency without a forward
;;;; declaration.

(in-package #:eikonal.harness.native.tools)

(defun dispatch-scheduled-execution (registry exec)
  "Run around-dispatch and the body, then carry deferred context onto the result.

Tool and unknown-tool failures still receive post-execute; only a pipeline failure
is already final."
  (handler-case
      (let* ((carrier (scope-target (tool-runtime-service-context registry) registry (execution-agent exec)))
             (result (host:context-waterfall
                      carrier 'tools/execute exec
                      (lambda (inner next)
                        (declare (ignore next))
                        (dispatch-tool-body registry inner))))
             (normalized (normalize-dispatch-result registry exec result))
             (deferred (coerce (%deferred-contexts-of registry exec) 'list)))
        (let ((carried (if (null deferred)
                           normalized
                           (mark-canonical registry exec
                                           (%with-field normalized :additional-contexts
                                                        (%merge-contexts deferred (getf normalized :additional-contexts)))))))
          (make-tool-stage :post-result
                           :result (if (and (caller-cancelled-p registry exec)
                                            (not (getf carried :is-error)))
                                       (cancellation-result registry exec carried)
                                       carried))))
    (error (condition)
      (make-tool-stage :final-result :result (%error-result condition)))))

(defun post-execute (registry exec result)
  "Run the `tools/post-execute' waterfall and apply its decision.

`accept' keeps the call successful, replacing the content when one is given;
`block' turns it into an `isError' whose content is the corrective feedback.
Either may attach additional contexts, which ride on the returned result for the
loop's active-batch FIFO.  Context deferred by the body survives an accepted
result but is discarded when the outer call is blocked: a block exposes only what
the blocking decision supplied."
  (let* ((result (tool-result-from-plist result))
         (result-wire (tool-result-to-plist result))
         (carrier (scope-target (tool-runtime-service-context registry) registry (execution-agent exec)))
         (decision (host:context-waterfall
                    carrier 'tools/post-execute exec result-wire
                    (lambda (exec result next)
                      (declare (ignore exec result next))
                      (list :kind :accept))))
         (decision-contexts (getf decision :additional-contexts)))
    (if (eq (getf decision :kind) :block)
        (let ((feedback (getf decision :feedback))
              (message (%failure-message-from-content (getf decision :feedback))))
          (mark-canonical registry exec
                          (list* :content feedback
                                 :is-error t
                                 :error (list :message message)
                                 (let ((contexts (%contexts decision-contexts)))
                                   (when (plusp (length contexts))
                                     (list :additional-contexts contexts))))))
        (progn
          (when (and (%stated-p decision :content) (%stated-p decision :value))
            (error 'post-execute-replaces-both-error))
          (let ((additional (%merge-contexts (tool-result-additional-contexts result)
                                             decision-contexts)))
            (cond
              ((%stated-p decision :value)
               (when (tool-result-is-error-p result)
                 (error 'post-execute-replaces-failed-value-error))
               (let ((tool (resolve-execution registry (execution-name exec) (execution-agent exec)
                                               (not (null (execution-parent exec)))
                                               (execution-tool-set exec))))
                 (unless tool
                   (error (make-tool-not-found-error (execution-name exec))))
                 (let ((replaced (create-success-result registry exec tool (getf decision :value))))
                   (mark-canonical registry exec
                                   (if (plusp (length additional))
                                       (%with-field replaced :additional-contexts additional)
                                       replaced)))))
              (t
               (let ((next (if (getf decision :content)
                               (%with-field result-wire :content (getf decision :content))
                               result-wire)))
                 (mark-canonical registry exec
                                 (if (plusp (length additional))
                                     (%with-field next :additional-contexts additional)
                                     next))))))))))

(defun apply-projected-content (registry exec result)
  "Apply the snapshotted execution-prepared content transform before post-execute.

A NIL answer preserves the content, and a throwing projector is contained: the
contract requires it to be total, so a failure must not fail the call."
  (let ((projector (gethash exec (%content-projectors registry))))
    (if (null projector)
        result
        (handler-case
            (let ((content (funcall projector exec result)))
              (if (null content) result (%with-field result :content content)))
          (error () result)))))

(defun apply-final-content (registry exec result)
  "Apply the snapshotted tool-owned content transform without exposing other fields.

A NIL answer preserves the content, which is the original's `undefined'."
  (let ((finalizer (gethash exec (%content-finalizers registry))))
    (if (null finalizer)
        result
        (let ((content (funcall finalizer exec result)))
          (if (null content) result (%with-field result :content content))))))

(defun notify-result (registry exec result)
  "Notify observers without exposing a mutation or error channel into the outcome.

Dispatched in parallel rather than by emit because the port's emit does not
contain a throwing listener, and an observer failure must never fail the call; see
the file header for the `internal/dispatch' mode this costs."
  ;; The observer waterfalls are the wire boundary: LISTENERS see the plist the
  ;; durable log's shape is written in, and the object stays inside the pipeline.
  (let* ((wire (execution-to-plist exec))
         (ctx (tool-runtime-service-context registry)))
    (deep-freeze wire)
    (handler-case
        (progn
          (host:context-parallel (scope-target ctx registry (execution-agent exec))
                                   'tools/result wire result)
          ;; The wire result is what observers already receive; the outcome is
          ;; the same result read as status/code/recoveries, so a surface can
          ;; route without parsing a message.
          (host:context-parallel (scope-target ctx registry (execution-agent exec))
                                   'tools/outcome wire (tool-outcome result)))
      (error (condition)
        (dolist (inner (if (typep condition 'host:aggregate-error)
                           (host:aggregate-error-errors condition)
                           (list condition)))
          (%warn registry
                 "tool ~s (~a): tools/result observer failed: ~a"
                 (execution-name exec) (execution-call-id exec)
                 (%error-message inner)))))))

(defun finalize-scheduled-execution (registry exec result)
  "Run ordered post-execute, then finalize, materialize, and notify."
  (handler-case
      (let* ((projected (apply-projected-content registry exec result))
             (post-result (post-execute registry exec projected)))
        (finish-scheduled-execution
         registry exec
         (if (and (caller-cancelled-p registry exec) (not (getf post-result :is-error)))
             (cancellation-result registry exec post-result)
             post-result)))
    (error (condition)
      (finish-scheduled-execution registry exec (%error-result condition)))))

(defun finish-scheduled-execution (registry exec result)
  "Materialize the candidate, apply the content transform, materialize, and notify.

Two materializations, as upstream has: a failure discovered in either step is
itself materialized, so what observers receive is always the frozen commit
outcome."
  (let* ((materialized (handler-case (materialize-final-result result)
                         (error (condition) (materialize-final-result (%error-result condition)))))
         (final (handler-case
                    (materialize-final-result (apply-final-content registry exec materialized))
                  (error (condition) (materialize-final-result (%error-result condition))))))
    ;; Observers still receive the frozen wire plist; the caller gets the typed
    ;; view, which the scheduler's consumers already speak.
    (notify-result registry exec final)
    (tool-result-from-plist final)))

(defun complete-scheduled-execution (registry prepared)
  "Complete the pipeline from the scheduler step PREPARE answered."
  (case (tool-stage-kind prepared)
    (:dispatch
     (let ((dispatched (dispatch-scheduled-execution registry (tool-stage-exec prepared))))
       (if (eq (tool-stage-kind dispatched) :post-result)
           (finalize-scheduled-execution registry (tool-stage-exec prepared)
                                        (tool-stage-result dispatched))
           (finish-scheduled-execution registry (tool-stage-exec prepared)
                                       (tool-stage-result dispatched)))))
    (:post-result
     (finalize-scheduled-execution registry (tool-stage-exec prepared)
                                  (tool-stage-result prepared)))
    (:final-result
     (finish-scheduled-execution registry (tool-stage-exec prepared)
                                 (tool-stage-result prepared)))
    (t (assert-never (tool-stage-kind prepared) "scheduled tool preparation"))))

;;; ---------------------------------------------------------------------------
;;; The staged scheduler, and the one entry point
;;; ---------------------------------------------------------------------------

(defun prepare-scheduled-execution (registry input)
  "Run the ordered pre-execute and guard stages for the scheduler.

Internal: ordinary callers use TOOL-RUNTIME-EXECUTE, which completes from here."
  (prepare-execution registry input (lambda (prepared) prepared)))

(defstruct (tool-scheduler (:constructor %make-tool-scheduler
                               (&key prepare dispatch finalize finish)))
  "The staged tool scheduler's four stages, as objects rather than a plist.

Each slot is a function; PREPARE and DISPATCH answer stage plists, FINALIZE and
FINISH answer the typed TOOL-RESULT view."
  (prepare nil :read-only t)
  (dispatch nil :read-only t)
  (finalize nil :read-only t)
  (finish nil :read-only t))

(defun tool-runtime-scheduler (registry)
  "The staged scheduler view of REGISTRY, as a plist of four stages.

The original keys this interface with a private unique symbol so it stays off the
generated service API while the agent loop can still reach it; an exported
function is how a Common Lisp caller reaches a staged interface.

  :PREPARE   materialize the input, run the ordered pre-execute/guard gate, and
             answer what stage follows
  :DISPATCH  run only the around-dispatch and body stage
  :FINALIZE  run post-execute and the tool-owned content transform, then
             materialize and notify; answers a TOOL-RESULT
  :FINISH    run the content transform, then materialize and notify, without
             post-execute; answers a TOOL-RESULT

PREPARE and DISPATCH answer their stage plists.  The two terminal stages answer
the typed view, which is what the agent loop and the `run_code' bridge consume;
TOOL-RUNTIME-EXECUTE converts that view back for the public plist boundary."
  (%make-tool-scheduler
   :prepare (lambda (input) (prepare-scheduled-execution registry input))
   :dispatch (lambda (exec) (dispatch-scheduled-execution registry exec))
   :finalize (lambda (exec result) (finalize-scheduled-execution registry exec result))
   :finish (lambda (exec result) (finish-scheduled-execution registry exec result))))

(eikonal.harness.util.closed-set:define-closed-set +scheduled-result-forms+
    scheduled-result-form-p
  (:plist :typed))

(eikonal.harness.util.closed-set:define-closed-dispatch %serialize-scheduled-result
    (result-form result) +scheduled-result-forms+
  (:plist (tool-result-to-plist result))
  (:typed result))

(defun tool-runtime-execute (registry input &key (result-form :plist))
  "Execute one same-process call through every pipeline stage.

INPUT is a plist of `:CALL-ID', `:NAME', `:ARGUMENTS', `:SIGNAL', and optionally
`:ROOT-CALL-ID', `:SCHEMA', `:AGENT', and `:PARENT'.  The registry assigns the
correlation token before policy begins.

RESULT-FORM is `:PLIST' (the default) for the wire result the durable log and
`tools/result' observers expect, or `:TYPED' for the TOOL-RESULT view.  A caller
that wants the accessors opts in; no existing caller changes."
  (let ((result (prepare-execution
                 registry input
                 (lambda (prepared)
                   (complete-scheduled-execution registry prepared)))))
    (%serialize-scheduled-result result-form result)))

