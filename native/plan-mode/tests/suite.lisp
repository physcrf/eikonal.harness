;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Two fixtures carry this file.  The first mounts the projection seam, the
;;;; prompt registry, the tool registry, and the controller, which is the
;;;; composition every case drives.  The second builds detached sessions and the
;;;; test agents over them, which is what the original's `Session.create' plus a
;;;; cast object literal provided.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The agents here are detached, not store-published
;;;;     The projection registry materializes a cell by folding a session's own
;;;;     log on first read, so a detached session folds the same way a driven one
;;;;     does; the original's harness uses a bare `Session.create' too.
;;;;   The controller is a native service
;;;;     The original loads the Cordis plugin `plan-mode-controller'.  Here
;;;;     MOUNT-PLAN-MODE constructs PLAN-MODE-CONTROLLER from the instances
;;;;     PLAN-MODE-SERVICES resolves with the compat bridge's HOST-SERVICE and
;;;;     mounts it through NATIVE-CONTEXT-PLUGIN, whose `:provide' alist publishes
;;;;     it under the native module's own service key.  Disposing the answered
;;;;     fiber stops the native context, which runs the service's DEACTIVATE and
;;;;     withdraws the pre-step listener, the prompt section, the projection unit,
;;;;     and the exit tool in reverse registration order.

(in-package #:eikonal.harness.native.plan-mode/tests)

(def-suite plan-mode-suite
  :description "The plan-mode controller: the plan projection fold, the get/set selection logic, the boundary flush and narration, the soft layer, the stable exit tool, and HMR disposal.")

(in-suite plan-mode-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so a canonical JSON array
would never match a literal one; EQUALP would, but it is case-insensitive on
strings.  This compares vectors element-wise and conses pairwise, in order, and
falls back to EQUAL for atoms."
  (cond ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (same (aref a index) (aref b index)))))
        ((and (consp a) (consp b))
         (and (= (length a) (length b))
              (loop for left in a
                    for right in b
                    always (same left right))))
        (t (equal a b))))

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun contains (needle haystack)
  "Whether NEEDLE appears in HAYSTACK."
  (and haystack (search needle haystack) t))

(defun field (object key)
  "KEY's value in the wire OBJECT, or NIL when absent."
  (json-object-field object key))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defparameter +test-plan-section+ "Test plan mode instructions."
  "The deployment guidance every case renders.")

(defparameter +plan-config+ (list :section +test-plan-section+)
  "The plugin configuration every case mounts, except the ones that vary it.")

(defun load-plugin (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering the fiber."
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defun mount-system-prompt (ctx)
  "Mount the native prompt registry over CTX and answer its fiber.

The registry is a native service rather than a registered Cordis plugin: the
testkit constructs it and mounts it through the compat adapter, which publishes
it under +SYSTEM-PROMPT-SERVICE-NAME+ — the key every consumer resolves."
  (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx))

(defun mount-projection-seam (ctx)
  "Mount the projection registry and register the turnBoundary fold.

The open-turn signal the selection logic reads comes from that fold, which the
loop contributes upstream and this seam reproduces here."
  (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
  ;; The agent registry owns the turn-boundary unit and registers it itself.
  (load-plugin ctx 'agent-registry))

(defun plan-mode-services (ctx)
  "The service instances the native controller is constructed from.

CTX is the context the registrations land in.  The tool registry, the prompt
registry, and the projection registry are mandatory; the agent registry is
optional, because a bare composition falls back to the projection registry's
deprecated turn-boundary read.  A missing mandatory service is passed as NIL so
the service's own activation refuses it, which is the failure the source
plugin's injection list produced.

HOST-SERVICE asks CTX and falls back to its root, because a preset row activates
in a scope where a root-provided sibling is not visible without an inject
declaration — the same read the tree's hosted rule performs."
  (flet ((service (name)
           (handler-case (eikonal.harness.native.compat:host-service ctx name)
             (error () nil))))
    (list :context ctx
          :tools (service +tool-runtime-service-name+)
          :prompts (service +system-prompt-service-name+)
          :projections (service +session-projections-service-name+)
          :agents (service +agents-service-name+))))

(defun mount-plan-mode (ctx &optional config)
  "Mount the native plan-mode controller over CTX's services.

The controller is constructed from the instances PLAN-MODE-SERVICES reads and
mounted through the compat adapter, whose `:provide' alist publishes it under
+PLAN-MODE-SERVICE-NAME+ — the exact symbol a consumer resolves.  Answers the
plugin's fiber, whose disposal stops the service and withdraws the registrations."
  (load-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (apply #'make-plan-mode-controller
                      (append (plan-mode-services ctx)
                              (list :configuration config))))
         :provide (list (cons :plan-mode-controller +plan-mode-service-name+)))))

(defun setup (&optional (config +plan-config+))
  "Mount the projection seam, the prompt registry, the tool registry, and the
controller on a fresh context, as the original's `setup' does."
  (let ((ctx (make-context)))
    (mount-projection-seam ctx)
    (mount-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (tool-runtime-set-executor (context-get ctx +tool-runtime-service-name+)
                               (make-native-tool-executor))
    (mount-plan-mode ctx config)
    ctx))

(defun plan-mode-of (ctx)
  "The controller service CTX provides, read by the name a consumer would use."
  (eikonal.harness.native.compat:host-service ctx +plan-mode-service-name+))

(defun registry-of (ctx)
  "The tool registry CTX provides."
  (context-get ctx +tool-runtime-service-name+))

;;; ---------------------------------------------------------------------------
;;; Sessions and agents
;;; ---------------------------------------------------------------------------

(defvar *session-counter* 0
  "Makes every session id this run mints distinct.")

(defclass test-agent (agent)
  ()
  (:documentation
   "A live agent over one detached session, with the two members this module
never reads defaulted by the constructor."))

(defmethod agent-inject ((subject test-agent) message)
  "Queue MESSAGE as an appended user message, which is what the original's fake
agent did, so the narration a commit injects lands in the session log."
  (session-append (agent-session subject) :user/message message
                  :surface-op :append))

(defun make-test-session (&optional id)
  "A detached session named ID, or a minted one."
  (let ((id (or id (format nil "plan-~d" (incf *session-counter*)))))
    (session-create id
                    :header (list :version +session-format-version+
                                  :id id :created-at 0 :is-seeded nil))))

(defun agent-with-session (&key id (active nil active-supplied-p))
  "A test agent over a fresh session, with a seeded plan state when ACTIVE is
supplied — the shape a resume produces."
  (let ((session (make-test-session id)))
    (when active-supplied-p
      (session-append session :plan/mode (list :active active)))
    (make-instance 'test-agent :id (session-id session) :session session
                               :inbox nil :ctx nil)))

;;; ---------------------------------------------------------------------------
;;; Boundaries, turns, and headers
;;; ---------------------------------------------------------------------------

(defun boundary (ctx agent &optional (type :pre-step))
  "Dispatch pre-step processing and, for TYPE `:STEP-START', its following step.

The messages the composed decision added beyond the first are appended to the log,
which is what the loop does with them."
  (let* ((dispatch (agent-events ctx agent))
         (message (create-user-message (vector (list :type :text :text "boundary probe"))
                                       (list :kind :user)))
         (signal (make-abort-signal))
         (decision (agent-dispatch-waterfall
                    dispatch 'agent/pre-step
                    (list :messages (vector message) :turn 1 :step 1 :signal signal)
                    (lambda () (list :kind :enter :messages (vector message))))))
    (when (eq (getf decision :kind) :enter)
      (let ((messages (getf decision :messages)))
        (loop for index from 1 below (length messages)
              do (session-append (agent-session agent) :user/message
                                 (aref messages index) :surface-op :append))))
    (when (eq type :step-start)
      (session-append (agent-session agent) :step/start (list :turn 1 :step 1)))))

(defun open-turn (session &optional (turn 0))
  "Open a turn so a selection queues for the boundary flush."
  (session-append session :turn/start (list :turn turn)))

(defun close-turn (session &optional (turn 0))
  "Close the open turn, the between-turns shape where selections commit at once."
  (session-append session :turn/end (list :turn turn :reason (list :kind :completed))))

(defun header (session)
  "Append a minimal `request/header' snapshot, the what-the-model-was-told anchor."
  (session-append session :request/header
                  (list :header (list :config (list :provider "test" :model "test-model"))
                        :reason :initial)))

(defun notice-texts (session)
  "The text of every plan-mode notice in SESSION's log, in order."
  (loop for event across (session-events session 0 nil :decode nil)
        when (and (eq (event-type event) :user/message)
                  (eq (getf (getf (event-data event) :source) :kind) :plan-mode))
          collect (format nil "~{~a~}"
                          (map 'list (lambda (block) (or (getf block :text) ""))
                               (getf (event-data event) :content)))))

(defun plan-mode-event-count (session)
  "How many `plan/mode' events SESSION's log holds."
  (loop for event across (session-events session 0 nil :decode nil)
        count (eq (event-type event) :plan/mode)))

(defun fold-plan-mode (events &optional (end (length events)))
  "Fold the plan projection over the first END of EVENTS and answer its mode."
  (let ((state (funcall (projection-definition-init +plan-projection-definition+)
                        nil nil)))
    (loop for index from 0 below end
          do (setf state (funcall (projection-definition-apply +plan-projection-definition+)
                                  state (aref events index))))
    (getf state :active)))

;;; ---------------------------------------------------------------------------
;;; Tools and assemblies
;;; ---------------------------------------------------------------------------

(defun register-named-tools (ctx names)
  "Register one content-tool fixture per name in NAMES, as the original does.

The name is copied into a fresh binding before the execute closure captures it,
because a `dolist' may reuse its variable for every iteration.  The parameters
are the empty object rather than NIL, because `{}' and `false' are different
things to the schema compiler."
  (dolist (name names)
    (let ((name name))
      (tool-runtime-register
       (registry-of ctx) ctx
       (define-content-tool-fixture
           (list :name name
                 :description (format nil "test tool ~a" name)
                 :parameters +empty-object+
                 :execute (lambda (args exec)
                            (declare (ignore args exec))
                            (vector (list :type :text
                                          :text (format nil "ran ~a" name))))))))))

(defun assemble-for (ctx agent)
  "The assembly an agented request for AGENT produces."
  (system-prompt-assemble (context-get ctx +system-prompt-service-name+) ctx
                          (list :agent agent)))

(defun assembly-tool-names (assembly)
  "The model-facing tool names of ASSEMBLY, in view order."
  (map 'list (lambda (tool) (getf tool :name)) (getf assembly :tools)))

(defun assembly-section-text (assembly name)
  "The text of ASSEMBLY's section NAME, or NIL without one."
  (let ((section (find name (getf assembly :sections)
                       :key (lambda (entry) (getf entry :name)) :test #'equal)))
    (and section (getf section :text))))

(defvar *call-counter* 0
  "Makes every call id this run mints distinct.")

(defun call-tool (ctx name args &key agent signal)
  "Execute NAME through CTX's registry and answer the final result.

An agented call resolves the step's admission first, which is what a model step
would do: since 0.2.1-rc.2 a conditional registration executes only under the set
its step resolved.  An agent-less call passes none, so a conditional tool is
correctly answered as unknown."
  (incf *call-counter*)
  (let* ((registry (registry-of ctx))
         (signal (or signal (make-abort-signal)))
         (tool-set (and agent
                        (tool-runtime-resolve registry
                                              (list :agent agent :signal signal)))))
    (unwind-protect
         (tool-runtime-execute
          registry
          (append (list :call-id (format nil "call-~d" *call-counter*)
                        :name name
                        :arguments args
                        :signal signal)
                  (when agent (list :agent agent))
                  (when tool-set (list :tool-set tool-set))))
      (when tool-set (resolved-tool-set-dispose tool-set)))))

(defun result-text (result)
  "RESULT's text blocks joined, the model-facing content."
  (format nil "~{~a~}"
          (map 'list (lambda (block) (or (getf block :text) ""))
               (getf result :content))))

(defun schema-of (ctx name)
  "The model-facing schema CTX registers under NAME, or NIL."
  (find name (tool-runtime-schemas (registry-of ctx))
        :key (lambda (schema) (getf schema :name)) :test #'equal))

(defun definition-of (ctx name)
  "The registered definition CTX holds under NAME, or NIL."
  (tool-runtime-get (registry-of ctx) name))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests plan-mode-suite "Harness native plan-mode service")
