;;;; suite.lisp --- the ACP backend's cases
;;;;
;;;; Port of `subagent-acp.spec.ts'.  The subject is driven through the protocol
;;;; seam: a scripted peer answers the handshake, the session, and the prompt, and
;;;; issues whatever permission requests or updates a case states.  Nothing here
;;;; touches a pipe, so a case is exactly as deterministic as the frames it writes
;;;; — the lesson the codex backend's in-process fake taught.

(in-package #:eikonal.harness.subagent.subagent-acp/tests)

(def-suite acp-suite
  :description "The out-of-process ACP backend: its configuration, its protocol mapping, and one child's lifecycle.")

(in-suite acp-suite)

;;; ---------------------------------------------------------------------------
;;; The scripted peer
;;; ---------------------------------------------------------------------------

(defstruct peer-state
  (session-id "session-1")
  (stop-reason "end_turn")
  (updates '())
  (permission "reject")
  (permission-requests '())
  (permission-answers '())
  (prompt-error nil)
  (requests '())
  (notifications '())
  (update-handler nil)
  (request-handler nil)
  (closed nil)
  (joined 0)
  (terminations 0)
  (waits 0)
  (spawn-spec nil)
  (done (make-job-completion)))

(defun scripted-update (text &key (kind "agent_message_chunk"))
  "One `session/update' payload streaming TEXT."
  (list "sessionUpdate" kind "content" (list "type" "text" "text" text)))

(defun scripted-request (state method params signal)
  "Answer one ACP request, running the scripted turn for `session/prompt'."
  (declare (ignore signal))
  (push (list method params) (peer-state-requests state))
  (cond
    ((equal method +acp-method-initialize+) +empty-object+)
    ((equal method +acp-method-session-new+)
     (list "sessionId" (peer-state-session-id state)))
    ((equal method +acp-method-session-prompt+)
     ;; The update handler is the connection's notification handler, so it is
     ;; called the way the transport calls it: method and params.
     (dolist (update (peer-state-updates state))
       (when (peer-state-update-handler state)
         (funcall (peer-state-update-handler state) +acp-method-session-update+
                  (list "sessionId" (peer-state-session-id state) "update" update))))
     (dolist (request (peer-state-permission-requests state))
       (push (funcall (peer-state-request-handler state)
                      +acp-method-request-permission+ request)
             (peer-state-permission-answers state)))
     (when (peer-state-prompt-error state)
       (error (peer-state-prompt-error state)))
     (list "stopReason" (peer-state-stop-reason state)))
    (t (error "scripted peer: unexpected method ~s" method))))

(defun scripted-peer (&rest options)
  "One scripted ACP peer over a fresh PEER-STATE built from OPTIONS.

Answers `(values PEER STATE)'."
  (let ((state (apply #'make-peer-state options)))
    (values
     (list :start (lambda () nil)
           :request (lambda (method params &optional signal)
                      (scripted-request state method params signal))
           :notify (lambda (method &optional params)
                     (push (list method params) (peer-state-notifications state))
                     nil)
           :on-request (lambda (handler) (setf (peer-state-request-handler state) handler))
           :on-notification (lambda (handler) (setf (peer-state-update-handler state) handler))
           :close (lambda () (setf (peer-state-closed state) t))
           :join (lambda (&optional (seconds 5))
                   (declare (ignore seconds))
                   (incf (peer-state-joined state))
                   t))
     state)))

;;; ---------------------------------------------------------------------------
;;; The fake child
;;; ---------------------------------------------------------------------------

(defclass fake-child (subprocess-handle)
  ((state :initarg :state :reader fake-child-state)
   (stdin :initform (make-string-input-stream "") :reader fake-child-stdin)
   (stdout :initform (make-string-input-stream "") :reader fake-child-stdout)))

(defmethod subprocess-handle-stdin ((child fake-child))
  (fake-child-stdin child))

(defmethod subprocess-handle-stdout ((child fake-child))
  (fake-child-stdout child))

(defmethod subprocess-handle-done ((child fake-child))
  (multiple-value-bind (value failure)
      (job-completion-await (peer-state-done (fake-child-state child)))
    (or value (error failure))))

(defmethod subprocess-handle-terminate ((child fake-child))
  (incf (peer-state-terminations (fake-child-state child)))
  nil)

(defmethod subprocess-handle-wait-for-exit ((child fake-child) &optional signal)
  (declare (ignore signal))
  (incf (peer-state-waits (fake-child-state child)))
  t)

;;; ---------------------------------------------------------------------------
;;; The fixture
;;; ---------------------------------------------------------------------------

(defclass test-agent (agent) ())

(defun test-parent (&key (cwd "/tmp"))
  "One delegating agent whose session carries CWD, or none when CWD is NIL."
  (make-instance 'test-agent :id "parent"
                             :session (session-create
                                       "parent"
                                       :header (list :version +session-format-version+
                                                     :id "parent" :created-at 0
                                                     :is-seeded nil
                                                     :cwd cwd))))

(defstruct run-fixture run state signal spec)

(defmacro with-acp-run ((fixture state &rest options) &body body)
  "Run BODY over one published run whose scripted peer STATE was built from OPTIONS."
  `(multiple-value-bind (peer ,state) (scripted-peer ,@options)
     (let* ((child (make-instance 'fake-child :state ,state))
            (signal (make-abort-signal))
            (spec (list :command "acp-child"
                        :args '("--acp")
                        :cwd "/tmp"
                        :permission (peer-state-permission ,state)
                        :env nil
                        :dispose-eof-grace-ms +default-dispose-eof-grace-ms+
                        :dispose-grace-ms +default-dispose-grace-ms+
                        :spawn (lambda (spawn-spec)
                                 (setf (peer-state-spawn-spec ,state) spawn-spec)
                                 child)
                        :connect (lambda (input output)
                                   (declare (ignore input output))
                                   peer)
                        :on-error (lambda (error stop-reason)
                                    (declare (ignore error stop-reason))
                                    nil)))
            (,fixture (make-run-fixture
                       :state ,state
                       :signal signal
                       :spec spec
                       :run (handler-case
                                (start-acp-run
                                 (list :prompt (vector (list :type :text :text "do it"))
                                       :parent (test-parent)
                                       :signal signal)
                                 spec)
                              (acp-run-failure (condition)
                                (error "start-acp-run failed: ~a (cause: ~a)"
                                       condition (acp-run-failure-cause condition)))))))
       (unwind-protect
            (progn ,@body)
         (ignore-errors (funcall (subagent-run-dispose (run-fixture-run ,fixture))))))))

(defun await-result (run &optional (seconds 10))
  "Await RUN's terminal result, bounded so a stalled run fails instead of hanging."
  (multiple-value-bind (value failure settled)
      (job-completion-await (subagent-run-result run) seconds)
    (cond ((not settled) (error "the run did not settle within ~a seconds" seconds))
          (failure (error failure))
          (t value))))

(defun request-params (state method)
  "The params of the last recorded request for METHOD."
  (loop for (name params) in (reverse (peer-state-requests state))
        when (equal name method) return params))

;;; ---------------------------------------------------------------------------
;;; The vocabulary
;;; ---------------------------------------------------------------------------

(test text-only-prompts-and-the-closed-tool-kind-vocabulary
  (let ((prompt (to-acp-prompt (vector (list :type :text :text "one")
                                       (list :type :image :attachment "x")
                                       (list :type :text :text "two")))))
    (is (= 2 (length prompt)))
    (is (equal "one" (json-object-field (aref prompt 0) "text")))
    (is (equal "two" (json-object-field (aref prompt 1) "text"))))
  (is (equal "execute" (acp-tool-kind "execute")))
  (is (equal "unknown" (acp-tool-kind "future-kind")))
  (is (equal "unknown" (acp-tool-kind nil)))
  (is (equal "" (acp-content-text (list "type" "image"))))
  (is (equal "text" (acp-content-text (list "type" "text" "text" "text")))))

(test terminal-reasons-map-to-the-harness-vocabulary
  (is (eq :completed (acp-stop-reason "end_turn")))
  (is (eq :max-tokens (acp-stop-reason "max_tokens")))
  (is (eq :refusal (acp-stop-reason "refusal")))
  (is (eq :aborted (acp-stop-reason "cancelled")))
  ;; A turn-request budget and any future variant are failures.
  (is (eq :error (acp-stop-reason "max_turn_requests")))
  (is (eq :error (acp-stop-reason "something-new")))
  (is (null (terminal-failure "end_turn" nil)))
  (is (search "remote-limit" (terminal-failure "max_turn_requests" nil)))
  (is (search "stop reason: unknown" (terminal-failure "something-new" nil))))

(test the-configuration-defaults-and-refusals
  (multiple-value-bind (config issues) (validate-config (list :command "acp-child"))
    (is (null issues))
    (is (equal +default-provider-name+ (getf config :provider-name)))
    (is (equal "reject" (getf config :permission)))
    (is (= +default-dispose-eof-grace-ms+ (getf config :dispose-eof-grace-ms)))
    (is (= +default-dispose-grace-ms+ (getf config :dispose-grace-ms))))
  ;; The command is required, and a permission policy outside the pair is refused.
  (is (not (null (nth-value 1 (validate-config '())))))
  (is (not (null (nth-value 1 (validate-config (list :command "x" :permission "maybe")))))))

(test a-direct-call-refuses-a-grace-no-timer-could-hold
  (let ((ctx (cordis:make-context)))
    (cordis:context-provide ctx +subagents-service-name+ (list :placeholder t))
    (cordis:context-provide ctx +subprocess-service-name+ (list :placeholder t))
    (signals error (apply-subagent-acp ctx (list :command "x" :dispose-grace-ms 0)))
    (signals error (apply-subagent-acp ctx (list :command "x" :dispose-eof-grace-ms 0)))
    ;; An empty configured cwd would silently reintroduce the launch-directory
    ;; fallback the resolution removes.
    (signals error (apply-subagent-acp ctx (list :command "x" :cwd "")))))

;;; ---------------------------------------------------------------------------
;;; One run
;;; ---------------------------------------------------------------------------

(test the-handshake-session-and-prompt-payloads-are-the-exported-shape
  (with-acp-run (fixture state :updates (list (scripted-update "hello")))
    (let ((result (await-result (run-fixture-run fixture))))
      (is (eq :completed (getf result :stop-reason)))
      (is (equal "hello" (getf (aref (getf result :output) 0) :text))))
    (let ((initialize (request-params state +acp-method-initialize+)))
      (is (= +acp-protocol-version+ (json-object-field initialize "protocolVersion")))
      ;; No optional client capabilities are advertised: the child self-serves.
      (is (json-object-field initialize "clientCapabilities")))
    (is (equal "/tmp" (json-object-field (request-params state +acp-method-session-new+)
                                         "cwd")))
    (let ((prompt (request-params state +acp-method-session-prompt+)))
      (is (equal "session-1" (json-object-field prompt "sessionId")))
      (is (equal "do it" (json-object-field (aref (json-object-field prompt "prompt") 0)
                                            "text"))))
    ;; The child is spawned with the configured command and inherited stderr.
    (let ((spawn (peer-state-spawn-spec state)))
      (is (equalp (vector "acp-child" "--acp") (getf spawn :argv)))
      (is (equal "/tmp" (getf spawn :cwd)))
      (is (eq :inherit (getf (getf spawn :stdio) :stderr))))))

(test only-the-child-s-answer-chunks-accumulate
  (with-acp-run (fixture state
                         :updates (list (scripted-update "thinking…" :kind "agent_thought_chunk")
                                        (scripted-update "hel")
                                        (scripted-update "lo")))
    (let ((result (await-result (run-fixture-run fixture))))
      (is (eq :completed (getf result :stop-reason)))
      (is (equal "hello" (getf (aref (getf result :output) 0) :text))))))

(defun permission-params (&key (kind "execute") (options nil))
  (list "sessionId" "session-1"
        "toolCall" (list "toolCallId" "call-1" "title" "mock" "kind" kind)
        "options" (coerce (or options
                              (list (list "optionId" "yes" "name" "Allow" "kind" "allow_once")
                                    (list "optionId" "no" "name" "Reject" "kind" "reject_once")))
                          'vector)))

(test an-allow-policy-selects-the-first-allow-option
  (with-acp-run (fixture state :permission "allow"
                         :permission-requests (list (permission-params))
                         :updates (list (scripted-update "ok")))
    (is (eq :completed (getf (await-result (run-fixture-run fixture)) :stop-reason)))
    (let ((answer (first (peer-state-permission-answers state))))
      (is (equal "selected" (json-object-field (json-object-field answer "outcome")
                                               "outcome")))
      (is (equal "yes" (json-object-field (json-object-field answer "outcome")
                                          "optionId"))))))

(test a-reject-policy-never-approves
  (with-acp-run (fixture state :permission "reject"
                         :permission-requests (list (permission-params))
                         :updates (list (scripted-update "ok")))
    (is (eq :completed (getf (await-result (run-fixture-run fixture)) :stop-reason)))
    (is (equal "cancelled"
               (json-object-field (json-object-field (first (peer-state-permission-answers state))
                                                     "outcome")
                                  "outcome")))))

(test an-allow-policy-without-an-allow-option-falls-back-to-cancelled
  (with-acp-run (fixture state :permission "allow"
                         :permission-requests
                         (list (permission-params
                                :options (list (list "optionId" "no" "name" "Reject"
                                                     "kind" "reject_once"))))
                         :updates (list (scripted-update "ok")))
    (is (eq :completed (getf (await-result (run-fixture-run fixture)) :stop-reason)))
    (is (equal "cancelled"
               (json-object-field (json-object-field (first (peer-state-permission-answers state))
                                                     "outcome")
                                  "outcome")))))
(test a-non-end-turn-reason-carries-its-permission-decision
  (with-acp-run (fixture state :stop-reason "max_turn_requests"
                         :permission "allow"
                         :permission-requests (list (permission-params))
                         :updates (list (scripted-update "partial")))
    (let ((result (await-result (run-fixture-run fixture))))
      (is (eq :error (getf result :stop-reason)))
      (is (search "remote-limit" (getf result :diagnostic)))
      (is (search "policy: allow" (getf result :diagnostic)))
      ;; Partial output survives a non-completed stop.
      (is (equal "partial" (getf (aref (getf result :output) 0) :text))))))

(test a-prompt-failure-carries-the-transport-facts
  (with-acp-run (fixture state :prompt-error (make-condition 'simple-error
                                                             :format-control "child broke"))
    (let ((result (await-result (run-fixture-run fixture))))
      (is (eq :error (getf result :stop-reason)))
      (is (search "category: transport" (getf result :diagnostic))))))

(test cancellation-settles-aborted-and-asks-the-child-to-cancel
  (with-acp-run (fixture state :prompt-error (make-condition 'simple-error
                                                             :format-control "cancelled"))
    (abort-signal-abort (run-fixture-signal fixture) "the caller gave up")
    ;; The cancel notification is sent best-effort on a helper thread.
    (is (eq :aborted (getf (await-result (run-fixture-run fixture)) :stop-reason)))
    (let ((deadline (+ (get-internal-real-time) (* 2 internal-time-units-per-second))))
      (loop until (or (find +acp-method-session-cancel+ (peer-state-notifications state)
                            :key #'first :test #'equal)
                      (> (get-internal-real-time) deadline))
            do (sleep 0.01)))
    (let ((cancel (find +acp-method-session-cancel+ (peer-state-notifications state)
                        :key #'first :test #'equal)))
      (is (not (null cancel)))
      (is (equal "session-1" (json-object-field (second cancel) "sessionId"))))))

(test disposal-is-idempotent-and-tears-the-child-down-once
  (with-acp-run (fixture state :updates (list (scripted-update "ok")))
    (is (eq :completed (getf (await-result (run-fixture-run fixture)) :stop-reason)))
    (funcall (subagent-run-dispose (run-fixture-run fixture)))
    (funcall (subagent-run-dispose (run-fixture-run fixture)))
    ;; The child quiesced from stdin EOF, so no signal tier ran, and the second
    ;; release did not repeat the teardown.
    (is (= 0 (peer-state-terminations state)))
    (is (= 1 (peer-state-waits state)))))

(defun run-tests ()
  "Run the suite and report; signals when anything failed."
  (let* ((results (run 'acp-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness ACP subagent backend Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness ACP subagent backend test suite failed."))
    passed))
