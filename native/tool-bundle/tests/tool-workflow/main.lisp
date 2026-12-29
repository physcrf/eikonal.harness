;;;; main.lisp --- the model-facing tool over a mounted engine
;;;;
;;;; Port of the original's `tool-workflow.spec.ts' tool cases.  The module is
;;;; mounted as a native service: MOUNT-TOOL-WORKFLOW constructs
;;;; TOOL-WORKFLOW-SERVICE from the instances the fixture resolves with the compat
;;;; bridge's HOST-SERVICE and provides nothing back to the tree, so the tool and
;;;; its guidance register exactly as the plugin's did.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A mounted deployment replaces the spec's hand-built context
;;;;     The original mounts the plugin on a context whose services are test
;;;;     doubles.  The port mounts the real prompt and tool registries plus the
;;;;     real plan engine, and swaps only the engine's child runner, which is the
;;;;     one seam a unit test can own without a subagent runtime.
;;;;   The plugin metadata cases become a lifecycle case
;;;;     The original asserts the plugin's declared `inject' list and `Config'
;;;;     channel.  The native service states its dependencies as the row's
;;;;     `:inject' and its constructor arguments, so the port replaces those
;;;;     assertions with the behavior they protect: activation registers the tool
;;;;     and its guidance section, and disposing the fiber withdraws both.

(in-package #:eikonal.harness.native.tool-workflow/tests)

(in-suite tool-workflow-suite)

(defparameter +plan+
  (list "steps" (vector (list "agent" (list "prompt" "look at a.txt"))
                        (list "phase" "verify")
                        (list "parallel" (vector (list "prompt" "one") (list "prompt" "two")))))
  "A plan exercising an agent, a phase, and a parallel step.")

(defparameter +meta+
  (list "name" "audit" "description" "audit the tree")
  "A meta block for the fixture.")

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun mount-native-engine (ctx &optional runner)
  "Mount the native plan engine over CTX, as the tree's row does.

The engine is a plain native service: the fixture constructs it, mounts it through
the native host with a `:provide' alist mapping its own native service name onto
the workflow seam's key, and swaps its child runner after the adapter's start has
activated it.  Answers the adapter's fiber, whose disposal stops the engine."
  (let ((engine
          (eikonal.harness.native.workflow-ptc:make-workflow-ptc
           :configuration
           (eikonal.harness.native.workflow-ptc:make-workflow-ptc-config
            '()))))
    (let ((fiber (host:context-mount-bundle ctx (list engine) :provide (list (cons (eikonal.harness.native.service:service-name engine)
                                             eikonal.harness.native.workflow:+workflow-engine-service-name+)))))
      (when runner
        (setf (eikonal.harness.native.workflow-ptc:engine-runner engine) runner))
      fiber)))

(defun tool-workflow-services (ctx)
  "The service instances the native workflow tool is constructed from.

CTX is the context the registrations land in: the root for a deployment mount, or
the preset's standing scope for a scoped one.  The tool registry, the prompt
registry, and the workflow engine are read once here, which is what keeps the tool
body free of a context lookup.

HOST-SERVICE asks CTX and falls back to its root, because a preset row activates
in a scope where a root-provided sibling is not visible without an inject
declaration — the same read the tree's hosted rule performs."
  (flet ((service (name)
           (host:host-service ctx name)))
    (list :tools (service eikonal.harness.native.tools:+tool-runtime-service-name+)
          :prompts (service eikonal.harness.native.system-prompt:+system-prompt-service-name+)
          :engine (service eikonal.harness.native.workflow:+workflow-engine-service-name+))))

(defun mount-tool-workflow (ctx &optional config)
  "Mount the native workflow tool over CTX's services, as the tree's row does.

The bridge constructs the service from the instances TOOL-WORKFLOW-SERVICES reads
and provides nothing to the surrounding tree: the tool registers itself into the
tool registry, and the guidance section into the prompt registry.  Answers the
plugin's fiber, whose disposal stops the service and withdraws the registrations."
  (host:context-mount-bundle ctx (list (make-tool-workflow-service
                :context ctx
                :services (tool-workflow-services ctx)
                :configuration (make-tool-workflow-config config)))
        :provide nil))

(defun mount-native-executor (ctx)
  "Select native execution through the native service, as the tree's row does.

The workflow tool itself never executes another tool, but assembling the prompt
registry runs the tool providers, so the fixture supplies the executor the tool
registry's schemas read."
  (host:context-mount-bundle ctx (list (eikonal.harness.native.tool-executor:make-native-executor
                :registry (host-service
                           ctx eikonal.harness.native.tools:+tool-runtime-service-name+))) :provide nil))

(defun mount-tool (&key (runner nil) config)
  "Mount the prompt registry, the tool registry, the plan engine, and the tool.

Answers `(VALUES CTX TOOLS FIBER)`; RUNNER, when given, replaces the engine's
child runner."
  (let ((ctx (host:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-native-executor ctx)
    (mount-native-engine ctx runner)
    (let ((fiber (mount-tool-workflow ctx config)))
      (values ctx
              (host:host-service
               ctx eikonal.harness.native.tools:+tool-runtime-service-name+)
              fiber))))

(defun prompt-section-names (ctx)
  "The section names CTX's prompt registry assembles."
  (let ((prompts (host:host-service
                  ctx eikonal.harness.native.system-prompt:+system-prompt-service-name+)))
    (map 'list (lambda (section) (getf section :name))
         (getf (eikonal.harness.native.system-prompt:system-prompt-assemble prompts ctx)
               :sections))))

(defun call-workflow (tools arguments)
  "Execute the `workflow' tool over ARGUMENTS."
  (eikonal.harness.native.tools:tool-runtime-execute
   tools (list :signal (eikonal.harness.util.timeout:make-abort-signal)
               :call-id "call-1" :name "workflow" :arguments arguments)))

(defun text (result)
  "The single text block of RESULT."
  (let ((content (getf result :content)))
    (and content (plusp (length content))
         (getf (aref content 0) :text))))

;;; ---------------------------------------------------------------------------
;;; Registration and configuration
;;; ---------------------------------------------------------------------------

(test the-service-registers-the-tool-and-withdraws-it-on-dispose
  (multiple-value-bind (ctx tools fiber) (mount-tool)
    (is (not (null (eikonal.harness.native.tools:tool-runtime-get tools "workflow"))))
    (is (member "tool:workflow" (prompt-section-names ctx) :test #'equal))
    ;; Disposing the service's fiber runs DEACTIVATE, which withdraws both
    ;; disposers the activation collected.
    (host:fiber-dispose fiber)
    (is (null (eikonal.harness.native.tools:tool-runtime-get tools "workflow")))
    (is (not (member "tool:workflow" (prompt-section-names ctx) :test #'equal)))))

(test the-config-defaults-and-refuses-a-zero-cap
  (let ((config (make-tool-workflow-config '())))
    (is (equal "workflow" (tool-workflow-config-tool-name config)))
    (is (= 50000 (tool-workflow-config-max-result-chars config))))
  (let ((config (make-tool-workflow-config
                 (list :tool-name "flow" :max-result-chars 10))))
    (is (equal "flow" (tool-workflow-config-tool-name config)))
    (is (= 10 (tool-workflow-config-max-result-chars config))))
  (is (signalled-with "max-result-chars"
                      (lambda ()
                        (make-tool-workflow-config
                         (list :max-result-chars 0))))))

(test the-sequential-workflow-config-defaults-and-refuses-empty-names
  (let ((config
          (eikonal.harness.native.tool-workflow-sequential:make-tool-workflow-sequential-config
           '())))
    (is (equal "workflow"
               (eikonal.harness.native.tool-workflow-sequential:tool-workflow-sequential-config-tool-name
                config)))
    (is (equal "spawn"
               (eikonal.harness.native.tool-workflow-sequential:tool-workflow-sequential-config-provider
                config))))
  (let ((config
          (eikonal.harness.native.tool-workflow-sequential:make-tool-workflow-sequential-config
           (list :tool-name "flow" :provider "fork"))))
    (is (equal "flow"
               (eikonal.harness.native.tool-workflow-sequential:tool-workflow-sequential-config-tool-name
                config)))
    (is (equal "fork"
               (eikonal.harness.native.tool-workflow-sequential:tool-workflow-sequential-config-provider
                config))))
  (is (signalled-with
       "tool-name"
       (lambda ()
         (eikonal.harness.native.tool-workflow-sequential:make-tool-workflow-sequential-config
          (list :tool-name "")))))
  (is (signalled-with
       "provider"
       (lambda ()
         (eikonal.harness.native.tool-workflow-sequential:make-tool-workflow-sequential-config
          (list :provider ""))))))

;;; ---------------------------------------------------------------------------
;;; The tool
;;; ---------------------------------------------------------------------------

(test the-tool-is-registered-and-explains-its-plan-vocabulary
  (multiple-value-bind (ctx tools) (mount-tool)
    (declare (ignore ctx))
    (is (not (null (eikonal.harness.native.tools:tool-runtime-get tools "workflow"))))
    ;; The model-facing schema is what the registry projects, and its description
    ;; is where the plan vocabulary has to be explained.
    (let ((schema (find "workflow"
                        (eikonal.harness.native.tools:tool-runtime-schemas tools)
                        :key (lambda (schema) (getf schema :name))
                        :test #'equal)))
      (is (not (null schema)))
      (is (search "steps" (getf schema :description)))
      (is (search "pipeline" (getf schema :description))))))

(test a-completed-plan-renders-its-value-and-agent-count
  (multiple-value-bind (ctx tools)
      (mount-tool :runner (lambda (request)
                            (values (format nil "out:~a" (getf request :prompt)) nil)))
    (declare (ignore ctx))
    (let ((result (call-workflow tools (list "meta" +meta+ "plan" +plan+))))
      (is (not (getf result :is-error)))
      (let ((text (text result)))
        (is (search "workflow \"audit\" completed (3 agents)" text))
        (is (search "out:look at a.txt" text))))))

(test a-failing-child-becomes-null-in-the-result
  (multiple-value-bind (ctx tools)
      (mount-tool :runner (lambda (request)
                            (if (equal "one" (getf request :prompt))
                                (values nil "child failed")
                                (values "ok" nil))))
    (declare (ignore ctx))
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
                            (declare (ignore request))
                            (eikonal.harness.native.workflow:workflow-fail
                             "AGENT_START" "no runtime")))
    (declare (ignore ctx))
    (let ((result (call-workflow tools (list "meta" +meta+ "plan" +plan+))))
      (is (getf result :is-error))
      (is (search "workflow run failed: no runtime" (text result))))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests tool-workflow-suite "Harness workflow tool Common Lisp port")
