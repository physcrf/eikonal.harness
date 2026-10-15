;;;; control.lisp --- the control tools' cases
;;;;
;;;; Port of `tool-subagent-control.spec.ts'.  The subject is a thin adapter, so
;;;; what a case pins is the definition the model sees and the exact call the
;;;; adapter makes: the seam's send and interrupt operations are observed through
;;;; their own function cell, which is where the tool reaches for them, and the
;;;; service itself is a placeholder because nothing else about it is read.

(in-package #:dsh.subagent.tool-subagent-control/tests)

(def-suite control-suite
  :description "The globally named subagent control tools: their model-facing shape and the seam calls they make.")

(in-suite control-suite)

(defstruct control-fixture ctx send-calls interrupt-calls)

(defmacro with-control-fixture ((fixture) &body body)
  "Run BODY with a context carrying a placeholder subagent service and the tool
registry, and with the seam's send and interrupt operations recording their calls.

The two operations are replaced through their function cells for the duration,
which is the boundary the tool itself uses; an unwind-protect puts them back."
  `(let* ((send-original (symbol-function 'dsh.subagent.subagent:subagent-runtime-send-message))
          (interrupt-original (symbol-function 'dsh.subagent.subagent:subagent-runtime-interrupt))
          (,fixture (make-control-fixture :ctx (cordis:make-context))))
     (unwind-protect
          (progn
            (cordis:context-provide (control-fixture-ctx ,fixture) +subagents-service-name+
                                    (list :placeholder t))
            (mount-agent-loop-test-dependencies (control-fixture-ctx ,fixture))
            (setf (symbol-function 'dsh.subagent.subagent:subagent-runtime-send-message)
                  (lambda (runtime sender target content options)
                    (declare (ignore runtime))
                    (push (list sender target content options)
                          (control-fixture-send-calls ,fixture))
                    "message-1")
                  (symbol-function 'dsh.subagent.subagent:subagent-runtime-interrupt)
                  (lambda (runtime target authority)
                    (declare (ignore runtime))
                    (push (list target authority) (control-fixture-interrupt-calls ,fixture))
                    t))
            ,@body)
       (setf (symbol-function 'dsh.subagent.subagent:subagent-runtime-send-message) send-original
             (symbol-function 'dsh.subagent.subagent:subagent-runtime-interrupt) interrupt-original))))

(defun execute-definition (definition arguments exec)
  "Call DEFINITION's body with ARGUMENTS and EXEC, as the registry would."
  (funcall (json-object-field definition "execute") arguments exec))

(defun definition-named (fixture name)
  "The definition the plugin registers under NAME."
  (if (string= name +send-message-tool-name+)
      (send-message-tool-definition (control-fixture-ctx fixture))
      (interrupt-agent-tool-definition (control-fixture-ctx fixture))))

(test the-send-message-definition-is-the-model-facing-shape
  (with-control-fixture (fixture)
    (let ((definition (definition-named fixture +send-message-tool-name+)))
      (is (string= +send-message-tool-name+ (json-object-field definition "name")))
      (is (search "only confirmation that the message was delivered"
                  (json-object-field definition "description")))
      ;; Both parameters are required, and the tool is the adjacent-messaging one.
      (is (is-adjacent-agent-send-message-tool definition))
      ;; The output half is a schema plus a renderer, and the schema is the
      ;; model-facing object the tool answers with.
      (is (string= "object"
                   (json-object-field (json-object-field (json-object-field definition "output")
                                                        "schema")
                                      "type"))))))

(test the-adjacent-messaging-mark-is-on-send-message-only
  (with-control-fixture (fixture)
    (is (is-adjacent-agent-send-message-tool
         (definition-named fixture +send-message-tool-name+)))
    (is (not (is-adjacent-agent-send-message-tool
              (definition-named fixture +interrupt-agent-tool-name+))))))

(test send-message-refuses-a-caller-with-no-agent
  (with-control-fixture (fixture)
    (let ((definition (definition-named fixture +send-message-tool-name+)))
      (signals error
        (execute-definition definition
                            (list "agent_id" "child-1" "message" "hello")
                            (list :agent nil :signal nil)))
      (is (null (control-fixture-send-calls fixture))))))

(test send-message-delivers-the-text-block-and-answers-the-durable-id
  (with-control-fixture (fixture)
    (let* ((definition (definition-named fixture +send-message-tool-name+))
           (sender (list :stub-agent t))
           (signal (list :stub-signal t))
           (answer (execute-definition definition
                                       (list "agent_id" "child-1" "message" "hello there")
                                       (list :agent sender :signal signal)))
           (call (first (control-fixture-send-calls fixture))))
      ;; The seam is called with the exact live sender, the target, one text
      ;; block, and the call's own signal.
      (is (eq sender (first call)))
      (is (string= "child-1" (second call)))
      (is (= 1 (length (third call))) "one content block")
      (is (eq :text (getf (aref (third call) 0) :type)))
      (is (string= "hello there" (getf (aref (third call) 0) :text)))
      (is (eq signal (getf (fourth call) :signal)))
      ;; And the model sees the durable message id the seam answered.
      (is (string= "message-1" (json-object-field answer "messageId"))))))

(test interrupt-agent-refuses-a-caller-with-no-agent
  (with-control-fixture (fixture)
    (let ((definition (definition-named fixture +interrupt-agent-tool-name+)))
      (signals error
        (execute-definition definition (list "agent_id" "child-1")
                            (list :agent nil :signal nil)))
      (is (null (control-fixture-interrupt-calls fixture))))))

(test interrupt-agent-requests-cancellation-under-ancestor-authority
  (with-control-fixture (fixture)
    (let* ((definition (definition-named fixture +interrupt-agent-tool-name+))
           (caller (list :stub-agent t))
           (answer (execute-definition definition (list "agent_id" "child-2")
                                       (list :agent caller :signal nil)))
           (call (first (control-fixture-interrupt-calls fixture))))
      (is (string= "child-2" (first call)))
      ;; The authority states the exact live caller, kind included; the service
      ;; is what authorizes it against the target's lineage.
      (is (eq :ancestor (getf (second call) :kind)))
      (is (eq caller (getf (second call) :agent)))
      (is (eq t (json-object-field answer "accepted"))))))

(test the-plugin-registers-both-tools
  (with-control-fixture (fixture)
    ;; A duplicate name or a reserved name would be refused by the registry, so a
    ;; pair of disposers is what a successful registration answers.
    (let ((registrations (apply-tool-subagent-control (control-fixture-ctx fixture))))
      (is (= 2 (length registrations)))
      (is (every #'functionp registrations)))))

(defun run-tests ()
  "Run the suite and report; signals when anything failed."
  (let* ((results (run 'control-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness subagent control tools Common Lisp port~%" passed)
    (unless passed
      (error "The harness subagent control tools test suite failed."))
    passed))
