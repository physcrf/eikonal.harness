;;;; run.lisp --- one ACP child's lifecycle
;;;;
;;;; Port of `subagent-acp/src/run.ts'.
;;;;
;;;; Fresh-process ACP child: spawn the child agent through the subprocess seam,
;;;; initialize the connection, create its session, publish the run, submit one
;;;; prompt, and own cancellation and quiescent disposal.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The connection is a peer seam
;;;;     `clientApp.connect(ndJsonStream(...))' is MAKE-ACP-CONNECTION over a peer;
;;;;     the spec carries an optional `:CONNECT' override so a test drives the
;;;;     whole run synchronously, with no pipes and no reader threads.
;;;;   The process watcher records instead of racing
;;;;     `processDone' / `processRejected' are two promises the original races
;;;;     against its operations.  Here a watcher thread records the child's outcome
;;;;     or failure, and the transport's own pending-request failure is what a
;;;;     child that stops speaking bounds the startup with.
;;;;   A cancellation is a signal the requests already honor
;;;;     `cancelSettled' is the transport's own abort support: the prompt request
;;;;     is sent with the run's abort signal, so cancellation fails it exactly as
;;;;     the original's race did, and `settle-run-result' sees the flag.
;;;;   An aggregate teardown failure is one condition
;;;;     The original aggregates startup and cleanup failures; this port has no
;;;;     aggregate condition of its own, so the cleanup text is appended.

(in-package #:eikonal.harness.subagent.subagent-acp)

(defparameter +default-dispose-eof-grace-ms+ 6000
  "EOF grace for child flush and nested-process teardown.")

(defparameter +default-dispose-grace-ms+ 3000
  "Default POSIX grace between termination tiers.")

(defstruct (acp-failure-facts (:constructor make-acp-failure-facts
                                            (&key stage category stop-reason outcome)))
  "The product facts one ACP failure names.

STAGE is the phase that failed, CATEGORY the closed failure kind, STOP-REASON the
remote terminal reason a protocol failure carried, and OUTCOME the child's
observed process outcome when one was recorded."
  (stage "initialize")
  (category "unknown")
  (stop-reason nil)
  (outcome nil))

(define-condition acp-run-failure (error)
  ((facts :initarg :facts :reader acp-run-failure-facts)
   (message :initarg :message :reader acp-run-failure-message)
   (cause :initarg :cause :initform nil :reader acp-run-failure-cause))
  (:documentation
   "An ACP child failure whose message contains only fixed safe facts.")
  (:report (lambda (condition stream)
             (write-string (acp-run-failure-message condition) stream))))

(defun failure-diagnostic (facts)
  "The fixed safe failure line FACTS spell."
  (let ((fields (list "provider: ACP"
                      (format nil "stage: ~a" (acp-failure-facts-stage facts))
                      (format nil "category: ~a" (acp-failure-facts-category facts)))))
    (when (acp-failure-facts-stop-reason facts)
      (setf fields (append fields
                           (list (format nil "stop reason: ~a"
                                         (acp-failure-facts-stop-reason facts))))))
    (let ((outcome (acp-failure-facts-outcome facts)))
      (when (and outcome (getf outcome :exit-code))
        (setf fields (append fields (list (format nil "exit code: ~a"
                                                  (getf outcome :exit-code))))))
      (when (and outcome (getf outcome :signal))
        (setf fields (append fields (list (format nil "signal: ~(~a~)"
                                                  (getf outcome :signal)))))))
    (format nil "Subagent failure (~{~a~^; ~})" fields)))

(defun permission-diagnostic (permission)
  "The fixed permission fact; no tool title or option text ever enters it."
  (format nil "ACP unattended decision (policy: ~a; request: ~a; decision: ~a)"
          (getf permission :policy) (getf permission :request)
          (getf permission :decision)))

(defun diagnostic-text (facts &optional permission)
  "FACTS' failure line, followed by the latest permission decision when there is one."
  (let ((failure (failure-diagnostic facts)))
    (if permission
        (format nil "~a~%~a" failure (permission-diagnostic permission))
        failure)))

(defun %run-failure (facts &optional cause)
  (make-condition 'acp-run-failure
                  :facts facts
                  :message (format nil "subagent-acp: ~a" (failure-diagnostic facts))
                  :cause cause))

(defun acp-configuration-failure (cause)
  "Hide a pre-spawn workspace or configuration failure behind fixed safe facts."
  (%run-failure (make-acp-failure-facts :stage "initialize" :category "configuration")
                cause))

(defun acp-stop-reason (reason)
  "The harness stop reason REASON maps to.

`max_turn_requests` and any value outside the closed union are failures: an
unclean stop is never reported as completed."
  (cond
    ((equal reason "end_turn") :completed)
    ((equal reason "max_tokens") :max-tokens)
    ((equal reason "refusal") :refusal)
    ((equal reason "cancelled") :aborted)
    (t :error)))

(defun terminal-failure (reason permission)
  "The safe failure line a non-`end_turn' REASON needs, or NIL.

`max_turn_requests` is a remote limit; the other terminal reasons surface only the
permission decision, when one was taken."
  (cond
    ((equal reason "end_turn") nil)
    ((equal reason "max_turn_requests")
     (diagnostic-text (make-acp-failure-facts :stage "prompt" :category "remote-limit"
                                              :stop-reason "max_turn_requests")
                      permission))
    ((member reason '("max_tokens" "refusal" "cancelled") :test #'equal)
     (and permission (permission-diagnostic permission)))
    (t (diagnostic-text (make-acp-failure-facts :stage "prompt" :category "unknown"
                                                :stop-reason "unknown")
                        permission))))

(defun %report-failure (spec error)
  "Report an original host failure without letting the sink replace it."
  (let ((sink (getf spec :on-error)))
    (when sink
      (handler-case (funcall sink error :error) (error () nil))))
  nil)

;;; ---------------------------------------------------------------------------
;;; Disposal
;;; ---------------------------------------------------------------------------

(defun dispose-acp-child (child eof-grace-ms)
  "Cooperative teardown ladder: stdin EOF, then the terminate escalation.

The first tier is the child's window to flush persistence and reap its own
descendants; the second is the seam's SIGTERM-to-SIGKILL ladder and its whole-range
exit proof."
  (let ((failures '()))
    (handler-case
        (let ((stdin (subprocess-handle-stdin child)))
          (when stdin (close stdin)))
      (error () nil))
    (let ((exited nil))
      (let ((deadline (make-deadline nil eof-grace-ms :acp-eof-grace)))
        (unwind-protect
             (handler-case
                 (setf exited (subprocess-handle-wait-for-exit child
                                                               (deadline-signal deadline)))
               (error (condition) (push condition failures)))
          (deadline-dispose deadline)))
      (unless exited
        (subprocess-handle-terminate child)
        (handler-case (subprocess-handle-wait-for-exit child)
          (error (condition) (push condition failures)))))
    (setf failures (nreverse failures))
    (cond
      ((= 1 (length failures)) (error (first failures)))
      ((> (length failures) 1)
       (error "ACP subprocess teardown failed: ~{~a~^; ~}" failures)))
    nil))

;;; ---------------------------------------------------------------------------
;;; The run
;;; ---------------------------------------------------------------------------

(defun %permission-answer (spec params record)
  "Answer one permission request by SPEC's policy, recording the decision.

`allow' selects the first `allow_once' or `allow_always' option; if the child
offered none, or the policy is `reject', the answer is `cancelled' so the child
does not proceed."
  (let* ((tool-call (json-object-field params "toolCall"))
         (kind (acp-tool-kind (json-object-field tool-call "kind")))
         (options (json-object-field params "options"))
         (allow nil))
    (when (and (equal "allow" (getf spec :permission)) (vectorp options))
      (setf allow (find-if (lambda (option)
                             (member (json-object-field option "kind")
                                     +acp-allow-option-kinds+ :test #'equal))
                           options)))
    (if allow
        (progn
          (funcall record (list :policy "allow" :request kind :decision "allowed"))
          (list "outcome" (list "outcome" "selected"
                                "optionId" (json-object-field allow "optionId"))))
        (progn
          (funcall record (list :policy (or (getf spec :permission) "reject")
                                :request kind :decision "denied"))
          (list "outcome" (list "outcome" "cancelled"))))))

(defun %observe-process-outcome (child spec completion recorded signal)
  "The child's process outcome, waiting at most its grace for one.

RECORDED is the watcher's already-observed outcome, when it has one; otherwise a
helper blocks on the child's `done' and this waits for it under the configured
grace, shortened by SIGNAL."
  (or recorded
      (progn
        (eikonal.harness.threads:make-thread
         (lambda ()
           (handler-case
               (job-completion-settle completion (subprocess-handle-done child))
             (error () nil)))
         :name "acp process observation")
        (let ((unsubscribe
                (and signal
                     (abort-signal-listen
                      signal
                      (lambda (reason)
                        (declare (ignore reason))
                        (job-completion-fail completion :aborted))))))
          (unwind-protect
               (multiple-value-bind (value failure settled)
                   (job-completion-await completion (/ (getf spec :dispose-grace-ms) 1000.0))
                 (declare (ignore failure))
                 (and settled (listp value) value))
            (when unsubscribe (funcall unsubscribe)))))))

(defun start-acp-run (request spec)
  "Start the child agent and publish its one-shot run.

REQUEST is the start request; SPEC carries the command, workspace, environment,
permission policy, disposal graces, the process seam, and an optional `:CONNECT'
override.  Answers the published run after initialization and session creation."
  (let ((signal (getf request :signal)))
    (when (and signal (abort-signal-aborted-p signal))
      (error "subagent request was aborted before the ACP child started"))
    ;; ACP session ids are unique only within the child, so the lifecycle id is
    ;; minted in the parent's namespace.
    (let* ((run-id (subagent-run-id (random-uuid)))
           (child (handler-case
                      (funcall (getf spec :spawn)
                               (list :argv (coerce (append (list (getf spec :command))
                                                           (getf spec :args))
                                                   'vector)
                                     :cwd (getf spec :cwd)
                                     :stdio (list :stdin :pipe :stdout :pipe :stderr :inherit)
                                     :grace-ms (getf spec :dispose-grace-ms)
                                     :env (getf spec :env)))
                    (error (condition)
                      (%report-failure spec condition)
                      (error (%run-failure
                              (make-acp-failure-facts :stage "process"
                                                      :category "process-start")
                              condition)))))
           (stdin (subprocess-handle-stdin child))
           (stdout (subprocess-handle-stdout child)))
      (unless (and stdin stdout)
        (error "subagent-acp: subprocess implementation dropped a piped protocol stream"))
      (let* ((process-outcome nil)
             (process-failure nil)
             ;; The watcher settles this and records the outcome beside it; the
             ;; observation path reads the recorded value and otherwise waits here.
             (process-done (make-job-completion))
             ;; `:CONNECT' answers a *peer* — the protocol seam a case can script —
             ;; which the connection wraps with the ACP dispatch.
             (connection (make-acp-connection
                          (funcall (or (getf spec :connect) #'json-rpc-acp-peer)
                                   stdout stdin)))
             (fold (make-assistant-output-fold))
             (run-abort (make-abort-signal))
             (attempt (make-job-completion))
             (diagnostic nil)
             (session-id nil)
             (latest-permission nil)
             (disposed nil))
        (flet ((request-cancel ()
                 (unless (abort-signal-aborted-p run-abort)
                   (abort-signal-abort run-abort "subagent cancelled")
                   ;; Best-effort ACP cancel; process teardown stays authoritative.
                   (when session-id
                     (eikonal.harness.threads:make-thread
                      (lambda ()
                        (handler-case
                            (acp-notify connection +acp-method-session-cancel+
                                        (list "sessionId" session-id))
                          (error () nil)))
                      :name "acp session cancel"))))
               (dispose-process ()
                 (unless disposed
                   (setf disposed t)
                   (dispose-acp-child child (getf spec :dispose-eof-grace-ms)))))
          (acp-on-update connection
                         (lambda (update)
                           (when (equal "agent_message_chunk"
                                        (json-object-field update "sessionUpdate"))
                             (assistant-output-fold-push-text
                              fold (acp-content-text (json-object-field update "content"))))))
          (acp-on-permission connection
                             (lambda (params)
                               (%permission-answer spec params
                                                   (lambda (decision)
                                                     (setf latest-permission decision)))))
          ;; A child that stops speaking ends its streams, which fails the pending
          ;; request that is racing this watcher's record.
          (eikonal.harness.threads:make-thread
           (lambda ()
             (handler-case
                 (let ((outcome (subprocess-handle-done child)))
                   (setf process-outcome outcome)
                   (job-completion-settle process-done outcome))
               (error (condition)
                 (setf process-failure condition)
                 (job-completion-fail process-done condition))))
           :name "acp process watcher")
          (let ((on-abort (and signal
                               (abort-signal-listen
                                signal
                                (lambda (reason)
                                  (declare (ignore reason))
                                  (request-cancel))))))
            (flet ((collect-output ()
                     (or (assistant-output-fold-collect fold) (vector))))
              (acp-connection-start connection)
              (handler-case
                  (progn
                    (acp-request connection +acp-method-initialize+
                                 (list "protocolVersion" +acp-protocol-version+
                                       "clientCapabilities" +empty-object+)
                                 signal)
                    (let* ((session (acp-request connection +acp-method-session-new+
                                                 (list "cwd" (getf spec :cwd)
                                                       "mcpServers" (vector))
                                                 signal))
                           (returned (json-object-field session "sessionId")))
                      (unless (stringp returned)
                        (error (%run-failure
                                (make-acp-failure-facts :stage "new-session"
                                                        :category "protocol")
                                "ACP child published without a session id")))
                      (setf session-id returned)))
                (error (condition)
                  (when on-abort (funcall on-abort))
                  (let ((failure (if (typep condition 'acp-run-failure)
                                     condition
                                     (%run-failure
                                      (make-acp-failure-facts
                                       :stage "initialize" :category "transport"
                                       :outcome process-outcome)
                                      condition))))
                    (handler-case (dispose-process)
                      (error (cleanup)
                        (error (%run-failure (acp-run-failure-facts failure)
                                             (format nil "~a; ~a" failure cleanup)))))
                    (cond
                      ((abort-signal-aborted-p run-abort)
                       (error "subagent request was aborted before the ACP child started"))
                      (process-failure (error process-failure))
                      (t (error failure))))))
              ;; The prompt runs on its own thread so publication answers first.
              (eikonal.harness.threads:make-thread
               (lambda ()
                 (handler-case
                     (let* ((prompt-result
                              (acp-request connection +acp-method-session-prompt+
                                           (list "sessionId" session-id
                                                 "prompt" (to-acp-prompt (getf request :prompt)))
                                           run-abort))
                            (reason (json-object-field prompt-result "stopReason")))
                       (setf diagnostic (terminal-failure reason latest-permission))
                       (job-completion-settle
                        attempt
                        (apply #'make-subagent-result
                               :output (collect-output)
                               :stop-reason (acp-stop-reason reason)
                               (when diagnostic (list :diagnostic diagnostic)))))
                   (error (condition)
                     (unless (abort-signal-aborted-p run-abort)
                       (let ((outcome (%observe-process-outcome child spec process-done
                                                                process-outcome signal)))
                         (setf diagnostic
                               (diagnostic-text
                                (if outcome
                                    (make-acp-failure-facts :stage "process"
                                                            :category "process-exit"
                                                            :outcome outcome)
                                    (make-acp-failure-facts :stage "prompt"
                                                            :category "transport"))
                                latest-permission))))
                     (job-completion-fail attempt (or process-failure condition)))))
               :name "acp run prompt")
              (subprocess-run-handle
               (list :id run-id
                     :result (settle-run-result
                              (list :attempt attempt
                                    :collect-output #'collect-output
                                    :collect-diagnostic (lambda () diagnostic)
                                    :cancelled (lambda () (abort-signal-aborted-p run-abort))
                                    :on-error (getf spec :on-error)
                                    :on-abort (or on-abort (lambda () nil))))
                     :on-abort (or on-abort (lambda () nil))
                     :request-cancel #'request-cancel
                     :teardown #'dispose-process)))))))))
