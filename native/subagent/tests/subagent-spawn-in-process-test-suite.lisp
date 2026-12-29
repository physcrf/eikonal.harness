;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; A provider's subject is the provider plist it registers and the run its
;;;; starter answers, so the fixtures are the shared agent-loop test kit (a
;;;; production loop and factory), a scripted adapter for the child's one call,
;;;; one published parent agent whose log the backend reads, and the subagent
;;;; runtime the native service registers its provider on.
;;;;
;;;; The module is mounted as a native service
;;;;     The original loads the Cordis plugin `subagent-spawn-in-process'.  Here
;;;;     MOUNT-SPAWN-IN-PROCESS constructs SUBAGENT-SPAWN-IN-PROCESS-SERVICE from
;;;;     the runtime instance the native host's HOST-SERVICE resolves, and
;;;;     provides nothing back to the tree: the service registers its provider
;;;;     into the runtime and withdraws it on disposal.

(in-package #:eikonal.harness.native.subagent-spawn-in-process/tests)

(def-suite spawn-suite
  :description "The in-process spawn subagent backend: its provider contract, its fresh children, its continuable contribution, and its native service lifecycle.")

(in-suite spawn-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun signals-condition (thunk)
  "Call THUNK and answer the condition it signalled, or NIL when it returned."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

;;; ---------------------------------------------------------------------------
;;; The scripted adapter
;;; ---------------------------------------------------------------------------

(defclass scripted-adapter (llm-adapter)
  ((script :initarg :script :accessor scripted-adapter-script)
   (stream-thread :initform nil :accessor scripted-adapter-stream-thread))
  (:documentation "An adapter replaying one written-down script of chunk vectors."))

(defmethod adapter-resolve-model ((adapter scripted-adapter) provider model
                                  &optional signal)
  (declare (ignore signal))
  (append (call-next-method)
          (list :reasoning
                (list :efforts (vector (list :id "low" :name "Low")
                                       (list :id "medium" :name "Medium"))))))

(defmethod adapter-stream ((adapter scripted-adapter) options &key on-chunk)
  (declare (ignore options on-chunk))
  ;; HN1.5.5: the one-shot child drives its turn on its own runner, so this is
  ;; where a test can observe which thread answered the model call.
  (setf (scripted-adapter-stream-thread adapter)
        (eikonal.harness.threads:current-thread))
  (let ((entry (pop (scripted-adapter-script adapter))))
    (unless entry
      (error "scripted adapter: script exhausted"))
    entry))

(defun text-response (text)
  "One scripted reply carrying TEXT and finishing on its own."
  (vector (list :type :block-start :index 0 :block-type :text)
          (list :type :text-delta :index 0 :text text)
          (list :type :block-end :index 0
                :block (list :type :text :text text))
          (list :type :finish :reason (list :kind :stop))))

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defstruct provider-fixture ctx harness parent adapter)

(defun provider-fixture-for (&key script)
  "A mounted agent loop, a scripted adapter, a runtime, and one published parent agent."
  (let* ((ctx (host:make-context))
         (harness (progn (mount-agent-loop-test-dependencies ctx)
                         (mount-agent-loop-test-harness ctx)))
         (adapter (make-instance 'scripted-adapter :script script)))
    ;; The backend's row depends on the subagent runtime; mounting it here is
    ;; what lets the native service's mount resolve the instance it registers on.
    (eikonal.harness.test-support.subagent-testkit:mount-native-subagent-runtime ctx)
    (llm-register-adapter ctx (list "route") adapter)
    (make-provider-fixture
     :ctx ctx :harness harness :adapter adapter
     :parent (harness.create harness "spawn-parent-session"
                             (list :provider "route" :model "model")))))

(defun runtime-of (ctx)
  "The subagent runtime CTX provides, read by the name a consumer would use.

HOST-SERVICE asks CTX and falls back to its root, because a preset row activates
in a scope where a root-provided sibling is not visible without an inject
declaration — the same read the tree's hosted rule performs."
  (host:host-service ctx +subagents-service-name+))

(defun mount-spawn-in-process (ctx &optional config)
  "Mount the native spawn backend over CTX's subagent runtime, as the tree's row does.

The bridge constructs the service from the runtime instance RUNTIME-OF resolves
and provides nothing to the surrounding tree: the service registers its provider
into the runtime itself.  Answers the plugin's fiber, whose disposal stops the
service and withdraws the registration."
  (host:context-mount-bundle ctx (list (make-subagent-spawn-in-process-service
                :runtime (runtime-of ctx)
                :configuration
                (make-subagent-spawn-in-process-config config)))
        :provide nil))

(defun seed-turn (parent &key (turn 1) (kind :completed))
  "Author one turn on PARENT's live session, completed by default.

The provider backends read a parent's log rather than its behaviour, so a case
that is about the seed writes the log it wants instead of driving a model."
  (let ((session (agent-session parent)))
    (eikonal.harness.native.session:session-append session :turn/start (list :turn turn))
    (eikonal.harness.native.session:session-append session :turn/end
                                     (list :turn turn :reason (list :kind kind)))))

(defun request-for (fixture &optional prompt)
  "The resolved one-shot request the seam would hand the provider."
  (list :parent (provider-fixture-parent fixture)
        :prompt (vector (list :type :text :text (or prompt "go")))
        :signal (eikonal.harness.util.timeout:make-abort-signal)
        ;; The seam hands a start its composed services; the request is what the
        ;; one-shot driver reads them from now that no body looks them up.
        :services (eikonal.harness.test-support.subagent-testkit:collect-subagent-services
                   (provider-fixture-ctx fixture))
        :descriptor (eikonal.harness.native.subagent:snapshot-subagent-descriptor
                     (list :mode :one-shot :provider "spawn"))))

(defun child-of (run)
  "RUN's local child agent."
  (eikonal.harness.native.subagent:subagent-run-local-agent run))

(defun run-result (run)
  "RUN's settled result, or the error it settled with."
  (multiple-value-bind (value error)
      (job-completion-await (eikonal.harness.native.subagent:subagent-run-result run))
    (or value error)))

(eikonal.harness.util.test-support:define-test-runner
    run-tests spawn-suite "Harness in-process spawn subagent backend Common Lisp port")
