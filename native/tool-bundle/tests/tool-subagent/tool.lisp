;;;; tool.lisp --- the delegation definition, its mount, and its three routes
;;;;
;;;; Port of `tool-subagent.spec.ts'.  The definition is the model-facing subject,
;;;; so most cases read what the model would see or name the exact seam call the
;;;; route made; the mount cases drive the plugin's provider lifecycle through the
;;;; seam's own events.

(in-package #:eikonal.harness.native.tool-subagent/tests)

(in-suite tool-suite)

(defun parameter-names (definition)
  "DEFINITION's declared parameter names, in declaration order."
  (loop for (key) on (definition-parameters definition) by #'cddr collect key))

(defun unresolved (config)
  "The condition CONFIG is refused with, or NIL when the defconfig accepts it."
  (handler-case (progn (make-tool-subagent-config config) nil)
    (error (condition) condition)))

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(test the-configuration-materializes-its-documented-defaults
  (let ((config (make-tool-subagent-config (list :provider "spawn"))))
    (is (equal "spawn" (tool-subagent-config-provider config)))
    (is (equal +default-tool-name+ (tool-subagent-config-tool-name config)))
    (is (eq t (tool-subagent-config-enable-run-in-background config)))
    (is (equal "one-shot" (tool-subagent-config-background-mode config)))
    (is (null (tool-subagent-config-model-selection config)))
    ;; An omitted member with no default stays NIL: a materialized
    ;; `agentOptions' or `toolFilter' would change what every delegation does.
    (is (null (tool-subagent-config-agent-options config)))
    (is (null (tool-subagent-config-agent-preset config)))
    (is (null (tool-subagent-config-allowed-agent-presets config)))
    (is (null (tool-subagent-config-max-depth config))))
  ;; The tool name follows the configuration, and the depth marker round-trips.
  (let ((config
          (make-tool-subagent-config
           (list :provider "spawn" :tool-name "delegate"
                 :max-depth "provider-managed" :background-mode "continuable"))))
    (is (equal "delegate" (tool-subagent-config-tool-name config)))
    (is (equal "provider-managed" (tool-subagent-config-max-depth config)))
    (is (equal "continuable" (tool-subagent-config-background-mode config)))))

(test the-configuration-refuses-what-it-cannot-honour
  (is (not (null (unresolved '()))))
  (is (not (null (unresolved (list :provider "")))))
  (is (not (null (unresolved (list :provider "spawn" :background-mode "nope")))))
  (is (not (null (unresolved (list :provider "spawn" :max-depth -1)))))
  (is (not (null (unresolved (list :provider "spawn" :max-depth "nope")))))
  (is (not (null (unresolved (list :provider "spawn"
                                   :agent-options (list :max-tokens 0))))))
  (is (not (null (unresolved (list :provider "spawn"
                                   :agent-options (list :reasoning-effort "")))))))

(defun request-of (fixture)
  "The child request FIXTURE's last delegation carried, or NIL.

A recorded call is `(NAME REQUEST)', and a request that is not a proper plist is
not a request this helper can read."
  (let ((row (second (first (tool-fixture-start-calls fixture)))))
    (and (listp row) (evenp (length row)) row)))

(defun filter-of (fixture)
  "The tool restriction FIXTURE's last delegation request carried, or NIL."
  (getf (request-of fixture) :tool-filter))

(test persona-and-tool-filter-are-refused-now-that-presets-select-composition
  ;; Both moved into an Agent Preset; the configuration refuses them by name.
  (signals error (make-tool-subagent-config
                  (list :provider "spawn" :persona "x")))
  (signals error (make-tool-subagent-config
                  (list :provider "spawn"
                        :tool-filter (list :allow (vector "read")))))
  ;; A preset id is accepted and reaches the child request.
  (with-tool-fixture (fixture :config (list :provider "spawn" :agent-preset "p1"))
    (execute-tool fixture (list "description" "look" "prompt" "go"))
    (is (equal "p1" (getf (request-of fixture) :agent-preset))))
  ;; Without one, the request states no preset and the child inherits the parent's.
  (with-tool-fixture (fixture :config (list :provider "spawn"))
    (execute-tool fixture (list "description" "look" "prompt" "go"))
    (is (null (getf (request-of fixture) :agent-preset)))))
  ;; A preset list is accepted when its ids are non-empty strings; validation
  ;; answers the resolved configuration rather than a violation list.
  (make-tool-subagent-config (list :provider "spawn"
                                   :allowed-agent-presets (vector "p1" "p2")))

;;; ---------------------------------------------------------------------------
;;; The model-facing definition
;;; ---------------------------------------------------------------------------

(test the-fixed-route-definition-is-what-the-model-reads
  (with-tool-fixture (fixture)
    (let* ((definition (fixture-definition fixture))
           (description (json-object-field definition "description"))
           (parameters (json-object-field definition "parameters"))
           (schema (json-object-field (json-object-field definition "output") "schema"))
           (variants (json-object-field schema "oneOf")))
      (is (string= +default-tool-name+ (json-object-field definition "name")))
      ;; A fresh child cannot see the conversation, and the wording says so.
      (is (search "it does not see this conversation" description))
      ;; The default scheduling is one-shot, so the call waits unless it asks.
      (is (search "This call waits for the result by default." description))
      (is (search "collect with `job_output` and stop with `job_kill`" description))
      (is (equal '("description" "prompt" "run_in_background") (parameter-names definition)))
      ;; Requiredness is lifted onto the parameter object, which is where the
      ;; compiled schema states it.
      (is (equal '("description" "prompt")
                 (coerce (json-object-field parameters "required") 'list)))
      (is (search "does not share this conversation's context"
                  (json-object-field (parameter-named definition "prompt") "description")))
      (is (string= "boolean" (json-object-field (parameter-named definition "run_in_background")
                                                "type")))
      ;; No selection parameters without a captured policy.
      (is (null (parameter-named definition "provider")))
      (is (null (parameter-named definition "model")))
      (is (null (parameter-named definition "reasoning_effort")))
      ;; The answer is one exact-one union over the three outcomes.
      (is (equal '("background" "continuable" "foreground")
                 (map 'list (lambda (variant)
                              (json-object-field
                               (json-object-field (json-object-field variant "properties") "kind")
                               "const"))
                      variants)))
      (is (every (lambda (variant)
                   (null (json-object-field variant "additionalProperties")))
                 (coerce variants 'list))))))

(test an-inheriting-provider-gets-the-fork-wording
  (with-tool-fixture (fixture :inherits-parent-context t)
    (let ((definition (fixture-definition fixture)))
      (is (search "inherits this conversation" (json-object-field definition "description")))
      (is (search "build on them freely"
                  (json-object-field (parameter-named definition "prompt") "description"))))))

(test a-one-shot-definition-offers-the-job-switch
  (with-tool-fixture (fixture)
    (let ((definition (fixture-definition fixture)))
      (is (search "waits for the result by default"
                  (json-object-field definition "description")))
      (is (search "collect with `job_output` and stop with `job_kill`"
                  (json-object-field definition "description")))
      (is (string= "boolean" (json-object-field (parameter-named definition "run_in_background")
                                                "type"))))))

(test a-definition-without-the-switch-refuses-a-forced-background-call
  (with-tool-fixture (fixture :config (list :provider "spawn" :enable-run-in-background nil))
    (let ((definition (fixture-definition fixture)))
      (is (null (parameter-named definition "run_in_background")))
      (is (search "waits for the subagent and returns its result"
                  (json-object-field definition "description")))
      ;; The validator permits undeclared keys, so the refusal is execution-time.
      (signals error
        (execute-tool fixture (list "description" "bg" "prompt" "go"
                                   "run_in_background" t)))
      (is (null (tool-fixture-start-calls fixture))))))

(test a-continuable-definition-announces-the-background-and-its-section
  (with-tool-fixture (fixture :config (list :provider "spawn" :background-mode "continuable"))
    (let* ((definition (fixture-definition fixture))
           (description (json-object-field definition "description"))
           (switch (parameter-named definition "run_in_background")))
      (is (search "runs in the background by default" description))
      (is (search "`send_message` steers the child's nearest step" description))
      (is (search "Defaults to true" (json-object-field switch "description"))))
    ;; The plugin's own prompt section follows the tool's visibility.
    (apply-fixture-tool fixture)
    (is (search "Use subagent in the background by default"
                (section-text fixture "tool:subagent")))))

(test an-unauthorized-or-disabled-selection-is-refused-before-any-child-exists
  (with-tool-fixture (fixture)
    ;; Selection is off for this definition, so the parameters are absent and an
    ;; execution-time request is refused as well.
    (signals error
      (execute-tool fixture (list "description" "look" "prompt" "go"
                                  "provider" "p" "model" "m")))
    (is (null (tool-fixture-start-calls fixture))))
  (with-tool-fixture (fixture)
    (let ((definition (fixture-definition
                       fixture :policy (list :routes (vector (make-allowed-model-route "p" "m"))))))
      ;; The policy adds the selection parameters and authorizes exactly one route.
      (is (string= "string" (json-object-field (parameter-named definition "provider") "type")))
      (let ((answer (execute-tool fixture (list "description" "look" "prompt" "go"
                                                "provider" "p" "model" "m")
                                  :definition definition)))
        (is (equal "foreground" (json-object-field answer "kind")))
        ;; The route was resolved through the live LLM service before the child
        ;; was created.
        (is (equal '(:provider "p" :model "m") (first (first (tool-fixture-preflights fixture))))))
      (signals error
        (execute-tool fixture (list "description" "look" "prompt" "go"
                                    "provider" "p" "model" "other")
                      :definition definition))
      (is (= 1 (length (tool-fixture-start-calls fixture)))))))

(test a-route-preflight-refuses-when-no-llm-service-is-mounted
  (with-tool-fixture (fixture :dependencies nil)
    (let ((definition (fixture-definition
                       fixture :policy (list :routes (vector (make-allowed-model-route "p" "m"))))))
      (signals error
        (execute-tool fixture (list "description" "look" "prompt" "go"
                                    "provider" "p" "model" "m")
                      :definition definition))
      (is (null (tool-fixture-start-calls fixture))))))

;;; ---------------------------------------------------------------------------
;;; Execution routes
;;; ---------------------------------------------------------------------------

(test a-foreground-call-answers-the-child-output-and-releases-the-run
  (with-tool-fixture (fixture)
    (let* ((signal (make-abort-signal))
           (parent (test-parent :options (list :provider "parent" :model "parent-model")))
           (arguments (list "description" "look" "prompt" "do it"))
           (answer (execute-tool fixture arguments :agent parent :signal signal))
           (call (first (tool-fixture-start-calls fixture)))
           (request (second call)))
      (is (string= "spawn" (first call)))
      ;; The seam received the exact parent, the label, one text block, and the
      ;; call's own signal.
      (is (eq parent (getf request :parent)))
      (is (equal "look" (getf request :label)))
      (is (= 1 (length (getf request :prompt))))
      (is (eq :text (getf (aref (getf request :prompt) 0) :type)))
      (is (equal "do it" (getf (aref (getf request :prompt) 0) :text)))
      (is (eq signal (getf request :signal)))
      ;; The Host's default depth reached the child, and the parent route is not
      ;; sent because nothing was configured or requested.
      (is (= 1 (getf request :max-depth)))
      (is (not (member :agent-options request)))
      ;; The model sees the child's own output, and the run was released.
      (is (equal "foreground" (json-object-field answer "kind")))
      (is (equal "run-1" (json-object-field answer "runId")))
      (is (equal "child answer" (rendered-text (render-tool (fixture-definition fixture)
                                                            arguments answer))))
      (is (equal '("run-1") (tool-fixture-disposed fixture))))))

(test a-run-that-did-not-complete-carries-its-diagnostic-and-partial-answer
  (with-tool-fixture (fixture)
    (setf (tool-fixture-start-answer fixture)
          (lambda (name request)
            (declare (ignore name request))
            (completed-run fixture
                           :result (child-result :text "half an answer"
                                                 :stop-reason :refusal
                                                 :diagnostic "policy refused"
                                                 :diagnostic-p t))))
    (let ((message nil)
          (code nil))
      (setf message
            (handler-case (progn (execute-tool fixture (list "description" "look"
                                                            "prompt" "go"))
                                 nil)
              (error (condition)
                (setf code (eikonal.harness.native.llm:harness.error.code condition))
                (princ-to-string condition))))
      (is (equal "SUBAGENT_REFUSAL" code))
      (is (search "subagent declined the task" message))
      (is (search "Diagnostic: policy refused" message))
      (is (search "Partial output before the run ended:" message))
      (is (search "half an answer" message))
      ;; Partial output is not success, and the run is still released.
      (is (equal '("run-1") (tool-fixture-disposed fixture))))))

(test a-run-that-cannot-be-collected-is-still-released
  (with-tool-fixture (fixture)
    (let ((completion (make-job-completion)))
      (job-completion-fail completion (make-condition 'simple-error
                                                     :format-control "child exploded"))
      (setf (tool-fixture-start-answer fixture)
            (lambda (name request)
              (declare (ignore name request))
              (make-subagent-run :run-id "run-9" :result completion
                                 :dispose (lambda ()
                                            (push "run-9" (tool-fixture-disposed fixture)))))))
    (let ((message (handler-case (progn (execute-tool fixture (list "description" "look"
                                                                   "prompt" "go"))
                                        nil)
                     (error (condition) (princ-to-string condition)))))
      (is (search "child exploded" message)))
    (is (equal '("run-9") (tool-fixture-disposed fixture))))
  ;; A disposal failure surfaces too, and does not replace the result failure.
  (with-tool-fixture (fixture)
    (let ((completion (make-job-completion)))
      (job-completion-fail completion (make-condition 'simple-error
                                                     :format-control "child exploded"))
      (setf (tool-fixture-start-answer fixture)
            (lambda (name request)
              (declare (ignore name request))
              (make-subagent-run :run-id "run-9" :result completion
                                 :dispose (lambda () (error "cleanup exploded"))))))
    (let ((message (handler-case (progn (execute-tool fixture (list "description" "look"
                                                                   "prompt" "go"))
                                        nil)
                     (error (condition) (princ-to-string condition)))))
      (is (search "child exploded" message))
      (is (search "dispose failed: cleanup exploded" message)))))

(test a-background-one-shot-call-registers-a-job-and-runs-the-child
  (with-tool-fixture (fixture :jobs t)
    (let* ((ctx (tool-fixture-ctx fixture))
           (parent (live-parent fixture))
           (answer (execute-tool fixture (list "description" "bg" "prompt" "go"
                                               "run_in_background" t)
                                 :agent parent))
           (id (json-object-field answer "jobId"))
           (jobs (host:context-get ctx +jobs-service-name+)))
      (is (equal "background" (json-object-field answer "kind")))
      (is (equal "subagent-1" id))
      ;; The task finishes on its own thread and settles completed.
      ;; A wait names its caller: an owned job is not readable by a no-agent
      ;; caller, which is the isolation fence.
      (job-registry-wait jobs id 10000 parent)
      (is (eq :completed (job-snapshot-status (job-registry-get jobs id parent))))
      ;; The child was started with the job's own signal: the parent's call signal
      ;; must not stop a background child.
      (let ((request (second (first (tool-fixture-start-calls fixture)))))
        (is (not (null (getf request :signal)))))
      (is (equal '("run-1") (tool-fixture-disposed fixture))))))

(test a-continuable-call-answers-the-durable-child-id
  (with-tool-fixture (fixture :config (list :provider "spawn" :background-mode "continuable"))
    (let* ((parent (test-parent))
           (signal (make-abort-signal))
           (answer (execute-tool fixture (list "description" "bg" "prompt" "go")
                                 :agent parent :signal signal))
           (spec (first (tool-fixture-continuable-calls fixture))))
      (is (equal "continuable" (json-object-field answer "kind")))
      (is (string= "child-1" (json-object-field answer "subagentId")))
      (is (string= "spawn" (getf spec :provider)))
      (is (equal "bg" (getf spec :label)))
      (is (eq parent (getf (getf spec :request) :parent)))
      (is (eq signal (getf spec :signal)))
      ;; A continuable call never reaches the one-shot start.
      (is (null (tool-fixture-start-calls fixture))))))

(test a-call-with-no-calling-agent-is-refused
  (with-tool-fixture (fixture)
    (let ((definition (fixture-definition fixture)))
      (signals error
        (funcall (json-object-field definition "execute")
                 (list "description" "look" "prompt" "go")
                 (list :agent nil :signal nil)))
      (is (null (tool-fixture-start-calls fixture))))))

;;; ---------------------------------------------------------------------------
;;; Mount lifecycle
;;; ---------------------------------------------------------------------------

(test mounting-refuses-a-configuration-its-provider-cannot-honour
  ;; A numeric cap requires the depthLimit capability.
  (with-tool-fixture (fixture :capabilities '(:agent-options))
    (signals error (apply-fixture-tool fixture
                                        :config (list :provider "spawn" :max-depth 2))))
  ;; Child agent options require their capability.
  (with-tool-fixture (fixture :capabilities '(:depth-limit))
    (signals error (apply-fixture-tool fixture
                                        :config (list :provider "spawn"
                                              :agent-options (list :model "m")))))
  ;; Continuable background requires the provider's own continuable contribution.
  (with-tool-fixture (fixture :continuable-capability nil)
    (signals error (apply-fixture-tool fixture
                                        :config (list :provider "spawn"
                                              :background-mode "continuable"))))
  ;; A `provider-managed' cap needs no capability, so this one loads.
  (with-tool-fixture (fixture :capabilities '(:agent-options))
    (is (eq t (apply-fixture-tool fixture
                                   :config (list :provider "spawn"
                                         :max-depth "provider-managed"))))))

(test the-tool-waits-for-a-provider-that-appears-later-and-follows-its-removal
  (with-tool-fixture (fixture :present nil)
    ;; Nothing is registered until the configured provider appears; the load is
    ;; not a failure, it is a definition waiting for its backend.
    (is (null (apply-fixture-tool fixture)))
    (is (null (registered-tool fixture "subagent")))
    ;; A different provider's arrival changes nothing.
    (host:context-emit (tool-fixture-ctx fixture) 'subagent/provider-added
                         (test-provider :name "other"))
    (is (null (registered-tool fixture "subagent")))
    (let ((provider (test-provider :name "spawn")))
      (host:context-emit (tool-fixture-ctx fixture) 'subagent/provider-added provider)
      (is (not (null (registered-tool fixture "subagent"))))
      ;; The provider's removal takes the tool with it, and re-adding restores it.
      (host:context-emit (tool-fixture-ctx fixture) 'subagent/provider-removed "spawn")
      (is (null (registered-tool fixture "subagent")))
      (host:context-emit (tool-fixture-ctx fixture) 'subagent/provider-added provider)
      (is (not (null (registered-tool fixture "subagent")))))))

(test the-plugin-registers-its-durable-policy-alongside-the-tool
  (with-tool-fixture (fixture)
    (apply-fixture-tool fixture)
    (is (not (null (registered-tool fixture "subagent"))))
    (multiple-value-bind (state registered)
        (session-projection-registry-state-of
         (host:context-get (tool-fixture-ctx fixture) +session-projections-service-name+)
         (session-create "registering-session")
         +model-selection-policy-key+)
      (is (eq t registered))
      ;; Nothing has been selected for a fresh Session, which is the fixed-route
      ;; definition.
      (is (eq 'cl:null state)))))

(test a-model-selection-composition-demands-the-settings-service
  (with-tool-fixture (fixture :config (list :provider "spawn" :model-selection t))
    ;; Asking for the setting means the Sessions are to offer selection, so a
    ;; composition without the service that supplies the preference is refused
    ;; rather than silently served a fixed-route definition.
    (signals error (apply-fixture-tool fixture))))

;;; ---------------------------------------------------------------------------
;;; The child request
;;;

(test a-request-carries-the-prompt-and-only-the-preset-that-was-chosen
  (let ((arguments (list "description" "look" "prompt" "go")))
    ;; No selection at all: the request states no preset.
    (let ((request (delegation-request (list :provider "spawn") arguments nil nil :parent nil)))
      (is (equal "look" (json-object-field request :label)))
      (is (null (getf request :agent-preset))))
    ;; A configured default applies to an omission.
    (let* ((selection (make-subagent-preset-selection :agent-preset "p1"))
           (request (delegation-request (list :provider "spawn") arguments nil nil :parent nil
                                        :selection selection)))
      (is (equal "p1" (getf request :agent-preset))))
    ;; A model choice inside the allowlist wins over the default.
    (let* ((selection (make-subagent-preset-selection :agent-preset "p1"
                                                      :allowed-agent-presets '("p1" "p2")))
           (request (delegation-request (list :provider "spawn")
                                        (append arguments (list "agent_preset" "p2"))
                                        nil nil :parent nil :selection selection)))
      (is (equal "p2" (getf request :agent-preset))))
    ;; A choice outside it is refused before a child exists.
    (let ((selection (make-subagent-preset-selection :allowed-agent-presets '("p1"))))
      (signals error
        (delegation-request (list :provider "spawn")
                            (append arguments (list "agent_preset" "other"))
                            nil nil :parent nil :selection selection)))
    ;; Selection without an allowlist refuses any model choice.
    (let ((selection (make-subagent-preset-selection :agent-preset "p1")))
      (signals error
        (delegation-request (list :provider "spawn")
                            (append arguments (list "agent_preset" "p2"))
                            nil nil :parent nil :selection selection)))))

(test an-advertised-preset-roster-becomes-a-model-parameter
  (let* ((config (list :provider "spawn"
                       :allowed-agent-presets (vector "p1" "p2")))
         (definition (subagent-tool-definition
                      (host:make-context) config
                      (test-provider :name "spawn")
                      :policy t)))
    (let* ((parameters (json-object-field definition "parameters"))
           (properties (json-object-field parameters "properties"))
           (parameter (json-object-field properties "agent_preset")))
      (is (not (null parameter)))
      (is (equal "string" (json-object-field parameter "type")))
      ;; The advertised ids are the configured allowlist, as an enum.
      (is (equalp #("p1" "p2") (json-object-field parameter "enum")))
      (is (search "Agent preset for this child" (json-object-field parameter "description")))))
  ;; Without an allowlist the parameter is absent, so the model cannot choose one.
  (let* ((definition (subagent-tool-definition
                      (host:make-context) (list :provider "spawn")
                      (test-provider :name "spawn")
                      :policy t))
         (properties (json-object-field
                      (json-object-field definition "parameters") "properties")))
    (is (null (json-object-field properties "agent_preset")))))
