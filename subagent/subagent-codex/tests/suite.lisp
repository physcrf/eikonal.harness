;;;; suite.lisp --- the Codex backend's cases
;;;;
;;;; Port of `subagent-codex.spec.ts'.  The subject is driven through the protocol
;;;; seam: a scripted peer answers the handshake, the thread, and the turn, and
;;;; issues whatever notifications or server requests a case states.  Nothing there
;;;; touches a pipe, so a case is exactly as deterministic as the frames it writes
;;;; — the lesson the in-process fake app-server over pipes taught.  One case still
;;;; drives the production peer over a real pipe pair with a scripted app-server
;;;; thread, which is what keeps the transport path itself covered.
;;;;
;;;; The adaptations are stated once here rather than repeated:
;;;;
;;;;   * a scripted peer answers on the caller's thread, so a case states its turn
;;;;     as a function that runs while `turn/start' is answered — every notification
;;;;     and request a case delivers therefore arrives before that answer, which is
;;;;     the window the app-server answers in and the one the wire buffers and
;;;;     replays;
;;;;   * `await tick()' has no counterpart: the port has no event loop, so a case
;;;;     that needs the wire to have committed the turn identity takes an explicit
;;;;     rendezvous instead (a completion the scripted peer settles, or the frame it
;;;;     records) rather than sleeping;
;;;;   * the pipe-backed case keeps the crossed-pipe shape, where the fake
;;;;     app-server answers in order and blocks on the client's answers.

(in-package #:eikonal.harness.subagent.subagent-codex/tests)

(def-suite codex-suite
  :description "The Codex app-server backend: its configuration, its wire, and one child's lifecycle.")

(in-suite codex-suite)

;;; ---------------------------------------------------------------------------
;;; Pipe plumbing
;;; ---------------------------------------------------------------------------

(defun %binary (fd name)
  (sb-sys:make-fd-stream fd :input t :element-type '(unsigned-byte 8)
                            :buffering :none :name name))

(defun %text (fd name)
  (sb-sys:make-fd-stream fd :output t :element-type 'character
                            :external-format :utf-8 :buffering :none :name name))

(defun read-frame (stream)
  "Read one newline-terminated JSON line, or NIL at end of file."
  (let ((octets (make-array 256 :element-type '(unsigned-byte 8)
                                :adjustable t :fill-pointer 0)))
    (loop for octet = (read-byte stream nil :eof)
          until (eq octet :eof)
          do (if (= octet 10) (return) (vector-push-extend octet octets)))
    (when (plusp (length octets))
      (json-parse (sb-ext:octets-to-string
                   octets :external-format '(:utf-8 :replacement #\?))))))

(defun write-frame (stream frame)
  (write-string (json-stringify frame) stream)
  (write-char #\Newline stream)
  (finish-output stream))

;;; ---------------------------------------------------------------------------
;;; The scripted app-server
;;; ---------------------------------------------------------------------------

(defstruct (fake-server (:constructor %make-fake-server))
  input output
  (thread-id "thread-1")
  (turn-id "turn-1")
  (ephemeral t)
  (turn-script nil)
  (frames '())
  (answers '())
  (requests '())
  (interrupted nil)
  (counter 0)
  ;; A completion, not a semaphore: the process watcher and the disposal path both
  ;; wait for the child to end, and a semaphore hands its single signal to one.
  (exit (make-job-completion)))

(defun fake-request (server method params)
  "Send one server-initiated request and block for the client's answer."
  (let ((id (format nil "srv_~d" (incf (fake-server-counter server)))))
    (push (list method params) (fake-server-requests server))
    (write-frame (fake-server-output server)
                 (list "jsonrpc" "2.0" "id" id "method" method "params" params))
    (loop for frame = (read-frame (fake-server-input server))
          while frame
          do (let ((frame-id (json-object-field frame "id"))
                   (method* (json-object-field frame "method")))
               (when (and method* (not frame-id))
                 (push (list method* (json-object-field frame "params"))
                       (fake-server-frames server))
                 (when (equal method* "turn/interrupt")
                   (setf (fake-server-interrupted server) t)))
               (when (and frame-id (equal frame-id id))
                 (let ((answer (or (json-object-field frame "result")
                                   (json-object-field frame "error"))))
                   (push answer (fake-server-answers server))
                   (return answer)))))))

(defun fake-notify (server method params)
  (push (list method params) (fake-server-frames server))
  (write-frame (fake-server-output server)
               (if params
                   (list "jsonrpc" "2.0" "method" method "params" params)
                   (list "jsonrpc" "2.0" "method" method))))

(defun fake-reply (server id result)
  (write-frame (fake-server-output server)
               (list "jsonrpc" "2.0" "id" id "result" result)))

(defun fake-turn-notifications (server &key (answer "the answer") (phase "final_answer")
                                              (status "completed") extra)
  "The terminal notifications one completed turn sends."
  (when answer
    (fake-notify server "item/completed"
                 (list "threadId" (fake-server-thread-id server)
                       "turnId" (fake-server-turn-id server)
                       "item" (list "type" "agentMessage" "text" answer "phase" phase))))
  (dolist (notification extra)
    (fake-notify server (first notification) (second notification)))
  (fake-notify server "turn/completed"
               (list "threadId" (fake-server-thread-id server)
                     "turn" (list "id" (fake-server-turn-id server) "status" status))))

(defun fake-app-server (server)
  "Serve one app-server session until the client's input ends."
  (handler-case
      (loop for frame = (read-frame (fake-server-input server))
            while frame
            do (let ((id (json-object-field frame "id"))
                     (method (json-object-field frame "method"))
                     (params (json-object-field frame "params")))
                 (when method
                   (push (list method params) (fake-server-frames server))
                   (cond
                     ((equal method "initialize")
                      (fake-reply server id +empty-object+))
                     ((equal method "initialized") nil)
                     ((equal method "thread/start")
                      (fake-reply server id
                                  (list "thread" (list "id" (fake-server-thread-id server)
                                                       "ephemeral" (fake-server-ephemeral server)))))
                     ((equal method "turn/start")
                      (fake-reply server id
                                  (list "turn" (list "id" (fake-server-turn-id server))))
                      (when (fake-server-turn-script server)
                        (funcall (fake-server-turn-script server) server)))
                     ((equal method "turn/interrupt")
                      (setf (fake-server-interrupted server) t)
                      (fake-reply server id +empty-object+))
                     (t nil)))))
    (error () nil))
  (job-completion-settle (fake-server-exit server) (list :exit-code 0 :signal nil)))

(defclass fake-handle (subprocess-handle)
  ((stdin :initarg :stdin :reader fake-handle-stdin)
   (stdout :initarg :stdout :reader fake-handle-stdout)
   (server :initarg :server :reader fake-handle-server)
   (thread :initarg :thread :accessor fake-handle-thread)
   (terminated :initform nil :accessor fake-handle-terminated-p)))

(defmethod subprocess-handle-stdin ((handle fake-handle))
  (fake-handle-stdin handle))

(defmethod subprocess-handle-stdout ((handle fake-handle))
  (fake-handle-stdout handle))

(defmethod subprocess-handle-done ((handle fake-handle))
  (multiple-value-bind (value failure) (job-completion-await (fake-server-exit (fake-handle-server handle)))
    (or value (error failure))))

(defmethod subprocess-handle-terminate ((handle fake-handle))
  "Stop the scripted child, ending both directions before waiting for it.

Closing the server's streams first is what makes the wait bounded: the child's
read ends, so its thread exits, and the client's read end ends with it — a stream
being read by the transport's own thread cannot be closed until that read
returns."
  (setf (fake-handle-terminated-p handle) t)
  (let ((server (fake-handle-server handle)))
    (handler-case (close (fake-server-input server)) (error () nil))
    (handler-case (close (fake-server-output server)) (error () nil)))
  (handler-case (close (fake-handle-stdin handle)) (error () nil))
  (sb-thread:join-thread (fake-handle-thread handle) :default nil)
  (handler-case (close (fake-handle-stdout handle)) (error () nil))
  nil)

(defmethod subprocess-handle-wait-for-exit ((handle fake-handle) &optional signal)
  (declare (ignore signal))
  (sb-thread:join-thread (fake-handle-thread handle) :default nil)
  t)

;;; ---------------------------------------------------------------------------
;;; The fixture
;;; ---------------------------------------------------------------------------

(defstruct codex-fixture
  parent request spec handle server spec-sent)

(defun test-session (id &key (cwd "/"))
  "One session whose header carries CWD."
  (session-create id :header (list :version +session-format-version+
                                   :id id :created-at 0 :is-seeded nil
                                   :cwd cwd)))

(defclass test-agent (agent) ()
  (:documentation "A delegating agent over one session."))

(defun test-parent (&key (cwd (namestring (uiop:getcwd))))
  (make-instance 'test-agent :id "parent" :session (test-session "parent" :cwd cwd)))

(defun codex-spec (fixture &key (command "codex") (args '("app-server" "--stdio"))
                                model (permission-mode "never") (grace +default-dispose-grace-ms+))
  "The resolved spec one case drives START-CODEX-RUN with."
  (list :cwd (getf (codex-fixture-spec fixture) :cwd)
        :command command
        :args args
        :model model
        :permission-mode permission-mode
        :env (getf (codex-fixture-spec fixture) :env)
        :dispose-grace-ms grace
        :spawn (lambda (spawn-spec)
                 (setf (codex-fixture-spec-sent fixture) spawn-spec)
                 (codex-fixture-handle fixture))
        :resolve-executable (lambda (executable env)
                              (declare (ignore env))
                              executable)
        :on-error (lambda (error stop-reason)
                    (declare (ignore error stop-reason))
                    nil)))

(defmacro with-codex-fixture ((fixture &key (turn-script nil) (cwd nil) (signal-supplied t)
                                         (thread-id "thread-1") (turn-id "turn-1")
                                         (ephemeral :default))
                              &body body)
  "Run BODY over one scripted app-server child wired to the provider.

TURN-SCRIPT is called with the fake server after `turn/start' is answered, which
is where a case states the notifications and requests its turn sends."
  ;; Two crossed pipes: the client writes what the server reads, and the server
  ;; writes what the client reads.
  `(multiple-value-bind (a-read a-write) (sb-posix:pipe)
     (multiple-value-bind (b-read b-write) (sb-posix:pipe)
       (let* ((server (%make-fake-server
                       :input (%binary a-read "fake server input")
                       :output (%text b-write "fake server output")
                       :thread-id ,thread-id :turn-id ,turn-id
                       :ephemeral (if (eq ,ephemeral :default) t ,ephemeral)
                       :turn-script ,turn-script))
              (handle (make-instance 'fake-handle
                                     :stdin (%text a-write "child stdin")
                                     :stdout (%binary b-read "child stdout")
                                     :server server))
              (parent (test-parent :cwd (or ,cwd (namestring (uiop:getcwd)))))
              (,fixture (make-codex-fixture
                         :parent parent
                         :handle handle
                         :server server
                         :request (list :prompt (vector (list :type :text :text "do it"))
                                        :parent parent
                                        :signal (if ,signal-supplied (make-abort-signal) nil))
                         :spec (list :cwd (namestring (uiop:getcwd))
                                     :env nil))))
         (setf (fake-handle-thread handle)
               (sb-thread:make-thread (lambda () (fake-app-server server))
                                      :name "fake codex app-server"))
         (unwind-protect
              (progn ,@body)
           (ignore-errors (subprocess-handle-terminate handle))
           (ignore-errors (close (fake-server-input server)))
           (ignore-errors (close (fake-server-output server))))))))

(defun await-result (run &optional (seconds 10))
  "Await RUN's terminal result, which the run's own completion carries.

The wait is bounded so a child that never settles fails its case with that fact
instead of hanging the whole suite."
  (multiple-value-bind (value failure settled)
      (job-completion-await (subagent-run-result run) seconds)
    (cond ((not settled) (error "the run did not settle within ~a seconds" seconds))
          (failure (error failure))
          (t value))))

(defun frame-params (fixture method)
  "The params of the most recent frame FIXTURE's server recorded for METHOD."
  (loop for (name params) in (fake-server-frames (codex-fixture-server fixture))
        when (equal name method) return params))

;;; ---------------------------------------------------------------------------
;;; The task and the configuration
;;; ---------------------------------------------------------------------------

(test text-task-admits-text-and-refuses-everything-else
  (is (equal '("one" "two")
             (text-task (vector (list :type :text :text "one")
                                (list :type :text :text "two")))))
  (signals error (text-task (vector)))
  (signals error (text-task (vector (list :type :image :attachment "a"))))
  (signals error (text-task (vector (list :type :text :text "   ")))))

(test the-configuration-defaults-and-refuses-an-unknown-permission-mode
  (multiple-value-bind (config issues) (validate-config '())
    (is (null issues))
    (is (equal +default-provider-name+ (getf config :provider-name)))
    (is (equal "never" (getf config :permission-mode)))
    (is (= +default-dispose-grace-ms+ (getf config :dispose-grace-ms)))
    (is (equalp (vector "app-server" "--stdio") (getf config :args))))
  (is (not (null (nth-value 1 (validate-config (list :permission-mode "nope"))))))
  (is (not (null (nth-value 1 (validate-config (list :provider-name ""))))))
  (is (not (null (nth-value 1 (validate-config (list :model "")))))))

(test the-provider-advertises-no-capabilities-and-registers-under-its-name
  (let* ((ctx (cordis:make-context))
         (captured nil)
         (original (symbol-function 'eikonal.harness.subagent.subagent:subagent-runtime-register-provider)))
    (cordis:context-provide ctx +subagents-service-name+ (list :placeholder t))
    (cordis:context-provide ctx +subprocess-service-name+ (list :placeholder t))
    (unwind-protect
         (progn
           (setf (symbol-function 'eikonal.harness.subagent.subagent:subagent-runtime-register-provider)
                 (lambda (runtime provider)
                   (declare (ignore runtime))
                   (setf captured provider)
                   (lambda () nil)))
           (apply-subagent-codex ctx (list :provider-name "codex-test"))
           (is (string= "codex-test" (subagent-provider-name captured)))
           ;; Every capability is stated false: an out-of-process child honors
           ;; none of the parent-enforced start features.
           (is (null (getf (subagent-provider-capabilities captured) :agent-options)))
           (is (null (getf (subagent-provider-capabilities captured) :output-schema)))
           (is (null (getf (subagent-provider-capabilities captured) :depth-limit)))
           (is (null (subagent-provider-inherits-parent-context-p captured)))
           (is (null (subagent-provider-prepare-continuable captured))))
      (setf (symbol-function 'eikonal.harness.subagent.subagent:subagent-runtime-register-provider)
            original))))

;;; ---------------------------------------------------------------------------
;;; The wire
;;; ---------------------------------------------------------------------------

(test one-run-publishes-answers-and-disposes
  "One scripted app-server, one turn, one settled result, and one disposal."
  (with-codex-fixture (fixture :turn-script
                               (lambda (server) (fake-turn-notifications server)))
    (let ((run (start-run fixture :model "gpt-5")))
      (unwind-protect
           (let ((result (await-result run)))
             (is (eq :completed (getf result :stop-reason)))
             (is (equal "the answer" (getf (aref (getf result :output) 0) :text))))
        (funcall (subagent-run-dispose run)))
      (is (eq t (json-object-field (frame-params fixture "thread/start") "ephemeral")))
      (is (equal "gpt-5" (json-object-field (frame-params fixture "thread/start") "model")))
      (is (equal "do it"
                 (json-object-field
                  (aref (json-object-field (frame-params fixture "turn/start") "input") 0)
                  "text")))
      (is (equalp (vector "codex" "app-server" "--stdio")
                  (getf (codex-fixture-spec-sent fixture) :argv)))
      (is (eq :inherit (getf (getf (codex-fixture-spec-sent fixture) :stdio) :stderr))))))

(defun start-run (fixture &key (grace 3000) model (permission-mode "never"))
  "One published run over FIXTURE with a bounded disposal grace.

A startup failure's cause is appended to the case's report: the fixed safe facts
the failure carries are all a model reads, and the underlying condition is what a
maintainer needs."
  (handler-case
      (start-codex-run (codex-fixture-request fixture)
                       (codex-spec fixture :model model :permission-mode permission-mode
                                          :grace grace))
    (codex-run-failure (condition)
      (error "start-codex-run failed: ~a (cause: ~a)"
             condition (codex-run-failure-cause condition)))))

(defun run-tests ()
  "Run the suite and report; signals when anything failed."
  (let* ((results (run 'codex-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness Codex subagent backend Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness Codex subagent backend test suite failed."))
    passed))

;;; ---------------------------------------------------------------------------
;;; The scripted protocol peer
;;; ---------------------------------------------------------------------------

(defstruct peer-state
  (thread-id "thread-1")
  (turn-id "turn-1")
  (permission-mode "never")
  (ephemeral t)
  (requests '())
  (notifications '())
  (request-handler nil)
  (notification-handler nil)
  (turn-script nil)
  ;; What the script's own server requests were answered with, in reverse order:
  ;; a case asserts these afterwards, because a FiveAM check belongs in the test
  ;; body and not on the wire's call stack.
  (answers '())
  (dispatch-error nil)
  ;; The scripted peer's own rendezvous points: the case waits on these instead of
  ;; sleeping, because the port has no event-loop tick to yield.
  (turn-started (make-job-completion))
  (release-turn (make-job-completion))
  (interrupt-seen (make-job-completion))
  (interrupted nil)
  (interrupt-count 0)
  (interrupt-params nil)
  (closed 0)
  (joined 0)
  (terminated 0)
  (waits 0)
  (done (make-job-completion)))

(defun peer-notify (state method params)
  "Deliver one server notification to the wire's handler, as the transport would."
  (unless (peer-state-notification-handler state)
    (error "scripted peer: the wire installed no notification handler"))
  (funcall (peer-state-notification-handler state) method params))

(defun peer-ask (state method params)
  "Deliver one server request to the wire's handler, answering its result."
  (unless (peer-state-request-handler state)
    (error "scripted peer: the wire installed no request handler"))
  (funcall (peer-state-request-handler state) method params))

(defun peer-turn-completed (state &optional (status "completed") error-info)
  "Deliver this turn's terminal notification."
  (peer-notify state "turn/completed"
               (list "threadId" (peer-state-thread-id state)
                     "turn" (append (list "id" (peer-state-turn-id state)
                                          "status" status)
                                    (when error-info
                                      (list "error" (list "codexErrorInfo" error-info)))))))

(defun peer-agent-message (state text &optional (phase "final_answer"))
  "Deliver one completed agent message."
  (peer-notify state "item/completed"
               (list "threadId" (peer-state-thread-id state)
                     "turnId" (peer-state-turn-id state)
                     "item" (list "type" "agentMessage" "text" text "phase" phase))))

(defun assert-unattended-decision (wire state method params answer diagnostic)
  "Deliver one server request and check its answer and the decision it recorded."
  (is (equal answer (peer-ask state method params)))
  (is (equal diagnostic (codex-wire-collect-diagnostic wire))))

(defun peer-declined-item (state type)
  "Deliver one declined command or file-change item."
  (peer-notify state "item/completed"
               (list "threadId" (peer-state-thread-id state)
                     "turnId" (peer-state-turn-id state)
                     "item" (list "type" type "status" "declined"))))

(defun scripted-peer-request (state method params signal)
  "Answer one client request, running the case's turn script for `turn/start'."
  (declare (ignore signal))
  ;; A closed peer refuses requests, which is how a woken operation meets the
  ;; wire's recorded fatal failure rather than a fresh answer.
  (when (plusp (peer-state-closed state))
    (error "scripted peer: the connection is closed"))
  (push (list method params) (peer-state-requests state))
  (cond
    ((equal method "initialize") +empty-object+)
    ((equal method "initialized") +empty-object+)
    ((equal method "thread/start")
     (list "thread" (list "id" (peer-state-thread-id state)
                          "ephemeral" (peer-state-ephemeral state))))
    ((equal method "turn/start")
     (job-completion-settle (peer-state-turn-started state) t)
     (when (peer-state-turn-script state)
       (funcall (peer-state-turn-script state) state))
     (list "turn" (list "id" (peer-state-turn-id state))))
    ((equal method "turn/interrupt")
     (setf (peer-state-interrupted state) t
           (peer-state-interrupt-params state) params)
     (incf (peer-state-interrupt-count state))
     (job-completion-settle (peer-state-interrupt-seen state) t)
     +empty-object+)
    (t (error "scripted peer: unexpected method ~s" method))))

(defun scripted-peer (&rest options)
  "One scripted Codex peer over a fresh PEER-STATE built from OPTIONS.

Answers `(values PEER STATE)'."
  (let ((state (apply #'make-peer-state options)))
    (values
     (list :start (lambda () nil)
           :request (lambda (method params &optional signal)
                      (scripted-peer-request state method params signal))
           :notify (lambda (method &optional params)
                     (push (list method params) (peer-state-notifications state))
                     nil)
           :flush (lambda () nil)
           :on-request (lambda (handler) (setf (peer-state-request-handler state) handler))
           :on-notification (lambda (handler)
                              (setf (peer-state-notification-handler state) handler))
           :close (lambda () (incf (peer-state-closed state)))
           :join (lambda (&optional (seconds 5))
                   (declare (ignore seconds))
                   (incf (peer-state-joined state))
                   t))
     state)))

(defclass peer-child (subprocess-handle)
  ((state :initarg :state :reader peer-child-state))
  (:documentation
   "A child whose streams are never read: its peer answers every frame.

The subprocess seam still owns the range, so the handle carries the exit
completion the watcher and the disposal path both wait on."))

(defmethod subprocess-handle-stdin ((child peer-child)) nil)

(defmethod subprocess-handle-stdout ((child peer-child)) nil)

(defmethod subprocess-handle-done ((child peer-child))
  (multiple-value-bind (value failure)
      (job-completion-await (peer-state-done (peer-child-state child)))
    (or value (error failure))))

(defmethod subprocess-handle-terminate ((child peer-child))
  (incf (peer-state-terminated (peer-child-state child)))
  (job-completion-settle (peer-state-done (peer-child-state child))
                         (list :exit-code 0 :signal nil))
  nil)

(defmethod subprocess-handle-wait-for-exit ((child peer-child) &optional signal)
  (declare (ignore signal))
  (incf (peer-state-waits (peer-child-state child)))
  t)

;;; ---------------------------------------------------------------------------
;;; The protocol fixtures
;;; ---------------------------------------------------------------------------

(defmacro with-wire ((wire state &rest options) &body body)
  "Run BODY over one started wire whose scripted peer STATE was built from OPTIONS.

The handshake and the ephemeral thread are already done, so a case states only its
turn."
  `(multiple-value-bind (peer ,state) (scripted-peer ,@options)
     (let ((,wire (make-codex-app-server-wire-over-peer
                   peer (peer-state-permission-mode ,state))))
       (codex-wire-start ,wire)
       (codex-wire-initialize ,wire)
       (codex-wire-start-thread ,wire "/tmp")
       (unwind-protect
            (progn ,@body)
         (codex-wire-close ,wire)))))

(defstruct run-fixture run state signal spec)

(defmacro with-peer-run ((fixture state &rest options) &body body)
  "Run BODY over one published run whose scripted peer STATE was built from OPTIONS."
  `(multiple-value-bind (peer ,state) (scripted-peer ,@options)
     (let* ((child (make-instance 'peer-child :state ,state))
            (signal (make-abort-signal))
            (spec (list :cwd "/tmp"
                        :command "codex"
                        :args '("app-server" "--stdio")
                        :model nil
                        :permission-mode (peer-state-permission-mode ,state)
                        :env nil
                        :dispose-grace-ms +default-dispose-grace-ms+
                        :spawn (lambda (spawn-spec)
                                 (declare (ignore spawn-spec))
                                 child)
                        :resolve-executable (lambda (executable env)
                                              (declare (ignore env))
                                              executable)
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
                       :run (start-codex-run
                             (list :prompt (vector (list :type :text :text "do it"))
                                   :parent (test-parent)
                                   :signal signal)
                             spec))))
       (unwind-protect
            (progn ,@body)
         (ignore-errors (funcall (subagent-run-dispose (run-fixture-run ,fixture))))))))

;;; ---------------------------------------------------------------------------
;;; Failure grouping and diagnostics
;;; ---------------------------------------------------------------------------

(test a-limit-failure-keeps-its-partial-answer-and-replays-early-notifications
  "A turn that exceeded its context window answers max-tokens with what it wrote.

The script's frames arrive while `turn/start' is answered, so they are buffered and
replayed when the answer commits the turn identity."
  (with-wire (wire state :turn-script
                   (lambda (state)
                     (peer-agent-message state "the partial plan")
                     (peer-turn-completed state "failed" "contextWindowExceeded")))
    (let ((result (codex-wire-run-turn wire '("do it"))))
      (is (eq :max-tokens (getf result :stop-reason)))
      (is (equal "the partial plan" (getf (aref (getf result :output) 0) :text)))
      (is (equal "limit" (codex-failure-facts-category (codex-wire-collect-failure wire))))
      ;; The replayed terminal notification is what marks the turn observed.
      (is (null (codex-wire-ended-before-terminal-p wire))))))

(test an-object-failure-preserves-its-numeric-http-status
  (with-wire (wire state :turn-script
                   (lambda (state)
                     (peer-turn-completed state "failed"
                                          (list "httpConnectionFailed"
                                                (list "httpStatusCode" 503)))))
    (signals error (codex-wire-run-turn wire '("do it")))
    (let ((facts (codex-wire-collect-failure wire)))
      (is (equal "transport" (codex-failure-facts-category facts)))
      (is (= 503 (codex-failure-facts-http-status facts))))))

(test a-sandbox-failure-records-one-safe-diagnostic
  (with-wire (wire state :turn-script
                   (lambda (state)
                     (peer-turn-completed state "failed" "sandboxError")))
    (signals error (codex-wire-run-turn wire '("do it")))
    (is (equal "access-policy" (codex-failure-facts-category (codex-wire-collect-failure wire))))
    (is (equal "Codex unattended decision (mode: never; request: sandbox execution; decision: failed): Codex reported a sandbox failure"
               (codex-wire-collect-diagnostic wire)))))

(test a-declined-item-records-one-safe-diagnostic-and-the-newest-wins
  "A declined command or file change records the same fixed line an approval would.

Both items arrive before the turn identity commits, so the newer observation wins
when the wire replays them."
  (with-wire (wire state :turn-script
                   (lambda (state)
                     (peer-declined-item state "commandExecution")
                     (peer-declined-item state "fileChange")
                     (peer-agent-message state "the answer")
                     (peer-turn-completed state)))
    (let ((result (codex-wire-run-turn wire '("do it"))))
      (is (eq :completed (getf result :stop-reason)))
      (is (equal "the answer" (getf (aref (getf result :output) 0) :text))))
    (is (equal "Codex unattended decision (mode: never; request: file change; decision: declined): Codex declined the file change under the selected permission mode"
               (codex-wire-collect-diagnostic wire)))))

(test an-interrupted-turn-names-its-status-and-its-category
  "A terminal reason the wire does not accept as success is reported with its facts.

`interrupted' is a legal status whose category is the safe unknown fallback; the
failure message is what carries both."
  (with-wire (wire state :turn-script
                   (lambda (state)
                     (peer-turn-completed state "interrupted")))
    (let ((condition (handler-case (codex-wire-run-turn wire '("do it"))
                       (error (condition) condition))))
      (is (search "status interrupted" (princ-to-string condition))))
    ;; The category lives in the failure facts, not in that message.
    (is (equal "unknown" (codex-failure-facts-category (codex-wire-collect-failure wire))))))

(test protocol-violations-end-the-turn-with-fixed-facts
  "Frames the product vocabulary does not define are refused, not guessed at."
  ;; A terminal status outside the closed set.
  (with-wire (wire state :turn-script
                   (lambda (state) (peer-turn-completed state "inProgress")))
    (let ((condition (handler-case (codex-wire-run-turn wire '("do it"))
                       (error (condition) condition))))
      (is (search "invalid terminal turn status" (princ-to-string condition)))))
  ;; An agent message whose text is not a string.
  (with-wire (wire state :turn-script
                   (lambda (state)
                     (peer-notify state "item/completed"
                                  (list "threadId" (peer-state-thread-id state)
                                        "turnId" (peer-state-turn-id state)
                                        "item" (list "type" "agentMessage"
                                                     "text" 42
                                                     "phase" "final_answer")))))
    (let ((condition (handler-case (codex-wire-run-turn wire '("do it"))
                       (error (condition) condition))))
      (is (search "invalid agent message" (princ-to-string condition)))))
  ;; An agent message phase outside the known set.
  (with-wire (wire state :turn-script
                   (lambda (state) (peer-agent-message state "the answer" "future_phase")))
    (let ((condition (handler-case (codex-wire-run-turn wire '("do it"))
                       (error (condition) condition))))
      (is (search "unknown agent message phase" (princ-to-string condition)))))
  ;; A completed turn that produced no answer at all.
  (with-wire (wire state :turn-script
                   (lambda (state) (peer-turn-completed state)))
    (let ((condition (handler-case (codex-wire-run-turn wire '("do it"))
                       (error (condition) condition))))
      (is (search "completed without a final answer" (princ-to-string condition))))))

;;; ---------------------------------------------------------------------------
;;; The unattended decisions
;;; ---------------------------------------------------------------------------

(test a-command-approval-arriving-before-the-turn-answer-is-answered-and-recorded
  "The provider answers a command approval without granting authority.

`cancel' wins over `decline', and the decision is recorded at the commit that
replays it."
  (with-wire (wire state :turn-script
                   (lambda (state)
                     (push (peer-ask state "item/commandExecution/requestApproval"
                                     (list "threadId" (peer-state-thread-id state)
                                           "turnId" (peer-state-turn-id state)
                                           "availableDecisions" (vector "decline" "cancel")))
                           (peer-state-answers state))
                     (peer-agent-message state "the answer")
                     (peer-turn-completed state)))
    (is (eq :completed (getf (codex-wire-run-turn wire '("do it")) :stop-reason)))
    (is (equal (list "decision" "cancel") (first (peer-state-answers state))))
    (is (equal "Codex unattended decision (mode: never; request: command approval; decision: cancelled): the provider does not grant interactive approval"
               (codex-wire-collect-diagnostic wire)))))

(test the-five-unattended-requests-are-answered-without-authority
  "Every server request class the app-server can raise is answered safely.

Each answer grants nothing: no decision, no permissions, no answers, and no
elicitation content.  One class arrives before the turn identity commits (the
deferred path); the rest arrive after it, where each decision is recorded as it is
made."
  (with-wire (wire state :turn-script
                   (lambda (state)
                     (push (peer-ask state "item/commandExecution/requestApproval"
                                     (list "threadId" (peer-state-thread-id state)
                                           "turnId" (peer-state-turn-id state)
                                           "availableDecisions" (vector "decline" "cancel")))
                           (peer-state-answers state))
                     (peer-agent-message state "the answer")
                     (peer-turn-completed state)))
    (is (eq :completed (getf (codex-wire-run-turn wire '("do it")) :stop-reason)))
    (is (equal (list "decision" "cancel") (first (peer-state-answers state))))
    (let ((thread (peer-state-thread-id state))
          (turn (peer-state-turn-id state)))
      (assert-unattended-decision
       wire state "item/fileChange/requestApproval"
       (list "threadId" thread "turnId" turn "availableDecisions" (vector "decline"))
       (list "decision" "decline")
       "Codex unattended decision (mode: never; request: file approval; decision: declined): the provider does not grant interactive approval")
      (assert-unattended-decision
       wire state "item/fileChange/requestApproval"
       (list "threadId" thread "turnId" turn "availableDecisions" (vector "cancel"))
       (list "decision" "cancel")
       "Codex unattended decision (mode: never; request: file approval; decision: cancelled): the provider does not grant interactive approval")
      (assert-unattended-decision
       wire state "item/permissions/requestApproval"
       (list "threadId" thread "turnId" turn)
       (list "permissions" +empty-object+ "scope" "turn")
       "Codex unattended decision (mode: never; request: permission grant; decision: denied): the provider grants no additional turn permissions")
      (assert-unattended-decision
       wire state "item/tool/requestUserInput"
       (list "threadId" thread "turnId" turn)
       (list "answers" +empty-object+)
       "Codex unattended decision (mode: never; request: user input; decision: empty response): the provider does not collect interactive answers")
      ;; This class tolerates a null turn, which is not a turn identity at all.
      (assert-unattended-decision
       wire state "mcpServer/elicitation/request"
       (list "threadId" thread "turnId" 'cl:null)
       (list "action" "decline" "content" 'cl:null "_meta" 'cl:null)
       "Codex unattended decision (mode: never; request: MCP elicitation; decision: declined): the provider does not collect interactive MCP input"))))

(test an-unsupported-request-fails-the-connection-and-wins-over-later-ones
  (with-wire (wire state :turn-script
                   (lambda (state)
                     (handler-case
                         (peer-ask state "item/future/request"
                                   (list "threadId" (peer-state-thread-id state)
                                         "turnId" (peer-state-turn-id state)))
                       (error (condition)
                         (setf (peer-state-dispatch-error state) condition)))))
    (signals error (codex-wire-run-turn wire '("do it")))
    (is (search "unsupported app-server request"
                (princ-to-string (peer-state-dispatch-error state))))
    (is (codex-wire-ended-before-terminal-p wire))
    ;; A later operation meets the recorded fatal failure, not a fresh answer.
    (let ((condition (handler-case (codex-wire-start-thread wire "/tmp")
                       (error (condition) condition))))
      (is (search "unsupported app-server request" (princ-to-string condition))))))

(test an-interrupt-carries-the-open-turn-and-a-closed-wire-sends-nothing
  (with-wire (wire state :turn-script
                   (lambda (state)
                     (peer-agent-message state "the answer")
                     (peer-turn-completed state)))
    ;; No turn is open yet, so there is nothing to interrupt.
    (codex-wire-interrupt wire)
    (is (= 0 (peer-state-interrupt-count state)))
    (is (eq :completed (getf (codex-wire-run-turn wire '("do it")) :stop-reason)))
    (codex-wire-interrupt wire)
    (is (job-completion-await (peer-state-interrupt-seen state) 5))
    (is (equal "thread-1" (json-object-field (peer-state-interrupt-params state) "threadId")))
    (is (equal "turn-1" (json-object-field (peer-state-interrupt-params state) "turnId")))
    ;; Interrupting a closed connection spawns nothing at all.
    (codex-wire-close wire)
    (codex-wire-interrupt wire)
    (is (= 1 (peer-state-interrupt-count state)))))

;;; ---------------------------------------------------------------------------
;;; The run lifecycle
;;; ---------------------------------------------------------------------------

(test cancellation-before-the-turn-answer-settles-aborted-without-an-interrupt
  "Cancellation wins locally whatever the child is doing.

The case holds the turn/start answer until it has aborted, so the wire cannot have
committed a turn identity: the run still settles aborted, and no interrupt frame is
sent for a turn the wire never saw opened."
  (with-peer-run (fixture state
                          :turn-script
                          (lambda (state)
                            (job-completion-await (peer-state-release-turn state))))
    (is (job-completion-await (peer-state-turn-started state) 5))
    (abort-signal-abort (run-fixture-signal fixture) "stop")
    (job-completion-settle (peer-state-release-turn state) t)
    (let ((result (await-result (run-fixture-run fixture))))
      (is (eq :aborted (getf result :stop-reason)))
      (is (null (getf result :diagnostic))))
    (is (null (peer-state-interrupted state)))))

(test disposal-releases-the-managed-range-once
  (with-peer-run (fixture state :turn-script
                          (lambda (state)
                            (peer-agent-message state "the answer")
                            (peer-turn-completed state)))
    (let ((run (run-fixture-run fixture)))
      (is (eq :completed (getf (await-result run) :stop-reason)))
      (let ((first (funcall (subagent-run-dispose run))))
        (is (eq first (funcall (subagent-run-dispose run))))
        (is (eq first (funcall (subagent-run-dispose run)))))
      ;; The handle's disposal is memoized, and the wire's close is idempotent too.
      (is (= 1 (peer-state-terminated state)))
      (is (= 1 (peer-state-waits state)))
      (is (= 1 (peer-state-closed state)))
      (is (= 1 (peer-state-joined state))))))
