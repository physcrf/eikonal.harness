;;;; execution-pipeline.lisp --- one tool call's execution pipeline
;;;;
;;;; Extracted from INDEX.LISP: the registry owns definitions, views, and the
;;;; waterfall listeners; this file owns what happens between a view's
;;;; `:prepare' and its final stage — cancellation state, execution creation,
;;;; dispatch, and the body call.
;;;;
;;;; Loaded after INDEX and before SCHEDULER.  INDEX's view constructor refers
;;;; to SHAPE-DISPATCH-LOG, which is why that one name is declared forward; the
;;;; scheduler compiles later because it drives these stages.

(in-package #:eikonal.harness.native.tools)

;;; ---------------------------------------------------------------------------
;;; The sub-dispatch log waterfall
;;; ---------------------------------------------------------------------------

(defun shape-dispatch-log (registry dispatch)
  "Run the `tools/ptc-dispatch-log' waterfall over one settled sub-dispatch.

Answers the content the bridge should log on `tool/ptc-dispatch'.  Contained: when
a listener throws, the original settled content is logged, because that failure
must not fail the dispatch or omit the settle event.  Private to the bridge this
registry constructs, which receives it as a capability parameter — the waterfall,
not this invoker, is the public extension point."
  (handler-case
      (host:context-waterfall
       (scope-target (tool-runtime-service-context registry) registry (getf dispatch :agent))
       'tools/ptc-dispatch-log dispatch
       (lambda (dispatch next)
         (declare (ignore next))
         (getf dispatch :content)))
    (error (condition)
      (%warn registry
             "tools: ptc-dispatch-log listener failed for ~a: ~a; logging the original settled content"
             (getf dispatch :name) (%error-message condition))
      (getf dispatch :content))))

;;; ---------------------------------------------------------------------------
;;; The execution pipeline
;;; ---------------------------------------------------------------------------
;;; One call crosses snapshot, ordered pre-policy, monotonic guards, an
;;; around-dispatch waterfall, the body, ordered post-policy, a tool-owned content
;;; transform, and final materialization.  The registry mints the execution object
;;; once and keeps its identity in weak tables, so the pipeline's views are
;;; readonly by convention: every phase reads the same plist the caller's input
;;; produced.

(defstruct (cancellation-state (:constructor %make-cancellation-state
                                 (&key caller-signal)))
  "One execution's caller cancellation and whether its body has started."
  (caller-signal nil :read-only t)
  (body-invoked-p nil))

(defun %cancellation-state (registry exec)
  "EXEC's caller cancellation and dispatch state, or the invariant failure."
  (or (gethash exec (%cancellation-states registry))
      (error 'missing-cancellation-state-error)))

(defun %deferred-contexts-of (registry exec)
  "The growable list of contexts EXEC's body deferred, or the invariant failure."
  (or (gethash exec (%deferred-contexts registry))
      (error 'unprepared-execution-error)))

(defun caller-cancelled-p (registry exec)
  "Whether EXEC's ORIGINAL caller signal is currently aborted."
  (abort-signal-aborted-p
   (cancellation-state-caller-signal (%cancellation-state registry exec))))

(defun mark-canonical (registry exec result)
  "Mark RESULT as registry-normalized for EXEC's token only."
  (setf (gethash result (%canonical-results registry))
        (execution-token exec))
  result)

(defun materialize-final-result (result)
  "Materialize the authoritative commit outcome once, immediately before notification.

The presentation fields are snapshotted and the successful value rides outside
that snapshot, as upstream's spread does: a failure carries no value at all, and a
success carries the one the body produced rather than a copy of it."
  (let* ((result (tool-result-from-plist result))
         (presentation (append (list :content (tool-result-content result))
                               (when (tool-result-meta-present-p result)
                                 (list :meta (tool-result-meta result)))
                               (when (tool-result-additional-contexts-present-p result)
                                 (list :additional-contexts
                                       (tool-result-additional-contexts result))))))
    (if (tool-result-is-error-p result)
        (%materialize-presentation (list* :is-error t
                                         :error (tool-result-error result)
                                          presentation))
        (let ((detached (%materialize-presentation
                         (append (list :is-error nil) presentation
                                 (when (eq t (tool-result-concludes-turn-p result))
                                   (list :concludes-turn t))))))
          (deep-freeze (%with-field detached :value (tool-result-value result)))))))

(defun create-success-result (registry exec tool candidate)
  "Snapshot, validate, render, and optionally project one successful body value."
  (let ((name (%definition-name tool))
        (output (%tool-output tool)))
    (let ((detached (%snapshot-tool-value name candidate)))
      (let ((violations (validate-json-schema-value (%output-schema output) detached "value")))
        (when violations
          (error (make-tool-output-error name violations))))
      (let* ((value (deep-freeze detached))
             (content (nth-value 0 (%project name "render" (%output-render output)
                                            (execution-arguments exec) value)))
             (projector (%field output "presentation-meta"))
             ;; Presentation metadata is computed only for a TOP-LEVEL call: a
             ;; nested composite dispatch ferries its value, not its card.
             (meta-present (and (null (execution-parent exec)) (not (null projector))))
             (meta (when meta-present
                     (nth-value 0 (%project name "presentationMeta" projector
                                            (execution-arguments exec) value))))
             (concludes (gethash exec (%concluding-executions registry))))
        (mark-canonical
         registry exec
         (materialize-final-result
          (append (list :is-error nil :value value :content content)
                  (when meta-present (list :meta meta))
                  (when concludes (list :concludes-turn t)))))))))

(defun normalize-dispatch-result (registry exec result)
  "Normalize an around-dispatch wrapper's authored result through the output contract."
  (let ((token (execution-token exec)))
    (if (eq (gethash result (%canonical-results registry)) token)
        result
      (let ((result (tool-result-from-plist result)))
        (if (tool-result-is-error-p result)
            (mark-canonical registry exec
                            (append (list :is-error t
                                          :error (tool-result-error result)
                                          :content (tool-result-content result))
                                    (when (tool-result-meta-present-p result)
                                      (list :meta (tool-result-meta result)))
                                    (when (tool-result-additional-contexts-present-p result)
                                      (list :additional-contexts
                                            (tool-result-additional-contexts result)))))
            (let ((tool (resolve-execution registry (execution-name exec)
                                           (execution-agent exec)
                                           (not (null (execution-parent exec)))
                                           (execution-tool-set exec))))
              (unless tool
                (error (make-tool-not-found-error (execution-name exec))))
              (let ((normalized (create-success-result registry exec tool
                                                       (tool-result-value result))))
                (mark-canonical registry exec
                                (if (tool-result-additional-contexts-present-p result)
                                    (%with-field normalized :additional-contexts
                                                 (%contexts
                                                  (tool-result-additional-contexts result)))
                                    normalized)))))))))

(defun cancellation-result (registry exec prior)
  "The canonical cancellation outcome, selected by whether the body started."
  (if (cancellation-state-body-invoked-p (%cancellation-state registry exec))
      (tool-aborted-result prior)
      (tool-aborted-before-dispatch-result prior)))

(defun service-ask (registry exec ask)
  "Resolve an `ask' decision to allow or deny through the approval seam.

The seam is consumed opportunistically: a deployment that composes no approval
service keeps the historical degrade to deny, and an unmount mid-session degrades
the same way on the next ask.  An agent-less execution also degrades — without an
agent there is no session to audit to and no UI to route to.  Otherwise the
outcome maps one-to-one: `:ALLOWED-ONCE' proceeds, and the three non-grants deny
with distinct reasons so the model can tell a human \"no\" from an absent
approval channel."
  (let* ((approval (tool-runtime-service-approval registry))
         (name (execution-name exec))
         (ask-reason (tool-decision-reason ask)))
    (cond
      ((null approval)
       (list :decision (%make-tool-decision
                        :kind :deny
                        :reason (or ask-reason
                                    (format nil "tool ~s requires approval (not yet supported)" name))
                        :source :approval
                        :info (list :code "APPROVAL_UNAVAILABLE")
                        :ask ask)
             :approval-cancelled nil))
      ((null (execution-agent exec))
       (list :decision (%make-tool-decision
                        :kind :deny
                        :reason (format nil "tool ~s requires approval, but the call has no agent to route it through" name)
                        :source :approval
                        :info (list :code "APPROVAL_UNAVAILABLE")
                        :ask ask)
             :approval-cancelled nil))
      (t
       (let ((request (append (list :agent (execution-agent exec)
                                    :tool-name name
                                    :call-id (execution-call-id exec))
                              (when ask-reason (list :reason ask-reason))
                              (list :signal (execution-signal exec))))
             (last-outcome nil))
         (labels ((ask (attempt)
                    (restart-case
                        (handler-bind
                          ((tool-approval-refused
                             (lambda (condition)
                               (declare (ignore condition))
                               (%warn registry
                                      "tools: approval for ~s refused; RECOVERY restarts are available"
                                      name))))
                        (let ((outcome (approval-service-request approval request)))
                          (setf last-outcome outcome)
                          (when (member outcome '(:rejected :cancelled :unavailable))
                            (signal 'tool-approval-refused
                                    :outcome outcome
                                    :tool-name name
                                    :call-id (execution-call-id exec)
                                    :attempt attempt))
                          outcome))
                      (request-approval (&optional (decision :allowed-once))
                        :report "Answer this approval request directly"
                        decision)
                      (retry-approval ()
                        :report "Ask the approval channel again"
                        (if (>= attempt *max-approval-retries*)
                            (or last-outcome :unavailable)
                            (ask (1+ attempt))))
                      (deny-approval ()
                        :report "Deny this tool call without asking again"
                        :rejected))))
           (let ((outcome (ask 0)))
             (case outcome
               (:allowed-once (list :decision (%make-tool-decision
                                              :kind :allow :source :approval :ask ask)
                                    :approval-cancelled nil))
               (:rejected (list :decision (%make-tool-decision
                                          :kind :deny
                                          :reason (format nil "the user rejected tool ~s" name)
                                          :source :approval
                                          :info (list :code "APPROVAL_REJECTED")
                                          :ask ask)
                                :approval-cancelled nil))
               (:cancelled (list :decision (%make-tool-decision
                                           :kind :deny
                                           :reason (format nil "approval for tool ~s was cancelled" name)
                                           :source :approval
                                           :info (list :code "APPROVAL_CANCELLED")
                                           :ask ask)
                                 :approval-cancelled t))
               (:unavailable (list :decision (%make-tool-decision
                                             :kind :deny
                                             :reason (format nil "tool ~s requires approval, but no approval channel is available" name)
                                             :source :approval
                                             :info (list :code "APPROVAL_UNAVAILABLE")
                                             :ask ask)
                                   :approval-cancelled nil))
               (t (assert-never outcome "ApprovalOutcome"))))))))))

(defun create-execution (registry input)
  "Materialize INPUT into a fresh execution, or the final result that ends it early.

INPUT is still the plist the batch planner builds: it is the boundary this
entry point consumes, and the single object below is what every later stage
carries.  Two shortcuts bypass the policy pipeline.  A MISSING TOOL keeps the
historical dispatch-stage UNKNOWN_TOOL path, so policy listeners still see every
name that reaches the registry.  A MODE-COLLAPSED call is deterministically
denied, so it terminates here: pre-execute listeners, approval `ask', and guards
must never observe — let alone approve — a call that can only fail.  Its
pre-dispatch abort still wins, because a collapse must not turn an
already-cancelled call into a different failure."
  (let* ((token (make-symbol "eikonal.harness.tool.execution"))
         (call-id (getf input :call-id))
         (root-call-id (or (getf input :root-call-id) call-id))
         (name (getf input :name))
         (agent (getf input :agent))
         (parent (getf input :parent))
         (signal (getf input :signal))
         (tool-set (getf input :tool-set))
         (schema (and (%stated-p input :schema) (getf input :schema)))
         (visible (tool-runtime-executable registry name agent tool-set))
         (collapsed (and visible (%collapses-p registry name agent (not (null parent)))))
         (deferred (make-array 4 :adjustable t :fill-pointer 0))
         ;; Snapshot the tool's own recovery declaration here: a later
         ;; re-registration must not change what this already-dispatched call
         ;; retries.
         (retryable (and visible (%field visible "retryable")))
         ;; The tool's safety class travels with the execution so the
         ;; approval gate can decide without re-resolving the tool after
         ;; the policy waterfall has already run.  A definition that
         ;; declares none is :UNKNOWN, which the gate treats as
         ;; approval-worthy: an unclassified tool can do anything.
         (safety (or (and visible (%field visible "safety")) :unknown))
         ;; The finalizer is captured BEFORE argument materialization: the
         ;; contract snapshots the callback when the call starts, because an
         ;; arguments getter can replace or clear the registered callback while
         ;; the value is snapshotted.  The collapse only decides whether the
         ;; CAPTURED callback is retained — the pre-dispatch abort keeps it, while
         ;; a live collapsed call (denied, or invalid-args) drops it.
         (captured (and visible (%tool-finalize-content visible)))
         (captured-projector (and visible (%tool-project-content visible))))
    (flet ((make-execution (&key arguments)
             (%make-execution
              :token token
              :call-id call-id
              :root-call-id root-call-id
              :name name
              :retryable retryable
              :signal signal
              :agent agent
              :parent parent
              :tool-set tool-set
              :schema schema
              :arguments arguments
              :defer-context nil
              :conclude-turn nil
              :safety safety))
           (finalizer-for ()
             (if (and collapsed (not (abort-signal-aborted-p signal))) nil captured))
           (projector-for ()
             (if (and collapsed (not (abort-signal-aborted-p signal))) nil captured-projector)))
      (handler-case
          (multiple-value-bind (detached present) (snapshot-json-value (getf input :arguments))
            (unless present
              (error 'execution-arguments-not-lossless-error))
            (let ((exec (make-execution :arguments (deep-freeze detached))))
              (setf (gethash exec (%deferred-contexts registry)) deferred)
              (setf (gethash exec (%content-finalizers registry)) (finalizer-for)
                    (gethash exec (%content-projectors registry)) (projector-for))
              (let ((state (%make-cancellation-state :caller-signal signal)))
                (setf (gethash exec (%cancellation-states registry)) state))
              (setf (execution-defer-context exec)
                    (lambda (context) (vector-push-extend context deferred) nil))
              (setf (execution-conclude-turn exec)
                    (lambda ()
                      (setf (gethash exec (%concluding-executions registry)) t)
                      nil))
              (cond
                (collapsed
                 (if (abort-signal-aborted-p signal)
                     (make-tool-stage :final-result :exec exec
                                      :result (tool-aborted-before-dispatch-result))
                     ;; The name IS visible, so the denial carries the route the
                     ;; model must take instead.  Without it the model reads a
                     ;; bare `unknown tool' for a tool the prompt just declared
                     ;; and concludes the deployment is broken.
                     (make-tool-stage :final-result :exec exec
                                      :result (%error-result
                                               (make-tool-not-found-error
                                                name
                                                (format nil "only `~a` is callable directly — call `~a` from inside a `~a` program instead"
                                                        +run-code-name+ name +run-code-name+))))))
                (t (make-tool-stage :ready :exec exec)))))
        (error (condition)
          (let ((exec (make-execution :arguments nil)))
            (setf (gethash exec (%content-finalizers registry)) (finalizer-for)
                  (gethash exec (%content-projectors registry)) (projector-for))
            (make-tool-stage :final-result :exec exec
                             :result (%error-result condition))))))))

(defun %safety-decision (registry exec gate)
  "Upgrade a default-allow GATE to an `ask' when the tool's safety class needs one.

The `tools/pre-execute' waterfall is the extension point: a listener that states
an explicit allow (a session grant, a deployment policy) is honoured.  Only the
fallback answer (`:source :default') is re-read here, so the built-in safety table
cannot override a decision a deployment deliberately made, and a listener that
already denied or asked keeps its answer.

The approval service and the agent's session are both required: without them
there is nobody to ask and no durable log to audit the pair to, which is the same
degrade SERVICE-ASK documents.  The policy is the session's durable one, so a
`:never' session (the deterministic CI stance) runs without a prompt and the
default `:ask' asks before write, execute, network, and unclassified tools.
"
  (when (and (eq (tool-decision-kind gate) :allow)
             (eq (or (tool-decision-source gate) :default) :default))
    (let* ((approval (tool-runtime-service-approval registry))
           (agent (execution-agent exec))
           ;; A hand-built fixture may carry an agent-shaped plist instead of an
           ;; AGENT instance (the tool-bundle tests do).  Read both shapes, the
           ;; way the filesystem tools already read their session member.
           (session (typecase agent
                      (agent (agent-session agent))
                      (cons (and (evenp (length agent))
                                 (getf agent :session)))
                      (t nil)))
           (safety (or (execution-safety exec) :unknown)))
      (when (and approval session
                 (approval-service-turn-open-p approval session)
                 (approval-required-p
                  (approval-service-effective-policy approval session)
                  safety))
        (%make-tool-decision
         :kind :ask
         :source :safety
         :reason (format nil "~a requires approval before it runs (~(~a~) action)"
                         (execution-name exec) safety))))))

(defun prepare-execution (registry input next)
  "Snapshot INPUT and run the ordered pre-execute and guard stages.

NEXT receives the scheduler step the caller should take, which is the original's
continuation: `execute' completes the pipeline from it, while the staged
scheduler's PREPARE answers it unchanged."
  (let ((created (create-execution registry input)))
    (unless (eq (tool-stage-kind created) :ready)
      (return-from prepare-execution (funcall next created)))
    (let ((exec (tool-stage-exec created)))
      (when (caller-cancelled-p registry exec)
        (return-from prepare-execution
          (funcall next (make-tool-stage :final-result :exec exec
                                         :result (tool-aborted-before-dispatch-result)))))
      (handler-case
          (let* ((carrier (scope-target (tool-runtime-service-context registry) registry (execution-agent exec)))
                 (gate (tool-decision-from-plist
                        (host:context-waterfall
                         carrier 'tools/pre-execute exec
                         (lambda (exec next)
                           (declare (ignore exec next))
                           (list :kind :allow :source :default)))))
                 ;; The safety table is the last reader, after every policy
                 ;; listener has had its say.  It only upgrades the fallback
                 ;; allow, so an explicit listener decision always wins.
                 (gate (or (%safety-decision registry exec gate) gate))
                 (resolution (if (eq (tool-decision-kind gate) :ask)
                                 (service-ask registry exec gate)
                                 (list :decision gate :approval-cancelled nil)))
                 (decision (tool-decision-from-plist (getf resolution :decision))))
            (cond
              ;; An abort that overtook the approval question wins over it; an
              ;; abort observed after a decision that did not come from the
              ;; approval channel is the ordinary check below.
              ((and (caller-cancelled-p registry exec) (getf resolution :approval-cancelled))
               (funcall next (make-tool-stage :post-result :exec exec
                                              :result (tool-aborted-before-dispatch-result))))
              ((eq (tool-decision-kind decision) :cancel)
               (funcall next (make-tool-stage :post-result :exec exec
                                              :result (tool-aborted-before-dispatch-result))))
              (t
               (let ((reason (if (eq (tool-decision-kind decision) :allow)
                                 (guard-reason registry exec)
                                 (tool-decision-reason decision)))
                     (info (if (eq (tool-decision-kind decision) :deny)
                               (tool-decision-info decision)
                               nil)))
                 (cond
                   (reason
                    (funcall next
                             (make-tool-stage :post-result :exec exec
                                              :result (materialize-final-result
                                                       (list :content (vector (list :type :text
                                                                                    :text (format nil "Error: ~a" reason)))
                                                             :is-error t
                                                             :error (list* :message reason
                                                                           (when info (list :info info))))))))
                   ((caller-cancelled-p registry exec)
                    (funcall next (make-tool-stage :post-result :exec exec
                                                   :result (tool-aborted-before-dispatch-result))))
                   (t (funcall next (make-tool-stage :dispatch :exec exec))))))))
        (error (condition)
          (funcall next (make-tool-stage :final-result :exec exec
                                         :result (%error-result condition))))))))

(defun dispatch-tool-body (registry exec)
  "Dispatch the registered body with the original caller signal fused back in.

Cancellation never abandons the body: a started call runs to completion inside
this function before its outcome becomes ABORTED, and the fusion means an
around-wrapper's replacement signal cannot detach caller cancellation.

A body failure first signals TOOL-CALL-FAILED from inside three restarts —
RETRY-TOOL-CALL, CONTINUE-TOOL-CALL, and ABORT-TOOL-CALL.  With no handler the
signal returns and the canonical error result is produced exactly as before; a
handler that invokes a restart transfers control instead (see RECOVERY.LISP)."
  (let* ((state (%cancellation-state registry exec))
         (wrapper-signal (execution-signal exec))
         (fused (%fuse-tool-signals (cancellation-state-caller-signal state)
                                    wrapper-signal))
         (signal (fused-signal-signal fused)))
    (when (abort-signal-aborted-p signal)
      (funcall (fused-signal-dispose fused))
      (return-from dispatch-tool-body (tool-aborted-before-dispatch-result)))
    (setf (execution-signal exec) signal)
    (labels ((resolve-tool ()
               (or (resolve-execution registry (execution-name exec) (execution-agent exec)
                                      (not (null (execution-parent exec)))
                                      (execution-tool-set exec))
                   (error (make-tool-not-found-error (execution-name exec)))))
             (succeed (tool value)
               (handler-case
                   (let ((result (create-success-result registry exec tool value)))
                     (if (abort-signal-aborted-p signal)
                         (tool-aborted-result result)
                         result))
                 (error (condition) (%error-result condition))))
             (attempt (number)
               (restart-case
                   (handler-case
                       (let* ((tool (resolve-tool))
                              (returned nil)
                              (failure nil))
                         (handler-case
                             (progn
                               (setf (cancellation-state-body-invoked-p state) t)
                               (setf returned
                                     (funcall (%tool-execute tool)
                                              (execution-arguments exec) exec)))
                           (error (cause)
                             ;; The registry's policy is a real handler on the
                             ;; signalled condition: it sees the original cause
                             ;; and can invoke any recovery restart.  A policy
                             ;; failure must not replace the body's own failure,
                             ;; so it is contained; a restart it invokes unwinds
                             ;; past this clause.
                             (handler-bind
                                 ((tool-call-failed
                                    (lambda (condition)
                                      (unless (abort-signal-aborted-p signal)
                                        (let ((policy (tool-runtime-recovery-policy
                                                       registry)))
                                          (when policy
                                            (handler-case
                                                (funcall policy
                                                         (tool-call-failed-cause
                                                          condition)
                                                         (tool-call-failed-exec
                                                          condition))
                                              (error () nil))))))))
                               (signal 'tool-call-failed
                                       :cause cause :exec exec :attempt number))
                             (setf failure cause)))
                         (if failure
                             (%error-result failure)
                             (succeed tool returned)))
                     (error (condition) (%error-result condition)))
                 (retry-tool-call (&optional reason)
                   :report "Retry this tool call"
                   (declare (ignore reason))
                   (if (>= number (%max-retry-attempts registry))
                       (%error-result
                        (make-condition 'tool-retry-exhausted-error
                                        :tool-name (execution-name exec)
                                        :attempts (1+ number)
                                        :message (format nil
                                                         "tool ~s still failed after ~d attempts"
                                                         (execution-name exec)
                                                         (1+ number))))
                       (progn
                         ;; A failed attempt may already have deferred contexts;
                         ;; keeping them would duplicate the note once the retry
                         ;; succeeds.
                         (let ((deferred (%deferred-contexts-of registry exec)))
                           (setf (fill-pointer deferred) 0))
                         (attempt (1+ number)))))
                 (continue-tool-call (value)
                   :report "Use a supplied value as this tool call's result"
                   (handler-case
                       (succeed (resolve-tool) value)
                     (error (condition) (%error-result condition))))
                 (abort-tool-call (&optional (message "tool call aborted by a recovery handler")
                                             (code "TOOL_RECOVERY_ABORTED"))
                   :report "Abort this tool call with a recovery error"
                   (%error-result
                    (make-condition 'tool-recovery-aborted-error
                                    :message message :code code))))))
      (unwind-protect
           (attempt 0)
        (funcall (fused-signal-dispose fused))
        (setf (execution-signal exec) wrapper-signal)))))

