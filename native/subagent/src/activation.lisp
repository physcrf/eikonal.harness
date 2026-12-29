;;;; activation.lisp --- the shared driver for in-process one-shot subagents
;;;;
(in-package #:eikonal.harness.native.subagent)

;;; ---------------------------------------------------------------------------
;;; The terminal vocabulary
;;; ---------------------------------------------------------------------------

(defun to-stop-reason (reason)
  "Map a session turn outcome to the subagent seam's terminal vocabulary."
  (case (and reason (getf reason :kind))
    (:completed :completed)
    (:max-tokens :max-tokens)
    (:aborted :aborted)
    ;; A pre-step rejection discarded the claimed prompt: the task was declined,
    ;; and the caller must not read the run as done.
    (:blocked :refusal)
    ;; `:error', `:interrupted', and an outcome the log never recorded all read
    ;; the same way — never as success.
    (t :error)))

;;; ---------------------------------------------------------------------------
;;; Establishment
;;; ---------------------------------------------------------------------------

(defun start-in-process-run (request &optional options)
  "Establish and drive one in-process one-shot child.

REQUEST is the trusted typed start request the seam resolved: `:PARENT',
`:PROMPT', `:SIGNAL', `:MAX-DEPTH', `:DESCRIPTOR', `:AGENT-OPTIONS',
`:TOOL-FILTER', `:PERSONA', and `:OUTPUT-SCHEMA' (each optional member stated
only when it is wanted).  OPTIONS carries what the provider contributes: `:SEED',
the completed-turn prefix a forked child inherits, present only when there is one.

Fulfillment means the child is published in the registry, its one prompt has been
delivered, and the run carries the settled result; a rejection means the factory's
unpublished creation transaction reached quiescence without publishing a child.
Every start appends its resolved descriptor inside the child's initial turn."
  (assert-subagent-max-depth (getf request :max-depth))
  (let* ((services (getf request :services))
         (signal (getf request :signal)))
    (when (and signal (abort-signal-aborted-p signal))
      (error "subagent request was aborted before child publication"))
    (let* ((parent (getf request :parent))
           (parent-ctx (agent-ctx parent))
           (child-depth (resolve-child-depth parent (getf request :max-depth)))
           (child-id (random-uuid))
           (seeded-p (and options (member :seed options) t))
           (seed (and seeded-p (getf options :seed)))
           (activation-boundary (session-log-offset (if seeded-p (length seed) 0)))
           ;; Captured before anything can switch: a later parent switch belongs
           ;; to the parent's future.
           (inherited (capture-delegated-policy-overrides parent services))
           (structured nil))
      (let* ((setup
              (lambda (child-ctx child)
                (session-append (agent-session child) :subagent/descriptor
                                (getf request :descriptor))
                (append-delegated-policy-overrides (agent-session child) inherited)
                (let ((composition
                        (make-child-composition
                         :persona (getf request :persona)
                         :tool-filter (getf request :tool-filter)
                         :agent-preset (getf request :agent-preset))))
                  (apply-child-composition child-ctx parent composition services)
                  (note-explicit-preset child composition))
                (when (member :output-schema request)
                  (setf structured (attach-structured-runtime
                                    child-ctx (getf request :output-schema)
                                    ;; The driver's single run has no owned
                                    ;; children of its own; activation settles
                                    ;; them before this window opens.
                                    (constantly t)
                                    services)))
                ;; The setup window answers nothing: the factory keeps its
                ;; return value as a lifecycle callback, and the structured
                ;; attachment is not one.
                nil))
             (handle
              (agent-registry-create
               (subagent-services-agents services)
               parent-ctx
               (append (list :session-id child-id
                             :parent-agent parent
                             :meta (child-session-meta
                                    parent child-depth seeded-p
                                    (getf request :agent-preset)
                                    (child-directory
                                     parent (getf request :cwd)
                                     (subagent-services-working-directory services))
                                    (subagent-services-agent-presets services)))
                       (when seeded-p (list :seed seed))
                       (list :inherited-event-count activation-boundary
                             :agent-options (resolve-child-agent-options
                                             parent (getf request :agent-options) child-depth)
                             :signal signal
                             :setup setup)))))
        ;; HN1.5.5: a one-shot child runs its turn on its own agent thread, so
        ;; its session and inbox have a single writer and a parent can reach it
        ;; from elsewhere while it works.  The runner is created only after
        ;; publication, so no command can observe a half-built agent.
        (ensure-agent-runner (getf handle :agent))
        (drive-published-run handle signal (getf request :prompt)
                             child-id activation-boundary structured)))))

;;; ---------------------------------------------------------------------------
;;; One run's lifecycle
;;; ---------------------------------------------------------------------------

(defun drive-published-run (handle signal prompt child-id boundary structured)
  "Wrap a published child in the single run lifecycle this driver owns.

The lifecycle is signal handoff, one turn, result settlement, and quiescent
disposal.  The one turn is driven here: the prompt is delivered and the loop runs
it to quiescence, which is what lets the run answer a settled result."
  (let* ((child (getf handle :agent))
         (cancelled nil)
         (unsubscribe
           (when signal
             (abort-signal-listen
              signal
              (lambda ()
                (setf cancelled t)
                (agent-cancel child (list :kind :parent))))))
         (completion (make-job-completion)))
    (when (and signal (abort-signal-aborted-p signal))
      ;; The creation transaction detaches its own creation-only listener before
      ;; returning; this check closes that handoff without reading an already
      ;; published child as a failed start.
      (setf cancelled t)
      (agent-cancel child (list :kind :parent)))
    (handler-case
        (progn
          (unless cancelled
            (let ((message (create-user-message prompt (list :kind :user))))
              ;; HN1.5.5: the child's turn now runs on its own runner, so the
              ;; parent's dynamic turn-budget bindings are not visible there.
              ;; Carry them with the message, as RUN-TURN does for a queued
              ;; turn; recovery handlers deliberately stay with the parent.
              (agent-register-turn-options
               child message
               (list :max-steps *turn-max-steps*
                     :max-wall-ms *turn-max-wall-ms*
                     :max-tokens *turn-max-tokens*
                     :max-cost *turn-max-cost*
                     :prices *turn-prices*))
              (agent-followup child message))
            (agent-when-idle child))
          (job-completion-settle
           completion
           (read-result child boundary cancelled structured)))
      (error (condition) (job-completion-fail completion condition)))
    (make-subagent-run
     :run-id child-id
     :local-agent child
     :result completion
     :dispose (lambda ()
                (when unsubscribe (funcall unsubscribe))
                (setf cancelled t)
                ;; The result channel owns run faults; disposal reports only the
                ;; failure to release the published handle, after it has tried.
                (let ((disposal (handler-case (progn (funcall (getf handle :dispose)) nil)
                                  (error (condition) condition))))
                  (when disposal (error disposal)))))))

(defun read-result (child boundary cancelled structured)
  "Read one settled CHILD's result from the events after its activation boundary.

`dropped-unrun' is deliberately unread: a one-shot prompt is claimed by its
awaited first turn almost immediately, and the owner's own teardown is CANCELLED
below.  A cancellation with no accounting turn therefore resolves through
`TO-STOP-REASON' of an absent reason, which is `:error' — never an overstated
success.  The output selection is the seam's own rule, so a partial answer
survives cancellation and truncation."
  (let* ((own (session-events (agent-session child) boundary nil :decode t))
         (work (fold-consumed-work own))
         (end (consumed-work-end work))
         (reason (and end (turn-end-event-reason end)))
         (output (or (final-assistant-output own) #()))
         (recorded (to-stop-reason reason))
         ;; Disposal can tear the owner down before the loop records its ordinary
         ;; aborted end; a cancelled run that did not complete reads as aborted.
         (stop-reason (if (and cancelled (not (eq recorded :completed)))
                          :aborted
                          recorded)))
    (if (null structured)
        (make-subagent-result :output output :stop-reason stop-reason)
        (multiple-value-bind (present value)
            (funcall (structured-attachment-captured structured))
          (cond
            ;; A JSON `null' is a captured value, so the member is stated even
            ;; when the value itself is NIL.
            (present (make-subagent-result :output output :stop-reason stop-reason
                                           :structured value :structured-p t))
            ;; A requested schema that was never satisfied is not a completion:
            ;; a cancelled run still reads as aborted.
            ((eq stop-reason :completed)
             (make-subagent-result :output output
                                   :stop-reason (if cancelled :aborted :error)))
            (t (make-subagent-result :output output :stop-reason stop-reason)))))))
