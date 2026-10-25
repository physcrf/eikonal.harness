;;;; main.lisp --- the model-facing tool over a mounted engine

(in-package #:eikonal.harness.workflow.tool-workflow/tests)

(in-suite tool-workflow-suite)

(defparameter +plan+
  (list "steps" (vector (list "agent" (list "prompt" "look at a.txt"))
                        (list "phase" "verify")
                        (list "parallel" (vector (list "prompt" "one") (list "prompt" "two")))))
  "A plan exercising an agent, a phase, and a parallel step.")

(defparameter +meta+
  (list "name" "audit" "description" "audit the tree")
  "A meta block for the fixture.")

(defun mount-tool (&key (runner nil))
  "Mount the prompt registry, the tool registry, the plan engine, and the tool.

Answers `(VALUES CTX TOOLS)`; RUNNER, when given, replaces the engine's child runner."
  (let ((ctx (cordis:make-context)))
    (cordis:context-plugin ctx 'eikonal.harness.core.system-prompt:system-prompt)
    (cordis:context-plugin ctx 'eikonal.harness.core.tools:tool-runtime)
    (cordis:context-plugin ctx 'eikonal.harness.workflow.workflow-ptc:workflow-ptc)
    (let ((engine (cordis:context-get ctx eikonal.harness.workflow.workflow:+workflow-engine-service-name+)))
      (when runner
        (setf (eikonal.harness.workflow.workflow-ptc:engine-runner engine) runner)))
    (cordis:context-plugin ctx 'eikonal.harness.workflow.tool-workflow:tool-workflow)
    (values ctx (cordis:context-get ctx eikonal.harness.core.tools:+tool-runtime-service-name+))))

(defun call-workflow (tools arguments)
  "Execute the `workflow' tool over ARGUMENTS."
  (eikonal.harness.core.tools:tool-runtime-execute
   tools (list :signal (eikonal.harness.util.timeout:make-abort-signal)
               :call-id "call-1" :name "workflow" :arguments arguments)))

(defun text (result)
  "The single text block of RESULT."
  (let ((content (getf result :content)))
    (and content (plusp (length content))
         (getf (aref content 0) :text))))

(test the-tool-is-registered-and-explains-its-plan-vocabulary
  (multiple-value-bind (ctx tools) (mount-tool)
    (declare (ignore ctx))
    (is (not (null (eikonal.harness.core.tools:tool-runtime-get tools "workflow"))))
    ;; The model-facing schema is what the registry projects, and its description
    ;; is where the plan vocabulary has to be explained.
    (let ((schema (find "workflow"
                        (eikonal.harness.core.tools:tool-runtime-schemas tools)
                        :key (lambda (schema) (getf schema :name))
                        :test #'equal)))
      (is (not (null schema)))
      (is (search "steps" (getf schema :description)))
      (is (search "pipeline" (getf schema :description))))))

(test a-completed-plan-renders-its-value-and-agent-count
  (multiple-value-bind (ctx tools)
      (mount-tool :runner (lambda (request)
                            (declare (ignore ctx))
                            (values (format nil "out:~a" (getf request :prompt)) nil)))
    (let ((result (call-workflow tools (list "meta" +meta+ "plan" +plan+))))
      (is (not (getf result :is-error)))
      (let ((text (text result)))
        (is (search "workflow \"audit\" completed (3 agents)" text))
        (is (search "out:look at a.txt" text))))))

(test a-failing-child-becomes-null-in-the-result
  (multiple-value-bind (ctx tools)
      (mount-tool :runner (lambda (request)
                            (declare (ignore ctx))
                            (if (equal "one" (getf request :prompt))
                                (values nil "child failed")
                                (values "ok" nil))))
    (let* ((result (call-workflow tools (list "meta" +meta+ "plan" +plan+)))
           (text (text result)))
      (is (not (getf result :is-error)))
      (is (search "null" text)))))

(test an-invalid-plan-is-an-errored-result
  (multiple-value-bind (ctx tools) (mount-tool)
    (declare (ignore ctx))
    (let ((result (call-workflow tools (list "meta" +meta+
                                             "plan" (list "steps" (vector (list "nope" t)))))))
      (is (getf result :is-error))
      (is (search "exactly one of" (text result))))))

(test a-run-that-errors-is-an-errored-result
  (multiple-value-bind (ctx tools)
      (mount-tool :runner (lambda (request)
                            (declare (ignore ctx request))
                            (eikonal.harness.workflow.workflow:workflow-fail
                             "AGENT_START" "no runtime")))
    (let ((result (call-workflow tools (list "meta" +meta+ "plan" +plan+))))
      (is (getf result :is-error))
      (is (search "workflow run failed: no runtime" (text result))))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests tool-workflow-suite "Harness workflow tool Common Lisp port")
