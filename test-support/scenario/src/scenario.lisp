;;;; scenario.lisp --- executable, deterministic end-to-end turns (RH2.2).
;;;;
;;;; A scenario is one plist:
;;;;
;;;;   (:id :transient-retry
;;;;    :description "a transient tool failure is retried by the turn policy"
;;;;    :tags (:deterministic :recovery)
;;;;    :requires ()                       ; e.g. (:requires-bwrap)
;;;;    :tools ((:name "flaky" :reply "recovered"
;;;;             :fail-times 1 :error-code "TIMEOUT"))
;;;;    :script ((:tool-call "c1" "flaky" ())
;;;;             (:text "done"))
;;;;    :recovery :retry-transient         ; or :fail-fast (default)
;;;;    :max-steps 4
;;;;    :expect ((:turn-status :completed)
;;;;             (:tool-calls 1)
;;;;             (:tool-result-error "c1" nil)
;;;;             (:answer-contains "done")))
;;;;
;;;; Each scenario gets its own host context, tool runtime, agent loop, session,
;;;; and scripted adapter.  The assertions read the durable session events and the
;;;; turn result, never "some event exists" alone.

(in-package #:eikonal.harness.test-support.scenario)

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defvar *scenarios* (make-hash-table :test #'eq)
  "Registered scenarios by id, in definition order.")

(defvar *scenario-order* '()
  "Ids in definition order, so a run is reproducible.")

(defun register-scenario (definition)
  "Register DEFINITION (a plist).  Re-registering an id replaces it in place."
  (let ((id (getf definition :id)))
    (unless id
      (error "a scenario needs an :ID: ~s" definition))
    (unless (gethash id *scenarios*)
      (push id *scenario-order*))
    (setf (gethash id *scenarios*) definition)
    id))

(defmacro define-scenario (id &body options)
  "Register a scenario named ID.

OPTIONS is the plist keys of a scenario definition, written literally; the value
forms are quoted, so a scenario stays data a reader can diff."
  (unless (symbolp id)
    (error "DEFINE-SCENARIO ~s: ID must be a symbol" id))
  `(register-scenario
    (list :id ,id
          ,@(loop for (key value) on options by #'cddr
                  append (list key (list 'quote value))))))

(defun scenarios ()
  "Registered scenario definitions, in definition order."
  (loop for id in (reverse *scenario-order*)
        collect (gethash id *scenarios*)))

(defun clear-scenarios ()
  (clrhash *scenarios*)
  (setf *scenario-order* '())
  nil)

;;; ---------------------------------------------------------------------------
;;; The scripted adapter
;;; ---------------------------------------------------------------------------

(defclass scenario-adapter (eikonal.harness.native.llm:llm-adapter)
  ((script :initarg :script :accessor scenario-adapter-script))
  (:documentation "Replay one written-down script of chunk vectors per model call."))

(defmethod eikonal.harness.native.llm:adapter-stream
    ((adapter scenario-adapter) options &key on-chunk)
  (declare (ignore options on-chunk))
  (let ((entry (pop (scenario-adapter-script adapter))))
    (unless entry
      (error "scenario adapter: script exhausted"))
    entry))

(defun text-chunks (text)
  (vector (list :type :block-start :index 0 :block-type :text)
          (list :type :text-delta :index 0 :text text)
          (list :type :block-end :index 0
                :block (list :type :text :text text))
          (list :type :usage :usage (list :input-tokens 10
                                          :output-tokens (length text)))
          (list :type :finish :reason (list :kind :stop))))

(defun tool-call-chunks (call-id name arguments &optional text)
  "One answer calling NAME, optionally after streaming TEXT first."
  (let* ((json (eikonal.harness.util.json:json-stringify arguments))
         (split (min 5 (length json)))
         (index (if text 1 0)))
    (coerce (append (when text
                      (list (list :type :block-start :index 0 :block-type :text)
                            (list :type :text-delta :index 0 :text text)
                            (list :type :block-end :index 0
                                  :block (list :type :text :text text))))
                    (list (list :type :block-start :index index
                                :block-type :tool-call)
                          (list :type :tool-call-delta :index index
                                :id call-id :name name
                                :arguments-delta (subseq json 0 split))
                          (list :type :tool-call-delta :index index
                                :id call-id :name name
                                :arguments-delta (subseq json split))
                          (list :type :block-end :index index
                                :block (list :type :tool-call :id call-id
                                             :name name :arguments json))
                          (list :type :usage :usage (list :input-tokens 10
                                                          :output-tokens 5))
                          (list :type :finish
                                :reason (list :kind :tool-calls))))
            'vector)))

(defun tool-calls-chunks (calls)
  "One assistant answer carrying several tool calls, one block each."
  (let ((chunks '()))
    (loop for (call-id name arguments) in calls
          for index from 0
          do (let* ((json (eikonal.harness.util.json:json-stringify
                           (or arguments eikonal.harness.util.json:+empty-object+)))
                    (split (min 5 (length json))))
               (setf chunks
                     (nconc chunks
                            (list (list :type :block-start :index index
                                        :block-type :tool-call)
                                  (list :type :tool-call-delta :index index
                                        :id call-id :name name
                                        :arguments-delta (subseq json 0 split))
                                  (list :type :tool-call-delta :index index
                                        :id call-id :name name
                                        :arguments-delta (subseq json split))
                                  (list :type :block-end :index index
                                        :block (list :type :tool-call :id call-id
                                                     :name name :arguments json)))))))
    (coerce (append chunks
                    (list (list :type :usage :usage (list :input-tokens 10
                                                          :output-tokens 5))
                          (list :type :finish :reason (list :kind :tool-calls))))
            'vector)))

(defun error-chunks (message code)
  "A scripted provider failure: the runtime normalizes the signalled error."
  (lambda (options)
    (declare (ignore options))
    (error (eikonal.harness.native.llm:make-llm-error message code))))

(defun script-entry (form agent)
  "Turn one scenario script form into a chunk vector (or a signalling lambda).

`:CANCEL' needs the agent, so the caller passes it: the entry cancels from inside
the stream frame, which is the same window a user's Esc lands in."
  (ecase (first form)
    (:text (text-chunks (second form)))
    (:tool-call (tool-call-chunks (second form) (third form)
                                  (or (fourth form)
                                      eikonal.harness.util.json:+empty-object+)
                                  (fifth form)))
    (:tool-calls (tool-calls-chunks (rest form)))
    (:error (error-chunks (second form) (third form)))))

;;; ---------------------------------------------------------------------------
;;; The tools
;;; ---------------------------------------------------------------------------

(defun register-scenario-tool (runtime ctx spec agent-box)
  "Register one tool from SPEC; its body follows the declared failure budget.

AGENT-BOX is filled once the agent exists; a tool with `:CANCEL T' uncancels the
turn from inside its body, the same window a user's Esc reaches during execution."
  (let* ((name (getf spec :name))
         (reply (or (getf spec :reply) (format nil "ran:~a" name)))
         (fail-times (or (getf spec :fail-times) 0))
         (code (or (getf spec :error-code) "SERVICE_UNAVAILABLE"))
         (cancel (getf spec :cancel))
         (attempt 0))
    (eikonal.harness.native.tools:tool-runtime-register
     runtime ctx
     (eikonal.harness.native.tools:define-content-tool-fixture
      (list :name name
            :description (or (getf spec :description) (format nil "scenario tool ~a" name))
            :parameters eikonal.harness.util.json:+empty-object+
            :execute (lambda (args exec)
                       (declare (ignore args exec))
                       (incf attempt)
                       (when cancel
                         (eikonal.harness.native.agent:agent-cancel
                          (aref agent-box 0) '(:kind :user)))
                       (cond ((<= attempt fail-times)
                              (error (eikonal.harness.native.llm:make-llm-error
                                      "scenario-injected failure" code)))
                             (t (vector (list :type :text :text reply))))))))))

;;; ---------------------------------------------------------------------------
;;; Running one scenario
;;; ---------------------------------------------------------------------------

(defclass scenario-approval-retry-policy
    (eikonal.harness.native.tools:retry-transient-policy)
  ()
  (:documentation
   "Retry a transient tool failure AND re-ask when the approval channel is
:unavailable.  The re-ask is the host's chance to route the question to a human
after the channel said nobody was there."))

(defmethod eikonal.harness.native.tools:decide-approval-recovery
    ((policy scenario-approval-retry-policy) condition)
  (when (eq (eikonal.harness.native.tools:tool-approval-refused-outcome condition)
            :unavailable)
    :retry))

(defun %recovery-policy (scenario)
  (ecase (or (getf scenario :recovery) :fail-fast)
    (:fail-fast (make-instance 'eikonal.harness.native.tools:fail-fast-policy))
    (:retry-transient
     (make-instance 'eikonal.harness.native.tools:retry-transient-policy))
    (:retry-approval
     (make-instance 'scenario-approval-retry-policy))))

(defvar *bwrap-ok-p* nil
  "Whether this process can run a bwrap sandbox, set by the caller.

A `bwrap --version' probe is not enough: the usual failure is that bwrap is
installed but cannot create a namespace (RH2 §1.2), and that only shows up when
the sandbox actually runs.  The scenario runner therefore takes the answer from
the environment (`HARNESS_BWRAP_OK=1') and skips `:REQUIRES-BWRAP' otherwise; a
skipped scenario is reported as SKIP, never FAIL (RH2.2 acceptance).")

(defun %requires-unsatisfied (scenario)
  "The first unsatisfied :REQUIRES tag, or NIL."
  (loop for tag in (getf scenario :requires)
        when (and (eq tag :requires-bwrap) (not *bwrap-ok-p*))
          return tag))

(defun %run-turn (scenario ctx harness agent)
  (let ((script (mapcar (lambda (form) (script-entry form agent))
                        (getf scenario :script))))
    (eikonal.harness.native.llm:llm-register-adapter
     ctx (list "scenario")
     (make-instance 'scenario-adapter :script script)))
  (eikonal.harness.boot.turn:run-turn
   agent (or (getf scenario :prompt) "go")
   :max-steps (getf scenario :max-steps)
   :max-tokens (getf scenario :max-tokens)
   :max-cost (getf scenario :max-cost)
   :budget-continue-limit (getf scenario :budget-continue-limit)
   :recovery-policy (%recovery-policy scenario)))

(defun %session-events (session)
  (eikonal.harness.native.session:session-events session 0 nil :decode t))

(defun %last-turn-end (events)
  (loop for index from (1- (length events)) downto 0
        for event = (aref events index)
        when (eq (eikonal.harness.native.session:event-type event) :turn/end)
          return (eikonal.harness.native.session:event-data event)))

(defun %tool-result-error (events call-id)
  "The failure identity of CALL-ID's tool result, or NIL when it succeeded.

The call id lives on the result MESSAGE, not on the event's top level; the
failure is either the structured :ERROR or the message's :IS-ERROR flag."
  (let ((event (loop for event across events
                     when (and (eq (eikonal.harness.native.session:event-type event)
                                   :tool/result)
                               (equal call-id
                                      (getf (getf (eikonal.harness.native.session:event-data
                                                   event)
                                                  :message)
                                            :tool-call-id)))
                       return event)))
    (when event
      (let* ((data (eikonal.harness.native.session:event-data event))
             (message (getf data :message)))
        (or (getf data :error)
            (and (getf message :is-error) :error))))))

(defun %check (scenario events end session check)
  "Evaluate one assertion form against the turn, answering (VALUES OK MESSAGE)."
  (ecase (first check)
    (:turn-status
     (let ((actual (getf (getf end :reason) :kind)))
       (values (eq actual (second check))
               (format nil "turn ~a, expected ~a" actual (second check)))))
    (:tool-calls
     (let ((actual (count :tool/call
                          events
                          :key #'eikonal.harness.native.session:event-type)))
       (values (= actual (second check))
               (format nil "~d tool/call, expected ~d" actual (second check)))))
    (:tool-result-error
     (let* ((call-id (second check))
            (expected (third check))
            (error (%tool-result-error events call-id)))
       (values (ecase expected
                 ((nil) (null error))
                 ((t) (not (null error))))
               (format nil "call ~a error=~s, expected ~s" call-id error expected))))
    (:tool-result-contains
     (let* ((call-id (second check))
            (expected (third check))
            (event (loop for event across events
                         when (and (eq (eikonal.harness.native.session:event-type event)
                                       :tool/result)
                                   (equal call-id
                                          (getf (getf (eikonal.harness.native.session:event-data
                                                       event)
                                                      :message)
                                                :tool-call-id)))
                           return event))
            (message (and event
                          (getf (eikonal.harness.native.session:event-data event)
                                :message)))
            (text (and message
                       (with-output-to-string (out)
                         (loop for block across (eikonal.harness.native.llm:message-content
                                                 message)
                               when (eq (eikonal.harness.native.llm:content-block-type
                                        block)
                                        :text)
                                 do (write-string
                                     (eikonal.harness.native.llm:content-block-text
                                      block)
                                     out))))))
       (values (and text (search expected text))
               (format nil "call ~a text ~s" call-id text))))
    (:tool-result-code
     (let* ((call-id (second check))
            (expected (third check))
            (error (%tool-result-error events call-id))
            (code (getf error :code)))
       (values (equal code expected)
               (format nil "call ~a code=~s, expected ~s" call-id code expected))))
    (:file-exists
     (let* ((path *fs-root*)
            (target (and path (merge-pathnames (second check) path)))
            (exists (and target (probe-file target))))
       (values (eq (not (null exists)) (not (null (third check))))
               (format nil "~a exists=~s" (second check) (not (null exists))))))
    (:file-content
     (let* ((path *fs-root*)
            (target (and path (merge-pathnames (second check) path)))
            (content (and target (probe-file target)
                          (uiop:read-file-string target))))
       (values (equal content (third check))
               (format nil "~a content=~s" (second check) content))))
    (:event-count
     (let ((actual (count (second check)
                          events
                          :key #'eikonal.harness.native.session:event-type)))
       (values (= actual (third check))
               (format nil "~d ~a, expected ~d"
                       actual (second check) (third check)))))
    (:closed-turn
     (let* ((types (map 'list #'eikonal.harness.native.session:event-type events))
            (last-type (car (last types)))
            (starts (count :step/start types))
            (ends (count :step/end types)))
       (values (and (eq last-type :turn/end) (= starts ends))
               (format nil "last=~a steps=~d/~d" last-type starts ends))))
    (:answer-contains
     (let ((answer (eikonal.harness.boot.turn:session-answer session)))
       (values (search (second check) answer)
               (format nil "answer ~s" answer))))))

(defun %run-assertions (scenario events end session checks)
  (loop for check in checks
        collect (multiple-value-bind (ok message)
                    (%check scenario events end session check)
                  (list :check (first check) :ok (and ok t) :detail message))))

(defun %mount-subagent (ctx)
  "Mount the subagent runtime, the in-process spawn provider, and the delegation
tool, so a scenario can delegate one turn to a child agent.

The delegation tool's configuration must name the provider (`spawn') and state
whether background runs are allowed; without a provider the service activates but
registers no tool, which is a silent no-op this helper avoids."
  (multiple-value-bind (runtime runtime-fiber)
      (eikonal.harness.test-support.subagent-testkit:mount-native-subagent-runtime ctx)
    (declare (ignore runtime))
    (eikonal.harness.native.host:fiber-await runtime-fiber))
  (let ((subagents (eikonal.harness.native.host:host-service
                    ctx eikonal.harness.native.subagent:+subagents-service-name+)))
    (eikonal.harness.native.host:fiber-await
     (eikonal.harness.native.host:context-mount-bundle
      ctx
      (list (eikonal.harness.native.subagent-spawn-in-process:make-subagent-spawn-in-process-service
             :runtime subagents
             :configuration
             (eikonal.harness.native.subagent-spawn-in-process:make-subagent-spawn-in-process-config
              nil)))
      :provide nil)))
  (multiple-value-bind (service fiber)
      (eikonal.harness.test-support.subagent-testkit:mount-native-tool-subagent
       ctx :configuration (list :provider "spawn" :enable-run-in-background nil))
    (declare (ignore service))
    (eikonal.harness.native.host:fiber-await fiber))
  ;; The sequential workflow tool is the delegation family's linear sibling;
  ;; mount it beside the delegation tool so a scenario can exercise it end to end.
  (let ((tools (eikonal.harness.native.host:context-get
                ctx eikonal.harness.native.tools:+tool-runtime-service-name+))
        (subagents (eikonal.harness.native.host:host-service
                    ctx eikonal.harness.native.subagent:+subagents-service-name+)))
    (eikonal.harness.native.host:fiber-await
     (eikonal.harness.native.host:context-mount-bundle
      ctx
      (list (make-instance
             'eikonal.harness.native.tool-workflow-sequential:tool-workflow-sequential-service
             :context ctx :tools tools :subagents subagents
             :configuration
             (eikonal.harness.native.tool-workflow-sequential:make-tool-workflow-sequential-config
              nil)))
      :provide nil))))

(defun %mount-goal (ctx)
  "Mount the goal service and its three model-facing tools for SCENARIO.

The goal tools' five services are constructor arguments; the registries come from
the tree the scenario already mounted."
  (let* ((goal (eikonal.harness.test-support.goal-testkit:mount-native-goal ctx))
         (projections (eikonal.harness.native.host:context-get
                       ctx
                       eikonal.harness.native.session-projection:+session-projections-service-name+))
         (agents (eikonal.harness.native.host:context-get
                  ctx eikonal.harness.native.agent:+agents-service-name+))
         (prompts (eikonal.harness.native.host:host-service
                   ctx eikonal.harness.native.system-prompt:+system-prompt-service-name+))
         (runtime (eikonal.harness.native.host:context-get
                   ctx eikonal.harness.native.tools:+tool-runtime-service-name+)))
    (eikonal.harness.native.tool-goal:register-tool-goal
     ctx (list :agents agents :goal goal :projections projections
               :prompts prompts :tools runtime)
     '())))

(defvar *fs-root* nil
  "The scratch workspace of the scenario currently running, or NIL.")

(defun %mount-fs (ctx scenario)
  "Mount the native filesystem stack for SCENARIO's `:FS' spec.

The scratch workspace under the system temporary directory is the sandbox root;
the policy mode comes from `:FS :MODE' (default `:READ-ONLY').  The real
`read'/`write'/`edit' tools are registered through tool-bundle, so a denied write
is the same code path a user hits, not a stub."
  (let* ((spec (getf scenario :fs))
         (mode (or (getf spec :mode) :read-only))
         (root (namestring
                (ensure-directories-exist
                 (merge-pathnames (format nil "eikonal-scenario-~a-~a/"
                                          (getf scenario :id) (random 1000000))
                                  (uiop:temporary-directory)))))
         (local (eikonal.harness.native.fs-local:make-local-file-system
                 :name :scenario-fs-local
                 :configuration
                 (eikonal.harness.native.fs-local:make-local-file-system-config
                  (list :cwd root))))
         (policy (eikonal.harness.test-support.sandbox-policy-testkit:mount-native-sandbox-policy
                  ctx (list :mode mode :workspace-root root)))
         (sandboxed (eikonal.harness.native.fs-sandbox:make-sandboxed-file-system
                     :base local :policy policy
                     :configuration
                     (eikonal.harness.native.fs-local:make-local-file-system-config
                      (list :cwd root)))))
    (eikonal.harness.test-support.fs-testkit:mount-native-fs ctx sandboxed)
    (let* ((fs (eikonal.harness.native.host:host-service
                ctx eikonal.harness.native.fs:+fs-service-name+))
           (wd (eikonal.harness.native.working-directory:make-working-directory-service
                :context ctx :filesystem fs
                :projections
                (eikonal.harness.native.host:host-service
                 ctx eikonal.harness.native.session-projection:+session-projections-service-name+)
                :prompts
                (eikonal.harness.native.host:host-service
                 ctx eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                :warn (lambda (&rest arguments)
                        (declare (ignore arguments))
                        nil)
                :configuration
                (eikonal.harness.native.working-directory:make-working-directory-config
                 nil))))
      (eikonal.harness.native.host:context-mount-bundle
       ctx (list wd)
       :provide (list (cons :working-directory-service
                            eikonal.harness.native.working-directory:+working-directory-service-name+)))
      (eikonal.harness.native.tool-fs:register-tool-fs
       ctx (list :tools (eikonal.harness.native.host:context-get
                         ctx eikonal.harness.native.tools:+tool-runtime-service-name+)
                 :prompts
                 (eikonal.harness.native.host:host-service
                  ctx eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                 :fs fs
                 :working-directory
                 (eikonal.harness.native.host:host-service
                  ctx eikonal.harness.native.working-directory:+working-directory-service-name+)
                 :sandbox-policy policy)
       (eikonal.harness.native.tool-fs:make-tool-fs-config '())))
    (setf *fs-root* root)
    root))

(defun %mount (scenario)
  "Mount a fresh in-process tree for SCENARIO; answer (VALUES CTX HARNESS AGENT).

When a tool declares `:REQUIRES-APPROVAL T', the tool runtime gets an approval
service whose answers come from `:APPROVAL-OUTCOMES' (consumed per ask, default
:unavailable so an unscripted ask fails closed), and a pre-execute listener asks
before those tools run."
  (let* ((ctx (eikonal.harness.native.host:make-context))
         (approval-needed (some (lambda (spec) (getf spec :requires-approval))
                                (getf scenario :tools)))
         (approval nil))
    (eikonal.harness.test-support.llm-testkit:mount-native-llm ctx)
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt
     ctx :configuration '())
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    (when approval-needed
      (let* ((projections
               (eikonal.harness.native.host:context-get
                ctx
                eikonal.harness.native.session-projection:+session-projections-service-name+))
             (service
               (eikonal.harness.native.user-approval:make-approval-service
                :context ctx :projections projections
                :configuration
                (eikonal.harness.native.user-approval:make-approval-config nil)))
             (outcomes (copy-list (getf scenario :approval-outcomes))))
        (setf approval service)
        (eikonal.harness.native.host:context-mount-bundle
         ctx (list service)
         :provide (list (cons (eikonal.harness.native.service:service-name service)
                              eikonal.harness.native.user-approval:+approval-service-name+)))
        (eikonal.harness.native.host:context-on
         ctx 'approval/request
         (lambda (request next)
           (declare (ignore request next))
           (or (pop outcomes) :unavailable)))
        (eikonal.harness.native.host:context-on
         ctx 'tools/pre-execute
         (lambda (exec next)
           (declare (ignore exec next))
           (list :kind :ask :reason "scenario approval")))))
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime
     ctx :configuration '() :approval approval)
    (eikonal.harness.test-support.agent-loop-testkit:mount-native-executor ctx)
    (when (getf scenario :goal)
      (%mount-goal ctx))
    (when (getf scenario :subagent)
      (%mount-subagent ctx))
    (when (getf scenario :fs)
      (%mount-fs ctx scenario))
    (let ((harness (eikonal.harness.test-support.agent-loop-testkit:mount-agent-loop-test-harness
                    ctx))
          (runtime (eikonal.harness.native.host:context-get
                    ctx eikonal.harness.native.tools:+tool-runtime-service-name+))
          (agent-box (make-array 1 :initial-element nil)))
      (dolist (spec (getf scenario :tools))
        (register-scenario-tool runtime ctx spec agent-box))
      (let ((agent (eikonal.harness.test-support.agent-loop-testkit:harness.create
                    harness
                    (format nil "scenario-~a-~a"
                            (getf scenario :id) (random 1000000))
                    (list :provider "scenario" :model "scenario"))))
        (setf (aref agent-box 0) agent)
        (values ctx harness agent)))))

(defun %remove-fs-root ()
  (when *fs-root*
    (handler-case (progn (uiop:delete-directory-tree
       (uiop:ensure-directory-pathname (uiop:parse-native-namestring *fs-root*))
       :validate t :if-does-not-exist :ignore))
      (error (condition)
        (declare (ignore condition))
        nil))
    (setf *fs-root* nil)))

(defun run-scenario (scenario)
  "Run SCENARIO and answer a result plist (:id :status :checks)."
  (let ((*fs-root* nil)
        (requirement (%requires-unsatisfied scenario)))
    (unwind-protect
         (if requirement
             (list :id (getf scenario :id) :status :skip
                   :checks (list (list :check requirement :ok :skip
                                       :detail "requirement")))
             (handler-case
                 (multiple-value-bind (ctx harness agent) (%mount scenario)
                   (declare (ignore harness))
                   (let (events end session)
                     (multiple-value-bind (s e metrics)
                         (%run-turn scenario ctx harness agent)
                       (declare (ignore metrics))
                       (setf session s end e events (%session-events s)))
                     (let ((checks (%run-assertions
                                    scenario events end session
                                    (getf scenario :expect))))
                       (list :id (getf scenario :id)
                             :status (if (every (lambda (check)
                                                  (getf check :ok))
                                                checks)
                                         :pass :fail)
                             :checks checks))))
               (error (condition)
                 (list :id (getf scenario :id) :status :fail
                       :checks (list (list :check :no-error :ok nil
                                           :detail (princ-to-string condition)))))))
      (%remove-fs-root))))

(defun run-scenarios (&optional (scenarios (scenarios)))
  "Run every registered scenario and answer the summary plist."
  (let ((results (mapcar #'run-scenario scenarios)))
    (dolist (result results)
      (format t "~&SCENARIO ~a ~a~%" (getf result :id)
              (string-upcase (symbol-name (getf result :status))))
      (dolist (check (getf result :checks))
        (format t "  ~:[FAIL~;  ok~] ~a~:[~%~;~]~@[ (~a)~]~%"
                (getf check :ok) (getf check :check)
                (eq (getf check :ok) :skip) (getf check :detail))))
    (let ((run (length results))
          (passed (count :pass results :key (lambda (r) (getf r :status))))
          (failed (count :fail results :key (lambda (r) (getf r :status))))
          (skipped (count :skip results :key (lambda (r) (getf r :status)))))
      (format t "~&SCENARIO run=~d passed=~d failed=~d skipped=~d~%"
              run passed failed skipped)
      (list :run run :passed passed :failed failed :skipped skipped))))

(defun run-scenario-files (paths)
  "Load scenario definitions from PATHS and run them.

A `*.lisp' file is LOADed, so it may use DEFINE-SCENARIO; a `*.sexp' file holds
one or more scenario plists written with READ.  Both are data-as-code: the .sexp
form keeps a scenario diffable without loading code, and the .lisp form lets a
scenario reuse the assertion vocabulary."
  (clear-scenarios)
  (dolist (path paths)
    (if (equal (pathname-type path) "lisp")
        (load path)
        (with-open-file (stream path :direction :input)
          (loop for form = (read stream nil :eof)
                until (eq form :eof)
                do (register-scenario form)))))
  (run-scenarios))
