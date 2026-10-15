;;;; index.lisp --- the shared driver for in-process one-shot subagents
;;;;
;;;; Port of `subagent-in-process-driver/src/index.ts'.
;;;;
;;;; The agent factory's creation transaction owns unpublished setup and
;;;; rollback; after publication the returned run is the one quiescent lifecycle
;;;; owner held by the provider's caller.  Continuable children never come
;;;; through here — the seam's continuation manager composes and drives them
;;;; directly — so this driver owns exactly one turn with one result.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The driver is synchronous
;;;;     The original awaits `child.whenIdle()' inside an async IIFE and answers a
;;;;     run whose `result' is a pending promise.  This port's `agent-followup'
;;;;     runs the delivered prompt to quiescence and `agent-when-idle' answers
;;;;     whether anything is still running, so the one turn is driven here and the
;;;;     run's `result' is a SETTLED `job-completion' — the same value a caller
;;;;     awaits, with the work already done by the time the run is answered.
;;;;     `dispose' is a synchronous thunk for the same reason.
;;;;
;;;;   The descriptor is appended in SETUP, not from `agent/pre-step'
;;;;     The original registers a pre-step waterfall listener that appends the
;;;;     descriptor on the child's first `enter' decision.  This port's factory
;;;;     runs SETUP inside the unpublished creation transaction and before the
;;;;     child's first request, which is where the continuation manager appends its
;;;;     own descriptor; the event therefore lands in the same first turn, and no
;;;;     waterfall listener has to be unregistered at disposal.
;;;;
;;;;   The abort listener is an `abort-signal-listen' thunk
;;;;     `signal.addEventListener' has no counterpart; the port's abort signal
;;;;     answers the unsubscribe from its own listen call, which is what disposal
;;;;     calls.

(in-package #:dsh.subagent.subagent-in-process-driver)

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
  (let ((signal (getf request :signal)))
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
           (inherited (capture-delegated-policy-overrides parent))
           (structured nil))
      (let* ((setup
              (lambda (child-ctx child)
                (session-append (agent-session child) :subagent/descriptor
                                (getf request :descriptor))
                (append-delegated-policy-overrides (agent-session child) inherited)
                (apply-child-composition
                 child-ctx parent
                 (make-child-composition :persona (getf request :persona)
                                         :tool-filter (getf request :tool-filter)))
                (when (member :output-schema request)
                  (setf structured (attach-structured-runtime
                                    child-ctx (getf request :output-schema))))))
             (handle
              (agent-registry-create
               (cordis:context-get parent-ctx +agents-service-name+)
               parent-ctx
               (append (list :session-id child-id
                             :parent-agent parent
                             :meta (child-session-meta parent child-depth seeded-p))
                       (when seeded-p (list :seed seed))
                       (list :inherited-event-count activation-boundary
                             :agent-options (resolve-child-agent-options
                                             parent (getf request :agent-options) child-depth)
                             :signal signal
                             :setup setup)))))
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
            (agent-followup child (create-user-message prompt (list :kind :user)))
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
  (let* ((own (session-events (agent-session child) boundary))
         (work (fold-consumed-work own))
         (end (consumed-work-end work))
         (reason (and end (getf (event-data end) :reason)))
         (output (or (final-assistant-output own) #()))
         (recorded (to-stop-reason reason))
         ;; Disposal can tear the owner down before the loop records its ordinary
         ;; aborted end; a cancelled run that did not complete reads as aborted.
         (stop-reason (if (and cancelled (not (eq recorded :completed)))
                          :aborted
                          recorded)))
    (if (null structured)
        (make-subagent-result :output output :stop-reason stop-reason)
        (multiple-value-bind (present value) (funcall structured)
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
