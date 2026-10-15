;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The driver's subject is one published child and one turn, so the fixtures are
;;;; a production agent loop (the shared test kit mounts it), a scripted adapter
;;;; that answers the model calls, and a parent agent the driver delegates from.
;;;; Nothing here mounts the subagent seam's own provider registry: the driver is
;;;; what a provider calls, so a case calls it directly with the resolved request
;;;; the seam would have built.

(in-package #:dsh.subagent.subagent-in-process-driver/tests)

(def-suite driver-suite
  :description "The in-process one-shot subagent driver: publication, one turn, result settlement, and the structured-output runtime.")

(in-suite driver-suite)

;;; ---------------------------------------------------------------------------
;;; The scripted adapter
;;; ---------------------------------------------------------------------------

(defclass scripted-adapter (llm-adapter)
  ((script :initarg :script :accessor scripted-adapter-script)
   (requests :initform '() :accessor scripted-adapter-requests))
  (:documentation
   "An adapter replaying one written-down script, remembering every call it served.

Each call shifts the next entry, so the nth model call gets the nth reply.  An
entry is a vector of chunks or a function of the request answering one, which is
where a case performs an observation in flight."))

(defmethod adapter-resolve-model ((adapter scripted-adapter) provider model
                                  &optional signal)
  (declare (ignore signal))
  (append (call-next-method)
          (list :reasoning
                (list :efforts (vector (list :id "low" :name "Low")
                                       (list :id "medium" :name "Medium")
                                       (list :id "high" :name "High"))))))

(defmethod adapter-stream ((adapter scripted-adapter) options &key on-chunk)
  (push options (scripted-adapter-requests adapter))
  (let ((entry (pop (scripted-adapter-script adapter))))
    (unless entry
      (error "scripted adapter: script exhausted"))
    (if (functionp entry) (funcall entry options) entry)))

;;; ---------------------------------------------------------------------------
;;; Canned responses
;;; ---------------------------------------------------------------------------

(defun text-response (text)
  "One scripted reply carrying TEXT and finishing on its own."
  (vector (list :type :block-start :index 0 :block-type :text)
          (list :type :text-delta :index 0 :text text)
          (list :type :block-end :index 0
                :block (list :type :text :text text))
          (list :type :usage :usage (list :input-tokens 10 :output-tokens (length text)))
          (list :type :finish :reason (list :kind :stop))))

(defun tool-call-response (call-id name args &optional text)
  "One scripted reply calling NAME with ARGS, after TEXT when given.

The arguments arrive as two deltas and the finish reason is `:TOOL-CALLS' rather
than `:STOP', which is the shape a tool-calling reply has on the wire."
  (let* ((arguments (json-stringify args))
         (index (if text 1 0))
         (split (min 5 (length arguments)))
         (call (list (list :type :block-start :index index :block-type :tool-call)
                     (list :type :tool-call-delta :index index
                           :id call-id :name name
                           :arguments-delta (subseq arguments 0 split))
                     (list :type :tool-call-delta :index index :id call-id
                           :arguments-delta (subseq arguments split))
                     (list :type :block-end :index index
                           :block (list :type :tool-call :id call-id :name name
                                        :arguments arguments))
                     (list :type :usage :usage (list :input-tokens 10 :output-tokens 5))
                     (list :type :finish :reason (list :kind :tool-calls)))))
    (coerce (append (when text
                      (list (list :type :block-start :index 0 :block-type :text)
                            (list :type :text-delta :index 0 :text text)
                            (list :type :block-end :index 0
                                  :block (list :type :text :text text))))
                    call)
            'vector)))

(defun failing-response (message code)
  "One scripted reply that fails the call with CODE."
  (lambda (options)
    (declare (ignore options))
    (error (dsh.llm.llm:make-llm-error message code))))

;;; ---------------------------------------------------------------------------
;;; The harness
;;; ---------------------------------------------------------------------------

(defstruct driver-fixture ctx harness parent adapter)

(defun driver-fixture-for (&key script)
  "A mounted agent loop, a scripted adapter, and one published parent agent."
  (let* ((ctx (cordis:make-context))
         (harness (progn (mount-agent-loop-test-dependencies ctx)
                         (mount-agent-loop-test-harness ctx)))
         (adapter (make-instance 'scripted-adapter :script script)))
    (llm-register-adapter ctx (list "route") adapter)
    (let ((parent (harness-create harness "driver-parent-session"
                                  (list :provider "route" :model "model"))))
      (make-driver-fixture :ctx ctx :harness harness :parent parent :adapter adapter))))

(defun descriptor-for (&optional (provider "spawn"))
  "The descriptor the seam would have resolved for one one-shot run."
  (snapshot-subagent-descriptor (list :mode :one-shot :provider provider)))

(defun request-for (fixture prompt &key signal max-depth seed-present
                                        output-schema persona tool-filter)
  "The resolved one-shot request one case hands to the driver."
  (declare (ignore seed-present))
  (append (list :parent (driver-fixture-parent fixture)
                :prompt (vector (list :type :text :text prompt))
                :descriptor (descriptor-for))
          (when signal (list :signal signal))
          (when max-depth (list :max-depth max-depth))
          (when output-schema (list :output-schema output-schema))
          (when persona (list :persona persona))
          (when tool-filter (list :tool-filter tool-filter))))

(defun run-result (run)
  "The settled result of RUN, or the error it settled with."
  (multiple-value-bind (value error) (job-completion-await (subagent-run-result run))
    (or value error)))

(defun output-text (result)
  "RESULT's output as one string, which is what a case compares."
  (format nil "~{~a~}"
          (loop for block across (subagent-result-output result)
                when (eq (getf block :type) :text) collect (getf block :text))))

(defun child-event-types (run)
  "The child's own event types, oldest first."
  (loop for event across (session-events (agent-session (subagent-run-local-agent run)))
        collect (event-type event)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the suite and report; signals when anything failed."
  (let* ((results (run 'driver-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness in-process subagent driver Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness in-process subagent driver test suite failed."))
    passed))
