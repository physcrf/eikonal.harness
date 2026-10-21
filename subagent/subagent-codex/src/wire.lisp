;;;; wire.lisp --- the Codex app-server protocol adapter
;;;;
;;;; Port of `subagent-codex/src/wire.ts'.
;;;;
;;;; The shared JSON-RPC transport (`eikonal.harness.sdk.protocol') owns framing and request
;;;; correlation; this module owns only the product methods, the current
;;;; thread/turn association, the unattended approval answers, and the selection
;;;; of a terminal answer.
;;;;
;;;; The protocol is Codex app-server 0.153.4: `initialize' / `initialized', one
;;;; ephemeral `thread/start', one `turn/start' whose `turn/completed'
;;;; notification is the authoritative terminal frame, and five server-initiated
;;;; request classes the provider answers without granting authority.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Outgoing params are string-keyed
;;;;     The app-server spells its members `threadId', `approvalPolicy', and so
;;;;     on, and this port's JSON writer spells a keyword as its downcased symbol
;;;;     name.  Every outgoing payload therefore states its keys as strings, while
;;;;     every incoming one is read through JSON-OBJECT-FIELD.
;;;;   The turn wait is a completion, not a promise race
;;;;     `guarded()' races an operation against `fatal' and the caller's signal.
;;;;     Here an operation blocks on the shared transport (whose requests already
;;;;     honor a signal), the wire records the first fatal failure and closes the
;;;;     transport so a blocked operation wakes, and a blocked turn waits on a
;;;;     completion an abort listener can fail.  A woken operation re-signals the
;;;;     recorded fatal failure, which is the error the original's race reports.
;;;;   The child's end is observed from its exit, not from a stream listener
;;;;     `input.on("end")' has no counterpart: the transport owns the read loop.
;;;;     The run's process watcher (see run.lisp) records the end and fails the
;;;;     wire, which is what the app-server's stdout ending means.
;;;;   `interrupt' sends on a helper thread
;;;;     A request blocks in this port, and `interrupt' is called from the
;;;;     cancellation path, so the best-effort frame is written by a thread that
;;;;     ignores its answer — the original's `void …catch'.
;;;;   The connection is a peer seam
;;;;     `new JsonRpcLineTransport(input, output)' is MAKE-CODEX-WIRE-PEER — a plist
;;;;     of the transport verbs this module uses — and the wire takes that peer
;;;;     through MAKE-CODEX-APP-SERVER-WIRE-OVER-PEER.  A case can therefore drive
;;;;     the whole protocol synchronously, calling the registered handlers itself
;;;;     instead of standing up pipes and a reader thread: the shape the ACP port
;;;;     already uses, and the one that keeps a reader from outliving its
;;;;     descriptor and consuming a later run's frames.  Production still enters
;;;;     through MAKE-CODEX-APP-SERVER-WIRE, which is that peer over the child's
;;;;     streams.

(in-package #:eikonal.harness.subagent.subagent-codex)

;;; ---------------------------------------------------------------------------
;;; The product vocabulary
;;; ---------------------------------------------------------------------------

(defparameter +codex-permission-modes+
  '("never" "approve-for-me" "dangerously-bypass-approvals-and-sandbox")
  "The native non-interactive permission modes a deployment may fix.")

(defparameter +default-codex-permission-mode+ "never"
  "The safe default for unattended runs.")

(defun thread-permission-params (mode)
  "The `thread/start' fields MODE maps to."
  (cond
    ((equal mode "never") (list "approvalPolicy" "never"))
    ((equal mode "approve-for-me")
     (list "approvalPolicy" "on-request"
           "approvalsReviewer" "auto_review"
           "sandbox" "workspace-write"))
    ((equal mode "dangerously-bypass-approvals-and-sandbox")
     (list "approvalPolicy" "never"
           "sandbox" "danger-full-access"))
    (t (error "subagent-codex: unknown permission mode ~s" mode))))

(defstruct (codex-failure-facts (:constructor make-codex-failure-facts
                                                (&key stage category http-status outcome)))
  "The product facts one Codex failure names.

STAGE is the phase that failed, CATEGORY the closed failure kind, HTTP-STATUS the
numeric status a transport failure carried, and OUTCOME the child's observed
process outcome — which the wire never states and the run records.  One struct
serves both files, because upstream's `CodexFailureFacts' is the wire's facts plus
that outcome."
  (stage "turn")
  (category "unknown")
  (http-status nil)
  (outcome nil))

(defun %wire-object (value label)
  "VALUE as a JSON object, or a refusal naming LABEL."
  (unless (json-object-p value)
    (error "subagent-codex: app-server returned invalid ~a" label))
  (if (eq value +empty-object+) '() value))

(defun %wire-string (value label)
  "VALUE as a non-empty string, or a refusal naming LABEL."
  (unless (and (stringp value) (plusp (length value)))
    (error "subagent-codex: app-server returned invalid ~a" label))
  value)

(defun %wire-abort-condition (signal)
  "SIGNAL's reason as the condition a cancelled request rises with."
  (let ((reason (abort-signal-reason signal)))
    (if (typep reason 'condition)
        reason
        (make-condition 'simple-error
                        :format-control "subagent-codex: app-server request aborted: ~a"
                        :format-arguments (list reason)))))

(defun %await-with-signal (completion signal)
  "Block for COMPLETION, or fail it when SIGNAL aborts first."
  (if (null signal)
      (multiple-value-bind (value failure) (job-completion-await completion)
        (if failure (error failure) value))
      (let ((unsubscribe
              (abort-signal-listen
               signal
               (lambda (reason)
                 (declare (ignore reason))
                 (job-completion-fail completion (%wire-abort-condition signal))))))
        (unwind-protect
             (multiple-value-bind (value failure) (job-completion-await completion)
               (if failure (error failure) value))
          (funcall unsubscribe)))))

;;; ---------------------------------------------------------------------------
;;; Failure parsing
;;; ---------------------------------------------------------------------------

(defun %numeric-http-status (value)
  "VALUE when it is a JSON-safe HTTP status, else NIL."
  (and (integerp value) (<= 0 value) (<= value 65535) value))

(defun %object-failure-info (value)
  "The category facts an object-shaped `codexErrorInfo' VALUE carries.

The object holds exactly one member whose name is the failure kind and whose value
is the detail object; anything else is `unknown'."
  (let* ((entries (loop for (key item) on value by #'cddr collect (cons key item)))
         (category (and (= 1 (length entries)) (car (first entries)))))
    (if (or (null category) (not (json-object-p (cdr (first entries)))))
        (make-codex-failure-facts :category "unknown")
        (let ((detail (%wire-object (cdr (first entries)) "failure detail")))
          (cond
            ((member category '("httpConnectionFailed" "responseStreamConnectionFailed"
                                "responseStreamDisconnected" "responseTooManyFailedAttempts")
                     :test #'equal)
             (let ((status (%numeric-http-status (json-object-field detail "httpStatusCode"))))
               (make-codex-failure-facts
                :category "transport" :http-status status)))
            ((equal category "activeTurnNotSteerable")
             (make-codex-failure-facts :category "product-error"))
            (t (make-codex-failure-facts :category "unknown")))))))

(defun %failure-info (turn)
  "The category facts one non-completed TURN carries.

Answers `(values FACTS MAX-TOKENS-P SANDBOX-FAILURE-P)'."
  (unless (equal "failed" (json-object-field turn "status"))
    (return-from %failure-info (values (make-codex-failure-facts) nil nil)))
  (let ((error-object (json-object-field turn "error")))
    (unless (json-object-p error-object)
      (return-from %failure-info (values (make-codex-failure-facts) nil nil)))
    (let ((info (json-object-field (%wire-object error-object "turn error") "codexErrorInfo")))
      (cond
        ((stringp info)
         (cond
           ((equal info "contextWindowExceeded")
            (values (make-codex-failure-facts :category "limit") t nil))
           ((member info '("sessionBudgetExceeded" "usageLimitExceeded") :test #'equal)
            (values (make-codex-failure-facts :category "limit") nil nil))
           ((member info '("serverOverloaded" "internalServerError") :test #'equal)
            (values (make-codex-failure-facts :category "service") nil nil))
           ((member info '("cyberPolicy" "misalignmentPolicyViolation" "unauthorized")
                    :test #'equal)
            (values (make-codex-failure-facts :category "access-policy") nil nil))
           ((member info '("badRequest" "threadRollbackFailed" "other") :test #'equal)
            (values (make-codex-failure-facts :category "product-error") nil nil))
           ((equal info "sandboxError")
            (values (make-codex-failure-facts :category "access-policy") nil t))
           (t (values (make-codex-failure-facts) nil nil))))
        ((json-object-p info)
         (values (%object-failure-info (%wire-object info "failure info")) nil nil))
        (t (values (make-codex-failure-facts) nil nil))))))

(defun unattended-diagnostic (mode request decision reason)
  "The one safe diagnostic line an unattended decision records.

MODE is the fixed permission mode, REQUEST the closed request noun, DECISION the
closed decision noun, and REASON the fixed reason text; no product payload ever
enters the line."
  (format nil "Codex unattended decision (mode: ~a; request: ~a; decision: ~a): ~a"
          mode request decision reason))

;;; ---------------------------------------------------------------------------
;;; The connection
;;; ---------------------------------------------------------------------------

(defun make-codex-wire-peer (input output)
  "The production peer: a line-delimited JSON-RPC endpoint over INPUT and OUTPUT.

INPUT is a binary stream of octets and OUTPUT a character stream, which is what
the subprocess seam's handle holds."
  (let ((transport (make-json-rpc-line-transport input output)))
    (list :start (lambda () (json-rpc-line-transport-start transport))
          :request (lambda (method params &optional signal)
                     (json-rpc-line-transport-request transport method params signal))
          :notify (lambda (method &optional params)
                    (json-rpc-line-transport-notify transport method params))
          :flush (lambda () (json-rpc-line-transport-flush transport))
          :on-request (lambda (handler)
                        (json-rpc-line-transport-on-request transport handler))
          :on-notification (lambda (handler)
                             (json-rpc-line-transport-on-notification transport handler))
          :close (lambda () (json-rpc-line-transport-close transport))
          :join (lambda (&optional (seconds 5))
                  (json-rpc-line-transport-join transport seconds)))))

(defclass codex-app-server-wire ()
  ((peer :initarg :peer :reader codex-wire-peer)
   (permission-mode :initarg :permission-mode :reader codex-wire-permission-mode)
   (model :initarg :model :initform nil :reader codex-wire-model)
   (lock :initform (eikonal.harness.threads:make-mutex :name "codex wire") :reader %wire-lock)
   (fatal :initform nil :accessor %wire-fatal)
   (thread-id :initform nil :accessor %wire-thread-id)
   (turn-id :initform nil :accessor %wire-turn-id)
   (pending-turn-id :initform nil :accessor %wire-pending-turn-id)
   (turn-completed :initform nil :accessor %wire-turn-completed)
   (early-notifications :initform '() :accessor %wire-early-notifications)
   (last-final-answer :initform nil :accessor %wire-last-final-answer)
   (last-unphased-answer :initform nil :accessor %wire-last-unphased-answer)
   (diagnostic :initform nil :accessor %wire-diagnostic)
   (failure :initform nil :accessor %wire-failure)
   (diagnostic-order :initform 0 :accessor %wire-diagnostic-order)
   (observation-order :initform 0 :accessor %wire-observation-order)
   (pending-diagnostic :initform nil :accessor %wire-pending-diagnostic)
   (input-ended-p :initform nil :accessor %wire-input-ended-p)
   (terminal-observed-p :initform nil :accessor %wire-terminal-observed-p)
   (closed-p :initform nil :accessor %wire-closed-p))
  (:documentation
   "One app-server connection and its single ephemeral thread and turn.

The object deliberately exposes no generic request surface: supporting another
product method must first become part of the provider contract."))

(defun make-codex-app-server-wire-over-peer (peer permission-mode &optional model)
  "One connection over an explicit PEER, with its two dispatch handlers installed.

The peer is the transport seam described in this file's header: a plist carrying
`:START', `:REQUEST', `:NOTIFY', `:FLUSH', `:ON-REQUEST', `:ON-NOTIFICATION',
`:CLOSE', and `:JOIN'.  Tests supply a scripted one; production reaches this
through MAKE-CODEX-APP-SERVER-WIRE."
  (let ((wire (make-instance 'codex-app-server-wire
                             :peer peer
                             :permission-mode permission-mode
                             :model model)))
    (funcall (getf peer :on-request)
             (lambda (method params) (%dispatch-server-request wire method params)))
    (funcall (getf peer :on-notification)
             (lambda (method params) (%dispatch-notification wire method params)))
    wire))

(defun make-codex-app-server-wire (input output permission-mode &optional model)
  "One connection over INPUT (binary) and OUTPUT (character)."
  (make-codex-app-server-wire-over-peer (make-codex-wire-peer input output)
                                        permission-mode model))

(defun codex-wire-start (wire)
  "Start reading app-server frames."
  (funcall (getf (codex-wire-peer wire) :start))
  wire)

(defun %fail (wire condition)
  "Record CONDITION as this wire's fatal failure and wake every waiter.

The first failure wins, the blocked turn is failed with it, and the transport is
closed so a blocked request wakes as well — where a woken operation re-signals the
recorded failure rather than the closure it woke with."
  (eikonal.harness.threads:with-recursive-lock ((%wire-lock wire))
    (unless (%wire-fatal wire)
      (setf (%wire-fatal wire) condition))
    (let ((completion (%wire-turn-completed wire)))
      (when completion (job-completion-fail completion condition)))
    (funcall (getf (codex-wire-peer wire) :close))
    ;; The app-server's frames ended with it.
    (setf (%wire-input-ended-p wire) t))
  nil)

(defun %request (wire method params &optional signal)
  "Send METHOD and answer its result, or rise with the wire's own failure.

The transport's request already honors SIGNAL; a transport failure caused by this
wire's fatal state is reported as that state, which is the error the original's
guarded race answers with."
  (handler-case (funcall (getf (codex-wire-peer wire) :request) method params signal)
    (error (condition)
      (error (or (%wire-fatal wire) condition)))))

(defun %notify (wire method &optional params)
  (funcall (getf (codex-wire-peer wire) :notify) method params))

;;; ---------------------------------------------------------------------------
;;; The handshake and the thread
;;; ---------------------------------------------------------------------------

(defun codex-wire-initialize (wire &optional signal)
  "Perform the required app-server initialize/initialized handshake."
  (%wire-object (%request wire "initialize"
                          (list "clientInfo" (list "name" "deepseek-harness"
                                                   "title" "DeepSeek Harness"
                                                   "version" "0.0.1")
                                "capabilities" (list "experimentalApi" nil
                                                     "requestAttestation" nil))
                          signal)
                "initialize response")
  (%notify wire "initialized")
  (funcall (getf (codex-wire-peer wire) :flush))
  nil)

(defun codex-wire-start-thread (wire cwd &optional signal)
  "Create the run's private ephemeral thread and retain its identity."
  (let* ((response (%wire-object (%request wire "thread/start"
                                           (append (list "cwd" cwd "ephemeral" t)
                                                   (when (codex-wire-model wire)
                                                     (list "model" (codex-wire-model wire)))
                                                   (thread-permission-params
                                                    (codex-wire-permission-mode wire)))
                                           signal)
                                  "thread/start response"))
         (thread (%wire-object (json-object-field response "thread") "thread/start thread"))
         (id (%wire-string (json-object-field thread "id") "thread/start thread id")))
    (unless (eq t (json-object-field thread "ephemeral"))
      (error "subagent-codex: app-server did not create an ephemeral thread"))
    (setf (%wire-thread-id wire) id)
    id))

;;; ---------------------------------------------------------------------------
;;; The turn
;;; ---------------------------------------------------------------------------

(defun codex-wire-run-turn (wire texts &optional signal)
  "Submit the one text-only task and wait for the turn's terminal notification.

Answers the shared subagent result."
  (let ((completion (make-job-completion)))
    (eikonal.harness.threads:with-recursive-lock ((%wire-lock wire))
      (when (%wire-fatal wire) (error (%wire-fatal wire)))
      (setf (%wire-turn-completed wire) completion))
    (handler-case
        (let* ((response (%wire-object
                          (%request wire "turn/start"
                                    (list "threadId" (%wire-thread-id wire)
                                          "input" (map 'vector
                                                       (lambda (text)
                                                         (list "type" "text"
                                                               "text" text
                                                               "text_elements" (vector)))
                                                       texts))
                                    signal)
                          "turn/start response"))
               (turn (%wire-object (json-object-field response "turn") "turn/start turn"))
               (id (%wire-string (json-object-field turn "id") "turn/start turn id")))
          ;; Committing the identity replays whatever arrived between the request
          ;; and its answer, which is the window the app-server answers in.
          (eikonal.harness.threads:with-recursive-lock ((%wire-lock wire))
            (%commit-turn-id wire id)))
      (error (condition)
        (setf (%wire-failure wire)
              (make-codex-failure-facts :stage "turn-start" :category "unknown"))
        (error condition)))
    (let* ((completed (%await-with-signal completion signal))
           ;; The completion carries the notification it settled with, whose
           ;; `params' hold the terminal turn.
           (terminal (%wire-object (json-object-field (getf completed :params) "turn")
                                   "turn/completed turn")))
      (unless (equal "completed" (json-object-field terminal "status"))
        (multiple-value-bind (facts max-tokens sandbox-failure)
            (%failure-info terminal)
          (setf (%wire-failure wire) facts)
          (when sandbox-failure
            (%record-diagnostic wire "sandbox execution" "failed"
                                "Codex reported a sandbox failure" nil))
          (when max-tokens
            (return-from codex-wire-run-turn
              (make-subagent-result :output (codex-wire-collect-output wire)
                                    :stop-reason :max-tokens))))
        (error "subagent-codex: Codex turn ended with status ~a~@[~a~]"
               (json-object-field terminal "status")
               (let ((category (codex-failure-facts-category (%wire-failure wire))))
                 (and (equal "failed" (json-object-field terminal "status"))
                      (format nil ": ~a" category)))))
      (let ((output (codex-wire-collect-output wire)))
        (when (zerop (length output))
          (setf (%wire-failure wire)
                (make-codex-failure-facts :stage "turn" :category "invalid-result"))
          (error "subagent-codex: Codex completed without a final answer"))
        (make-subagent-result :output output :stop-reason :completed)))))

(defun codex-wire-interrupt (wire)
  "Best-effort remote cancellation.

Local settlement and process teardown stay authoritative when the child no longer
accepts protocol requests, so the request is sent by a thread that ignores both
its answer and its failure."
  (let ((thread-id (%wire-thread-id wire))
        (turn-id (%wire-turn-id wire)))
    (when (and thread-id turn-id (not (%wire-closed-p wire)))
      (eikonal.harness.threads:make-thread
       (lambda ()
         (handler-case
             (funcall (getf (codex-wire-peer wire) :request)
                      "turn/interrupt"
                      (list "threadId" thread-id
                            "turnId" turn-id))
           (error () nil)))
       :name "codex turn interrupt")))
  nil)

;;; ---------------------------------------------------------------------------
;;; Observation
;;; ---------------------------------------------------------------------------

(defun codex-wire-collect-output (wire)
  "The best non-commentary answer observed so far, preserving exact bytes."
  (let ((selected (or (%wire-last-final-answer wire) (%wire-last-unphased-answer wire))))
    (if (and selected (plusp (length (string-trim '(#\Space #\Tab #\Newline #\Return #\Page)
                                                  selected))))
        (vector (list :type :text :text selected))
        (vector))))

(defun codex-wire-collect-diagnostic (wire)
  "The latest safe unattended permission fact observed for this run."
  (%wire-diagnostic wire))

(defun codex-wire-collect-failure (wire)
  "The structured failure fact observed for this published turn."
  (or (%wire-failure wire) (make-codex-failure-facts)))

(defun codex-wire-ended-before-terminal-p (wire)
  "Whether the protocol output ended before a terminal turn notification."
  (and (%wire-input-ended-p wire) (not (%wire-terminal-observed-p wire)) t))

(defun codex-wire-join (wire &optional (seconds 5))
  "Wait for the wire's reader to end, answering whether it did.

Called once the child's streams are gone, so the reader thread cannot outlive its
descriptor and consume a later run's frames."
  (funcall (getf (codex-wire-peer wire) :join) seconds))

(defun codex-wire-close (wire)
  "Detach the transport and fail outstanding requests. Idempotent."
  (unless (%wire-closed-p wire)
    (setf (%wire-closed-p wire) t)
    (funcall (getf (codex-wire-peer wire) :close)))
  nil)

;;; ---------------------------------------------------------------------------
;;; Ordering, association, and diagnostics
;;; ---------------------------------------------------------------------------

(defun %next-observation-order (wire)
  (incf (%wire-observation-order wire)))

(defun %record-diagnostic (wire request decision reason order)
  "Record one unattended decision, keeping the newest by observation ORDER."
  (when (and order (< order (%wire-diagnostic-order wire)))
    (return-from %record-diagnostic nil))
  (when order
    (setf (%wire-diagnostic-order wire) order))
  (setf (%wire-diagnostic wire)
        (unattended-diagnostic (codex-wire-permission-mode wire) request decision reason))
  nil)

(defun %record-request-diagnostic (wire provisional request decision reason)
  "Record a decision, deferring it while the turn is still provisional."
  (let ((order (%next-observation-order wire)))
    (if provisional
        (setf (%wire-pending-diagnostic wire)
              (list :order order :request request :decision decision :reason reason))
        (%record-diagnostic wire request decision reason order)))
  nil)

(defun %record-declined-item (wire item &optional order)
  "Record a declined command or file change without retaining its payload."
  (cond
    ((and (equal "commandExecution" (json-object-field item "type"))
          (equal "declined" (json-object-field item "status")))
     (%record-diagnostic wire "command execution" "declined"
                         "Codex declined the command under the selected permission mode"
                         order)
     t)
    ((and (equal "fileChange" (json-object-field item "type"))
          (equal "declined" (json-object-field item "status")))
     (%record-diagnostic wire "file change" "declined"
                         "Codex declined the file change under the selected permission mode"
                         order)
     t)
    (t nil)))

(defun %observe-pending-turn-id (wire id)
  "Remember a turn identity the app-server referenced before `turn/start' answered."
  (unless (%wire-turn-completed wire)
    (error "subagent-codex: app-server referenced a turn before turn/start"))
  (when (and (%wire-pending-turn-id wire)
             (not (equal (%wire-pending-turn-id wire) id)))
    (error "subagent-codex: app-server referenced conflicting turns"))
  (setf (%wire-pending-turn-id wire) id))

(defun %commit-turn-id (wire id)
  "Commit the active turn's identity and replay what arrived before it."
  (when (and (%wire-pending-turn-id wire)
             (not (equal (%wire-pending-turn-id wire) id)))
    (error "subagent-codex: turn/start response did not match the active turn"))
  (setf (%wire-turn-id wire) id)
  (let ((pending (%wire-pending-diagnostic wire)))
    (setf (%wire-pending-diagnostic wire) nil)
    (when pending
      (%record-diagnostic wire (getf pending :request) (getf pending :decision)
                          (getf pending :reason) (getf pending :order))))
  (let ((notifications (nreverse (%wire-early-notifications wire))))
    (setf (%wire-early-notifications wire) '())
    (dolist (notification notifications)
      (%handle-notification wire
                            (getf notification :method)
                            (getf notification :params)
                            (getf notification :order))))
  nil)

(defun %validate-run-ids (wire params &optional nullable-turn)
  "Validate PARAMS' thread and turn association.

Answers T when the matching turn is still provisional, so the caller defers its
diagnostic until the turn identity is committed."
  (unless (equal (json-object-field params "threadId") (%wire-thread-id wire))
    (error "subagent-codex: app-server request referenced another thread"))
  (when (and nullable-turn
             (let ((value (json-object-field params "turnId")))
               (or (null value) (eq value 'cl:null))))
    (return-from %validate-run-ids nil))
  (let ((id (%wire-string (json-object-field params "turnId") "server request turn id")))
    (when (null (%wire-turn-id wire))
      (%observe-pending-turn-id wire id)
      (return-from %validate-run-ids t))
    (unless (equal id (%wire-turn-id wire))
      (error "subagent-codex: app-server request referenced another turn"))
    nil))

;;; ---------------------------------------------------------------------------
;;; The unattended decisions
;;; ---------------------------------------------------------------------------

(defun %unattended-decision (params)
  "The decision a command or file approval request is answered with.

`cancel' and `decline' are preferred in that order; a request that offers neither
is refused rather than answered arbitrarily."
  (let ((available (json-object-field params "availableDecisions")))
    (cond
      ((null available) "decline")
      ((vectorp available)
       (cond ((find "cancel" available :test #'equal) "cancel")
             ((find "decline" available :test #'equal) "decline")
             (t (error "subagent-codex: app-server offered no unattended approval decision"))))
      (t (error "subagent-codex: app-server offered no unattended approval decision")))))

(defun %dispatch-server-request (wire method params)
  "Answer one app-server request without granting authority.

A request this wire does not know is fatal: the connection is failed and the
refusal is raised, so the transport answers `-32603' and any in-flight operation
rises with the same failure."
  (handler-case
      (eikonal.harness.threads:with-recursive-lock ((%wire-lock wire))
        (cond
          ((member method '("item/commandExecution/requestApproval"
                            "item/fileChange/requestApproval")
                   :test #'equal)
           (let* ((provisional (%validate-run-ids wire params))
                  (decision (%unattended-decision params))
                  (approval (if (equal method "item/commandExecution/requestApproval")
                                "command approval"
                                "file approval")))
             (%record-request-diagnostic
              wire provisional approval
              (if (equal decision "cancel") "cancelled" "declined")
              "the provider does not grant interactive approval")
             (list "decision" decision)))
          ((equal method "item/permissions/requestApproval")
           (%record-request-diagnostic wire (%validate-run-ids wire params)
                                       "permission grant" "denied"
                                       "the provider grants no additional turn permissions")
           (list "permissions" +empty-object+ "scope" "turn"))
          ((equal method "item/tool/requestUserInput")
           (%record-request-diagnostic wire (%validate-run-ids wire params)
                                       "user input" "empty response"
                                       "the provider does not collect interactive answers")
           (list "answers" +empty-object+))
          ((equal method "mcpServer/elicitation/request")
           (%record-request-diagnostic wire (%validate-run-ids wire params t)
                                       "MCP elicitation" "declined"
                                       "the provider does not collect interactive MCP input")
           (list "action" "decline" "content" 'cl:null "_meta" 'cl:null))
          (t (error "subagent-codex: unsupported app-server request ~s" method))))
    (error (condition)
      (%fail wire condition)
      (error condition))))

(defun %dispatch-notification (wire method params)
  "Handle one app-server notification, failing the wire on a protocol violation."
  (handler-case
      (eikonal.harness.threads:with-recursive-lock ((%wire-lock wire))
        (%handle-notification wire method params nil))
    (error (condition)
      (%fail wire condition))))

;;; ---------------------------------------------------------------------------
;;; The notifications
;;; ---------------------------------------------------------------------------

(defun %handle-notification (wire method params &optional order)
  "Interpret one notification; ORDER is the observation order of a replay."
  (cond
    ((equal method "turn/started")
     (let ((thread-id (%wire-string (json-object-field params "threadId")
                                    "turn/started thread id")))
       (when (equal thread-id (%wire-thread-id wire))
         (let ((turn (%wire-object (json-object-field params "turn") "turn/started turn")))
           (when (and (%wire-turn-completed wire) (null (%wire-turn-id wire)))
             (%observe-pending-turn-id
              wire (%wire-string (json-object-field turn "id") "turn/started turn id")))))))
    ((equal method "item/completed")
     (let ((thread-id (%wire-string (json-object-field params "threadId")
                                    "item/completed thread id")))
       (when (equal thread-id (%wire-thread-id wire))
         (let ((id (%wire-string (json-object-field params "turnId")
                                 "item/completed turn id")))
           (cond
             ((null (%wire-turn-id wire))
              (when (%wire-turn-completed wire)
                (%observe-pending-turn-id wire id)
                (push (list :method method :params params
                            :order (%next-observation-order wire))
                      (%wire-early-notifications wire))))
             ((not (equal id (%wire-turn-id wire))) nil)
             (t
              (let ((item (%wire-object (json-object-field params "item")
                                        "item/completed item")))
                (unless (%record-declined-item wire item order)
                  (when (equal "agentMessage" (json-object-field item "type"))
                    (let ((text (json-object-field item "text")))
                      (unless (stringp text)
                        (error "subagent-codex: app-server returned an invalid agent message"))
                      (let ((phase (json-object-field item "phase")))
                        (cond ((equal phase "final_answer")
                               (setf (%wire-last-final-answer wire) text))
                              ((null phase)
                               (setf (%wire-last-unphased-answer wire) text))
                              ((equal phase "commentary") nil)
                              (t (error "subagent-codex: app-server returned an unknown agent message phase ~s"
                                        phase))))))))))))))
    ((not (equal method "turn/completed")) nil)
    (t
     (let ((thread-id (%wire-string (json-object-field params "threadId")
                                    "turn/completed thread id")))
       (when (equal thread-id (%wire-thread-id wire))
         (let* ((turn (%wire-object (json-object-field params "turn") "turn/completed turn"))
                (id (%wire-string (json-object-field turn "id") "turn/completed turn id"))
                (completion (%wire-turn-completed wire)))
           (cond
             ((null completion) nil)
             ((null (%wire-turn-id wire))
              (%observe-pending-turn-id wire id)
              (push (list :method method :params params
                          :order (%next-observation-order wire))
                    (%wire-early-notifications wire)))
             ((not (equal id (%wire-turn-id wire))) nil)
             (t
              (let ((status (json-object-field turn "status")))
                (unless (member status '("completed" "interrupted" "failed") :test #'equal)
                  (error "subagent-codex: app-server returned invalid terminal turn status ~s"
                         status)))
              (setf (%wire-terminal-observed-p wire) t)
              (job-completion-settle completion
                                     (list :params params
                                           :order (or order (%next-observation-order wire)))))))))))
  nil)
