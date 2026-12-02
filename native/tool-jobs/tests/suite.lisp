;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of the fixtures in `jobs/tool-jobs/tests/tool-jobs.spec.ts'.  One
;;;; fixture carries this file: `SETUP' mounts the composition every case drives —
;;;; the prompt registry, the tool registry, the agent registry, the process-local
;;;; job registry, and then the native job controls through the compat bridge.
;;;; A fake agent is a real EIKONAL.HARNESS.CORE.AGENT:AGENT subclass whose two
;;;; delivery methods record their calls, so a completion notice's destination lane
;;;; is observable; a controllable producer is a JOB-COMPLETION the case settles on
;;;; demand.
;;;;
;;;; Two upstream fixtures have no synchronous counterpart and are stated this
;;;; way here.  `tick()' waited a microtask for a settled producer's continuation;
;;;; a JOB-COMPLETION settles its listeners inside the settling call, so a case
;;;; observes the notice immediately and no tick is written.  And `wait: true'
;;;; blocks, so a case that means a wait to be IN FLIGHT while something else
;;;; settles runs the wait on a helper thread (RUN-ASYNC/AWAIT-ASYNC).

(in-package #:eikonal.harness.native.tool-jobs/tests)

(def-suite tool-jobs-suite
  :description "The model-facing background-job tools: registration, reads, listing, kill, presentation, and completion-notice delivery.")

(in-suite tool-jobs-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun field (object name)
  "NAME's value in the string-keyed wire OBJECT, or NIL when absent."
  (json-object-field object name))

(defun utf8-length (value)
  "VALUE's length in UTF-8 octets, the original's `Buffer.byteLength'."
  (length (sb-ext:string-to-octets value :external-format :utf-8)))

(defun text (result)
  "Every text block RESULT carries, concatenated."
  (with-output-to-string (out)
    (loop for block across (getf result :content)
          when (eq :text (getf block :type))
            do (write-string (or (getf block :text) "") out))))

(defun repeat (unit count)
  "UNIT repeated COUNT times."
  (with-output-to-string (out)
    (dotimes (index count)
      (write-string unit out))))

(defun nl (&rest fragments)
  "FRAGMENTS joined with a newline between each, the way a notice reads."
  (format nil "~{~a~^~%~}" fragments))

;;; ---------------------------------------------------------------------------
;;; Warning sinks
;;; ---------------------------------------------------------------------------
;;; The registry contains a broken completion listener and reports it through the
;;; context logger, so an exporter whose threshold admits WARN is the way a case
;;; observes that containment.

(defvar *warnings* '()
  "Warnings the current test's sink received, newest first.")

(defun %message-text (message)
  "MESSAGE's arguments rendered, which is what the logger would print."
  (apply #'format nil (message-args message)))

(defun capture-logger-warnings (ctx)
  "Route CTX's WARN-level log messages into *WARNINGS*."
  (logger-service-add-exporter
   ctx
   (make-exporter
    :levels (let ((table (make-hash-table :test 'equal)))
              (setf (gethash :default table) +log-warn+)
              table)
    :export-fn (lambda (message) (push (%message-text message) *warnings*)))))

(defun warned-about-p (needle)
  "Whether the current test's sink saw a warning holding NEEDLE."
  (some (lambda (message) (search needle message)) *warnings*))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun mount-local-jobs (ctx &optional config)
  "Mount the native local job registry over CTX, provided under the consumer key.

The fixtures name job ids up front, so `:ID-MODE' defaults to `sequential'.  The
agent registry a live owner is validated against is injected at construction —
the same instance the row's hosted rule reads with HOST-SERVICE — so the service
itself never resolves a sibling through the context.  Answers the adapter's
fiber, whose disposal drains and stops the registry."
  (let* ((config (if (member :id-mode config)
                     config
                     (list* :id-mode "sequential" config)))
         (registry (make-local-job-registry
                    :configuration config
                    :agents (eikonal.harness.native.compat:host-service
                             ctx +agents-service-name+)
                    :warn (lambda (control &rest arguments)
                            (apply #'cordis:logger-warn
                                   (cordis:context-logger ctx) control arguments)))))
    (multiple-value-bind (registry fiber)
        (eikonal.harness.test-support.jobs-testkit:mount-native-jobs ctx registry)
      (declare (ignore registry))
      fiber)))

(defun plug (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load, and answer its fiber."
  (if (eq plugin 'local-job-registry)
      (mount-local-jobs ctx config)
      (let ((fiber (if config
                       (context-plugin ctx plugin config)
                       (context-plugin ctx plugin))))
        (when (eq :failed (fiber-state fiber))
          (cordis:fiber-await fiber))
        fiber)))

(defun job-services (ctx)
  "The service instances the native job controls are constructed from.

CTX is the context the registrations land in: the root for a deployment mount, or
the preset's standing scope for a scoped one.  The job registry, the prompt
registry, and the tool registry are read once here, which is what keeps every
tool body and effect free of a context lookup.

HOST-SERVICE asks CTX and falls back to its root, because a preset row activates
in a scope where a root-provided sibling is not visible without an inject
declaration — the same read the tree's hosted rule performs."
  (flet ((service (name)
           (eikonal.harness.native.compat:host-service ctx name)))
    (list :jobs (service +jobs-service-name+)
          :prompts (service +system-prompt-service-name+)
          :tools (service +tool-runtime-service-name+))))

(defun mount-tool-jobs (ctx &optional config)
  "Mount the native job controls over CTX's services, as the tree's row does.

The bridge constructs the service from the instances JOB-SERVICES reads and
provides nothing to the surrounding tree: the tools register themselves into the
tool registry, and the prompt section into the prompt registry.  Answers the
plugin's fiber, whose disposal stops the service and withdraws the registrations."
  (context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (make-tool-jobs-service
                :context ctx
                :services (job-services ctx)
                :configuration config))
         :provide nil)))

(defun setup (&optional config)
  "Mount the composition every case drives, and answer its handles as a plist.

CONFIG is the tool-jobs deployment configuration; omitted means the service's
activation materializes the schema's own defaults.  The answer carries `:CTX',
`:AGENTS-FIBER', and `:TOOLS-FIBER'; a case disposes the last to unload the job
controls, or the middle to remove the agent registry."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (let ((agents-fiber (plug ctx 'agent-registry)))
      (plug ctx 'local-job-registry)
      (let ((tools-fiber (mount-tool-jobs ctx config)))
        (list :ctx ctx :agents-fiber agents-fiber :tools-fiber tools-fiber)))))

(defun bare-context ()
  "Mount every service the job controls read, but not the controls themselves."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (plug ctx 'agent-registry)
    (plug ctx 'local-job-registry)
    ctx))

(defun jobs-of (ctx)
  "The job registry CTX provides, read by the name a consumer would use."
  (eikonal.harness.native.compat:host-service ctx +jobs-service-name+))

(defun tools-of (ctx)
  "The tool registry CTX provides."
  (context-get ctx +tool-runtime-service-name+))

;;; ---------------------------------------------------------------------------
;;; Fake agents
;;; ---------------------------------------------------------------------------
;;; A fake agent is a real agent whose two delivery methods record their calls, so
;;; the lane a notice takes — injected context versus an opened turn — is what the
;;; case reads.  Its context is a dedicated lifecycle scope, which is what an
;;; owned job's cleanup is attached through.  The default status is `running', the
;;; lane that never wakes, so notice-content cases pin one lane.

(defclass fake-agent (agent)
  ((injects :initform '() :accessor fake-injects)
   (followups :initform '() :accessor fake-followups)
   (inject-throws :initarg :inject-throws :initform nil :reader fake-inject-throws-p))
  (:documentation
   "A live agent that records the messages injected into it and the turns it is
asked to open, and can be told to make its injection fail."))

(defmethod agent-inject ((subject fake-agent) message)
  "Record MESSAGE, or fail, as the case configured."
  (when (fake-inject-throws-p subject)
    (error "unexpected inject bug"))
  (setf (fake-injects subject)
        (append (fake-injects subject) (list (encode-message message))))
  nil)

(defmethod agent-followup ((subject fake-agent) message)
  "Record MESSAGE as an opened-turn request."
  (setf (fake-followups subject) (append (fake-followups subject) (list message)))
  nil)

(defun spawn-fake (ctx raw-id &key inject-throws (status :running))
  "Build one live, running fake agent over a fresh session and its own scope.

Answers (VALUES OWNER FIBER): the fake agent, and the lifecycle scope fiber a case
disposes to drain its owned jobs."
  (let* ((fiber (plug ctx (lambda (inner config)
                            (declare (ignore inner config))
                            nil)))
         (session (session-create raw-id))
         (owner (make-instance 'fake-agent
                               :id raw-id
                               :session session
                               :ctx (fiber-ctx fiber)
                               :inbox (create-inbox-stub)
                               :status status
                               :inject-throws inject-throws)))
    (values owner fiber)))

(defun register-owner (ctx owner)
  "Register OWNER in CTX's agent registry, answering its detach disposer."
  (agent-registry-register (context-get ctx +agents-service-name+) ctx owner))

(defun dispose-agent-scope (fiber)
  "Dispose the owner scope FIBER, as agent disposal does."
  (fiber-dispose fiber))

;;; ---------------------------------------------------------------------------
;;; Controllable producers
;;; ---------------------------------------------------------------------------

(defun producer (&key (kind "bash") (label "sleep 60") owner output-limit-bytes
                      read-output cancel (done nil))
  "A controllable producer start-spec.

Answers a plist `(:SPEC … :COMPLETION … :SETTLE FN :CANCELS FN)'.  DONE, when
supplied, is the completion the producer settles; otherwise a fresh one is
minted.  CANCEL, when supplied, runs after the reason is recorded."
  (let* ((completion (or done (make-job-completion)))
         (cancels '())
         (hooks (list :cancel (lambda (&optional reason)
                                (setf cancels (append cancels (list reason)))
                                (when cancel (funcall cancel reason)))
                      :done completion
                      :read-output read-output))
         (spec (append (list :kind kind :label label)
                       (when owner (list :owner owner))
                       (when output-limit-bytes
                         (list :output-limit-bytes output-limit-bytes))
                       (list :run (lambda () hooks)))))
    (list :spec spec
          :completion completion
          :settle (lambda (outcome) (job-completion-settle completion outcome))
          :cancels (lambda () cancels))))

(defun settle-producer (p outcome)
  "Settle producer P with OUTCOME, recording the terminal job synchronously."
  (funcall (getf p :settle) outcome))

(defun settle-tasks (ctx owner count)
  "Start and settle COUNT owned jobs one at a time, letting each notice land."
  (dotimes (index count)
    (let ((p (producer :owner owner)))
      (job-registry-start (jobs-of ctx) (getf p :spec))
      (settle-producer p (list :status :completed)))))

;;; ---------------------------------------------------------------------------
;;; Executing a tool
;;; ---------------------------------------------------------------------------

(defvar *call-counter* 0
  "Makes every tool call id this run mints distinct.")

(defvar *tool-signal* (make-abort-signal)
  "The one cancellation signal every test call shares.")

(defun call (ctx name args &optional agent)
  "Execute one registered tool NAME with ARGS, optionally under AGENT."
  (tool-runtime-execute
   (tools-of ctx)
   (append (list :signal *tool-signal*
                 :call-id (format nil "call-~d" (incf *call-counter*))
                 :name name
                 :arguments args)
           (when agent (list :agent agent)))))

;;; ---------------------------------------------------------------------------
;;; In-flight waits
;;; ---------------------------------------------------------------------------
;;; A Common Lisp `wait' blocks, so a case that means a wait to be IN FLIGHT while
;;; something else settles runs the wait on a helper thread.

(defun run-async (thunk)
  "Run THUNK on a helper thread, answering a result box the caller joins."
  (let ((box (list :done nil :value nil :error nil)))
    (let ((thread (sb-thread:make-thread
                   (lambda ()
                     (handler-case
                         (setf (getf box :value) (funcall thunk))
                       (error (condition) (setf (getf box :error) condition)))
                     (setf (getf box :done) t)))))
      (values box thread))))

(defun await-async (box thread)
  "Join THREAD and answer the two values RUN-ASYNC's box holds."
  (sb-thread:join-thread thread)
  (values (getf box :value) (getf box :error)))

(defun await-waiter (ctx id)
  "Block until a live wait for job ID is registered on CTX's registry.

A settle that must happen while a wait is IN FLIGHT has to follow the wait's
registration, which is a separate event once the wait runs on a helper thread;
the synchronous port has no `same tick' to order the two."
  (loop repeat 100000
        until (plusp (local-job-registry-wait-resolver-count (jobs-of ctx) id))
        do (sb-thread:thread-yield))
  (assert (plusp (local-job-registry-wait-resolver-count (jobs-of ctx) id))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests tool-jobs-suite "Harness model-facing background-job tools Common Lisp port")
