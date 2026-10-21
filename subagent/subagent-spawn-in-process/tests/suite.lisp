;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; A provider's subject is the provider plist it registers and the run its
;;;; starter answers, so the fixtures are the shared agent-loop test kit (a
;;;; production loop and factory), a scripted adapter for the child's one call,
;;;; and one published parent agent whose log the backend reads.

(in-package #:eikonal.harness.subagent.subagent-spawn-in-process/tests)

(def-suite spawn-suite
  :description "The in-process spawn subagent backend: its provider contract, its fresh children, and its continuable contribution.")

(in-suite spawn-suite)

(defclass scripted-adapter (llm-adapter)
  ((script :initarg :script :accessor scripted-adapter-script))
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

(defstruct provider-fixture ctx harness parent adapter)

(defun provider-fixture-for (&key script)
  "A mounted agent loop, a scripted adapter, and one published parent agent."
  (let* ((ctx (cordis:make-context))
         (harness (progn (mount-agent-loop-test-dependencies ctx)
                         (mount-agent-loop-test-harness ctx)))
         (adapter (make-instance 'scripted-adapter :script script)))
    (llm-register-adapter ctx (list "route") adapter)
    (make-provider-fixture
     :ctx ctx :harness harness :adapter adapter
     :parent (harness.create harness "spawn-parent-session"
                             (list :provider "route" :model "model")))))

(defun seed-turn (parent &key (turn 1) (kind :completed))
  "Author one turn on PARENT's live session, completed by default.

The provider backends read a parent's log rather than its behaviour, so a case
that is about the seed writes the log it wants instead of driving a model."
  (let ((session (agent-session parent)))
    (eikonal.harness.core.session:session-append session :turn/start (list :turn turn))
    (eikonal.harness.core.session:session-append session :turn/end
                                     (list :turn turn :reason (list :kind kind)))))

(defun request-for (fixture &optional prompt)
  "The resolved one-shot request the seam would hand the provider."
  (list :parent (provider-fixture-parent fixture)
        :prompt (vector (list :type :text :text (or prompt "go")))
        :descriptor (eikonal.harness.subagent.subagent:snapshot-subagent-descriptor
                     (list :mode :one-shot :provider "spawn"))))

(defun child-of (run)
  "RUN's local child agent."
  (eikonal.harness.subagent.subagent:subagent-run-local-agent run))

(defun run-result (run)
  "RUN's settled result, or the error it settled with."
  (multiple-value-bind (value error)
      (job-completion-await (eikonal.harness.subagent.subagent:subagent-run-result run))
    (or value error)))

(defun run-tests ()
  "Run the suite and report; signals when anything failed."
  (let* ((results (run 'spawn-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness in-process spawn subagent backend Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness in-process spawn subagent backend test suite failed."))
    passed))
